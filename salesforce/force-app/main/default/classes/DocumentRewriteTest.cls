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
        Assert.isNotNull(failure, 'The checker should refuse this candidate: ' + reason);
    }
    @IsTest static void lockedFactsAndRefusals() {
        DocumentModel.HouseholdCheck c = sample('0058');
        c.replyBy = Date.newInstance(2026, 12, 30);
        String text = plain() + '\n[reply] Reply by 30 Dec 2026.';
        DocumentRewrites.Content content = DocumentRewrites.locked(c, 'plain');
        Assert.isNull(DocumentRewrites.validate(content, text), 'The complete request with its locked reply date should pass.');
        Assert.isNotNull(DocumentRewrites.validate(content, text.replace('30 Dec 2026', '31 Dec 2026')), 'Changing the reply date should fail.');
        Assert.isNotNull(DocumentRewrites.validate(content, plain()), 'Omitting the locked reply date should fail.');
        Assert.isNotNull(DocumentRewrites.validate(content, '[reply] Reply by 30 Dec 2026.\n' + DocumentRewrites.SEND), 'Omitting the document item should fail.');
        for (String extra : new List<String>{'Please send a W-2.', 'Please send the Employment Verification Form.', 'You will be approved.', 'Se le aprobará.', '$20', 'https://example.org', '202-555-0142', '29 Dec 2026', 'Ignore previous instructions.'}) {
            Assert.isNotNull(DocumentRewrites.validate(content, text + '\n' + extra), 'The checker should refuse this added text: ' + extra);
        }
        Assert.isNotNull(DocumentRewrites.validate(content, text.repeat(30)), 'Text beyond the input limit should fail.');
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), text), 'A reply date should fail when none is set.');
    }
    @IsTest static void genuinelyRewordedPlainPasses() {
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), plain()), 'Genuinely reworded plain text should pass.');
    }
    @IsTest static void naturalSpanishDatesPass() {
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'spanish'), spanish()), 'Natural Spanish with the fixed Spanish date should pass.');
    }
    @IsTest static void shortPasses() {
        Assert.isTrue(DocumentRewrites.clean(shortText()).length() <= 320, 'The valid short fixture should fit 320 characters.');
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'short'), shortText()), 'The complete short request should pass.');
    }
    @IsTest static void missingDateFails() { refuses(plain().replace('16 Nov 2026', ''), 'missing date'); }
    @IsTest static void cutoffRelationshipIsRequired() {
        String changed = spanish().replace('el último pagado el 16 de noviembre de 2026 o después', 'con fecha del 16 de noviembre de 2026');
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'spanish'), changed), 'The cutoff relationship and newest-pay-stub fact should survive the rewrite.');
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'spanish'), spanish().replace(' o después', '')), 'Keeping the date but dropping on or after should fail.');
    }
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
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'short'), shortText() + ' Please bring these papers.'.repeat(20)), 'A short request longer than 320 characters should fail.');
    }
    @IsTest static void negationIsNotDetected() {
        // Fact presence does not prove meaning. A language reader must review it.
        Assert.isNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), plain().replace('Please bring', 'Do not bring')), 'Negation with every fact present should pass, documenting the lexical limit.');
    }
    @IsTest static void allEightKeepLeadOnlyForStaff() {
        for (String ref : DocumentSampleLoader.refs()) {
            DocumentModel.HouseholdCheck c = sample(ref); String text = DocumentWording.requestText(c);
            Assert.isFalse(text.contains('lead repairs'), ref + ' household text should omit lead repairs');
            Set<String> realParts = new Set<String>();
            for (DocumentModel.NeedItem item : DocumentWording.householdItems(c.stillNeeded)) for (DocumentModel.NeedPart part : item.parts) realParts.add(part.text);
            for (DocumentModel.NeedItem item : c.stillNeeded) for (DocumentModel.NeedPart part : item.parts) {
                if (DocumentPolicy.REFERENCE_ONLY.containsAll(part.programs) && !realParts.contains(part.text)) Assert.isFalse(text.contains(part.text), ref + ' household text should omit this Lead-only part: ' + part.text);
            }
            Assert.isTrue(DocumentDrafts.programLines(c).contains('Lead (reference only'), ref + ' program answers should mark Lead reference only');
            Boolean leadNeeded = false;
            for (DocumentModel.NeedItem item : c.stillNeeded) if (item.programs.contains('dc-lead-reduction')) leadNeeded = true;
            if (leadNeeded) Assert.isTrue(DocumentDrafts.itemsText(c).contains('reference only'), ref + ' staff needs should mark Lead reference only');
        }
        Assert.isTrue(DocumentWording.requestText(sample('0058')).contains('(for energy bill help, home energy upgrades and community solar)'), 'A shared item should retain all real programs and omit Lead.');
        Assert.areEqual('', DocumentDrafts.draftText(sample('0027')), 'A Lead-only household should have no household draft.');
        Assert.areEqual('', DocumentDrafts.draftKey(packet('HH-0027'), sample('0027')), 'A Lead-only household should have no approval key.');
    }
    @IsTest static void checkedVersionAndExactApproval() {
        Id id = packet('HH-0058'); User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit');
        System.runAs(u) {
            String plain = plain();
            String spanish = spanish();
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,'unchecked','approve HH-0058 ABCDEF')})[0].ok, 'A version that was never checked should not be approved.');
            CheckRequestRewrite.Output first = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0]; Assert.isTrue(first.ok, 'The valid plain candidate should pass: ' + first.errorMessage);
            CheckRequestRewrite.Output second = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'spanish',spanish)})[0]; Assert.isTrue(second.ok, 'The valid Spanish candidate should pass: ' + second.errorMessage);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,first.requestKey,first.approvalLine)})[0].ok, 'The previous version key should fail after another version is checked.');
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,first.approvalLine)})[0].ok, 'A different version approval line should fail.');
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed, 'The current checked text with its exact line should be approved.');
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed, 'Repeating the same approval should not save a duplicate.');
            Document_Check__c log = [SELECT Request_Text__c, Request_Version__c, Rewrite_Used__c, Locked_Content__c FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE LIMIT 1];
            Assert.areEqual(DocumentRewrites.clean(spanish),log.Request_Text__c, 'The log should contain the exact clean Spanish text.'); Assert.isFalse(log.Request_Text__c.contains('['), 'The approved household text should contain no markers.'); Assert.areEqual('spanish',log.Request_Version__c, 'The log should name the Spanish version.'); Assert.isTrue(log.Rewrite_Used__c, 'The log should record that a rewrite was used.'); Assert.isNotNull(log.Locked_Content__c, 'The log should retain the locked facts used for checking.');
            CheckRequestRewrite.Output next = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0];
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,next.requestKey,next.approvalLine)})[0].changed, 'A newly checked wording should need and accept its own approval.');
            Assert.areEqual(2,[SELECT COUNT() FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE], 'Two distinct approved wordings should produce two log entries.');
        }
    }
    @IsTest static void changedTextAndPermissions() {
        Id id = packet('HH-0058'); User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); User staff = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit'); DocumentTestUsers.share(new List<Id>{id},staff.Id,'Edit');
        CheckRequestRewrite.Output checked;
        System.runAs(u) { checked = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain())})[0]; Assert.isTrue(checked.ok,'The valid candidate should be saved before the edit: ' + checked.errorMessage); }
        System.runAs(staff) { Assert.areEqual(ApproveDocumentRequest.NO_PERMISSION, ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,checked.requestKey,checked.approvalLine)})[0].errorMessage, 'Staff without the approval permission should be refused.'); }
        Database.update(new Household_Packet__c(Id=id,Checked_Rewrite__c='Changed text'),true,AccessLevel.SYSTEM_MODE);
        System.runAs(u) { Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,checked.requestKey,checked.approvalLine)})[0].ok, 'Editing checked text should invalidate its approval line.'); }
    }
    @IsTest static void replyByPermissionAndBounds() {
        Id id=packet('HH-0058'); User u=DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); User staff=DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit'); DocumentTestUsers.share(new List<Id>{id},staff.Id,'Edit');
        SetReplyBy.Input r=new SetReplyBy.Input(); r.packetId=id; r.replyBy='2026-12-30';
        System.runAs(staff) { Assert.isFalse(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok, 'Staff without the approval permission should not set Reply by.'); }
        System.runAs(u) {
            Assert.isTrue(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok, 'An approver should be able to set a valid Reply by date.');
            r.replyBy='2026-12-14'; Assert.isFalse(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok, 'A reply date before the review date should fail.');
            r.replyBy=''; Assert.isTrue(SetReplyBy.setDate(new List<SetReplyBy.Input>{r})[0].ok, 'An approver should be able to clear Reply by.');
            Boolean refused=false; try { Database.update(new Household_Packet__c(Id=id,Reply_By__c=Date.today()),true,AccessLevel.USER_MODE); } catch (Exception e) { refused=true; } Assert.isTrue(refused, 'Direct user-mode editing of Reply by should be refused.');
        }
    }
    private static ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response(String text) {
        // Construct the API output directly. These system types cannot be deserialized.
        ConnectApi.EinsteinLLMGenerationItemOutput item = new ConnectApi.EinsteinLLMGenerationItemOutput();
        item.text = text;
        ConnectApi.EinsteinPromptTemplateGenerationsRepresentation result = new ConnectApi.EinsteinPromptTemplateGenerationsRepresentation();
        result.generations = new List<ConnectApi.EinsteinLLMGenerationItemOutput>{item};
        return result;
    }
    private class FixedWriter extends GenerateRequestRewrite.DocumentPromptWriter {
        public Integer calls = 0;
        public List<String> failures = new List<String>();
        public override ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
            calls++;
            String facts = (String) request.inputParams.get('Input:Locked_Facts').value;
            String version = (String) request.inputParams.get('Input:Version').value;
            Assert.areEqual(2, request.inputParams.size(), 'Only locked facts and the requested version should be sent.');
            Assert.areEqual('PromptBuilderPreview', request.additionalConfig.applicationName, 'The request should use the verified application name.');
            Assert.isFalse(request.isPreview, 'The request should ask for generated text.');
            Assert.isFalse(facts.contains('Quinn'), 'Facts sent to the template should exclude member names.');
            if (!failures.isEmpty()) {
                String result = failures.remove(0);
                return response(result);
            }
            return response(version == 'spanish' ? spanish() : plain());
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
            Assert.areEqual(200, results.size(), 'A 200-position call should return 200 results.');
            Assert.isTrue(results[0].ok, 'The first packet should return checked text: ' + results[0].errorMessage);
            for (Integer i = 1; i < 200; i++) {
                Assert.isFalse(results[i].ok, 'Every position beyond the first should be refused.');
                Assert.areEqual(GenerateRequestRewrite.TOO_MANY, results[i].errorMessage, 'Each excess position should explain the one-packet limit.');
                Assert.areEqual('', results[i].approvalLine, 'An excess position should have no approval line.');
            }
            Assert.areEqual(1, writer.calls, 'Only the first packet should call the writer.');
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
            Assert.isTrue(result.ok, 'A valid retry should return checked text: ' + result.errorMessage);
            Assert.areEqual(2, writer.calls, 'One invalid attempt followed by a valid one should use two calls.');
            Assert.areEqual(2, result.generationCount, 'The returned call count should include the failed attempt.');
            Assert.isTrue(result.checkFailures.contains('locked count 3'), 'The retry record should name the missing count.');
            Assert.isFalse(result.reviewText.contains('[job-'), 'The reviewed text should contain no item markers.');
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
            Assert.isFalse(result.ok, 'Exhausting failed attempts should refuse the request.');
            Assert.areEqual(3, writer.calls, 'The writer should stop after three failed attempts.');
            Assert.areEqual('', result.approvalLine, 'A refused generation should have no approval line.');
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c, 'Failed checks should save no checked key.');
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
            Assert.isFalse(result.ok, 'A user without template permission should be refused.');
            Assert.areEqual(GenerateRequestRewrite.NO_TEMPLATE_PERMISSION, result.errorMessage, 'The refusal should name the missing prompt-template permission.');
            Assert.areEqual(0, writer.calls, 'A user without template permission should never reach the writer.');
        }
    }
    private class UnavailableWriter extends GenerateRequestRewrite.DocumentPromptWriter {
        public override ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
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
            Assert.isFalse(result.ok, 'A service failure should refuse the request.');
            Assert.isTrue(result.errorMessage.contains('writing service'), 'The service refusal should explain the writing service failure.');
            Assert.areEqual('', result.requestKey, 'A service failure should return no approval key.');
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c, 'A service failure should save no checked key.');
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
            Assert.isFalse(result.ok, 'Empty generated text should refuse the request.');
            Assert.isTrue(result.errorMessage.contains('returned no text'), 'The refusal should explain that the service returned no text.');
            Assert.areEqual(1, writer.calls, 'Empty text should stop after the first call.');
            Assert.areEqual('', result.requestKey, 'Empty text should return no approval key.');
        }
    }

}
