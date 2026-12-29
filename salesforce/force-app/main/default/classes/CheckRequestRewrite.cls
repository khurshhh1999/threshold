/** Checks model-written text as data and saves only a complete, accepted version. */
public with sharing class CheckRequestRewrite {
    public class Input {
        @InvocableVariable(required=true label='Packet Id') public String packetId;
        @InvocableVariable(required=true label='Version' description='plain, spanish or short') public String version;
        @InvocableVariable(required=true label='Rewritten text' description='Untrusted marked text from the prompt template. At most 4000 characters.') public String rewrittenText;
    }
    public class Output {
        @InvocableVariable public Boolean ok;
        @InvocableVariable public String errorMessage;
        @InvocableVariable public String reviewText;
        @InvocableVariable public String requestKey;
        @InvocableVariable public String approvalLine;
    }
    @InvocableMethod(label='Check Request Rewrite' description='Checks every locked fact and refuses any other text. Saves the checked version, never approval. Sends nothing.' category='Threshold Documents')
    public static List<Output> check(List<Input> requests) {
        List<Output> out = new List<Output>();
        List<String> ids = new List<String>();
        for (Input r : requests) {
            ids.add(r == null ? null : r.packetId);
            Output o = new Output();
            o.ok = false;
            o.requestKey = '';
            o.approvalLine = '';
            out.add(o);
        }
        if (!FeatureManagement.checkPermission('Prepare_Document_Rewrites')) {
            for (Output o : out) {
                o.errorMessage = 'You do not have permission to save a checked rewrite. Nothing was saved.';
            }
            return out;
        }
        List<DocumentService.Row> rows = DocumentService.checkRows(ids, new SampleDocumentReader(), true);
        List<Household_Packet__c> updates = new List<Household_Packet__c>();
        List<Integer> positions = new List<Integer>();
        Set<Id> seen = new Set<Id>();
        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            Output o = out[i];
            if (row.error != null) {
                o.errorMessage = row.error;
                continue;
            }
            if (seen.contains(row.packetId)) {
                o.errorMessage = 'This packet occurs more than once. Check one version per packet in a call.';
                continue;
            }
            seen.add(row.packetId);
            try {
                if (requests[i].version == 'template') {
                    throw new DocumentRewrites.RewriteException('Use Draft Document Request for the template.');
                }
                DocumentRewrites.Content c = DocumentRewrites.locked(row.result, requests[i].version);
                o.errorMessage = DocumentRewrites.validate(c, requests[i].rewrittenText);
                if (o.errorMessage != null) {
                    continue;
                }
                String cleanText = DocumentRewrites.clean(requests[i].rewrittenText);
                String snapshot = DocumentRewrites.stored(c, requests[i].rewrittenText);
                String key = DocumentRewrites.key(row.packetId, row.result, c, cleanText);
                updates.add(new Household_Packet__c(Id=row.packetId, Checked_Rewrite__c=cleanText, Checked_Locks__c=snapshot, Checked_Version__c=c.version, Checked_Key__c=key));
                positions.add(i);
            } catch (DocumentRewrites.RewriteException e) {
                o.errorMessage = e.getMessage();
            }
        }
        if (!updates.isEmpty()) {
            List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.SYSTEM_MODE);
            for (Integer j = 0; j < saved.size(); j++) {
                Integer i = positions[j];
                Output o = out[i];
                if (!saved[j].isSuccess()) {
                    o.errorMessage = 'The checked rewrite could not be saved. Nothing can be approved from this check.';
                    continue;
                }
                o.ok = true;
                o.requestKey = updates[j].Checked_Key__c;
                o.approvalLine = DocumentDrafts.approvalLine(rows[i].result.householdRef, o.requestKey);
                o.reviewText = DocumentRewrites.review(rows[i].result, updates[j].Checked_Version__c, updates[j].Checked_Rewrite__c, o.requestKey);
            }
        }
        return out;
    }
}
