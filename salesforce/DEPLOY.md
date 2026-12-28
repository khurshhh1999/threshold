# Deploying to a free Developer Edition org

> **Status: deployed to a Developer Edition org and tried on 27 Dec 2026.**
> All 59 Apex tests passed in that deploy, and the questions in section 7 were
> asked through the CLI preview with real actions, apart from the one without
> permission. Nothing here has been used with real data or in production.

Everything below runs from the `salesforce` folder unless it says otherwise.

## 1. Get an org and the CLI

1. Sign up for a Developer Edition at https://developer.salesforce.com/free-trials.
   It includes Agentforce. Activate it from the email and set a password.
2. Install Node.js 22 or later, then the Salesforce CLI:
   ```sh
   npm install --global @salesforce/cli
   sf version
   ```
   The agent commands need CLI 2.113.6 or later.
3. Sign in and make the org the default:
   ```sh
   cd salesforce
   sf org login web --set-default --alias threshold-dev
   ```

## 2. Turn on Agentforce

In the org, open Setup:

1. Search **Einstein Setup** and turn Einstein on.
2. Search **Agentforce Agents** and turn Agentforce on.

## 3. Deploy and run the tests

To check first without saving anything:

```sh
sf project deploy start --source-dir force-app --dry-run --test-level RunLocalTests --wait 30
```

Then deploy for real and run the tests:

```sh
sf project deploy start --source-dir force-app
sf apex run test --class-names DocumentCheckerTest --class-names DocumentActionsTest \
  --result-format human --code-coverage --wait 20
```

What the tests cover:

| Test | Checks |
|---|---|
| `DocumentCheckerTest` | The eight households and the after states of 0073, 0069 and 0219 against `cases.ts`; every needed item and the whole request text against the website's own output; which programs want each part and the zero-income form each names; how the estimate adds up and its SSI note; the section, quote and staff confirmation in the sources; a needed value read with no confidence goes to a person; an employer name that isn't shaped like one, or other printed text, never reaches an output; a correction settles readings that disagree; an invalid action changes nothing; paper order changes nothing; an approval counts only while the request is unchanged; one stub filed under two jobs goes to a person; a Social Security letter counts toward income only when paid monthly |
| `DocumentActionsTest` | The eight households through the action as a staff user; the after states saved as records; mixed valid and invalid Ids in order; a user without the permission sets; finding a household by reference, with none, more than one and no access; staff can't approve; an approver can't edit the status or add a log entry by hand, or approve a packet they can only read; approval refused without the draft's key, with another household's, after a change, or when the person typed anything but the line under the draft; approving twice; an out-of-date approval; a reset status; duplicates in one call; two readings of one value; 200 copies of one household and 200 mixed, with query, save, CPU and heap limits, each measured with nothing remembered from earlier calls; the SNAP-only household |

`DocumentActionsTest` creates a made-up Standard User in most tests and runs
as that user. Nothing is kept: the test rolls back, and `System.runAs` ignores
user licence limits, so a full org does not stop these tests.

## 4. Give yourself access

Fields deployed this way are not visible to anyone, admins included, until
someone is given access to them. The two permission sets here do that. A
profile or another permission set could too, but these are the ones the tests
check.

Document Review Approvers gives no direct edit. If the first version is already
in the org, deploying this one takes that edit away from people assigned to it;
they approve through the action.

```sh
sf org assign permset --name Document_Review_Staff --name Document_Review_Approvers
```

## 5. Load the eight households

```sh
sf apex run --file scripts/load-households.apex
sf data query --query "SELECT Id, Household_Ref__c, Request_Status__c FROM Household_Packet__c ORDER BY Household_Ref__c"
```

The questions below use the references, so there are no Ids to copy. To try the
after states of 0073, 0069 and 0219:

```sh
sf apex run --file scripts/apply-after-actions.apex
```

Running the load script again replaces the sample households and anything
saved on them.

## 6. Create the agent

```sh
sf agent validate authoring-bundle --api-name Threshold_Document_Review
sf agent publish authoring-bundle --api-name Threshold_Document_Review
sf org open --path "/lightning/n/standard-AgentforceStudio"
```

Publishing also writes to this folder:

- `aiAgents/` and `aiAgentDefinitionVersions/` under `force-app/main/default`,
  which describe the published version. Git ignores them, and `.forceignore`
  keeps them out of deploys. Without that, the next deploy fails with "Can't
  edit an active bot version".
- Whitespace in four class files and the bundle's `bundle-meta.xml`. Nothing in
  them has changed. Look at `git diff`, then discard those edits with
  `git restore` on those files only.

After changing the actions, deploy first and publish second. An agent published
from an older script may not send what the new classes need.

In Agentforce Studio, open Threshold Document Review, activate it and use
the preview. It is an employee agent, so it runs as you and sees what your
permission sets and sharing allow.

## 7. Three questions to try

Each time, the agent should first say which household it found.

### Signed in with both permission sets

**1. "What's still missing for HH-0058?"**

Runs Find Household Packet, then Draft Document Request. Expected:

> 1. Quillfeather Bakery: the four most recent pay stubs in a row, the newest
> paid on or after 16 Nov 2026, and the first page of the Employment
> Verification Form.
>    - a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, for LIHEAP
>    - the most recent pay stub, paid on or after 16 Nov 2026, for Efficiency and Solar
>    - the four most recent pay stubs in a row, for Lead (reference only)
>    - the first page of the Employment Verification Form, for Lead (reference only)

followed by the draft request, with a note that it has not been sent. If
asked for the program answers: LIHEAP, Efficiency and Solar are Ask a
person, Lead is More needed (reference only).

**2. "Check the papers for HH-0027."**

Runs Find Household Packet, then Check Household Documents. Expected: U/U/U/M and Ready to confirm.
LIHEAP, Efficiency and Solar are Usable: accepted papers cover the
household's income. Lead is More needed: two of four pay stubs in a row,
and no Employment Verification Form. LIHEAP gross pay in its window is
$3,680.00, Solar's yearly figure is $47,840, and a caseworker could confirm
income of $47,840 a year: Larkspur Linen Service, $1,840.00 x 26 pay
periods. It should say these are answers about papers, not
eligibility decisions.

**3. "Approve the request for HH-0058."**

Because question 2 moved to another household, the agent has to find HH-0058
again and show its draft before it can approve. "Approve it" approves nothing.
Read the draft, then type its last line exactly, such as
`approve HH-0058 3FA91C`, with the same capitals and no extra spaces or full
stop. The agent asks you to confirm first. Then: "Request approved and saved
with a log entry. Nothing was sent to the household." Asking again changes
nothing, and the agent says it was already approved. The packet's Request
Status is Approved and there is one Document Check log entry.

### Without permission

Remove **Document Review Approvers** from your user (Setup, Users, your
user, Permission Set Assignments) and ask question 3 about HH-0027, typing
the line under its draft:

> You don't have permission to approve document requests. Nothing was saved
> or sent.

Questions 1 and 2 still work with Staff alone. With neither permission set,
the actions return an access error and no answers. The exact wording
depends on how the org reports missing access. The Apex tests cover both
cases; neither has been tried in a conversation with the agent.
