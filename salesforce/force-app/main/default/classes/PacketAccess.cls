/**
 * Answers one question before a model call is spent: could this person save
 * a change to this packet?
 *
 * Salesforce's own answer, UserRecordAccess, is no use for staff. It also
 * needs the edit permission on packets, which nobody is given on purpose. The
 * actions save without that permission, but sharing still applies. So this
 * reads who the packet is shared with.
 *
 * It reads only share rows, users and roles, never anything about a
 * household. When it can't tell, it answers yes: Salesforce still checks
 * sharing at the save.
 */
public with sharing class PacketAccess {
    public static Boolean canEdit(Id packetId) {
        // True for an admin who does have the edit permission.
        if ([SELECT RecordId, HasEditAccess FROM UserRecordAccess WHERE UserId = :UserInfo.getUserId() AND RecordId = :packetId].HasEditAccess) {
            return true;
        }
        Set<Id> otherPeople = new Set<Id>();
        // The owner has a row here too, with the level All.
        for (Household_Packet__Share share : [
            SELECT UserOrGroupId
            FROM Household_Packet__Share
            WHERE ParentId = :packetId AND AccessLevel IN ('Edit', 'All')
            WITH SYSTEM_MODE
        ]) {
            if (share.UserOrGroupId == UserInfo.getUserId()) {
                return true;
            }
            if (share.UserOrGroupId.getSObjectType() == Group.SObjectType) {
                // Groups can hold other groups. This does not work out who is in one: the save will tell.
                return true;
            }
            otherPeople.add(share.UserOrGroupId);
        }
        return isAboveOneOf(otherPeople);
    }

    /** A person higher in the role hierarchy can change what someone below them can. */
    private static Boolean isAboveOneOf(Set<Id> people) {
        Id myRole = UserInfo.getUserRoleId();
        if (myRole == null || people.isEmpty()) {
            return false;
        }
        List<User> found = [SELECT UserRoleId FROM User WHERE Id IN :people WITH SYSTEM_MODE];
        if (found.size() < people.size()) {
            // Someone here is hidden from this person, so their role can't be read.
            return true;
        }
        Map<Id, UserRole> roles = new Map<Id, UserRole>([SELECT Id, ParentRoleId FROM UserRole WITH SYSTEM_MODE LIMIT 10000]);
        for (User person : found) {
            Id role = roles.get(person.UserRoleId)?.ParentRoleId;
            while (role != null) {
                if (role == myRole) {
                    return true;
                }
                role = roles.get(role)?.ParentRoleId;
            }
        }
        return false;
    }
}
