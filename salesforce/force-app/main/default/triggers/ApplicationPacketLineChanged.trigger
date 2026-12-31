/** A line of a reviewed packet that is corrected, edited by hand, added, deleted or restored ends that review in the same save. */
trigger ApplicationPacketLineChanged on Application_Packet_Line__c(after insert, after update, after delete, after undelete) {
    PacketReviewEnds.linesChanged(Trigger.isDelete ? Trigger.old : Trigger.new, Trigger.isUpdate ? Trigger.oldMap : null);
}
