/** A value read from a paper, added, changed, deleted or restored, ends the review of that household's packets in the same save. */
trigger DocumentValueChanged on Document_Value__c(after insert, after update, after delete, after undelete) {
    PacketReviewEnds.valuesChanged(Trigger.isDelete ? Trigger.old : Trigger.new);
}
