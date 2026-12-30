/**
 * Loads household packets the running user can see, with their papers (from
 * a DocumentReader) and the caseworker actions layered on top. Three or four
 * queries for any number of packets, all in user mode, and one more when a
 * packet has no review date.
 */
public with sharing class DocumentPackets {
    public static Map<Id, DocumentModel.Packet> load(Set<Id> packetIds, DocumentReader reader) {
        Map<Id, DocumentModel.Packet> out = new Map<Id, DocumentModel.Packet>();
        if (packetIds == null || packetIds.isEmpty()) {
            return out;
        }
        Boolean undated = false;
        for (Household_Packet__c row : [
            SELECT Id, Household_Ref__c, Member_1_Name__c, Member_2_Name__c, Record_Address__c, Request_Status__c, Approved_Request_Key__c, Review_Date__c, Reply_By__c, Checked_Rewrite__c, Checked_Locks__c, Checked_Version__c, Checked_Key__c, Approved_Text_Key__c
            FROM Household_Packet__c
            WHERE Id IN :packetIds
            WITH USER_MODE
        ]) {
            DocumentModel.Packet p = new DocumentModel.Packet();
            p.recordId = row.Id;
            p.householdRef = row.Household_Ref__c;
            p.recordAddress = row.Record_Address__c;
            p.requestStatus = row.Request_Status__c;
            p.approvedRequestKey = row.Approved_Request_Key__c;
            p.reviewDate = row.Review_Date__c;
            p.replyBy = row.Reply_By__c;
            p.checkedRewrite = row.Checked_Rewrite__c;
            p.checkedLocks = row.Checked_Locks__c;
            p.checkedVersion = row.Checked_Version__c;
            p.checkedKey = row.Checked_Key__c;
            p.approvedTextKey = row.Approved_Text_Key__c;
            p.reviewDateOnRecord = row.Review_Date__c != null;
            undated = undated || row.Review_Date__c == null;
            if (String.isNotBlank(row.Member_1_Name__c)) {
                p.members.add(new DocumentModel.Member('m1', row.Member_1_Name__c));
            }
            if (String.isNotBlank(row.Member_2_Name__c)) {
                p.members.add(new DocumentModel.Member('m2', row.Member_2_Name__c));
            }
            out.put(row.Id, p);
        }
        if (out.isEmpty()) {
            return out;
        }
        if (undated) {
            Date today = todayInOrg();
            for (DocumentModel.Packet p : out.values()) {
                p.reviewDate = p.reviewDateOnRecord ? p.reviewDate : today;
            }
        }
        Map<Id, List<DocumentModel.Paper>> papers = reader.readPapers(out.keySet());
        for (Id packetId : papers.keySet()) {
            if (out.containsKey(packetId)) {
                out.get(packetId).papers.addAll(papers.get(packetId));
            }
        }
        Set<Id> found = out.keySet();
        for (Document_Value__c v : [
            SELECT Id, Field__c, Text_Value__c, Action__c, Reason__c, Document__r.Packet__c, Document__r.Paper_Key__c, Document__r.Member_Key__c, Document__r.Job_Key__c
            FROM Document_Value__c
            WHERE Document__r.Packet__c IN :found AND Set_By__c = 'Caseworker'
            WITH USER_MODE
            ORDER BY CreatedDate, Id
        ]) {
            DocumentModel.PersonAction a = new DocumentModel.PersonAction();
            a.kind = v.Action__c;
            a.paperKey = v.Document__r.Paper_Key__c;
            a.memberKey = v.Document__r.Member_Key__c;
            a.jobKey = v.Document__r.Job_Key__c;
            a.field = v.Field__c;
            a.value = v.Text_Value__c;
            a.reason = v.Reason__c;
            out.get(v.Document__r.Packet__c).actions.add(a);
        }
        return out;
    }

    /**
     * Today where the organisation is. Date.today() would give the signed-in
     * person's day, so two people in different time zones could get different
     * answers for one household at the same moment.
     */
    public static Date todayInOrg() {
        return dayIn(System.now(), [SELECT TimeZoneSidKey FROM Organization WITH USER_MODE LIMIT 1].TimeZoneSidKey);
    }

    /** The calendar day a moment falls on in a time zone. */
    @TestVisible
    private static Date dayIn(Datetime moment, String timeZoneId) {
        return DocumentDates.parseIso(moment.format('yyyy-MM-dd', timeZoneId));
    }
}
