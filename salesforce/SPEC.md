# Spec: parts not built, and how the review date works

Sections 1 to 3 are described only and not built. Sections 4 to 6 are built
and were tried in a Developer Edition org on 30 Dec 2026. They give the reasons
behind what was built.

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

Where the text was read, and when, is in `docs/DATA_SOURCES.md` in the repo
root.

### W-2s, for Lead Reduction (reference only)

The guide asks for:

> Most recent 4-6 consecutive paystubs, or W-2 forms for the past two years
> (only if with same employer)

It does not say what "the past two years" means in January, when an employer
may not have issued last year's W-2. The federal W-2 instructions generally
give employers until 1 February 2027 for 2026 W-2s. On 5 January 2027 the two
years could be 2026 and 2025, or 2025 and 2024. The published rule does not
settle it, so when the answer turns on that, a person decides. When the
household is short under both readings, the check says what is needed.

For a job with the first page of the Employment Verification Form:

| W-2s here | 15 Dec 2026 | 5 Jan 2027 | 15 Jun 2027 |
|---|---|---|---|
| 2024 and 2025 | Usable | Ask a person which years count | More needed: 2026 |
| 2025 and 2026 | More needed: 2024 | Usable | Usable |
| 2025 only | More needed: 2024 | More needed: one more, 2026 or 2024 | More needed: 2026 |
| 2024 only | More needed: 2025 | More needed: 2025 | More needed: 2026 and 2025 |
| One with a year that can't be read, and no 2026 | More needed | More needed: a clear copy | More needed |

- With the two older W-2s but no form, or from different employers, January's
  answer is More needed too, because no choice of years fixes that.
- The question stays in view when the same job is also short of pay stubs.
- If last year's W-2 is here but is held for a person, the check says that and
  does not say it is missing.
- The month is stored as `w2IssueMonth` in `src/lib/documents/rules.ts`. It is
  Threshold's working assumption, not a program's rule. The check goes by the
  month, so on 1 February 2027 it says a 2026 W-2 is needed on the last day an
  employer has to issue it.
- The other three programs do not count W-2 years, so nothing changes for them.

**What it does not change.** The January rule changes Lead's answer and its
reason, and nothing else. With the 2024 and 2025 W-2s and the form on
5 January 2027:

- The household's queue is Request needed, not Needs a person. The
  question shows only in Lead's answer.
- The staff list asks for four pay stubs in a row for Lead. Household text
  excludes Lead-only parts. It never asks
  for a W-2, in January or later, even when Lead's reason says a 2026 W-2 is
  also needed. Four stubs in a row with the form are the other way to meet the
  rule.

### Social Security letters, for Solar

The guidance says the processor will "make sure that the statement is from the
current calendar year". Threshold reads that as the year the letter covers,
not the year it is dated. That reading is Threshold's own. The guidance does
not say which it means, and no program staff have confirmed it. Under it:

| Letter covers | 15 Dec 2026 | 5 Jan 2027 | 15 Jun 2027 |
|---|---|---|---|
| 2026 | Usable | Not usable: covers 2026, not 2027 | Not usable |
| 2027 | Not usable: covers 2027, not 2026 | Usable | Usable |

- A 2027 letter dated in December 2026 counts in January.
- **On 1 January every household with only the old year's letter is affected at
  once.** The letter turns Not usable for Solar, the request asks for the new
  year's, and income can't be confirmed from these papers for the whole
  household.
- LIHEAP may still accept the same letter, because it counts 90 days from the
  letter's date and not the year. A letter dated 6 November 2026 is Usable for
  LIHEAP until 3 February 2027, while Solar and the income check refuse it.
- A request asks LIHEAP households for a letter by its date, and names the year
  only when that date falls in the review year or another program needs it.

### Open choices for the organisation

- Should a January W-2 question put the household in Needs a person? It does
  not today, because Lead is reference only.
- Should a Social Security letter for the old year go to a person in January,
  or still allow income to be confirmed, instead of being refused on the first
  day of the year?
- Who sets the review date, and should approving save it when it is blank?

## 5. Reader versions

What a version may say, how strict the check is and what it can't prove are in
the README. This is why it is built this way.

| Choice | Reason |
|---|---|
| A prompt template writes, not the chat agent | There is no action that takes wording, so the agent can't save its own |
| The script starts the writing, not the chat model | Left to choose, the model often skipped it and made up a text |
| Naming another version ends the old approval line | The model sometimes put the old line under words of its own. The line has to stop working even when the model is wrong |
| The check locks the checker's own sentences | A fact the code doesn't know stops the rewrite, so nothing is left out in silence |
| Each item is checked on its own line, and a choice of two papers in two halves | Otherwise two dates could swap papers and still both be present. A review found that they could inside "a pay stub ..., or a letter ...", so each half now has to hold its own dates, year and conditions |
| A date is locked with the words around it, and "the newest" with its date | A trial request lost "on or after" and was approved. A review then dropped "the newest" and still passed |
| Outside the items, only fixed sentences | A list of forbidden words can't hold every way to add a paper or a promise. There, nothing outside a short list is accepted |
| Inside an item, lists of forbidden words | The model has to be free to write there. **A word that is on no list gets through, and the check does not see "not" or what a sentence means** |
| A refusal is one fixed sentence | The reason can quote unchecked words, and what the agent is given it may repeat |
| All model calls finish before a record is held | A slow call must not keep others out of the record |
| One household per call | Each call takes seconds, and an action has 60 |
| A checked version has its own approval line in the script | Showing the template afterwards used to replace the line on screen |
| The script says when the typed line matches | Left to the model, it showed the text again and did not approve |
| No second model checks the first | It would be another opinion, not a proof. A person who reads the language approves |
| Edit access is read from the packet's shares before writing | Salesforce's own answer, `UserRecordAccess`, also needs the edit permission on packets, which nobody is given. In a test it said no for someone who could save |

Limits: 320 characters for short, 4,000 for the others and for what the
template returns, 16,000 for the saved facts and marked text.

### Open choices for the organisation

- Should the log record that the approver reads the language? Today it only
  keeps who approved, the version and the words.
- Is the model the template uses acceptable? It is set in Prompt Builder.

## 6. The visit brief

What a brief holds and what it can't promise are in the README. This is why it
is built this way.

| Choice | Reason |
|---|---|
| The visit date is the checker's date for the brief | One date for every window, age and year. A second set of date rules would drift from the first |
| Nothing is saved, not even the visit date | A brief is a look ahead. Saving the date would change the household's answers and end approvals |
| A visit date before today is refused, a default in the past is not | A person who types a past date has probably mistyped. The saved review date is a fact, so it is used and the brief says it is in the past |
| Who a paper comes from is a field on the rule | It is data a person can read, correct and cite. Left to the model it would be a guess |
| One value for each rule, blank when the rule covers letters from several agencies | A wrong agency on a page a worker carries is worse than "source not recorded" |
| The checker tags each needed part with the paper it asks for | The brief then looks the rule up. It never works out from the wording which paper a sentence means |
| "What counts" is the rule's stored reason, and the dates are the checker's lines | Neither is model text |
| Confirm in person reads the checker's own held checks | The same test, `DocumentChecker.blocking`, that sends a paper to a person. Nothing is worked out a second time |
| Apex returns the brief as one text, and the script keeps it | With reader versions the model skipped actions and made text up. A whole text shown word for word leaves it the least room, and follow-up questions are answered from the kept copy |
| The model chooses to run the action, and passes the date | Measured first, as the README records. The script does not read dates out of a person's words |
| Addresses are left out | The worker can see the record. The chat model does not need both addresses |

### Open choices for the organisation

- Should a rule hold a source for each benefit, so SNAP, TANF and LIHEAP letters
  can name an agency once someone has confirmed it?
- Should a brief be saved, or printed from a screen no model writes? Today it
  exists only in the conversation.
- Should "Ask a person" answers that are staff decisions be listed apart from
  things to confirm with the household?
- Is there a latest visit date that makes sense?
