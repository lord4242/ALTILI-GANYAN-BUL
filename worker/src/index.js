const JSON_HEADERS = {
  "content-type": "application/json; charset=utf-8",
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET, POST, OPTIONS",
  "access-control-allow-headers": "Content-Type",
  "cache-control": "no-store",
};

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });

const isDate = (value) => /^\d{4}-\d{2}-\d{2}$/.test(String(value || ""));
const clean = (value) => typeof value === "string" ? value.trim() : "";

function configured(env) {
  return {
    aiConfigured: Boolean(env.GEMINI_API_KEY),
    raceProviderConfigured: Boolean(env.TJK_PROVIDER_URL && env.TJK_PROVIDER_TOKEN),
  };
}

async function getVerifiedRaceData(env, date, venueId) {
  const flags = configured(env);
  if (!flags.raceProviderConfigured) {
    throw new Error("TJK resmi veri sağlayıcısı henüz yapılandırılmadı. Canlı yarış verisi olmadan tahmin üretilmedi.");
  }
  const endpoint = new URL(env.TJK_PROVIDER_URL);
  endpoint.searchParams.set("date", date);
  if (venueId) endpoint.searchParams.set("venueId", venueId);
  const response = await fetch(endpoint.toString(), {
    headers: {
      "accept": "application/json",
      "authorization": `Bearer ${env.TJK_PROVIDER_TOKEN}`,
    },
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error(`TJK veri sağlayıcısı HTTP ${response.status} yanıtı verdi.`);
  const data = await response.json();
  if (data?.ok !== true || data?.source !== "tjk" || !Array.isArray(data.venues)) {
    throw new Error("TJK veri sağlayıcısının yanıtı doğrulanamadı; kaynak TJK olarak doğrulanmadı.");
  }
  if (venueId && !Array.isArray(data.sixliRaces)) {
    throw new Error("TJK yanıtında altılı yarış listesi bulunamadı.");
  }
  return data;
}

function validateRaceCard(races) {
  if (!Array.isArray(races) || races.length !== 6) {
    throw new Error("Altılı başlangıcı doğrulanamadı; altı ayak tamamlanmadan kupon oluşturulmadı.");
  }
  for (const [index, race] of races.entries()) {
    if (!Array.isArray(race.runners) || race.runners.length === 0) {
      throw new Error(`${index + 1}. ayakta doğrulanmış at listesi bulunamadı.`);
    }
    const seen = new Set();
    for (const runner of race.runners) {
      const number = Number(runner.number);
      if (!Number.isInteger(number) || number < 1 || seen.has(number) || !clean(runner.name)) {
        throw new Error(`${index + 1}. ayakta geçersiz veya tekrarlanan at numarası var.`);
      }
      seen.add(number);
    }
  }
}

function buildAnalysisPrompt(data, budget) {
  const races = data.sixliRaces.map((race, index) => ({
    leg: index + 1,
    raceNumber: race.raceNumber,
    city: data.venue?.name || data.venueName || null,
    date: data.date,
    conditions: {
      distance: race.distance ?? null,
      surface: race.surface ?? null,
      raceType: race.raceType ?? null,
    },
    runners: race.runners.map((horse) => ({
      number: horse.number,
      name: horse.name,
      jockey: horse.jockey ?? null,
      weightKg: horse.weightKg ?? null,
      draw: horse.draw ?? null,
      recentForm: horse.recentForm ?? null,
      trackRecord: horse.trackRecord ?? null,
      distanceRecord: horse.distanceRecord ?? null,
      verifiedPerformance: horse.verifiedPerformance ?? null,
      agf: horse.agf ?? null,
      odds: horse.odds ?? null,
      dataCompleteness: horse.dataCompleteness ?? null,
    })),
  }));
  return `Sen ALTILI GANYAN BUL yarış analiz motorusun. Yalnızca aşağıdaki TJK kaynağından doğrulanmış yarış kartını kullan.
Kurallar:
- At, jokey, form, derece, istatistik, oran veya sonuç uydurma. Verilmeyen alan null kalır.
- Her ayakta favorileri ve mantıklı sürpriz adaylarını değerlendir.
- Sürpriz puanında yalnızca mevcut ve doğrulanmış form, pist, mesafe, kilo, kulvar ve performans verisini kullan.
- Eksik jokey/performans verisini olumsuz gerçek gibi yorumlama; belirsizlik olarak açıkla ve güven düzeyini düşür.
- Yabancı yarışlarda yerel jokey/at istatistikleri eksik olabilir. Bilgi yoksa tahmin üretme; mevcut doğrulanmış yarış kartı özelliklerine dayan ve veri eksikliğini açıkça belirt.
- Her ayakta yalnızca verilen at numaralarını seç. Bilinmeyen numara ekleme.
- Her ayak için en az bir at seç. Seçimlerin toplam kombinasyonu bütçeyi aşmasın. 1 TL birim kupon kabul edilir.
- Tahmin kesin sonuç değildir; garanti veya kesin kazanma iddiası kullanma.
Yanıtı sadece JSON olarak ver: {"legs":[{"horses":[{"number":1,"role":"favorite|surprise|cover","reason":"...","confidence":"low|medium|high"}],"uncertainties":["..."]}],"combinations":1,"analysisSummary":"..."}.
Bütçe: ${budget} TL. Yarış kartı: ${JSON.stringify(races)}`;
}

async function askGemini(env, prompt) {
  if (!env.GEMINI_API_KEY) throw new Error("Gemini API anahtarı sunucuda tanımlı değil.");
  const model = clean(env.GEMINI_MODEL) || "gemini-2.5-flash";
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY)}`;
  const response = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({
      contents: [{ role: "user", parts: [{ text: prompt }] }],
      generationConfig: { temperature: 0.15, responseMimeType: "application/json" },
    }),
    signal: AbortSignal.timeout(25000),
  });
  if (!response.ok) throw new Error(`Gemini API HTTP ${response.status} yanıtı verdi.`);
  const result = await response.json();
  const text = result?.candidates?.[0]?.content?.parts?.map((part) => part.text || "").join("");
  if (!text) throw new Error("Gemini geçerli bir analiz yanıtı döndürmedi.");
  return JSON.parse(text);
}

function validateCoupon(result, races, budget) {
  if (!Array.isArray(result?.legs) || result.legs.length !== 6) {
    throw new Error("Yapay zekâ altı ayağın tamamı için seçim üretmedi.");
  }
  let combinations = 1;
  const legs = result.legs.map((leg, index) => {
    if (!Array.isArray(leg.horses) || leg.horses.length === 0) {
      throw new Error(`${index + 1}. ayak için geçerli at seçilmedi.`);
    }
    const allowed = new Set(races[index].runners.map((horse) => Number(horse.number)));
    const unique = new Set();
    const horses = leg.horses.map((horse) => {
      const number = Number(horse.number);
      if (!allowed.has(number) || unique.has(number)) {
        throw new Error(`${index + 1}. ayakta kaynakta bulunmayan veya tekrarlanan at seçildi.`);
      }
      unique.add(number);
      return {
        number,
        role: ["favorite", "surprise", "cover"].includes(horse.role) ? horse.role : "cover",
        reason: clean(horse.reason) || "Veri gerekçesi belirtilmedi.",
        confidence: ["low", "medium", "high"].includes(horse.confidence) ? horse.confidence : "low",
      };
    });
    combinations *= horses.length;
    return { horses, uncertainties: Array.isArray(leg.uncertainties) ? leg.uncertainties.map(clean).filter(Boolean) : [] };
  });
  if (combinations > budget) {
    throw new Error(`Yapay zekâ seçimi ${combinations} kombinasyon oluşturuyor ve ${budget} TL bütçeyi aşıyor. Kupon oluşturulmadı.`);
  }
  return { legs, combinations, analysisSummary: clean(result.analysisSummary) };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") return new Response(null, { headers: JSON_HEADERS });

    if (url.pathname === "/health") return json({ ok: true, app: "ALTILI GANYAN BUL" });

    if (url.pathname === "/api/status" && request.method === "GET") {
      const flags = configured(env);
      return json({
        ok: true,
        app: "ALTILI GANYAN BUL",
        aiConfigured: flags.aiConfigured,
        providerConfigured: flags.raceProviderConfigured,
        couponEnabled: flags.aiConfigured && flags.raceProviderConfigured,
        message: flags.aiConfigured && flags.raceProviderConfigured
          ? "Yapay zekâ ve yarış veri bağlantısı yapılandırıldı; canlı veri doğrulaması istek sırasında yapılır."
          : "Tahmin için Gemini anahtarı ve doğrulanmış TJK veri sağlayıcısı gereklidir.",
      });
    }

    if (url.pathname === "/api/races" && request.method === "GET") {
      const date = url.searchParams.get("date");
      const venueId = url.searchParams.get("venueId");
      if (!isDate(date)) return json({ ok: false, message: "Tarih YYYY-MM-DD biçiminde olmalıdır." }, 400);
      try {
        const data = await getVerifiedRaceData(env, date, venueId);
        if (venueId) validateRaceCard(data.sixliRaces);
        return json(data);
      } catch (error) {
        return json({ ok: false, providerConfigured: configured(env).raceProviderConfigured, venues: [], sixliRaces: [], message: error.message }, 503);
      }
    }

    if (url.pathname === "/coupon" && request.method === "POST") {
      let body;
      try { body = await request.json(); } catch { return json({ ok: false, message: "Geçersiz JSON isteği." }, 400); }
      const date = clean(body.date);
      const venueId = clean(body.venueId);
      const budget = Number(body.budget);
      if (!isDate(date) || !venueId || !Number.isFinite(budget) || budget < 1 || budget > 100000) {
        return json({ ok: false, message: "Geçerli tarih, yarış merkezi ve 1–100000 TL arası bütçe gereklidir." }, 400);
      }
      try {
        const flags = configured(env);
        if (!flags.aiConfigured) throw new Error("Gemini API anahtarı sunucuda tanımlı değil.");
        const data = await getVerifiedRaceData(env, date, venueId);
        validateRaceCard(data.sixliRaces);
        const analysis = await askGemini(env, buildAnalysisPrompt(data, budget));
        const coupon = validateCoupon(analysis, data.sixliRaces, budget);
        return json({
          ok: true,
          aiUsed: true,
          date,
          venueId,
          legs: coupon.legs,
          combinations: coupon.combinations,
          analysisSummary: coupon.analysisSummary,
          source: "tjk",
        });
      } catch (error) {
        return json({ ok: false, aiUsed: false, message: error.message }, 503);
      }
    }

    return json({ ok: false, error: "not_found" }, 404);
  },
};
