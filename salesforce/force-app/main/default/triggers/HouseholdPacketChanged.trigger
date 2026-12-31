/** A changed name, address, reference or review date on a household ends the review of its packets in the same save. */
trigger HouseholdPacketChanged on Household_Packet__c(after update) {
    PacketReviewEnds.householdsChanged(Trigger.new, Trigger.oldMap);
}
