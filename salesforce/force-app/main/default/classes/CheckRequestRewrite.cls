/**
 * Checks written text against today's facts and saves it only when it passes.
 * Called by GenerateRequestRewrite after every model call has finished. It is
 * not an agent action, so an agent can't hand in wording of its own.
 * One result per input, in the same size and order. Never approves or sends.
 */
public with sharing class CheckRequestRewrite {
    public static final String PERMISSION = 'Prepare_Document_Rewrites';

    public class Input {
        public String packetId;
        /** plain, spanish or short. */
        public String version;
        /** Untrusted text from the prompt template, with its item markers. */
        public String rewrittenText;
    }

    public class Output {
        public Boolean ok = false;
        public String errorMessage;
        public String reviewText;
        public String requestKey = '';
        public String approvalLine = '';
    }

    public static List<Output> check(List<Input> requests) {
        List<Output> results = new List<Output>();
        List<String> ids = new List<String>();
        for (Input request : requests) {
            ids.add(request == null ? null : request.packetId);
            results.add(new Output());
        }
        if (!FeatureManagement.checkPermission(PERMISSION)) {
            for (Output result : results) {
                result.errorMessage = 'You do not have permission to save a checked rewrite. Nothing was saved.';
            }
            return results;
        }

        // Holds the packets, then reads them again: the facts may have changed while the text was being written.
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
                results[i].errorMessage = 'This packet occurs more than once. Check one version per packet in a call.';
                continue;
            }
            Household_Packet__c passed = checkedPacket(rows[i], requests[i], results[i]);
            if (passed != null) {
                updates.add(passed);
                updateRows.add(i);
            }
        }
        if (!updates.isEmpty()) {
            save(rows, results, updates, updateRows);
        }
        return results;
    }

    /** The packet fields to save, or null with the reason on the result. */
    private static Household_Packet__c checkedPacket(DocumentService.Row row, Input request, Output result) {
        try {
            if (!DocumentRewrites.WRITTEN_VERSIONS.contains(request.version)) {
                throw new DocumentRewrites.RewriteException('Use Draft Document Request for the template.');
            }
            DocumentRewrites.Content content = DocumentRewrites.locked(row.result, request.version);
            result.errorMessage = DocumentRewrites.validate(content, request.rewrittenText);
            if (result.errorMessage != null) {
                return null;
            }
            String cleanText = DocumentRewrites.clean(request.rewrittenText);
            return new Household_Packet__c(
                Id = row.packetId,
                Checked_Version__c = content.version,
                Checked_Rewrite__c = cleanText,
                Checked_Locks__c = DocumentRewrites.stored(content, request.rewrittenText),
                Checked_Key__c = DocumentRewrites.key(row.packetId, row.result, content, cleanText)
            );
        } catch (DocumentRewrites.RewriteException e) {
            result.errorMessage = e.getMessage();
            return null;
        }
    }

    /**
     * Nobody is given edit on these fields, so this save skips field access.
     * It runs after the permission check, and sharing still applies.
     */
    private static void save(List<DocumentService.Row> rows, List<Output> results, List<Household_Packet__c> updates, List<Integer> updateRows) {
        List<Database.SaveResult> saved = Database.update(updates, false, AccessLevel.SYSTEM_MODE);
        for (Integer j = 0; j < saved.size(); j++) {
            Integer i = updateRows[j];
            if (!saved[j].isSuccess()) {
                results[i].errorMessage = 'The checked rewrite could not be saved. Nothing can be approved from this check.';
                continue;
            }
            DocumentModel.HouseholdCheck check = rows[i].result;
            results[i].ok = true;
            results[i].requestKey = updates[j].Checked_Key__c;
            results[i].approvalLine = DocumentDrafts.approvalLine(check.householdRef, results[i].requestKey);
            results[i].reviewText = DocumentRewrites.review(check, updates[j].Checked_Version__c, updates[j].Checked_Rewrite__c, results[i].requestKey);
        }
    }
}
