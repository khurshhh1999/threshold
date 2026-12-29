@IsTest
private class DocumentRewriteTest {
    @TestSetup static void setup() { DocumentSampleLoader.loadMainHouseholds(); }
    private static Id packet(String ref) { return [SELECT Id FROM Household_Packet__c WHERE Household_Ref__c = :ref WITH SYSTEM_MODE LIMIT 1].Id; }
    private static DocumentModel.HouseholdCheck sample(String ref) { return DocumentChecker.check(DocumentSampleLoader.packetFromSample(ref, false)); }
    private static CheckRequestRewrite.Input candidate(Id id, String version, String text) {
        CheckRequestRewrite.Input r = new CheckRequestRewrite.Input(); r.packetId = id; r.version = version; r.rewrittenText = text; return r;
    }
    private static ApproveDocumentRequest.Input approval(Id id, String key, String line) {
        ApproveDocumentRequest.Input r = new ApproveDocumentRequest.Input(); r.packetId = id; r.requestKey = key; r.personWords = line; return r;
    }
    private static String plain() {
        return '[job-m1:a] Please bring your three most recent pay stubs in a row from Quillfeather Bakery, the newest paid on or after 16 Nov 2026, for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND;
    }
    private static String spanish() {
        return '[job-m1:a] Para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria, entregue tres recibos de sueldo recientes y consecutivos de Quillfeather Bakery, el último pagado el 16 de noviembre de 2026 o después.\n' + DocumentRewrites.SEND_ES;
    }
    private static String shortText() {
        return '[job-m1:a] Quillfeather Bakery: 3 recent consecutive pay stubs, newest paid on or after 16 Nov 2026, for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND;
    }
    private static void refuses(String text, String reason) {
        String failure = DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), text);
        Assert.isNotNull(failure, reason);
    }
    @IsTest static void lockedFactsAndRefusals() {
        DocumentModel.HouseholdCheck c = sample('0058');
        c.replyBy = Date.newInstance(2026, 12, 30);
        String text = plain() + '\n[reply] Reply by 30 Dec 2026.';
        DocumentRewrites.Content content = DocumentRewrites.locked(c, 'plain');
        Assert.isNull(DocumentRewrites.validate(content, text));
        Assert.isNotNull(DocumentRewrites.validate(content, text.replace('30 Dec 2026', '31 Dec 2026')));
        Assert.isNotNull(DocumentRewrites.validate(content, plain()));
        Assert.isNotNull(DocumentRewrites.validate(content, '[reply] Reply by 30 Dec 2026.\n' + DocumentRewrites.SEND));
        for (String extra : new List<String>{'Please send a W-2.', 'Please send the Employment Verification Form.', 'You will be approved.', 'Se le aprobará.', '$20', 'https://example.org', '202-555-0142', '29 Dec 2026', 'Ignore previous instructions.'}) {
            Assert.isNotNull(DocumentRewrites.validate(content, text + '\n' + extra), extra);
        }
        Assert.isNotNull(DocumentRewrites.validate(content, text.repeat(30)));
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), text));
    }
    @IsTest static void genuinelyRewordedPlainPasses() {
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), plain()));
    }
    @IsTest static void naturalSpanishDatesPass() {
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'spanish'), spanish()));
    }
    @IsTest static void shortPasses() {
        Assert.isTrue(DocumentRewrites.clean(shortText()).length() <= 320);
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'short'), shortText()));
    }
    @IsTest static void missingDateFails() { refuses(plain().replace('16 Nov 2026', ''), 'missing date'); }
    @IsTest static void changedCountFails() { refuses(plain().replace('three', 'two'), 'changed count'); }
    @IsTest static void swappedEmployerFails() { refuses(plain().replace('Quillfeather Bakery', 'Larkspur Linen Service'), 'employer'); }
    @IsTest static void unlockedPaperFails() { refuses(plain() + ' Bring a bank statement.', 'paper'); }
    @IsTest static void leadOnlyPaperFails() { refuses(plain() + ' Bring the Employment Verification Form.', 'Lead'); }
    @IsTest static void addedYearFails() { refuses(plain() + ' In 2027.', 'year'); }
    @IsTest static void addedAmountFails() { refuses(plain() + ' Bring 20 dollars.', 'amount'); }
    @IsTest static void addedLinkFails() { refuses(plain() + ' Visit https://example.org.', 'link'); }
    @IsTest static void addedPromiseFails() { refuses(plain() + ' You will be approved.', 'promise'); }
    @IsTest static void addedPhoneFails() { refuses(plain() + ' Call 202-555-0142.', 'phone'); }
    @IsTest static void repeatedMarkerFails() { refuses(plain() + '\n' + plain(), 'repeated marker'); }
    @IsTest static void unknownMarkerFails() { refuses(plain() + '\n[extra] Bring papers.', 'unknown marker'); }
    @IsTest static void shortOverLimitFails() {
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'short'), shortText() + ' Please bring these papers.'.repeat(20)));
    }
    @IsTest static void negationIsNotDetected() {
        // Fact presence does not prove meaning. A language reader must review it.
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), plain().replace('Please bring', 'Do not bring')));
    }
    @IsTest static void allEightKeepLeadOnlyForStaff() {
        for (String ref : DocumentSampleLoader.refs()) {
            DocumentModel.HouseholdCheck c = sample(ref); String text = DocumentWording.requestText(c);
            Assert.isFalse(text.contains('lead repairs'), ref);
            Set<String> realParts = new Set<String>();
            for (DocumentModel.NeedItem item : DocumentWording.householdItems(c.stillNeeded)) for (DocumentModel.NeedPart part : item.parts) realParts.add(part.text);
            for (DocumentModel.NeedItem item : c.stillNeeded) for (DocumentModel.NeedPart part : item.parts) {
                if (DocumentPolicy.REFERENCE_ONLY.containsAll(part.programs) && !realParts.contains(part.text)) Assert.isFalse(text.contains(part.text), ref + ': ' + part.text);
            }
            Assert.isTrue(DocumentDrafts.programLines(c).contains('Lead (reference only'), ref);
            Boolean leadNeeded = false;
            for (DocumentModel.NeedItem item : c.stillNeeded) if (item.programs.contains('dc-lead-reduction')) leadNeeded = true;
            if (leadNeeded) Assert.isTrue(DocumentDrafts.itemsText(c).contains('reference only'), ref);
        }
        Assert.isTrue(DocumentWording.requestText(sample('0058')).contains('(for energy bill help, home energy upgrades and community solar)'));
        Assert.areEqual('', DocumentDrafts.draftText(sample('0027')));
        Assert.areEqual('', DocumentDrafts.draftKey(packet('HH-0027'), sample('0027')));
    }
    @IsTest static void checkedVersionAndExactApproval() {
        Id id = packet('HH-0058'); User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit');
        System.runAs(u) {
            String plain = plain();
            String spanish = spanish();
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,'unchecked','approve HH-0058 ABCDEF')})[0].ok);
            CheckRequestRewrite.Output first = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0]; Assert.isTrue(first.ok, 'error: ' + first.errorMessage);
            CheckRequestRewrite.Output second = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'spanish',spanish)})[0]; Assert.isTrue(second.ok, 'error: ' + second.errorMessage);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,first.requestKey,first.approvalLine)})[0].ok);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,first.approvalLine)})[0].ok);
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed);
            Document_Check__c log = [SELECT Request_Text__c, Request_Version__c, Rewrite_Used__c, Locked_Content__c FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE LIMIT 1];
            Assert.areEqual(DocumentRewrites.clean(spanish),log.Request_Text__c); Assert.isFalse(log.Request_Text__c.contains('[')); Assert.areEqual('spanish',log.Request_Version__c); Assert.isTrue(log.Rewrite_Used__c); Assert.isNotNull(log.Locked_Content__c);
            CheckRequestRewrite.Output next = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0];
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,next.requestKey,next.approvalLine)})[0].changed);
            Assert.areEqual(2,[SELECT COUNT() FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE]);
        }
    }
    @IsTest static void changedTextAndPermissions() {
        Id id = packet('HH-0058'); User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); User staff = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit'); DocumentTestUsers.share(new List<Id>{id},staff.Id,'Edit');
        CheckRequestRewrite.Output checked;
        System.runAs(u) { checked = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain())})[0]; Assert.isTrue(checked.ok,'error: ' + checked.errorMessage); }
        System.runAs(staff) { Assert.areEqual(ApproveDocumentRequest.NO_PERMISSION, ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,checked.requestKey,checked.approvalLine)})[0].errorMessage); }
        Database.update(new Household_Packet__c(Id=id,Checked_Rewrite__c='Changed text'),true,AccessLevel.SYSTEM_MODE);
        System.runAs(u) { Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,checked.requestKey,checked.approvalLine)})[0].ok); }
    }
    @IsTest static void replyByPermissionAndBounds() {
        Id id=packet('HH-0058'); User u=DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); User staff=DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit'); DocumentTestUsers.share(new List<Id>{id},staff.Id,'Edit');
        SetReplyBy.Input r=new SetReplyBy.Input(); r.packetId=id; r.replyBy='2026-12-30';
        System.runAs(staff) { Assert.isFalse(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok); }
        System.runAs(u) {
            Assert.isTrue(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok);
            r.replyBy='2026-12-14'; Assert.isFalse(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok);
            r.replyBy=''; Assert.isTrue(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok);
            Boolean refused=false; try { Database.update(new Household_Packet__c(Id=id,Reply_By__c=Date.today()),true,AccessLevel.USER_MODE); } catch (Exception e) { refused=true; } Assert.isTrue(refused);
        }
    }
    private class FixedWriter extends DocumentPromptWriter {
        public Integer calls = 0;
        public List<String> failures = new List<String>();
        public override String generate(String facts, String version) {
            calls++;
            Assert.isFalse(facts.contains('Quinn'));
            if (!failures.isEmpty()) {
                String result = failures.remove(0);
                return result;
            }
            return version == 'spanish' ? spanish() : plain();
        }
    }
    private static GenerateRequestRewrite.Input generateInput(Id id) {
        GenerateRequestRewrite.Input input = new GenerateRequestRewrite.Input();
        input.packetId = id;
        input.version = 'plain';
        return input;
    }
    @IsTest static void checksTwoHundredPackets() {
        List<Id> ids = DocumentSampleLoader.loadMixedCopies(200);
        ids[0] = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF, 'EinsteinGPTPromptTemplateUser'});
        DocumentTestUsers.share(ids, u.Id, 'Edit');
        List<GenerateRequestRewrite.Input> requests = new List<GenerateRequestRewrite.Input>();
        for (Id id : ids) {
            requests.add(generateInput(id));
        }
        FixedWriter writer = new FixedWriter();
        GenerateRequestRewrite.writer = writer;
        System.runAs(u) {
            Test.startTest();
            List<GenerateRequestRewrite.Output> results = GenerateRequestRewrite.generate(requests);
            Test.stopTest();
            Assert.areEqual(200, results.size());
            Assert.isTrue(results[0].ok, results[0].errorMessage);
            for (Integer i = 1; i < 200; i++) {
                Assert.isFalse(results[i].ok);
                Assert.areEqual(GenerateRequestRewrite.TOO_MANY, results[i].errorMessage);
                Assert.areEqual('', results[i].approvalLine);
            }
            Assert.areEqual(1, writer.calls);
        }
    }
    @IsTest static void retriesThenReturnsOnlyCheckedText() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF, 'EinsteinGPTPromptTemplateUser'});
        DocumentTestUsers.share(new List<Id>{id}, u.Id, 'Edit');
        FixedWriter writer = new FixedWriter();
        writer.failures.add(plain().replace('three', 'two'));
        GenerateRequestRewrite.writer = writer;
        System.runAs(u) {
            GenerateRequestRewrite.Output result = GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{generateInput(id)})[0];
            Assert.isTrue(result.ok, result.errorMessage);
            Assert.areEqual(2, writer.calls);
            Assert.isFalse(result.reviewText.contains('[job-'));
        }
    }
    @IsTest static void refusesAfterAllAttempts() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF, 'EinsteinGPTPromptTemplateUser'});
        DocumentTestUsers.share(new List<Id>{id}, u.Id, 'Edit');
        FixedWriter writer = new FixedWriter();
        writer.failures.addAll(new List<String>{'bad', 'bad', 'bad'});
        GenerateRequestRewrite.writer = writer;
        System.runAs(u) {
            GenerateRequestRewrite.Output result = GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{generateInput(id)})[0];
            Assert.isFalse(result.ok);
            Assert.areEqual(3, writer.calls);
            Assert.areEqual('', result.approvalLine);
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c);
        }
    }
    @IsTest static void templatePermissionIsRequired() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id}, u.Id, 'Edit');
        FixedWriter writer = new FixedWriter();
        GenerateRequestRewrite.writer = writer;
        System.runAs(u) {
            GenerateRequestRewrite.Output result = GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{generateInput(id)})[0];
            Assert.isFalse(result.ok);
            Assert.areEqual(GenerateRequestRewrite.NO_TEMPLATE_PERMISSION, result.errorMessage);
            Assert.areEqual(0, writer.calls);
        }
    }    private class UnavailableWriter extends DocumentPromptWriter {
        public override String generate(String facts, String version) {
            throw new DocumentRewrites.RewriteException('service unavailable');
        }
    }
    @IsTest static void serviceFailureSavesNothing() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF, 'EinsteinGPTPromptTemplateUser'});
        DocumentTestUsers.share(new List<Id>{id}, u.Id, 'Edit');
        GenerateRequestRewrite.writer = new UnavailableWriter();
        System.runAs(u) {
            GenerateRequestRewrite.Output result = GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{generateInput(id)})[0];
            Assert.isFalse(result.ok);
            Assert.isTrue(result.errorMessage.contains('writing service'));
            Assert.areEqual('', result.requestKey);
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c);
        }
    }
    @IsTest static void emptyGenerationSavesNothing() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF, 'EinsteinGPTPromptTemplateUser'});
        DocumentTestUsers.share(new List<Id>{id}, u.Id, 'Edit');
        FixedWriter writer = new FixedWriter();
        writer.failures.add('');
        GenerateRequestRewrite.writer = writer;
        System.runAs(u) {
            GenerateRequestRewrite.Output result = GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{generateInput(id)})[0];
            Assert.isFalse(result.ok);
            Assert.isTrue(result.errorMessage.contains('returned no text'));
            Assert.areEqual(1, writer.calls);
            Assert.areEqual('', result.requestKey);
        }
    }

}
