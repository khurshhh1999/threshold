# Threshold document review for Salesforce

> **Status: compiled and tests passed in a trial deploy to a Developer
> Edition org on 15 Dec 2026; not yet deployed.** The trial deploy
> (`sf project deploy start --dry-run --test-level RunLocalTests`) compiled
> every file in `force-app` and ran all 34 Apex tests with no failures and
> 85.7% code coverage. Nothing was saved to the org. The agent bundle passed
> `sf agent validate authoring-bundle`, which checks that the Agent Script
> compiles; it has not been published or tried in a conversation.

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
      CheckHouseholdDocuments    agent action: answers, figures, what is needed. Read only
      DraftDocumentRequest       agent action: what is needed and a draft request. Read only
      ApproveDocumentRequest     agent action: checks the permission, saves status and a log. Sends nothing
      DocumentReader             interface: what each paper says
      SampleDocumentReader       made-up readings stored on Document_Value__c
      DocumentChecker            the check, ported from src/lib/documents
      DocumentDates, DocumentRules, DocumentModel, DocumentPolicy (generated),
      DocumentPackets, DocumentService, DocumentDrafts, DocumentSampleLoader
      DocumentCheckerTest, DocumentActionsTest, DocumentTestUsers
  agent/aiAuthoringBundles/Threshold_Document_Review/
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
The same TypeScript always gives the same bytes. `src/lib/__tests__/salesforce.test.ts`
fails when the files on disk are stale, when a rule record is left over, or
when a rule's text is longer than Salesforce's 255 characters.

Regenerate with `pnpm exec tsx scripts/salesforce/generate.ts`.

### The three actions

Each is one class with one `@InvocableMethod`. Each takes a list of packet
Ids as text and returns a list of the same size and order. A blank,
malformed, wrong-type, deleted, unshared or repeated Id gets its own error
or answer in its own position. Every query runs once for the whole list,
`WITH USER_MODE`, in `with sharing` classes, so the agent sees only what the
signed-in person can see. No query or save runs inside a loop.

`ApproveDocumentRequest` checks the `Approve_Document_Requests` custom
permission first. It fingerprints what is needed (SHA-256 of each item's
id, kind, text, member, job, programs, parts and zero-income forms). If that
request was approved before, nothing changes. A packet given twice in one
call is approved once. Saves are user mode; if the log entry can't be saved,
the status change is rolled back.

As on the website, an approval counts only while what is needed is exactly
what was approved. The checker compares the stored fingerprint with the
current one: if they match, the queue is Done; if not, the approval is out
of date, the queue is what it would be without it, and the summary says so.

### Access

| Permission set | Grants |
|---|---|
| Document Review Staff | Read on the four objects and their fields, the rule records, and the three action classes |
| Document Review Approvers | Assign with Staff. Adds the custom permission, edit on the three request fields of the packet, create on the log |

Neither grants delete, view all or modify all. Record access still comes
from sharing: packets are private.

`DocumentSampleLoader` is not in either permission set. It is setup for an
admin and for tests, and it saves in system mode on purpose.

### The agent

`agent/aiAuthoringBundles/Threshold_Document_Review` is an employee agent
(`AgentforceEmployeeAgent`), so it runs as the signed-in person. It has one
subagent, Document Review, with three actions pointing at the classes above.
Approval has `require_user_confirmation: True`. The instructions tell it to
answer only from action output, to repeat the answers as given, to say Lead
is reference only, and never to say a household is or isn't eligible.

## How close the Apex is to the website

`DocumentChecker` is a hand port of `papers.ts`, `crosschecks.ts`,
`labels.ts`, `programs.ts` and `requests.ts`. What has been shown:

- `DocumentCheckerTest` compares the Apex answers, queue, LIHEAP window
  figure, Solar yearly figure and income estimate with the expected values
  written in `cases.ts`, for the eight main households and the after states
  of 0073, 0069 and 0219, and checks five still-needed wordings copied from
  `documents.test.ts`. `DocumentActionsTest` runs the same households through
  saved records and the actions as made-up users. Both passed in the trial
  deploy on 15 Dec 2026, with no expected value changed.
- That is parity for those eight households and those checks only. The
  other 32 households, and wording the tests don't compare, are not shown.

The expected values travel in the static resource only so the tests can
compare. The checker never reads them.

### Limits measured in the trial deploy

Measured inside the tests, for 200 copies of household 0058 in one call:

| Action | CPU | Queries | Rows read | Saves | Rows saved | Heap |
|---|---|---|---|---|---|---|
| Check Household Documents | about 2.0 to 2.6 s of 10 s (2.26 s in the last run) | 4 of 100 | 3,625 of 50,000 | none, read only | none | about 0.9 MB of 6 MB |
| Approve Document Request | about 2.3 to 2.4 s of 10 s | 4 of 100 | not measured | 3 of 150 | 400 of 10,000 | under 0.1 MB |

In these measurements the rule query on custom metadata did not add to the
query count, though its 25 rows are in the rows read. The three approval saves are the savepoint, the
status update and the log insert. The tests fail if either action goes over
half the CPU or heap limit, 6 queries, or 3 saves.

What the port leaves out, on purpose, so it stays small enough to read.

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
- **Same as the website:** one stub filed under two jobs (same member,
  employer, pay date, gross, deductions and net, each read with confidence)
  goes to a person; pay dates are checked against the pay frequency per job.
  The website leaves set-aside copies out of the two-jobs comparison; here
  nothing is set aside, so every stub is compared.

From `programs.ts`: a Social Security letter with no readable date and a
different amount goes to a person, as on the website. A Social Security
letter read as paid anything but monthly goes to a person and counts toward
neither the income estimate nor Solar's yearly figure, mirroring the
`programs.ts` change made on 15 Dec 2026 (uncommitted when this was
written).

Also left out:

- **Recorded income and benefits.** The packet stores no recorded income or
  benefits, so there is no "recorded income doesn't match" notice and no
  "on record, no letter here" line.
- **The draft wording.** The draft request is a plain template written here;
  the website has no matching template to share.
- **The other 32 households.** Only the eight main households are carried
  over and tested.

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
