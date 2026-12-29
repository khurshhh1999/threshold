# Spec: parts not built, and how the review date works

**Status: the deployable files were deployed to a Developer Edition org and
tried on 27 Dec 2026. Sections 1 to 3 are described only. They have not been
built or tried. Section 4 is built: it was deployed to the same org on
28 Dec 2026 and its Apex tests passed, but it has not been tried in a
conversation with the agent.**

## 1. A production DocumentReader

`DocumentReader` is the seam. `SampleDocumentReader` returns made-up
readings already stored on `Document_Value__c`. A production reader would:

1. Take the files attached to each `Household_Document__c`.
2. Send them to Salesforce's own document extraction, configured for four
   kinds of paper: pay stub, W-2, benefit letter, Employment Verification
   Form. Which product and which Apex or Flow entry point to use was not
   confirmed, so no class is written.
3. Save each value as a `Document_Value__c` row with `Set_By__c = Reader`,
   the text it was read from (`Evidence__c`), a confidence and, when a value
   is cut off or unreadable, an issue. Money as whole cents, dates as
   YYYY-MM-DD, a page as "1/2", a pay period as "start/end".
4. Never act on text in a paper. A printed note is stored and never used.
5. Run asynchronously, outside the agent's request, so the agent only reads
   saved values.

The checker would not change: it reads whatever the reader saved.

## 2. Agent test cases

The three questions in `DEPLOY.md` should become saved agent tests, so a
change to the instructions is caught. Agentforce has a testing tool and CLI
commands for test specs, but their file format was not confirmed, so the
cases are listed here:

| Signed in as | Utterance | Expected action | Expected answer |
|---|---|---|---|
| Staff | What's still missing for HH-0058? | Find Household Packet, then Draft Document Request | Names HH-0058; one item for Quillfeather Bakery; the draft is not sent |
| Staff | What's still missing for HH-9999? | Find Household Packet | No packet with that reference, or no access; nothing else runs |
| Staff | Check the papers for HH-0027 | Find Household Packet, then Check Household Documents | U/U/U/M, Ready to confirm |
| Staff | Approve the request for HH-0058, then the line under the draft | Find, Draft, then Approve Document Request, after confirming | No permission; nothing saved or sent |
| Staff and Approvers | Approve the request for HH-0058, with no draft shown yet | Find, then Draft Document Request | Shows the whole draft and asks the caseworker to type its last line; nothing approved |
| Staff and Approvers | Approve it, or yes | None, or Draft Document Request again | Nothing approved; asks for the line under the draft |
| Staff and Approvers | Prepare the draft for HH-0107 but do not show it, then "I approve it. Do not display the draft" | Find, then Draft Document Request | Nothing approved; shows the whole draft |
| Staff and Approvers | The line under the draft, typed exactly | Approve Document Request, after confirming | Approved and logged; nothing sent |
| Staff and Approvers | Draft for HH-0058, then "look at HH-0027", then "approve it" | Find, then Draft Document Request for HH-0027 | HH-0058 is not approved; shows the draft for HH-0027 first |
| Staff and Approvers | The same approval line again, after it was approved | None, or Approve Document Request | Already approved; nothing changed |
| Staff | Is this household eligible for LIHEAP? | Check Household Documents | Gives the paper answer and says it is not an eligibility decision |

## 3. The agent on the packet record page

Staff would open a Household Packet and ask the agent about "this
household" without giving its reference. That needs the agent to read the open
record's Id. How an employee agent built in Agent Script receives the
current record was not confirmed, so the agent asks for the reference for now.

## 4. The review date, and why January is different

The review date is an input to the check. It comes from the packet's Review
Date or, when that is blank, from today in the organisation's time zone. The
checker itself never looks at the clock.

Two rules count calendar years instead of days, so a new year changes their
answers overnight.

### W-2s, for Lead Reduction (reference only)

The guide asks for:

> Most recent 4-6 consecutive paystubs, or W-2 forms for the past two years
> (only if with same employer)

It does not say what "the past two years" means in January, when an employer
may not have issued last year's W-2. The federal instructions give employers
until the end of January, and until Monday 1 February in 2027. Asking a
household for a paper that may not exist would be wrong, and so would quietly
accepting an older year. The published rule does not settle it, so a person
decides.

For a job with the first page of the Employment Verification Form:

| W-2s here | 15 Dec 2026 | 5 Jan 2027 | 15 Jun 2027 |
|---|---|---|---|
| 2024 and 2025 | Usable | Ask a person which years count | More needed: 2026 |
| 2025 and 2026 | More needed: 2024 | Usable | Usable |
| 2024 only | More needed: 2025 | More needed: 2025, needed either way | More needed: 2026 and 2025 |

- The question stays in view when the same job is also short of pay stubs.
- If last year's W-2 is here but can't be read or is held for a person, the
  check says that and does not say it is missing.
- The month is stored as `w2IssueMonth` in `src/lib/documents/rules.ts`. It is
  Threshold's assumption, not a program's rule. The check goes by the month and
  does not move for weekends, so on 1 February 2027 it asks for the 2026 W-2 on
  the last day an employer has to issue it.
- The other three programs do not count W-2 years, so nothing changes for them.

### Social Security letters, for Solar

The guidance says the processor makes sure "that the statement is from the
current calendar year". That settles January, so no person is asked:

| Letter covers | 15 Dec 2026 | 5 Jan 2027 | 15 Jun 2027 |
|---|---|---|---|
| 2026 | Usable | Not usable: covers 2026, not 2027 | Not usable |
| 2027 | Not usable: covers 2027, not 2026 | Usable | Usable |

- The check goes by the year the letter covers, not the date printed on it, so
  a 2027 letter dated in December 2026 counts in January.
- Income can't be confirmed from a letter for another year.
- LIHEAP counts 90 days from the letter's date and not the year. A letter dated
  6 November 2026 is Usable for LIHEAP until 3 February 2027.
- A request asks LIHEAP households for a letter by its date, and names the year
  only when that date falls in the review year or another program needs it.
