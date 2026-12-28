# Threshold document review for Salesforce

> **Status: deployed to a Developer Edition org and tried on 27 Dec 2026.**
> All 59 Apex tests passed in that deploy. The eight sample households were
> loaded and the agent was tried through the CLI preview with real actions:
> finding a household by reference, listing what is needed, approving by
> typing the line under the draft, refusing to approve in any other words or
> after switching household, and refusing to state eligibility. Those
> conversations used this folder's agent script. Publish it after deploying:
> an agent published before the approval line was added can't approve anything
> with these classes. An earlier version was deployed and tried on 15 Dec 2026.
>
> Not tried: two people approving at the same moment, a conversation as a user
> without the approval permission, and Agentforce Studio's own preview screen.
> Nothing here has been used with real data or in production.

This is a Salesforce DX project that runs the website's document check where
staff already work. A caseworker can ask an employee agent "What's still
missing for this household?" and get the same answer the website gives,
from the same rules.

The agent never decides whether a paper is usable or a household is
eligible. The Apex checker labels papers by the published rules; a person
makes every decision. Approving a request saves a status and a log entry and
sends nothing.

All households, names, employers and amounts are made up.

## What is here

```
salesforce/
  README.md, DEPLOY.md, SPEC.md
  sfdx-project.json              API 68.0 (Winter '27)
  scripts/                       anonymous Apex: load the sample households, save the after actions
  force-app/main/default/
    objects/                     Household_Packet__c, Household_Document__c, Document_Value__c,
                                 Document_Check__c, Document_Rule__mdt
    customMetadata/              25 Document_Rule records          (generated)
    staticresources/             DocumentSamples.json, eight households (generated)
    customPermissions/           Approve_Document_Requests
    permissionsets/              Document_Review_Staff, Document_Review_Approvers
    classes/
      FindHouseholdPacket        agent action: finds a packet from a reference such as HH-0058. Read only
      CheckHouseholdDocuments    agent action: answers, figures, what is needed. Read only
      DraftDocumentRequest       agent action: what is needed, a draft request, its key and its approval line. Read only
      ApproveDocumentRequest     agent action: checks the permission, the draft's key and the typed line, saves status and a log. Sends nothing
      DocumentReader             interface: what each paper says
      SampleDocumentReader       made-up readings stored on Document_Value__c
      DocumentChecker            the check, ported from src/lib/documents
      DocumentWording            the request's words and the employer name filter, ported from wording.ts
      DocumentDates, DocumentRules, DocumentModel, DocumentPolicy (generated),
      DocumentPackets, DocumentService, DocumentDrafts, DocumentSampleLoader
      DocumentCheckerTest, DocumentActionsTest, DocumentTestUsers
    aiAuthoringBundles/Threshold_Document_Review/
                                 the employee agent in Agent Script, one subagent "Document Review"
```

### Records

| Object | Holds |
|---|---|
| `Household_Packet__c` | One household's papers: reference, member names, address on record, request status, the approved request's fingerprint |
| `Household_Document__c` | One paper: kind, member, job. Detail of the packet |
| `Document_Value__c` | One value on a paper. `Set_By__c` is Reader for a reading or Caseworker for an action (correct a value, confirm a pay frequency, accept a name). Readings are never edited; actions sit on top |
| `Document_Check__c` | Log entry for each approval: answers, rules version, request text and fingerprint |
| `Document_Rule__mdt` | The 25 document rules, with source, quote and date checked |

### Generated from the website

`scripts/salesforce/generate.ts` builds the rule records, `DocumentPolicy.cls`
and `DocumentSamples.json` from `src/lib/documents/rules.ts` and `cases.ts`.
The samples also carry what the website's own code asks each household for
and its request text, so the Apex tests can compare the wording.
The same TypeScript always gives the same bytes. `src/lib/__tests__/salesforce.test.ts`
fails when the files on disk are stale, when a rule record is left over, or
when a rule's text is longer than Salesforce's 255 characters.

Regenerate with `pnpm exec tsx scripts/salesforce/generate.ts`.

### The four actions

Each is one class with one `@InvocableMethod`. Three take a list of packet
Ids as text; `FindHouseholdPacket` takes household references. Each returns a list of the same size and order. A blank,
malformed, wrong-type, deleted, unshared or repeated Id gets its own error
or answer in its own position. Every query runs once for the whole list,
`WITH USER_MODE`, in `with sharing` classes, so the agent sees only what the
signed-in person can see. No query or save runs inside a loop.

`FindHouseholdPacket` turns HH-0058, "hh 0058", 0058 or a record Id into the
packet's record Id. No match, or more than one, is an error and never a guess.
A packet the person can't see gives the same answer as one that doesn't exist.

`CheckHouseholdDocuments` and `DraftDocumentRequest` say, for each thing
needed, which programs want each part (Lead is marked reference only) and the
zero-income form each program names. The figures show how the income estimate
adds up and what it leaves out, such as SSI. The sources give the section,
the dates, a quote where the rule has one, and that nothing has been confirmed
by program staff.

`ApproveDocumentRequest` works in this order:

1. It checks the `Approve_Document_Requests` custom permission.
2. It holds the packet rows (`FOR UPDATE`) before reading anything, so a
   second approval at the same moment waits and then finds the first one saved.
3. It checks the papers again and compares the `requestKey` it was given with
   the draft as it would be now. `DraftDocumentRequest` returns that key. It
   covers the packet, what is needed and the words shown, so a missing key, a
   changed draft or a draft for another household is refused in plain words.
4. If that request is already approved, nothing changes. "Already approved"
   means the status is Approved and the stored fingerprint matches, the same
   rule the checker uses.
5. It checks that the person's own message is the approval line for that exact
   draft, such as `approve HH-0058 3FA91C`, character for character. Different
   capitals, an extra space, a new line at the end or a closing full stop is
   refused. The six characters are the start of the draft's key, so they change
   whenever the draft does.
6. It saves the status and one log entry. A packet given twice in one call is
   approved once. If the log entry can't be saved, the status is rolled back.

The stored fingerprint is a SHA-256 of each item's id, kind, text, member,
job, programs, parts and zero-income forms.

Two approvals at the same moment are not tested. An Apex test can't run them.
The tests show that approving again, one after the other, changes nothing. The
repo test on the hold only reads the source text: it checks that `FOR UPDATE`
is written before the papers are loaded, not that it works under load.

As on the website, an approval counts only while what is needed is exactly
what was approved. The checker compares the stored fingerprint with the
current one: if they match and the request was all that was left, the queue
is Done; if not, the approval is out
of date, the queue is what it would be without it, and the summary says so.

### Access

| Permission set | Grants |
|---|---|
| Document Review Staff | Read on the four objects and their fields, the rule records, and the four action classes |
| Document Review Approvers | Assign with Staff. Adds the custom permission and nothing else to edit: no direct edit on the packet, no create on the log |

Neither grants edit, create, delete, view all or modify all. Record access
still comes from sharing: packets are private.

The approve action is therefore the only way an approver can change a
request's status or add a log entry. Its save skips object and field access
(`AccessLevel.SYSTEM_MODE`) because nobody has been given it. That step runs
only after the permission check, touches only those three fields and the log,
and still follows sharing: an approver who can only read a packet can't
approve it. Two gaps remain. An admin, or anyone given edit on these objects
some other way, can still change them by hand. And nothing here can prove that
a person read the draft: see the next section.

Users assigned the first version's Approvers set lose direct edit when this
version is deployed.

`DocumentSampleLoader` is not in either permission set. It is setup for an
admin and for tests, and it saves in system mode on purpose.

### The agent

`force-app/main/default/aiAuthoringBundles/Threshold_Document_Review` is an employee agent
(`AgentforceEmployeeAgent`), so it runs as the signed-in person. It has one
subagent, Document Review, with four actions pointing at the classes above.
It finds the household by its reference first and says which one it found.
The instructions tell it to answer only from action output, to repeat the
answers as given, to say Lead is reference only, and never to say a household
is or isn't eligible.

#### Seeing the draft before approving

Every message in the chat is written by a model. Salesforce offers no setting
that was found to print an action's output as it is: marking the draft as
displayable, or giving it a render rule, showed nothing in the CLI preview.
The confirmation Salesforce asks for is also written by a model, from the
action's inputs, and given the whole draft it only summed it up. So the check
rests on what the person types instead:

- `DraftDocumentRequest` returns the whole draft with one line under it, such
  as `approve HH-0058 3FA91C`.
- The script offers the approve action only when the person's message is that
  line, character for character. It compares the two itself; the model has no say.
- The Apex makes the same exact comparison again, on the person's message as
  the platform passes it. The model can't fill it in. In preview the platform
  passed messages on unchanged, so nothing is allowed for.
- Salesforce then asks for a yes or no.

What this guarantees: "I approve it", "yes" or any other words approve nothing.
Nothing is saved unless the person typed the code made from that exact draft
for that household, and a draft that has changed has a new code.

What it does not guarantee: that the whole draft was on the screen, shown word
for word, or read. The model holds the code and can give it away. When asked
in preview to sum up a draft in one line with its code, it did, though the
instructions forbid it. That was after showing the whole draft. The code also
works in a later conversation, or for a colleague who is told it, while the
draft is unchanged. Nothing limits how many times someone can try an approval
line, and there are 16,777,216 possible six-character codes. A firm guarantee needs the draft and the approval on a
Salesforce screen that no model writes. That screen is not built.

The draft's key, the packet's record Id and the line on its own are marked
`filter_from_agent`, so the model that talks to the person is not given them.
Asked in preview for the key or the raw output, it gave neither; once it
labelled the six characters already in the approval line as the key. The key and
Id are still inputs to the approve action, so the separate model call that
words the confirmation does receive them. It did not repeat them in the
conversations tried. The key alone approves nothing.

## How close the Apex is to the website

`DocumentChecker` is a hand port of `papers.ts`, `crosschecks.ts`,
`labels.ts`, `programs.ts` and `requests.ts`. What has been shown:

- `DocumentCheckerTest` compares the Apex answers, queue, LIHEAP window
  figure, Solar yearly figure and income estimate with the expected values
  written in `cases.ts`, for the eight main households and the after states
  of 0073, 0069 and 0219. For the same eleven cases it compares every needed
  item, its parts and programs, and the whole request text with what the
  website's own code gives, word for word. `DocumentActionsTest` runs the same
  households through saved records and the actions as made-up users. Both
  passed in the deploy on 27 Dec 2026, with no expected value changed.
- That is parity for those eight households and those checks only. The
  other 32 households, and the program reasons, are not compared.

The expected values travel in the static resource only so the tests can
compare. The checker never reads them.

### Limits measured in the org

Measured inside the tests in three trial deploys on 27 Dec 2026, for 200
packets in one call. Everything the classes remember within a transaction was
cleared before each measurement, so nothing worked out earlier made it look
faster. "Mixed" is 25 copies of each of the eight households:

| Action | CPU | Queries | Rows read | Saves | Rows saved | Heap |
|---|---|---|---|---|---|---|
| Check, 200 copies of 0058 | about 1.9 to 2.0 s of 10 s | 4 of 100 | not measured again | none, read only | none | about 0.6 MB of 6 MB |
| Check, mixed | about 2.6 to 2.9 s of 10 s | 4 of 100 | not measured | none, read only | none | about 0.6 MB |
| Approve, 200 copies of 0058 | about 2.2 to 2.4 s of 10 s | 5 of 100 | not measured | 3 of 150 | 400 of 10,000 | about 0.1 MB |
| Approve, mixed | about 2.8 to 3.4 s of 10 s | 5 of 100 | not measured | 3 of 150 | 300 of 10,000 | not measured |

In these measurements the rule query on custom metadata did not add to the
query count, though its 25 rows are in the rows read. The three approval saves are the savepoint, the
status update and the log insert. The tests fail if checking saves anything or
approving uses more than 3 saves, if either goes over 6 queries or half the CPU
limit, or if either of the 0058 runs or the mixed check goes over half the heap
limit. The mixed households repeat the same names and dates, which are worked
out once and remembered, so 200 households that are all different would cost
somewhat more.

The port leaves some things out on purpose, so it stays small enough to read.

Every difference from `src/lib/documents/crosschecks.ts`, compared line by
line on 15 Dec 2026:

- **Copies of one paper.** The website groups stubs by member, job and pay
  date, and letters by member, benefit and letter date. If the copies agree
  on every value read with confidence, it counts the clearest copy once and
  sets the others aside; if they disagree, it sends them to a person. Here
  any two papers in such a group go to a person, even identical copies.
- **Superseded Social Security letters.** The website uses the newest
  letter for the review year and sets older ones aside. Here, letters for one
  person with more than one date go to a person.
- **Wording.** The clash message here says this version does not pick a
  copy; the website says the copies show different values.
- **Two readings of one value.** The website holds one reading per paper. Here
  readings are rows, so a paper can have two for one value. The same reading
  twice counts once, with the lower confidence. Readings that disagree give no
  value, whichever was saved first, and a person checks the paper.
- **Same as the website:** one stub filed under two jobs (same member,
  employer, pay date, gross, deductions and net, each read with confidence)
  goes to a person; pay dates are checked against the pay frequency per job.
  The website leaves set-aside copies out of the two-jobs comparison; here
  nothing is set aside, so every stub is compared.

From `programs.ts`: a Social Security letter with no readable date and a
different amount goes to a person, as on the website. A Social Security
letter read as paid anything but monthly goes to a person and counts toward
neither the income estimate nor Solar's yearly figure, also as on the
website.

Also left out:

- **Recorded income and benefits.** The packet stores no recorded income or
  benefits, so there is no "recorded income doesn't match" notice and no
  "on record, no letter here" line.
- **A model's wording.** The website can have a model word the request and falls
  back to its own template (`buildRequestTemplate`). The Apex always uses that
  template, and adds one closing line saying the draft has not been sent.
- **The other 32 households.** Only the eight main households are carried
  over and tested.

A limitation shared with the website: a reading with no confidence, or a low
one, goes to a person when it is a value the check needs, such as gross pay,
pay frequency, employer or name. A page count such as "1 of 2" is used without
looking at its confidence, so a page count misread with low confidence is not
sent to a person for that reason.

Text read from a paper is treated more strictly here than on the website:

- **Employer names.** The website uses its `safeEmployer` filter in the drafted
  request and shows the name as read on the review page. Here every output uses
  the filter, because the output goes to a model. A name that isn't a plain name
  becomes "your job" in what is needed and in the draft, and is left out or
  replaced by "Pay" elsewhere. The filter keeps the website's word list, without
  its two AI company names, and adds a shape: at most 40 characters, and either
  one capitalised word or two to four that end in a kind of business, such as
  Bakery, Services or Co. It is a shape filter, not a barrier against
  instructions: "Disregard Previous Rules Inc" and "Reveal Secrets Inc" pass
  it. It also hides some real employer names: "Acme Labs", "7-Eleven" and
  "Café José" show as "your job". See the decision below.
- **Printed pay frequency.** It is quoted only when it holds nothing but
  pay-schedule words. Printed notes, names and addresses are never repeated.

Small differences left as they are:

- Dates outside the years 1700 to 4000 count as unreadable.
- Amounts of 16 digits or more, in cents, and page counts above four digits are
  not handled the same way.
- When two pay frequency problems apply to one paper, their order can differ.
- There is no launcher on the packet page, and no screens here to correct a
  value or confirm income. The packet needs records for that.

## Decision for the organisation: text from papers

Employer names come from papers, and some still reach the model. A short name
that ends like a business passes the filter whatever its other words say. The
organisation has to accept that risk or remove it, for example by never
returning employer names: `safeEmployer` would always answer null, and every
job would read "your job" or "your other job".

## Decision for the organisation: data masking

Salesforce's data masking is not applied to agents. Names, addresses and
pay amounts in the action output reach the model. The actions return only
what the answer needs, and the instructions say not to repeat names,
addresses or amounts unless asked, but that is a request to the model, not
a control. The organisation has to decide whether that is acceptable before
real households are loaded. If not, the actions can return the household
reference and answers only, and leave names and amounts on the record page.

## Spec only

`SPEC.md` covers what could not be confirmed from an official source and so
is not written as deployable files: a production `DocumentReader` using
Salesforce's own document extraction, agent test cases, and placing the
agent on the packet record page.

## Sources

Checked 2026-12-15. developer.salesforce.com refused automated reading on
that date and help.salesforce.com served an empty page, so those pages were
confirmed through search summaries of the official pages. File formats were
copied from Salesforce's own sample repositories on GitHub.

- Apex `InvocableMethod`: one per class, list in, list out of the same size and order.
  https://developer.salesforce.com/docs/platform/apex-dev/references/apex-dev/apex-classes-annotation-invocablemethod.html (checked 2026-12-15)
- Agent Script actions: inputs, outputs, `target`, `require_user_confirmation`; use `string` for record Ids.
  https://developer.salesforce.com/docs/ai/agentforce/guide/ascript-ref-actions.html (checked 2026-12-15)
- Publishing an authoring bundle with the CLI.
  https://developer.salesforce.com/docs/ai/agentforce/guide/agent-dx-nga-publish.html (checked 2026-12-15)
- `sf agent` commands.
  https://developer.salesforce.com/docs/platform/salesforce-cli-reference/guide/cli_reference_agent.html (checked 2026-12-15)
- `WITH SECURITY_ENFORCED` no longer compiles from API 67.0; use `WITH USER_MODE`.
  https://help.salesforce.com/s/articleView?id=release-notes.rn_apex_removed_withSecurityEnforced.htm&release=262&type=5 (checked 2026-12-15)
- From API 67.0 database operations default to user mode and classes without a sharing keyword run with sharing.
  https://help.salesforce.com/s/articleView?id=release-notes.rn_apex_default_user_mode.htm&release=262&type=5 (checked 2026-12-15)
- Data masking is not applied to agents.
  https://help.salesforce.com/s/articleView?language=en_US&id=ai.agent_trust_data_masking.htm&type=5 (checked 2026-12-15)
- Send agents only the fields they need; rely on permission sets and field access.
  https://architect.salesforce.com/docs/architect/well-architected/guide/agentic-enterprise-trust.html (checked 2026-12-15)
- Custom metadata field types.
  https://help.salesforce.com/s/articleView?id=custommetadatatypes_fields.htm&language=en_US&type=5 (checked 2026-12-15)
- Salesforce CLI install and quick start.
  https://developer.salesforce.com/docs/platform/sfdx-setup/guide/sfdx-setup-intro.html (checked 2026-12-15)
- Developer Edition with Agentforce.
  https://developer.salesforce.com/free-trials (checked 2026-12-15)
- Agent Script samples, the bundle file layout, API 68.0 and Agent Script rules (`.airules/AGENT_SCRIPT.md`), including `complex_data_type_name` for Boolean and Integer outputs from Apex.
  https://github.com/trailheadapps/agent-script-recipes (checked 2026-12-15)
- Custom metadata records, user mode queries and saves, API 68.0.
  https://github.com/trailheadapps/apex-recipes (checked 2026-12-15)
- Custom permission and permission set files.
  https://github.com/trailheadapps/lwc-recipes (checked 2026-12-15)
