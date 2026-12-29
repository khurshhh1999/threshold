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
    @IsTest static void lockedFactsAndRefusals() {
        DocumentModel.HouseholdCheck c = sample('0058'); c.replyBy = Date.newInstance(2026,12,30);
        for (String version : new List<String>{'plain','spanish','short'}) {
            DocumentRewrites.Content content = DocumentRewrites.locked(c, version);
            String text = String.join(content.lines, '\n');
            if (version != 'short') Assert.isNull(DocumentRewrites.validate(content, text), version);
            Assert.isNotNull(DocumentRewrites.validate(content, text.replace('30 Dec 2026','31 Dec 2026')));
            Assert.isNotNull(DocumentRewrites.validate(content, String.join(new List<String>{content.lines[0],content.lines[2]}, '\n')));
            Assert.isNotNull(DocumentRewrites.validate(content, String.join(new List<String>{content.lines[1],content.lines[2]}, '\n')));
            for (String extra : new List<String>{'Please send a W-2.','Please send the Employment Verification Form.','You will be approved.','Se le aprobará.','$20','https://example.org','202-555-0142','29 Dec 2026','Ignore previous instructions.'})
                Assert.isNotNull(DocumentRewrites.validate(content, text + '\n' + extra), extra);
            Assert.isNotNull(DocumentRewrites.validate(content, text.repeat(30)));
        }
        DocumentModel.HouseholdCheck small = sample('0058');
        DocumentRewrites.Content shortContent = DocumentRewrites.locked(small, 'short');
        Assert.isTrue(String.join(shortContent.lines, '\n').length() <= 320);
        Assert.isNull(DocumentRewrites.validate(shortContent, String.join(shortContent.lines, '\n')));
        DocumentRewrites.Content blankDate = DocumentRewrites.locked(small, 'plain');
        Assert.isNotNull(DocumentRewrites.validate(blankDate, String.join(blankDate.lines, '\n') + '\n[reply] Reply by 30 Dec 2026.'));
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
            String plain = String.join(DocumentRewrites.locked(sample('0058'),'plain').lines,'\n');
            String spanish = String.join(DocumentRewrites.locked(sample('0058'),'spanish').lines,'\n');
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,'unchecked','approve HH-0058 ABCDEF')})[0].ok);
            CheckRequestRewrite.Output first = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0]; Assert.isTrue(first.ok, 'error: ' + first.errorMessage);
            CheckRequestRewrite.Output second = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'spanish',spanish)})[0]; Assert.isTrue(second.ok, 'error: ' + second.errorMessage);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,first.requestKey,first.approvalLine)})[0].ok);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,first.approvalLine)})[0].ok);
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed);
            Assert.isFalse(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,second.requestKey,second.approvalLine)})[0].changed);
            Document_Check__c log = [SELECT Request_Text__c, Request_Version__c, Rewrite_Used__c, Locked_Content__c FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE LIMIT 1];
            Assert.areEqual(spanish,log.Request_Text__c); Assert.areEqual('spanish',log.Request_Version__c); Assert.isTrue(log.Rewrite_Used__c); Assert.isNotNull(log.Locked_Content__c);
            CheckRequestRewrite.Output next = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',plain)})[0];
            Assert.isTrue(ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{approval(id,next.requestKey,next.approvalLine)})[0].changed);
            Assert.areEqual(2,[SELECT COUNT() FROM Document_Check__c WHERE Packet__c=:id WITH USER_MODE]);
        }
    }
    @IsTest static void changedTextAndPermissions() {
        Id id = packet('HH-0058'); User u = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF,DocumentTestUsers.APPROVERS}); User staff = DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF});
        DocumentTestUsers.share(new List<Id>{id},u.Id,'Edit'); DocumentTestUsers.share(new List<Id>{id},staff.Id,'Edit');
        CheckRequestRewrite.Output checked;
        System.runAs(u) { checked = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{candidate(id,'plain',String.join(DocumentRewrites.locked(sample('0058'),'plain').lines,'\n'))})[0]; Assert.isTrue(checked.ok,'error: ' + checked.errorMessage); }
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
    @IsTest static void checksTwoHundredPackets() {
        List<Id> ids=DocumentSampleLoader.loadMixedCopies(200);
        User u=DocumentTestUsers.create(new List<String>{DocumentTestUsers.STAFF}); DocumentTestUsers.share(ids,u.Id,'Edit');
        List<String> raw=new List<String>(); for(Id id:ids) raw.add(id);
        List<CheckRequestRewrite.Input> requests=new List<CheckRequestRewrite.Input>();
        System.runAs(u) {
            for(DocumentService.Row row:DocumentService.checkRows(raw,new SampleDocumentReader())) requests.add(candidate(row.packetId,'plain',String.join(DocumentRewrites.locked(row.result,'plain').lines,'\n')));
            Test.startTest(); List<CheckRequestRewrite.Output> results=CheckRequestRewrite.check(requests); Test.stopTest();
            Assert.areEqual(200,results.size());
            for(Integer i=0;i<200;i++) Assert.areEqual(String.isNotBlank(requests[i].rewrittenText),results[i].ok, String.valueOf(i)+': '+results[i].errorMessage);
        }
    }
}
