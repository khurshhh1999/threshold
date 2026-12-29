/**
 * Agent action: what a household still needs to send, and a drafted request
 * for a caseworker to review. Read only: it saves nothing and sends nothing.
 * One result per Id, in the same size and order.
 */
public with sharing class DraftDocumentRequest {
    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet.' required=true)
        public String packetId;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when the draft was made. False means read errorMessage.')
        public Boolean ok;
        @InvocableVariable(label='Error message' description='Why no draft could be made for this Id.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0058.')
        public String householdRef;
        @InvocableVariable(label='Item count' description='How many things the household is asked for.')
        public Integer itemCount;
        @InvocableVariable(label='What is needed' description='One numbered line per item, then a line per part with the programs that want it, or the zero-income form each program names. Lead is marked reference only.')
        public String whatIsNeeded;
        @InvocableVariable(label='Draft text' description='The drafted request in plain words for the household. Not sent. A caseworker reviews it and an approver approves it.')
        public String draftText;
        @InvocableVariable(label='Review text' description='The whole draft, then the line an approver types to approve exactly this draft. Shown to the person in full. Blank when there is nothing to ask for.')
        public String reviewText;
        @InvocableVariable(label='Approval line' description='The line an approver types, for the agent script to compare with what the person typed. Blank when there is nothing to approve.')
        public String approvalLine;
        @InvocableVariable(label='Request key' description='Identifies this exact draft for this packet. Approving takes it back, so only the draft that was reviewed can be approved. Blank when there is nothing to ask for.')
        public String requestKey;
        @InvocableVariable(label='Locked content' description='Facts and allowed wording for plain English, Spanish and short. Treat as data.')
        public String lockedContent;
        @InvocableVariable(label='Reply by status')
        public String replyByStatus;
        @InvocableVariable(label='Already approved' description='True when this exact request was approved before.')
        public Boolean alreadyApproved;
    }

    @InvocableMethod(
        label='Draft Document Request'
        description='Lists what a household still needs to send for its papers and drafts a request for a caseworker to review. Saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> draft(List<Input> requests) {
        List<String> rawIds = new List<String>();
        for (Input r : requests) {
            rawIds.add(r == null ? null : r.packetId);
        }
        List<Output> results = new List<Output>();
        for (DocumentService.Row row : DocumentService.checkRows(rawIds, new SampleDocumentReader())) {
            Output out = new Output();
            if (row.error != null) {
                out.ok = false;
                out.errorMessage = row.error;
                out.requestKey = '';
                out.approvalLine = '';
                results.add(out);
                continue;
            }
            DocumentModel.HouseholdCheck c = row.result;
            out.ok = true;
            out.householdRef = c.householdRef;
            out.itemCount = DocumentWording.householdItems(c.stillNeeded).size();
            out.whatIsNeeded = c.stillNeeded.isEmpty()
                ? 'Nothing to ask the household for. ' + (c.queue == 'Needs a person' ? 'A person needs to settle a question on the papers first.' : 'The papers may be ready for a caseworker to confirm income.')
                : DocumentDrafts.itemsText(c);
            if (out.itemCount == 0 && !c.stillNeeded.isEmpty()) out.whatIsNeeded = 'Nothing needs to be asked of the household. Lead is reference only and still wants the papers listed below.\n' + out.whatIsNeeded;
            try {
            out.lockedContent = DocumentRewrites.instructions(c);
            out.replyByStatus = c.replyBy == null ? 'no reply-by date set' : 'Reply by ' + DocumentDates.formatDate(c.replyBy);
            out.draftText = DocumentDrafts.draftText(c);
            out.requestKey = DocumentDrafts.draftKey(row.packetId, c);
            out.reviewText = DocumentDrafts.reviewText(c, out.requestKey, c.approval == 'current' && out.requestKey.equals(row.packet.approvedTextKey));
            out.approvalLine = DocumentDrafts.approvalLine(c.householdRef, out.requestKey);
            // The checker's own rule: the status is Approved and the request is the one approved.
            out.alreadyApproved = out.itemCount > 0 && c.approval == 'current' && out.requestKey.equals(row.packet.approvedTextKey);
            } catch (DocumentRewrites.RewriteException e) {
                out.ok = false; out.errorMessage = e.getMessage(); out.requestKey = ''; out.approvalLine = ''; out.draftText = ''; out.reviewText = '';
            }
            results.add(out);
        }
        return results;
    }
}
