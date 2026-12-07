export interface Env { DATA_PROVIDER_CONFIGURED?: string }

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

const TJK_DAILY_DATA = "https://www.tjk.org/TR/map/Info/Page/GunlukYarisProgrami";

type Venue = { name: string; id: string; url: string; programPdfUrl?: string };

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...corsHeaders },
  });
}

function dateToTjk(value: string): string | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const [year, month, day] = value.split("-");
  const parsed = new Date(Date.UTC(Number(year), Number(month) - 1, Number(day)));
  if (parsed.getUTCFullYear() !== Number(year) || parsed.getUTCMonth() + 1 !== Number(month) || parsed.getUTCDate() !== Number(day)) return null;
  return day + "/" + month + "/" + year;
}

async function getTjkVenues(date: string): Promise<Venue[]> {
  // TJK's date-filtered page can time out at the edge. Fetch the lightweight
  // daily-program page without a date query, then apply the requested date
  // to each official venue URL discovered in its rendered navigation.
  let html = "";
  let lastError = "TJK yanıt vermedi.";
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const response = await fetch(TJK_DAILY_DATA, {
        headers: {
          Accept: "text/html,application/xhtml+xml",
          "User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36",
          "Accept-Language": "tr-TR,tr;q=0.9,en;q=0.8",
          "Cache-Control": "no-cache",
        },
        signal: AbortSignal.timeout(18000),
        cf: { cacheTtl: 60, cacheEverything: true },
      });
      if (!response.ok) {
        lastError = "TJK HTTP " + response.status;
        continue;
      }
      html = await response.text();
      if (html.length > 1000) break;
      lastError = "TJK boş/eksik sayfa döndürdü.";
    } catch (error) {
      lastError = error instanceof Error ? error.message : "TJK isteği zaman aşımına uğradı.";
    }
  }
  if (html.length <= 1000) throw new Error(lastError);
  const found = new Map<string, Venue>();
  const anchorPattern = /<a\b[^>]*href=["']([^"']*\/TR\/map\/Info\/Sehir\/GunlukYarisProgrami[^"']*)["'][^>]*>([\s\S]*?)<\/a>/gi;
  for (const match of html.matchAll(anchorPattern)) {
    const href = match[1].replace(/&amp;/g, "&");
    try {
      const target = new URL(href, "https://www.tjk.org");
      const name = target.searchParams.get("SehirAdi")?.trim();
      const id = target.searchParams.get("SehirId");
      if (!name || !id) continue;
      target.searchParams.set("Era", "today");
      target.searchParams.set("QueryParameter_Tarih", date);
      found.set(id, { name, id, url: target.toString() });
    } catch { /* Ignore malformed TJK links. */ }
  }
  if (found.size === 0) {
    throw new Error("TJK günlük sayfasında bu tarih için yarış merkezi bağlantısı bulunamadı.");
  }
  return [...found.values()];
}

async function enrichVenueProgram(venue: Venue): Promise<Venue> {
  try {
    const response = await fetch(venue.url, {
      headers: { Accept: "text/html,application/xhtml+xml", "User-Agent": "Mozilla/5.0 (compatible; AltiliGanyanBul/1.0)" },
      signal: AbortSignal.timeout(12000),
    });
    if (!response.ok) return venue;
    const html = await response.text();
    const matches = [...html.matchAll(/href=["']([^"']+\\.pdf[^"']*)["']/gi)];
    const pdf = matches.map(m => new URL(m[1].replace(/&amp;/g, "&"), venue.url).toString()).find(v => /GunlukYarisProgrami|YarisProgrami/i.test(v));
    return pdf ? { ...venue, programPdfUrl: pdf } : venue;
  } catch { return venue; }
}
export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });

    if (path === "/health") return request.method === "GET"
      ? json({ ok: true, service: "altili-ganyan-bul", status: "healthy", timestamp: new Date().toISOString() })
      : json({ ok: false, error: "Method not allowed" }, 405);

    if (path === "/api/status") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      return json({
        ok: true, service: "altili-ganyan-bul",
        providerConfigured: env.DATA_PROVIDER_CONFIGURED === "true",
        publicSourceAvailable: true, predictionsEnabled: false,
        source: "TJK official daily race programme",
        message: "Yarış merkezleri TJK günlük programından alınır. Yapılandırılmış at verisi ve doğrulanmış tahmin henüz etkin değil.",
        timestamp: new Date().toISOString(),
      });
    }

    if (path === "/api/races") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      const isoDate = url.searchParams.get("date") ?? new Date().toISOString().slice(0, 10);
      const tjkDate = dateToTjk(isoDate);
      if (!tjkDate) return json({ ok: false, error: "date must be a valid YYYY-MM-DD date" }, 400);
      try {
        const venues = await getTjkVenues(tjkDate);
        const requestedId = url.searchParams.get("venueId");
        let selected = requestedId ? venues.filter(v => v.id === requestedId) : venues;
        if (requestedId && selected.length === 0) return json({ ok: false, source: "TJK", date: isoDate, error: "VENUE_NOT_IN_TJK_PROGRAM", message: "Seçilen merkez bu tarihte TJK programında bulunmuyor." }, 404);
        if (requestedId) selected = [await enrichVenueProgram(selected[0])];
        return json({
          ok: true, source: "TJK", sourceType: "official_daily_program",
          date: isoDate, venues: selected, venueCount: selected.length,
          officialUrl: requestedId ? selected[0].url : null,
          structuredDataAvailable: false, predictionsEnabled: false,
          programPdfUrl: requestedId ? selected[0].programPdfUrl ?? null : null,
          message: "TJK'nın bu tarihte yayımladığı yarış merkezleri listelendi. At/koşu verilerinin yapılandırılması sonraki adımdır.",
        });
      } catch (error) {
        return json({ ok: false, source: "TJK", date: isoDate, error: "TJK_PUBLIC_PROGRAM_UNAVAILABLE", message: error instanceof Error ? error.message : "TJK programı okunamadı." }, 503);
      }
    }

    if (path === "/coupon") {
      if (request.method !== "GET" && request.method !== "POST") return json({ ok: false, error: "Method not allowed" }, 405);
      return json({
        ok: false, service: "altili-ganyan-bul", generated: false,
        error: "STRUCTURED_RACE_DATA_NOT_CONFIGURED",
        message: "Gerçek TJK at/koşu verileri doğrulanıp analiz sistemi bağlanmadan kupon üretilmez.",
      }, 503);
    }
    return json({ ok: false, error: "Not found", routes: ["/health", "/api/status", "/api/races", "/coupon"] }, 404);
  },
};
