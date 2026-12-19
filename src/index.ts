// Deploy trigger: ensure the sequential TJK fetch fix and smoke test are deployed.
import { extractTextItems } from "unpdf";
import PRIVACY_POLICY_HTML from "./privacy-policy";
interface D1Statement {
  bind(...values: unknown[]): D1Statement;
  first<T = Record<string, unknown>>(): Promise<T | null>;
  all<T = Record<string, unknown>>(): Promise<{ results: T[] }>;
  run(): Promise<unknown>;
}

interface D1Database {
  prepare(query: string): D1Statement;
}

export interface Env {
  DATA_PROVIDER_CONFIGURED?: string;
  GEMINI_API_KEY?: string;
  GEMINI_MODEL?: string;
  DB?: D1Database;
}

function getGeminiModel(env: Env): string {
  const configured = (env.GEMINI_MODEL || "").trim();
  // Migrate stale Cloudflare variables as well as the code default.
  if (!configured || configured === "gemini-2.5-flash") return "gemini-3.5-flash-lite";
  return configured;
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

const TJK_DAILY_DATA = "https://www.tjk.org/TR/YarisSever/Info/page/GunlukYarisProgrami";

// Per-isolate short-lived request coalescing. This is a best-effort hot cache,
// not durable storage: every key includes the official programme URL/date and
// expires quickly so TJK corrections are picked up without serving stale cards.
const HOT_CACHE_TTL_MS = 20_000;
const hotRaceCache = new Map<string, { expiresAt: number; races: Race[] }>();
const inFlightRaceFetches = new Map<string, Promise<Race[]>>();
const hotVenueCache = new Map<string, { expiresAt: number; venues: Venue[] }>();
const inFlightVenueFetches = new Map<string, Promise<Venue[]>>();

function cloneRaces(races: Race[]): Race[] {
  return races.map(race => ({ ...race, sixliEvidence: race.sixliEvidence ? [...race.sixliEvidence] : undefined,
    runners: race.runners.map(runner => ({ ...runner, raw: [...runner.raw] })) }));
}
function cloneVenues(venues: Venue[]): Venue[] { return venues.map(venue => ({ ...venue })); }
function pruneHotCache<T extends { expiresAt: number }>(cache: Map<string, T>) {
  const now = Date.now();
  for (const [key, value] of cache) if (value.expiresAt <= now) cache.delete(key);
  while (cache.size > 100) cache.delete(cache.keys().next().value!);
}


type Venue = { name: string; id: string; url: string; programPdfUrl?: string };
function isDomesticVenue(name: string): boolean { return !/\s+(?:ABD|İngiltere|Birleşik Krallık|Avustralya|Güney Afrika|Fransa|Almanya|İrlanda|BAE|Birleşik Arap Emirlikleri|Katar|Bahreyn|Suudi Arabistan|Hong Kong|Japonya|Singapur|İtalya|İspanya|Kanada|Şili|Brezilya|Arjantin|Yeni Zelanda|Mauritius|Kıbrıs)$/i.test(name.trim()); }
type RiskScenario = "safe" | "balanced" | "surprise";
function normalizeScenario(value: unknown): RiskScenario { return value === "safe" || value === "surprise" ? value : "balanced"; }
function scenarioScore(runner: Runner, scenario: RiskScenario): number { const base=scoreRunner(runner); const odds=runner.odds!==null&&runner.odds>0?Math.min(12,Math.log1p(runner.odds)*2.2):0; if(scenario==="safe")return base+(runner.agf??0)*0.08; if(scenario==="surprise")return base+odds-(runner.agf??0)*0.22; return base+odds*0.35-(runner.agf??0)*0.04; }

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

function getIstanbulDateISO(now = new Date()): string {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: "Europe/Istanbul", year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(now);
  const part = (type: string) => parts.find(item => item.type === type)?.value ?? "";
  return part("year") + "-" + part("month") + "-" + part("day");
}

function getIstanbulClockMinutes(): number {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/Istanbul", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date());
  const hour = Number(parts.find(part => part.type === "hour")?.value ?? "0");
  const minute = Number(parts.find(part => part.type === "minute")?.value ?? "0");
  return hour * 60 + minute;
}

function raceTimeMinutes(value: string | null): number | null {
  if (!value) return null;
  const match = value.match(/(?:^|\D)([01]?\d|2[0-3])[:.]([0-5]\d)(?:\D|$)/);
  return match ? Number(match[1]) * 60 + Number(match[2]) : null;
}

export function completeSixliCount(races: Race[]): number {
  const ordered = [...races].sort((a, b) => a.number - b.number);
  return [
    { pool: 1, firstRace: 1, lastRace: 6 },
    { pool: 2, firstRace: 7, lastRace: 12 },
  ].filter(({ pool, firstRace, lastRace }) => {
    const sixRaces = ordered.filter(race =>
      race.number >= firstRace && race.number <= lastRace
    );
    return sixRaces.length === 6 &&
      sixRaces.every((race, index) =>
        race.number === firstRace + index &&
        race.sixliNumber === pool &&
        Array.isArray(race.runners) &&
        race.runners.length > 0
      );
  }).length;
}

export type RaceSourceComparison = {
  selectedSource: "html" | "pdf" | "none";
  html: { raceCount: number; runnerCount: number; completeSixliCount: number; emptyRunnerRaces: number; missingSixliLegs: number };
  pdf: { raceCount: number; runnerCount: number; completeSixliCount: number; emptyRunnerRaces: number; missingSixliLegs: number };
  decision: string;
  pdfError?: string | null;
};

function summarizeRaceSource(races: Race[]) {
  const expectedPools = [
    { pool: 1, firstRace: 1, lastRace: 6 },
    { pool: 2, firstRace: 7, lastRace: 12 },
  ];
  const missingSixliLegs = expectedPools.reduce((total, range) => {
    const poolIsPresent = races.some(race =>
      race.sixliNumber === range.pool &&
      race.number >= range.firstRace &&
      race.number <= range.lastRace
    );
    if (!poolIsPresent) return total;
    const missing = Array.from(
      { length: 6 },
      (_, index) => range.firstRace + index,
    ).filter(number => !races.some(race =>
      race.number === number &&
      race.sixliNumber === range.pool &&
      Array.isArray(race.runners) &&
      race.runners.length > 0
    )).length;
    return total + missing;
  }, 0);
  return {
    raceCount: races.length,
    runnerCount: races.reduce((total, race) => total + (Array.isArray(race.runners) ? race.runners.length : 0), 0),
    completeSixliCount: completeSixliCount(races),
    emptyRunnerRaces: races.filter(race => !Array.isArray(race.runners) || race.runners.length === 0).length,
    missingSixliLegs,
  };
}

export function buildRaceSourceComparison(htmlRaces: Race[], pdfRaces: Race[]): RaceSourceComparison {
  const html = summarizeRaceSource(htmlRaces);
  const pdf = summarizeRaceSource(pdfRaces);
  const htmlRank = [html.completeSixliCount, html.raceCount, html.runnerCount];
  const pdfRank = [pdf.completeSixliCount, pdf.raceCount, pdf.runnerCount];
  let selectedSource: RaceSourceComparison["selectedSource"] = "none";
  for (let index = 0; index < htmlRank.length; index++) {
    if (pdfRank[index] > htmlRank[index]) { selectedSource = "pdf"; break; }
    if (htmlRank[index] > pdfRank[index]) { selectedSource = "html"; break; }
  }
  if (selectedSource === "none" && (html.raceCount > 0 || pdf.raceCount > 0)) {
    selectedSource = html.raceCount > 0 ? "html" : "pdf";
  }
  const decision = selectedSource === "none"
    ? "HTML ve PDF kaynaklarından ayrıştırılabilir koşu bulunamadı."
    : selectedSource === "pdf"
      ? "PDF kaynağı; doğrulanmış altılı sayısı, koşu sayısı ve at sayısı öncelik sırasıyla daha kapsamlı."
      : "HTML kaynağı; doğrulanmış altılı sayısı, koşu sayısı ve at sayısı öncelik sırasıyla daha kapsamlı veya eşit.";
  return { selectedSource, html, pdf, decision };
}

const raceSourceComparisons = new Map<string, RaceSourceComparison>();
function raceSourceComparisonKey(venue: Venue): string {
  return venue.url + "|" + (venue.programPdfUrl || "");
}

// If the official card repeats the unnumbered "6'lı Ganyan bu koşudan başlar"
 // marker, the second occurrence is the second pool. Some TJK HTML/PDF
 // layouts omit the 1./2. prefix entirely, so a per-race parser alone would
 // otherwise label both starts as pool 1 and hide pool 2 in the app.
function normalizeSixliPoolNumbers(input: Race[]): Race[] {
  const races = [...input].sort((a, b) => a.number - b.number);
  const explicitSecond = races.some(race => race.sixliNumber === 2);
  const firstMarkers = races.filter(race => race.sixliNumber === 1);
  if (!explicitSecond && firstMarkers.length >= 2) {
    firstMarkers[1].sixliNumber = 2;
    firstMarkers[1].sixliStart = true;
  }
  return races;
}

async function fetchVenueRaces(venue: Venue): Promise<Race[]> {
  const cacheKey = venue.url + "|" + (venue.programPdfUrl || "");
  pruneHotCache(hotRaceCache);
  const cached = hotRaceCache.get(cacheKey);
  if (cached && cached.expiresAt > Date.now()) return cloneRaces(cached.races);
  const pending = inFlightRaceFetches.get(cacheKey);
  if (pending) return cloneRaces(await pending);
  const operation = fetchVenueRacesUncached(venue);
  inFlightRaceFetches.set(cacheKey, operation);
  try {
    const races = await operation;
    if (races.length) hotRaceCache.set(cacheKey, { expiresAt: Date.now() + HOT_CACHE_TTL_MS, races: cloneRaces(races) });
    return cloneRaces(races);
  } finally {
    inFlightRaceFetches.delete(cacheKey);
  }
}

async function fetchVenueRacesUncached(venue: Venue): Promise<Race[]> {
  let races: Race[] = [];
  let htmlRaces: Race[] = [];
  let pdfRaces: Race[] = [];
  let lastHttpStatus = 0;
  // TJK intermittently serves an incomplete/empty HTML response to edge
  // requests. Retry once with a desktop profile before falling back to PDF.
  const profiles = [
    {
      Accept: "text/html,application/xhtml+xml",
      "User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36",
      "Accept-Language": "tr-TR,tr;q=0.9",
      Referer: "https://www.tjk.org/",
    },
    {
      Accept: "text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.8",
      "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36",
      "Accept-Language": "tr-TR,tr;q=0.9,en;q=0.7",
      Referer: "https://www.tjk.org/TR/YarisSever/Info",
      "Cache-Control": "no-cache",
    },
  ];
  for (const headers of profiles) {
    try {
      const response = await fetch(venue.url, {
        headers,
        signal: AbortSignal.timeout(12000),
        // Always fetch the selected date's live TJK page; do not reuse an edge-cached
        // daily programme when meetings or overseas links have changed.
      });
      lastHttpStatus = response.status;
      if (!response.ok) continue;
      const contentType = response.headers.get("content-type") || "";
      if (/application\/pdf/i.test(contentType)) {
        const bytes = new Uint8Array(await response.arrayBuffer());
        try {
          validateTjkPdfResponse(response, bytes, venue.url);
          const parsedPdfRaces = normalizeSixliPoolNumbers(await parseTjkPdfBytes(bytes));
          if (parsedPdfRaces.length > pdfRaces.length) pdfRaces = parsedPdfRaces;
          const comparison = buildRaceSourceComparison(htmlRaces, pdfRaces);
          races = comparison.selectedSource === "pdf" ? pdfRaces : htmlRaces;
        } catch (pdfError) {
          console.warn("[tjk-pdf]", pdfError instanceof Error ? pdfError.message : String(pdfError));
        }
      } else {
        const html = await response.text();
        if (html.length > 500) {
          const parsed = normalizeSixliPoolNumbers(parseRaceProgram(html));
          if (parsed.length > htmlRaces.length) htmlRaces = parsed;
          const comparison = buildRaceSourceComparison(htmlRaces, pdfRaces);
          races = comparison.selectedSource === "pdf" ? pdfRaces : htmlRaces;
        }
      }
      if (completeSixliCount(races) >= 2) break;
    } catch { /* Continue with the next official response variant. */ }
  }

  // HTML may contain a partial card (or no runner rows at all). Always try
  // the official programme PDF when fewer than six races were parsed or a
  // complete sixli could not be reconstructed.
  const enriched = await enrichVenueProgram(venue);
  let pdfError: string | null = null;
  if (enriched.programPdfUrl || races.length < 6 || completeSixliCount(races) < 2) {
    try {
      const fetchedPdfRaces = normalizeSixliPoolNumbers(await fetchAndParseTjkPdf(enriched));
      if (fetchedPdfRaces.length > pdfRaces.length) pdfRaces = fetchedPdfRaces;
    } catch (error) {
      pdfError = error instanceof Error ? error.message.slice(0, 500) : String(error).slice(0, 500);
      console.warn("[tjk-pdf-comparison]", pdfError);
    }
  }
  const sourceComparison = { ...buildRaceSourceComparison(htmlRaces, pdfRaces), pdfError };
  races = sourceComparison.selectedSource === "pdf" ? pdfRaces : htmlRaces;
  // Keep diagnostics out of public error messages; the API caller receives
  // a stable machine-readable failure instead of HTTP 200 with an empty card.
  if (!races.length && lastHttpStatus >= 400) {
    throw new Error("TJK program source returned HTTP " + lastHttpStatus + " and no parseable official PDF was found.");
  }
  raceSourceComparisons.set(raceSourceComparisonKey(venue), sourceComparison);
  return normalizeSixliPoolNumbers(races.length ? races : sourceComparison.selectedSource === "pdf" ? pdfRaces : htmlRaces);
}

async function getVenueRaceStatus(venue: Venue, date: string, env: Env): Promise<Venue & {
  hasUpcomingRaces: boolean; hasPastRaces: boolean; nextRaceTime: string | null;
  upcomingRaceCount: number; hasSixliProgram: boolean; raceCount: number;
  runnerCount: number; dataError?: string;
  diagnostics: { comparison: RaceSourceComparison };
  raceSummary: Array<{ number: number; runners: number; sixliNumber: number | null; sixliEvidence: string[] }>;
}> {
  try {
    const races = await getTjkRacesFromD1(date, venue.id, env);
    const clock = getIstanbulClockMinutes();
    const timedRaces = races
      .map(race => ({ race, minutes: raceTimeMinutes(race.time) }))
      .filter(item => item.minutes !== null);
    const upcoming = timedRaces
      .filter(item => item.minutes! >= clock)
      .sort((a, b) => a.minutes! - b.minutes!);
    const past = timedRaces.filter(item => item.minutes! < clock);
    return {
      ...venue,
      hasUpcomingRaces: upcoming.length > 0,
      hasPastRaces: timedRaces.length > 0 && upcoming.length === 0 && past.length > 0,
      nextRaceTime: upcoming[0]?.race.time ?? null,
      upcomingRaceCount: upcoming.length,
      hasSixliProgram: completeSixliCount(races) > 0,
      raceCount: races.length,
      runnerCount: races.reduce((total, race) => total + race.runners.length, 0),
      diagnostics: { comparison: raceSourceComparisons.get(raceSourceComparisonKey(venue)) ?? buildRaceSourceComparison(races, []) },
      raceSummary: races.map(race => ({
        number: race.number, runners: race.runners.length, sixliNumber: race.sixliNumber ?? null,
        sixliEvidence: (race.sixliEvidence || []).slice(0, 2),
      })),
      ...(races.length ? {} : { dataError: "TJK yanıtı alındı ancak koşu/at tablosu ayrıştırılamadı." }),
    };
  } catch (error) {
    // Preserve the upstream/parser failure so the venue picker cannot silently
    // turn a data outage into an apparently successful empty programme.
    return {
      ...venue, hasUpcomingRaces: false, hasPastRaces: false, nextRaceTime: null,
      upcomingRaceCount: 0, hasSixliProgram: false, raceCount: 0, runnerCount: 0,
      raceSummary: [],
      diagnostics: { comparison: raceSourceComparisons.get(raceSourceComparisonKey(venue)) ?? buildRaceSourceComparison([], []) },
      dataError: error instanceof Error ? error.message.slice(0, 700) : String(error).slice(0, 700),
    };
  }
}

function normalizeTjkDateInput(value: string): string | null {
  // API handlers naturally work with TJK's dd/MM/yyyy format, while the
  // daily-page URL builder below needs canonical yyyy-MM-dd input.
  const iso = /^\d{4}-\d{2}-\d{2}$/.test(value)
    ? value
    : (() => {
        const match = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(value);
        return match ? match[3] + "-" + match[2] + "-" + match[1] : null;
      })();
  return iso && dateToTjk(iso) ? iso : null;
}

async function getTjkVenues(date: string, _env: Env): Promise<Venue[]> {
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate) throw new Error("Invalid TJK programme date; expected YYYY-MM-DD or DD/MM/YYYY.");
  // D1 is optional and deliberately not consulted. Discover the date-matched
  // venue list from TJK's official daily programme on every cold cache miss.
  pruneHotCache(hotVenueCache);
  const cached = hotVenueCache.get(isoDate);
  if (cached && cached.expiresAt > Date.now()) return cloneVenues(cached.venues);
  const pending = inFlightVenueFetches.get(isoDate);
  if (pending) return cloneVenues(await pending);
  const operation = getTjkVenuesUncached(isoDate);
  inFlightVenueFetches.set(isoDate, operation);
  try {
    const venues = await operation;
    if (venues.length) hotVenueCache.set(isoDate, { expiresAt: Date.now() + HOT_CACHE_TTL_MS, venues: cloneVenues(venues) });
    return cloneVenues(venues);
  } finally {
    inFlightVenueFetches.delete(isoDate);
  }
}

function getTjkEra(date: string): "today" | "past" {
  const target = normalizeTjkDateInput(date);
  return target && target >= getIstanbulDateISO() ? "today" : "past";
}

function extractTjkDailyVenues(date: string, html: string): Venue[] {
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate || !html || html.length < 50) return [];
  const [year, month, day] = isoDate.split("-");
  const dateText = day + "/" + month + "/" + year;
  const era = getTjkEra(isoDate);
  const found = new Map<string, Venue>();
  // TJK renders meeting tabs inside ul.gunluk-tabs. Do not treat arbitrary
  // page anchors as race meetings: only accept anchors carrying SehirId.
  const tabBlocks = [...html.matchAll(/<ul\\b[^>]*class=["'][^"']*gunluk-tabs[^"']*["'][^>]*>([\\s\\S]*?)<\\/ul>/gi)]
    .map(match => match[1]);
  const scopes = tabBlocks.length ? tabBlocks : [html];
  for (const scope of scopes) {
    for (const li of scope.matchAll(/<li\\b[^>]*>([\\s\\S]*?)<\\/li>/gi)) {
      const anchor = li[1].match(/<a\\b([^>]*)>([\\s\\S]*?)<\\/a>/i);
      if (!anchor) continue;
      const href = anchor[1].match(/href=["']([^"']+)["']/i)?.[1]?.replace(/&amp;/gi, "&");
      if (!href) continue;
      try {
        const target = new URL(href, "https://www.tjk.org");
        const id = target.searchParams.get("SehirId")?.trim();
        if (!id) continue;
        const name = (target.searchParams.get("SehirAdi") || cleanCell(anchor[2]))
          .replace(/\\s*\\([^)]*\\)\\s*$/, "").trim();
        if (!name) continue;
        target.searchParams.set("Era", era);
        target.searchParams.set("QueryParameter_Tarih", dateText);
        const pdfHref = scope.match(new RegExp("href=[\\"']([^\\"']*"+id+"[^\\"']*\\.pdf[^\\"']*)[\\"']", "i"))?.[1];
        let programPdfUrl: string | undefined;
        if (pdfHref) {
          try { programPdfUrl = new URL(pdfHref.replace(/&amp;/gi,"&"), "https://www.tjk.org").toString(); } catch {}
        }
        found.set(id, { id, name, url: target.toString(), programPdfUrl });
      } catch { /* Ignore malformed tab entries. */ }
    }
  }
  return [...found.values()];
}

const TJK_DOMESTIC_MEETINGS = [
  { id: "1", name: "Adana" }, { id: "2", name: "İzmir" },
  { id: "3", name: "İstanbul" }, { id: "4", name: "Bursa" },
  { id: "5", name: "Ankara" }, { id: "6", name: "Şanlıurfa" },
  { id: "7", name: "Elazığ" }, { id: "8", name: "Diyarbakır" },
  { id: "9", name: "Kocaeli" }, { id: "10", name: "Antalya" },
];

function buildTjkOfficialPdfUrls(date: string, city: string): string[] {
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate) return [];
  const [year, month, day] = isoDate.split("-");
  const datePath = day + "." + month + "." + year;
  const cityPath = encodeURIComponent(city);
  const root = "https://medya-cdn.tjk.org/raporftp/TJKPDF/" + year + "/" + isoDate + "/";
  return [
    root + "PDF/GunlukYarisProgrami/" + datePath + "-" + cityPath + "-GunlukYarisProgrami-TR.pdf",
    root + "PDFOzet/GunlukYarisProgrami/" + datePath + "-" + cityPath + "-GunlukYarisProgrami-TR.pdf",
  ];
}

async function probeOfficialTjkPdf(url: string): Promise<boolean> {
  try {
    const response = await fetch(url, {
      headers: { Accept: "application/pdf", Range: "bytes=0-1023", "User-Agent": "Mozilla/5.0 (compatible; AltiliGanyanBul/1.0)" },
      signal: AbortSignal.timeout(9000),
    });
    if (!response.ok) return false;
    const bytes = new Uint8Array(await response.arrayBuffer());
    const header = new TextDecoder("latin1").decode(bytes.slice(0, 1024));
    return /%PDF-[0-9.]+/.test(header) &&
      (!response.headers.get("content-type") || /pdf|octet-stream/i.test(response.headers.get("content-type") || ""));
  } catch { return false; }
}

async function getTjkVenuesUncached(date: string): Promise<Venue[]> {
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate) throw new Error("Invalid TJK programme date.");
  const [year, month, day] = isoDate.split("-");
  const dateText = day + "/" + month + "/" + year;
  const era = getTjkEra(isoDate);
  const headers = {
    Accept: "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8",
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36",
    "Accept-Language": "tr-TR,tr;q=0.9,en;q=0.7",
    Referer: "https://www.tjk.org/TR/YarisSever/Info/Page/GunlukYarisProgrami?QueryParameter_Tarih=" + encodeURIComponent(dateText) + "&Era=" + era,
  };
  const dataUrl = new URL("https://www.tjk.org/TR/YarisSever/Info/Data/GunlukYarisProgrami");
  dataUrl.searchParams.set("QueryParameter_Tarih", dateText);
  dataUrl.searchParams.set("Era", era);
  const pageUrl = new URL("https://www.tjk.org/TR/YarisSever/Info/Page/GunlukYarisProgrami");
  pageUrl.searchParams.set("QueryParameter_Tarih", dateText);
  pageUrl.searchParams.set("Era", era);
  const failures: string[] = [];
  // The Data endpoint populates the tab list in TJK's own page. The page
  // endpoint is a single fallback; 429 is recorded and never treated as empty data.
  for (const endpoint of [dataUrl.toString(), pageUrl.toString()]) {
    try {
      const response = await fetch(endpoint, { headers, signal: AbortSignal.timeout(12000) });
      if (!response.ok) {
        failures.push((response.status === 429 ? "TJK_HTTP_429" : "HTTP_" + response.status));
        continue;
      }
      const body = await response.text();
      const venues = extractTjkDailyVenues(isoDate, body);
      if (venues.length) return venues;
      failures.push("TJK_DAILY_TABS_NOT_FOUND");
    } catch (error) {
      failures.push(error instanceof Error ? error.name : "FETCH_FAILED");
    }
  }

  // Official CDN fallback is deliberately domestic-only. A meeting is added
  // only after its exact date/city PDF returns a real PDF signature. Foreign
  // meetings must come from TJK's dynamic tabs; never guess their names.
  const confirmed: Venue[] = [];
  for (const meeting of TJK_DOMESTIC_MEETINGS) {
    const urls = buildTjkOfficialPdfUrls(isoDate, meeting.name);
    let foundUrl: string | undefined;
    for (const candidate of urls) {
      if (await probeOfficialTjkPdf(candidate)) { foundUrl = candidate; break; }
    }
    if (foundUrl) {
      const cityUrl = new URL("https://www.tjk.org/TR/YarisSever/Info/Sehir/GunlukYarisProgrami");
      cityUrl.searchParams.set("SehirId", meeting.id);
      cityUrl.searchParams.set("SehirAdi", meeting.name);
      cityUrl.searchParams.set("QueryParameter_Tarih", dateText);
      cityUrl.searchParams.set("Era", era);
      confirmed.push({ id: meeting.id, name: meeting.name, url: foundUrl, programPdfUrl: foundUrl });
    }
  }
  if (confirmed.length) return confirmed;
  const code = failures.includes("TJK_HTTP_429") ? "TJK_HTTP_429" : "TJK_OFFICIAL_PROGRAM_UNAVAILABLE";
  throw Object.assign(
    new Error("TJK günlük yarış merkezleri alınamadı. Resmî sekmeler okunamadı ve CDN'de doğrulanmış program PDF'i bulunamadı. " + failures.join(" | ")),
    { code, httpStatus: code === "TJK_HTTP_429" ? 429 : undefined },
  );
}

type Runner =
type Runner = {
  number: number; name: string; jockey: string | null; weight: string | null;
  draw: string | null; recentForm: string | null; handicap: number | null;
  agf: number | null; odds: number | null; raw: string[];
};
type Race = { number: number; title: string; time: string | null; distance: string | null; surface: string | null; sixliStart?: boolean; sixliNumber?: number | null; sixliEvidence?: string[]; runners: Runner[] };

type StoredTjkProgramme = {
  programme_date: string;
  venue_id: string;
  venue_name: string;
  venue_url: string;
  program_pdf_url: string | null;
  race_count: number;
  runner_count: number;
  races_json: string;
};

function makeCodedError(code: string, message?: string): Error {
  return Object.assign(new Error(message ?? code), { code });
}

function isMissingSnapshotTableError(err: unknown): boolean {
  const msg = err instanceof Error ? err.message : String(err ?? "");
  return /no such table:\s*tjk_programme_snapshots|no such column:|has no column named|no column named/i.test(msg);
}

// Only an authorized sync/cron path may call this writer; never expose it
// through a public HTTP endpoint.
async function writeTjkProgrammeSnapshot(
  env: Env,
  date: string,
  venue: Venue,
  races: Race[],
  sourceUrl?: string,
): Promise<void> {
  if (!env.DB) throw makeCodedError("BLOCKED_NO_D1_BINDING");
  if (!races.length || races.some((race) => !Array.isArray(race.runners) || !race.runners.length)) {
    throw makeCodedError("TJK_PROGRAMME_SNAPSHOT_INCOMPLETE");
  }

  const runnerCount = races.reduce((sum, race) => sum + race.runners.length, 0);
  try {
    await env.DB.prepare(`
      INSERT INTO tjk_programme_snapshots (
        programme_date, venue_id, venue_name, venue_url, program_pdf_url,
        source_url, fetched_at, race_count, runner_count, races_json
      )
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(programme_date, venue_id)
      DO UPDATE SET
        venue_name = excluded.venue_name,
        venue_url = excluded.venue_url,
        program_pdf_url = excluded.program_pdf_url,
        source_url = excluded.source_url,
        fetched_at = excluded.fetched_at,
        race_count = excluded.race_count,
        runner_count = excluded.runner_count,
        races_json = excluded.races_json
    `).bind(
      date,
      venue.id,
      venue.name,
      venue.url,
      venue.programPdfUrl ?? null,
      sourceUrl ?? venue.url,
      new Date().toISOString(),
      races.length,
      runnerCount,
      JSON.stringify(races),
    ).run();
  } catch (err) {
    if (isMissingSnapshotTableError(err)) {
      throw makeCodedError("D1_PROGRAMME_STORE_NOT_CONFIGURED");
    }
    throw err;
  }
}

async function syncTjkProgrammeToD1(env: Env, date: string): Promise<{ venueCount: number; storedCount: number; errors: string[] }> {
  if (!env.DB) throw makeCodedError("BLOCKED_NO_D1_BINDING");
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate) throw new Error("Invalid TJK programme date; expected YYYY-MM-DD or DD/MM/YYYY.");
  const venues = await getTjkVenuesUncached(isoDate);
  let storedCount = 0;
  const errors: string[] = [];
  // Fetch and persist one meeting at a time to keep PDF parsing within Worker
  // memory limits. A failed meeting does not invalidate other verified cards.
  for (const discoveredVenue of venues) {
    try {
      const venue = await enrichVenueProgram(discoveredVenue);
      const races = await fetchVenueRaces(venue);
      if (!races.length || races.some((race) => !race.runners.length)) {
        errors.push(venue.name + ": TJK race/runner data was incomplete");
        continue;
      }
      const normalized = await inferSixliStartsWithGemini(env, date, venue.name, races);
      await writeTjkProgrammeSnapshot(env, date, venue, normalized, venue.url);
      storedCount++;
    } catch (error) {
      errors.push( discoveredVenue.name + ": " + (error instanceof Error ? error.message : String(error)) );
    }
  }
  if (!storedCount) throw new Error("TJK_SYNC_NO_VALID_SNAPSHOTS: " + errors.join(" | "));
  return { venueCount: venues.length, storedCount, errors };
}

async function getTjkVenuesFromD1(date: string, env: Env): Promise<Venue[]> {
  if (!env.DB) throw makeCodedError("BLOCKED_NO_D1_BINDING");

  let result: { results: StoredTjkProgramme[] };
  try {
    result = await env.DB.prepare(`
      SELECT
        programme_date, venue_id, venue_name, venue_url,
        program_pdf_url, race_count, runner_count, races_json
      FROM tjk_programme_snapshots
      WHERE programme_date = ?
      ORDER BY venue_name
    `).bind(date).all<StoredTjkProgramme>();
  } catch (err) {
    if (isMissingSnapshotTableError(err)) {
      throw makeCodedError("D1_PROGRAMME_STORE_NOT_CONFIGURED");
    }
    throw err;
  }

  if (!result.results.length) {
    throw makeCodedError("TJK_PROGRAMME_SNAPSHOT_NOT_FOUND");
  }

  return result.results.map((row) => ({
    id: row.venue_id,
    name: row.venue_name,
    url: row.venue_url,
    programPdfUrl: row.program_pdf_url ?? undefined,
  }));
}

async function fetchOfficialTjkRacesFallback(date: string, venueId: string): Promise<Race[]> {
  const venues = await getTjkVenuesUncached(date);
  const discovered = venues.find((venue) => venue.id === venueId);
  if (!discovered) throw makeCodedError("TJK_PROGRAMME_SNAPSHOT_NOT_FOUND", "Seçilen hipodrom TJK'nın bu tarihli resmi programında bulunamadı.");
  const venue = await enrichVenueProgram(discovered);
  const races = await fetchVenueRaces(venue);
  if (!races.length) throw makeCodedError("TJK_PUBLIC_PROGRAM_UNAVAILABLE", "TJK HTML/PDF kaynağından ayrıştırılabilir koşu verisi alınamadı.");
  if (races.some((race) => !Array.isArray(race.runners) || race.runners.length === 0)) {
    throw makeCodedError("TJK_PROGRAMME_SNAPSHOT_INVALID", "TJK HTML/PDF fallback verisi eksik koşucu içeriyor.");
  }
  return normalizeSixliPoolNumbers(races);
}

async function getTjkRacesFromD1(
  date: string,
  venueId: string,
  _env: Env,
): Promise<Race[]> {
  const isoDate = normalizeTjkDateInput(date);
  if (!isoDate) throw new Error("Invalid TJK programme date; expected YYYY-MM-DD or DD/MM/YYYY.");
  // TJK HTML/PDF is the source of truth. No D1 binding, table, or snapshot is
  // required for public programme reads.
  return fetchOfficialTjkRacesFallback(isoDate, venueId);
}

function extractSixliEvidence(value: string): string[] {
  const normalized = value
    .replace(/<[^>]*>/g, " ")
    .replace(/&nbsp;|&#160;/gi, " ")
    .replace(/&amp;/gi, "&")
    .replace(/&#39;|&apos;|&rsquo;|&#x27;|&#x2019;/gi, "'")
    .replace(/\s+/g, " ")
    .trim();
  return [...normalized.matchAll(/.{0,110}(?:6\s*['’`´]?\s*l[ıi]|altıl[ıi]).{0,180}/giu)]
    .map(match => match[0].trim())
    .filter(Boolean)
    .slice(0, 4);
}

async function inferSixliStartsWithGemini(env: Env, date: string, venue: string, input: Race[]): Promise<Race[]> {
  if (!env.GEMINI_API_KEY || input.length < 6) return input;
  const races = [...input].sort((a, b) => a.number - b.number);
  // A clearly parsed second pool needs no AI round-trip. Gemini is used only
  // when the official card has marker evidence on at least two distinct races
  // but the parser could not confidently distinguish the pool labels.
  if (races.some(race => race.sixliNumber === 2)) return races;
  const evidence = races.flatMap(race => (race.sixliEvidence || [])
    .filter(text => !/\bkarma\b/i.test(text))
    .map(text => ({
      raceNumber: race.number,
      parsedPoolNumber: race.sixliNumber ?? null,
      officialText: text,
    })));
  if (!evidence.length || new Set(evidence.map(item => item.raceNumber)).size < 2) return races;

  const prompt = [
    "You interpret an official Turkish Jockey Club (TJK) daily race programme.",
    "Identify only officially published 1st and 2nd six-horse betting pool start races.",
    "Use the quoted official programme evidence, not assumptions about country, venue, race count, or typical schedules.",
    "A pool starts at the race explicitly associated with its TJK marker. A complete pool must contain that race and the next five consecutive numbered races, each with at least one listed runner.",
    "If the evidence says '1. 6'lı Ganyan' or 'Birinci 6'lı', classify it as pool 1. If it says '2. 6'lı Ganyan' or 'İkinci 6'lı', classify it as pool 2.",
    "If the programme repeats the unnumbered phrase '6'lı Ganyan bu koşudan başlar', classify the first occurrence as pool 1 and the second distinct race occurrence as pool 2.",
    "Never create a pool from race count alone. If the evidence does not establish a pool, omit it.",
    "Return only JSON in this shape: {\"starts\":[{\"sixliNumber\":1,\"startRace\":2,\"evidence\":\"short exact quote from officialText\"}]}",
    JSON.stringify({
      date, venue,
      officialRaceCards: races.map(race => ({
        raceNumber: race.number, title: race.title, time: race.time,
        runnerCount: race.runners.length,
      })),
      officialPoolEvidence: evidence,
    }),
  ].join("\n\n");
  try {
    const model = getGeminiModel(env);
    const endpoint = "https://generativelanguage.googleapis.com/v1beta/models/" +
      encodeURIComponent(model) + ":generateContent?key=" + encodeURIComponent(env.GEMINI_API_KEY);
    const response = await fetch(endpoint, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        contents: [{ role: "user", parts: [{ text: prompt }] }],
        generationConfig: { temperature: 0, responseMimeType: "application/json", maxOutputTokens: 1200 },
      }),
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return races;
    const payload = await response.json() as { candidates?: { content?: { parts?: { text?: string }[] }[] } };
    const content = payload.candidates?.[0]?.content?.parts?.map(part => part.text || "").join("") || "";
    const parsed = JSON.parse(content) as { starts?: { sixliNumber?: number; startRace?: number; evidence?: string }[] };
    if (!Array.isArray(parsed.starts)) return races;

    const result = races.map(race => ({ ...race, sixliEvidence: [...(race.sixliEvidence || [])] }));
    const used = new Set<number>();
    for (const start of parsed.starts) {
      const poolNumber = Number(start.sixliNumber);
      const raceNumber = Number(start.startRace);
      if (![1, 2].includes(poolNumber) || !Number.isInteger(raceNumber)) continue;
      const index = result.findIndex(race => race.number === raceNumber);
      if (index < 0 || index + 6 > result.length || used.has(poolNumber)) continue;
      const pool = result.slice(index, index + 6);
      if (pool.some((race, offset) => race.number !== raceNumber + offset || race.runners.length === 0)) continue;
      const hasEvidence = (result[index].sixliEvidence || []).some(text =>
        !start.evidence || text.toLocaleLowerCase("tr-TR").includes(String(start.evidence).toLocaleLowerCase("tr-TR")) ||
        String(start.evidence).toLocaleLowerCase("tr-TR").includes(text.toLocaleLowerCase("tr-TR")));
      if (!hasEvidence) continue;
      // Explicit TJK numbering wins; Gemini only fills or disambiguates parsed markers.
      if (result[index].sixliNumber && result[index].sixliNumber !== poolNumber) continue;
      result[index].sixliNumber = poolNumber;
      result[index].sixliStart = true;
      used.add(poolNumber);
    }
    return normalizeSixliPoolNumbers(result);
  } catch {
    // Keep deterministic TJK parsing available if Gemini is unavailable.
    return races;
  }
}

function getSixliNumber(value: string): number | null {
  // TJK HTML and PDF layouts do not always keep "Bu koşudan başlar"
  // on the same line as the sixli label. Normalize markup/entities and
  // recognize the official "1./2. 6'lı Ganyan" label within the current race.
  const normalized = value
    .replace(/<[^>]*>/g, " ")
    .replace(/&nbsp;|&#160;/gi, " ")
    .replace(/&amp;/gi, "&")
    .replace(/&#39;|&apos;|&#x27;|&rsquo;/gi, "'")
    .replace(/&#x2019;/gi, "'")
    .replace(/\s+/g, " ")
    // TJK writes pool ordinals in uppercase Turkish (BİRİNCİ / İKİNCİ).
    // Normalize with the Turkish locale because JavaScript /i does not
    // reliably fold dotted capital İ to lowercase i.
    .toLocaleLowerCase("tr-TR");
  // Some TJK cards shorten the label to "1. Altılı" / "2. 6'lı"
  // and omit the word "Ganyan". Accept both the full and abbreviated
  // official labels, while requiring a delimiter after the label.
  const match = normalized.match(/(?:^|[^\d])([12])\s*\.?\s*(?:6\s*['’`´]?\s*l[ıi]|altıl[ıi])(?:\s*ganyan)?(?=\s|[(:;,.]|$)/i);
  if (match) return Number(match[1]);
  // Some cards spell out the ordinal instead of using the numeric label.
  if (/\bikinci\s+(?:6\s*['’`´]?\s*l[ıi]|altıl[ıi])(?:\s*ganyan)?\b/i.test(normalized)) return 2;
  if (/\bbirinci\s+(?:6\s*['’`´]?\s*l[ıi]|altıl[ıi])(?:\s*ganyan)?\b/i.test(normalized)) return 1;
  // Some official cards put the number after the bet label:
  // "6'lı Ganyan 1. Koşudan Başlar".
  const reversed = normalized.match(/(?:6\s*['’`´]?\s*l[ıi]|altıl[ıi])\s*ganyan\s*([12])\s*\.?\s*(?:koşu)?/i);
  if (reversed) return Number(reversed[1]);

  // TJK official PDFs often print the first pool simply as
  // "6'LI GANYAN bu koşudan başlar" without the "1." prefix.
  // Do not confuse "KARMA 6'LI GANYAN" with the standard first pool.
  if (!/\bkarma\s+6\s*['’`´]?\s*l[ıi]\s*ganyan/i.test(normalized) &&
      /(?:^|[^\p{L}\d])6\s*['’`´]?\s*l[ıi]\s*ganyan\b/iu.test(normalized)) {
    return 1;
  }
  return null;
}

function cleanCell(value: string): string {
  return value.replace(/<[^>]*>/g, " ").replace(/&nbsp;|&#160;/gi, " ")
    .replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/\s+/g, " ").trim();
}
function parseRaceProgramLegacy(html: string): Race[] {
  const races: Race[] = [];
  const decode = (value: string) => cleanCell(value)
    .replace(/&#(\d+);/g, (_m, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_m, n) => String.fromCodePoint(parseInt(n, 16)));

  // TJK sayfalarında iç içe tablolar bulunabiliyor. Basit
  // /<table>...</table>/ eşleşmesi ilk iç tablo kapanışında kesilir.
  // Bu nedenle tablo sınırlarını derinlik sayacıyla çıkar.
  const tables: { html: string; start: number }[] = [];
  const tokens = /<\/?table\b[^>]*>/gi;
  const stack: number[] = [];
  let token: RegExpExecArray | null;
  while ((token = tokens.exec(html)) !== null) {
    if (/^<table\b/i.test(token[0])) {
      stack.push(token.index);
    } else {
      const tableStart = stack.pop();
      if (tableStart !== undefined) {
        tables.push({ html: html.slice(tableStart, tokens.lastIndex), start: tableStart });
      }
    }
  }

  // En küçük tabloları önce işle; böylece dış tablo içindeki nested
  // tablo satırları aynı koşuya ikinci kez eklenmez.
  tables.sort((a, b) => a.html.length - b.html.length);
  const seenRaceRows = new Set<string>();
  for (const table of tables) {
    const before = html.slice(Math.max(0, table.start - 2600), table.start);
    const headingText = decode(before.replace(/<script\b[\s\S]*?<\/script>/gi, " ")
      .replace(/<style\b[\s\S]*?<\/style>/gi, " "));
    const headingMatches = [...headingText.matchAll(/(\d{1,2})\s*\.?\s*koşu\b/gi)];
    const raceNumber = headingMatches.length ? Number(headingMatches[headingMatches.length - 1][1]) : 0;
    if (!raceNumber) continue;
    const raceHeading = headingMatches.length
      ? headingMatches[headingMatches.length - 1][0].replace(/\s+/g, " ")
      : "Koşu " + raceNumber;
    // TJK marks the 6'lı start AFTER the runner table, not before it.
    // Read the text between this table and the next race heading.
    const afterTableText = decode(html.slice(
      table.start + table.html.length,
      table.start + table.html.length + 2200,
    ).replace(/<script\b[\s\S]*?<\/script>/gi, " ")
      .replace(/<style\b[\s\S]*?<\/style>/gi, " "));
    const sixliMarker = /(?:1|2)\s*\.?\s*6\s*['’]?\s*l[ıi]\s*ganyan[\s\S]{0,220}?bu\s*koşudan\s*başlar/i;
    // Only inspect the area after this race's table. The preceding window
    // may contain the previous sixli's marker and falsely label this race.
    const sixliNumber = getSixliNumber(afterTableText);
    const sixliEvidence = extractSixliEvidence(afterTableText);
    const sixliStart = sixliNumber !== null;

    const rows = [...table.html.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)]
      .map(row => [...row[1].matchAll(/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi)].map(m => decode(m[1])));
    if (rows.length < 2) continue;
    const headerIndex = rows.findIndex(row => {
      const h = row.join(" ").toLocaleLowerCase("tr-TR");
      return /at\s*ismi|at\s*adı|horse\s*name/.test(h) &&
        /(^|\s)(n|no|numara)(\s|$)|jokey|jockey|siklet|kilo|weight/.test(h);
    });
    if (headerIndex < 0) continue;
    const headers = rows[headerIndex].map(h => h.toLocaleLowerCase("tr-TR"));
    const findCol = (...patterns: RegExp[]) => headers.findIndex(h => patterns.some(p => p.test(h)));
    // TJK daily and PDF-summary tables use different headers: "Sıra | At"
    // or "No | At İsmi". Accept both layouts.
    const noCol = findCol(/^n$/, /^no\b/, /numara/, /^sıra$/i, /^sira$/i);
    const nameCol = findCol(/^at$/i, /at\s*ismi/, /at\s*ad[ıi]/, /horse\s*name/);
    const jockeyCol = findCol(/jokey/, /jockey/);
    const weightCol = findCol(/siklet/, /kilo/, /weight/);
    const drawCol = findCol(/^st$/, /start/, /kulvar/);
    const formCol = findCol(/son\s*6/, /son\s*20/, /form/, /last\s*6/);
    const hpCol = findCol(/^hp$/, /handikap/, /\bhnd\b/);
    const oddsCol = findCol(/^gny$/, /ganyan/, /oran/, /\bwin\b/);
    const agfCol = findCol(/^agf$/, /agf/, /\bpsf\b/);
    const runners: Runner[] = [];
    for (const row of rows.slice(headerIndex + 1)) {
      if (row.length < 3) continue;
      const numberCell = noCol >= 0 ? row[noCol] : "";
      const nameCell = nameCol >= 0 ? row[nameCol] : "";
      const numberFromName = nameCell.match(/^\s*(\d{1,2})\s*[.)-]\s*/);
      const numberFromNo = numberCell.match(/^\s*(\d{1,2})\b/);
      const number = Number(numberFromNo?.[1] ?? numberFromName?.[1] ?? "");
      if (!Number.isInteger(number) || number < 1 || number > 99) continue;
      // Some TJK programme rows append equipment codes and their long
      // explanations to the horse-name cell (e.g. "ERSELEFE KG Kapalı gözlük
      // takılacağını ifade eder..."). Keep the horse name only; equipment
      // notes must never be sent to Gemini or displayed as part of a horse name.
      const rawHorseName = nameCell.replace(/^\s*\d{1,2}\s*[.)-]\s*/, "")
        .replace(/\s*\([^)]*\)\s*$/, "").trim();
      const equipmentStart = rawHorseName.split(/\s+/).findIndex((word, index) =>
        index > 0 && /^(KG|DB|SK|K|SG|GKR|OG|AP|YP|TS|H|KGK|DBSK|SKG)$/i.test(word.replace(/[.,]/g, "")));
      const name = (equipmentStart > 0
        ? rawHorseName.split(/\s+/).slice(0, equipmentStart).join(" ")
        : rawHorseName).trim();
      if (!name || !/[A-Za-zÇĞİÖŞÜçğıöşü]{2,}/.test(name)) continue;
      const numeric = (value: string | undefined): number | null => {
        if (!value) return null;
        const cleaned = value.replace("%", "").replace(/\([^)]*\)/g, "").replace(",", ".").replace(/[^0-9.]/g, "");
        const n = Number(cleaned);
        return cleaned && Number.isFinite(n) ? n : null;
      };
      const get = (col: number) => col >= 0 ? row[col] ?? "" : "";
      runners.push({
        number, name,
        jockey: get(jockeyCol) || null,
        weight: get(weightCol) || null,
        draw: get(drawCol) || null,
        recentForm: get(formCol) || null,
        handicap: numeric(get(hpCol)),
        agf: numeric(get(agfCol)),
        odds: numeric(get(oddsCol)),
        raw: row,
      });
    }
    if (runners.length < 1) continue;
    const key = raceNumber + ":" + runners.map(r => r.number + "-" + r.name).join("|");
    if (seenRaceRows.has(key)) continue;
    seenRaceRows.add(key);
    const existing = races.find(r => r.number === raceNumber);
    if (existing) {
      const known = new Set(existing.runners.map(r => r.number));
      existing.runners.push(...runners.filter(r => !known.has(r.number)));
      existing.sixliStart ||= sixliStart;
      existing.sixliNumber ??= sixliNumber;
      existing.sixliEvidence = [...new Set([...(existing.sixliEvidence || []), ...sixliEvidence])];
    } else {
      races.push({
        number: raceNumber,
        title: "Koşu " + raceNumber,
        time: null, distance: null, surface: null, sixliStart, sixliNumber, sixliEvidence, runners,
      });
    }
  }
  return races.sort((a, b) => a.number - b.number);
}
function inspectTjkProgramHtml(html: string): Record<string, unknown> {
  const raceHeadings = [...html.matchAll(/<([a-z0-9]+)\b([^>]*class=["'][^"']*race-no[^"']*["'][^>]*)>([\s\S]*?)<\/\1>/gi)]
    .slice(0, 12).map(m => ({ tag: m[1], text: cleanCell(m[3]).slice(0, 100) }));
  const tableOpenings = [...html.matchAll(/<table\b([^>]*)>/gi)].slice(0, 12)
    .map(m => m[1].replace(/\s+/g, " ").slice(0, 180));
  const firstHorse = html.match(/<td\b([^>]*gunluk-GunlukYarisProgrami-AtAdi[^>]*)>([\s\S]{0,500}?)<\/td>/i);
  const firstNumber = html.match(/<td\b([^>]*gunluk-GunlukYarisProgrami-SiraId[^>]*)>([\s\S]{0,200}?)<\/td>/i);
  const classSamples = [...new Set([...html.matchAll(/class=["']([^"']*gunluk-GunlukYarisProgrami-[^"']*)["']/gi)].map(m => m[1]))].slice(0, 18);
  const raceText = [...html.matchAll(/.{0,50}(?:[0-9]{1,2}\s*\.\s*Koşu|Koşu\s*[0-9]{1,2}).{0,90}/gi)].slice(0, 12).map(m => cleanCell(m[0]));
  const plainText = html.replace(/<script\b[\s\S]*?<\/script>/gi, " ").replace(/<style\b[\s\S]*?<\/style>/gi, " ").replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/g, "&").replace(/&#39;|&apos;/g, "'").replace(/&#(\d+);/g, (_m, n) => String.fromCodePoint(Number(n))).replace(/\s+/g, " ");
  const sixliText = [...plainText.matchAll(/.{0,180}(?:6['’]?lı|6['’]?li|altılı).{0,280}/gi)].slice(0, 16).map(m => m[0].trim());
  return {
    htmlLength: html.length,
    tableCount: (html.match(/<table\b/gi) || []).length,
    tablesorterCount: (html.match(/tablesorter/gi) || []).length,
    gunlukClassCount: (html.match(/gunluk-GunlukYarisProgrami-/gi) || []).length,
    raceHeadings, raceText, sixliText, tableOpenings, classSamples,
    firstHorse: firstHorse ? cleanCell(firstHorse[2]).slice(0, 100) : null,
    firstNumber: firstNumber ? cleanCell(firstNumber[2]).slice(0, 40) : null,
  };
}
function parseRaceProgram(html: string): Race[] {
  // TJK'nin güncel günlük programı header satırı olmayan tablesorter
  // tabloları ve hücrelerde gunluk-GunlukYarisProgrami-* sınıfları kullanır.
  // Önce bu gerçek DOM yapısını oku; eski genel tablo ayrıştırıcısı yedekte kalsın.
  const races: Race[] = [];
  const decode = (value: string) => cleanCell(value)
    .replace(/&#(\d+);/g, (_m, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_m, n) => String.fromCodePoint(parseInt(n, 16)));
  // TJK sometimes nests auxiliary tables inside the runner table (covered by live CI fixtures). A
  // non-greedy </table> match stops at the first nested close tag and
  // silently truncates runner rows / the sixli betting marker. Match table
  // boundaries with a depth counter and keep only complete tablesorter roots.
  const tables: { html: string; index: number }[] = [];
  const tableTokens = /<\/?table\b[^>]*>/gi;
  const tableStack: { index: number; isTablesorter: boolean }[] = [];
  let tableToken: RegExpExecArray | null;
  while ((tableToken = tableTokens.exec(html)) !== null) {
    if (/^<table\b/i.test(tableToken[0])) {
      tableStack.push({
        index: tableToken.index,
        isTablesorter: /class=["'][^"']*tablesorter[^"']*["']/i.test(tableToken[0]),
      });
    } else {
      const opened = tableStack.pop();
      if (opened) {
        const completeTable = html.slice(opened.index, tableTokens.lastIndex);
        // TJK has served programme tables with the horse/runner cell classes
        // intact but without the tablesorter class on the table element.
        // Accept those first-party tables as well; requiring tablesorter here
        // made the parser discard a valid card before examining its cells.
        const hasTjkRunnerCells =
          /gunluk-GunlukYarisProgrami-AtAdi/i.test(completeTable) &&
          /gunluk-GunlukYarisProgrami-SiraId/i.test(completeTable);
        if (opened.isTablesorter || hasTjkRunnerCells) {
          tables.push({ index: opened.index, html: completeTable });
        }
      }
    }
  }
  for (const match of tables) {
    const tableHtml = match.html;
    const beforeStart = Math.max(0, match.index - 12000);
    const before = html.slice(beforeStart, match.index);
    const headings = [...before.matchAll(/<h3\b[^>]*class=["'][^"']*race-no[^"']*["'][^>]*>([\s\S]*?)<\/h3>/gi)];
    const heading = headings.length ? decode(headings[headings.length - 1][1]) : "";
    const numberMatch = heading.match(/(\d{1,2})\s*\.?\s*koşu/i);
    if (!numberMatch) continue;
    const number = Number(numberMatch[1]);
    const configMatch = [...before.matchAll(/<h3\b[^>]*class=["'][^"']*race-config[^"']*["'][^>]*>([\s\S]*?)<\/h3>/gi)].pop();
    const config = configMatch ? decode(configMatch[1]) : "";

    // TJK places the sixli marker in different positions depending on the
    // page layout: before the runner table, inside it, or after it. Inspect
    // the whole current-race section, bounded by adjacent race headings.
    // This catches the marker without borrowing a label from another race.
    const allRaceHeadings = [...html.matchAll(/<h3\b[^>]*class=["'][^"']*race-no[^"']*["'][^>]*>[\s\S]*?<\/h3>/gi)];
    const previousHeading = [...allRaceHeadings].reverse().find(h => h.index! < match.index);
    const nextHeading = allRaceHeadings.find(h => h.index! > match.index);
    const sectionStart = previousHeading?.index ?? beforeStart;
    const sectionEnd = nextHeading?.index ?? Math.min(html.length, match.index + tableHtml.length + 5000);
    const raceSection = html.slice(sectionStart, sectionEnd);
    const raceSectionText = decode(raceSection);
    const sixliNumber = getSixliNumber(raceSectionText) ??
      getSixliNumber(config) ?? getSixliNumber(heading);
    const sixliEvidence = extractSixliEvidence(raceSectionText);
    const sixliStart = sixliNumber !== null;
    const runners: Runner[] = [];
    const rows = [...tableHtml.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)];
    for (const rowMatch of rows) {
      const cells = [...rowMatch[1].matchAll(/<td\b([^>]*)>([\s\S]*?)<\/td>/gi)];
      if (!cells.length) continue;
      const values: Record<string,string> = {};
      for (const cell of cells) {
        // TJK places the data class either on the <td> itself or on a
        // nested <span>/<a>; inspect the complete cell, not only td attributes.
        const cellMarkup = cell[1] + " " + cell[2];
        const key = cellMarkup.match(/gunluk-GunlukYarisProgrami-([A-Za-z0-9]+)/)?.[1];
        if (key) values[key] = decode(cell[2]);
      }
      const number = Number((values.SiraId || "").match(/^\s*(\d{1,2})/)?.[1] || "");
      const name = (values.AtAdi || "").replace(/\s*\(\d+\)\s*/g, " ").trim();
      if (!Number.isInteger(number) || number < 1 || !name || !/[A-Za-zÇĞİÖŞÜçğıöşü]{2,}/.test(name)) continue;
      const numeric = (v?: string): number | null => {
        if (!v) return null;
        const m = v.replace(",", ".").match(/-?\d+(?:\.\d+)?/);
        return m ? Number(m[0]) : null;
      };
      runners.push({
        number, name, jockey: values.JokeAdi || null, weight: values.Kilo || null,
        draw: values.StartId || null, recentForm: values.Son6Yaris || null,
        handicap: numeric(values.Hc), agf: numeric(values.AGFORAN),
        odds: numeric(values.Gny), raw: Object.values(values)
      });
    }
    if (!runners.length) continue;
    races.push({
      number, title: config || ("Koşu " + number),
      time: heading.match(/\b(?:[01]?\d|2[0-3])[:.]\d{2}\b/)?.[0] ?? config.match(/\b(?:[01]?\d|2[0-3])[:.]\d{2}\b/)?.[0] ?? null,
      distance: config.match(/\b\d{3,4}\s*m\b/i)?.[0] ?? null,
      surface: /çim/i.test(config) ? "Çim" : /kum/i.test(config) ? "Kum" : null,
      sixliStart, sixliNumber, sixliEvidence, runners
    });
  }
  const unique = [...new Map(races.map(r => [r.number, r])).values()].sort((a,b)=>a.number-b.number);
  return unique.length ? unique : parseRaceProgramLegacy(html);
}

function scoreRunner(runner: Runner): number {
  let score = 0;
  if (runner.agf !== null) score += Math.min(35, runner.agf * 0.7);
  if (runner.handicap !== null) score += Math.min(25, runner.handicap * 0.25);
  if (runner.odds !== null && runner.odds > 0) score += Math.max(0, 20 - Math.log1p(runner.odds) * 5);
  if (runner.recentForm) {
    const digits = runner.recentForm.match(/[0-9]/g)?.map(Number) ?? [];
    if (digits.length) score += Math.max(0, 20 - digits.slice(0,6).reduce((a,b)=>a+b,0) * 0.5);
  }
  return Math.round(score * 100) / 100;
}
function buildFallbackPick(race: Race): AiPick | null {
  // Gemini yanıt vermezse yalnızca TJK'dan gelen sayısal/form verisi bulunan
  // atlarla şeffaf bir yedek seçim üret. Verisi olmayan atı rastgele seçme.
  const ranked = race.runners
    .map(runner => ({ runner, score: scoreRunner(runner) }))
    .filter(item => item.score > 0)
    .sort((a, b) => b.score - a.score);
  if (ranked.length === 0) return null;
  return {
    raceNumber: race.number,
    horseNumbers: ranked.slice(0, Math.min(2, ranked.length)).map(item => item.runner.number),
    reason: "Gemini bu ayak için geçerli seçim veremedi. Yedek seçim, TJK programında bulunan AGF, handikap, oran ve form verilerinin puanlanmasıyla oluşturuldu; eksik veriler varsayılmadı."
  };
}

type AiPick = { raceNumber: number; horseNumbers: number[]; reason: string; banker?: boolean };
type ResearchSource = { id: string; name: string; url: string; role: string };
type ResearchResult = { id: string; name: string; status: "read" | "unavailable" | "stale_or_unmatched"; excerpt?: string; error?: string };
const RESEARCH_SOURCES: ResearchSource[] = [
  { id: "fanatik_hipodrom", name: "Fanatik Hipodrom", url: "https://www.fanatik.com.tr/at-yarisi", role: "yarış haberleri ve uzman yorumları" },
  { id: "puanli_altili_bulten", name: "Puanlı Altılı Bülten", url: "https://bayganyan.com/puanli-bulten", role: "puanlı bülten ve altılı değerlendirmesi" },
  { id: "ebayi", name: "eBayi", url: "https://ebayi.org/", role: "resmî yarış programı ve bülten" },
  { id: "istinye_ganyan", name: "İstinye Ganyan", url: "https://istinyeganyan.com/ganyan/tahminler/", role: "günlük koşu yorumları ve altılı tahminleri" },
  { id: "altili_ganyan", name: "Altılı Ganyan", url: "https://www.altiliganyan.com/", role: "editör yorumu ve hazır kupon" },
  { id: "hipodrom_hazir_kuponlar", name: "Hipodrom Hazır Kuponlar", url: "https://www.hipodrom.com/", role: "uzman kuponları ve yarış analizleri" },
];
function htmlToResearchText(html: string): string {
  return html.replace(/<script\b[\s\S]*?<\/script>/gi, " ")
    .replace(/<style\b[\s\S]*?<\/style>/gi, " ")
    .replace(/<noscript\b[\s\S]*?<\/noscript>/gi, " ")
    .replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/gi, " ")
    .replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'")
    .replace(/\s+/g, " ").trim();
}
async function fetchResearchSources(date: string, venue: string, races: Race[]): Promise<{ results: ResearchResult[]; context: string }> {
  const [year, month, day] = date.split("-");
  const dateText = day + "." + month + "." + year;
  const venueCore = venue.replace(/\s+(?:ABD|İngiltere|Birleşik Krallık|Avustralya|Güney Afrika|Fransa|Almanya|İrlanda)$/i, "").trim();
  const normalizedVenue = venueCore.toLocaleLowerCase("tr-TR");
  const horseNames = [...new Set(races.flatMap(r => r.runners.map(h => h.name))
    .filter(name => name.length >= 4))];
  const results = await Promise.all(RESEARCH_SOURCES.map(async source => {
    try {
      const base = new URL(source.url);
      const headers = {
        Accept: "text/html,application/xhtml+xml",
        "User-Agent": "Mozilla/5.0 (compatible; AltiliGanyanBul/1.0)",
        "Accept-Language": "tr-TR,tr;q=0.9",
      };
      const fetchPage = async (url: string) => {
        const response = await fetch(url, { headers, redirect: "follow", signal: AbortSignal.timeout(7000) });
        if (!response.ok) return "";
        return await response.text();
      };
      const homeHtml = await fetchPage(base.toString());
      if (!homeHtml) return { id: source.id, name: source.name, status: "unavailable" as const, error: "Ana sayfa erişilemedi" };
      const candidates = [...homeHtml.matchAll(/href\s*=\s*["']([^"'#]+)["']/gi)]
        .map(m => { try { return new URL(m[1], base).toString(); } catch { return ""; } })
        .filter(url => {
          if (!url) return false;
          try {
            const u = new URL(url);
            return u.hostname === base.hostname &&
              /bulten|program|tahmin|kupon|yar[iı]s|race|gunluk|g[uü]n[uü]n/i.test(u.pathname + u.search);
          } catch { return false; }
        });
      const pages = [...new Set([base.toString(), ...candidates])].slice(0, 4);
      const pageHtml = await Promise.all(pages.slice(1).map(fetchPage));
      // Evidence must coexist on ONE page. Combining a home page date,
      // another venue page and unrelated horse names can create a false match.
      const pageTexts = [homeHtml, ...pageHtml].map(htmlToResearchText)
        .filter(text => text.length >= 120);
      if (!pageTexts.length) return { id: source.id, name: source.name, status: "unavailable" as const, error: "Okunabilir içerik bulunamadı" };
      const monthName = ["ocak","şubat","mart","nisan","mayıs","haziran","temmuz","ağustos","eylül","ekim","kasım","aralık"][Number(month)-1];
      const evidence = pageTexts.map(text => {
        const normalized = text.toLocaleLowerCase("tr-TR");
        const hasDate = text.includes(dateText) || text.includes(date) ||
          normalized.includes(day + " " + monthName + " " + year);
        const hasVenue = normalized.includes(normalizedVenue);
        const matchedHorses = horseNames.filter(name => normalized.includes(name.toLocaleLowerCase("tr-TR")));
        return { text, normalized, hasDate, hasVenue, matchedHorses };
      }).filter(item => item.hasDate && item.hasVenue && item.matchedHorses.length >= 2)
        .sort((a, b) => b.matchedHorses.length - a.matchedHorses.length);
      const best = evidence[0];
      const verifiedMatch = Boolean(best);
      let excerpt = "";
      if (best) {
        const positions = best.matchedHorses.slice(0, 3)
          .map(name => best.normalized.indexOf(name.toLocaleLowerCase("tr-TR")));
        const start = Math.max(0, Math.min(...positions) - 1200);
        excerpt = best.text.slice(start, start + 8000);
      }
      return {
        id: source.id, name: source.name,
        status: verifiedMatch ? "read" as const : "stale_or_unmatched" as const,
        excerpt: excerpt || undefined,
        error: verifiedMatch ? undefined : "Tek bir sayfada aynı tarih, hipodrom ve en az iki TJK at adı birlikte doğrulanamadı.",
      };
    } catch (error) {
      return { id: source.id, name: source.name, status: "unavailable" as const,
        error: error instanceof Error ? error.message : "Kaynak okunamadı" };
    }
  }));
  const context = results.filter(r => r.status === "read" && r.excerpt)
    .map(r => "KAYNAK: " + r.name + "\n" + r.excerpt).join("\n\n").slice(0, 30000);
  return { results: results.map(({ excerpt, ...meta }) => meta), context };
}
async function getAiPicks(env: Env, date: string, venue: string, races: Race[], researchContext: string, scenario: RiskScenario, analysisMode: "sixli" | "all" = "sixli"): Promise<AiPick[] | null> {
  if (!env.GEMINI_API_KEY) return null;
  const model = getGeminiModel(env);
  const raceData = races.map((race) => ({
    raceNumber: race.number,
    title: race.title,
    runners: race.runners.map((horse) => ({
      number: horse.number, name: horse.name, jockey: horse.jockey,
      weight: horse.weight, handicap: horse.handicap, agf: horse.agf,
      odds: horse.odds, recentForm: horse.recentForm
    }))
  }));
  const prompt = [
    "Türkiye ve yurt dışı at yarışlarını analiz eden temkinli bir yarış analisti gibi davran.",
    "TJK resmi programı atların ve koşu numaralarının tek doğruluk kaynağıdır; sadece listelenen at numaralarını seç.",
    "Türkiye'deki yarış merkezleri sabit bir il listesiyle sınırlandırılmaz; o gün TJK'nin yayımladığı bütün merkez ve koşuları ayrı ayrı değerlendir.",
    "Yabancı yarışlarda TEK veri kaynağın TJK resmi günlük programıdır. Harici tahmin sitesi veya başka veri kaynağı KULLANMA. TJK'da bulunmayan veriyi uydurma; eksik alanı bilinmiyor olarak bırak.",
    "Yerli ve yabancı tüm yarışlarda tek veri kaynağın TJK resmi günlük programıdır. Başka yarış sitesi, bülten veya harici veri kaynağı kullanma.",
    "Yerli kaynaklarda ortak favorileri, ayrışan seçimleri, banker önerilerini ve sürprizleri ayır. Aynı içeriğin kopyalanması bağımsız teyit değildir.",
    "Kupon risk stratejisi: safe güçlü favori/veri güveni; balanced favori-sürpriz dengesi; surprise gerekçeli yüksek oranlı alternatiflere daha fazla ağırlık. Sırf farklı olsun diye zayıf at seçme.",
    "Favori dışında sürpriz adaylarını da araştır: form, sınıf, pist/mesafe uyumu, kilo, kulvar ve doğrulanmış jokey/at performansını tart. Sürpriz seçimi gerekçeli olsun; sırf farklı olsun diye zayıf at ekleme.",
    "TJK programında bulunmayan at, jokey, oran, form veya koşu bilgisini uydurma; eksik alanı bilinmiyor olarak bırak.",
    analysisMode === "all" ? "Programdaki HER koşuyu ayrı ayrı analiz et. Her koşu için 1-3 at öner; favori ve sürpriz adaylarını gerekçelendir, güven düzeyini belirt. Altılıyla sınırlama; altılı dışında kalan koşuları da mutlaka dahil et. Sadece bu TJK programında listelenen koşu numaralarını döndür." : "Altılı altı ayağın her biri için 1-6 at seç. Bir ayakta tek bir at açık biçimde öne çıkıyorsa ve TJK verileri bunu güçlü şekilde destekliyorsa yalnızca o atı seç; sırf kuponu büyütmek için yanına at ekleme. Böyle bir tek at seçimini banker:true olarak işaretle. Tek atı ancak belirgin üstünlük ve yeterli veri varsa kullan; emin değilsen birden fazla at seç. Her ayak için favori/sürpriz dengesini ve veri güvenini gerekçede belirt. Veri yetersizse bunu açıkça yaz.",
    'Yalnızca JSON: {"picks":[{"raceNumber":1,"horseNumbers":[1],"banker":true,"reason":"kısa gerekçe"}]}. Banker yalnızca gerçekten güçlü tek at varsa true olsun.',
    JSON.stringify({ date, venue, riskScenario: scenario, officialTjkRaces: raceData, externalResearch: "" })
  ].join("\n\n");
  const endpoint = "https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(model) + ":generateContent?key=" + encodeURIComponent(env.GEMINI_API_KEY);
  const payload = JSON.stringify({
    contents: [{ role: "user", parts: [{ text: prompt }] }],
    generationConfig: { temperature: 0.2, responseMimeType: "application/json", maxOutputTokens: 8192 }
  });
  let response: Response | null = null;
  let lastFailure = "";
  // Google may temporarily return 429/5xx for larger multi-race prompts.
  // Retry transient failures with bounded backoff and preserve the provider detail.
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      response = await fetch(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: payload,
        signal: AbortSignal.timeout(50000)
      });
      if (response.ok) break;
      const detail = (await response.text()).slice(0, 1200);
      lastFailure = "Gemini API HTTP " + response.status + (detail ? ": " + detail : "");
      if (![429, 500, 502, 503, 504].includes(response.status) || attempt === 2) {
        throw new Error(lastFailure);
      }
    } catch (error) {
      lastFailure = error instanceof Error ? error.message : "Gemini bağlantı hatası";
      if (attempt === 2 || (!/timeout|network|fetch failed|HTTP (429|500|502|503|504)/i.test(lastFailure))) {
        throw new Error(lastFailure);
      }
    }
    await new Promise(resolve => setTimeout(resolve, 1200 * (attempt + 1)));
  }
  if (!response?.ok && /HTTP 503|HTTP 429|HTTP 502|HTTP 504/.test(lastFailure) && model !== "gemini-2.5-flash") {
    const fallbackModel = "gemini-3.8-flash";
    const fallbackEndpoint = "https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(fallbackModel) + ":generateContent?key=" + encodeURIComponent(env.GEMINI_API_KEY);
    const fallbackResponse = await fetch(fallbackEndpoint, {
      method: "POST", headers: { "Content-Type": "application/json" }, body: payload,
      signal: AbortSignal.timeout(50000)
    });
    if (fallbackResponse.ok) response = fallbackResponse;
    else lastFailure += " | " + fallbackModel + " HTTP " + fallbackResponse.status + ": " + (await fallbackResponse.text()).slice(0, 800);
  }
  if (!response?.ok) throw new Error(lastFailure || "Gemini yanıt vermedi.");
  const result = await response.json() as { candidates?: { content?: { parts?: { text?: string }[] } }; promptFeedback?: { blockReason?: string } };
  const content = result.candidates?.[0]?.content?.parts?.map(p => p.text || "").join("");
  if (!content) throw new Error("Gemini boş yanıt verdi.");
  const parsed = JSON.parse(content) as { picks?: AiPick[] };
  if (!Array.isArray(parsed.picks)) throw new Error("Gemini yanıt biçimi geçersiz.");
  const validated: AiPick[] = [];
  for (const pick of parsed.picks) {
    const race = races.find(r => r.number === pick.raceNumber);
    if (!race || !Array.isArray(pick.horseNumbers)) continue;
    const numbers = [...new Set(pick.horseNumbers.map(Number).filter(n => race.runners.some(h => h.number === n)))].slice(0, 3);
    if (numbers.length) validated.push({ raceNumber: race.number, horseNumbers: numbers, banker: pick.banker === true && numbers.length === 1, reason: String(pick.reason || "Verilen yarış verilerine göre değerlendirildi.").slice(0, 240) });
  }
  return validated.length ? validated : null;
}
async function extractTjkPdfLines(bytes: Uint8Array): Promise<string[]> {
  const signatureWindow = new TextDecoder("latin1").decode(bytes.slice(0, 1024));
  if (bytes.length < 1000 || !/%PDF-[0-9.]+/.test(signatureWindow)) return [];
  try {
    const { items } = await extractTextItems(bytes);
    const lines: string[] = [];
    for (const page of items) {
      // TJK's full daily programme PDF uses two independent vertical columns.
      // Sorting the whole page by Y first interleaves both race cards, attaching
      // a sixli marker from the right column to a race in the left column.
      // Detect the widest horizontal gutter and parse each column separately.
      const byX = [...page].sort((a, b) => a.x - b.x);
      let splitAt: number | null = null;
      let widestGap = 0;
      for (let i = 0; i < byX.length - 1; i++) {
        const gap = byX[i + 1].x - (byX[i].x + Math.max(0, byX[i].width || 0));
        if (gap > widestGap && gap >= 55) {
          const leftCount = i + 1;
          const rightCount = byX.length - leftCount;
          if (leftCount >= 20 && rightCount >= 20) {
            widestGap = gap;
            splitAt = (byX[i].x + Math.max(0, byX[i].width || 0) + byX[i + 1].x) / 2;
          }
        }
      }
      const columns = splitAt === null
        ? [page]
        : [page.filter(item => item.x < splitAt), page.filter(item => item.x >= splitAt)];
      for (const column of columns) {
        // Sorting once and grouping adjacent Y coordinates avoids the former
        // groups.find() scan for every PDF text item (quadratic CPU on full cards).
        const ordered = [...column].sort((a, b) => b.y - a.y || a.x - b.x);
        const groups: { y: number; parts: { x: number; text: string }[] }[] = [];
        for (const item of ordered) {
          const value = String(item.str || "").trim();
          if (!value) continue;
          let group = groups[groups.length - 1];
          if (!group || Math.abs(group.y - item.y) >= 4.5) {
            group = { y: item.y, parts: [] };
            groups.push(group);
          }
          group.parts.push({ x: item.x, text: value });
        }
        for (const group of groups) {
          group.parts.sort((a, b) => a.x - b.x);
          const line = group.parts.map(p => p.text).join(" ").replace(/\\s+/g, " ").trim();
          if (line) lines.push(line);
        }
      }
    }
    return lines;
  } catch {
    return [];
  }
}
export function parseTjkPdfLines(lines: string[]): Race[] {
  const races: Race[] = [];
  let current: Race | null = null;
  let pendingSixliNumber: number | null = null;
  let pendingSixliEvidence: string[] = [];
  const equipment = /^(KG|DB|SK|K|SG|GKR|OG|AP|YP|TS|H|KGK|DBSK|SKG)$/i;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    // PDF text extraction may place the race number and the word "Koşu"
    // on adjacent positioned lines. Inspect a short forward window as well
    // as the current line so a split heading cannot silently drop a whole race.
    const headingWindow = lines.slice(i, Math.min(lines.length, i + 3)).join(" ");
    // Current TJK resmiprogram PDFs use headings such as "1 2 YŞ. İNGİLİZLER"
    // instead of the older explicit "1. Koşu" heading.
    const heading = line.match(/(?:^|\s)(?:Race\s*)?(\d{1,2})\s*\.?\s*(?:Koşu|Race)\b/i) ||
      headingWindow.match(/(?:^|\s)(?:Race\s*)?(\d{1,2})\s*\.?\s*(?:Koşu|Race)\b/i) ||
      // TJK PDF text extraction may split the age/class heading across lines.
      line.match(/(?:^|\s)(\d{1,2})\s+\d{1,2}\s+(?:Y[ŞK]|YAŞ|YAŞLI)\s*\.?/i) ||
      headingWindow.match(/(?:^|\s)(\d{1,2})\s+\d{1,2}\s+(?:Y[ŞK]|YAŞ|YAŞLI)\s*\.?/i)
    if (heading) {
      const n = Number(heading[1]);
      // A split heading can be recognized again on the following extracted
      // line. Do not close/re-open the same race or duplicate its card.
      if (current?.number === n) continue;
      if (current && current.runners.length) races.push(current);
      current = {
        number: n, title: "Koşu " + n,
        time: line.match(/\b\d{1,2}[:.]\d{2}\b/)?.[0] ?? null,
        distance: null, surface: null,
        sixliStart: pendingSixliNumber !== null,
        sixliNumber: pendingSixliNumber,
        sixliEvidence: [...pendingSixliEvidence], runners: [],
      };
      pendingSixliNumber = null;
      pendingSixliEvidence = [];
      const headingSixli = getSixliNumber(line);
      if (headingSixli !== null) {
        current.sixliNumber = headingSixli;
        current.sixliStart = true;
      }
      continue;
    }
    // On TJK's full PDF, the "6'lı Ganyan bu koşudan başlar" banner is
    // sometimes emitted between race tables, before the next race heading.
    // Preserve that official marker and attach it to the next race card.
    if (!current) {
      const markerWindow = lines.slice(i, Math.min(lines.length, i + 5)).join(" ");
      const marker = getSixliNumber(markerWindow);
      if (marker !== null) {
        pendingSixliNumber = marker;
        pendingSixliEvidence = [...new Set([...pendingSixliEvidence, ...extractSixliEvidence(markerWindow)])];
      }
      continue;
    }

    // Keep the exact TJK marker text for Gemini's programme-level interpretation.
    // The model may classify a marker, but it cannot invent one without this evidence.
    const markerWindow = lines.slice(i, Math.min(lines.length, i + 6)).join(" ");
    const lineEvidence = extractSixliEvidence(markerWindow);
    if (lineEvidence.length) {
      current.sixliEvidence = [...new Set([...(current.sixliEvidence || []), ...lineEvidence])];
    }

    // PDF text extraction may split the bet label across several positioned
    // text fragments. Inspect a short window, bounded to this active race and
    // stop before a new race heading so evidence cannot leak between races.
    const markerOnLine = getSixliNumber(line);
    const row = line.match(/^\s*(\d{1,2})(?:\s*\(\d{1,2}\))?\s*\.\s*(.+)$/) ||
      line.match(/^\s*(\d{1,2})(?:\s*\(\d{1,2}\))?\s+(.+)$/) ||
      // Some extracted items join the runner number to its name (e.g. 13MUŞUN).
      line.match(/^\s*(\d{1,2})([A-ZÇĞİÖŞÜ][^0-9].*)$/);
    const markerNumber = markerOnLine ?? (!row ? getSixliNumber(markerWindow) : null);
    if (markerNumber !== null) {
      current.sixliNumber = markerNumber;
      current.sixliStart = true;
      if (!row) continue;
    }

    if (!row) continue;
    const number = Number(row[1]);
    if (number < 1 || number > 30 || current.runners.some(h => h.number === number)) continue;
    const words = row[2].trim().split(/\s+/);
    let boundary = words.findIndex((word, index) => index > 0 && (equipment.test(word.replace(/[.,]/g, "")) || /^\d{1,2}(?:y|yo|yr|yrs|a|age)(?:\b|$)/i.test(word)));
    if (boundary < 1) boundary = words.findIndex((word, index) => index > 0 && /^\d{2}(?:[,.]\d)?$/.test(word));
    if (boundary < 1) continue;
    const nameParts = words.slice(0, boundary);
    const personStart = nameParts.findIndex((word, index) => index > 0 && /^[A-ZÇĞİÖŞÜ]\.[A-ZÇĞİÖŞÜ][A-ZÇĞİÖŞÜ'-]*$/i.test(word));
    const name = (personStart > 0 ? nameParts.slice(0, personStart) : nameParts).join(" ").replace(/[|·]+$/g, "").trim();
    if (name.length < 2 || !/[A-Za-zÇĞİÖŞÜçğıöşü]/.test(name)) continue;
    const weightMatch = line.match(/\b(4[0-9]|5[0-9]|6[0-9])([,.]\d)?\b/);
    current.runners.push({
      number, name, jockey: null,
      weight: weightMatch ? (weightMatch[1] + (weightMatch[2] || "")).replace(",", ".") : null,
      draw: null, recentForm: null, handicap: null, agf: null, odds: null, raw: [line],
    });
  }
  if (current && current.runners.length) races.push(current);
  return races.filter(race => race.runners.length > 0).sort((a, b) => a.number - b.number);
}

function validateTjkPdfResponse(response: Response, bytes: Uint8Array, source: string): void {
  const contentType = (response.headers.get("content-type") || "").toLowerCase();
  if (!response.ok) {
    throw new Error(source + ": PDF HTTP " + response.status);
  }
  if (!contentType.includes("application/pdf")) {
    throw new Error(source + ": PDF olmayan Content-Type (" + (contentType || "missing") + ")");
  }
  if (bytes.length < 1024) {
    throw new Error(source + ": PDF çok küçük/boş (" + bytes.length + " byte)");
  }
  const header = new TextDecoder("latin1").decode(bytes.slice(0, 1024));
  if (!/%PDF-[0-9.]+/.test(header)) {
    throw new Error(source + ": %PDF- imzası bulunamadı");
  }
}

async function parseTjkPdfBytes(bytes: Uint8Array): Promise<Race[]> {
  // Keep one PDF.js pass per document: Workers have a strict CPU budget and
  // running a second full extraction pass can terminate the request (1102).
  if (bytes.length < 1024 || !/%PDF-[0-9.]+/.test(new TextDecoder("latin1").decode(bytes.slice(0, 1024)))) {
    throw new Error("PDF ayrıştırılmadı: imza geçersiz veya dosya boş.");
  }
  return parseTjkPdfLines(await extractTjkPdfLines(bytes));
}

async function fetchAndParseTjkPdf(venue: Venue): Promise<Race[]> {
  if (!venue.programPdfUrl) return [];
  const original = venue.programPdfUrl;
  // TJK's current daily official programme is published under resmiprogram.
  // If that PDF has no usable text layer, fall back to the date-matched legacy
  // full programme and then the compact archive. Never reuse a fixed-day URL.
  const resmiMatch = original.match(/\/resmiprogram\/(\d{4})\/(\d{8})-resmi-program-([^/]+)\.pdf(?:[?#].*)?$/i);
  const archiveFallbacks: string[] = [];
  if (resmiMatch) {
    const [, year, yyyymmdd, encodedVenue] = resmiMatch;
    const venueName = decodeURIComponent(encodedVenue);
    const fileDate = yyyymmdd.slice(6, 8) + "." + yyyymmdd.slice(4, 6) + "." + year;
    const archiveBase = "https://medya-cdn.tjk.org/raporftp/TJKPDF/" + year + "/" +
      year + "-" + yyyymmdd.slice(4, 6) + "-" + yyyymmdd.slice(6, 8) + "/";
    const archiveName = fileDate + "-" + encodeURIComponent(venueName) + "-GunlukYarisProgrami-TR.pdf";
    archiveFallbacks.push(
      archiveBase + "PDF/GunlukYarisProgrami/" + archiveName,
      archiveBase + "PDFOzet/GunlukYarisProgrami/" + archiveName,
    );
  }
  const candidates = [original, ...archiveFallbacks,
    original.replace("/PDF/GunlukYarisProgrami/", "/PDFOzet/GunlukYarisProgrami/").replace(/\.pdf$/i, "-TR.pdf"),
  ].filter((value, index, all) => all.indexOf(value) === index);
  const parsedVariants: Race[][] = [];
  for (const pdfUrl of candidates) {
    try {
      const response = await fetch(pdfUrl, {
        headers: { Accept: "application/pdf", "User-Agent": "Mozilla/5.0 (compatible; AltiliGanyanBul/1.0)" },
        signal: AbortSignal.timeout(12000),
      });
      if (!response.ok) {
        console.warn("[tjk-pdf]", pdfUrl, "HTTP", response.status);
        continue;
      }
      const contentType = response.headers.get("content-type") || "";
      const bytes = new Uint8Array(await response.arrayBuffer());
      try {
        validateTjkPdfResponse(response, bytes, pdfUrl);
      } catch (validationError) {
        console.warn("[tjk-pdf]", validationError instanceof Error ? validationError.message : String(validationError));
        continue;
      }
      const parsed = parseTjkPdfLines(await extractTjkPdfLines(bytes));
      if (parsed.length) {
        parsedVariants.push(parsed);
        // Stop at the first PDF that yields real race cards to stay within the
        // Workers CPU budget. Current official resmiprogram is first; the
        // date-matched full archive and compact archive are compatibility fallbacks.
        break;
      }
    } catch { /* Try the next official TJK PDF variant. */ }
  }
  // Merge source-parsed runners only; never synthesize a race or a horse.
  const merged = new Map<number, Race>();
  for (const variant of parsedVariants) {
    for (const race of variant) {
      const existing = merged.get(race.number);
      if (!existing) {
        merged.set(race.number, { ...race, runners: [...race.runners], sixliEvidence: [...(race.sixliEvidence || [])] });
        continue;
      }
      const runnerMap = new Map(existing.runners.map(runner => [runner.number, runner]));
      for (const runner of race.runners) {
        const previous = runnerMap.get(runner.number);
        if (!previous || runner.raw.join(" ").length > previous.raw.join(" ").length) runnerMap.set(runner.number, runner);
      }
      existing.runners = [...runnerMap.values()].sort((a, b) => a.number - b.number);
      existing.sixliEvidence = [...new Set([...(existing.sixliEvidence || []), ...(race.sixliEvidence || [])])];
      if (existing.sixliNumber == null && race.sixliNumber != null) {
        existing.sixliNumber = race.sixliNumber;
        existing.sixliStart = true;
      }
    }
  }
  return [...merged.values()].sort((a, b) => a.number - b.number);
}
async function enrichVenueProgram(venue: Venue): Promise<Venue> {
  if (venue.programPdfUrl) return venue;
  try {
    const response = await fetch(venue.url, {
      headers: {
        Accept: "text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.8",
        "User-Agent": "Mozilla/5.0 (compatible; AltiliGanyanBul/1.0)",
        Referer: "https://www.tjk.org/",
      },
      signal: AbortSignal.timeout(9000),
    });
    if (response.ok && !/pdf/i.test(response.headers.get("content-type") || "")) {
      const html = await response.text();
      const hrefs = [...html.matchAll(/\\bhref\\s*=\\s*["']([^"']+)["']/gi)].map(m => m[1].replace(/&amp;/gi, "&"));
      const pdf = hrefs.map(href => { try { return new URL(href, venue.url).toString(); } catch { return ""; } })
        .find(value => value && /\\.pdf(?:[?#]|$)/i.test(value) && /GunlukYarisProgrami|YarisProgrami/i.test(value));
      if (pdf) return { ...venue, programPdfUrl: pdf };
    }
  } catch { /* The official CDN is the next source. */ }

  if (isDomesticVenue(venue.name)) {
    const dateMatch = venue.url.match(/[?&]QueryParameter_Tarih=(\\d{2}\\/\\d{2}\\/\\d{4})/i);
    const isoDate = dateMatch ? normalizeTjkDateInput(dateMatch[1]) : null;
    if (isoDate) {
      for (const candidate of buildTjkOfficialPdfUrls(isoDate, venue.name)) {
        if (await probeOfficialTjkPdf(candidate)) return { ...venue, programPdfUrl: candidate, url: candidate };
      }
    }
  }
  return venue;
}
export default {
export default {
  async scheduled(_controller: ScheduledController, env: Env, ctx: ExecutionContext): Promise<void> {
    const date = getIstanbulDateISO();
    ctx.waitUntil(syncTjkProgrammeToD1(env, date).then((result) => {
      console.log("[tjk-sync]", JSON.stringify({ date, ...result }));
    }).catch((error) => {
      console.error("[tjk-sync-failed]", date, error instanceof Error ? error.message : String(error));
    }));
  },
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });

    if (path === "/privacy-policy" || path === "/privacy-policy.html") {
      if (request.method !== "GET") return new Response("Method not allowed", { status: 405 });
      return new Response(PRIVACY_POLICY_HTML, {
        headers: {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "public, max-age=300",
          "X-Content-Type-Options": "nosniff",
        },
      });
    }

    if (path === "/health") return request.method === "GET"
      ? json({ ok: true, service: "altili-ganyan-bul", status: "healthy", d1BindingConfigured: Boolean(env.DB), d1Status: env.DB ? "D1_BINDING_PRESENT_BUT_STORE_NOT_CONFIGURED" : "BLOCKED_NO_D1_BINDING", diagnostics: { cacheHit: null, attempts: [] }, timestamp: new Date().toISOString() })
      : json({ ok: false, error: "Method not allowed" }, 405);

    if (path === "/api/ai-check") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      if (!env.GEMINI_API_KEY) {
        return json({ ok: false, aiConnected: false, error: "GEMINI_API_KEY_MISSING", message: "Cloudflare Worker Secret olarak GEMINI_API_KEY tanımlanmamış." }, 503);
      }
      let model = getGeminiModel(env);
      const startedAt = Date.now();
      try {
        const checkPayload = JSON.stringify({
          contents: [{ role: "user", parts: [{ text: "Bağlantı testi. Yalnızca OK yaz." }] }],
          generationConfig: { temperature: 0, maxOutputTokens: 8 }
        });
        let response = await fetch("https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(model) + ":generateContent?key=" + encodeURIComponent(env.GEMINI_API_KEY), {
          method: "POST", headers: { "Content-Type": "application/json" }, body: checkPayload,
          signal: AbortSignal.timeout(15000)
        });
        if (!response.ok && [429, 500, 502, 503, 504].includes(response.status) && model !== "gemini-2.5-flash") {
          await response.text();
          model = "gemini-2.5-flash";
          response = await fetch("https://generativelanguage.googleapis.com/v1beta/models/" + encodeURIComponent(model) + ":generateContent?key=" + encodeURIComponent(env.GEMINI_API_KEY), {
            method: "POST", headers: { "Content-Type": "application/json" }, body: checkPayload,
            signal: AbortSignal.timeout(15000)
          });
        }
        if (!response.ok) {
          const detail = (await response.text()).slice(0, 800);
          return json({ ok: false, aiConnected: false, model, httpStatus: response.status, error: "GEMINI_API_ERROR", detail, latencyMs: Date.now() - startedAt }, 502);
        }
        const result = await response.json() as { candidates?: { content?: { parts?: { text?: string }[] } }[] };
        const answer = result.candidates?.[0]?.content?.parts?.map(part => part.text || "").join("").trim() || "";
        if (!answer) return json({ ok: false, aiConnected: false, model, error: "GEMINI_EMPTY_RESPONSE", latencyMs: Date.now() - startedAt }, 502);
        return json({ ok: true, aiConnected: true, model, response: answer, latencyMs: Date.now() - startedAt, timestamp: new Date().toISOString() });
      } catch (error) {
        return json({ ok: false, aiConnected: false, model, error: "GEMINI_CONNECTION_FAILED", message: error instanceof Error ? error.message : "Gemini bağlantısı kurulamadı." }, 502);
      }
    }

    if (path === "/api/status") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      const aiConfigured = Boolean(env.GEMINI_API_KEY);
      return json({
        ok: true, service: "altili-ganyan-bul",
        providerConfigured: true,
        tjkSource: "TJK official daily race programme",
        tjkSourceConfigured: true,
        aiConfigured,
        couponEnabled: aiConfigured,
        publicSourceAvailable: true,
        predictionsEnabled: aiConfigured,
        source: "TJK official daily race programme",
        aiProvider: "Google Gemini", aiModel: getGeminiModel(env),
        message: aiConfigured
          ? "Gemini anahtarı tanımlı. TJK programı ve altılı başlangıcı her istekte ayrıca doğrulanır."
          : "TJK resmi program bağlantısı tanımlı; ancak Gemini API anahtarı eksik. Yapay zekâ kuponu şu anda üretilemez.",
        timestamp: new Date().toISOString(),
      });
    }

    if (path === "/api/races") {
      if (request.method !== "GET") return json({ ok: false, error: "Method not allowed" }, 405);
      const isoDate = url.searchParams.get("date") ?? getIstanbulDateISO();
      const tjkDate = dateToTjk(isoDate);
      if (!tjkDate) return json({ ok: false, error: "date must be a valid YYYY-MM-DD date" }, 400);
      try {
        const venues = await getTjkVenues(tjkDate, env);
        const requestedId = url.searchParams.get("venueId");
        const sixliOnly = url.searchParams.get("sixliOnly") === "1";
        // The mobile venue picker must show only meetings with a fully
        // validated six-leg programme, not every TJK-listed meeting.
        let eligibleVenues = venues;
        if (!requestedId && sixliOnly) {
          // Do not parse every meeting PDF concurrently: TJK cards are large and
          // ten parallel PDF parses can exceed Cloudflare Workers' memory limit
          // (Error 1102). Process one meeting at a time and retain only verified
          // sixli programmes for the picker.
          eligibleVenues = [];
          const venueDiagnostics: Array<Record<string, unknown>> = [];
          for (const venue of venues) {
            const status = await getVenueRaceStatus(venue, isoDate, env);
            if (status.hasSixliProgram) eligibleVenues.push(status);
            venueDiagnostics.push({
              venue: venue.name, venueId: venue.id, raceCount: status.raceCount,
              runnerCount: status.runnerCount, hasSixliProgram: status.hasSixliProgram,
              pdfUrl: status.programPdfUrl ?? null, dataError: status.dataError ?? null,
              races: status.raceSummary ?? null,
              diagnostics: status.diagnostics,
            });
          }
          if (!eligibleVenues.length) {
            return json({
              ok: false, source: "TJK", date: isoDate, error: "TJK_PROGRAM_PARSE_FAILED",
              message: "TJK hipodromları bulundu ancak hiçbirinin koşu/at/altılı verisi doğrulanamadı.",
              venueCount: venues.length, diagnostics: venueDiagnostics,
            }, 503);
          }
        }
        let selected = requestedId ? venues.filter(v => v.id === requestedId) : eligibleVenues;
        if (!requestedId) {
          // Return the official venue list immediately. Scanning every meeting
          // and downloading each PDF here made the home screen time out.
          // Detailed race parsing happens only after the user selects a venue.
          selected = selected.map(venue => ({
            ...venue,
            hasUpcomingRaces: false,
            hasPastRaces: false,
            nextRaceTime: null,
            upcomingRaceCount: 0,
          }));
        }
        if (requestedId && selected.length === 0) return json({ ok: false, source: "TJK", date: isoDate, error: "VENUE_NOT_IN_TJK_PROGRAM", message: "Seçilen merkez bu tarihte TJK programında bulunmuyor." }, 404);
        let races: Race[] = [];
        let comparison: RaceSourceComparison = buildRaceSourceComparison([], []);
        if (requestedId) {
          try {
            races = await getTjkRacesFromD1(isoDate, selected[0].id, env);
            comparison = raceSourceComparisons.get(raceSourceComparisonKey(selected[0])) ?? buildRaceSourceComparison(races, []);
            races = await inferSixliStartsWithGemini(env, isoDate, selected[0].name, races);
            if (!races.length) {
              let diagnostics: Record<string, unknown> = {
                requestedUrl: selected[0].url,
                finalUrl: null,
                status: null,
                redirected: null,
                contentType: null,
                htmlLength: 0,
                raceBlocksFound: 0,
                horseRowsFound: 0,
                foreignTracksFound: venues.filter(v => !isDomesticVenue(v.name)).length,
                htmlSnippet: "",
                pdfUrl: selected[0].programPdfUrl ?? null,
                pdfStatus: null,
                pdfContentType: null,
                startsWithPdfHeader: false,
              };
              // One bounded diagnostic fetch: expose response metadata and a
              // short sanitized excerpt, never cookies, auth headers or full HTML.
              try {
                const probe = await fetch(selected[0].url, {
                  headers: {
                    Accept: "text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.8",
                    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36",
                    "Accept-Language": "tr-TR,tr;q=0.9,en;q=0.7",
                    Referer: "https://www.tjk.org/",
                    "Cache-Control": "no-cache",
                  },
                  signal: AbortSignal.timeout(10000),
                });
                diagnostics.finalUrl = probe.url;
                diagnostics.status = probe.status;
                diagnostics.redirected = probe.redirected;
                diagnostics.contentType = probe.headers.get("content-type") || "";
                if (/pdf/i.test(String(diagnostics.contentType))) {
                  const bytes = new Uint8Array(await probe.arrayBuffer());
                  diagnostics.pdfUrl = probe.url;
                  diagnostics.pdfStatus = probe.status;
                  diagnostics.pdfContentType = diagnostics.contentType;
                  diagnostics.startsWithPdfHeader = new TextDecoder("latin1").decode(bytes.slice(0, 8)).startsWith("%PDF-");
                } else {
                  const html = await probe.text();
                  diagnostics.htmlLength = html.length;
                  diagnostics.raceBlocksFound = (html.match(/(?:race-no|koşu\s*\d|\d+\s*\.\s*koşu)/gi) || []).length;
                  diagnostics.horseRowsFound = (html.match(/gunluk-GunlukYarisProgrami-AtAdi|<tr\b/gi) || []).length;
                  diagnostics.foreignTracksFound = Math.max(
                    Number(diagnostics.foreignTracksFound || 0),
                    (html.match(/(?:Chantilly|Fairview|Gulfstream|Woodbine|Lingfield|Deauville)/gi) || []).length,
                  );
                  diagnostics.htmlSnippet = html.slice(0, 900)
                    .replace(/<script\b[\s\S]*?<\/script>/gi, "[script]")
                    .replace(/<style\b[\s\S]*?<\/style>/gi, "[style]")
                    .replace(/(cookie|token|authorization|set-cookie)[^>]*>/gi, "[redacted]");
                }
              } catch (probeError) {
                diagnostics.probeError = probeError instanceof Error ? probeError.name + ": " + probeError.message : String(probeError);
              }
              return json({
                ok: false, source: "TJK", date: isoDate, venueId: selected[0].id,
                error: "TJK_RACE_DATA_UNAVAILABLE",
                message: "TJK programı alındı ancak koşu ve at tablosu okunamadı.",
                diagnostics,
              }, 503);
            }
          } catch (error) {
            // Do not turn an upstream TJK/PDF/parser failure into HTTP 200
            // with an empty race list. The Android client otherwise renders
            // a blank programme and cannot distinguish failure from no races.
            return json({
              ok: false, source: "TJK", date: isoDate, venueId: selected[0].id,
              error: "TJK_RACE_DATA_UNAVAILABLE",
              message: error instanceof Error ? error.message : "TJK koşu verisi okunamadı.",
            }, 503);
          }
        }
        return json({
          ok: true, source: "TJK", sourceType: "official_daily_program",
          date: isoDate, venues: selected, venueCount: selected.length,
          officialUrl: requestedId ? selected[0].url : null,
          races, raceCount: races.length, runnerCount: races.reduce((n, race) => n + race.runners.length, 0),
          sixliStartIndex: races.findIndex(r => r.sixliStart),
          sixliPools: [1, 2].map(sixliNumber => {
            const startIndex = races.findIndex(r => r.sixliNumber === sixliNumber);
            const poolRaces = startIndex >= 0 ? races.slice(startIndex, startIndex + 6) : [];
            return { sixliNumber, startRace: poolRaces[0]?.number ?? null,
              endRace: poolRaces.length === 6 ? poolRaces[5].number : null,
              races: poolRaces.length === 6 ? poolRaces : [] };
          }).filter(pool => pool.races.length === 6),
          sixliRaces: (() => { const i = races.findIndex(r => r.sixliStart); return i >= 0 ? races.slice(i, i + 6) : []; })(),
          diagnostics: requestedId ? { comparison } : undefined,
          structuredDataAvailable: races.length > 0, predictionsEnabled: Boolean(env.GEMINI_API_KEY) && races.length > 0,
          programPdfUrl: requestedId ? selected[0].programPdfUrl ?? null : null,
          message: races.length ? "Yarış programı sayfası tarandı; ayrıştırılabilen koşular döndürüldü." : "Yarış merkezi bulundu ancak TJK sayfasından yapılandırılmış koşu/at tablosu okunamadı.",
        });
      } catch (error) {
        const code = (error as Error & { code?: string })?.code || (error instanceof Error && error.message.includes("BLOCKED_NO_D1_BINDING") ? "BLOCKED_NO_D1_BINDING" : "TJK_PUBLIC_PROGRAM_UNAVAILABLE");
        return json({ ok: false, source: "TJK", date: isoDate, error: code, message: error instanceof Error ? error.message : "TJK programı okunamadı.", diagnostics: { status: code, cacheHit: false, attempts: [], d1BindingConfigured: Boolean(env.DB) } }, 503);
      }
    }

    if (path === "/api/analyze-races") {
      if (request.method !== "POST") return json({ ok: false, error: "Method not allowed" }, 405);
      try {
        const body = await request.json() as { date?: string; venueId?: string; scenario?: string };
        const isoDate = body.date ?? getIstanbulDateISO();
        if (!dateToTjk(isoDate) || !body.venueId) return json({ ok: false, error: "INVALID_INPUT", message: "Geçerli tarih ve hipodrom gerekli." }, 400);
        const venues = await getTjkVenues(dateToTjk(isoDate)!, env);
        const venue = venues.find(item => item.id === body.venueId);
        if (!venue) return json({ ok: false, error: "VENUE_NOT_IN_TJK_PROGRAM", message: "Hipodrom bu tarihin TJK programında bulunamadı." }, 404);
        const races = await getTjkRacesFromD1(isoDate, venue.id, env);
        if (!races.length) return json({ ok: false, error: "RACE_DATA_UNAVAILABLE", message: "TJK programından analiz edilebilir koşu verisi alınamadı." }, 503);
        const scenario = normalizeScenario(body.scenario);
        const domestic = isDomesticVenue(venue.name);
        const research = { results: [] as ResearchResult[], context: "" };
        let aiPicks: AiPick[] | null = null;
        let aiError: string | null = null;
        try {
          aiPicks = await getAiPicks(env, isoDate, venue.name, races, research.context, scenario, "all");
        } catch (error) {
          aiError = error instanceof Error ? error.message : "AI bağlantı hatası";
          // If the provider rejects a large whole-card prompt, retry in smaller
          // race batches so one busy/oversized request does not block every race.
          const recovered: AiPick[] = [];
          const batchSize = 4;
          for (let offset = 0; offset < races.length; offset += batchSize) {
            const batch = races.slice(offset, offset + batchSize);
            try {
              const batchPicks = await getAiPicks(env, isoDate, venue.name, batch, research.context, scenario, "all");
              if (batchPicks) recovered.push(...batchPicks);
            } catch (batchError) {
              aiError = (aiError ? aiError + " | " : "") +
                "Koşu grubu " + (offset + 1) + "-" + (offset + batch.length) + ": " +
                (batchError instanceof Error ? batchError.message : "AI bağlantı hatası");
            }
          }
          aiPicks = recovered.length ? recovered : null;
          // The initial whole-card request can return HTTP 503 while smaller
          // batches still succeed. Do not surface that stale warning when every
          // race ultimately received a validated Gemini pick.
          const recoveredRaceNumbers = new Set(recovered.map(pick => pick.raceNumber));
          if (races.every(race => recoveredRaceNumbers.has(race.number))) {
            aiError = null;
          }
        }
        const byRace = new Map((aiPicks ?? []).map(pick => [pick.raceNumber, pick]));
        const analyses = races.map(race => {
          const pick = byRace.get(race.number);
          const fallback = pick ? null : buildFallbackPick(race);
          const selected = pick ?? fallback;
          return {
            raceNumber: race.number, title: race.title, time: race.time,
            distance: race.distance, surface: race.surface,
            aiUsed: Boolean(pick), reason: selected?.reason ?? "Yeterli doğrulanmış performans verisi bulunamadı; tahmin üretilmedi.",
            horses: selected ? race.runners.filter(h => selected.horseNumbers.includes(h.number)).map(h => ({
              number: h.number, name: h.name, jockey: h.jockey, weight: h.weight,
              draw: h.draw, handicap: h.handicap, agf: h.agf, odds: h.odds, recentForm: h.recentForm,
            })) : [],
            dataStatus: race.runners.length ? "TJK programından okundu" : "At verisi eksik",
          };
        });
        return json({
          ok: true, date: isoDate, venue: venue.name, source: "TJK resmi günlük yarış programı",
          raceCount: races.length, analyzedCount: analyses.filter(item => item.horses.length > 0).length,
          aiRaceCount: analyses.filter(item => item.aiUsed).length, aiError,
          disclaimer: "Öneriler tahmin niteliğindedir, garanti değildir. TJK'da bulunmayan bilgiler uydurulmamıştır.",
          analyses,
        });
      } catch (error) {
        const code = (error as Error & { code?: string })?.code || (error instanceof Error && error.message.includes("BLOCKED_NO_D1_BINDING") ? "BLOCKED_NO_D1_BINDING" : "RACE_ANALYSIS_FAILED");
        return json({ ok: false, error: code, message: error instanceof Error ? error.message : "Koşu analizi başarısız.", diagnostics: { status: code, cacheHit: false, attempts: [], d1BindingConfigured: Boolean(env.DB) } }, 503);
      }
    }

    if (path === "/coupon") {
      if (request.method !== "POST") return json({ ok: false, error: "Method not allowed" }, 405);
      try {
        const body = await request.json() as { date?: string; venueId?: string; budget?: number; sixliNumber?: number; scenario?: string; previousCoupon?: number[][] };
        const isoDate = body.date ?? getIstanbulDateISO();
        const tjkDate = dateToTjk(isoDate);
        if (!tjkDate || !Number.isFinite(body.budget) || (body.budget ?? 0) <= 0 || (body.budget ?? 0) > 100000 || (body.sixliNumber !== undefined && body.sixliNumber !== 1 && body.sixliNumber !== 2) || (body.venueId !== undefined && (typeof body.venueId !== "string" || body.venueId.length > 40)))
          return json({ ok: false, error: "INVALID_INPUT", message: "Geçerli tarih, 1-100000 arası bütçe, geçerli altılı numarası ve hipodrom gerekli." }, 400);
        const venues = await getTjkVenues(tjkDate, env);
        const candidateVenues = body.venueId ? venues.filter(v => v.id === body.venueId) : venues;
        if (body.venueId && candidateVenues.length === 0)
          return json({ ok: false, error: "VENUE_NOT_IN_TJK_PROGRAM" }, 404);
        let venue: Venue | null = null;
        let races: Race[] = [];
        let sixliStartIndex = -1;
        const selectedSixliNumber = body.sixliNumber === 2 ? 2 : 1;
        const scanErrors: string[] = [];
        for (const candidateVenue of candidateVenues) {
          try {
            const rawParsed = await getTjkRacesFromD1(isoDate, candidateVenue.id, env);
            const parsed = await inferSixliStartsWithGemini(env, isoDate, candidateVenue.name, rawParsed);
            if (parsed.length < 6) { scanErrors.push(candidateVenue.name + ": TJK koşu tablosu okunamadı"); continue; }
            const startIndex = parsed.findIndex(r => r.sixliNumber === selectedSixliNumber);
            if (parsed.length < 6 || parsed.some(r => r.runners.length === 0) || startIndex < 0 || startIndex + 6 > parsed.length) {
              scanErrors.push(candidateVenue.name + ": program/6'lı doğrulanamadı");
              continue;
            }
            venue = candidateVenue;
            races = parsed;
            sixliStartIndex = startIndex;
            break;
          } catch (error) {
            scanErrors.push(candidateVenue.name + ": " + (error instanceof Error ? error.message : "program okunamadı"));
          }
        }
        if (!venue) {
          return json({
            ok: false, error: "NO_VALID_SIXLI_PROGRAM",
            message: "Bugünkü hipodromların hiçbiri için doğrulanmış altılı programı alınamadı.",
            scannedVenues: candidateVenues.map(v => v.name), scanErrors,
          }, 503);
        }
        const targetRaces = races.slice(sixliStartIndex, sixliStartIndex + 6);
        const scenario = normalizeScenario(body.scenario);
        const domestic = isDomesticVenue(venue.name);
        // Foreign meetings must never call external prediction sites.
        const research = domestic ? await fetchResearchSources(isoDate, venue.name, targetRaces) : { results: [] as ResearchResult[], context: "" };
        let aiPicks: AiPick[] | null = null;
        let aiError: string | null = null;
        try { aiPicks = await getAiPicks(env, isoDate, venue.name, targetRaces, research.context, scenario); }
        catch (error) { aiError = error instanceof Error ? error.message : "AI bağlantı hatası"; }
        const aiPickMap = new Map((aiPicks ?? []).map(pick => [pick.raceNumber, pick]));
        const finalPicks = targetRaces.map(race =>
          aiPickMap.get(race.number) ?? buildFallbackPick(race)
        );
        if (finalPicks.some(pick => pick === null)) {
          return json({
            ok: false, error: "ANALYSIS_DATA_INSUFFICIENT", aiError,
            missingRaces: targetRaces.filter((race, index) => finalPicks[index] === null).map(race => race.number),
            sources: research.results,
            message: "Gemini bazı ayaklarda seçim üretemedi ve TJK verilerinde güvenilir puanlama için yeterli form/AGF/handikap/oran bilgisi bulunamadı. Eksik ayaklar rastgele doldurulmadı."
          }, 503);
        }
        const completePicks = finalPicks as AiPick[];
        const aiLegCount = targetRaces.filter(race => aiPickMap.has(race.number)).length;
        const fallbackLegCount = targetRaces.length - aiLegCount;
        if (fallbackLegCount > 0 && !aiError) {
          aiError = env.GEMINI_API_KEY
            ? "Gemini altı ayağın tamamına geçerli seçim vermedi; eksik ayaklar yalnızca mevcut TJK verileriyle puanlandı."
            : "GEMINI_API_KEY tanımlı değil; seçimler yalnızca mevcut TJK verileriyle puanlandı.";
        }
        const legs = targetRaces.map(race => {
          const aiPick = completePicks.find(p => p.raceNumber === race.number)!;
          const chosen = race.runners.filter(h => aiPick.horseNumbers.includes(h.number)).sort((a, b) => scenarioScore(b, scenario) - scenarioScore(a, scenario));
          return { raceNumber: race.number, reason: aiPick.reason,
            horses: chosen.map(h => ({ number:h.number, name:h.name, score:scoreRunner(h), agf:h.agf, odds:h.odds, recentForm:h.recentForm })) };
        });
        let trimmed = legs.map(l => l.horses);
        const unitCost = 1;
        while (trimmed.reduce((n, h) => n * h.length, 1) * unitCost > (body.budget ?? 0) && trimmed.some(h => h.length > 1)) {
          let removeLeg = -1;
          let lowestScore = Number.POSITIVE_INFINITY;
          for (let i = 0; i < trimmed.length; i++) {
            if (trimmed[i].length <= 1) continue;
            const candidate = trimmed[i][trimmed[i].length - 1];
            const score = legs[i].horses.find(h => h.number === candidate)?.score ?? 0;
            if (score < lowestScore) { lowestScore = score; removeLeg = i; }
          }
          if (removeLeg < 0) break;
          trimmed[removeLeg].pop();
        }
        // If the initial Gemini selections are below budget, expand the coupon
        // with the strongest remaining TJK runners. Never exceed the requested
        // column budget; do not add runners with no usable performance score.
        const budget = body.budget ?? 0;
        const candidatePools = targetRaces.map((race, index) => {
          const selected = new Set(trimmed[index].map(h => h.number));
          return race.runners
            .map(runner => ({ ...runner, score: scenarioScore(runner, scenario) }))
            .filter(runner => !selected.has(runner.number) && runner.score > 0)
            .sort((a, b) => b.score - a.score);
        });
        while (true) {
          const currentCombinations = trimmed.reduce((n, h) => n * h.length, 1);
          let bestLeg = -1;
          let bestScore = Number.NEGATIVE_INFINITY;
          for (let i = 0; i < trimmed.length; i++) {
            const candidate = candidatePools[i][0];
            if (!candidate) continue;
            const nextCost = currentCombinations * (trimmed[i].length + 1) / trimmed[i].length * unitCost;
            if (nextCost > budget) continue;
            if (candidate.score > bestScore) {
              bestScore = candidate.score;
              bestLeg = i;
            }
          }
          if (bestLeg < 0) break;
          const candidate = candidatePools[bestLeg].shift()!;
          trimmed[bestLeg].push({
            number: candidate.number, name: candidate.name, score: candidate.score,
            agf: candidate.agf, odds: candidate.odds, recentForm: candidate.recentForm
          });
        }
        // Do not return the exact same six-leg ticket twice in succession.
        // If the new result matches the previous coupon, replace one weakest
        // selected horse with the strongest unused, data-backed alternative.
        const previousCoupon = Array.isArray(body.previousCoupon) && body.previousCoupon.length === 6 &&
          body.previousCoupon.every(leg => Array.isArray(leg) && leg.length <= 99 && leg.every(number => Number.isInteger(number) && number >= 1 && number <= 99))
          ? body.previousCoupon.map(leg => leg.map(Number).sort((a,b)=>a-b))
          : [];
        const isSameAsPrevious = previousCoupon.length === 6 && trimmed.every((leg, index) => {
          const current = leg.map(h => h.number).sort((a,b)=>a-b);
          return current.length === previousCoupon[index].length &&
            current.every((number, i) => number === previousCoupon[index][i]);
        });
        let couponVariationApplied = false;
        if (isSameAsPrevious) {
          let replacement: { legIndex: number; oldNumber: number; newRunner: Runner; score: number } | null = null;
          for (let i = 0; i < targetRaces.length; i++) {
            const selectedNumbers = new Set(trimmed[i].map(h => h.number));
            const alternatives = targetRaces[i].runners
              .filter(runner => !selectedNumbers.has(runner.number))
              .map(runner => ({ runner, score: scenarioScore(runner, scenario) }))
              .filter(item => item.score > 0)
              .sort((a,b) => b.score - a.score);
            if (!alternatives.length || !trimmed[i].length) continue;
            const weakest = [...trimmed[i]].sort((a,b) => a.score - b.score)[0];
            const candidate = alternatives[0];
            const loss = weakest.score - candidate.score;
            if (!replacement || loss > replacement.score) {
              replacement = { legIndex: i, oldNumber: weakest.number, newRunner: candidate.runner, score: loss };
            }
          }
          if (replacement) {
            const leg = trimmed[replacement.legIndex];
            const index = leg.findIndex(h => h.number === replacement!.oldNumber);
            leg[index] = {
              number: replacement.newRunner.number,
              name: replacement.newRunner.name,
              score: scoreRunner(replacement.newRunner),
              agf: replacement.newRunner.agf,
              odds: replacement.newRunner.odds,
              recentForm: replacement.newRunner.recentForm,
            };
            couponVariationApplied = true;
          }
        }
        const combinations = trimmed.reduce((n, h) => n * h.length, 1);
        if (combinations * unitCost > (body.budget ?? 0)) {
          return json({ ok: false, error: "BUDGET_TOO_LOW", minimumCost: unitCost, message: "En az bir kolonun tutarı bütçeyi aşıyor." }, 400);
        }
        const finalLegs = legs.map((l,i)=>({...l, horses:trimmed[i]}));
        return json({
          ok: true, generated: true, method: fallbackLegCount === 0 ? "ai_with_validated_tjk_data" : aiLegCount > 0 ? "gemini_plus_score_fallback" : "transparent_form_agf_handicap_odds_score",
          aiUsed: aiLegCount > 0, aiLegCount, fallbackLegCount, aiError,
          disclaimer: "Yerli ve yabancı yarışlarda tek veri kaynağı TJK resmi programıdır. Tahmin garantisi değildir.",
          source: research.results.some(r => r.status === "read") ? "TJK + doğrulanmış açık kaynaklar" : "TJK + Gemini",
          sourceCount: research.results.filter(r => r.status === "read").length + 1, sources: [{id:"tjk",name:"TJK",status:"read",role:"official_program"}, ...research.results],
          date: isoDate, venue: venue.name, sixliNumber: selectedSixliNumber,
          startRace: targetRaces[0].number, endRace: targetRaces[5].number, legs: finalLegs,
          combinations, unitCost, totalCost: combinations * unitCost,
          couponVariationApplied,
          budget: body.budget,
        });
      } catch (error) {
        const code = (error as Error & { code?: string })?.code || (error instanceof Error && error.message.includes("BLOCKED_NO_D1_BINDING") ? "BLOCKED_NO_D1_BINDING" : "COUPON_PIPELINE_FAILED");
        return json({ ok: false, error: code, generated: false, message: error instanceof Error ? error.message : "Kupon analizi başarısız.", diagnostics: { status: code, cacheHit: false, attempts: [], d1BindingConfigured: Boolean(env.DB), e2e: "BLOCKED_NO_D1_BINDING" } }, 503);
      }
    }
    return json({ ok: false, error: "Not found", routes: ["/health", "/api/status", "/api/ai-check", "/api/races", "/api/analyze-races", "/coupon"] }, 404);
  },
};