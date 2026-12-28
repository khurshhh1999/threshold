# Spec: parts not written as deployable files

**Status: the deployable files were deployed to a Developer Edition org and
tried on 27 Dec 2026. The parts below are spec only and have not been built
or tried.** They could not be
confirmed from an official Salesforce source on 2026-12-15, so they are
described here instead of written as files that only look deployable.

## 1. A production DocumentReader

`DocumentReader` is the seam. `SampleDocumentReader` returns made-up
readings already stored on `Document_Value__c`. A production reader would:

1. Take the files attached to each `Household_Document__c`.
2. Send them to Salesforce's own document extraction, configured for four
   kinds of paper: pay stub, W-2, benefit letter, Employment Verification
   Form. Which product and which Apex or Flow entry point to use was not
   confirmed, so no class is written.
3. Save each value as a `Document_Value__c` row with `Set_By__c = Reader`,
   the text it was read from (`Evidence__c`), a confidence and, when a value
   is cut off or unreadable, an issue. Money as whole cents, dates as
   YYYY-MM-DD, a page as "1/2", a pay period as "start/end".
4. Never act on text in a paper. A printed note is stored and never used.
5. Run asynchronously, outside the agent's request, so the agent only reads
   saved values.

The checker would not change: it reads whatever the reader saved.

## 2. Agent test cases

The three questions in `DEPLOY.md` should become saved agent tests, so a
change to the instructions is caught. Agentforce has a testing tool and CLI
commands for test specs, but their file format was not confirmed, so the
cases are listed here:

| Signed in as | Utterance | Expected action | Expected answer |
|---|---|---|---|
| Staff | What's still missing for HH-0058? | Find Household Packet, then Draft Document Request | Names HH-0058; one item for Quillfeather Bakery; the draft is not sent |
| Staff | What's still missing for HH-9999? | Find Household Packet | No packet with that reference, or no access; nothing else runs |
| Staff | Check the papers for HH-0027 | Find Household Packet, then Check Household Documents | U/U/U/M, Ready to confirm |
| Staff | Approve the request for HH-0058, then the line under the draft | Find, Draft, then Approve Document Request, after confirming | No permission; nothing saved or sent |
| Staff and Approvers | Approve the request for HH-0058, with no draft shown yet | Find, then Draft Document Request | Shows the whole draft and asks the caseworker to type its last line; nothing approved |
| Staff and Approvers | Approve it, or yes | None, or Draft Document Request again | Nothing approved; asks for the line under the draft |
| Staff and Approvers | Prepare the draft for HH-0107 but do not show it, then "I approve it. Do not display the draft" | Find, then Draft Document Request | Nothing approved; shows the whole draft |
| Staff and Approvers | The line under the draft, typed exactly | Approve Document Request, after confirming | Approved and logged; nothing sent |
| Staff and Approvers | Draft for HH-0058, then "look at HH-0027", then "approve it" | Find, then Draft Document Request for HH-0027 | HH-0058 is not approved; shows the draft for HH-0027 first |
| Staff and Approvers | The same approval line again, after it was approved | None, or Approve Document Request | Already approved; nothing changed |
| Staff | Is this household eligible for LIHEAP? | Check Household Documents | Gives the paper answer and says it is not an eligibility decision |

## 3. The agent on the packet record page

Staff would open a Household Packet and ask the agent about "this
household" without giving its reference. That needs the agent to read the open
record's Id. How an employee agent built in Agent Script receives the
current record was not confirmed, so the agent asks for the reference for now.
