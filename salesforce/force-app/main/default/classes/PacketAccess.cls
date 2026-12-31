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
        return canEdit(new Set<Id>{ packetId }).contains(packetId);
    }

    /**
     * The same question for many packets at once: the ones this person could
     * save a change to. Four queries at most, however many packets. Salesforce
     * answers the first query for at most 200 records, so that is the most to ask about.
     */
    public static Set<Id> canEdit(Set<Id> packetIds) {
        Set<Id> editable = new Set<Id>();
        if (packetIds.isEmpty()) {
            return editable;
        }
        // True for an admin who does have the edit permission.
        for (UserRecordAccess access : [SELECT RecordId, HasEditAccess FROM UserRecordAccess WHERE UserId = :UserInfo.getUserId() AND RecordId IN :packetIds]) {
            if (access.HasEditAccess) {
                editable.add(access.RecordId);
            }
        }
        // For the rest: the other people each packet is shared with, to compare roles below.
        Map<Id, Set<Id>> otherPeople = new Map<Id, Set<Id>>();
        Set<Id> everyone = new Set<Id>();
        // The owner has a row here too, with the level All.
        for (Household_Packet__Share share : [
            SELECT ParentId, UserOrGroupId
            FROM Household_Packet__Share
            WHERE ParentId IN :packetIds AND AccessLevel IN ('Edit', 'All')
            WITH SYSTEM_MODE
        ]) {
            if (editable.contains(share.ParentId)) {
                continue;
            }
            if (share.UserOrGroupId == UserInfo.getUserId()) {
                editable.add(share.ParentId);
            } else if (share.UserOrGroupId.getSObjectType() == Group.SObjectType) {
                // Groups can hold other groups. This does not work out who is in one: the save will tell.
                editable.add(share.ParentId);
            } else {
                if (!otherPeople.containsKey(share.ParentId)) {
                    otherPeople.put(share.ParentId, new Set<Id>());
                }
                otherPeople.get(share.ParentId).add(share.UserOrGroupId);
                everyone.add(share.UserOrGroupId);
            }
        }
        Set<Id> below = peopleBelowMe(everyone);
        for (Id packetId : otherPeople.keySet()) {
            if (editable.contains(packetId)) {
                continue;
            }
            for (Id person : otherPeople.get(packetId)) {
                if (below.contains(person)) {
                    editable.add(packetId);
                }
            }
        }
        return editable;
    }

    /** Of these people, the ones below this person in the role hierarchy. A person higher up can change what someone below them can. */
    private static Set<Id> peopleBelowMe(Set<Id> people) {
        Set<Id> below = new Set<Id>();
        Id myRole = UserInfo.getUserRoleId();
        if (myRole == null || people.isEmpty()) {
            return below;
        }
        List<User> found = [SELECT UserRoleId FROM User WHERE Id IN :people WITH SYSTEM_MODE];
        if (found.size() < people.size()) {
            // Someone here is hidden from this person, so their role can't be read. The save will tell.
            return people;
        }
        Map<Id, UserRole> roles = new Map<Id, UserRole>([SELECT Id, ParentRoleId FROM UserRole WITH SYSTEM_MODE LIMIT 10000]);
        for (User person : found) {
            Id role = roles.get(person.UserRoleId)?.ParentRoleId;
            while (role != null) {
                if (role == myRole) {
                    below.add(person.Id);
                    break;
                }
                role = roles.get(role)?.ParentRoleId;
            }
        }
        return below;
    }
}
