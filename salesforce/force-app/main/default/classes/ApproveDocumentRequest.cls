/**
 * Agent action: approve the drafted request for a household's papers.
 *
 * Checks the Approve_Document_Requests custom permission, then saves the
 * packet's request status and one Document_Check__c log entry, in user mode.
 * It sends nothing. Approving the same request again, or the same packet
 * twice in one call, changes nothing. One result per Id, same size and order.
 */
public with sharing class ApproveDocumentRequest {
    public static final String PERMISSION = 'Approve_Document_Requests';
    public static final String NO_PERMISSION = 'You don\'t have permission to approve document requests. Nothing was saved or sent.';
    public static final String NOTHING_TO_APPROVE = 'There is nothing to ask this household for, so there is no request to approve. Nothing was saved or sent.';

    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet whose drafted request to approve.' required=true)
        public String packetId;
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
        description='Approves the drafted request for papers for a household packet. Saves the status and a log entry. Sends nothing. Needs the Approve document requests permission.'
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

        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader());
        List<Household_Packet__c> updates = new List<Household_Packet__c>();
        List<Integer> updateRows = new List<Integer>();
        Map<Id, Integer> firstRow = new Map<Id, Integer>();
        Datetime now = System.now();

        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            Output out = results[i];
            if (row.error != null) {
                fail(out, row.error);
                continue;
            }
            out.householdRef = row.result.householdRef;
            if (row.repeat) {
                // Filled in after saving, from the first time this packet appeared.
                continue;
            }
            firstRow.put(row.packetId, i);
            if (row.result.stillNeeded.isEmpty()) {
                fail(out, NOTHING_TO_APPROVE);
                continue;
            }
            String key = DocumentDrafts.requestKey(row.result);
            if (row.packet.approvedRequestKey == key) {
                out.ok = true;
                out.changed = false;
                out.status = 'Approved';
                out.message = 'This request was already approved. Nothing changed. ' + DocumentDrafts.NOT_SENT;
                continue;
            }
            updates.add(new Household_Packet__c(Id = row.packetId, Request_Status__c = 'Approved', Approved_Request_Key__c = key, Request_Approved_At__c = now));
            updateRows.add(i);
        }

        if (!updates.isEmpty()) {
            saveApprovals(rows, results, updates, updateRows);
        }

        // A packet given twice in one call: the first decides, the rest change nothing.
        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            if (row.error != null || !row.repeat) {
                continue;
            }
            Output earlier = results[firstRow.get(row.packetId)];
            Output out = results[i];
            out.ok = earlier.ok;
            out.changed = false;
            out.status = earlier.status;
            out.errorMessage = earlier.errorMessage;
            out.message = earlier.ok == true ? 'Already handled earlier in this request. Nothing changed. ' + DocumentDrafts.NOT_SENT : null;
        }
        return results;
    }

    /** Saves status, then one log entry per saved packet. If the log can't be saved, nothing is kept. */
    private static void saveApprovals(List<DocumentService.Row> rows, List<Output> results, List<Household_Packet__c> updates, List<Integer> updateRows) {
        Savepoint sp = Database.setSavepoint();
        List<Document_Check__c> logs = new List<Document_Check__c>();
        List<Integer> loggedRows = new List<Integer>();
        try {
            List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.USER_MODE);
            for (Integer j = 0; j < saved.size(); j++) {
                Integer i = updateRows[j];
                if (!saved[j].isSuccess()) {
                    List<String> messages = new List<String>();
                    for (Database.Error e : saved[j].getErrors()) {
                        messages.add(e.getMessage());
                    }
                    fail(results[i], 'The approval could not be saved: ' + String.join(messages, ' ') + ' Nothing was sent.');
                    continue;
                }
                DocumentModel.HouseholdCheck c = rows[i].result;
                logs.add(new Document_Check__c(
                    Packet__c = rows[i].packetId,
                    Action__c = 'Request approved',
                    Answers__c = c.answerCodes(),
                    Rules_Version__c = c.rulesVersion,
                    Request_Key__c = updates[j].Approved_Request_Key__c,
                    Request_Text__c = DocumentDrafts.draftText(c),
                    Note__c = 'Approved by a person. ' + DocumentDrafts.NOT_SENT
                ));
                loggedRows.add(i);
            }
            if (!logs.isEmpty()) {
                Database.insert(logs, true, AccessLevel.USER_MODE);
            }
        } catch (Exception e) {
            Database.rollback(sp);
            for (Integer i : updateRows) {
                fail(results[i], 'The approval could not be saved, so nothing was kept: ' + e.getMessage() + ' Nothing was sent.');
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
