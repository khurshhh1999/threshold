/** A paper added, changed, deleted or restored ends the review of that household's packets in the same save. */
trigger HouseholdDocumentChanged on Household_Document__c(after insert, after update, after delete, after undelete) {
    PacketReviewEnds.papersChanged(Trigger.isDelete ? Trigger.old : Trigger.new);
}
