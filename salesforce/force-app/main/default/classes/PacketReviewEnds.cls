/**
 * Ends the review of an application packet as soon as something it was built from changes.
 *
 * A packet marked Reviewed says a person read exactly what was saved. When a paper,
 * a value read from a paper, the household's own record or a correction changes,
 * that is no longer certain, so every Reviewed packet of that household becomes
 * Out of date in the same save. A list view or report on Status then never shows
 * Reviewed for a packet whose inputs have changed since.
 *
 * It does not work out whether the packet's lines would really differ. That needs
 * the checker, which runs when the packet is next prepared, shown or reviewed.
 * So a change that turns out not to matter still ends the review, and a reviewer
 * types the review line again.
 *
 * Called only from the four triggers. The person saving the change may have no
 * right to edit a packet's status, so the query and the save run in system mode,
 * and the only thing ever written is Reviewed becoming Out of date.
 *
 * What it costs: for each 200 records saved, at most one query, and one save
 * only when a Reviewed packet is found. A household record or a packet line that
 * changes in a field no packet reads costs no query at all.
 *
 * It never stops the save that fired it. If a packet's status can't be saved,
 * for example because someone is marking it reviewed at that moment, the paper
 * or value is saved anyway and the review ends when the packet is next opened.
 */
public with sharing class PacketReviewEnds {
    /** The fields of a household record that a packet reads. Other fields, such as the reply-by date, are left alone. */
    private static final List<String> HOUSEHOLD_FIELDS = new List<String>{ 'Household_Ref__c', 'Member_1_Name__c', 'Member_2_Name__c', 'Record_Address__c', 'Review_Date__c' };

    /** A household record changed: only a change to a field a packet reads counts. */
    public static void householdsChanged(List<Household_Packet__c> changed, Map<Id, Household_Packet__c> before) {
        Set<Id> householdIds = new Set<Id>();
        for (Household_Packet__c now : changed) {
            Household_Packet__c old = before.get(now.Id);
            for (String field : HOUSEHOLD_FIELDS) {
                if (now.get(field) != old.get(field)) {
                    householdIds.add(now.Id);
                }
            }
        }
        endForHouseholds(householdIds);
    }

    /** Papers were added, changed, deleted or restored. */
    public static void papersChanged(List<Household_Document__c> papers) {
        Set<Id> householdIds = new Set<Id>();
        for (Household_Document__c paper : papers) {
            householdIds.add(paper.Packet__c);
        }
        endForHouseholds(householdIds);
    }

    /** Values read from papers were added, changed, deleted or restored. */
    public static void valuesChanged(List<Document_Value__c> values) {
        Set<Id> paperIds = new Set<Id>();
        for (Document_Value__c value : values) {
            paperIds.add(value.Document__c);
        }
        paperIds.remove(null);
        if (paperIds.isEmpty()) {
            return;
        }
        // One query finds the Reviewed packets of the households those papers belong to.
        markOutOfDate([
            SELECT Id
            FROM Application_Packet__c
            WHERE Status__c = :ApplicationPackets.REVIEWED AND Household_Packet__c IN (SELECT Packet__c FROM Household_Document__c WHERE Id IN :paperIds)
            WITH SYSTEM_MODE
        ]);
    }

    /** Packet lines were edited: only a changed correction counts. */
    public static void linesChanged(List<Application_Packet_Line__c> changed, Map<Id, Application_Packet_Line__c> before) {
        Set<Id> packetIds = new Set<Id>();
        for (Application_Packet_Line__c now : changed) {
            Application_Packet_Line__c old = before.get(now.Id);
            if (now.Corrected_Value__c != old.Corrected_Value__c || now.Correction_Note__c != old.Correction_Note__c) {
                packetIds.add(now.Application_Packet__c);
            }
        }
        if (packetIds.isEmpty()) {
            return;
        }
        markOutOfDate([SELECT Id FROM Application_Packet__c WHERE Id IN :packetIds AND Status__c = :ApplicationPackets.REVIEWED WITH SYSTEM_MODE]);
    }

    private static void endForHouseholds(Set<Id> householdIds) {
        householdIds.remove(null);
        if (householdIds.isEmpty()) {
            return;
        }
        markOutOfDate([SELECT Id FROM Application_Packet__c WHERE Household_Packet__c IN :householdIds AND Status__c = :ApplicationPackets.REVIEWED WITH SYSTEM_MODE]);
    }

    /**
     * One save for all of them, and only the status is in it. The lines and the record of who reviewed, and when, are kept as they were.
     * A packet that can't be saved is skipped and does not stop the others or the save that fired the trigger.
     */
    private static void markOutOfDate(List<Application_Packet__c> reviewed) {
        if (reviewed.isEmpty()) {
            return;
        }
        for (Application_Packet__c packet : reviewed) {
            packet.Status__c = ApplicationPackets.OUT_OF_DATE;
        }
        Database.update(reviewed, false, AccessLevel.SYSTEM_MODE);
    }
}
