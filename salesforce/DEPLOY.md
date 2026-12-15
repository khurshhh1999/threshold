# Deploying to a free Developer Edition org

> **Status: compiled and tests passed in a trial deploy to a Developer
> Edition org on 15 Dec 2026; not yet deployed.** Of the steps below, only
> the trial deploy in step 3 (with `--dry-run`) and
> `sf agent validate authoring-bundle` in step 6 have been run. The real
> deploy, loading households, assigning access, publishing the agent and
> the three questions have not been done, so their expected answers are
> still predictions from the tests and the website.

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

To check first without saving anything (this is what passed on 15 Dec 2026):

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
| `DocumentCheckerTest` | The eight households and the after states of 0073, 0069 and 0219 against `cases.ts`; five still-needed wordings from the website's tests; an invalid action changes nothing; paper order changes nothing; an approval counts only while the request is unchanged; one stub filed under two jobs goes to a person; a Social Security letter counts toward income only when paid monthly |
| `DocumentActionsTest` | The eight households through the action as a staff user; the after states saved as records; mixed valid and invalid Ids in order; a user without the permission sets; staff can't approve; approving twice; an out-of-date approval; duplicates in one call; 200 packets at once with a query and save count; the SNAP-only household |

`DocumentActionsTest` creates one made-up Standard User per test. If the org
reports no licences left, that is the likely cause.

## 4. Give yourself access

New fields are not visible to anyone, admins included, until a permission
set grants them.

```sh
sf org assign permset --name Document_Review_Staff --name Document_Review_Approvers
```

## 5. Load the eight households

```sh
sf apex run --file scripts/load-households.apex
sf data query --query "SELECT Id, Household_Ref__c, Request_Status__c FROM Household_Packet__c ORDER BY Household_Ref__c"
```

Keep the Ids of HH-0027 and HH-0058 for the questions below. To try the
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

In Agentforce Studio, open Threshold Document Review, activate it and use
the preview. It is an employee agent, so it runs as you and sees what your
permission sets and sharing allow.

## 7. Three questions to try

Paste the real Ids from step 5 in place of the placeholders.

### Signed in with both permission sets

**1. "What's still missing for household packet `<HH-0058 Id>`?"**

Runs Draft Document Request. Expected:

> 1. Quillfeather Bakery: the four most recent pay stubs in a row, the newest
> paid on or after 16 Nov 2026, and the first page of the Employment
> Verification Form.

followed by the draft request, with a note that it has not been sent. If
asked for the program answers: LIHEAP, Efficiency and Solar are Ask a
person, Lead is More needed (reference only).

**2. "Check the papers for packet `<HH-0027 Id>`."**

Runs Check Household Documents. Expected: U/U/U/M and Ready to confirm.
LIHEAP, Efficiency and Solar are Usable: accepted papers cover the
household's income. Lead is More needed: two of four pay stubs in a row,
and no Employment Verification Form. LIHEAP gross pay in its window is
$3,680.00, Solar's yearly figure is $47,840, and a caseworker could confirm
income of $47,840 a year. It should say these are answers about papers, not
eligibility decisions.

**3. "Approve the request for packet `<HH-0058 Id>`."**

The agent asks you to confirm first. Then: "Request approved and saved with
a log entry. Nothing was sent to the household." Asking again gives "This
request was already approved. Nothing changed." The packet's Request Status
is Approved and there is one Document Check log entry.

### Without permission

Remove **Document Review Approvers** from your user (Setup, Users, your
user, Permission Set Assignments) and ask question 3 about HH-0027:

> You don't have permission to approve document requests. Nothing was saved
> or sent.

Questions 1 and 2 still work with Staff alone. With neither permission set,
the actions return an access error and no answers. The exact wording
depends on how the org reports missing access, which has not been seen yet.
