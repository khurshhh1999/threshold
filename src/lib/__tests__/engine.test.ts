import { describe, expect, it } from "vitest";
import {
  ami,
  evaluate,
  fpg,
  programs,
  seed,
  smi,
  type Household,
} from "../engine";
import geometry from "../../data/generated/dc-tracts.geo.json";
import statistics from "../../data/generated/dc-tract-stats.json";

const base = seed()[0];

describe("DC map data", () => {
  it("joins every displayed tract and locates every seeded household", () => {
    const tracts = statistics.tracts as Record<
      string,
      { lowIncomeUnits: number }
    >;
    expect(geometry.features.length).toBeGreaterThan(200);
    expect(
      geometry.features.every((feature) => !!tracts[feature.properties.geoid]),
    ).toBe(true);
    const households = seed();
    expect(households).toHaveLength(240);
    expect(
      households.every(
        (household) => tracts[household.tract]?.lowIncomeUnits > 0,
      ),
    ).toBe(true);
    expect(seed()).toEqual(households);
  });
});
describe("seeded households", () => {
  const households = seed();
  it("keeps previously referenced households stable", () => {
    expect(
      ["HH-0018", "HH-0042", "HH-0043"].map((id) => {
        const h = households.find((x) => x.id === id)!;
        return [h.name, h.size, h.tenure, h.tract, h.zip, h.status];
      }),
    ).toEqual([
      ["Avery Kim", 1, "owner", "11001004801", "20002", "screened"],
      ["Alex Hayes", 6, "renter", "11001009903", "20001", "screened"],
      ["Avery Kim", 2, "owner", "11001005503", "20011", "docs_verified"],
    ]);
  });
  it("includes households the rules screen out or cannot decide", () => {
    expect(households.some((h) => h.income === null)).toBe(true);
    expect(households.some((h) => !h.resident)).toBe(true);
    expect(households.some((h) => h.utility !== "capitol")).toBe(true);
    expect(
      households.some((h) => h.income !== null && h.income > ami(h.size)),
    ).toBe(true);
  });
  it("does not make every household eligible for any program", () => {
    const results = households.map(evaluate);
    for (const program of programs) {
      const eligible = results.filter(
        (r) => r.find((x) => x.program.id === program.id)?.outcome === "eligible",
      ).length;
      expect(eligible).toBeLessThan(households.length);
    }
    expect(
      results.filter((r) => r.some((x) => x.outcome === "eligible")).length,
    ).toBeGreaterThan(households.length / 2);
  });
  it("drops means-tested benefits from households with high income", () => {
    for (const h of households.filter(
      (x) => x.income !== null && x.income > ami(x.size) * 1.15,
    )) {
      expect(h.certified).toBe(false);
      expect(h.benefits).not.toContain("LIHEAP");
    }
  });
});
function check(changes: Partial<Household>) {
  const household: Household = {
    ...base,
    size: 4,
    income: 60000,
    tenure: "renter",
    resident: true,
    utility: "capitol",
    benefits: [],
    deferrals: [],
    certified: false,
    ...changes,
  };
  return Object.fromEntries(
    evaluate(household).map((result) => [result.program.id, result.outcome]),
  );
}

describe("income tables", () => {
  it("matches the published values for household sizes 1 through 9", () => {
    expect(Array.from({ length: 9 }, (_, i) => fpg(i + 1))).toEqual([
      15960, 21640, 27320, 33000, 38680, 44360, 50040, 55720, 61400,
    ]);
    expect(Array.from({ length: 9 }, (_, i) => smi(i + 1))).toEqual([
      63024, 82416, 101808, 121200, 140592, 159984, 163620, 167256, 170892,
    ]);
    expect(Array.from({ length: 9 }, (_, i) => ami(i + 1))).toEqual([
      93050, 106350, 119650, 132900, 146200, 159500, 172800, 186100, 199350,
    ]);
  });
});

describe("eligibility examples", () => {
  it("A: common low-income renter", () =>
    expect(check({})).toMatchObject({
      "dc-liheap": "eligible",
      "dc-solar-for-all": "eligible",
      "dc-wap": "eligible",
      "dcseu-iq": "eligible",
      "utility-discount": "eligible",
      "home-repair": "ineligible",
    }));
  it("B: owner with roof repair", () =>
    expect(
      check({
        size: 1,
        income: 70000,
        tenure: "owner",
        deferrals: ["roof_leak"],
      }),
    ).toMatchObject({
      "dc-liheap": "ineligible",
      "dc-solar-for-all": "eligible",
      "dc-wap": "ineligible",
      "dcseu-iq": "eligible",
      "utility-discount": "ineligible",
      "home-repair": "eligible",
    }));
  it("C: SSI meets the income test for LIHEAP, solar and efficiency, not weatherization", () =>
    expect(check({ size: 2, income: 110000, benefits: ["SSI"] })).toMatchObject(
      {
        "dc-liheap": "eligible",
        "dc-solar-for-all": "eligible",
        "dc-wap": "ineligible",
        "dcseu-iq": "eligible",
      },
    ));
  it("D: missing income needs information", () =>
    expect(check({ size: 3, income: null })).toMatchObject({
      "dc-liheap": "needs_info",
      "dc-solar-for-all": "needs_info",
      "dc-wap": "needs_info",
      "dcseu-iq": "needs_info",
      "utility-discount": "needs_info",
      "home-repair": "ineligible",
    }));
  it("D2: SSI resolves efficiency despite missing income", () =>
    expect(
      check({ size: 3, income: null, benefits: ["SSI"] })["dcseu-iq"],
    ).toBe("eligible"));
  it("E: household size nine uses extended tables", () =>
    expect(check({ size: 9, income: 170000 })).toMatchObject({
      "dc-liheap": "eligible",
      "dc-solar-for-all": "eligible",
      "dc-wap": "eligible",
    }));
  it("F: nonresident does not qualify", () =>
    expect(
      Object.values(check({ resident: false })).every(
        (value) => value === "ineligible",
      ),
    ).toBe(true));
  it("G: repair defers weatherization", () =>
    expect(
      check({ income: 50000, tenure: "owner", deferrals: ["mold"] }),
    ).toMatchObject({
      "dc-wap": "deferred",
      "home-repair": "eligible",
      "dc-liheap": "eligible",
    }));
  it("H: recent LIHEAP certification qualifies for solar", () =>
    expect(check({ income: 140000, certified: true })).toMatchObject({
      "dc-solar-for-all": "eligible",
      "dc-liheap": "ineligible",
      "dcseu-iq": "ineligible",
    }));
  it("I: weatherization uses higher SMI threshold", () =>
    expect(check({ size: 6, income: 100000, tenure: "owner" })["dc-wap"]).toBe(
      "eligible",
    ));
});

describe("benefits that meet the income test", () => {
  it.each(["SNAP", "TANF", "SSI"])("%s settles income for LIHEAP, bill discount, efficiency and solar", (benefit) =>
    expect(check({ income: null, benefits: [benefit] })).toMatchObject({
      "dc-liheap": "eligible",
      "utility-discount": "eligible",
      "dcseu-iq": "eligible",
      "dc-solar-for-all": "eligible",
      "dc-wap": "needs_info",
      "home-repair": "ineligible",
    }));
  it("other benefits still settle only efficiency", () => {
    for (const benefit of ["LIHEAP", "CRIAC_CAP", "LRP", "UTILITY_DISCOUNT"])
      expect(check({ income: null, benefits: [benefit] })).toMatchObject({
        "dc-liheap": "needs_info",
        "dcseu-iq": "eligible",
        "dc-solar-for-all": "needs_info",
      });
  });
  it("a benefit never replaces living in the District or the utility rule", () => {
    expect(check({ income: null, resident: false, benefits: ["SNAP"] })["dc-liheap"]).toBe("ineligible");
    expect(check({ income: null, utility: "other", benefits: ["SNAP"] })).toMatchObject({
      "dc-liheap": "eligible",
      "utility-discount": "ineligible",
      "dc-solar-for-all": "ineligible",
    });
  });
  it("among households with no income on file, a benefit decides LIHEAP for exactly five", () => {
    const ids = seed()
      .filter((h) => h.income === null && evaluate(h)[0].outcome === "eligible")
      .map((h) => h.id);
    expect(ids).toEqual(["HH-0008", "HH-0010", "HH-0044", "HH-0126", "HH-0167"]);
  });
});
