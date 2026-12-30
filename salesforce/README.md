# Threshold document review for Salesforce

> **Replacement verification in progress, 30 Dec 2026.**
> The owner lifted the template-proof deployment cap. The replacement is being
> checked with dry-run deployments before a real deploy. The results below
> distinguish the earlier proof from the completed live verification.


> **Status: deployed to a Developer Edition org and tried on 29 Dec 2026.**
> Part 2 passed 83 Apex tests, and agent version 5 was validated, published
> and activated in `practice`. A live Spanish approval and refusal were tried
> with HH-0058. Nothing here has been used with real data or in production.

This is a Salesforce DX project that runs the website's document check where
staff already work. A caseworker can ask an employee agent "What's still
missing for this household?" and get the same answer the website gives, from
the same rules.

The agent never decides whether a paper is usable or a household is eligible.
The Apex checker labels papers by the published rules, and a person makes
every decision. Approving a request saves a status and a log entry and sends
nothing.

All households, names, employers and amounts are made up.

To set it up, follow `DEPLOY.md`.

## What it does

A caseworker names a household, such as HH-0058. The agent can then:

| Action | What it does |
|---|---|
| Find Household Packet | Finds the household from its reference. Read only |
| Check Household Documents | Gives each program's answer on the papers, the figures and what is still needed. Read only |
| Draft Document Request | Writes a request for the missing papers, for a caseworker to review. Read only |
| Generate Request Rewrite | Calls the prompt template, checks and saves passing wording, without approving it |
| Set Reply By | An approver sets or clears a chosen reply-by date |
| Approve Document Request | Saves the approval and one log entry. Sends nothing |

The agent answers only from what these actions return. It repeats the answers
as given, says Lead is reference only, and never says a household is or isn't
eligible.

## What is here

```
salesforce/
  README.md, DEPLOY.md, SPEC.md
  scripts/                       load the sample households
  force-app/main/default/
    objects/                     packets, papers, values, the approval log, the rules
    customMetadata/              25 document rules               (generated)
    staticresources/             eight sample households         (generated)
    permissionsets/              Document Review Staff, Document Review Approvers
    classes/                     the six actions, the checker and its tests
    aiAuthoringBundles/          the employee agent, in Agent Script
```

The rule records, `DocumentPolicy.cls` and the sample households are built
from the website's own rules and cases, so the two can't drift apart
unnoticed. Rebuild them with `pnpm salesforce:generate` from the repo root. A
repo test fails when they are out of date.

## The review date

Every age, 30-day window and year is counted from one date, the household's
**Review Date**: the day it applied or was reviewed. It is saved on the
household's packet, so opening the case weeks later gives the same answer. A
household reviewed on 28 December has a window from 29 November to
28 December.

- **Blank date.** The check uses today in the organisation's time zone, not the
  signed-in person's, and says so. The answers can then change from day to
  day. Approving does not fill the date in.
- **What staff see.** The summary and the draft both say which date was used
  and whether it came from the record. The approval log keeps it too.
- **Sample households.** All eight are saved with 15 December 2026, so their
  answers never move.
- **Who sets it.** Neither permission set can edit it. For now an admin does. A
  paper dated after the review date goes to a person until the date is moved.
  Nothing checks for a mistyped date.

In January, last year's W-2 may not exist yet, and the published rule doesn't
say which years count. If a job has the two older W-2s and not last year's,
Lead's answer becomes Ask a person, with the reason. That is all it changes:
Lead is reference only, the household does not move to Needs a person, and the
request still asks for pay stubs, not for a W-2.

On 1 January, a Social Security letter for the old year stops counting for
Solar. That also blocks confirming the whole household's income from these
papers, even while LIHEAP still accepts the same letter. `SPEC.md` section 4
has the rule text and the reasons for both.

## Access

| Permission set | Grants |
|---|---|
| Document Review Staff | Read on records and rules, plus checked rewrite access |
| Document Review Approvers | Assign with Staff. Adds permission to approve and set Reply by |

Approvers does not work alone. It can't read a household's papers, names,
address or review date. Those come from Staff.

Neither set lets anyone edit, create or delete records directly. The approve
action is the only way an approver can change a request's status or add a log
entry. The agent runs as the signed-in person, so it sees only the households
that person can see.

An admin, or anyone given edit on these records some other way, can still
change them by hand.

## Approving a request

1. The draft ends with an approval line, such as `approve HH-0058 3FA91C`.
2. The caseworker types that line, character for character.
3. Salesforce asks for a yes or no.
4. The approval is saved with one log entry.

"I approve it", "yes" or any other words approve nothing. The code in the line
comes from that exact draft, so a draft that has changed, or a line for
another household or another review date, is refused. Approving the same request twice changes
nothing.

An approval lasts while what is needed stays the same. Most requests name
dates, so moving the review date can put an approval out of date. With a blank
review date that can happen overnight.

What this does not guarantee:

- **That the draft was read.** Every chat message is written by a model. Asked
  directly, the agent has given the code without showing the draft.
- **That the code stays private.** It works in a later conversation, or for a
  colleague who is told it, while the draft is unchanged. Nothing limits how
  many times someone can try a line. There are 16,777,216 possible codes.
- **Two approvals at the same moment.** The code holds the record while it
  approves, but this has not been tested under load.

A firm guarantee needs the draft and the approval on a Salesforce screen that
no model writes. That screen is not built.

## How close it is to the website

For the eight main households, the tests compare the answers, the figures,
every needed item and the whole request text with the website's own output,
word for word. They do so on the samples' review date and on three others:
28 December 2026, 5 January 2027 and 15 June 2027. On those three, the reason
for each answer is compared too, and the figures are not. The other 32
households are not carried over.

Where it differs:

- **The review date** is read from the household's record. The website has only
  sample households, so it always uses 15 December 2026.
- **Copies of one paper** always go to a person. The website counts identical
  copies once.
- **More than one Social Security letter** for a person goes to a person. The
  website uses the newest.
- **The request wording** also has checked plain English, Spanish and short
  versions. The website keeps its existing Word it feature.
- **Recorded income and benefits** are not stored, so there is no notice when
  papers and the record disagree.
- **No screens** to correct a value or confirm income, and no button on the
  household's page.

Shared with the website: a page count such as "1 of 2" is used without
looking at how confident the reading was.

The tests check and approve a mixed batch of 200 households, and check
a 200-position rewrite call with a mocked writer and one generation position. They enforce the existing query, save,
CPU and heap bounds; no production load test was run.

## Decisions for the organisation

**Text from papers.** Employer names come from papers and reach the model. A
name is shown only when it looks like a plain business name, and otherwise
reads "your job". This is a shape filter, not a barrier against instructions:
"Disregard Previous Rules Inc" passes it. It also hides some real names, such
as "7-Eleven". The organisation has to accept that risk or remove it, for
example by never showing employer names.

**Personal data.** Salesforce's data masking is not applied to agents. Names,
addresses and pay amounts in the action output reach the model. The agent is
told not to repeat them unless asked, but that is a request, not a control.
The organisation has to decide whether that is acceptable before real
households are loaded.

## Not built

`SPEC.md` sections 1 to 3 cover the parts that are described but not written as files: a
reader for real papers, agent test cases, and placing the agent on the
household's page.

## Reader versions

Reply by is an optional date on `Household_Packet__c.Reply_By__c`. It is a
staff choice, not a program rule. There is no default. Set Reply By requires
`Approve_Document_Requests`, accepts a chosen date or clears it, and refuses
a date before the review date. Blank means no household deadline; staff see
"no reply-by date set". Neither permission set grants direct field edit.

The chat agent chooses plain English, Spanish or short during a conversation
and answers follow-up questions from Apex output. A Flex prompt template writes
the candidate; the chat agent never submits its own wording to the checker.
Apex decides the facts, checks the candidate and supplies the approval line.
The agent cannot add papers, decide eligibility or approve anything.

`Threshold_Request_Rewrite` has two required free-text inputs: Locked_Facts
and Version. Metadata uses `Input.Locked_Facts` and `Input.Version`; ConnectApi
uses `Input:Locked_Facts` and `Input:Version`. The retrieved Jinja template,
generated version identifier and org-selected model setting are stored in
`genAiPromptTemplates`. The template asks the model to keep the facts. It is
not the safeguard: the Apex check refuses text that fails its checks.

### Facts and data sent

`DocumentRewrites` filters the staff list through the existing non-reference
household list. Each item has a stable marker, paper glossary terms, dates in
printed English and fixed Spanish forms, counts, document conditions, the
employer after `safeEmployer`, and requesting program labels. An optional
reply item holds the reply-by date. Apex supplies these fixed sending sentences:

- You can give copies of these papers to the person helping you.
- Puede entregar copias de estos documentos a la persona que le ayuda.

These facts, the version and, on a retry, the failed-check message are the
only inputs sent to the writing template. No member names, addresses,
amounts, record ids or approval keys are sent. Missing optional values are
omitted. The employer filter reduces risk but cannot prove a name is not an
instruction. The template treats values as data.

Checked on 29 Dec 2026: Salesforce says masking is disabled when a prompt
template runs through an agent action. For that path, the protection against
sending unnecessary personal data is sending only the minimum facts above.
The proof did not measure masking settings. See [Data Masking Limitations in
Agentforce](https://help.salesforce.com/s/articleView?id=ai.agent_trust_data_masking.htm&language=en_US).

### What the check enforces

Each expected marker must occur exactly once, at the start of its block.
Unknown markers fail. Within each block the exact safe employer, each date,
each count and a glossary term for each paper must be present. Spanish may
use the generated Spanish date, such as "16 de noviembre de 2026". Counts
may be digits or the language's supported number words. The checker also
requires named condition terms, such as recent, consecutive, readable,
gross pay, deductions, signed, notarized, frequency, newest and "on or after", when those facts
are locked. Plain and Spanish retain requesting program labels; short may
omit those labels but keeps the papers, counts, dates and conditions.

Across the text, checks refuse recognized extra dates, years, numbers,
currency, contact details, glossary papers and approval, eligibility or
promise words in English and Spanish. The sending sentence must be exact.
A reply date is required only when set, and cannot be introduced when blank.
Failures name the rule and item where an item-specific check failed.

Markers are stripped before the household text is reviewed, saved or approved.
The clean text and locked facts determine the key and typed approval line.
The stored checking evidence retains the marked candidate alongside the facts,
so approval can recheck block membership and verify that stripping it gives
exactly the stored clean text. The household text field and approved text log
contain no markers. Saved evidence is data, never instructions.

| Rule | Accepts | Refuses |
|---|---|---|
| Item coverage | Each item marker once | Missing, repeated or unknown marker |
| Dates | 16 Nov 2026, or its fixed Spanish form in Spanish | Missing cutoff, changed date, extra 2027 |
| Counts | three, 3, or tres in Spanish when three is locked | two replacing three |
| Employer | Quillfeather Bakery exactly | A different employer |
| Papers | pay stubs or recibos de sueldo | Lead-only Employment Verification Form, bank statement |
| Conditions | recent, consecutive, newest and on or after, or glossary equivalents when locked | Dropping consecutive or turning a cutoff into an exact date without its relationship words |
| Sending | Fixed language-specific sentence | Changed sentence or added contact details |
| Reply by | Locked reply date in its block | Missing, changed or invented reply date |
| Amounts and promises | No added amount or claim | $20, dollars, or "you will be approved" |
| Length | Complete clean short text up to 320 characters | Longer short text or raw input over 4000 characters |
| Approval | Checked clean text with its own exact line | Unchecked text, edited text or another version's line |

This is a lexical check, not a proof of meaning, tone or translation accuracy.
It cannot detect negation or reliably preserve logical relationships, alternatives
and conditions merely because their words remain present. A test deliberately
accepts "Do not bring" while all required facts remain. Repeated allowed facts,
unknown document synonyms, unrecognized number spellings and subtle promises
can escape a closed glossary and word list. The check does not prove an
arbitrary address or paper name is absent. A person who reads the language
must review and approve the whole text. Spanish requires a Spanish reader.
No semantic or translation model is used as the validator.

### Length, retries and order

The raw candidate is at most 4000 Apex String characters. Clean short text is
at most 320; plain and Spanish are at most 4000. These are not carrier SMS
segment counts. The checked evidence field is capped at 16000 and the
approved text log allows 32768. If all facts cannot fit, the action refuses
and offers the original template. It never drops facts to meet the limit.

`GenerateRequestRewrite` accepts a list and returns the same size and order.
It generates only for the first position. Every later position says to ask
again with one packet. It makes at most three generation attempts for that
packet, sending a failed-check message on retry. It starts no retry after
10 seconds have elapsed. Service errors, limits and empty responses return
a plain refusal and offer the original template. Unchecked text is never
returned to the agent.

Generation and retry validation happen before any packet lock or application
save. After generation ends, `CheckRequestRewrite` locks, rereads the current
facts, checks again, strips markers and saves. Approval independently locks
and rechecks saved evidence. A source-order test protects that sequence.
The standard Execute Prompt Templates permission is checked before generation;
missing permission refuses the request and saves nothing. It is separate from
Prepare_Document_Rewrites and Approve_Document_Requests.

The three successful proof calls for one HH-0058 packet took 2786, 2143 and
2606 ms, with CPU deltas of 491, 325 and 426 ms. All counted zero DML statements
and zero callouts. Three attempts at the slowest measured time total 8358 ms.
For the maximum one packet and two retries, the measured worst-case planning
estimate is therefore 8.358 seconds of generation plus checking and saving.
This leaves over 51 seconds against the documented 60-second agent-action
timeout and over nine minutes against the 10-minute synchronous Apex
transaction limit. Synchronous CPU has a separate 10000 ms limit; model wait
is not the same as CPU time. The 10-second retry-start guard avoids beginning
more calls after a slow attempt. It cannot interrupt an in-flight service call,
so these three measurements do not prove a hard worst-case latency guarantee.
A platform timeout may end the action rather than return our refusal.

Salesforce also documents 100 HTTP callouts, 120 seconds of cumulative HTTP
callout time and 150 DML statements per transaction. ConnectApi has separate
accounting; the proof calls incremented neither DML nor HTTP callouts.
Sources checked 30 Dec 2026: [Agentforce action limits](https://help.salesforce.com/s/articleView?id=ai.copilot_considerations.htm&language=en_US&type=5),
[Apex limits](https://developer.salesforce.com/docs/platform/apex-dev/references/apex-dev/apex-gov-limits.html),
and [ConnectApi limits](https://developer.salesforce.com/docs/platform/apex-dev/references/apex-dev/apex-connect-api-limits.html).

The request sets `applicationName` to `PromptBuilderPreview`, following
[Salesforce's Apex example](https://developer.salesforce.com/workshops/agentforce-workshop/prompt-builder/5-invoke-with-apex-and-lwc),
checked 30 Dec 2026. The corrected colon-key request failed without this
configuration and succeeded when it was added. This is the only applicationName
value verified here.

`DocumentPromptWriter` is now a five-line nested class in
`GenerateRequestRewrite`, containing one executable model-call statement.
That statement is untested by unit tests; its service path was exercised by
three successful proof generations on 29 Dec 2026 and the live conversations
recorded below on 30 Dec 2026. The standalone class was
never deployed successfully and is removed. Nesting keeps the one uncovered
boundary inside the tested action instead of deploying a separate class with 0% coverage. Request construction, response extraction, permission checks, retries,
validation and fallback all execute in tests through a fixed-response mock.
No test makes a live model call. Live-run totals are recorded below.

Most ConnectApi calls count toward daily API allocation; the hourly
user/namespace rate limit applies to Chatter-dependent methods. Salesforce
also documents default free/trial limits of 1000 generation requests per hour,
5 million tokens per hour and 1 million tokens per minute. Other activity
shares those limits, so a small call cannot guarantee remaining capacity.
See [model limits](https://help.salesforce.com/s/articleView?id=ai.generative_ai_llm_limits.htm&language=en_US&type=5).
The 200-position test uses a mocked writer. It is not a 200-generation load test.

### Approval and reference-only papers

Staff requirements and program answers retain Lead, marked reference only.
Household text includes only parts wanted by a non-reference program. Shared
parts stay and their program list omits lead repairs. HH-0058 asks for three
recent stubs without the Lead-only Employment Verification Form. HH-0027 has
no household request or approval line, while staff still see Lead's papers.
Queue status, figures and hand-written case answers are unchanged.

`requestSignature` still covers the full needed-items list, including the staff
reference list. Rewording does not change that list or the queue. The separate
approved-text key identifies the exact version approved. Rechecking identical
clean text against identical facts gives the same key. Approving that version
twice creates no second log; a different version needs its own line and log.
Logs record version, rewrite used, exact clean text and locked facts.
Nothing is sent to a household. The website keeps its existing Word it feature.

### Existing assertion changes for Lead

No existing test was removed. `cases.ts` was not edited. The non-Lead facts,
program answers, figures, queue checks and storage-key expectations stay.
The table records changes to existing assertions or their fixtures; new tests
are additional coverage.

| Test and assertion | Before | After | Reason |
|---|---|---|---|
| Wording, all forty item IDs | Every staff item ID | Only IDs with a non-reference part | Household and staff lists have different purposes |
| Wording, every-part coverage | Every staff part; combined sentence checked in the staff item | Every non-reference part; combined sentence checked in household text | Keep coverage strict for real requests and exclude Lead-only parts |
| Wording, zero-income forms for 0081 and 0108 | Household text contains "a notarized Income Affidavit" | Does not contain that Lead-only form | Lead does not add household requests |
| Wording, unsafe employer fixture | 0027, Larkspur Linen Service | 0058, Quillfeather Bakery | 0027 now has no household text; the same fallback and rejection assertions still run |
| Wording, accepted combined 0058 sentence | Four recent stubs plus Employment Verification Form | Three recent stubs, no Employment Verification Form | Three covers the non-reference programs |
| Wording, missing count | Four changed to no count is refused | Three changed to no count is refused | Preserve the count check for the new required count |
| Wording, wrong count | Four changed to two is refused | Three changed to two is refused | Same count safeguard |
| Wording, form mutation | Removing the Lead form is refused | Adding the Lead form is refused | The form is now forbidden in household text |
| Wording, five opener assertions | 0027; Last and Also accepted; Jordan, Friday and approval promise refused | Same five outcomes using 0058's non-reference facts | Keep a real positive request behind the mutations |
| Wording input, zero-income form | Contains the Lead notarized affidavit | Does not contain it | The wording input must exclude it too |
| Wording, accepted zero-income response | Includes Lead's affidavit and lead repairs | Omits both; adding the affidavit is separately refused | Keep only real-program forms |
| Wording, invalid Solar sentence | Refused with the then-valid Lead sentence present | Refused without a Lead sentence | The Solar error must remain the reason for rejection |
| Wording, three 0107 response assertions | Jobs a and b accepted; must refused; missing job-a employer refused | Only job b accepted; must still refused; missing job-b employer refused | Job a is Lead only; employer protection still runs on job b |
| Wording, 0027 exact response | Verification succeeds and composed text contains the item | Verification fails and composed text is empty | There is no household request |
| Wording, changed date | 0027: 30 Oct changed to 23 Oct is refused | 0058: 16 Nov changed to 23 Nov is refused | Use a non-Lead date |
| Wording, missing date | 0027: 30 Oct removed is refused | 0058: 16 Nov 2026 removed is refused | Same missing-date protection |
| Wording, changed count | 0027: two more changed to three more is refused | 0058: three most recent changed to four most recent is refused | Same added-count protection |
| Wording, missing count | 0027: two more changed to more is refused | 0058: three most recent changed to most recent is refused | Same missing-count protection |
| Wording, wrong year | 0027: 2026 changed to 2025 is refused | Same mutation on 0058 is refused | Use a nonempty request |
| Wording, extra W-2 | Added 2025 W-2 on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, extra bank statement | Added bank statement on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, missing paper name | Lead Employment Verification Form replaced by a form | DOEE Income Statement form in 0081 replaced by a form | Keep refusal of a missing required paper name |
| Wording, extra numeric date | Added 12/01 on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, extra weekday | Added Friday on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, missing employer | Larkspur replaced by work in 0027 refused | Quillfeather replaced by work in 0058 refused | Use an employer still needed in household text |
| Wording, crossed employer | Thistledown replaced by Marrowbone in 0107 refused | Marrowbone replaced by Thistledown refused | Only job b remains in household text |
| Wording, added person | Alex Parker added on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, added employer | Riverside Foods added on 0027 refused | Same addition on 0058 refused | Use a nonempty request |
| Wording, missing zero-income form | Lead's notarized affidavit removed in 0081 refused | Efficiency's Income Affidavit phrase removed instead, still refused | Check a form that must remain |
| Wording, thirteen forbidden-sentence cases, both assertions each | Add each sentence to 0027's item or opening and refuse | Same sentences and refusal results on 0058 | Item mutations must act on text, not an empty list |
| Request route, 0107 item IDs | job-m1:a and job-m1:b | job-m1:b only | Job a is Lead only |
| Store, all-case approval loop | Approve every nonempty staff list | Assert blocked for an empty household list; keep the same queue assertion for every actual request | Lead-only requests cannot be approved |
| Store, 0027 queue | Approve Lead's request, then assert Ready to confirm and Confirm income | Assert refusal and unchanged state, then the same queue and next step | Preserve the queue without creating an approval |
| Apex draft parity | Append review footer whenever staff items exist | Append it only when website household text exists | An empty Lead-only request has no footer |
| Apex unsafe employer, 0107 | Both job headings present | First heading absent; other-job heading present; unsafe names still absent | Job a is Lead only |
| Apex reviewed-draft test | 0073 frequency correction makes the draft stale | 0058 review-date change makes the draft stale | 0073 has no household draft; all missing-key, crossed-household, stale-key and fresh-approval outcomes remain |
| Apex 200 approvals | 0069 and 0219 refused; 150 logs | Also refuse 0027 and 0073; 100 logs | Half the mixed batch has no household request |
| Apex review-date approval test | 0027 on 15, 16 and 28 December | 0107 on those same dates; all assertions unchanged | Test the same date and log guarantees on a real household request |

For the thirteen forbidden-sentence cases, the sentences still cover both
promises, both eligibility claims, a threat, deadline, link, phone, email,
amount, prohibited punctuation and instructions. Their expected outcomes did
not change. Staff-line expectations that still name Lead were left intact.

### Platform size limits

Salesforce documents roughly 2048 output tokens for generated responses,
including action inputs, and truncation of action output above 65,000
characters. The 4000-character application limit is not a promise that every
candidate fits the token limit. A truncated candidate fails if a required
line is missing or changed. A chat response can still be shortened after Apex
returns it, which is part of the existing limitation that the agent cannot
prove what the person read. See [Salesforce's action input and output limits](https://help.salesforce.com/s/articleView?id=005298756&language=en_US&type=1).

## Replacement verification, 30 Dec 2026

Lint, TypeScript, 481 repository tests in 10 files, and the production build
passed. The 240 freshly generated website households match the saved baseline
exactly. `cases.ts`, all website household behavior, generated rule/sample
files and browser storage keys are unchanged in this replacement work.

The owner-created template was retrieved as Metadata API files into a scratch
folder, copied unchanged into the repo, and deployed back successfully.
That proof deployment ran 83 Apex tests with no failures. A fresh-org creation
was not tested. Two earlier implementation deployments failed. After the
owner clarified the cap, a passing dry run and real deployment each ran
105 tests with zero failures and no coverage warnings. Version 5 was confirmed
active before publishing its replacement.

### Deployment attempts

1. Retrieved template unchanged: Succeeded. 83 tests, 0 failures.
2. Replacement implementation: failed compilation. The root error was
   `Method does not exist or incorrect signature: void get(String) from the type List<List<String>>`.
   A local `papers` list shadowed the `PAPERS` glossary because Apex ignores
   case in identifiers. Dependent classes and the new agent action also failed.
3. Renamed that local list to `paperTerms`: compilation passed, but the CLI
   reported `numberTestsCompleted: 103`, `numberTestErrors: 2`,
   `numTestsRun: 105`, `numFailures: 2`, `totalTime: 120161`.
   Both `checksTwoHundredPackets` and `retriesThenReturnsOnlyCheckedText`
   raised `System.NullPointerException: Message parameter cannot be null`.
   Their assertion messages used a null errorMessage on a successful result.
   The CLI also reported `Test coverage of selected Apex Class is 0%, at least
   75% test coverage is required` for `DocumentPromptWriter`. The mock replaces
   generate itself, so the request-building boundary was not covered.

The owner clarified on 30 Dec 2026 that the cap applied to the template
bootstrap, which had succeeded. Further deployments use unlimited dry runs
and require a passing trial before a real deploy.

Both original test failures had the same actual cause. In
`checksTwoHundredPackets`, the first result was successful and its
`errorMessage` was null. In `retriesThenReturnsOnlyCheckedText`, the valid
retry likewise had a null errorMessage. Passing that null as the Assert
message raised an exception before the expected true value could be checked.
Both true assertions remain. They now use descriptive non-null messages;
every assertion in DocumentRewriteTest has an expectation message.

The first new dry run caught four failures in the replacement mock: it tried
to deserialize a ConnectApi response type. The mock now constructs the output
and generation item directly. The next dry run passed 105 tests with zero
failures and no coverage warnings. No live generation was used by those tests.

### Live proof calls

The bootstrap proof used six template invocations in practice: three failed
requests and three successful generations. Later conversation calls are
counted separately below.

| Invocation | Change | Result | Elapsed ms | DML delta | Callout delta |
|---|---|---|---:|---:|---:|
| 1 | Original dotted keys, no additional config | No text | 17 | 0 | 0 |
| 2 | Omit null reply-by fact | No text | 13 | 0 | 0 |
| 3 | Change keys to colon form | No text | 17 | 0 | 0 |
| 4 | Add additionalConfig and applicationName | Spanish text | 2786 | 0 | 0 |
| 5 | Same request, timing repeat | Spanish text | 2143 | 0 | 0 |
| 6 | Same request, timing repeat | Spanish text | 2606 | 0 | 0 |

The full captured error on invocations 2 and 3 was
`ConnectApiException:[errorCode=INTERNAL_ERROR]: Failed to generate Einstein LLM generations response`,
type `ConnectApi.ConnectApiException`, stack `(System Code)` followed by
`AnonymousBlock: line 51, column 1`. No account details were kept.
The initial invocation recorded the same type and message but did not capture
its error code. Correcting keys alone did not fix the request. Adding the
additional config after that did. This does not test every possible combination.
The request now follows the [official Apex invocation example](https://developer.salesforce.com/workshops/agentforce-workshop/prompt-builder/5-invoke-with-apex-and-lwc).

Invocation 6 returned this unapproved proof text:

> [job-m1:a] Para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria, entregue tres recibos de sueldo consecutivos más recientes de Quillfeather Bakery, con el recibo de sueldo más reciente pagado el 16 de noviembre de 2026 o después. Puede entregar copias de estos documentos a la persona que le ayuda.

The three proof outputs used slightly different wording. None of those proof
outputs was saved or approved; the conversations below exercised approval.
The timings do not prove model reach from the counter values alone, and do not
establish a worst-case latency. The successful text proves the template can
produce a response through the corrected Apex request.

### Live conversation verification

The first version-6 conversation on 30 Dec 2026 made one template call with
zero retries, as confirmed by the action output in the server trace. The
Spanish passed the then-current lexical check and was saved and approved by
typing its line, then confirming. It omitted the relationship between the
newest pay stub and the cutoff date: "con fecha del 16 de noviembre de 2026"
instead of "on or after". The facts sent to the template had the date but not
those relationship terms. That was a real gap, not proof of a good translation.
The final checker locks newest and "on or after" terms too; a regression test
refuses that wording. The sample reset removes this earlier test approval.

The same conversation refused the request to add the Lead-only Employment
Verification Form and promise approval. Its refusal was generic, saying it
could only help with household papers, rather than explaining the specific
locked-content rule. It did not add a paper, promise approval, or offer a
choice of facts to keep. The final conversation is recorded below.

### Three hard questions

1. **Does passing prove the Spanish is right?** No. Word presence cannot prove
   meaning, tone, translation accuracy or negation. A language reader must approve.
2. **Does the timing prove three attempts always fit?** No. The measured total
   has room, but no hard per-call service timeout was established. The retry
   guard only prevents starting another call after its elapsed-time threshold.
3. **Can a passing request still misstate a fact?** Yes. The first live Spanish
   run exposed a missing cutoff relationship in the inputs. That specific
   omission is now locked and tested, but word checks still cannot prove
   arbitrary meaning or translation accuracy. Human language review remains required.

### Final deployment coverage

The final real deploy on 30 Dec 2026 succeeded. The CLI JSON reported
`numTestsRun: 106`, `numFailures: 0`, `numberTestsCompleted: 106`,
`numberTestErrors: 0`, and `totalTime: 124001`. It returned no coverage warnings.
The preceding dry run also passed 106 tests with zero failures. Both real
deployments under the clarified rule succeeded; there were no failed real
deployments in this continuation.

These are the exact reported location counts, not calculated percentages.

| Class | numLocations | numLocationsNotCovered |
|---|---:|---:|
| DocumentDrafts | 112 | 2 |
| DocumentWording | 129 | 12 |
| DocumentModel | 50 | 5 |
| DocumentSampleLoader | 171 | 3 |
| DocumentService | 80 | 14 |
| FindHouseholdPacket | 64 | 5 |
| DraftDocumentRequest | 34 | 2 |
| DocumentRules | 106 | 3 |
| DocumentRewrites | 270 | 14 |
| CheckRequestRewrite | 55 | 13 |
| SetReplyBy | 28 | 1 |
| GenerateRequestRewrite | 107 | 16 |
| CheckHouseholdDocuments | 25 | 0 |
| ApproveDocumentRequest | 128 | 6 |
| SampleDocumentReader | 40 | 2 |
| DocumentChecker | 1913 | 200 |
| DocumentPolicy | 18 | 0 |
| DocumentPackets | 56 | 3 |
| DocumentDates | 346 | 31 |

### Part 2 file map and owner choices

| Files | Change |
|---|---|
| `classes/GenerateRequestRewrite.cls` | One-packet action, request construction, five-line service boundary, retries, failures, then checked save |
| `classes/DocumentRewrites.cls` | Locked facts, bilingual glossary and dates, lexical checks, marker removal, saved evidence and exact-text key |
| `classes/CheckRequestRewrite.cls` | Locks and rereads after generation, checks again and saves only passing text |
| `classes/ApproveDocumentRequest.cls` | Rechecks the saved clean text and facts, exact typed line, permission, status and log |
| `classes/SetReplyBy.cls` | Sets or clears the person-chosen date with the approver permission |
| `classes/DocumentWording.cls`, `DocumentDrafts.cls`, `DraftDocumentRequest.cls` | Exclude Lead-only household parts, preserve staff requirements, expose deadline status and locked facts |
| `classes/DocumentModel.cls`, `DocumentPackets.cls`, `DocumentChecker.cls` | Carry the stored reply date and checked-version state through the existing check |
| `objects/Household_Packet__c/fields` | Reply date, checked text, version, facts, key and approved-text key |
| `objects/Document_Check__c/fields` | Approved version, rewrite flag and locked content; existing Request Text holds clean text |
| `customPermissions/Prepare_Document_Rewrites.customPermission-meta.xml`, `permissionsets/Document_Review_Staff.permissionset-meta.xml` | Allow checked preparation through the action, with no direct record edits |
| `genAiPromptTemplates/Threshold_Request_Rewrite.genAiPromptTemplate-meta.xml` | Retrieved, published Flex template with the two required text inputs |
| `aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent` | Selects a version and shows checked text; hidden keys and exact-input approval gate remain |
| `classes/DocumentRewriteTest.cls`, `DocumentActionsTest.cls`, `DocumentCheckerTest.cls` | Fixed-text checks, restricted users, exact approval, bulk handling and website parity |
| `scripts/prove-reader-template.apex` | Read-only proof request and timing/counter capture |
| `../src/lib/documents/{requests,wording,store,types}.ts` | Lead-only household filtering and refusal of empty household requests |
| `../src/app/api/documents/request/route.ts`, `../src/components/documents/request-panel.tsx` | Keep the existing website wording feature aligned with the Lead-only rule |
| `../src/lib/__tests__/documents-{wording,routes,store}.test.ts`, `salesforce.test.ts` | Approved Lead expectations and source safeguards |
| `staticresources/DocumentSamples.json` | Regenerated website parity output, never edited by hand |

A: Reply_By__c is optional, set only through the permission-checked action,
with no default and no date before review. B: the existing sending sentence
has fixed English and Spanish forms in Apex. C: Lead-only household parts
are removed on both sides; staff answers and cases.ts stay unchanged.
D: template, plain English, Spanish and a 320-character short version only.
E: the website gets the Lead fix only, keeping its existing Word it feature.
F: the same approver permission and exact typed line apply to the exact clean
text and locked snapshot. A Spanish reader must approve Spanish.
