/** A correction typed on a line of a reviewed packet ends that review in the same save. */
trigger ApplicationPacketLineChanged on Application_Packet_Line__c(after update) {
    PacketReviewEnds.linesChanged(Trigger.new, Trigger.oldMap);
}
