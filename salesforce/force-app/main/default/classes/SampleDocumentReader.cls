/**
 * The made-up-data reader: returns the stored readings saved on
 * Document_Value__c rows (Set_By__c = 'Reader') for the sample households.
 * A paper with two readings of one value that disagree gives no value for it,
 * marked as a conflict so a person looks. Queries run in user mode, so a user sees only papers they have access to.
 */
public with sharing class SampleDocumentReader implements DocumentReader {
    public Map<Id, List<DocumentModel.Paper>> readPapers(Set<Id> packetIds) {
        Map<Id, List<DocumentModel.Paper>> out = new Map<Id, List<DocumentModel.Paper>>();
        Map<Id, DocumentModel.Paper> byDocument = new Map<Id, DocumentModel.Paper>();
        if (packetIds == null || packetIds.isEmpty()) {
            return out;
        }
        for (Household_Document__c d : [
            SELECT Id, Packet__c, Paper_Key__c, Kind__c, Member_Key__c, Job_Key__c
            FROM Household_Document__c
            WHERE Packet__c IN :packetIds
            WITH USER_MODE
            ORDER BY Paper_Key__c
        ]) {
            DocumentModel.Paper p = new DocumentModel.Paper();
            p.recordId = d.Id;
            p.key = d.Paper_Key__c;
            p.kind = d.Kind__c;
            p.memberKey = d.Member_Key__c;
            p.jobKey = d.Job_Key__c;
            byDocument.put(d.Id, p);
            if (!out.containsKey(d.Packet__c)) {
                out.put(d.Packet__c, new List<DocumentModel.Paper>());
            }
            out.get(d.Packet__c).add(p);
        }
        for (Document_Value__c v : [
            SELECT Id, Document__c, Field__c, Text_Value__c, Evidence__c, Confidence__c, Issue__c
            FROM Document_Value__c
            WHERE Document__r.Packet__c IN :packetIds AND Set_By__c = 'Reader'
            WITH USER_MODE
            ORDER BY Document__c, Field__c
        ]) {
            DocumentModel.Paper p = byDocument.get(v.Document__c);
            if (p == null) {
                continue;
            }
            DocumentModel.ReadValue r = new DocumentModel.ReadValue();
            r.value = v.Text_Value__c;
            r.evidence = v.Evidence__c;
            r.confidence = v.Confidence__c;
            r.issue = v.Issue__c;
            DocumentModel.ReadValue earlier = p.fields.get(v.Field__c);
            p.fields.put(v.Field__c, earlier == null ? r : combined(earlier, r));
        }
        return out;
    }

    /**
     * Two readings of one value on one paper. The same reading twice counts
     * once, with the lower confidence. Readings that disagree give no value,
     * so the order of the rows never decides which one is used.
     */
    private static DocumentModel.ReadValue combined(DocumentModel.ReadValue a, DocumentModel.ReadValue b) {
        if (!a.conflict && same(a.value, b.value) && same(a.evidence, b.evidence) && same(a.issue, b.issue)) {
            return a.confidence == null || (b.confidence != null && a.confidence <= b.confidence) ? a : b;
        }
        DocumentModel.ReadValue clash = new DocumentModel.ReadValue();
        clash.conflict = true;
        return clash;
    }

    /** Exact, including upper and lower case. */
    private static Boolean same(String a, String b) {
        return a == null ? b == null : a.equals(b);
    }
}
