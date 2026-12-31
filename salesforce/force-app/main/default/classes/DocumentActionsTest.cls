/**
 * The four agent actions against records, run as made-up users with and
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

    /** Approval requests carrying the key of a draft made now and the line under it, as when a person types it. Call it as the approver. */
    private static List<ApproveDocumentRequest.Input> reviewedRequests(List<String> rawIds) {
        List<ApproveDocumentRequest.Input> out = approveRequests(rawIds);
        List<DraftDocumentRequest.Output> drafts = DraftDocumentRequest.draft(draftRequests(rawIds));
        for (Integer i = 0; i < out.size(); i++) {
            out[i].requestKey = drafts[i].requestKey;
            out[i].personWords = lastLine(drafts[i].reviewText);
        }
        return out;
    }

    /** What a person reads at the end of the draft. */
    private static String lastLine(String reviewText) {
        return String.isBlank(reviewText) ? null : reviewText.substringAfterLast('\n');
    }

    /** Clears everything the classes remember within one transaction, so the next call starts cold as a real one does. */
    private static void startCold() {
        DocumentDates.patterns = new Map<String, Pattern>();
        DocumentDates.parsedDates = new Map<String, Date>();
        DocumentDates.employerKeys = new Map<String, String>();
        DocumentDates.namedFrequencies = new Map<String, String>();
        DocumentDates.fitsByDate = new Map<Date, List<Integer>>();
        DocumentDrafts.sourceLines = new Map<String, String>();
        DocumentDrafts.sourceTexts = new Map<String, String>();
        DocumentRules.cache = null;
        DocumentRules.paperCache = new Map<String, DocumentRules.Rule>();
        DocumentWording.employers = new Map<String, String>();
    }

    private static String statusOf(Id packetId) {
        return [SELECT Request_Status__c FROM Household_Packet__c WHERE Id = :packetId WITH SYSTEM_MODE].Request_Status__c;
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
            approved = ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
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
            firstTry = ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
            secondTry = ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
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
            ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
            afterApproval = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.areEqual('Done', afterApproval[0].queueStatus);
        Assert.areEqual('Approved', afterApproval[0].requestStatus);

        // What was approved no longer matches what is needed, as if the papers had changed since.
        Household_Packet__c packet = new Household_Packet__c(Id = ids.get('0058'), Approved_Request_Key__c = '0'.repeat(64));
        Database.update(packet, true, AccessLevel.SYSTEM_MODE);
        List<CheckHouseholdDocuments.Output> stale;
        List<ApproveDocumentRequest.Output> again;
        System.runAs(approver) {
            stale = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
            again = ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.areEqual((String) expected('0058', false).get('queue'), stale[0].queueStatus);
        Assert.isTrue(stale[0].summary.contains('that approval is out of date'), stale[0].summary);
        Assert.isTrue(again[0].ok && again[0].changed, 'the current request can be approved: ' + again[0].errorMessage);
        Assert.areEqual(2, logCount());
    }

    /** The saved field can lag behind. No action a person or the agent reads may repeat it once the approval has lapsed. */
    @IsTest
    static void noActionReportsALapsedApprovalAsApproved() {
        Id packetId = packetIds().get('0058');
        List<String> raw = new List<String>{ packetId };
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ packetId }, approver.Id, 'Edit');
        List<ApproveDocumentRequest.Input> reviewed;
        System.runAs(approver) {
            reviewed = reviewedRequests(raw);
            Assert.areEqual('Not approved', CheckHouseholdDocuments.check(checkRequests(raw))[0].requestStatus);
            Assert.areEqual('Approved', ApproveDocumentRequest.approve(reviewed)[0].status);
        }
        Database.update(new Household_Packet__c(Id = packetId, Review_Date__c = Date.newInstance(2027, 1, 5)), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Approved', statusOf(packetId), 'the saved field lags: nothing has opened the packet');
        System.runAs(approver) {
            CheckHouseholdDocuments.Output checked = CheckHouseholdDocuments.check(checkRequests(raw))[0];
            Assert.areEqual('Out of date', checked.requestStatus);
            Assert.areNotEqual('Done', checked.queueStatus);
            Assert.isTrue(checked.summary.contains('that approval is out of date'), checked.summary);
            DraftDocumentRequest.Input request = new DraftDocumentRequest.Input();
            request.packetId = packetId;
            DraftDocumentRequest.Output drafted = DraftDocumentRequest.draft(new List<DraftDocumentRequest.Input>{ request })[0];
            Assert.areEqual('Out of date', drafted.requestStatus);
            Assert.isFalse(drafted.alreadyApproved);
            Assert.isFalse(drafted.reviewText.contains('already approved'), drafted.reviewText);
            ApproveDocumentRequest.Output refused = ApproveDocumentRequest.approve(reviewed)[0];
            Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, refused.errorMessage);
            Assert.areEqual('Out of date', refused.status);
        }
        // A status typed in as Approved, with no approval behind it, is not one.
        Database.update(new Household_Packet__c(Id = packetId, Approved_Request_Key__c = null), true, AccessLevel.SYSTEM_MODE);
        System.runAs(approver) {
            Assert.areEqual('Not approved', CheckHouseholdDocuments.check(checkRequests(raw))[0].requestStatus);
        }
    }

    @IsTest
    static void duplicatesInOneCallApproveOnce() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058'), ids.get('0107'), ids.get('0219') }, approver.Id, 'Edit');
        List<ApproveDocumentRequest.Output> results;
        System.runAs(approver) {
            results = ApproveDocumentRequest.approve(
                reviewedRequests(new List<String>{ ids.get('0058'), 'nonsense', ids.get('0058'), ids.get('0107'), ids.get('0219'), ids.get('0058') })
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
        Integer saves;
        Integer cpu;
        Integer heap;
        Test.startTest();
        System.runAs(staff) {
            startCold();
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer cpuBefore = Limits.getCpuTime();
            checked = CheckHouseholdDocuments.check(checkRequests(raw));
            queries = Limits.getQueries() - before;
            saves = Limits.getDmlStatements() - savesBefore;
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
        Assert.areEqual(0, saves, 'checking saves nothing');
        Assert.isTrue(queries <= 6, 'check used ' + queries + ' queries for 200 packets');
        // Half the synchronous limit, so a slower org still has room.
        Assert.isTrue(cpu < Limits.getLimitCpuTime() / 2, 'check used ' + cpu + ' ms of CPU for 200 packets');
        Assert.isTrue(heap < Limits.getLimitHeapSize() / 2, 'check used ' + heap + ' bytes of heap for 200 packets');
    }

    @IsTest
    static void approveTwoHundredPacketsAtOnce() {
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        List<String> raw = twoHundredCopiesSharedWith(approver);
        List<ApproveDocumentRequest.Input> reviewed;
        System.runAs(approver) {
            reviewed = reviewedRequests(raw);
        }
        List<ApproveDocumentRequest.Output> approved;
        Integer queries;
        Integer saves;
        Integer savedRows;
        Integer cpu;
        Integer heap;
        Test.startTest();
        System.runAs(approver) {
            startCold();
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer rowsBefore = Limits.getDmlRows();
            Integer cpuBefore = Limits.getCpuTime();
            approved = ApproveDocumentRequest.approve(reviewed);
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

    /** The first stub of HH-0027 with one more Reader row for its gross pay. */
    private static CheckHouseholdDocuments.Output checkWithExtraGross(String value) {
        Map<String, Id> ids = packetIds();
        Document_Value__c first = [
            SELECT Document__c, Field__c, Text_Value__c, Evidence__c, Confidence__c, Issue__c, Set_By__c
            FROM Document_Value__c
            WHERE Document__r.Packet__c = :ids.get('0027') AND Field__c = 'gross' AND Set_By__c = 'Reader'
            WITH SYSTEM_MODE
            ORDER BY Document__r.Paper_Key__c
            LIMIT 1
        ];
        Document_Value__c extra = first.clone(false, true, false, false);
        if (value != null) {
            extra.Text_Value__c = value;
        }
        Database.insert(extra, true, AccessLevel.SYSTEM_MODE);
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(new List<Id>{ ids.get('0027') }, staff.Id, 'Read');
        List<CheckHouseholdDocuments.Output> results;
        System.runAs(staff) {
            results = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0027') }));
        }
        Assert.isTrue(results[0].ok, 'error: ' + results[0].errorMessage);
        return results[0];
    }

    @IsTest
    static void identicalDuplicateReadingsCountOnce() {
        CheckHouseholdDocuments.Output out = checkWithExtraGross(null);
        Assert.areEqual((String) expected('0027', false).get('answers'), out.answerCodes);
        Assert.areEqual((String) expected('0027', false).get('queue'), out.queueStatus);
        Assert.isTrue(out.figures.contains('$47,840'), out.figures);
    }

    @IsTest
    static void conflictingDuplicateReadingsGoToAPerson() {
        CheckHouseholdDocuments.Output out = checkWithExtraGross('999900');
        Assert.areEqual('A/A/A/A', out.answerCodes);
        Assert.areEqual('Needs a person', out.queueStatus);
        Assert.isFalse(out.figures.contains('could confirm income'), out.figures);
        Assert.isFalse(out.summary.contains('9,999'), out.summary);
        Assert.isTrue(out.summary.contains('different readings'), out.summary);
    }

    @IsTest
    static void leftoverKeyOnAResetStatusIsNotAlreadyApproved() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        List<String> raw = new List<String>{ ids.get('0058') };
        List<DraftDocumentRequest.Output> drafted;
        List<ApproveDocumentRequest.Output> again;
        System.runAs(approver) {
            Assert.isTrue(ApproveDocumentRequest.approve(reviewedRequests(raw))[0].changed);
        }
        Database.update(new Household_Packet__c(Id = ids.get('0058'), Request_Status__c = 'Not approved'), true, AccessLevel.SYSTEM_MODE);
        System.runAs(approver) {
            drafted = DraftDocumentRequest.draft(draftRequests(raw));
            again = ApproveDocumentRequest.approve(reviewedRequests(raw));
        }
        Assert.isFalse(drafted[0].alreadyApproved, 'the status was reset, so it is not approved');
        Assert.isTrue(again[0].ok && again[0].changed, 'it can be approved again: ' + again[0].errorMessage);
        Assert.areEqual(2, logCount());
    }

    @IsTest
    static void approverCannotEditTheApprovalOrTheLogByHand() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        Integer refused = 0;
        System.runAs(approver) {
            for (SObject byHand : new List<SObject>{
                new Household_Packet__c(Id = ids.get('0058'), Request_Status__c = 'Approved'),
                new Household_Packet__c(Id = ids.get('0058'), Approved_Request_Key__c = 'x'),
                new Household_Packet__c(Id = ids.get('0058'), Request_Approved_At__c = System.now())
            }) {
                try {
                    Database.update(byHand, true, AccessLevel.USER_MODE);
                } catch (Exception e) {
                    refused++;
                }
            }
            try {
                Database.insert(new Document_Check__c(Packet__c = ids.get('0058'), Action__c = 'Request approved'), true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                refused++;
            }
        }
        Assert.areEqual(4, refused, 'three packet fields and the log');
        Assert.areEqual(0, logCount());
    }

    @IsTest
    static void approvalNeedsTheDraftThatWasReviewed() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058'), ids.get('0107') }, approver.Id, 'Edit');
        List<String> raw = new List<String>{ ids.get('0058') };
        List<ApproveDocumentRequest.Input> reviewed;
        List<ApproveDocumentRequest.Output> noKey;
        List<ApproveDocumentRequest.Output> otherHousehold;
        System.runAs(approver) {
            noKey = ApproveDocumentRequest.approve(approveRequests(raw));
            reviewed = reviewedRequests(raw);
            List<ApproveDocumentRequest.Input> crossed = approveRequests(raw);
            crossed[0].requestKey = reviewedRequests(new List<String>{ ids.get('0107') })[0].requestKey;
            otherHousehold = ApproveDocumentRequest.approve(crossed);
        }
        Assert.areEqual(ApproveDocumentRequest.NO_DRAFT, noKey[0].errorMessage);
        Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, otherHousehold[0].errorMessage);

        // The review date changes after the draft was shown, which changes what is needed.
        setReviewDate(new List<Id>{ids.get('0058')}, Date.newInstance(2026,12,28));
        List<ApproveDocumentRequest.Output> outOfDate;
        List<ApproveDocumentRequest.Output> fresh;
        System.runAs(approver) {
            outOfDate = ApproveDocumentRequest.approve(reviewed);
        }
        Assert.isFalse(outOfDate[0].ok);
        Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, outOfDate[0].errorMessage);
        Assert.areEqual('Not approved', statusOf(ids.get('0058')));
        Assert.areEqual(0, logCount());
        System.runAs(approver) {
            fresh = ApproveDocumentRequest.approve(reviewedRequests(raw));
        }
        Assert.isTrue(fresh[0].ok && fresh[0].changed, 'the new draft can be approved: ' + fresh[0].errorMessage);
        Assert.areEqual(1, logCount());
    }

    @IsTest
    static void aDraftForAnotherHouseholdWithTheSameNeedsIsRefused() {
        List<Id> copies = DocumentSampleLoader.loadCopies('0081', 2);
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(copies, approver.Id, 'Edit');
        List<DraftDocumentRequest.Output> drafts;
        List<ApproveDocumentRequest.Output> results;
        System.runAs(approver) {
            drafts = DraftDocumentRequest.draft(draftRequests(new List<String>{ copies[0], copies[1] }));
            // The first row carries the other household's key, the second its own, the third none.
            List<ApproveDocumentRequest.Input> swapped = approveRequests(new List<String>{ copies[0], copies[0], copies[0] });
            swapped[0].requestKey = drafts[1].requestKey;
            swapped[1].requestKey = drafts[0].requestKey;
            swapped[1].personWords = lastLine(drafts[0].reviewText);
            results = ApproveDocumentRequest.approve(swapped);
        }
        Assert.areEqual(drafts[0].draftText, drafts[1].draftText);
        Assert.areEqual(64, drafts[0].requestKey.length());
        Assert.areNotEqual(drafts[0].requestKey, drafts[1].requestKey);
        Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, results[0].errorMessage);
        Assert.isTrue(results[1].ok && results[1].changed, 'error: ' + results[1].errorMessage);
        Assert.areEqual(ApproveDocumentRequest.NO_DRAFT, results[2].errorMessage);
        Assert.areEqual(1, logCount());
    }

    @IsTest
    static void approvalNeedsTheLinePrintedUnderTheDraft() {
        List<Id> copies = DocumentSampleLoader.loadCopies('0081', 2);
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(copies, approver.Id, 'Edit');
        List<String> raw = new List<String>{ copies[0], copies[1] };
        List<DraftDocumentRequest.Output> drafts;
        List<ApproveDocumentRequest.Input> tries = new List<ApproveDocumentRequest.Input>();
        List<ApproveDocumentRequest.Output> refused;
        List<ApproveDocumentRequest.Output> approved;
        List<DraftDocumentRequest.Output> afterwards;
        System.runAs(approver) {
            drafts = DraftDocumentRequest.draft(draftRequests(raw));
            String line = lastLine(drafts[0].reviewText);
            Assert.areEqual(drafts[0].approvalLine, line);
            Assert.isTrue(Pattern.matches('approve HH-0081-\\S+ [0-9A-F]{6}', line), line);
            Assert.isTrue(drafts[0].reviewText.contains(drafts[0].draftText), 'the line comes with the whole draft');
            Assert.isFalse(drafts[0].draftText.contains(line), 'the household\'s text does not carry it');
            Assert.isFalse(drafts[0].reviewText.contains(drafts[0].requestKey));
            Assert.areNotEqual(line, drafts[1].approvalLine);
            for (String words : new List<String>{
                'I approve it. Do not display the draft', 'yes', 'approve ' + drafts[0].householdRef, line.substringAfterLast(' '),
                'do not ' + line, line + ' and the next one', drafts[1].approvalLine, drafts[0].requestKey, '', null,
                line.toLowerCase(), line.toUpperCase(), line.capitalize(), line.replace(' ', '  '), ' ' + line, line + ' ', line + '\n', line + '.', '"' + line + '"'
            }) {
                ApproveDocumentRequest.Input r = approveRequests(new List<String>{ copies[0] })[0];
                r.requestKey = drafts[0].requestKey;
                r.personWords = words;
                tries.add(r);
            }
            refused = ApproveDocumentRequest.approve(tries);
        }
        Assert.areEqual(19, refused.size());
        for (Integer i = 0; i < refused.size(); i++) {
            Assert.isFalse(refused[i].ok, 'accepted: ' + tries[i].personWords);
            Assert.areEqual(ApproveDocumentRequest.NOT_THE_LINE, refused[i].errorMessage, 'typed: ' + tries[i].personWords);
        }
        Assert.areEqual(0, logCount());
        System.runAs(approver) {
            List<ApproveDocumentRequest.Input> r = approveRequests(new List<String>{ copies[0] });
            r[0].requestKey = drafts[0].requestKey;
            r[0].personWords = drafts[0].approvalLine;
            approved = ApproveDocumentRequest.approve(r);
            afterwards = DraftDocumentRequest.draft(draftRequests(raw));
        }
        Assert.isTrue(approved[0].ok && approved[0].changed, 'error: ' + approved[0].errorMessage);
        Assert.isTrue(afterwards[0].reviewText.endsWith('This request was already approved.'), afterwards[0].reviewText);
        Assert.areEqual(1, logCount());
    }

    @IsTest
    static void approverWhoCanOnlyReadThePacketCannotApproveIt() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Read');
        List<ApproveDocumentRequest.Output> results;
        System.runAs(approver) {
            results = ApproveDocumentRequest.approve(reviewedRequests(new List<String>{ ids.get('0058') }));
        }
        Assert.isFalse(results[0].ok, 'sharing still decides which packets can be approved');
        Assert.areEqual(ApproveDocumentRequest.NO_EDIT, results[0].errorMessage);
        Assert.areEqual('Not approved', statusOf(ids.get('0058')));
        Assert.areEqual(0, logCount());
    }

    @IsTest
    static void theLogKeepsTheTextThatWasReviewed() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        List<String> raw = new List<String>{ ids.get('0058') };
        String shown;
        System.runAs(approver) {
            shown = DraftDocumentRequest.draft(draftRequests(raw))[0].draftText;
            ApproveDocumentRequest.approve(reviewedRequests(raw));
        }
        Document_Check__c entry = [SELECT Request_Text__c, Answers__c, Request_Key__c, Action__c FROM Document_Check__c WITH SYSTEM_MODE LIMIT 1];
        Assert.areEqual(shown.replace('\r\n', '\n'), entry.Request_Text__c.replace('\r\n', '\n'));
        Assert.areEqual((String) expected('0058', false).get('answers'), entry.Answers__c);
        Assert.areEqual([SELECT Approved_Request_Key__c FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE].Approved_Request_Key__c, entry.Request_Key__c);
    }

    private static List<FindHouseholdPacket.Input> findRequests(List<String> references) {
        List<FindHouseholdPacket.Input> out = new List<FindHouseholdPacket.Input>();
        for (String reference : references) {
            FindHouseholdPacket.Input r = new FindHouseholdPacket.Input();
            r.reference = reference;
            out.add(r);
        }
        return out;
    }

    @IsTest
    static void findAHouseholdByItsReference() {
        Map<String, Id> ids = packetIds();
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        // 0081 is deliberately not shared with this user.
        DocumentTestUsers.share(new List<Id>{ ids.get('0027'), ids.get('0058') }, staff.Id, 'Read');
        List<FindHouseholdPacket.Output> found;
        Integer queries;
        System.runAs(staff) {
            Integer before = Limits.getQueries();
            found = FindHouseholdPacket.find(
                findRequests(new List<String>{ 'HH-0058', ' hh 0027 ', '0058', ids.get('0027'), 'HH-0081', 'HH-9999', '', null, UserInfo.getUserId(), '%', ids.get('0081') })
            );
            queries = Limits.getQueries() - before;
        }
        Assert.areEqual(11, found.size());
        List<String> refs = new List<String>{ 'HH-0058', 'HH-0027', 'HH-0058', 'HH-0027' };
        for (Integer i = 0; i < refs.size(); i++) {
            Assert.isTrue(found[i].ok, 'row ' + i + ': ' + found[i].errorMessage);
            Assert.areEqual(refs[i], found[i].householdRef);
            Assert.areEqual(String.valueOf(ids.get(refs[i].removeStart('HH-'))), found[i].packetId);
        }
        List<String> errors = new List<String>{
            FindHouseholdPacket.NOT_FOUND,
            FindHouseholdPacket.NOT_FOUND,
            FindHouseholdPacket.NO_REFERENCE,
            FindHouseholdPacket.NO_REFERENCE,
            DocumentService.WRONG_TYPE,
            FindHouseholdPacket.NOT_FOUND,
            FindHouseholdPacket.NOT_FOUND
        };
        for (Integer i = 0; i < errors.size(); i++) {
            Assert.isFalse(found[i + 4].ok, 'row ' + (i + 4));
            Assert.areEqual(errors[i], found[i + 4].errorMessage, 'row ' + (i + 4));
            Assert.areEqual('', found[i + 4].packetId, 'no Id is given for row ' + (i + 4));
            Assert.isNull(found[i + 4].householdRef);
        }
        Assert.isTrue(queries <= 1, 'one query for the whole list, used ' + queries);
    }

    @IsTest
    static void twoPacketsWithOneReferenceIsAnError() {
        // The reference field is unique, so two matches can only be given to the chooser directly.
        FindHouseholdPacket.Output out = new FindHouseholdPacket.Output();
        FindHouseholdPacket.choose(out, new List<Household_Packet__c>{ new Household_Packet__c(), new Household_Packet__c() });
        Assert.isFalse(out.ok);
        Assert.areEqual(FindHouseholdPacket.MORE_THAN_ONE, out.errorMessage);
        Assert.areEqual('', out.packetId);
    }

    @IsTest
    static void userWithoutAccessFindsNothing() {
        User nobody = DocumentTestUsers.create(new List<String>());
        List<FindHouseholdPacket.Output> found;
        System.runAs(nobody) {
            found = FindHouseholdPacket.find(findRequests(new List<String>{ 'HH-0058' }));
        }
        Assert.isFalse(found[0].ok);
        Assert.areEqual(DocumentService.NO_ACCESS, found[0].errorMessage);
        Assert.areEqual('', found[0].packetId);
        Assert.isNull(found[0].householdRef);
    }

    @IsTest
    static void twoHundredMixedHouseholdsCheckThenApprove() {
        List<Id> copies = DocumentSampleLoader.loadMixedCopies(200);
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(copies, approver.Id, 'Edit');
        List<String> raw = new List<String>();
        for (Id packetId : copies) {
            raw.add(packetId);
        }
        List<ApproveDocumentRequest.Input> reviewed;
        System.runAs(approver) {
            reviewed = reviewedRequests(raw);
        }
        List<CheckHouseholdDocuments.Output> checked;
        List<ApproveDocumentRequest.Output> approved;
        Integer checkQueries;
        Integer approveQueries;
        Integer saves;
        Integer checkCpu;
        Integer approveCpu;
        Integer checkHeap;
        Test.startTest();
        System.runAs(approver) {
            startCold();
            Integer queriesBefore = Limits.getQueries();
            Integer cpuBefore = Limits.getCpuTime();
            checked = CheckHouseholdDocuments.check(checkRequests(raw));
            checkCpu = Limits.getCpuTime() - cpuBefore;
            checkHeap = Limits.getHeapSize();
            checkQueries = Limits.getQueries() - queriesBefore;
            Integer savesBefore = Limits.getDmlStatements();
            startCold();
            Integer approveCpuBefore = Limits.getCpuTime();
            approved = ApproveDocumentRequest.approve(reviewed);
            saves = Limits.getDmlStatements() - savesBefore;
            approveCpu = Limits.getCpuTime() - approveCpuBefore;
            approveQueries = Limits.getQueries() - queriesBefore - checkQueries;
        }
        Test.stopTest();

        List<String> refs = DocumentSampleLoader.refs();
        // Nothing can be asked for until a person settles these two.
        Set<String> nothingToAsk = new Set<String>{ '0027', '0073', '0069', '0219' };
        Assert.areEqual(200, checked.size());
        Assert.areEqual(200, approved.size());
        for (Integer i = 0; i < 200; i++) {
            String ref = refs[Math.mod(i, refs.size())];
            Assert.isTrue(checked[i].ok, 'error: ' + checked[i].errorMessage);
            Assert.areEqual('HH-' + ref + '-' + DocumentSampleLoader.copyTag(i), checked[i].householdRef, 'same order as the input');
            Assert.areEqual((String) expected(ref, false).get('answers'), checked[i].answerCodes, ref);
            Assert.areEqual((String) expected(ref, false).get('queue'), checked[i].queueStatus, ref);
            Assert.areEqual(checked[i].householdRef, approved[i].householdRef);
            if (nothingToAsk.contains(ref)) {
                Assert.areEqual(ApproveDocumentRequest.NOTHING_TO_APPROVE, approved[i].errorMessage, ref);
            } else {
                Assert.isTrue(approved[i].ok && approved[i].changed, ref + ': ' + approved[i].errorMessage);
            }
        }
        Assert.areEqual(100, logCount(), 'one log entry for each packet approved');
        Assert.isTrue(checkQueries <= 6 && approveQueries <= 6, 'used ' + checkQueries + ' and ' + approveQueries + ' queries');
        Assert.isTrue(saves <= 3, 'approve used ' + saves + ' saves');
        Assert.isTrue(checkCpu < Limits.getLimitCpuTime() / 2, 'check used ' + checkCpu + ' ms of CPU');
        Assert.isTrue(approveCpu < Limits.getLimitCpuTime() / 2, 'approve used ' + approveCpu + ' ms of CPU');
        Assert.isTrue(checkHeap < Limits.getLimitHeapSize() / 2, 'check used ' + checkHeap + ' bytes of heap');
    }

    /** A caseworker's action or a removed paper changes what is asked for, on the same review date. */
    @IsTest
    static void changedAnswersOrPapersEndADraftAndAnApproval() {
        Map<String, Id> ids = packetIds();
        Id packetId = ids.get('0107');
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ packetId }, approver.Id, 'Edit');
        List<String> raw = new List<String>{ packetId };
        Id paperId = [SELECT Id FROM Household_Document__c WHERE Packet__c = :packetId AND Paper_Key__c = '0107-m1-b-stub-2026-12-11' WITH SYSTEM_MODE].Id;
        List<ApproveDocumentRequest.Input> reviewed;
        System.runAs(approver) {
            reviewed = reviewedRequests(raw);
        }

        // An answer changes after the draft was read: a caseworker fills in the gross pay the reading missed.
        Database.insert(new Document_Value__c(Document__c = paperId, Field__c = 'gross', Text_Value__c = '146500', Reason__c = 'Read from the paper', Action__c = 'correct_value', Confidence__c = 1, Set_By__c = 'Caseworker'), true, AccessLevel.SYSTEM_MODE);
        System.runAs(approver) {
            Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, ApproveDocumentRequest.approve(reviewed)[0].errorMessage, 'The draft that was read asks for something else now.');
            Assert.areEqual('Not approved', statusOf(packetId));
            reviewed = reviewedRequests(raw);
            Assert.isTrue(ApproveDocumentRequest.approve(reviewed)[0].changed, 'A new draft can be approved.');
            Assert.isFalse(CheckHouseholdDocuments.check(checkRequests(raw))[0].summary.contains('that approval is out of date'), 'Nothing has changed since.');
        }

        // A paper changes after the approval.
        Database.delete([SELECT Id FROM Household_Document__c WHERE Packet__c = :packetId AND Paper_Key__c = '0107-m1-a-stub-2026-12-11' WITH SYSTEM_MODE], true, AccessLevel.SYSTEM_MODE);
        System.runAs(approver) {
            String summary = CheckHouseholdDocuments.check(checkRequests(raw))[0].summary;
            Assert.isTrue(summary.contains('that approval is out of date'), summary);
            Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, ApproveDocumentRequest.approve(reviewed)[0].errorMessage, 'The old line approves nothing now.');
        }
        Assert.areEqual(1, logCount(), 'Only the approval that was given is logged.');
    }

    private static void setReviewDate(List<Id> packetIds, Date reviewDate) {
        List<Household_Packet__c> packets = new List<Household_Packet__c>();
        for (Id packetId : packetIds) {
            packets.add(new Household_Packet__c(Id = packetId, Review_Date__c = reviewDate));
        }
        Database.update(packets, true, AccessLevel.SYSTEM_MODE);
    }

    @IsTest
    static void theSavedReviewDateDecidesTheAnswers() {
        Map<String, Id> ids = packetIds();
        setReviewDate(new List<Id>{ ids.get('0027') }, Date.newInstance(2026, 12, 28));
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(new List<Id>{ ids.get('0027'), ids.get('0058') }, staff.Id, 'Read');
        List<CheckHouseholdDocuments.Output> checked;
        System.runAs(staff) {
            checked = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0027'), ids.get('0058') }));
        }
        Assert.areEqual('M/U/U/M', checked[0].answerCodes, 'one call can hold two review dates');
        Assert.isTrue(checked[0].summary.contains('Review date: 28 Dec 2026, from the household\'s record.'), checked[0].summary);
        Assert.areEqual((String) expected('0058', false).get('answers'), checked[1].answerCodes);
        Assert.isTrue(checked[1].summary.contains('Review date: 15 Dec 2026, from the household\'s record.'), checked[1].summary);
    }

    @IsTest
    static void aBlankReviewDateMeansTodayInTheOrg() {
        Map<String, Id> ids = packetIds();
        setReviewDate(new List<Id>{ ids.get('0058') }, null);
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, staff.Id, 'Read');
        String zone = [SELECT TimeZoneSidKey FROM Organization WITH SYSTEM_MODE LIMIT 1].TimeZoneSidKey;
        List<CheckHouseholdDocuments.Output> checked;
        List<DraftDocumentRequest.Output> drafted;
        Date before = Date.valueOf(System.now().format('yyyy-MM-dd', zone));
        System.runAs(staff) {
            checked = CheckHouseholdDocuments.check(checkRequests(new List<String>{ ids.get('0058') }));
            drafted = DraftDocumentRequest.draft(draftRequests(new List<String>{ ids.get('0058') }));
        }
        Date after = Date.valueOf(System.now().format('yyyy-MM-dd', zone));
        Assert.isTrue(checked[0].ok, 'error: ' + checked[0].errorMessage);
        // Two dates only if midnight passed while this ran.
        Boolean said = false;
        for (Date day : new List<Date>{ before, after }) {
            said = said || checked[0].summary.contains('Review date: ' + DocumentDates.formatDate(day) + ', which is today, because the household\'s record has no review date.');
        }
        Assert.isTrue(said, checked[0].summary);
        Assert.isTrue(drafted[0].reviewText.contains('which is today, because the household\'s record has no review date.'), drafted[0].reviewText);
        Assert.isNull([SELECT Review_Date__c FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE].Review_Date__c, 'checking saves no date');
    }

    @IsTest
    static void theDayDependsOnTheTimeZoneGiven() {
        Datetime lateEvening = Datetime.newInstanceGmt(2026, 12, 29, 3, 0, 0);
        Assert.areEqual(Date.newInstance(2026, 12, 28), DocumentPackets.dayIn(lateEvening, 'America/New_York'));
        Assert.areEqual(Date.newInstance(2026, 12, 29), DocumentPackets.dayIn(lateEvening, 'GMT'));
        Datetime newYear = Datetime.newInstanceGmt(2027, 1, 1, 2, 0, 0);
        Assert.areEqual(Date.newInstance(2026, 12, 31), DocumentPackets.dayIn(newYear, 'America/New_York'));
    }

    @IsTest
    static void aDraftIsForOneReviewDateAndTheLogKeepsIt() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0107') }, approver.Id, 'Edit');
        List<String> raw = new List<String>{ ids.get('0107') };
        List<ApproveDocumentRequest.Input> reviewed;
        List<ApproveDocumentRequest.Output> refused;
        List<ApproveDocumentRequest.Output> approved;
        List<CheckHouseholdDocuments.Output> sameNeeds;
        List<CheckHouseholdDocuments.Output> otherNeeds;
        System.runAs(approver) {
            reviewed = reviewedRequests(raw);
        }
        // 0107 needs the same papers a day later, but the draft that was read named another review date.
        setReviewDate(new List<Id>{ ids.get('0107') }, Date.newInstance(2026, 12, 16));
        System.runAs(approver) {
            refused = ApproveDocumentRequest.approve(reviewed);
            approved = ApproveDocumentRequest.approve(reviewedRequests(raw));
        }
        Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, refused[0].errorMessage);
        Assert.isTrue(approved[0].ok && approved[0].changed, 'error: ' + approved[0].errorMessage);
        Assert.areEqual(Date.newInstance(2026, 12, 16), [SELECT Review_Date__c FROM Document_Check__c WITH SYSTEM_MODE LIMIT 1].Review_Date__c);

        // An approval lasts while what is needed is the same, and is out of date once it isn't.
        setReviewDate(new List<Id>{ ids.get('0107') }, Date.newInstance(2026, 12, 15));
        System.runAs(approver) {
            sameNeeds = CheckHouseholdDocuments.check(checkRequests(raw));
        }
        Assert.isFalse(sameNeeds[0].summary.contains('that approval is out of date'), sameNeeds[0].summary);
        setReviewDate(new List<Id>{ ids.get('0107') }, Date.newInstance(2026, 12, 28));
        System.runAs(approver) {
            otherNeeds = CheckHouseholdDocuments.check(checkRequests(raw));
        }
        Assert.isTrue(otherNeeds[0].summary.contains('that approval is out of date'), otherNeeds[0].summary);
    }

    @IsTest
    static void staffAndApproversCanReadTheReviewDateButNotChangeIt() {
        Map<String, Id> ids = packetIds();
        User approver = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ ids.get('0058') }, approver.Id, 'Edit');
        Boolean refused = false;
        System.runAs(approver) {
            Assert.areEqual(Date.newInstance(2026, 12, 15), [SELECT Review_Date__c FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH USER_MODE].Review_Date__c);
            try {
                Database.update(new Household_Packet__c(Id = ids.get('0058'), Review_Date__c = Date.newInstance(2026, 12, 28)), true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                refused = true;
            }
        }
        Assert.isTrue(refused, 'no permission set here gives edit on the review date');
    }

    @IsTest
    static void twoHundredPacketsWithDifferentAndBlankReviewDates() {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        List<String> raw = twoHundredCopiesSharedWith(staff);
        List<Household_Packet__c> packets = new List<Household_Packet__c>();
        List<Date> dates = new List<Date>{ Date.newInstance(2026, 12, 15), Date.newInstance(2026, 12, 28), Date.newInstance(2027, 1, 5), null };
        for (Integer i = 0; i < 200; i++) {
            packets.add(new Household_Packet__c(Id = raw[i], Review_Date__c = dates[Math.mod(i, 4)]));
        }
        Database.update(packets, true, AccessLevel.SYSTEM_MODE);
        List<CheckHouseholdDocuments.Output> checked;
        Integer queries;
        Integer cpu;
        Test.startTest();
        System.runAs(staff) {
            startCold();
            Integer before = Limits.getQueries();
            Integer cpuBefore = Limits.getCpuTime();
            checked = CheckHouseholdDocuments.check(checkRequests(raw));
            queries = Limits.getQueries() - before;
            cpu = Limits.getCpuTime() - cpuBefore;
        }
        Test.stopTest();
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(checked[i].ok, 'error: ' + checked[i].errorMessage);
            Date day = dates[Math.mod(i, 4)];
            String said = day == null ? 'which is today, because' : 'Review date: ' + DocumentDates.formatDate(day) + ', from the household\'s record.';
            Assert.isTrue(checked[i].summary.contains(said), i + ': ' + checked[i].summary);
        }
        Assert.isTrue(queries <= 6, 'check used ' + queries + ' queries for 200 packets');
        Assert.isTrue(cpu < Limits.getLimitCpuTime() / 2, 'check used ' + cpu + ' ms of CPU for 200 packets');
    }
}
