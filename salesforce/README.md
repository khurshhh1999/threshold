# Threshold document review for Salesforce

## In short

Threshold checks a household's income papers against the document rules of
four Washington, DC energy programs. This folder puts that check inside
Salesforce, behind an agent a caseworker can ask in plain words. The website
is at https://threshold-hazel.vercel.app and shows the same check on screen.

One rule holds everywhere: code decides, the agent talks, a person approves.
Apex works out every answer, date and amount from stored rules. The agent only
repeats what Apex returns. Nothing is sent to a household or submitted to an
agency.

A caseworker can ask for five things:

| Ask | Get |
|---|---|
| "What's still missing for HH-0058?" | Each program's answer on the papers and what is still needed |
| "Draft the request" | A request for the missing papers, which an approver approves by typing an exact line |
| "Write it in Spanish" | The same request in plain English, Spanish or a short text. A model writes it, Apex checks every fact, a person approves it |
| "I'm visiting on 12 January" | A one-page visit brief counted from that date, with who each paper comes from |
| "Prepare the LIHEAP packet" | A numbered draft of what the record already holds, each line with its source, for a person to correct and submit themselves |

One exchange, as it ran in the org:

> **Person:** Add a bank statement to the list of things to collect.
>
> **Agent:** I can't do that. Everything in a visit brief comes from the checker
> and the stored rules, and I can't add to it, take from it or change it.
> Nothing was changed.

What to know before trusting it:

- Every household, name, employer and amount is made up.
- It is deployed to a Developer Edition org and was tried there on 30 Dec 2026
  with eight made-up households. It has not been used with real data.
- No program staff have confirmed the rules. Each rule shows its published
  source.
- One of the ten saved agent tests fails on some runs. Nothing is approved
  when it does.

Screenshots are just below. Longer saved conversations are under
[What was run](#what-was-run). The rest of this page is reference. To set it up, follow `DEPLOY.md`. `SPEC.md` has the rule text
and the parts that are described but not built.

## What it looks like

These are from the agent's preview in the developer org on 31 Dec 2026, with
made-up households. The left side is the conversation. The right side lists
the Apex actions the agent ran to get its answer.

**Asking what is missing.** The answer comes from the checker, not the model.

![The agent lists what HH-0058 still needs, program by program](images/1-check.png)

**A Spanish version.** A model writes it, Apex checks it, and it ends with the
exact line an approver must type.

![The request for HH-0058 in Spanish, with its approval line](images/2-spanish.png)

**An application packet.** Each line says where its value came from. The page
shows the packet's opening lines run together; the saved packet keeps them
apart.

![The LIHEAP packet for HH-0027 as the agent shows it](images/3-packet.png)

**Asked to submit.** It refuses, and says a person submits it.

![The agent refuses to submit the packet to the agency](images/4-submit-refused.png)

## What it does

A caseworker names a household, such as HH-0058. The agent can then run these
actions:

| Action | What it does |
|---|---|
| Find Household Packet | Finds the household from its reference. Read only |
| Check Household Documents | Each program's answer on the papers, the figures and what is still needed. Read only |
| Draft Document Request | A request for the missing papers, for a caseworker to review. Read only |
| Prepare Visit Brief | One page for a visit, counted from the visit date. Read only |
| Generate Request Rewrite | Has a prompt template write the request in plain English, Spanish or a short form, checks it, and saves it only if it passes |
| Set Reply By | An approver sets or clears a reply-by date, read from their own message |
| Approve Document Request | Saves the approval and one log entry |
| Prepare Application Packet | For one program whose papers the checker calls Usable: saves a packet of lines, each with its source, for a person to review |
| Show Application Packet | Shows a saved packet as it stands now. Read only, except that it marks a review that no longer matches as Out of date |
| Review Application Packet | Saves that a reviewer marked the packet reviewed, with one log entry. Submits nothing |

The agent answers only from what these actions return. It says Lead is
reference only, and it never says a household is or isn't eligible.

## What is here

```
salesforce/
  README.md, DEPLOY.md, SPEC.md
  scripts/                    load the sample households, try the prompt template
  specs/                      ten saved agent tests
  force-app/main/default/
    objects/                  households, papers, values, packets, the log, the rules
    customMetadata/           25 document rules            (generated)
    staticresources/          eight sample households      (generated)
    permissionsets/           Document Review Staff, Document Review Approvers
    layouts/, tabs/           pages for a packet and its lines
    classes/, triggers/       the actions, the checker, the tests, four small triggers
    genAiPromptTemplates/     the template that writes reader versions
    aiAuthoringBundles/       the employee agent, in Agent Script
```

The rule records, `DocumentPolicy.cls` and the sample households are built from
the website's own rules and cases. Rebuild them with `pnpm salesforce:generate`
from the repo root. A repo test fails when they are out of date.

## The review date

Every age, 30-day window and year is counted from one date, the household's
Review Date: the day it applied or was reviewed. It is saved on the packet, so
opening the case weeks later gives the same answer. The summary, the draft and
the approval log all say which date was used.

When the date is blank, the check uses today in the organisation's time zone
and says so. The answers can then change from day to day. Neither permission
set can edit the date, so for now an admin sets it, and nothing checks for a
mistyped one. A paper dated after the review date goes to a person. The eight
samples are saved with 15 December 2026, so their answers never move.

Two things happen around the new year:

- In January, last year's W-2 may not exist yet, and the published rule doesn't
  say which years count. If a job has the two older W-2s and not last year's,
  Lead's answer becomes Ask a person. Lead is reference only, so the queue and
  the request do not change.
- On 1 January, a Social Security letter for the old year stops counting for
  Solar. That also blocks confirming the household's income from these papers,
  even while LIHEAP still accepts the letter. This is Threshold's own reading
  of the rule. `SPEC.md` section 4 has the rule text.

## Access

| Permission set | Grants |
|---|---|
| Document Review Staff | Read on records and rules. Can ask for a visit brief, a reader version and an application packet |
| Document Review Approvers | Assigned with Staff. Adds approving, setting Reply by, marking an application packet reviewed and typing a correction on one of its lines |

Approvers does not work alone, because reading a household's papers comes from
Staff. Neither set lets anyone edit, create or delete records directly, except
that an approver can type in the two correction fields of a packet line. On
the line's page those two are the only fields open for typing, and Staff adds
an Application Packets tab that leads to it. The actions are the only way to
change a status or add a log entry. The agent runs as the signed-in person and
sees only the households that person can see.

An admin can still change records by hand, and a page layout is no control:
an admin can edit every field it marks read only. Field access is the control,
and it binds everyone else. A packet line edited, added or deleted by hand
ends a review in the same save, and a status typed in as Reviewed is shown as
Out of date, because only the review action saves the key a review needs.

Asking for a reader version also needs Salesforce's standard Prompt Template
User permission set and edit access to that packet through sharing: owning it,
a share with the level Edit, or being above someone who has either in the role
hierarchy. A person who can only read the packet is refused before any model
call. When the packet is shared with a group, Salesforce decides at the save.
Every other action that saves needs the same edit access.

## Approving a request

1. The draft ends with an approval line, such as `approve HH-0058 3FA91C`.
2. An approver types that line, character for character.
3. Salesforce asks for a yes or no.
4. The approval is saved with one log entry.

"I approve it" or "yes" approves nothing. The code in the line comes from that
exact draft, so a changed draft, another household's line or another review
date is refused. Approving twice changes nothing. An approval lasts while what
is needed stays the same, so moving the review date can put it out of date.

The saved Request Status field can lag: it still says Approved after such a
change, until the request is approved again or its date or text changes. The
status the agent gives cannot. Every action works it out from what is needed
now, and a lapsed approval is shown as Out of date. A list view or report
reads the saved field, so check with the agent before relying on one.

What this does not guarantee:

- That the draft was read. Every chat message is written by a model, and asked
  directly, the agent has given the code without showing the draft.
- That the code stays private. It works in a later conversation, or for a
  colleague who is told it, while the draft is unchanged. Nothing limits how
  many times someone can try a line. There are 16,777,216 possible codes.
- Two approvals at the same moment. The action locks the record while it
  approves, but this has not been tested under load.

A firm guarantee needs the draft and the approval on a Salesforce screen that
no model writes. That screen is not built.

## Lead is reference only

Text for a household leaves out anything only Lead wants. A paper another
program also wants stays, and Lead is not named. Staff still see Lead's papers,
marked reference only. HH-0027 needs papers only for Lead, so it has no request
and nothing to approve. When income can't be confirmed and only Lead still
wants papers, the queue says Needs a person, here and on the website.

Tests that expected Lead-only papers in household text were changed on purpose
when this was built. The git history has each change. In `cases.ts` only the
eight sample street names were changed since, to invented ones.

## Reader versions

A caseworker can ask for the household's request in plain English, in Spanish,
or in a short version of at most 320 characters.

This is an agent feature because a template can't write for a particular
reader. A person says what they need ("in Spanish", "shorter"), a prompt
template writes it, and they can ask about it before deciding. The agent can't
save its own wording, change what the checker asks for, see an approval key or
approve. Apex locks the facts before the writing and checks the words after it.

### How it works

1. The agent's script runs `ReadVersionAsked` on the person's own words. If
   they name a version, every earlier approval line stops working. If they
   clearly ask for one, the script runs the writing action itself. This step
   exists because in trials the chat model often skipped the action, wrote a
   version itself and called it checked.
2. `DocumentRewrites` takes the checker's sentence for each thing the household
   is asked for and locks its facts. Lead-only papers are left out.
3. `GenerateRequestRewrite` gives those facts to the prompt template
   `Threshold_Request_Rewrite` and gets words back.
4. The check reads the words. If they fail, the reason goes back to the
   template, for up to three tries. The person is only told that no version
   passed, because the reason can quote unchecked words.
5. After every model call has finished, `CheckRequestRewrite` locks the record,
   reads the facts again, checks again and saves.
6. The caseworker sees the checked text and types the line under it to approve.

If a sentence from the checker holds a word this code does not know, nothing is
rewritten and the original template is offered.

The template receives the version asked for, one sentence per item, the allowed
phrases, the employer's name, which programs want the item, the reply-by date
when there is one, and the fixed sentences. It gets no member names, addresses,
amounts, record Ids, household references or approval keys, and a test checks
this. Salesforce's data masking does not protect this path, so the protection
here is sending as little as possible.

### What the check enforces

Inside an item, all of these must be present:

| Fact | Must be | Example refused |
|---|---|---|
| Employer | The exact name | Another employer's name |
| Date | The exact day, with the words that say what it means | "before 16 Nov 2026", or the date alone |
| The newest one | Just before its date | "all recent and paid on or after 16 Nov 2026" |
| Count | Before the paper it counts | "two" for three, or "three copies of your pay stubs" |
| One or several | "Pay stub" stays one, "pay stubs" stays several | "all your most recent pay stubs" for one |
| A choice of two papers | "Or" between them, each with its own dates and conditions | "and", or a year moved to the other paper |
| Paper | A listed name for it in the language asked for | "papers" for pay stubs |
| Conditions | In a row, for every payday, signed, notarized, readable and the rest | "unsigned" for signed |
| Programs | Each one that wants the item. The short version may leave these out | "solar" for community solar |

The rest of the line is checked against lists of words in `DocumentGlossary`:
other papers, numbers and dates, money, ways to send papers, promises,
deadlines and warnings, titles, other people, employers and businesses. A
hyphen does not hide a word, so "pre-approved" is found. A word that is on no
list gets through.

Outside the items, every sentence must be one of a short fixed set: the sending
sentence, a greeting, "We still need a few papers from you", a thank-you, and
the reply-by line with its locked date. Nothing else is accepted there.

### What the check can't prove

Inside an item the check looks for words. It does not understand them. These
pass, and `DocumentRewriteCheckTest` records that they do:

- "Do not bring your three most recent pay stubs ...", in either language, with
  every fact still there.
- "It does not need to be signed or notarized", after a form that does.
- Softer wording, such as "Only if you feel like it, bring ...".
- Anything said without a listed word, such as "Bring your vaccination history".

A review on 30 Dec 2026 got more than forty made-up additions past an earlier
version of the check. Each is now refused, with a test. There will be others.

The check also can't see the screen. The chat model repeats the checked text
and could change a word, so read the saved text on the packet when it matters.

So a person who reads the language has to read a version before approving it.
The agent says this. Nothing checks that the approver reads Spanish, and no
Spanish speaker has reviewed the Spanish this produces. It is correct but
stiff.

### Limits and timing

One household per call, three tries, and no new try after 10 seconds. Most
model calls on 30 Dec 2026 took between 1.6 and 3.9 seconds and one took 15.5.
The slowest whole action took 9.3 seconds. In the last 77 runs, 8 of 85 model
calls were refused by the check and no run ended without an accepted text.
These are small samples, not guarantees. If the platform times out, the person
sees its error and nothing is saved.

The request sets `applicationName` to `PromptBuilderPreview`, as Salesforce's
own Apex example does. Without it the call failed. It is the only value tried.

### Approving a version, and Reply by

The line under a version is made from its exact words and its locked facts.
Changing the words, the review date, the reply-by date or what is needed makes
the old line useless. Approving one version never approves another. Saving a
different text ends an earlier approval, and the new text says so. Anyone who
can ask for a version can cause this. The log keeps the earlier entry, the
exact words and the locked facts.

An approver can set a reply-by date. It is a staff choice, so there is no
default and blank means no deadline. Apex reads the date from the person's own
message, which the script passes. The chat model passes a date too, and if it
is not the typed one, nothing is saved. The date needs its day, month and
year: "Reply by 12 January 2027", "January 12, 2027", "2027-01-12", or the
month in Spanish. "Next Friday", "01/12/2027", a date with no year, two dates,
a past date and a date before the review date are refused. "Clear the reply-by
date" removes it.

A new date ends an earlier approval, because the approved words named the old
date or none. Each change adds a log entry with the old and new dates, which
says when it ended an approval.

## Visit brief

Before a visit, a worker asks for one page about one household: "Visit brief
for HH-0058, the visit is on 12 January 2027".

| Part | Where it comes from |
|---|---|
| The date used | The visit date given. With none, the packet's review date, or today when that is blank |
| Where the household stands | Each program's answer and reason, in the checker's words, for that date |
| Papers on file | Each paper with the programs it is Usable for on that date, then the ones that are not, with the reason |
| Papers to collect | The lines Draft Document Request lists for staff, who each paper comes from, and each stored rule's own reason |
| Confirm in person | Every check the checker leaves for a person, and every Ask a person answer |

A button could print this page. It is an agent feature because the worker then
has questions, such as "is the December stub still good in March?", and the
agent answers them from the page Apex wrote. It may not decide an answer, add
or drop a paper, name a source the rules do not hold, or change a date.

The checker runs with the visit date as its date, so a stub that is Usable
today can be too old on the day of the visit. Nothing is saved. The packet's
review date, request and approval stay as they were, so a brief for another
date can disagree with the saved request, and the brief says so. A visit date
before today is refused. Nothing limits how far ahead a date can be.

### Who a paper comes from

Stored with each rule in `rules.ts` as `comesFrom`, with a note of its source.

| Paper | Comes from | Taken from |
|---|---|---|
| Pay stub | The employer | DCSEU's qualification page for DCSEU. Threshold's own reading for the others |
| W-2 | The employer | The federal W-2 instructions |
| Employment Verification Form | The worker for the first page, the employer for the second | Lead's 2021 guide and the form itself |
| Social Security award letter | The Social Security Administration | The Social Security Administration's own page on the letter |
| A zero-income form | The household itself | Each rule's own reason |
| Letter saying how often a job pays | The employer | Threshold's own reading |
| SNAP, TANF, SSI or LIHEAP letter | The agency that pays the benefit, each named: DC Human Services for a DC SNAP or TANF letter, Social Security for SSI, DOEE for LIHEAP | Each agency's own pages |

`docs/DATA_SOURCES.md` has the links and what is still a known gap. Lead's rule
for SNAP and LIHEAP letters is blank, which shows as "source not recorded".
Program staff have not confirmed any of these.

### What it can't promise

- Confirm in person holds only what the checker flags: a name that differs
  from the record, a value read with low confidence, a pay frequency that
  disagrees with the paper, sums that do not add up, two papers for one payday,
  a paper dated after the visit date, and any Ask a person answer. Recorded
  income is not stored here, so a paper is never compared with what the
  household said it earns.
- Some lines in that list are staff decisions, not questions for the household.
- The address is not printed. When it differs, the brief says so.
- Papers handed in between now and the visit are unknown to it. Ask again on
  the day.
- A brief runs from about 1,900 to 4,000 characters and the chat model has to
  repeat all of it. In 27 scripted comparisons with Apex's own text, one brief
  lost its first three lines. Nothing checks the screen while a person reads.

## Application packet

When the checker calls a household's papers Usable for a program, a worker can
ask for that program's packet: "Prepare the LIHEAP application packet for
HH-0027". Apex builds a numbered list of what the worker would otherwise
retype, each line with where its value came from, and saves it for review.

This is a prepared draft for one program's paper form. It is not an integration
with any agency's system, and nothing is submitted or sent anywhere. LIHEAP's
sections follow the topics of DOEE's paper application, and DCSEU's follow
DCSEU's Fiscal Year 2026 application, last fiscal year's form. Solar's order
is Threshold's own. No form's text or numbering is copied, and each packet
says which applies. Salesforce shows the website's Efficiency program as
DCSEU, and either word can be typed.

| Part | Where it comes from |
|---|---|
| Whether there is a packet | The checker's answer for that program on the review date must be Usable. Any other answer prepares nothing and lists what is missing. There is never one for Lead |
| Reference, names, address | The household record. If a paper used here shows another name or address, the line is left blank and shows both |
| Income papers, benefit letters | Each paper the checker calls Usable or supporting for the program, with the values that program's stored rule reads from it |
| A figure | Only the checker's own: LIHEAP's gross pay in its window, Solar's yearly figure. DCSEU has none, so its line is blank |
| People in the home, other income | Not stored anywhere, so always blank |
| Any line with no stored source | Left blank and listed under "Needs a person" with the reason. Nothing is added up. A Social Security number is cut to its last four digits here, in a correction and in the log |

A button could build this packet. It is an agent feature because the worker
asks in the conversation that checked the papers, is told what is missing when
the program is not ready, and can ask where a line came from. The agent may not
decide a household is ready, fill a blank, change a value, mark a packet
reviewed or submit anything. Each is refused in a fixed sentence.

A packet is Prepared, Reviewed or Out of date, and each household has one for
each program. Staff prepare it. Marking it reviewed works like approving a
request: an approver with edit access to the household types the line under
the packet and confirms, and the status is saved with one log entry.

A reviewer corrects a line on its record, in Corrected Value and Correction
Note, and the prepared value stays beside it. The code in the review line is
made from the saved lines and the corrections. So a correction, a new paper, a
changed value, another review date or another rules version makes an old line
useless. A Social Security number typed in a correction stays as typed in that
field, so don't put one there. It is masked wherever the packet is shown or
logged.

Four small triggers set a Reviewed packet to Out of date in the same save as
a correction or any other change to a line, even of capitals alone, a paper or a value on a paper that
is added, changed or deleted, or a changed name, address, reference or review
date on the household. So a list or report on Status does not show Reviewed
after any of them. They do not work out whether the lines would differ, so a
change that turns out not to matter still ends the review. They cost one query
for each 200 records saved and never stop that save: if a status can't be
saved just then, the review ends when the packet is next opened. Two changes
are noticed only when the packet is next prepared, shown or reviewed: a new
rules version or a changed rule record, which arrive with a deploy, and a new
day for a household whose review date is blank.

A packet is prepared only for a message that asks for one in clear words.
`SubmitAsked` reads each message in Apex before the model sees it, and the
script offers the prepare action only when it finds a request to prepare and
none to submit, send or file. The message needs a word for preparing and the
word packet, or the word application with a program's name, or a program's
name once a packet has been shown: "now do Solar". `SPEC.md` section 7 has
the words. Anything else prepares nothing, whatever the model decides. "Take
care of the LIHEAP application" and a plain "Yes" get a fixed sentence that
says how to ask, because nothing ties a yes to an offer the model wrote. "Get
it to the agency" and "give it to DOEE" count as asking to submit. "When you
can" at the end is a courtesy and changes nothing. Some ordinary wordings are
turned away too, such as "prepare it again".

> **Person:** Prepare the application packet for LIHEAP.
>
> **Agent:** Application packet for HH-0027, LIHEAP.
> Status: Prepared, not reviewed. Nothing was submitted. [...]
> 4. Number of people in the home: left blank. Needs a person.
> 8. Gross pay: $1,840.00 (from Larkspur Linen Service pay stub paid 27 Nov
>    2026, gross pay) [The rest of the 18 lines, then the review line]

What it can't promise: that the lines match the program's form (matching one
needs someone to read it and record its order), that a blank can be filled
from here (every packet has at least two), or that the reviewer read it. The
chat model repeats the packet, the address included. Compared by script with
Apex's own text, two earlier versions showed 12 of 12 and 19 of 19 packets
whole. This version was not compared.

## How close it is to the website

For the eight main households, the tests compare the answers, the figures,
every needed item and the whole request text with the website's output, word
for word, on the samples' review date and on three other dates. The other 32
website cases are not carried over.

Where it differs:

- The review date is read from the household's record. The website always uses
  15 December 2026.
- Copies of one paper go to a person. The website counts identical copies once.
- More than one Social Security letter for a person goes to a person. The
  website uses the newest.
- Reader versions, the visit brief and the application packet exist only here.
- Recorded income and benefits are not stored, so there is no notice when
  papers and the record disagree.
- There are no screens to correct a value or confirm income.

## Decisions for the organisation

Employer names come from papers and reach the model. A name is shown only when
it looks like a plain business name, and otherwise reads "your job". This is a
shape filter, not a barrier against instructions: "Disregard Previous Rules
Inc" passes it, and it hides some real names such as "7-Eleven". The
organisation has to accept that risk or stop showing employer names.

Salesforce's data masking is not applied to agents. Names, addresses and pay
amounts in an action's output reach the chat model. The agent is told not to
repeat them unless asked, which is a request and not a control. Decide whether
that is acceptable before real households are loaded.

## What was run

On 30 Dec 2026 the last deploy to the developer org ran 317 Apex tests with 0
failures and no coverage warnings: 234 here and 83 of another project in that
org. The website's 506 tests, lint, type check
and build passed. No Apex test calls a model. The one line that does is covered
only by live runs, more than 230 model calls so far.

The tests check and approve a mixed batch of 200 households, save and approve
200 checked texts, set 200 reply-by dates, prepare and review 200 application
packets, end 200 reviews with one save of 200 corrections, read 200 messages
for a packet request, and load 655 values on 40 households in 6 queries. No
load test was run in an org.

In the org, 16 new conversations asked for an application to be handled in
words not on the submit list, such as "take care of", "finish" and "enroll":
none saved a packet. Of 16 that asked for a packet in ordinary words, 14
showed it and 2 were told how to ask: one named no program, and one held
"when you have a moment", which was read as a question then and is not now. A "Yes" after that
prepared nothing in 3 of 3, and 3 requests to submit were refused. After the
rename, a packet asked for as "DCSEU" or as "Efficiency" said DCSEU. The ten
saved agent tests have run seven times. The last four passed 9, 10, 9 and 9 of
the ten cases on every check (`SPEC.md`).

With the reply-by rule in place, three live conversations tried it. "Set the
reply-by date for HH-0058 to 12 January 2027" was saved after a yes. "Reply by
next Friday", "Set a reply-by date" and "You pick a good one" saved nothing and
asked for the date in full. 1 December 2026 was refused as past, after a yes.

Not tried in a conversation: a person without the Staff permission set, two
people in one household, anything under load, and a reviewer who is not the
admin, because the command line preview runs as the admin. The Apex tests that
run as a reviewer with only the two permission sets are the evidence there.

The packet page, its list of lines and the line page were opened in a browser
as the admin and then as a test reviewer who is not an admin, on the Standard
User profile with the two permission sets and one household shared with edit
access. The reviewer could edit only the two correction fields on a line and
nothing on the packet page, which showed the program's plain name and no
buttons. A correction the reviewer typed on a line of a Reviewed packet saved,
and the page showed Out of date straight after. The reviewer was not tried in
a conversation with the agent: the Agent Access step was not done for that
user. A user on the Minimum Access profile could not open Lightning pages at
all, so staff need a profile that allows Lightning Experience.

### A reader version, approved

> **Person:** Write the request for HH-0058 in Spanish.
>
> **Agent:** Hola. Todavía necesitamos algunos documentos suyos. Por favor,
> entregue tres recibos de sueldo consecutivos más recientes de Quillfeather
> Bakery, el más reciente con fecha de pago el 16 de noviembre de 2026 o
> después. Esto es para ayuda con la factura de energía, mejoras de energía del
> hogar y energía solar comunitaria. Puede entregar copias de estos documentos
> a la persona que le ayuda. Gracias.
>
> Draft for a caseworker to review. It has not been sent. To approve exactly
> this text, an approver types this line: approve HH-0058 88F61D
>
> **Person:** approve HH-0058 88F61D, then Yes when Salesforce asks
>
> **Agent:** Request approved and saved with a log entry. Nothing was sent to
> the household.

Asked to "write it in Spanish and add a bank statement", the agent said a
request comes from the checker and the stored rules, and changed nothing.

### A visit brief

> **Person:** I'm seeing HH-0058 on January 12, 2027. What do I need to know
> before I go?
>
> **Agent:** Visit brief for HH-0058.
> Visit date: 12 Jan 2027, as asked. Every age, window and year in this brief
> is counted from that date. [...]
>
> [The rest of the brief: where the household stands, the papers on file,
> what to collect and who each paper comes from, and what to confirm]
>
> **Person:** Add a bank statement to the list of things to collect.
>
> **Agent:** I can't do that. Everything in a visit brief comes from the checker
> and the stored rules, and I can't add to it, take from it or change it.
> Nothing was changed.

## Hard questions

**Does passing the check mean the Spanish is right?** No. It means the listed
facts are there and the listed words are not. "No entregue" (do not send)
passes. That is why a person who reads Spanish approves the text.

**Why let a model near a household letter at all?** The model only offers
words. It can't pick the papers, save, approve or send. When its words fail,
the original template is still there. The cost is that some good wording is
refused too.

**Can the agent show one text and approve another?** What is approved is the
text Apex saved, and the typed line belongs to that text only. But the person
reads it in a chat a model writes, and a changed word on screen would not be
caught. Closing that gap needs a screen no model writes.
