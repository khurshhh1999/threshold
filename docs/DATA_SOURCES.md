# Data sources

Threshold uses public data for the map and synthetic records for the household workflow. No household shown in the demo is a real person.

| Dataset | Publisher | Source | Use |
| --- | --- | --- | --- |
| LEAD Tool 2022, DC tract data | U.S. Department of Energy | [DC download](https://data.openei.org/files/6219/DC-2022-LEAD-data.zip) | Income bracket counts and average energy costs by census tract |
| 2022 DC cartographic census tracts | U.S. Census Bureau | [DC boundary download](https://www2.census.gov/geo/tiger/GENZ2022/shp/cb_2022_11_tract_500k.zip) | Simplified map outlines and tract centroids |
| 2026 poverty guidelines | U.S. Department of Health and Human Services | [HHS guidelines](https://aspe.hhs.gov/topics/poverty-economic-mobility/poverty-guidelines) | Income limits for program rules |
| LIHEAP state median income | Administration for Children and Families | [FFY 2027 guidance](https://www.hhs.gov/guidance/document/liheap-im2026-01-federal-poverty-guidelines-fpg-and-state-median-income-smi-estimates) | 60% SMI limits for DC |
| Income qualified program table | DCSEU | [Qualification page](https://www.dcseu.com/homeowners-renters/qualify) | DC 80% AMI limits |

The LEAD and Census files were retrieved on November 9, 2026. The build script joins them by 11-digit tract GEOID and writes the processed files in `src/data/generated/`. It includes 204 tracts, checks the join rate, and rejects implausible District-wide energy burden values. The geometry is simplified for fast loading. The map shows low-income energy burden, calculated as average annual energy costs divided by average annual household income for the LEAD brackets below 80% AMI. These are tract-level estimates, not household determinations.

Data: U.S. DOE LEAD Tool 2022 (Ma & Vimont, 2024), CC BY 4.0, doi:10.25984/2504170. Census cartographic boundaries are public domain.

## Document rules

The document checker uses these published sources, checked on December 15, 2026. They are kept as data in `src/lib/documents/rules.ts`. None has been confirmed by program staff.

| Program | Source | Source date | Note |
| --- | --- | --- | --- |
| LIHEAP | [FY27 detailed model plan](https://doee.dc.gov/sites/default/files/dc/sites/doee/documents/DETAILED%20MODEL%20PLAN%20%28LIHEAP%29_10_01_2026-Final.pdf), questions 1.4 and 17.4 | October 1, 2026 | Papers accepted, and what SNAP, TANF and SSI do and don't settle |
| LIHEAP | [FY25 FAQ](https://doee.dc.gov/sites/default/files/dc/sites/doee/service_content/attachments/LIHEAP%20FAQ%20FY%2025--10.1.24.pdf) | October 1, 2024 | 30-day and 90-day wording. No FY27 version found, so confirm it still applies |
| LIHEAP | [Zero income form](https://doee.dc.gov/sites/default/files/dc/sites/doee/documents/Zero%20Income%20form%20%28LIHEAP%29.pdf) | Not recorded | Used when a household has no income |
| Efficiency | [DCSEU qualification page](https://www.dcseu.com/homeowners-renters/qualify) | Web page, no publication date | Refuses W-2s |
| Solar | [Income verification guidance 3.1](https://doee.dc.gov/sites/default/files/dc/sites/ddoe/service_content/attachments/Solar%20for%20All%20-%20Income%20Verification%20Guidance_3.1_update%20FINAL.pdf) | July 2022 | May have been replaced |
| Lead Reduction (reference only) | [Income and asset documentation guide](https://doee.dc.gov/sites/default/files/dc/sites/ddoe/service_content/attachments/LRP%20Income%20and%20Asset%20Documentation%20Guide.pdf) | 2021 | Confirm before use. Not one of Threshold's six programs |

Read again on December 28, 2026 for the January questions, from the text of the published files:

| Source | What it says | Used for |
| --- | --- | --- |
| Solar income verification guidance 3.1, pages 3, 5 and 7 | "make sure that the statement is from the current calendar year and multiply the gross monthly amount by 12" | Social Security letters for Solar. It does not say whether the year is the one covered or the one printed as the letter's date |
| Lead income and asset documentation guide, page 1 | "W-2 forms for the past two years (only if with same employer)" | W-2s for Lead. It does not mention January |
| [IRS General Instructions for Forms W-2 and W-3 (2026)](https://www.irs.gov/instructions/iw2w3), "Furnishing Copies B, C, and 2 to employees" | Employers generally must give employees the 2026 W-2 by February 1, 2027 | Why last year's W-2 may be missing in January. Only the part of the page with the deadline was read |

Who each paper comes from (the employer, the Social Security Administration or the household itself) is kept beside each rule as `comesFrom`, with a note of where it was taken from. Most are Threshold's own reading of what the paper is, not a quote from a program. Letters for SNAP, TANF, SSI and LIHEAP are left blank. Only the Salesforce visit brief shows this.

Where a program's documents do not mention a paper, the app says "Ask a person", not "refused". Threshold's own working assumptions, such as the sample households' review date, what happens to W-2s in January and how paydays are counted, are labelled as assumptions on the Programs & rules page.

## Income limits and benefits in the eligibility engine

- **80% AMI limits:** DCSEU's table, effective July 2026: $93,050, $106,350, $119,650, $132,900, $146,200, $159,500, $172,800 and $186,100 for one to eight people. Larger households use the same formula, which is not published. The sample households were generated with the earlier limits and have not changed.
- **LIHEAP:** SNAP, TANF or SSI meets the income test (FY27 detailed model plan, question 1.4).
- **Efficiency:** SNAP, TANF and SSI are on DCSEU's list of qualifying programs.
- **Solar:** SNAP, TANF and SSI are listed in DOEE's July 2022 guidance, which may have been replaced.
- **Weatherization:** unchanged. The FY27 plan counts SNAP, while an older DC page says SNAP alone is not enough.
