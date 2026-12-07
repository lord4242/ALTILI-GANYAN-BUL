export interface Env {}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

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

export default {
  async fetch(request: Request, _env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    if (path === "/health") {
      if (request.method !== "GET") {
        return json({ ok: false, error: "Method not allowed" }, 405);
      }
      return json({
        ok: true,
        service: "altili-ganyan-bul",
        status: "healthy",
        timestamp: new Date().toISOString(),
      });
    }

    if (path === "/coupon") {
      if (request.method !== "GET" && request.method !== "POST") {
        return json({ ok: false, error: "Method not allowed" }, 405);
      }

      let city = url.searchParams.get("city") ?? "Istanbul";
      let date = url.searchParams.get("date") ?? new Date().toISOString().slice(0, 10);
      let budgetValue: string | null = url.searchParams.get("budget");

      if (request.method === "POST") {
        try {
          const body = await request.json() as {
            city?: unknown;
            date?: unknown;
            budget?: unknown;
          };
          if (typeof body.city === "string") city = body.city;
          if (typeof body.date === "string") date = body.date;
          if (typeof body.budget === "number" || typeof body.budget === "string") {
            budgetValue = String(body.budget);
          }
        } catch {
          return json({ ok: false, error: "Invalid JSON body" }, 400);
        }
      }

      const budget = budgetValue === null ? 100 : Number(budgetValue);
      if (!city.trim()) {
        return json({ ok: false, error: "city is required" }, 400);
      }
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(Date.parse(date))) {
        return json({ ok: false, error: "date must use YYYY-MM-DD format" }, 400);
      }
      if (!Number.isFinite(budget) || budget <= 0) {
        return json({ ok: false, error: "budget must be a positive number" }, 400);
      }

      return json({
        ok: true,
        service: "altili-ganyan-bul",
        endpoint: "/coupon",
        request: { city, date, budget },
        generated: false,
        message: "API bağlantısı çalışıyor. Gerçek kupon üretimi için TJK yarış programı ve at performans verisi entegrasyonu henüz yapılmadı.",
      });
    }

    return json({ ok: false, error: "Not found", routes: ["/health", "/coupon"] }, 404);
  },
};
