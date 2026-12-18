import { describe, expect, it } from "vitest";
import { buildRaceSourceComparison } from "../src/index";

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

function pool(start: number, poolNumber: number, runnerCount = 1) {
  return Array.from({ length: 6 }, (_, index) =>
    race(start + index, poolNumber, runnerCount),
  );
}

describe("buildRaceSourceComparison diagnostics", () => {
  it("selects PDF when it contains more complete sixli pools even if HTML has more races", () => {
    const html = [...pool(1, 1), race(7, 1), race(8, 1), race(9, 1)];
    const pdf = [...pool(1, 1), ...pool(7, 2)];

    const result = buildRaceSourceComparison(html, pdf);

    expect(result.selectedSource).toBe("pdf");
    expect(result.html.completeSixliCount).toBe(1);
    expect(result.pdf.completeSixliCount).toBe(2);
    expect(result.decision).toContain("PDF");
  });

  it("selects HTML when it has more complete sixli pools", () => {
    const html = [...pool(1, 1), ...pool(7, 2)];
    const pdf = pool(1, 1);

    expect(buildRaceSourceComparison(html, pdf).selectedSource).toBe("html");
  });

  it("uses race count when complete sixli counts are equal", () => {
    const html = [...pool(1, 1), race(7, 1)];
    const pdf = [...pool(1, 1), race(7, 1), race(8, 1)];

    const result = buildRaceSourceComparison(html, pdf);

    expect(result.selectedSource).toBe("pdf");
    expect(result.pdf.raceCount).toBe(8);
  });

  it("uses runner count when complete sixli and race counts are equal", () => {
    const html = pool(1, 1, 1);
    const pdf = pool(1, 1, 2);

    const result = buildRaceSourceComparison(html, pdf);

    expect(result.selectedSource).toBe("pdf");
    expect(result.pdf.runnerCount).toBe(12);
  });

  it("prefers HTML on an exact tie and reports the tie in its decision", () => {
    const same = pool(1, 1);

    const result = buildRaceSourceComparison(same, same);

    expect(result.selectedSource).toBe("html");
    expect(result.html).toEqual(result.pdf);
  });

  it("counts missing or empty legs in a partially published sixli", () => {
    const incomplete = [...pool(1, 1)];
    incomplete[2] = race(3, 1, 0);

    const result = buildRaceSourceComparison(incomplete, []);

    expect(result.html.missingSixliLegs).toBe(1);
    expect(result.html.completeSixliCount).toBe(0);
  });

  it("reports no source when neither parser produced races", () => {
    const result = buildRaceSourceComparison([], []);

    expect(result.selectedSource).toBe("none");
    expect(result.html.raceCount).toBe(0);
    expect(result.pdf.raceCount).toBe(0);
    expect(result.decision).toContain("bulunamadı");
  });

  it("counts empty runner races in diagnostics rather than hiding them", () => {
    const incomplete = [race(1, 1, 0)];

    const result = buildRaceSourceComparison(incomplete, []);

    expect(result.html.emptyRunnerRaces).toBe(1);
    expect(result.html.runnerCount).toBe(0);
  });
});
