/**
 * The three agent actions against records, run as made-up users with and
 * without the permission sets. The sample households are saved once in
 * test setup; expected answers are read from the static resource and are
 * only compared, never used as results.
 */
@IsTest
private class DocumentActionsTest {
    @TestSetup
    static void setup() {
        DocumentSampleLoader.loadMainHouseholds();
    }

    private static Map<String, Id> packetIds() {
        Map<String, Id> out = new Map<String, Id>();
        for (Household_Packet__c p : [SELECT Id, Household_Ref__c FROM Household_Packet__c WITH SYSTEM_MODE]) {
            out.put(p.Household_Ref__c.removeStart('HH-'), p.Id);
        }
        return out;
    }

    private static List<CheckHouseholdDocuments.Input> checkRequests(List<String> rawIds) {
        List<CheckHouseholdDocuments.Input> out = new List<CheckHouseholdDocuments.Input>();
        for (String raw : rawIds) {
            CheckHouseholdDocuments.Input r = new CheckHouseholdDocuments.Input();
            r.packetId = raw;
            out.add(r);
        }
        return out;
    }

    private static List<DraftDocumentRequest.Input> draftRequests(List<String> rawIds) {
        List<DraftDocumentRequest.Input> out = new List<DraftDocumentRequest.Input>();
        for (String raw : rawIds) {
            DraftDocumentRequest.Input r = new DraftDocumentRequest.Input();
            r.packetId = raw;
            out.add(r);
        }
        return out;
    }

    private static List<ApproveDocumentRequest.Input> approveRequests(List<String> rawIds) {
        List<ApproveDocumentRequest.Input> out = new List<ApproveDocumentRequest.Input>();
        for (String raw : rawIds) {
            ApproveDocumentRequest.Input r = new ApproveDocumentRequest.Input();
            r.packetId = raw;
            out.add(r);
        }
        return out;
    }

    private static Map<String, Object> expected(String ref, Boolean after) {
        Map<String, Object> h = DocumentSampleLoader.sample(ref);
        return (Map<String, Object>) (after ? ((Map<String, Object>) h.get('after')).get('expected') : h.get('expected'));
    }

    private static Integer logCount() {
        return [SELECT COUNT() FROM Document_Check__c WITH SYSTEM_MODE];
    }

    @IsTest
    static void staffCheckTheEightHouseholds() {
        Map<String, Id> ids = packetIds();
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(ids.values(), staff.Id, 'Read');
        List<String> refs = DocumentSampleLoader.refs();
        List<String> raw = new List<String>();
        for (String ref : refs) {
            raw.add(ids.get(ref));
        }
        List<CheckHouseholdDocuments.Output> results;
        Test.startTest();
        System.runAs(staff) {
            results = CheckHouseholdDocuments.check(checkRequests(raw));
        }
        Test.stopTest();
        Assert.areEqual(refs.size(), results.size());
        for (Integer i = 0; i < refs.size(); i++) {
            Map<String, Object> e = expected(refs[i], false);
            Assert.isTrue(results[i].ok, refs[i] + ': ' + results[i].errorMessage);
            Assert.areEqual('HH-' + refs[i], results[i].householdRef);
            Assert.areEqual((String) e.get('answers'), results[i].answerCodes, refs[i] + ': answers');
            Assert.areEqual((String) e.get('queue'), results[i].queueStatus, refs[i] + ': queue');
            Assert.isTrue(results[i].summary.contains('not eligibility decisions'), refs[i] + ': summary says it is not an eligibility decision');
        }
    }

    @IsTest
    static void afterActionsSavedAsRecords() {
        Map<String, Id> ids = packetIds();
        List<String> refs = new List<String>{ '0073', '0069', '0219' };
        for (String ref : refs) {
            DocumentSampleLoader.applyAfterActions(ref, ids.get(ref));
        }
        List<String> raw = new List<String>();
        List<Id> shared = new List<Id>();
        for (String ref : refs) {
            raw.add(ids.get(ref));
            shared.add(ids.get(ref));
        }
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(shared, staff.Id, 'Read');
        List<CheckHouseholdDocuments.Output> results;
        Test.startTest();
        System.runAs(staff) {
            results = CheckHouseholdDocuments.check(checkRequests(raw));
        }
        Test.stopTest();
        for (Integer i = 0; i < refs.size(); i++) {
            Map<String, Object> e = expected(refs[i], true);
            Assert.isTrue(results[i].ok, refs[i] + ': ' + results[i].errorMessage);
            Assert.areEqual((String) e.get('answers'), results[i].answerCodes, refs[i] + ' after actions: answers');
            Assert.areEqual((String) e.get('queue'), results[i].queueStatus, refs[i] + ' after actions: queue');
        }
    }

    @IsTest
    static void mixedInputKeepsOrderWithAnErrorInPlace() {
        Map<String, Id> ids = packetIds();
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        // 0081 is deliberately not shared with this user.
        DocumentTestUsers.share(new List<Id>{ ids.get('0027'), ids.get('0058'), ids.get('0167') }, staff.Id, 'Read');
        Household_Packet__c gone = new Household_Packet__c(Name = 'HH-9999', Household_Ref__c = 'HH-9999');
        Database.insert(gone, true, AccessLevel.SYSTEM_MODE);
        Database.delete(gone, true, AccessLevel.SYSTEM_MODE);

        List<String> raw = new List<String>{
            ids.get('0058'),
            '',
            'not an id',
            UserInfo.getUserId(),
            gone.Id,
            ids.get('0081'),
            ids.get('0027'),
            ids.get('0058'),
            null,
            ids.get('0167')
        };
        List<CheckHouseholdDocuments.Output> results;
        System.runAs(staff) {
            results = CheckHouseholdDocuments.check(checkRequests(raw));
        }
        Assert.areEqual(raw.size(), results.size());
        Assert.areEqual('HH-0058', results[0].householdRef);
        Assert.areEqual(DocumentService.NO_ID, results[1].errorMessage);
        Assert.areEqual(DocumentService.BAD_ID, results[2].errorMessage);
        Assert.areEqual(DocumentService.WRONG_TYPE, results[3].errorMessage);
        Assert.areEqual(DocumentService.NOT_FOUND, results[4].errorMessage);
        Assert.areEqual(DocumentService.NOT_FOUND, results[5].errorMessage);
        Assert.areEqual('HH-0027', results[6].householdRef);
        Assert.areEqual('HH-0058', results[7].householdRef);
        Assert.areEqual(results[0].answerCodes, results[7].answerCodes);
        Assert.areEqual(DocumentService.NO_ID, results[8].errorMessage);
        Assert.areEqual('HH-0167', results[9].householdRef);
        for (Integer i : new List<Integer>{ 0, 6, 7, 9 }) {
            Assert.isTrue(results[i].ok, 'row ' + i);
        }
        for (Integer i : new List<Integer>{ 1, 2, 3, 4, 5, 8 }) {
            Assert.isFalse(results[i].ok, 'row ' + i);
        }
    }

    @IsTest
    static void userWithoutPermissionSetsSeesNothing() {
        Map<String, Id> ids = packetIds();
        // No share either: a user without object access can't be given a record share.
        User nobody = DocumentTestUsers.create(new List<String>());
        List<CheckHouseholdDocuments.Output> checked;
        List<ApproveDocumentRequest.Output> approved;
        System.runAs(nobody) {
            checked = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
            approved = ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.isFalse(checked[0].ok);
        Assert.isNotNull(checked[0].errorMessage);
        Assert.isNull(checked[0].answerCodes, 'no answers leak without access');
        Assert.isFalse(approved[0].ok);
        Assert.areEqual(ApproveDocumentRequest.NO_PERMISSION, approved[0].errorMessage);
        Assert.areEqual(0, logCount());
        Assert.areEqual('Not approved', [SELECT Request_Status__c FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE].Request_Status__c);
    }

    @IsTest
    static void staffCanCheckButNotApprove() {
        Map<String, Id> ids = packetIds();
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, staff.Id, 'Edit');
        List<DraftDocumentRequest.Output> drafted;
        List<ApproveDocumentRequest.Output> approved;
        System.runAs(staff) {
            drafted = DraftDocumentRequest.draft(draftRequests(new List<String>{ ids.get('0058') }));
            approved = ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.isTrue(drafted[0].ok, 'error: ' + drafted[0].errorMessage);
        Assert.areEqual(1, drafted[0].itemCount);
        Assert.isTrue(drafted[0].draftText.contains('Quillfeather Bakery'));
        Assert.isTrue(drafted[0].draftText.contains('It has not been sent.'));
        Assert.isFalse(drafted[0].alreadyApproved);
        Assert.areEqual(ApproveDocumentRequest.NO_PERMISSION, approved[0].errorMessage);
        Assert.areEqual(0, logCount());
    }

    @IsTest
    static void approvingTwiceChangesNothingTheSecondTime() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        List<ApproveDocumentRequest.Output> firstTry;
        List<ApproveDocumentRequest.Output> secondTry;
        List<DraftDocumentRequest.Output> drafted;
        System.runAs(approver) {
            firstTry = ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
            secondTry = ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
            drafted = DraftDocumentRequest.draft(draftRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.isTrue(firstTry[0].ok, 'error: ' + firstTry[0].errorMessage);
        Assert.isTrue(firstTry[0].changed);
        Assert.isTrue(firstTry[0].message.contains(DocumentDrafts.NOT_SENT));
        Assert.isTrue(secondTry[0].ok, 'error: ' + secondTry[0].errorMessage);
        Assert.isFalse(secondTry[0].changed);
        Assert.isTrue(drafted[0].alreadyApproved);
        Assert.areEqual(1, logCount(), 'one log entry for one approval');
        Household_Packet__c saved = [SELECT Request_Status__c, Approved_Request_Key__c FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE];
        Assert.areEqual('Approved', saved.Request_Status__c);
        Assert.areEqual(64, saved.Approved_Request_Key__c.length());
    }

    @IsTest
    static void approvalOfAnOlderRequestIsOutOfDate() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        List<CheckHouseholdDocuments.Output> afterApproval;
        System.runAs(approver) {
            ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
            afterApproval = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.areEqual('Done', afterApproval[0].queueStatus);

        // What was approved no longer matches what is needed, as if the papers had changed since.
        Household_Packet__c packet = new Household_Packet__c(Id = ids.get('0058'), Approved_Request_Key__c = '0'.repeat(64));
        Database.update(packet, true, AccessLevel.SYSTEM_MODE);
        List<CheckHouseholdDocuments.Output> stale;
        List<ApproveDocumentRequest.Output> again;
        System.runAs(approver) {
            stale = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
            again = ApproveDocumentRequest.approve(approveRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.areEqual((String) expected('0058', false).get('queue'), stale[0].queueStatus);
        Assert.isTrue(stale[0].summary.contains('that approval is out of date'), stale[0].summary);
        Assert.isTrue(again[0].ok && again[0].changed, 'the current request can be approved: ' + again[0].errorMessage);
        Assert.areEqual(2, logCount());
    }

    @IsTest
    static void duplicatesInOneCallApproveOnce() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058'), ids.get('0107'), ids.get('0219') }, approver.Id, 'Edit');
        List<ApproveDocumentRequest.Output> results;
        System.runAs(approver) {
            results = ApproveDocumentRequest.approve(
                approveRequests(new List<String>{ ids.get('0058'), 'nonsense', ids.get('0058'), ids.get('0107'), ids.get('0219'), ids.get('0058') })
            );
        }
        Assert.areEqual(6, results.size());
        Assert.isTrue(results[0].ok && results[0].changed);
        Assert.areEqual(DocumentService.BAD_ID, results[1].errorMessage);
        Assert.isTrue(results[2].ok);
        Assert.isFalse(results[2].changed);
        Assert.isTrue(results[3].ok && results[3].changed, 'error: ' + results[3].errorMessage);
        // 0219 has nothing to ask for until a person settles the name, so there is no request to approve.
        Assert.areEqual(ApproveDocumentRequest.NOTHING_TO_APPROVE, results[4].errorMessage);
        Assert.isFalse(results[5].changed);
        Assert.areEqual(2, logCount(), 'one log entry per packet approved');
    }

    private static List<String> twoHundredCopiesSharedWith(User u) {
        List<Id> copies = DocumentSampleLoader.loadCopies('0058', 200);
        DocumentTestUsers.share(copies, u.Id, 'Edit');
        List<String> raw = new List<String>();
        for (Id packetId : copies) {
            raw.add(packetId);
        }
        return raw;
    }

    @IsTest
    static void checkTwoHundredPacketsAtOnce() {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        List<String> raw = twoHundredCopiesSharedWith(staff);
        List<CheckHouseholdDocuments.Output> checked;
        Integer queries;
        Integer cpu;
        Integer heap;
        Test.startTest();
        System.runAs(staff) {
            Integer before = Limits.getQueries();
            Integer cpuBefore = Limits.getCpuTime();
            checked = CheckHouseholdDocuments.check(checkRequests(raw));
            queries = Limits.getQueries() - before;
            cpu = Limits.getCpuTime() - cpuBefore;
            heap = Limits.getHeapSize();
        }
        Test.stopTest();
        Assert.areEqual(200, checked.size());
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(checked[i].ok, 'error: ' + checked[i].errorMessage);
            Assert.areEqual('A/A/A/M', checked[i].answerCodes);
            Assert.areEqual('HH-0058-' + DocumentSampleLoader.copyTag(i), checked[i].householdRef, 'same order as the input');
        }
        Assert.isTrue(queries <= 6, 'check used ' + queries + ' queries for 200 packets');
        // Half the synchronous limit, so a slower org still has room.
        Assert.isTrue(cpu < Limits.getLimitCpuTime() / 2, 'check used ' + cpu + ' ms of CPU for 200 packets');
        Assert.isTrue(heap < Limits.getLimitHeapSize() / 2, 'check used ' + heap + ' bytes of heap for 200 packets');
    }

    @IsTest
    static void approveTwoHundredPacketsAtOnce() {
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        List<String> raw = twoHundredCopiesSharedWith(approver);
        List<ApproveDocumentRequest.Output> approved;
        Integer queries;
        Integer saves;
        Integer savedRows;
        Integer cpu;
        Integer heap;
        Test.startTest();
        System.runAs(approver) {
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer rowsBefore = Limits.getDmlRows();
            Integer cpuBefore = Limits.getCpuTime();
            approved = ApproveDocumentRequest.approve(approveRequests(raw));
            queries = Limits.getQueries() - before;
            saves = Limits.getDmlStatements() - savesBefore;
            savedRows = Limits.getDmlRows() - rowsBefore;
            cpu = Limits.getCpuTime() - cpuBefore;
            heap = Limits.getHeapSize();
        }
        Test.stopTest();
        Assert.areEqual(200, approved.size());
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(approved[i].ok && approved[i].changed, 'error: ' + approved[i].errorMessage);
        }
        Assert.isTrue(queries <= 6, 'approve used ' + queries + ' queries for 200 packets');
        // A savepoint counts as one save, then one update and one insert.
        Assert.isTrue(saves <= 3, 'approve used ' + saves + ' saves for 200 packets');
        Assert.areEqual(400, savedRows, '200 packets and 200 log entries');
        Assert.isTrue(cpu < Limits.getLimitCpuTime() / 2, 'approve used ' + cpu + ' ms of CPU for 200 packets');
        Assert.isTrue(heap < Limits.getLimitHeapSize() / 2, 'approve used ' + heap + ' bytes of heap for 200 packets');
        Assert.areEqual(200, logCount());
    }

    @IsTest
    static void snapOnlyHouseholdThroughTheActions() {
        Map<String, Id> ids = packetIds();
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(new List<Id>{ ids.get('0167') }, staff.Id, 'Read');
        List<CheckHouseholdDocuments.Output> checked;
        List<DraftDocumentRequest.Output> drafted;
        System.runAs(staff) {
            checked = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0167') }));
            drafted = DraftDocumentRequest.draft(draftRequests(new List<String>{ ids.get('0167') }));
        }
        Assert.areEqual('M/U/U/X', checked[0].answerCodes);
        Assert.areEqual(1, drafted[0].itemCount);
        Assert.isTrue(drafted[0].whatIsNeeded.contains('Is there any income in the household?'), drafted[0].whatIsNeeded);
        Assert.isTrue(drafted[0].whatIsNeeded.contains('LIHEAP'), drafted[0].whatIsNeeded);
    }
}
