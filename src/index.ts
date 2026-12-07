export interface Env { DATA_PROVIDER_CONFIGURED?: string }

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

const TJK_HOME = "https://www.tjk.org/TR/YarisSever/Info/Page/GunlukYarisProgrami";
const TJK_PROGRAM_PATH = "/TR/YarisSever/Info/Sehir/GunlukYarisProgrami";

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...corsHeaders,
    },
  });
}

function normalizeCity(value: string): string {
  return value.trim().toLocaleLowerCase("tr-TR").replace(/\s+/g, " ");
}

function dateToTjk(value: string): string | null {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const [year, month, day] = value.split("-");
  const parsed = new Date(Date.UTC(Number(year), Number(month) - 1, Number(day)));
  if (parsed.getUTCFullYear() !== Number(year) ||
      parsed.getUTCMonth() + 1 !== Number(month) ||
      parsed.getUTCDate() !== Number(day)) return null;
  return day + "/" + month + "/" + year;
}

async function resolveTjkProgram(city: string, date: string): Promise<string> {
  const home = await fetch(TJK_HOME, {
    headers: { "Accept": "text/html", "User-Agent": "AltiliGanyanBul/1.0 (public race program link resolver)" },
    cf: { cacheTtl: 300, cacheEverything: true },
  });
  if (!home.ok) throw new Error("TJK ana sayfasına ulaşılamadı (" + home.status + ").");
  const html = await home.text();
  const links = [...html.matchAll(/href=["']([^"']*\/TR\/YarisSever\/Info\/Sehir\/GunlukYarisProgrami[^"']*)["']/gi)];
  let cityId: string | null = null;
  let officialCityName: string | null = null;

  for (const match of links) {
    const href = match[1].replace(/&amp;/g, "&");
    try {
      const candidate = new URL(href, TJK_HOME);
      const name = candidate.searchParams.get("SehirAdi") ?? "";
      const id = candidate.searchParams.get("SehirId");
      if (id && normalizeCity(name) === normalizeCity(city)) {
        cityId = id;
        officialCityName = name;
        break;
      }
    } catch {
      // Ignore malformed links from the public page.
    }
  }

  if (!cityId || !officialCityName) {
    throw new Error("Seçilen şehir için TJK'nın günlük program bağlantısı bulunamadı. O şehirde o tarihte yarış olmayabilir.");
  }

  const query = new URLSearchParams({
    Era: "today",
    QueryParameter_Tarih: date,
    SehirAdi: officialCityName,
    SehirId: cityId,
  });
  return "https://www.tjk.org" + TJK_PROGRAM_PATH + "?" + query.toString();
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    if (path === "/api/status") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      const configured = env.DATA_PROVIDER_CONFIGURED === "true";
      return json({
        ok: true,
        service: "altili-ganyan-bul",
        providerConfigured: configured,
        publicSourceAvailable: true,
        predictionsEnabled: false,
        source: "TJK public daily race program",
        message: configured
          ? "Provider flag is enabled, but adapter validation is still required."
          : "TJK public program links are available. Structured race-data ingestion and verified performance data are not connected; predictions remain disabled.",
        timestamp: new Date().toISOString(),
      });
    }

    if (path === "/api/races") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      const city = url.searchParams.get("city") ?? "İstanbul";
      const isoDate = url.searchParams.get("date") ?? new Date().toISOString().slice(0, 10);
      const tjkDate = dateToTjk(isoDate);
      if (!city.trim()) return json({ ok: false, error: "city is required" }, 400);
      if (!tjkDate) return json({ ok: false, error: "date must be a valid YYYY-MM-DD date" }, 400);
      try {
        const officialUrl = await resolveTjkProgram(city, tjkDate);
        return json({
          ok: true,
          source: "TJK",
          sourceType: "official_public_program_link",
          city,
          date: isoDate,
          officialUrl,
          structuredDataAvailable: false,
          predictionsEnabled: false,
          message: "Resmi TJK program bağlantısı bulundu. At/koşu verileri henüz uygulama içinde yapılandırılmış biçimde alınmıyor.",
        });
      } catch (error) {
        return json({
          ok: false,
          source: "TJK",
          city,
          date: isoDate,
          structuredDataAvailable: false,
          predictionsEnabled: false,
          error: "TJK_PUBLIC_PROGRAM_UNAVAILABLE",
          message: error instanceof Error ? error.message : "TJK program bağlantısı çözümlenemedi.",
        }, 503);
      }
    }

    if (path === "/health") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      return json({ ok: true, service: "altili-ganyan-bul", status: "healthy", timestamp: new Date().toISOString() });
    }

    if (path === "/coupon") {
      if (request.method !== "GET" && request.method !== "POST") {
        return json({ ok: false, error: "Method not allowed" }, 405);
      }
      let city = url.searchParams.get("city") ?? "İstanbul";
      let date = url.searchParams.get("date") ?? new Date().toISOString().slice(0, 10);
      let budgetValue: string | null = url.searchParams.get("budget");
      if (request.method === "POST") {
        try {
          const body = await request.json() as { city?: unknown; date?: unknown; budget?: unknown };
          if (typeof body.city === "string") city = body.city;
          if (typeof body.date === "string") date = body.date;
          if (typeof body.budget === "number" || typeof body.budget === "string") budgetValue = String(body.budget);
        } catch {
          return json({ ok: false, error: "Invalid JSON body" }, 400);
        }
      }
      const budget = budgetValue === null ? 100 : Number(budgetValue);
      if (!city.trim()) return json({ ok: false, error: "city is required" }, 400);
      if (!dateToTjk(date)) return json({ ok: false, error: "date must be a valid YYYY-MM-DD date" }, 400);
      if (!Number.isFinite(budget) || budget <= 0) return json({ ok: false, error: "budget must be a positive number" }, 400);
      return json({
        ok: false,
        service: "altili-ganyan-bul",
        endpoint: "/coupon",
        request: { city, date, budget },
        generated: false,
        error: "STRUCTURED_RACE_DATA_NOT_CONFIGURED",
        message: "TJK resmi program bağlantısı kullanılabilir; ancak at performans verileri uygulama içinde doğrulanıp yapılandırılmadığı için kupon üretilmedi.",
      }, 503);
    }

    return json({ ok: false, error: "Not found", routes: ["/health", "/api/status", "/api/races", "/coupon"] }, 404);
  },
};
