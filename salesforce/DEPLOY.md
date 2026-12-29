# Deploying to a free Developer Edition org

> **Replacement status, 29 Dec 2026: local work only, not deployed.**
> Deployment attempt 3 reached the agreed cap and failed: 105 Apex tests ran,
> with 2 failures, and DocumentPromptWriter had 0% coverage. The two failures
> were null assertion messages in the new tests. Agent version 5 remains
> active. No replacement-agent transcript, activation or sample reload was run.
> Sections describing the new flow below describe local code, not a verified
> deployment. Earlier verification statements refer to the previous implementation.


> **Status: deployed to a Developer Edition org and tried on 29 Dec 2026.**
> Part 2 passed 83 Apex tests and 480 repository tests. Agent version 5 was
> validated, published and activated in `practice`; the eight samples were
> reloaded. The Spanish approval and refusal for HH-0058 used real preview
> actions. See the README for the transcript and exact coverage counts.
> Section 7 remains the earlier 27 December conversation, not a new run of
> every question. Nothing here has been used with real data or in production.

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

The tests compare the eight sample households with the website's answers and
run every action as made-up staff users. Nothing they create is kept.

The deploy counts 77 tests. The `sf apex run test` summary printed 78 for the
same two classes, most likely because it also counts their one setup method.

## 4. Give yourself access

Fields deployed this way are not visible to anyone, admins included, until
someone is given access to them. The two permission sets here do that. A
profile or another permission set could too, but these are the ones the tests
check.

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
saved on them. Do that if you loaded them before 28 December 2026: those copies
have no review date, so they are checked as of today.

The script saves each sample with a review date of 15 December 2026. For any
other household, fill in **Review Date** on its Household Packet with the day it
applied or was reviewed. Neither permission set can edit that field, so an
admin needs field access from a profile or another permission set.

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

Each time, the agent should first say which household it found. The dates below
are the samples' own, counted from their review date of 15 December 2026.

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

## Reader-version files

The reader-version change adds `Reply_By__c`, checked-candidate fields and
approval log fields, plus `DocumentRewrites`, `CheckRequestRewrite`,
`SetReplyBy` and `DocumentRewriteTest`. Deploy the classes before publishing
the changed authoring bundle. Include `DocumentRewriteTest` with the two
existing specified test classes. Use only the `practice` alias and only
`force-app`; the separate project's records and classes are outside this work.

Staff has the `Prepare_Document_Rewrites` custom permission to save a checked
candidate. Approvers also need Staff and retain `Approve_Document_Requests`.
Neither permission set grants direct edits. Reply by has no default and is
set or cleared through Set Reply By. A past date relative to review is refused.
Blank produces no household deadline.

The agent chooses plain, Spanish or short and calls Generate Request Rewrite.
The prompt template writes the candidate. Apex checks the facts, then strips
markers before saving and producing an approval line. The check cannot prove
meaning, tone, translation accuracy or negation. A person who reads the
language must approve. The README lists the exact checks and limits.

## Request template bootstrap proof

On 29 Dec 2026, the owner created and activated the new Flex template
`Threshold_Request_Rewrite` in `practice`. Retrieve only that template into
a scratch folder outside the repo:

```sh
sf project retrieve start -m "GenAiPromptTemplate:Threshold_Request_Rewrite" \
  -o practice --target-metadata-dir /tmp/threshold-reader-proof/retrieved --unzip
```

The retrieved metadata uses Jinja, `Input.Locked_Facts` and `Input.Version`.
Both inputs are required `primitive://String` values. Preserve the retrieved
generated version identifier and model setting. The repo copy is
`force-app/main/default/genAiPromptTemplates/Threshold_Request_Rewrite.genAiPromptTemplate-meta.xml`.
Deploying that copy over the existing template succeeded with the three
specified test classes: 83 tests run, 0 failures. No fresh org was tested,
so deployment alone has not been proved to create it in a fresh org. This
proof used manual creation first; it does not establish that manual creation
is required in every org.

The initial Apex request failed with no text. The proof script now uses colon
input keys and the documented additionalConfig with applicationName set to
PromptBuilderPreview. Omitting the null reply-by fact and correcting the keys
each still failed; adding the additional config then succeeded. The next two
calls also succeeded. See the README for measured times and verification.

Run permission is Execute Prompt Templates. Assign the standard Prompt Template
User permission set separately from Document Review Staff. Its API name in
practice is EinsteinGPTPromptTemplateUser. Managing a template requires Prompt
Template Manager. No standard permission set is embedded inside ours. A user
without execution permission gets a plain refusal and nothing is saved.

Users who execute templates need Execute Prompt Templates, normally through
the standard Prompt Template User permission set. People managing templates
need Prompt Template Manager. Assign these separately; they are not nested
inside the project's permission sets. See [Prompt Builder troubleshooting](https://help.salesforce.com/s/articleView?id=ai.prompt_builder_troubleshoot.htm&language=en_US&type=5).
