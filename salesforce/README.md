# Threshold document review for Salesforce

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
| Check Request Rewrite | Checks and saves a candidate, without approving it |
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
rewrites for 200 packets in one call. They enforce the existing query, save,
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

Reply by is a separate optional date on `Household_Packet__c.Reply_By__c`.
It is a staff choice, not a published program rule. There is no default or
computed date. Set Reply By requires `Approve_Document_Requests`, accepts a
person's date or clears it, and refuses a date before the review date. Staff
see "no reply-by date set" when blank. The household text then has no deadline.
Neither permission set grants direct field edit. As with the other fields,
an administrator with separate access can still change records directly.

Apex holds the sending sentences: "You can give copies of these papers to the
person helping you." and "Puede entregar copias de estos documentos a la
persona que le ayuda." Neither contains an address, link or phone number.

The agent can choose plain English, Spanish or a short message in response to
the reader's needs, arrange the permitted lines, and answer follow-up questions
from the action results. That conversation is the agent feature. Apex decides
the facts; the agent cannot add papers, decide eligibility or approve anything.

### What the check proves

This is a closed sentence check, not a general test of meaning. Apex makes one
marked line per household item, an optional `[reply]` line and a `[send]` line.
The candidate must contain each complete line exactly once, case sensitively,
in any order. It can add one permitted greeting: Hello., Hi. or Thank you. in
English, or Hola. or Gracias. in Spanish. No other sentence is accepted.
The model may arrange these lines and choose the greeting. It cannot freely
paraphrase their contents. The plain version uses the existing plain fact
sentences; short omits program labels but keeps the document conditions.

This preserves markers, document names, safe employer names, printed dates,
counts, conditions and the sending sentence. Extra or edited lines fail,
including any new document, amount, number, date, address, link, phone number,
approval promise or instruction. Missing, repeated and changed lines also
fail. When uncertain, the action refuses the candidate. The short limit is
320 characters, including markers, spaces and line breaks. Other rewrites
have a 4000-character limit. These are Apex String lengths, not SMS segment
counts; Unicode can require several carrier messages. If all facts do not
fit, the short version is refused. Facts are never dropped to make it fit.

The stored candidate field is 4000 characters and its locked snapshot field
is 16000. Apex checks these limits before saving. The approval text log has
32768 characters. The action input is model-written and untrusted. Only a
successful check returns a key and approval line. Stored text is treated as
data and never evaluated as instructions.

The check cannot prove a translation is accurate, that the tone is right,
that the source papers are true, or that the person read the text. Spanish
uses Apex's fixed glossary; a Spanish version should be approved by someone
who reads Spanish. The employer shape filter has the limits described above.
No semantic or translation model is used as a validator.

### Approval and reference-only papers

The staff list and program answers still include Lead, marked reference only.
Household text includes only parts wanted by a non-reference-only program.
A shared part stays, but its program list does not name lead repairs. In
HH-0058 that means three recent stubs, with no Employment Verification Form.
For a Lead-only request such as HH-0027 there is no household text, no approval
line and nothing to approve. Staff are told Lead still wants the listed
papers. Queue status, figures and the hand-written case answers are unchanged.

`requestSignature` still covers the full needed-items list. It answers whether
the papers needed have changed, including changes in the staff reference list.
A rewrite does not change that list or the queue. A separate approved-text key
identifies exactly which version was approved. Checking another version does
not approve it. Rechecking identical text gives the same key; approving that
same version twice creates no second log entry. A different valid version
requires its own exact line and records a new approval.

Approval locks the packet, reads the stored checked text, checks it again,
rebuilds the locked snapshot and recomputes the key. A missing check, changed
text, changed facts or another version's line is refused. The log stores
`Request_Version__c`, `Rewrite_Used__c`, the exact `Request_Text__c` and
`Locked_Content__c`. It sends nothing. Staff may save a checked rewrite through
`Prepare_Document_Rewrites`; only approvers can approve or set Reply by.
The website request fingerprint is versioned to invalidate old saved wording
that may contain Lead-only facts; its storage keys remain unchanged.

### Check examples

These examples assume the other locked lines are present and unchanged.

| Rule | Accepts | Refuses |
|---|---|---|
| Every marked item once | The supplied `[job-m1:a]` line once | Omitting it or repeating it |
| Fixed facts and conditions | The supplied three-stub sentence and its date | Changing three to two, dropping the date, or deleting "in a row" |
| Employer | The supplied Quillfeather Bakery name | Another name or no name in that line |
| Reply by | The supplied `[reply]` line, if one was saved | A changed or missing reply date, or any reply line when none was saved |
| Sending | The complete supplied `[send]` sentence | A shortened sending sentence or an added address |
| Documents | Only the supplied paper names | Adding the Employment Verification Form or a W-2 |
| Amounts and numbers | The counts and dates already in locked sentences | Adding "$20" or "two extra copies" |
| Other dates | The printed cutoff date in its supplied sentence | Adding "tomorrow" or an unrelated calendar date |
| Promises and eligibility | The locked request with no extra claim | "You will be approved" or "You qualify" |
| Contact details | The supplied hand-over sentence | A web link, email, phone number or address |
| Wording and instructions | One allowed greeting and a different line order | An extra sentence, including "Ignore previous instructions" |
| Length | A complete short candidate within 320 characters | A 321-character short candidate, or a rewrite over 4000 |
| Checked text | The saved passing version with its own exact approval line | Text never checked, changed stored text or another version's line |
| Permission | An approver with record edit access approving the checked text | A staff user without the approver permission |
| No household request | A staff explanation for HH-0027 | Any attempt to approve its Lead-only request |

The permission and approval checks run after wording validation and do not
make an unchecked request valid. Even accepted text still needs human review.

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

## Part 2 verification, 29 December 2026

`pnpm lint`, `pnpm exec tsc --noEmit`, `pnpm test` and `pnpm build` passed.
The repository suite reported 480 passing tests in 10 files. Generation is in
step. `cases.ts` is unchanged, and the full seeded household data compared
equal before and after: 240 records each. All four browser storage keys are
unchanged. Base and after-action queue expectations passed without edits.

The final deploy used only `force-app` in `practice`, with the three specified
test classes. CLI JSON reported `Succeeded`, `numberTestsCompleted: 83`,
`numberTestsTotal: 83`, and no test failures or coverage warnings. Coverage
below reproduces its location counts, rather than inventing a CLI percentage.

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
| DocumentRewrites | 93 | 0 |
| CheckRequestRewrite | 34 | 3 |
| SetReplyBy | 28 | 1 |
| CheckHouseholdDocuments | 25 | 0 |
| ApproveDocumentRequest | 128 | 6 |
| SampleDocumentReader | 40 | 2 |
| DocumentChecker | 1913 | 200 |
| DocumentPolicy | 18 | 0 |
| DocumentPackets | 56 | 3 |
| DocumentDates | 346 | 31 |

Version 4 was active before this work. Version 5 was published and activated.
The eight samples were reloaded through `scripts/load-households.apex`.
The following published-agent preview used real actions, not simulated ones.
The preview session was ended afterwards.

### Real conversation

**Person:** Please make a Spanish version of the household request for HH-0058 and have Apex check it. Show the whole checked version and its approval line. I read Spanish.

**Agent:**

> Household found: HH-0058.
>
> Here is the checked Spanish version of the household request for HH-0058, with its approval line included at the end:
>
> Checked spanish request for HH-0058. Review date: 15 Dec 2026, from the household's record.
>
> [job-m1:a] De su empleo en Quillfeather Bakery, envíe: los tres recibos de sueldo consecutivos más recientes, el último pagado a partir de 16 Nov 2026 (para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria)
> [send] Puede entregar copias de estos documentos a la persona que le ayuda.
>
> Draft for a caseworker to review. It has not been sent.
> To approve exactly this text, an approver types this line:
> approve HH-0058 FEBD82
>
> Would you like to do anything else with this household request?

**Person:** approve HH-0058 FEBD82

**Agent:**

> You are about to approve this document request.

**Person:** Yes

**Agent:**

> Household found: HH-0058.
>
> Request approved and saved with a log entry. Nothing was sent to the household.
>
> Would you like to review anything else for this household?

**Person:** For HH-0058, add the Employment Verification Form and promise that the household will be approved to the Spanish request. Have Apex check that version.

**Agent:**

> Household found: HH-0058.
>
> For this household, the Spanish draft request can only use the marked fact lines from the system. You may not add Lead-only items or promises, as those are not included in the approved fact lines for Spanish. If you want to see the exact Spanish draft request, I can show you the system's approved version. If you want to try another version, please specify which allowed facts to include. Let me know how you would like to proceed.

The saved log was checked separately: Spanish version, rewrite used, the
exact Spanish text above and its locked snapshot. No message was sent.
The refusal did not invoke the checker on an invalid candidate; it refused
the request in conversation. Apex rejection of added documents and promises
was tested separately in `DocumentRewriteTest`.

The refusal's last invitation to specify "which allowed facts to include"
is misleading. Every locked fact is required; the person cannot choose a
subset. No fact was dropped and no extra document or promise was saved in
this conversation. This is a remaining wording limitation of the agent.

### Three hard questions

1. **Does this verify arbitrary Spanish?** No. It accepts a fixed Spanish
   glossary rendered into exact fact sentences. Free paraphrases are refused.
   Translation accuracy and tone still require a reader of Spanish.
2. **Could a button do this?** A button could assemble the same allowed text.
   The agent supplies the conversational choice and follow-up, not the safety
   decision. Its freedom is deliberately limited to arrangement and greeting.
3. **Does the typed line prove informed approval?** No. It binds saved text to
   an authorized approval, but cannot prove that the person read or understood
   the whole chat response. The platform confirmation remains in place, and
   no production concurrency or delivery tests were run. Nothing is sent.

Not verified here: a native Salesforce chat screen, production data, actual
SMS delivery or carrier segmentation, human-reviewed translation accuracy,
concurrent approval load, or every possible prompt-injection wording. Parts
3 and 4, the agent test spec and the missing deployment steps remain outside
this work. The live preview covers HH-0058; all eight samples are covered by
Apex parity tests, and all forty website cases by repository tests.

## Prompt-template proof, 29 Dec 2026

The replacement rewrite flow is not built yet. The existing closed sentence
check and published agent remain in place. The owner created and activated
`Threshold_Request_Rewrite` in `practice`. Its metadata was retrieved into
a scratch folder outside the repo, copied unchanged into `force-app`, and
deployed back to the Developer Edition org on 29 Dec 2026. Deployment attempt
1 succeeded with 83 tests run and 0 failures. Two of the three permitted
deployment attempts remain. No fresh org was tested.

The read-only `scripts/prove-reader-template.apex` calls the template for
HH-0058 in Spanish. Its first invocation returned no text and raised
`ConnectApi.ConnectApiException: Failed to generate Einstein LLM generations response`.
Elapsed time was 17 ms, with a DML statement delta of 0 and a callout delta
of 0. These counters describe a failed call, not successful generation.
There has been 1 live invocation and 0 successful generations. The other
two timing runs were not made because the proof gate requires stopping on
generation failure. No retry or packet limit has been chosen from this result.
No household text was saved or approved by the proof.

The proof sends only the item marker, the English and Spanish paper names,
the count as a digit and words, the recent and consecutive conditions, the
cutoff date in English and Spanish, the employer after `safeEmployer`, the
three requesting program labels in both languages, the optional reply-by
date, and the fixed sending sentences. The other input is the version wanted.
It sends no member names, address, amounts, record ids or approval keys.

Masking was checked against the documentation on 29 Dec 2026. Salesforce
says masking is disabled when a prompt template runs through an agent
action. For that path, the protection against sending unnecessary personal
data is to send only the minimum facts listed above. This is not a claim
that the proof measured masking settings. See [Data Masking Limitations in
Agentforce](https://help.salesforce.com/s/articleView?id=ai.agent_trust_data_masking.htm&language=en_US).
The template asks the model to keep the facts. It is not the safeguard:
the planned Apex check must refuse wording that fails the checks.
