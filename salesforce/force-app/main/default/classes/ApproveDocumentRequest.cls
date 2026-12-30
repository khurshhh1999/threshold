/**
 * Agent action: approve the drafted request for a household's papers.
 *
 * Checks the Approve_Document_Requests custom permission, then that the words
 * the person reviewed are still current, then that the person's own message is
 * the approval line printed under them, then saves the packet's request status
 * and one Document_Check__c log entry. It sends nothing.
 * The words are either the template, which Apex writes again here, or the one
 * checked rewrite saved on the packet, which is checked again here.
 * Approving the same request again, or the same packet twice in one call,
 * changes nothing. One result per Id, same size and order.
 */
public with sharing class ApproveDocumentRequest {
    public static final String PERMISSION = 'Approve_Document_Requests';
    public static final String NO_PERMISSION = 'You don\'t have permission to approve document requests. Nothing was saved or sent.';
    public static final String NOTHING_TO_APPROVE = 'There is nothing to ask this household for, so there is no request to approve. Nothing was saved or sent.';
    public static final String NO_DRAFT = 'No draft was given to approve. Nothing was saved or sent. Look at the draft first.';
    public static final String CHANGED_SINCE = 'What is needed has changed since the draft was shown, or that draft was for another household. Nothing was saved or sent. Look at the new draft first.';
    public static final String NOT_THE_LINE = 'Nothing was approved, saved or sent. Read the draft, then type the approval line printed at the end of it, on its own.';
    public static final String NO_EDIT = 'You can see this packet but can\'t change it, so the approval was not saved. Nothing was sent.';
    public static final String NOT_SAVED = 'The approval could not be saved, so nothing was kept. Nothing was sent.';

    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet whose drafted request to approve.' required=true)
        public String packetId;
        @InvocableVariable(label='Request key' description='The requestKey that Draft Document Request returned with the draft the caseworker reviewed for this packet. Without it, or when what is needed has changed since, nothing is approved.')
        public String requestKey;
        @InvocableVariable(label='What the person typed' description='The person\'s own last message, passed by the agent script and never written by the model. It must be the approval line printed under the draft, such as approve HH-0058 3FA91C.')
        public String personWords;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when the request is approved, now or before. False means read errorMessage.')
        public Boolean ok;
        @InvocableVariable(label='Error message' description='Why the request was not approved for this Id.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0058.')
        public String householdRef;
        @InvocableVariable(label='Changed' description='True only when this call saved the approval. False when it was already approved.')
        public Boolean changed;
        @InvocableVariable(label='Status' description='The packet\'s request status after this call.')
        public String status;
        @InvocableVariable(label='Message' description='What happened, in plain words. Always says nothing was sent.')
        public String message;
    }

    @InvocableMethod(
        label='Approve Document Request'
        description='Approves the drafted request a caseworker has reviewed for a household packet. Refused if what is needed has changed since. Saves the status and a log entry. Sends nothing. Needs the Approve document requests permission.'
        category='Threshold Documents'
    )
    public static List<Output> approve(List<Input> requests) {
        List<Output> results = new List<Output>();
        List<String> rawIds = new List<String>();
        for (Input r : requests) {
            rawIds.add(r == null ? null : r.packetId);
            results.add(new Output());
        }
        if (!FeatureManagement.checkPermission(PERMISSION)) {
            for (Output out : results) {
                fail(out, NO_PERMISSION);
            }
            return results;
        }

        // Holds the packets first, so two approvals at once can't both save.
        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader(), true);
        List<Household_Packet__c> updates = new List<Household_Packet__c>();
        List<Integer> updateRows = new List<Integer>();
        Map<Integer, Reviewed> reviewedByRow = new Map<Integer, Reviewed>();
        Map<Id, Integer> approvedRow = new Map<Id, Integer>();
        List<Integer> repeats = new List<Integer>();
        Datetime now = System.now();

        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            Output out = results[i];
            if (row.error != null) {
                fail(out, row.error);
                continue;
            }
            out.householdRef = row.result.householdRef;
            if (!DocumentWording.hasHouseholdRequest(row.result)) {
                fail(out, NOTHING_TO_APPROVE);
                continue;
            }
            if (String.isBlank(requests[i].requestKey)) {
                fail(out, NO_DRAFT);
                continue;
            }
            Reviewed reviewed;
            try {
                reviewed = findReviewed(row, requests[i].requestKey);
            } catch (DocumentRewrites.RewriteException e) {
                fail(out, e.getMessage());
                continue;
            }
            if (reviewed == null) {
                fail(out, CHANGED_SINCE);
                continue;
            }
            if (row.result.approval == 'current' && reviewed.key.equals(row.packet.approvedTextKey)) {
                out.ok = true;
                out.changed = false;
                out.status = 'Approved';
                out.message = 'This request was already approved. Nothing changed. ' + DocumentDrafts.NOT_SENT;
                continue;
            }
            if (!DocumentDrafts.isApprovalLine(requests[i].personWords, DocumentDrafts.approvalLine(row.result.householdRef, reviewed.key))) {
                fail(out, NOT_THE_LINE);
                continue;
            }
            if (approvedRow.containsKey(row.packetId)) {
                // Filled in after saving, from the first row that approves this packet.
                repeats.add(i);
                continue;
            }
            approvedRow.put(row.packetId, i);
            reviewedByRow.put(i, reviewed);
            updates.add(new Household_Packet__c(
                Id = row.packetId,
                Request_Status__c = 'Approved',
                Approved_Request_Key__c = DocumentChecker.requestSignature(row.result.stillNeeded),
                Approved_Text_Key__c = reviewed.key,
                Request_Approved_At__c = now
            ));
            updateRows.add(i);
        }

        if (!updates.isEmpty()) {
            saveApprovals(rows, results, updates, updateRows, reviewedByRow);
        }

        // A packet approved twice in one call: the first decides, the rest change nothing.
        for (Integer i : repeats) {
            Output earlier = results[approvedRow.get(rows[i].packetId)];
            Output out = results[i];
            out.ok = earlier.ok;
            out.changed = false;
            out.status = earlier.status;
            out.errorMessage = earlier.errorMessage;
            out.message = earlier.ok == true ? 'Already handled earlier in this request. Nothing changed. ' + DocumentDrafts.NOT_SENT : null;
        }
        return results;
    }

    /** The exact words a request key stands for. */
    private class Reviewed {
        public String key;
        /** template, plain, spanish or short. */
        public String version;
        public String text;
        /** The facts the words were checked against, kept in the log. */
        public String facts;
    }

    /**
     * Works the key out again from the record, never from what the agent says.
     * Null when it matches neither today's template nor the saved rewrite.
     */
    private static Reviewed findReviewed(DocumentService.Row row, String requestKey) {
        Reviewed reviewed = new Reviewed();
        reviewed.version = 'template';
        reviewed.key = DocumentDrafts.draftKey(row.packetId, row.result);
        reviewed.text = DocumentDrafts.draftText(row.result);
        reviewed.facts = DocumentRewrites.locked(row.result, reviewed.version).snapshot;
        if (requestKey.equals(reviewed.key)) {
            return reviewed;
        }

        DocumentModel.Packet saved = row.packet;
        if (String.isBlank(saved.checkedKey) || !requestKey.equals(saved.checkedKey)) {
            return null;
        }
        DocumentRewrites.Content content = DocumentRewrites.locked(row.result, saved.checkedVersion);
        if (!DocumentRewrites.validStored(content, saved.checkedRewrite, saved.checkedLocks)) {
            return null;
        }
        reviewed.version = saved.checkedVersion;
        reviewed.key = DocumentRewrites.key(row.packetId, row.result, content, saved.checkedRewrite);
        reviewed.text = saved.checkedRewrite;
        reviewed.facts = content.snapshot;
        return requestKey.equals(reviewed.key) ? reviewed : null;
    }

    /**
     * Saves status, then one log entry per saved packet. If the log can't be
     * saved, nothing is kept. Nobody is given edit on these fields or create on
     * the log, so this is the only step that skips object and field access. It
     * runs after the permission check, and sharing still applies: a packet the
     * person can't edit is not saved.
     */
    private static void saveApprovals(List<DocumentService.Row> rows, List<Output> results, List<Household_Packet__c> updates, List<Integer> updateRows, Map<Integer, Reviewed> reviewedByRow) {
        Savepoint sp = Database.setSavepoint();
        List<Document_Check__c> logs = new List<Document_Check__c>();
        List<Integer> loggedRows = new List<Integer>();
        try {
            List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.SYSTEM_MODE);
            for (Integer j = 0; j < saved.size(); j++) {
                Integer i = updateRows[j];
                if (!saved[j].isSuccess()) {
                    Boolean noEdit = false;
                    for (Database.Error e : saved[j].getErrors()) {
                        noEdit = noEdit || String.valueOf(e.getStatusCode()).startsWith('INSUFFICIENT_ACCESS');
                    }
                    fail(results[i], noEdit ? NO_EDIT : NOT_SAVED);
                    continue;
                }
                DocumentModel.HouseholdCheck c = rows[i].result;
                Reviewed reviewed = reviewedByRow.get(i);
                logs.add(new Document_Check__c(
                    Packet__c = rows[i].packetId,
                    Action__c = 'Request approved',
                    Answers__c = c.answerCodes(),
                    Rules_Version__c = c.rulesVersion,
                    Review_Date__c = c.reviewDate,
                    Request_Key__c = updates[j].Approved_Request_Key__c,
                    Request_Text__c = reviewed.text,
                    Request_Version__c = reviewed.version,
                    Rewrite_Used__c = reviewed.version != 'template',
                    Locked_Content__c = reviewed.facts,
                    Note__c = 'Approved by a person. ' + DocumentDrafts.NOT_SENT
                ));
                loggedRows.add(i);
            }
            if (!logs.isEmpty()) {
                Database.insert(logs, true, AccessLevel.SYSTEM_MODE);
            }
        } catch (Exception e) {
            Database.rollback(sp);
            for (Integer i : updateRows) {
                fail(results[i], NOT_SAVED);
            }
            return;
        }
        for (Integer i : loggedRows) {
            Output out = results[i];
            out.ok = true;
            out.changed = true;
            out.status = 'Approved';
            out.message = 'Request approved and saved with a log entry. ' + DocumentDrafts.NOT_SENT;
        }
    }

    private static void fail(Output out, String message) {
        out.ok = false;
        out.changed = false;
        out.errorMessage = message;
        out.message = null;
    }
}
