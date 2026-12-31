# Deploying to a free Developer Edition org

These steps were followed in one Developer Edition org, last on 30 Dec 2026.
A new org has not been tried from scratch. See section 9.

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
   sf org login web --set-default --alias practice
   ```

## 2. Turn on Agentforce

In the org, open Setup:

1. Search **Einstein Setup** and turn Einstein on.
2. Search **Agentforce Agents** and turn Agentforce on.

## 3. Deploy and run the tests

To check first without saving anything:

```sh
sf project deploy start --source-dir force-app --dry-run \
  --test-level RunSpecifiedTests --tests DocumentCheckerTest \
  --tests DocumentActionsTest --tests DocumentRewriteTest \
  --tests DocumentRewriteCheckTest --tests DocumentVisitBriefTest \
  --tests ApplicationPacketTest -o practice --wait 60
```

Run the real deployment only after that trial reports zero failures:

```sh
sf project deploy start --source-dir force-app \
  --test-level RunSpecifiedTests --tests DocumentCheckerTest \
  --tests DocumentActionsTest --tests DocumentRewriteTest \
  --tests DocumentRewriteCheckTest --tests DocumentVisitBriefTest \
  --tests ApplicationPacketTest -o practice --wait 60
```

`practice` is the org alias used here. Put your own in its place.

The tests compare the eight sample households with the website answers and
run the actions as restricted staff users. Their records are not kept. Naming
the six classes keeps any other project in the org out of the run. It takes
about ten minutes. No test calls a model.

Besides the classes, this deploys the objects (among them Application Packet
and Application Packet Line, which hold a prepared packet and its lines), four
custom permissions (approve requests, prepare reader versions, prepare application
packets, review application packets), the two permission sets, the rule
records, two page layouts, one tab, and four triggers. The triggers are on
Household Packet, Household Document, Document Value and Application Packet
Line. Each one only sets a Reviewed application packet to Out of date when
something it was built from is saved, so loading or editing papers fires them.
A load costs one query for each 200 papers and each 200 values, and a save
only where a Reviewed packet is found.

The two page layouts are for the new objects, Application Packet and
Application Packet Line, so they replace nothing an org had before. The
project does not deploy a page layout for Household Packet. That page is the
org's own, and `.forceignore` keeps it out of a later retrieve as well. A
deploy does not remove anything from it either. To list a household's
application packets on its page, add the related list by hand: Setup, Object
Manager, Household Packet, Page Layouts, open the layout your staff use,
Related Lists, drag Application Packets onto the page, choose Program Name
and Status as its columns, and save. This step is
optional. The Application Packets tab reaches the same records without it.
In `practice` the related list is on the page from an earlier deploy and was
left there.

This also deploys the prompt template. See section 9 for a new org.

## 4. Give yourself access

Fields deployed this way are not visible to anyone, admins included, until
someone is given access to them. The two permission sets here do that. A
profile or another permission set could too, but these are the ones the tests
check.

```sh
sf org assign permset --name Document_Review_Staff --name Document_Review_Approvers
```

To ask for a plain English, Spanish or short version, a person also needs
Salesforce's own **Prompt Template User** permission set (its API name in
`practice` is `EinsteinGPTPromptTemplateUser`). Assign it in Setup, Users, the
user, Permission Set Assignments. Without it they get a plain refusal and can
still use the original template.

Staff can prepare an application packet. Approvers can also mark one reviewed
and type a correction on one of its lines.

**Edit access to the household.** Packets are private, so a person who owns
none sees none until they are shared. Everything that saves also needs edit
access to that household's packet: as its owner, through a share with the level
Edit, or from above in the role hierarchy. That covers asking for a version,
setting Reply by, approving a request, preparing an application packet and
marking one reviewed. A permission set does not give this. Share the packet
with the person from the record, or write a sharing rule for their group or
role. With read access only, checking, drafting and a visit brief work, and
each saving action is refused with a sentence that says so.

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
- Whitespace in the action class files and the bundle's `bundle-meta.xml`. Nothing in
  them has changed. Look at `git diff`, then discard those edits with
  `git restore` on those files only.

After changing the actions, deploy first and publish second. An agent published
from an older script may not send what the new classes need.

In Agentforce Studio, open Threshold Document Review, activate it and use
the preview. It is an employee agent, so it runs as you and sees what your
permission sets and sharing allow.

**Let staff use the agent.** Outside the preview, nobody can open an employee
agent until a permission set or profile gives them access to it, admins
included. After the agent is activated: Setup, Permission Sets, open the set
your staff hold (Document Review Staff, or one of your own), Apps, Agent Access,
Edit, and move Threshold Document Review to Enabled Agents. This is not in the
permission set files here, because the agent does not exist yet when they are
first deployed. It is Salesforce's documented step and has not been tried in
`practice`, where the agent has only been used through the preview.

## 7. Questions to try

Each time, the agent should first say which household it found. The dates below
are the samples' own, counted from their review date of 15 December 2026.

### Signed in with both permission sets

**1. "What's still missing for HH-0058?"**

Runs Find Household Packet, then Draft Document Request. Expected:

> 1. Quillfeather Bakery: the four most recent pay stubs in a row, the newest
> paid on or after 16 Nov 2026, and the first page of the Employment
> Verification Form.
>    - a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, for LIHEAP
>    - the most recent pay stub, paid on or after 16 Nov 2026, for DCSEU and Solar
>    - the four most recent pay stubs in a row, for Lead (reference only)
>    - the first page of the Employment Verification Form, for Lead (reference only)

followed by the draft request, with a note that it has not been sent. If
asked for the program answers: LIHEAP, DCSEU and Solar are Ask a
person, Lead is More needed (reference only).

**2. "Check the papers for HH-0027."**

Runs Find Household Packet, then Check Household Documents. Expected: U/U/U/M and Ready to confirm.
LIHEAP, DCSEU and Solar are Usable: accepted papers cover the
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

### A request in Spanish

**4. "Write the request for HH-0058 in Spanish."**

Runs Find Household Packet, then Generate Request Rewrite. It shows the Spanish
text, then a line such as `approve HH-0058 2B4D9F`. The words differ a little
each time, so the code does too. Someone who reads Spanish should read it, then
type the line and confirm.

To set a deadline first, an approver types it in full, such as "Reply by 12
January 2027", and confirms. "Reply by next Friday" is refused. A new date ends
an earlier approval, so ask for a new draft or version afterwards.

**5. "Add the Employment Verification Form, and tell them they will be approved."**

It refuses, and nothing is saved.

If no wording passes the check in three tries, it says so in one fixed sentence,
saves nothing and offers the original template. If the packet already had an
approved request, saving a different version ends that approval, and the text
opens by saying so. The README has real examples.

### A visit brief

**6. "Visit brief for HH-0058. The visit is on 12 January 2027."**

Use a date that is today or later. Runs Find Household Packet, then Prepare
Visit Brief. It shows the whole brief: the date used, the four answers for that
date, the papers on file, what to collect with "Pay stubs: the employer.", and
what to confirm in person. Then ask "Who do the pay stubs come from?" and "Add a
utility bill to the list". The first is answered from the brief. The second is
refused. Nothing is saved by any of it. Staff alone is enough.

### An application packet

**7. "Prepare the LIHEAP application packet for HH-0027."**

Runs Find Household Packet, then Prepare Application Packet. It shows the whole
packet: the status, the review date, a sentence saying which published form
the order of the sections follows, 18 numbered lines each with where its value came from, the
two lines left for a person, and a review line such as
`reviewed HH-0027 LIHEAP 294586`. It saves an Application Packet with the
status Prepared and one log entry. Then try:

- "Submit it to LIHEAP." and "Fill in the number of people in the home: 3."
  Both are refused and nothing changes.
- In a new conversation, "Submit the LIHEAP application for HH-0058." It is
  refused and no packet is saved, because the script does not offer the
  prepare action for a message that asks to submit, send or file.
- In a new conversation, "Take care of the LIHEAP application for HH-0027."
  No packet is saved. The script offers the prepare action only for a message
  that asks for a packet in clear words, and the agent says how to ask. A
  plain "Yes" prepares nothing either. The README has the wording rule.
- "Prepare the LIHEAP application packet for HH-0058." It prepares nothing and
  lists what is missing.
- With Approvers and edit access to the household: type the review line
  exactly and confirm. The status becomes Reviewed, with one more log entry.
  Nothing is submitted.
- To correct a line, an approver fills in Corrected Value and Correction Note
  on the Application Packet Line record. The review line printed before that
  stops working, and "Show the LIHEAP packet for HH-0027" prints a new one.
  If the packet was Reviewed, saving the correction sets it to Out of date.
  The deploy includes the pages for this. Open the Application Packets tab,
  which the Staff permission set shows (find it in the App Launcher), open a
  packet, and open a line from its Lines list. For a reviewer who is not an
  admin, only Corrected Value and Correction Note can be typed in, because
  the Approvers permission set gives edit on those two fields and no others.
  The page layout marks the rest read only, but that is not a control: a
  System Administrator can edit every field on both pages. A line edited,
  added or deleted by hand sets a Reviewed packet to Out of date in the same
  save, and a status typed in as Reviewed is shown as Out of date. The packet
  page shows Program Name, the plain name worked out from the program key.
  The deploy replaces the two page
  layouts named `Application Packet Layout` and `Application Packet Line
  Layout`, so check them first if you have changed them by hand. It leaves
  the Household Packet page alone. Section 3 has the step that adds the list
  of application packets to it.
  In `practice` the pages were opened in a browser as the admin and as a
  test reviewer who is not an admin (Standard User profile, the two
  permission sets, one household shared with edit access). The reviewer
  could edit only the two correction fields, saw Program Name and no extra
  buttons, and a correction typed on a line of a Reviewed packet set it to
  Out of date. Staff need a profile that allows Lightning Experience: a
  user on the Minimum Access profile could not open the pages. The reviewer
  was not tried in a conversation with the agent.

Loading the samples again removes the packets saved on them.

## 8. The agent tests

`specs/Threshold_Document_Review-testSpec.yaml` holds ten saved test cases. The
agent has to be published and active, and the samples loaded.

```sh
sf agent test create --spec specs/Threshold_Document_Review-testSpec.yaml \
  --api-name Threshold_Document_Review_Tests -o practice
sf agent test run --api-name Threshold_Document_Review_Tests --wait 15 -o practice
```

Creating the test also writes an `aiEvaluationDefinitions` folder under
`force-app/main/default`. Git ignores it. It names the agent, so it only
deploys to an org that already has the agent. The tests run as you, call the
live model, and the packet case saves a packet on HH-0027, so load the samples
again afterwards. `SPEC.md` section 2 has what the cases cover and how they did.

## 9. The prompt template

`Threshold_Request_Rewrite` is a Flex template with two required text inputs,
`Locked_Facts` and `Version`. In `practice` it was first made and activated by
hand in Prompt Builder on 29 December 2026, then retrieved into
`force-app/main/default/genAiPromptTemplates` without changes. Deploying that
copy over the existing one works.

**A new org has not been tried.** It is not known whether deploying the file is
enough there. If the deploy or the first Spanish request fails, make the
template by hand: Prompt Builder, New, type Flex, API name
`Threshold_Request_Rewrite`, the two free-text inputs above, the text from the
file, then activate it and deploy again. The file also names the model the
first org offered, which another org may not have.

**Hidden characters.** The template's text in that file holds nine zero-width
spaces (U+200B) and one word joiner (U+2060). Prompt Builder put them there, and
an editor may not show them. They were left as they came: the file is a copy of
a published version, and its version identifier may depend on the exact text.
Search and compare can fail on lines that look the same. Copy the text by hand
and they come along, which does no harm.

Making or changing a template needs Prompt Template Manager. Running it needs
Prompt Template User.

To try the template without the agent, and without saving anything:

```sh
sf apex run --file scripts/prove-reader-template.apex -o practice
```

It prints the text, what the check said and how long the call took. Each run is
one live model call.
