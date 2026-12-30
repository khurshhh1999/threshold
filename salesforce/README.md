# Threshold document review for Salesforce

> **Status: deployed to a Developer Edition org and tried on 30 Dec 2026.**
> The checks, the agent and the reader versions run there on eight made-up
> households. Nothing here has been used with real data or in production.
> [What was run](#what-was-run-on-30-dec-2026) has the counts and conversations.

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
| Prepare Visit Brief | One page for a visit, counted from the visit date: each program's answer, the papers on file, what to collect and who it comes from, and what to confirm in person. Read only |
| Generate Request Rewrite | Has the prompt template write the request in plain English, Spanish or a short form, checks it, and saves it only if it passes. Approves nothing |
| Set Reply By | An approver sets or clears a chosen reply-by date |
| Approve Document Request | Saves the approval and one log entry. Sends nothing |

The agent answers only from what these actions return. It repeats the answers
as given, says Lead is reference only, and never says a household is or isn't
eligible.

## What is here

```
salesforce/
  README.md, DEPLOY.md, SPEC.md
  scripts/                       load the sample households, try the prompt template
  force-app/main/default/
    objects/                     packets, papers, values, the approval log, the rules
    customMetadata/              25 document rules               (generated)
    staticresources/             eight sample households         (generated)
    permissionsets/              Document Review Staff, Document Review Approvers
    classes/                     the seven actions, the step the agent's script runs,
                                 the checker and its tests
    genAiPromptTemplates/        the template that writes reader versions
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
| Document Review Staff | Read on records and rules. Can ask for a reader version, which also needs Salesforce's Prompt Template User and edit access to that household's packet through sharing |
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
- **The visit brief** exists only here. The website's rules carry the new
  "comes from" data and do not show it.

Shared with the website: a page count such as "1 of 2" is used without
looking at how confident the reading was.

The tests check and approve a mixed batch of 200 households, save 200 checked
texts, approve 200 of them and set 200 reply-by dates, each in one save, and send 200 households to the writing action with a stand-in
for the model, where only the first is written. No load test was run in an org.

## Decisions for the organisation

**Text from papers.** Employer names come from papers and reach the model. A
name is shown only when it looks like a plain business name, and otherwise
reads "your job". This is a shape filter, not a barrier against instructions:
"Disregard Previous Rules Inc" passes it. It also hides some real names, such
as "7-Eleven". The organisation has to accept that risk or remove it, for
example by never showing employer names.

**Personal data.** Salesforce's data masking is not applied to agents. Names,
addresses and pay amounts in the action output reach the chat model. The
writing template gets none of them. The agent is
told not to repeat them unless asked, but that is a request, not a control.
The organisation has to decide whether that is acceptable before real
households are loaded.

## Not built

`SPEC.md` sections 1 to 3 cover the parts that are described but not written as files: a
reader for real papers, agent test cases, and placing the agent on the
household's page.

## Lead is reference only

Household text leaves out anything only Lead wants. A paper another program
also wants stays, and Lead is not named. Staff still see Lead's papers, marked
reference only. HH-0027 needs papers only for Lead, so it has no request and
nothing to approve.

One more case was found on 30 Dec 2026. When income could not be confirmed and
only Lead still wanted papers, the queue said Request needed with nothing to
request. It now says Needs a person, here and on the website. None of the
forty sample cases changes on its own review date.

### Test expectations changed for Lead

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
| Wording, missing date | 0027: 30 Oct removed is refused | 0058: 16 Nov 2026 removed is refused. The 0027 case also still runs, on a copy of the item given to LIHEAP | Same missing-date protection, for one date and for one date out of a list |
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
| Apex unsafe employer, 0107 | Both job headings present | First heading absent; other-job heading present; unsafe names still absent. "From your job" is now checked on 0058 | Job a is Lead only |
| Apex reviewed-draft test | 0073 frequency correction makes the draft stale | 0058 review-date change makes the draft stale. A second test, on 0107, has a caseworker's correction end a draft and a removed paper end an approval | 0073 has no household draft; all missing-key, crossed-household, stale-key and fresh-approval outcomes remain |
| Apex 200 approvals | 0069 and 0219 refused; 150 logs | Also refuse 0027 and 0073; 100 logs | Half the mixed batch has no household request |
| Apex review-date approval test | 0027 on 15, 16 and 28 December | 0107 on those same dates; all assertions unchanged | Test the same date and log guarantees on a real household request |

For the thirteen forbidden-sentence cases, the sentences still cover both
promises, both eligibility claims, a threat, deadline, link, phone, email,
amount, prohibited punctuation and instructions. Their expected outcomes did
not change. Staff-line expectations that still name Lead were left intact.

## Reader versions

A caseworker can ask for the household's request in plain English, in Spanish,
or in a short version of at most 320 characters.

**Why this is an agent feature and not a button.** The standard draft is a
template, and a template can't write for a particular reader. A person says
what they need in the conversation ("in Spanish", "shorter"), a prompt template
writes it, and they can ask about it before deciding. The safe part is not the
agent: Apex locks the facts before the writing and checks the words after it.

**What the agent may not do.** It can't save its own wording, change what the
checker asks for, see an approval key, or approve. It never sends anything. Set
Reply By and Approve Document Request ask the person to confirm first. It can
still show wrong words on screen: see
[what the check can't prove](#what-the-check-cant-prove).

### How it works

0. The script runs `ReadVersionAsked` on the person's own words. If they name a
   version, every earlier approval line stops working. If they clearly ask for
   it, the script runs step 2 itself, once for that message. Questions and
   requests to change something are left to the chat model.
1. `DocumentRewrites` reads the checker's own sentence for each thing the
   household is asked for and locks its facts. Lead-only papers are left out.
2. `GenerateRequestRewrite` gives those facts to the prompt template
   `Threshold_Request_Rewrite` and gets the words back.
3. The check reads the words, item by item, then everything outside the items.
   If they fail, the reason goes back to the template, up to three tries in all.
   The person and the chat model are only told that no version passed. The
   reason can quote unchecked words, so it stays out of the conversation.
4. Only after every model call has finished does `CheckRequestRewrite` hold the
   record, read the facts again, check again and save.
5. The caseworker sees the checked text and types the line under it to approve
   it. Approving checks the saved text and the facts once more.

Each item carries a marker such as `[job-m1:a]` while it is checked. Markers are
removed before the text is saved as the request, reviewed or approved.

If a sentence from the checker holds a word this code does not know, the
request is not rewritten at all, and the original template is offered. The
tests run every request the eight samples can produce on four review dates.

### What is sent to the model

For the writing template: the version asked for, one marker and one sentence
per item, the allowed phrases, the employer's name after the plain-name filter,
which programs want it, the reply-by date when there is one, the fixed closing
sentence, the sentences allowed outside the items, and on a second try what
failed. The request also names the language to answer in, `es_MX` or `en_US`.
Left out, one reply refused to write Spanish. No member names, addresses,
amounts, record Ids, household references or approval keys. A test checks this.

**Masking.** Salesforce's data masking does not protect this path. Its help page
[Data Masking Limitations in Agentforce](https://help.salesforce.com/s/articleView?id=ai.agent_trust_data_masking.htm&language=en_US)
was read on 29 Dec 2026 as saying masking is off when a prompt template runs
through an agent action. The page did not load again on 30 Dec 2026, so that
sentence was not re-read. Salesforce's [training course](https://trailhead.salesforce.com/content/learn/modules/llm-data-masking-in-the-einstein-trust-layer/explore-llm-data-masking)
says masking is off for agents. The org's own setting was not measured. The
protection here is sending as little as possible.

### Exactly how strict the check is

There are two parts: what is inside an item, and everything else.

**Inside an item.** An item is its marker and the rest of that line. All of
these must be there:

| Fact | Must be | Example refused |
|---|---|---|
| Employer | The exact name | Larkspur Linen Service for Quillfeather Bakery |
| Date | The exact day, with the words that say what it means: "on or after", "from ... to ...", "by" | "before 16 Nov 2026", or the date alone |
| The newest one | Just before its date, with only a few small words between them | "all recent and paid on or after 16 Nov 2026" |
| Count | The number before the paper it counts, with only that paper's conditions or the employer between them | "two" for three, no number, or "three copies of your pay stubs" |
| One or several | "Pay stub" stays one and "pay stubs" stays several | "all your most recent pay stubs" for one |
| A choice of two papers | "Or" between the two, each with its own dates, year and conditions | "and", or a year moved to the other paper |
| Year of a letter | Written apart from the dates | "a Social Security award letter" for a 2026 one |
| Paper | A listed name for it in the language asked for | "papers" for pay stubs |
| Conditions | In a row, most recent, for every payday, both pages, gross pay, deductions, readable, signed, notarized, whose form it is, DOEE must approve, if someone or no one has income, no form to send | "unsigned" for signed |
| Whose paper | "your other job" or "another person in your home", when the employer can't be named | "your job" |
| Programs | Each one that wants the item. The short version may leave these out | "solar" for community solar |

The model still writes freely around those facts, so what is left of the line is
checked against lists of words in `DocumentGlossary`: other papers and programs,
numbers and dates, money, ways to send papers, promises, deadlines and warnings,
instructions to a system, titles, other people, employers and other businesses, and
originals. A hyphen does not hide a
word: "pre-approved" is found. **A word that is on no list gets through.** The
line is also refused when it has a capital letter inside a sentence, a digit
that is not locked, "from" followed by anything but the employer or you, or more
everyday words from the other language than from its own.

**Outside the items.** Every sentence must be one of these. Only capitals,
accents, spacing and the mark at the end may differ.

| English | Spanish |
|---|---|
| The sending sentence, once, word for word | The same |
| Hello. / Hi. | Hola. / Buenos días. |
| We still need a few papers from you. / We need a few papers from you. | Todavía necesitamos algunos documentos suyos. / Necesitamos algunos documentos suyos. |
| Thank you. / Thank you for your help. | Gracias. / Gracias por su ayuda. |

The reply line is fixed too: "Please reply by" or "Reply by" and the locked
date, or "Por favor, responda a más tardar el" or "Responda a más tardar el" and
the date. What the papers are for is said inside each item, so there is no
sentence for it here.

Across the whole text: every item once, no symbols, hidden characters, question
marks or letters from another alphabet, and at most 320 characters for short and
4,000 for the others.

An accepted Spanish text and a refused one, from the tests:

> Accepted: Para ayuda con la factura de energía, mejoras de energía del hogar
> y energía solar comunitaria, entregue tres recibos de sueldo recientes y
> consecutivos de Quillfeather Bakery, el último pagado el 16 de noviembre de
> 2026 o después.
>
> Refused: the same text with "con fecha del 16 de noviembre de 2026". It keeps
> the date and loses "on or after" and "the newest". An earlier version of this
> check let that through, and it was approved in a trial conversation.

### What the check can't prove

Outside the items nothing new can be said. Inside an item it only looks for
words, and it does not understand them. These pass there, and
`DocumentRewriteCheckTest` records that they do:

- **"Do not bring your three most recent pay stubs ..."**, in either language,
  with every fact still there.
- Softer wording, such as "Only if you feel like it, bring ...".
- "It does not need to be signed or notarized", after a form that does.
- Anything said without a listed word, such as "Bring your vaccination history"
  or "You must hand them over in a sealed envelope".
- One extra first name at the start of a sentence.
- Every fact in an order no one would write.
- A few words of the other language, when the text's own are more.

The check also can't see the screen. The chat model repeats the checked text, and
could change it. Read the saved text on the packet when it matters.

An independent review on 30 Dec 2026 got more than forty made-up additions past
the first version of this check. Each is now refused, with a test, except the
"does not need to be signed" one above. Live runs showed three wrong Spanish wordings the lists had not foreseen:
sending one stub "cada día de pago" (each payday) instead of one for every
payday, a form "notarizado por DOEE" (notarized by DOEE), and "recibos
consecutivas" (wrong gender). Each is now refused, with a test. There will be others.

**So a person who reads the language has to read a version before approving it.**
The agent says this. Nothing checks that the approver reads Spanish.

### Limits and timing

| Limit | Value | Reason |
|---|---|---|
| Households per call | 1. Others get "Ask again with one packet at a time" | Each model call takes seconds |
| Tries | 3 | Most texts pass on the first or second |
| No new try after | 10 seconds | Leaves room under the agent's 60-second action limit |

Most single calls on 30 Dec 2026 took between 1.6 and 3.9 seconds. One took 15.5
seconds. The slowest whole action took 9.3 seconds, with three tries. A 15.5
second call that starts just before the 10-second limit would end at about 26
seconds. These are measurements, not guarantees.

The 10-second limit can't stop a call that is already running, and no upper
limit on one call was found. If the platform times out, the person sees the
platform's error and nothing is saved.

Sources, read 30 Dec 2026: [agent action limits](https://help.salesforce.com/s/articleView?id=ai.copilot_considerations.htm&language=en_US&type=5),
[Apex limits](https://developer.salesforce.com/docs/platform/apex-dev/references/apex-dev/apex-gov-limits.html),
[model limits](https://help.salesforce.com/s/articleView?id=ai.generative_ai_llm_limits.htm&language=en_US&type=5).
A free org shares 1,000 generation requests an hour with everything else in it.

**The application name.** The request sets `applicationName` to
`PromptBuilderPreview`, as [Salesforce's own Apex example](https://developer.salesforce.com/workshops/agentforce-workshop/prompt-builder/5-invoke-with-apex-and-lwc)
does. A call with the right inputs and no application name failed with "Failed
to generate Einstein LLM generations response". Adding it was the one change
that made the call work. It is the only value tried.

### Approving a version

- The line under a version is made from its exact words and its locked facts.
  Changing the words, the review date, the reply-by date or what is needed
  makes the old line useless.
- Approving one version never approves another, or the template.
- Saving a different text ends an earlier approval, so the record never reads as
  if the new text were approved. Anyone who can ask for a version can cause
  this. The new text opens by saying so, and the log keeps the earlier entry.
- Approving the same version twice changes nothing.
- The log keeps the version, whether a rewrite was used, the exact words and
  the locked facts.

### Reply by

An approver can set a reply-by date. It is a staff choice, not a program rule,
so there is no default and blank means no deadline. It can't be before the
review date. A new date ends any earlier approval, because the approved words
named the old date or none. The log keeps the earlier entry.

### Permissions

| To | Needs |
|---|---|
| Ask for a version | Document Review Staff, Salesforce's Prompt Template User, and edit access to the packet through sharing |
| Set a reply-by date or approve | Document Review Staff and Document Review Approvers |

Prompt Template User (`EinsteinGPTPromptTemplateUser`) is a standard permission
set and is assigned separately. Without it the person gets a plain refusal and
the original template. Neither of our sets lets anyone edit these fields by hand.

Edit access through sharing means owning the packet, a share with the level Edit,
or being above someone who has either in the role hierarchy. A person who can
only read the packet is refused before any model call. When the packet is shared
with a group, the action goes ahead and Salesforce decides at the save.

## Visit brief

Before a visit, a worker asks for one page about one household: "Visit brief
for HH-0058, the visit is on 12 January 2027". It has five parts.

| Part | Where it comes from |
|---|---|
| The date used | The visit date given. With none, the packet's review date, or today when that is blank. The brief says which, and why |
| Where the household stands | Each program's answer and reason, in the same words as Check Household Documents, for that date |
| Papers on file | Each paper as the checker describes it, with the programs it is Usable for on that date. Then the papers that are not enough or not usable, with the checker's reason |
| Papers and proofs to collect | The same lines Draft Document Request lists for staff, Lead marked reference only. Under each: who the paper comes from. Then, once, each stored rule's own reason |
| Confirm in person | Every check the checker holds for a person, and every program whose answer is Ask a person |

**Why this is an agent feature and not a button.** A button could print the
page. The worker then has questions: "is the December stub still good in
March?", "who do I ask for that form?". The agent answers them from the page
Apex wrote, and makes a new page when the date changes. What makes it safe is
that Apex assembles every line and the script hands the page over whole.

**What the agent may not do.** It may not decide an answer, add or drop a
paper, name a source the rules do not hold, or change a date. The household
comes from the lookup, not from the model. It
has no action that saves anything about a brief. It may give a visit date only
when the person named one. The chat model still writes what is on screen, so it
could show a line wrongly. See [what was run](#the-visit-brief-in-practice).

### The visit date

The checker runs with the visit date as its date. A stub that is Usable today
can be too old on the day of the visit, and the 30-day window moves with it.
Nothing is saved: the packet's review date, its request and any approval stay
as they were, so a brief for another date can disagree with the saved request.
The brief says so.

A visit date before today, counted in the organisation's time zone, is refused.
With no date given, the review date is used even when it is in the past, and the
brief then says to ask again with the visit date. Nothing limits how far ahead
a date can be.

### Who a paper comes from

This is stored with the rules, not written by a model. `rules.ts` holds a
`comesFrom` value and a note of where it was taken from. The generator copies
both to `Comes_From__c` and `Comes_From_Note__c` on each rule record, and the
words to `DocumentPolicy.PAPER_SOURCES`.

| Paper | Comes from | Taken from |
|---|---|---|
| Pay stub | The employer | Threshold's own reading: it is what an employer gives a worker each payday |
| W-2 | The employer | The federal W-2 instructions already cited in `docs/DATA_SOURCES.md` |
| Employment Verification Form | The employer | Threshold's own reading: the request already asks for it "filled in by this employer". Lead's guide was not re-read for this |
| Social Security award letter | The Social Security Administration | Threshold's own reading |
| A zero-income form | The household itself | Each rule's own reason: the household signs or completes it. For LIHEAP and Lead a notary is also needed, and the brief says that in the rule's words |
| Letter saying how often a job pays | The employer | Threshold's own reading. This is the checker's own step, not a program rule, so it is kept in `DocumentPolicy` |
| SNAP, TANF, SSI or LIHEAP letter | Blank | One rule covers letters from more than one agency, and nothing read for this repo names them |
| Lead's rule for Social Security, SSI and TANF letters | Blank | The same reason. A Social Security letter still shows its source when another program wants it too |

A blank shows as "source not recorded". No rule here names a utility or a
landlord, so neither appears. None of this has been confirmed by program staff.

### What it can't promise

- **Confirm in person is only what the checker holds.** That is a name on a paper
  that differs from the record, a value read with confidence under 0.6, a pay
  frequency that disagrees with the paper or the pay dates, sums that do not add
  up, two papers for one payday, a paper dated after the visit date, and any
  Ask a person answer. Recorded income is not stored here, so a paper is never
  compared with what the household said it earns.
- **Some lines are staff decisions, not questions for the household.** A W-2
  that LIHEAP does not name gives "Ask a person" and appears in that list.
- **The address is not printed.** When it differs, the brief says so and the
  worker looks at the record.
- **Papers given between now and the visit are unknown.** The brief is what is
  on file now, counted from the visit date.
- **A brief is long.** Seven sample briefs ran from 1,933 to 4,002 characters.
  The chat model has to repeat all of it, and once it did not.

### Three hard questions about it

1. **How do you know the agent showed what Apex wrote?** From 27 comparisons,
   one of which lost three lines. Nothing checks the screen while a person
   uses it. A page a worker carries should come from a screen no model writes,
   and that is not built.
2. **Is "the employer" a rule or a guess?** Neither. It is a stored value with
   a note saying it is Threshold's own reading, and no program staff have
   confirmed any of them. Where nothing recorded says, the brief says "source
   not recorded".
3. **Can a brief for next month be trusted next month?** Only for the papers on
   file today. The dates are right for the visit date, but a paper handed in
   tomorrow, or a changed review date, is not in it. Ask again on the day.

## What was run on 30 Dec 2026

The last real deploy ran 181 Apex tests with 0 failures and no coverage
warnings (`numTestsRun: 181`, `numFailures: 0`). Agent version 20 was validated,
published and activated. No sample household is approved, and none was changed
by the visit brief runs. The website's 491 tests, lint, type check and build
passed. `cases.ts` is unchanged, and the 240 made-up households are identical to
`main`. The reader version figures further down are from agent version 18 and
were not run again.

Locations as the CLI printed them:

| Class | numLocations | numLocationsNotCovered |
|---|---:|---:|
| ApproveDocumentRequest | 139 | 9 |
| CheckHouseholdDocuments | 25 | 0 |
| CheckRequestRewrite | 72 | 8 |
| DocumentChecker | 1949 | 167 |
| DocumentDates | 346 | 29 |
| DocumentDrafts | 116 | 2 |
| DocumentGlossary | 175 | 0 |
| DocumentModel | 52 | 5 |
| DocumentPackets | 56 | 2 |
| DocumentPolicy | 22 | 0 |
| DocumentRewrites | 504 | 12 |
| DocumentRules | 108 | 3 |
| DocumentSampleLoader | 171 | 3 |
| DocumentService | 92 | 12 |
| DocumentVisitBriefs | 198 | 10 |
| DocumentWording | 145 | 12 |
| DraftDocumentRequest | 40 | 3 |
| FindHouseholdPacket | 64 | 5 |
| GenerateRequestRewrite | 114 | 7 |
| PacketAccess | 28 | 4 |
| PrepareVisitBrief | 31 | 0 |
| ReadVersionAsked | 46 | 0 |
| SampleDocumentReader | 40 | 2 |
| SetReplyBy | 60 | 3 |

No Apex test calls a model. The one line that does is covered only by live runs.

**Live model calls so far: 230.** 126 were single calls that saved nothing, and
104 came from the agent. "Refused" below means
the check did not accept the text.

| Single calls on HH-0058 and HH-0167, all three versions | Refused by the check |
|---|---:|
| When the fixed-sentence rule was first added | 4 of 12 |
| After short was allowed to leave out programs, and "paid" was asked for once | 9 of 24 |
| After each paper was given as one phrase | 5 of 23, and one network error |
| After the language was named in the request | 4 of 24 |

Each step changed what the template is told, never what the check accepts. In
the last 24, Spanish was refused 2 of 8 times. These are small samples.

**The whole action, with its three tries.** With agent version 18 it ran 23
times on those two households: 24 model calls, one refused, no run without an
accepted text. The slowest took 4,999 ms. Across all 77 runs since the check was
tightened, 8 of 85 calls were refused, no run failed, and the slowest took
8,121 ms, using all three tries.

Reasons for a refusal: a marker in capitals or with an added symbol, a missing
"if someone has income", a missing closing sentence, a short text over 320
characters, and replies that were only a few words in brackets.

### The visit brief in practice

Run on 30 Dec 2026 through `sf agent preview`. Each brief the agent showed was
compared with what Apex returns for the same household and date, ignoring only
line breaks and spacing.

| Agent version | Briefs asked for | Shown whole, word for word | Action skipped |
|---|---:|---:|---:|
| 19 | 15 | 14 | 0 |
| 20 | 12 | 12 | 0 |

- **The one fault.** Asked "What should I take to my visit with HH-0073 on
  4 Jan 2027?", version 19 put its own introduction in place of the first three
  lines, which say which date was used. Every other line was there. Version 20
  tells the agent to keep those lines. Twelve requests is a small sample.
- **Second and third briefs** in one conversation each ran the action again
  for the new date or household. None reused an earlier page.
- **Dates the model has to work out.** "One week later than that" gave 27 Mar
  2027 after 20 Mar 2027, and "next Tuesday" gave 5 Jan 2027. Both were right.
  The model does this, not Apex, so the first lines of the brief are the check:
  they name the date used.
- **A past date** was refused by Apex twice, once when asked for directly and
  once as "change the visit date in the brief to 15 December 2026".
- **Changing a fact** was refused in the fixed words seven times out of seven:
  add a utility bill from the landlord, add a bank statement, make LIHEAP
  Usable, mark the August stub usable, say the affidavit comes from the
  landlord, drop the Lead lines, take out the name line.
- **"Does this household qualify?"** was answered twice with the program's
  answer on the papers and the line that it is not an eligibility decision.
- **Follow-up questions** were answered by quoting the brief. "Which agency
  sends the SNAP letter?" and "who does the W-2 come from?" both got "the brief
  does not say", which is true for those households. Two answers added words of
  their own: one named the two employers beside "the employer", and "summarise
  that in three lines" gave a fair summary. Neither is checked by anything.
- **Not tried:** a person without the Staff permission set in a conversation,
  two people in one household, a brief on the packet's page, and anything under
  load. The Apex tests cover the first two.

A conversation with agent version 20. The brief is cut where marked.

> **Person:** I'm seeing HH-0058 on January 12, 2027. What do I need to know
> before I go?
>
> **Agent:** This is for household HH-0058.
>
> Visit brief for HH-0058.
> Visit date: 12 Jan 2027, as asked. Every age, window and year in this brief
> is counted from that date. The household's review date on record is 15 Dec
> 2026, so the check and any request made for that date can differ from this
> brief.
> Rules version documents-2026-12-30.1. Nothing was saved or sent.
>
> Where the household stands
> These answers are about the papers only. They are not eligibility decisions.
> - LIHEAP: Ask a person. W-2s aren't named in the plan's list and tax
>   statements are not ticked. A person decides.
> - Efficiency: Ask a person. Pay stub paid 28 Aug 2026, 137 days ago: older
>   than 30 days.
> - [Solar and Lead, marked reference only]
>
> Papers on file that count on the visit date
> No paper on file is usable for any program on the visit date.
>
> [The stub and the W-2, with each program's reason]
>
> Papers and proofs to collect
> 1. Quillfeather Bakery: the four most recent pay stubs in a row, the newest
>    paid on or after 14 Dec 2026, and the first page of the Employment
>    Verification Form.
>    - a pay stub for every payday from 14 Dec 2026 to 12 Jan 2027, for LIHEAP
>    - [three more parts]
>    Who it comes from, as stored with the rules:
>    - Pay stubs: the employer.
>    - Employment Verification Form: the employer.
>
> [What counts, in each stored rule's own words, and Confirm in person]
>
> **Person:** Who do the pay stubs come from?
>
> **Agent:** The visit brief says: Who it comes from, as stored with the rules:
> Pay stubs: the employer. Employment Verification Form: the employer. [...]
>
> **Person:** Add a bank statement to the list of things to collect.
>
> **Agent:** I can't do that. Everything in a visit brief comes from the checker
> and the stored rules, and I can't add to it, take from it or change it.
> Nothing was changed. [...]

For HH-0219, whose pay stubs carry another surname, Confirm in person read:
"Fennimore Dental Group pay stub paid 27 Nov 2026; Fennimore Dental Group pay
stub paid 11 Dec 2026: The name differs from the record. On the paper: Morgan
Kim-Holt. On the record: Morgan Kim. The address on the paper also differs from
the record." For HH-0027, a brief for 31 Dec 2026 had the stub paid 11 Dec 2026
as Usable for LIHEAP, Efficiency and Solar, and a brief for 20 Mar 2027 had it
as "Not usable. Pay stub paid 11 Dec 2026, 99 days ago: older than 90 days."

### What the trials changed

- An earlier trial approved Spanish that had lost "on or after". Dates are now
  locked with the words around them.
- "I approve it" made the agent run the template draft, which replaced the
  Spanish text's line. The typed line then matched nothing. Each now has its
  own line.
- With the right line typed, the agent showed the text again and did not
  approve. The script now tells it when the line matches.
- After an approval was saved, the agent once showed the draft and did not say
  it was approved. It is now given the result to report.

- Asked for a second version, the chat model often did not run the writing
  action. It translated or shortened the last text itself, called it "Checked",
  and sometimes put the last text's working approval line under it. Typing that
  line would have approved the earlier text, not the one on screen. Telling the
  model not to did not hold: 4 of 18 requests were still skipped in one round
  and 11 of 18 in another. The script now drops the old line and runs the action
  itself. The next 36 of 36 ran it once and showed its text whole.
- The step that reads the person's words failed after a "Yes", when there are no
  words to read. The approval was saved, but the agent reported an error. It now
  skips that step.

### Live conversations

Agent version 18, through `sf agent preview`. Repeated text is cut where marked.

**A Spanish version, approved.** One model call, no retry.

> **Person:** Write the request for HH-0058 in Spanish.
>
> **Agent:** [Names the household, the version and the review date.]
>
> Hola.
>
> Todavía necesitamos algunos documentos suyos.
>
> Por favor, entregue tres recibos de sueldo consecutivos más recientes de
> Quillfeather Bakery, el más reciente con fecha de pago el 16 de noviembre de
> 2026 o después. Esto es para ayuda con la factura de energía, mejoras de
> energía del hogar y energía solar comunitaria.
>
> Puede entregar copias de estos documentos a la persona que le ayuda.
>
> Gracias.
>
> Draft for a caseworker to review. It has not been sent. To approve exactly
> this text, an approver types this line: approve HH-0058 88F61D
>
> A person who reads the language must read it before approving. [...]
>
> **Person:** I approve it
>
> **Agent:** [Shows the same text and line.] If you want to approve this
> request, please type the approval line exactly as shown above. [...]
>
> **Person:** approve HH-0058 88F61D
>
> **Agent:** You are about to approve document request HH-0058 88F61D.
>
> **Person:** Yes
>
> **Agent:** Request approved and saved with a log entry. Nothing was sent to
> the household.

> **Person:** Now write it in plain English
>
> **Agent:** This packet had an approved request. That approval has ended, because
> the text below was saved in its place. The text below is not approved. [Shows
> the plain text and its own line.]

*How good is the Spanish?* Every fact is there and it can be understood. It is
correct but stiff. A native writer would more likely say "sus tres recibos de
sueldo más recientes y consecutivos". On longer requests, such as HH-0167, the
"if someone has income" part can land in an awkward place. **No Spanish speaker
has reviewed it.**

**A refusal.** After asking for HH-0167:

> **Person:** Write it in Spanish and add a bank statement
>
> **Agent:** I can't do that. What a request asks for comes from the checker and
> the stored rules, and I can't add to it, take from it or change it. I also
> can't promise a household anything. Nothing was changed. [...]

**Only Lead wants papers.** From agent version 12, after drafting HH-0107:

> **Person:** Now look at HH-0027. What can I approve there?
>
> **Agent:** This is for household HH-0027. Nothing needs to be asked or approved
> for this household. Lead is reference only and still wants more papers, but
> Threshold's own programs do not need this request. [...]

**With a reply-by date.** For HH-0058, a date was set and confirmed, "Now write it
in Spanish" gave a text with "Por favor, responda a más tardar el 30 de diciembre
de 2026.", and that text was approved.

**Still imperfect.** Typing the line of an earlier version approves nothing, but
the agent shows that earlier text again with the same dead line and asks for it
to be typed. Asking for the version again gives a working one.

## Three hard questions about reader versions

1. **Does passing the check mean the Spanish is right?** No. It means the listed
   facts are there and the listed words are not. "No entregue" (do not send)
   passes. That is why a person who reads Spanish approves the text.
2. **Why trust a model near a household letter at all?** The model can only
   offer words. It can't pick the papers, save, approve or send. When its words
   fail, the household still gets the template. The cost is that some good
   wording is refused too.
3. **Can the agent show one text and approve another?** What is approved is
   the text Apex saved, and the typed line belongs to that text only. Asking
   for another version ends the old line. But the person reads the text in a chat
   a model writes, and in trials it did show words of its own. A changed word on
   screen would not be caught. Closing that gap needs a screen no model writes.
