/** Only an approver can set or clear the household's reply-by date. */
public with sharing class SetReplyBy {
    public class Input {
        @InvocableVariable(required=true label='Packet Id') public String packetId;
        @InvocableVariable(label='Reply by' description='A date chosen by the person, YYYY-MM-DD. Blank clears it. Never invent a date.') public String replyBy;
    }
    public class Output {
        @InvocableVariable public Boolean ok;
        @InvocableVariable public String errorMessage;
        @InvocableVariable public String message;
    }
    @InvocableMethod(label='Set Reply By' description='Saves or clears the date an approver chose. No default. Refuses dates before the review date. Invalidates checked rewrites.' category='Threshold Documents')
    public static List<Output> setDate(List<Input> requests) {
        List<Output> out = new List<Output>(); List<String> ids = new List<String>();
        for (Input r : requests) { ids.add(r == null ? null : r.packetId); Output o = new Output(); o.ok = false; out.add(o); }
        if (!FeatureManagement.checkPermission(ApproveDocumentRequest.PERMISSION)) {
            for (Output o : out) o.errorMessage = 'Only a person with the approve document requests permission can set the reply-by date.';
            return out;
        }
        List<DocumentService.Row> rows = DocumentService.checkRows(ids, new SampleDocumentReader(), true);
        List<Household_Packet__c> updates = new List<Household_Packet__c>(); List<Integer> positions = new List<Integer>(); Set<Id> seen = new Set<Id>();
        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i]; Output o = out[i];
            if (row.error != null) { o.errorMessage = row.error; continue; }
            if (seen.contains(row.packetId)) { o.errorMessage = 'Set one reply-by date per packet in a call.'; continue; }
            seen.add(row.packetId);
            Date day;
            try {
                if (String.isNotBlank(requests[i].replyBy)) {
                    if (!Pattern.matches('\\d{4}-\\d{2}-\\d{2}', requests[i].replyBy)) throw new DocumentRewrites.RewriteException('Use YYYY-MM-DD.');
                    day = Date.valueOf(requests[i].replyBy);
                }
            } catch (Exception e) { o.errorMessage = 'Give a valid date as YYYY-MM-DD, or leave it blank to clear it.'; continue; }
            if (day != null && day < row.result.reviewDate) { o.errorMessage = 'The reply-by date cannot be before the review date.'; continue; }
            updates.add(new Household_Packet__c(Id=row.packetId, Reply_By__c=day, Checked_Rewrite__c=null, Checked_Key__c=null, Checked_Locks__c=null, Checked_Version__c=null)); positions.add(i);
        }
        if (!updates.isEmpty()) {
            List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.SYSTEM_MODE);
            for (Integer j = 0; j < saved.size(); j++) {
                Output o = out[positions[j]]; o.ok = saved[j].isSuccess();
                if (!o.ok) o.errorMessage = 'The reply-by date could not be saved. Nothing was sent.';
                else o.message = (updates[j].Reply_By__c == null ? 'no reply-by date set' : 'Reply by ' + DocumentDates.formatDate(updates[j].Reply_By__c)) + '. Make a new draft before approving. Nothing was sent.';
            }
        }
        return out;
    }
}
