# Threshold document review for Salesforce

> **Status: deployed to a Developer Edition org and tried on 27 Dec 2026.**
> All 59 Apex tests passed there, and the agent was tried with the eight
> sample households. Nothing here has been used with real data or in
> production.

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
    classes/                     the four actions, the checker and its tests
    aiAuthoringBundles/          the employee agent, in Agent Script
```

The rule records, `DocumentPolicy.cls` and the sample households are built
from the website's own rules and cases, so the two can't drift apart
unnoticed. Rebuild them with `pnpm salesforce:generate` from the repo root. A
repo test fails when they are out of date.

## Access

| Permission set | Grants |
|---|---|
| Document Review Staff | Read on the records and rules, and the four actions |
| Document Review Approvers | Assign with Staff. Adds permission to approve |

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
another household, is refused. Approving the same request twice changes
nothing.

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
word for word. The other 32 households are not carried over.

Where it differs:

- **Copies of one paper** always go to a person. The website counts identical
  copies once.
- **More than one Social Security letter** for a person goes to a person. The
  website uses the newest.
- **The request wording** always uses the template. The website can also have
  a model word it.
- **Recorded income and benefits** are not stored, so there is no notice when
  papers and the record disagree.
- **No screens** to correct a value or confirm income, and no button on the
  household's page.

Shared with the website: a page count such as "1 of 2" is used without
looking at how confident the reading was.

In the tests, checking or approving 200 households in one call used about a
third of Salesforce's time limit.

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

`SPEC.md` covers the parts that are described but not written as files: a
reader for real papers, agent test cases, and placing the agent on the
household's page.
