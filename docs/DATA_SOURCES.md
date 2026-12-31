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
| LIHEAP | [FY25 FAQ](https://doee.dc.gov/sites/default/files/dc/sites/doee/service_content/attachments/LIHEAP%20FAQ%20FY%2025--10.1.24.pdf) | October 1, 2024 | 30-day and 90-day wording. No FY27 version found. The FAQ linked from DOEE's page on December 30, 2026 is an FY24 file with the same sentence, so confirm it still applies |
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

Read on December 30, 2026, for who each paper comes from and for the order of an application packet. Only who issues a paper and the order of a form's topics were taken. No form's text, numbering or layout is copied, and none of these changes an answer.

| Source | Source date | Used for |
| --- | --- | --- |
| [DCSEU qualification page](https://www.dcseu.com/homeowners-renters/qualify), Proof of Income Lookup | Web page, no publication date | A pay stub comes from the employer, for the DCSEU rule |
| [DCSEU application for home electrification and Solar for All](https://www.dcseu.com/uploads/documents/applications/homeowners-renters/dcseu-print-ahep-sfa-application.pdf) | Fiscal Year 2026, file dated December 3, 2025: last fiscal year's form, and no Fiscal Year 2027 form was found | The order of the DCSEU packet's sections. Also two caveats: it asks for proof of income from within the past year, and for a benefit letter dated on or after October 1, 2024 |
| [DOEE LIHEAP and Utility Discount paper application](https://doee.dc.gov/sites/default/files/dc/sites/doee/documents/LIHEAP-Application%201.20.26.pdf) | File dated January 20, 2026 | The order of the LIHEAP packet's sections. The online application needs a login and was not read |
| [DOEE LIHEAP page](https://doee.dc.gov/liheap) and the [FAQ it links](https://doee.dc.gov/sites/default/files/dc/sites/doee/service_content/attachments/LIHEAP%20FAQ_1_0.pdf) | Web page; FAQ with FY24 content | DOEE alone takes and processes LIHEAP applications, so a LIHEAP letter comes from DOEE. No page names the approval letter |
| [SSA FAQ KA-01717](https://www.ssa.gov/faqs/en/questions/KA-01717.html) | March 13, 2024 | The Social Security Administration issues the benefit verification letter, also called a proof of income or award letter |
| [SSA SSI overview](https://www.ssa.gov/ssi/text-over-ussi.htm) | 2026 edition | The Social Security Administration runs SSI and issues its letter |
| [DHS combined benefits application](https://dhs.dc.gov/sites/default/files/dc/sites/dhs/page_content/attachments/Integrated%20Application%2009092021a%20Final%20_0.pdf) and [District Direct proof of benefits guide](https://dhs.dc.gov/sites/default/files/dc/sites/dhs/page_content/attachments/DDRP_Proof%20of%20Benefits%20Functionality_V1.pdf) | 2021, changed 2023; May 2023 | The DC Department of Human Services takes SNAP and TANF applications and issues the notices |
| [Lead Employment Verification Form](https://doee.dc.gov/sites/default/files/dc/sites/ddoe/service_content/attachments/Employment%20Verification%20Form_2021.07.12.pdf) and [DOEE Lead page](https://doee.dc.gov/service/HazardReduction) | July 12, 2021; web page | The worker fills in and signs the form's first page and the employer completes the second. The page carries a note that the form may no longer be in use |

Who each paper comes from is kept beside each rule as `comesFrom`, with a note of where it was taken from. Only the Salesforce visit brief shows it.

- Cited: a pay stub for DCSEU, a W-2, a Social Security letter, the Employment Verification Form, and letters for SNAP, TANF, SSI and LIHEAP.
- A rule that covers letters from several agencies is not split. Its source is "the agency that pays the benefit", and one stored list (`benefitLetterSources`) names that agency for each benefit: the Social Security Administration for Social Security or SSI, the DC Department of Human Services for SNAP or TANF, and DOEE for LIHEAP. The visit brief prints the agency for the letter it asks for. For SNAP and TANF it adds "when it is a DC benefit", because no program says whether another state's letter counts.
- Still Threshold's own reading: a pay stub for LIHEAP, Solar and Lead, whose documents name pay stubs but not who gives them, and the letter saying how often a job pays.
- Still blank: Lead's rule for SNAP and LIHEAP letters, which Lead does not use.

The order of an application packet: LIHEAP follows the topics of DOEE's paper application, and DCSEU follows the topics of DCSEU's application, which rests on last fiscal year's form. Solar keeps Threshold's own order with benefit letters ahead of income papers, because DOEE links no current Solar for All application and its July 2022 guidance checks benefit letters first. Section names and line labels are Threshold's own words. Lead has no packet.

Known gaps, none applied because each would change an answer or the checker's wording:

- A request can still ask for the Employment Verification Form "filled in by this employer", though the worker fills in the first page. The sentence is the checker's and was left alone.
- DCSEU's Fiscal Year 2026 application asks for proof of income from within the past year. The checker still treats a pay stub older than 30 days as one for a person.
- The same form asks for a benefit letter dated on or after October 1, 2024. No date is checked.
- Solar's 2022 guidance says DOEE checks current LIHEAP households itself, so a LIHEAP letter may not be needed. The checker still reads one.
- A note on DOEE's Lead page says the Employment Verification Form may no longer be in use. The page and the 2021 guide still ask for it, and so does the checker.

Salesforce shows the program the website calls Efficiency as DCSEU. DCSEU's own name for its household program is the Affordable Home Electrification Program. The program key and the website's wording are unchanged.

Where a program's documents do not mention a paper, the app says "Ask a person", not "refused". Threshold's own working assumptions, such as the sample households' review date, what happens to W-2s in January and how paydays are counted, are labelled as assumptions on the Programs & rules page.

## Income limits and benefits in the eligibility engine

- **80% AMI limits:** DCSEU's table, effective July 2026: $93,050, $106,350, $119,650, $132,900, $146,200, $159,500, $172,800 and $186,100 for one to eight people. Larger households use the same formula, which is not published. The sample households were generated with the earlier limits and have not changed.
- **LIHEAP:** SNAP, TANF or SSI meets the income test (FY27 detailed model plan, question 1.4).
- **Efficiency:** SNAP, TANF and SSI are on DCSEU's list of qualifying programs.
- **Solar:** SNAP, TANF and SSI are listed in DOEE's July 2022 guidance, which may have been replaced.
- **Weatherization:** unchanged. The FY27 plan counts SNAP, while an older DC page says SNAP alone is not enough.
