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
        @InvocableVariable(label='Reply by status' description='The saved reply-by date, or that none is set.')
        public String replyByStatus;
        @InvocableVariable(label='Request status' description='Approved, Not approved, or Out of date when what is needed has changed since the approval. Worked out now, not read from the saved field.')
        public String requestStatus;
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
                refuse(out, row.error);
            } else {
                fill(out, row);
            }
            results.add(out);
        }
        return results;
    }

    private static void fill(Output out, DocumentService.Row row) {
        DocumentModel.HouseholdCheck c = row.result;
        try {
            DocumentRewrites.requireUsableReplyBy(c);
        } catch (DocumentRewrites.RewriteException e) {
            refuse(out, e.getMessage());
            return;
        }
        out.ok = true;
        out.householdRef = c.householdRef;
        out.itemCount = DocumentWording.householdItems(c.stillNeeded).size();
        out.whatIsNeeded = whatIsNeeded(c, out.itemCount);
        out.replyByStatus = c.replyBy == null ? 'no reply-by date set' : 'Reply by ' + DocumentDates.formatDate(c.replyBy);
        out.draftText = DocumentDrafts.draftText(c);
        out.requestKey = DocumentDrafts.draftKey(row.packetId, c);
        out.approvalLine = DocumentDrafts.approvalLine(c.householdRef, out.requestKey);
        out.requestStatus = c.requestStatus();
        // Approved only when what is needed is unchanged and these exact words, not another version's, were approved.
        out.alreadyApproved = out.itemCount > 0 && c.approval == 'current' && out.requestKey.equals(row.packet.approvedTextKey);
        out.reviewText = DocumentDrafts.reviewText(c, out.requestKey, out.alreadyApproved);
    }

    /** The staff list. It keeps Lead's papers, marked reference only, even when the household is asked for nothing. */
    private static String whatIsNeeded(DocumentModel.HouseholdCheck c, Integer householdItems) {
        if (c.stillNeeded.isEmpty()) {
            return 'Nothing to ask the household for. ' + (c.queue == 'Needs a person' ? 'A person needs to settle a question on the papers first.' : 'The papers may be ready for a caseworker to confirm income.');
        }
        if (householdItems == 0) {
            return 'Nothing needs to be asked of the household. Lead is reference only and still wants the papers listed below.\n' + DocumentDrafts.itemsText(c);
        }
        return DocumentDrafts.itemsText(c);
    }

    private static void refuse(Output out, String message) {
        out.ok = false;
        out.errorMessage = message;
        out.requestKey = '';
        out.approvalLine = '';
    }
}
