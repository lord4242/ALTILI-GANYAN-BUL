import { describe, expect, it } from "vitest";
import { completeSixliCount, parseTjkPdfLines } from "../src/index";

function runnerLine(number: number, name = "KARA SIMSEK"): string {
  return `${number} ${name} KG 58`;
}

function race(number: number, sixliNumber: number, runnerCount = 1) {
  return {
    number,
    title: `Koşu ${number}`,
    time: null,
    distance: null,
    surface: null,
    sixliNumber,
    runners: Array.from({ length: runnerCount }, (_, index) => ({
      number: index + 1,
      name: `AT ${index + 1}`,
      jockey: null,
      weight: "58",
      draw: null,
      recentForm: null,
      handicap: null,
      agf: null,
      odds: null,
      raw: ["fixture"],
    })),
  };
}

describe("parseTjkPdfLines fixtures", () => {
  it("parses a single-line TJK age/class heading", () => {
    const parsed = parseTjkPdfLines([
      "1 2 YŞ. İNGİLİZLER",
      runnerLine(1, "KARA SIMSEK"),
    ]);

    expect(parsed).toHaveLength(1);
    expect(parsed[0].number).toBe(1);
    expect(parsed[0].runners.map((item) => item.number)).toEqual([1]);
  });

  it("recognizes a heading split across extracted PDF lines without duplicating the race", () => {
    const parsed = parseTjkPdfLines([
      "1",
      "2 YŞ. İNGİLİZLER / MAIDEN",
      runnerLine(1, "BOLD RUNNER"),
    ]);

    expect(parsed).toHaveLength(1);
    expect(parsed[0].number).toBe(1);
    expect(parsed[0].runners).toHaveLength(1);
  });

  it("parses a foreign race heading without treating it as a domestic-only card", () => {
    const parsed = parseTjkPdfLines([
      "7 3 YK. İNGİLİZLER - YABANCI",
      runnerLine(1, "FOREIGN STAR"),
    ]);

    expect(parsed).toHaveLength(1);
    expect(parsed[0].number).toBe(7);
    expect(parsed[0].runners[0].name).toContain("FOREIGN STAR");
  });

  it.each([
    ["YŞ", "2 3 YŞ. İNGİLİZLER"],
    ["YK", "2 3 YK. İNGİLİZLER"],
  ])("accepts the extracted YŞ/YK class token variant (%s)", (_label, heading) => {
    const parsed = parseTjkPdfLines([heading, runnerLine(1)]);

    expect(parsed).toHaveLength(1);
    expect(parsed[0].number).toBe(2);
    expect(parsed[0].runners).toHaveLength(1);
  });


  it.each(["YÅž", "YÃ…", "YÄ°"])("does not invent a race from a mojibake YŞ/YK heading (%s)", (brokenToken) => {
    const parsed = parseTjkPdfLines([
      `2 3 ${brokenToken}. İNGİLİZLER`,
      runnerLine(1),
    ]);

    expect(parsed).toHaveLength(0);
  });

  it("does not emit a race card when the PDF heading has no runner rows", () => {
    const parsed = parseTjkPdfLines([
      "4 3 YŞ. İNGİLİZLER",
      "Koşu açıklaması; at listesi henüz yok",
      "5 3 YŞ. İNGİLİZLER",
      runnerLine(1),
    ]);

    expect(parsed.map((item) => item.number)).toEqual([5]);
    expect(parsed.some((item) => item.number === 4)).toBe(false);
  });
});

describe("completeSixliCount fixtures", () => {
  it("counts only complete consecutive six-race pools", () => {
    const completeFirstPool = Array.from({ length: 6 }, (_, index) => race(index + 1, 1));
    const completeSecondPool = Array.from({ length: 6 }, (_, index) => race(index + 7, 2));

    expect(completeSixliCount([...completeSecondPool, ...completeFirstPool])).toBe(2);
  });

  it("rejects a six-race pool when even one leg has no runners", () => {
    const incompletePool = Array.from({ length: 6 }, (_, index) =>
      race(index + 1, 1, index === 3 ? 0 : 1),
    );

    expect(completeSixliCount(incompletePool)).toBe(0);
  });

  it("rejects a pool with a missing race number", () => {
    const missingRace = Array.from({ length: 6 }, (_, index) => race(index + 1, 1))
      .filter((item) => item.number !== 3);

    expect(completeSixliCount(missingRace)).toBe(0);
  });
});
