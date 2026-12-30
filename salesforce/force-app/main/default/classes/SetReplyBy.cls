/**
 * Agent action: save or clear the reply-by date a person chose for one packet.
 * It is a staff choice, not a program rule, so there is no default. A new date
 * changes the request, so checked wording and an earlier approval no longer
 * stand and are cleared. The approval log keeps its entry. Sends nothing.
 * One result per input, in the same size and order.
 */
public with sharing class SetReplyBy {
    public static final String NO_PERMISSION = 'Only a person with the approve document requests permission can set the reply-by date.';
    private static final String BAD_DATE = 'Give a valid date as YYYY-MM-DD, or leave it blank to clear it.';

    public class Input {
        @InvocableVariable(required=true label='Packet Id')
        public String packetId;
        @InvocableVariable(label='Reply by' description='A date chosen by the person, YYYY-MM-DD. Blank clears it. Never invent a date.')
        public String replyBy;
    }

    public class Output {
        @InvocableVariable
        public Boolean ok = false;
        @InvocableVariable
        public String errorMessage;
        @InvocableVariable
        public String message;
    }

    @InvocableMethod(
        label='Set Reply By'
        description='Saves or clears the date an approver chose. No default. Refuses dates before the review date. A new date clears checked rewrites and any earlier approval.'
        category='Threshold Documents'
    )
    public static List<Output> setDate(List<Input> requests) {
        List<Output> results = new List<Output>();
        List<String> ids = new List<String>();
        for (Input request : requests) {
            ids.add(request == null ? null : request.packetId);
            results.add(new Output());
        }
        if (!FeatureManagement.checkPermission(ApproveDocumentRequest.PERMISSION)) {
            for (Output result : results) {
                result.errorMessage = NO_PERMISSION;
            }
            return results;
        }

        List<DocumentService.Row> rows = DocumentService.checkRows(ids, new SampleDocumentReader(), true);
        List<Household_Packet__c> updates = new List<Household_Packet__c>();
        List<Integer> updateRows = new List<Integer>();
        Set<Id> seen = new Set<Id>();
        for (Integer i = 0; i < rows.size(); i++) {
            if (rows[i].error != null) {
                results[i].errorMessage = rows[i].error;
                continue;
            }
            if (!seen.add(rows[i].packetId)) {
                results[i].errorMessage = 'Set one reply-by date per packet in a call.';
                continue;
            }
            // Null when the text is blank, or is not a real calendar date.
            Date day = DocumentDates.parseIso(requests[i].replyBy);
            if (day == null && String.isNotBlank(requests[i].replyBy)) {
                results[i].errorMessage = BAD_DATE;
                continue;
            }
            if (day != null && day < rows[i].result.reviewDate) {
                results[i].errorMessage = 'The reply-by date cannot be before the review date.';
                continue;
            }
            if (day == rows[i].packet.replyBy) {
                results[i].ok = true;
                results[i].message = describe(day) + ' already. Nothing changed. ' + DocumentDrafts.NOT_SENT;
                continue;
            }
            updates.add(withNewDate(rows[i].packetId, day));
            updateRows.add(i);
        }
        if (!updates.isEmpty()) {
            save(results, updates, updateRows);
        }
        return results;
    }

    /** The approved or checked words named the old date, or none, so none of them can stand. */
    private static Household_Packet__c withNewDate(Id packetId, Date day) {
        return new Household_Packet__c(
            Id = packetId,
            Reply_By__c = day,
            Checked_Rewrite__c = null,
            Checked_Key__c = null,
            Checked_Locks__c = null,
            Checked_Version__c = null,
            Request_Status__c = 'Not approved',
            Approved_Request_Key__c = null,
            Approved_Text_Key__c = null,
            Request_Approved_At__c = null
        );
    }

    /** Nobody is given edit on these fields, so this save skips field access. Sharing still applies. */
    private static void save(List<Output> results, List<Household_Packet__c> updates, List<Integer> updateRows) {
        List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.SYSTEM_MODE);
        for (Integer j = 0; j < saved.size(); j++) {
            Output result = results[updateRows[j]];
            result.ok = saved[j].isSuccess();
            if (result.ok) {
                result.message = describe(updates[j].Reply_By__c) + '. Any earlier draft or approval no longer stands. Make a new draft before approving. ' + DocumentDrafts.NOT_SENT;
            } else {
                result.errorMessage = 'The reply-by date could not be saved. Nothing was sent.';
            }
        }
    }

    private static String describe(Date day) {
        return day == null ? 'No reply-by date set' : 'Reply by ' + DocumentDates.formatDate(day);
    }
}
