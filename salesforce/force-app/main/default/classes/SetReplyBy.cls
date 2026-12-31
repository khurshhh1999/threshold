/**
 * Agent action: save or clear the reply-by date a person typed for one packet.
 * It is a staff choice, not a program rule, so there is no default. The date
 * saved is the one ReplyByAsked reads in the person's own message. The date the
 * chat model passes is only compared with it: when they differ, nothing is saved.
 * A new date changes the request, so checked wording and an earlier approval no
 * longer stand and are cleared. Each change adds one log entry, which says when
 * it ended an approval. The approval keeps its own entry. Sends nothing.
 * One result per input, in the same size and order.
 */
public with sharing class SetReplyBy {
    public static final String NO_PERMISSION = 'Only a person with the approve document requests permission can set the reply-by date.';
    public static final String LOG_ACTION = 'Reply-by date changed';
    public static final String NOT_WHAT_WAS_TYPED = 'The date passed to this action is not the one in your message, so nothing was saved. Type the reply-by date again, on its own.';
    public static final String PAST = 'That date has already passed, so nothing was saved. Type a date that is today or later.';
    public static final String BEFORE_REVIEW = 'The reply-by date cannot be before the review date. Nothing was saved.';
    private static final String NOT_SAVED = 'The reply-by date could not be saved. Nothing was sent.';

    public class Input {
        @InvocableVariable(required=true label='Packet Id')
        public String packetId;
        @InvocableVariable(label='Reply by' description='The date in the person\'s message, as YYYY-MM-DD. Blank when they asked to clear it. Only compared with their message, never saved from here.')
        public String replyBy;
        @InvocableVariable(label='What the person typed' description='The person\'s own last message, passed by the agent script and never written by the model. The date is read from it.')
        public String personWords;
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
        description='Saves or clears the reply-by date an approver typed, read from their own message. Refuses a message with no clear date, a past date and a date before the review date. A new date clears checked rewrites and any earlier approval, and is logged.'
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
        Date today = DocumentPackets.todayInOrg();
        List<Change> changes = new List<Change>();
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
            ReplyByAsked.Answer asked = ReplyByAsked.read(requests[i].personWords, rows[i].result.householdRef);
            results[i].errorMessage = refusal(asked, requests[i].replyBy, today, rows[i].result.reviewDate);
            if (results[i].errorMessage != null) {
                continue;
            }
            if (asked.day == rows[i].packet.replyBy) {
                results[i].ok = true;
                results[i].message = describe(asked.day) + ' already. Nothing changed. ' + DocumentDrafts.NOT_SENT;
                continue;
            }
            changes.add(new Change(rows[i], asked.day, results[i]));
        }
        if (!changes.isEmpty()) {
            save(changes);
        }
        return results;
    }

    /** Why nothing is saved, or null. The model's date must be the typed one, and blank when the person asked to clear it. */
    private static String refusal(ReplyByAsked.Answer asked, String modelDate, Date today, Date reviewDate) {
        if (asked.refusal != null) {
            return asked.refusal;
        }
        String typed = asked.clear ? '' : DocumentDates.iso(asked.day);
        if (typed != (modelDate == null ? '' : modelDate.trim())) {
            return NOT_WHAT_WAS_TYPED;
        }
        if (asked.clear) {
            return null;
        }
        if (asked.day < today) {
            return PAST;
        }
        return asked.day < reviewDate ? BEFORE_REVIEW : null;
    }

    /** One date to save, its log entry and the result to fill in. */
    private class Change {
        public DocumentService.Row row;
        public Date day;
        public Output result;

        public Change(DocumentService.Row row, Date day, Output result) {
            this.row = row;
            this.day = day;
            this.result = result;
        }

        /** The approved or checked words named the old date, or none, so none of them can stand. */
        public Household_Packet__c packetUpdate() {
            return new Household_Packet__c(
                Id = row.packetId,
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

        public Document_Check__c logEntry() {
            Boolean wasApproved = row.packet.requestStatus == 'Approved';
            return new Document_Check__c(
                Packet__c = row.packetId,
                Action__c = LOG_ACTION,
                Answers__c = row.result.answerCodes(),
                Rules_Version__c = row.result.rulesVersion,
                Review_Date__c = row.result.reviewDate,
                Request_Key__c = wasApproved ? row.packet.approvedRequestKey : null,
                Note__c = 'Before: ' + describe(row.packet.replyBy) + '. Now: ' + describe(day) + '. Typed by a person. ' + (wasApproved ? 'This ended the approval the request had. ' : '') + DocumentDrafts.NOT_SENT
            );
        }
    }

    /**
     * Saves the dates, then one log entry for each packet saved. If the log
     * can't be saved, nothing is kept. Nobody is given edit on these fields or
     * create on the log, so this skips object and field access. It runs after
     * the permission check, and sharing still applies.
     */
    private static void save(List<Change> changes) {
        Savepoint sp = Database.setSavepoint();
        List<Change> savedChanges = new List<Change>();
        try {
            List<Household_Packet__c> packets = new List<Household_Packet__c>();
            for (Change change : changes) {
                packets.add(change.packetUpdate());
            }
            // One result comes back for each packet, in the same order.
            List<Database.SaveResult> saved = Database.update(packets, false, AccessLevel.SYSTEM_MODE);
            List<Document_Check__c> logs = new List<Document_Check__c>();
            for (Integer i = 0; i < changes.size(); i++) {
                if (saved[i].isSuccess()) {
                    logs.add(changes[i].logEntry());
                    savedChanges.add(changes[i]);
                } else {
                    changes[i].result.errorMessage = NOT_SAVED;
                }
            }
            if (!logs.isEmpty()) {
                Database.insert(logs, true, AccessLevel.SYSTEM_MODE);
            }
        } catch (Exception e) {
            Database.rollback(sp);
            for (Change change : changes) {
                change.result.errorMessage = NOT_SAVED;
            }
            return;
        }
        for (Change change : savedChanges) {
            change.result.ok = true;
            change.result.message = describe(change.day) + '. Any earlier draft or approval no longer stands. Make a new draft before approving. ' + DocumentDrafts.NOT_SENT;
        }
    }

    private static String describe(Date day) {
        return day == null ? 'No reply-by date set' : 'Reply by ' + DocumentDates.formatDate(day);
    }
}
