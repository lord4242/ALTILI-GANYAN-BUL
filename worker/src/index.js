export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const headers = {
      "content-type": "application/json; charset=utf-8",
      "access-control-allow-origin": "*",
      "access-control-allow-methods": "GET, OPTIONS",
      "access-control-allow-headers": "Content-Type"
    };
    if (request.method === "OPTIONS") return new Response(null, { headers });
    if (url.pathname === "/api/status") {
      const configured = env.DATA_PROVIDER_CONFIGURED === "true";
      return Response.json({
        ok: true,
        app: "ALTILI GANYAN BUL",
        providerConfigured: configured,
        message: configured
          ? "Provider flag enabled; adapter validation is still required."
          : "No live race-data provider configured. Predictions are disabled."
      }, { headers });
    }
    if (url.pathname === "/api/races") {
      return Response.json({
        ok: false,
        providerConfigured: false,
        races: [],
        message: "Live race data is unavailable until an authorized provider is connected."
      }, { status: 503, headers });
    }
    return Response.json({ ok: false, error: "not_found" }, { status: 404, headers });
  }
};