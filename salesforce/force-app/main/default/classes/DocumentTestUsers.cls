/**
 * Test helper: one made-up user with a chosen set of permission sets, and
 * record shares for that user. Setup records are created inside runAs, so
 * they don't mix with the household records in one save.
 */
@IsTest
public class DocumentTestUsers {
    public static final String STAFF = 'Document_Review_Staff';
    public static final String APPROVERS = 'Document_Review_Approvers';

    public static User create(List<String> permissionSets) {
        Profile standard = [SELECT Id FROM Profile WHERE Name = 'Standard User' WITH SYSTEM_MODE LIMIT 1];
        String unique = String.valueOf(Crypto.getRandomInteger()).replace('-', '') + String.valueOf(System.currentTimeMillis());
        User u = new User(
            ProfileId = standard.Id,
            LastName = 'Tester',
            FirstName = 'Sample',
            Alias = 'stest',
            Email = 'sample.tester@example.com',
            Username = 'sample.tester.' + unique + '@example.com',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US',
            LocaleSidKey = 'en_US',
            TimeZoneSidKey = 'America/New_York'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Database.insert(u, true, AccessLevel.SYSTEM_MODE);
            if (!permissionSets.isEmpty()) {
                List<PermissionSetAssignment> assignments = new List<PermissionSetAssignment>();
                for (PermissionSet ps : [SELECT Id FROM PermissionSet WHERE Name IN :permissionSets WITH SYSTEM_MODE]) {
                    assignments.add(new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id));
                }
                Assert.areEqual(permissionSets.size(), assignments.size(), 'every permission set is deployed');
                Database.insert(assignments, true, AccessLevel.SYSTEM_MODE);
            }
        }
        return u;
    }

    /** Shares packets with the user: Read or Edit. */
    public static void share(List<Id> packetIds, Id userId, String level) {
        List<Household_Packet__Share> shares = new List<Household_Packet__Share>();
        for (Id packetId : packetIds) {
            shares.add(new Household_Packet__Share(ParentId = packetId, UserOrGroupId = userId, AccessLevel = level));
        }
        Database.insert(shares, true, AccessLevel.SYSTEM_MODE);
    }
}
