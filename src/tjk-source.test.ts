import { describe, expect, it } from "vitest";
import { buildTjkOfficialPdfUrls, extractTjkDailyVenues } from "./index";

describe("TJK official daily source discovery", () => {
  it("reads only city tabs with a SehirId and retains foreign meetings", () => {
    const html = `
      <ul class="gunluk-tabs">
        <li><a href="/TR/YarisSever/Info/Sehir/GunlukYarisProgrami?SehirId=3&amp;SehirAdi=%C4%B0stanbul">İstanbul (7 Koşu)</a></li>
        <li><a href="/TR/YarisSever/Info/Sehir/GunlukYarisProgrami?SehirId=101&amp;SehirAdi=Chantilly">Chantilly (8 Races)</a></li>
      </ul>
      <a href="/TR/YarisSever/Info/page/AtDetay">At detay</a>
    `;
    const venues = extractTjkDailyVenues("2099-12-19", html);
    expect(venues).toHaveLength(2);
    expect(venues.map(venue => venue.id)).toEqual(["3", "101"]);
    expect(venues.map(venue => venue.name)).toEqual(["İstanbul", "Chantilly"]);
    expect(venues[0].url).toContain("QueryParameter_Tarih=19%2F12%2F2099");
    expect(venues[0].url).toContain("Era=today");
    expect(venues[1].url).toContain("SehirId=101");
    expect(extractTjkDailyVenues("2000-01-01", html)[0].url).toContain("Era=past");
  });

  it("does not invent a venue from arbitrary page links", () => {
    const html = '<ul class="gunluk-tabs"><li><a href="/TR/YarisSever/Info/page/AtDetay">At detay</a></li></ul>';
    expect(extractTjkDailyVenues("2099-12-19", html)).toEqual([]);
  });

  it("builds date-specific official PDF archive candidates", () => {
    const urls = buildTjkOfficialPdfUrls("2099-12-19", "İstanbul");
    expect(urls).toHaveLength(3);
    expect(urls[0]).toBe("https://medya-cdn.tjk.org/raporftp/TJKPDF/2099/2099-12-19/PDF/GunlukYarisProgrami/19.12.2026-%C4%B0stanbul-GunlukYarisProgrami-TR.pdf");
    expect(urls[1]).toContain("/PDF/GunlukYarisProgrami/");
    expect(urls[2]).toContain("/PDFOzet/GunlukYarisProgrami/");
  });

  it("rejects invalid dates instead of constructing an archive URL", () => {
    expect(buildTjkOfficialPdfUrls("2026-02-30", "İstanbul")).toEqual([]);
    expect(buildTjkOfficialPdfUrls("not-a-date", "İstanbul")).toEqual([]);
  });
});
