/**
 * The rewrite feature end to end: writing with a stand-in for the model,
 * saving, approving, the reply-by date and who may do each. What the word
 * check accepts and refuses is in DocumentRewriteCheckTest.
 */
@IsTest
private class DocumentRewriteTest {
    private static final String TEMPLATE_USER = 'EinsteinGPTPromptTemplateUser';

    @TestSetup
    static void setup() {
        DocumentSampleLoader.loadMainHouseholds();
    }

    // ------------------------------------------------------------------
    // Helpers

    private static Id packet(String ref) {
        return [SELECT Id FROM Household_Packet__c WHERE Household_Ref__c = :ref WITH SYSTEM_MODE LIMIT 1].Id;
    }

    private static Household_Packet__c saved(Id packetId) {
        return [
            SELECT Request_Status__c, Approved_Text_Key__c, Reply_By__c, Checked_Key__c, Checked_Rewrite__c, Checked_Version__c
            FROM Household_Packet__c
            WHERE Id = :packetId
            WITH SYSTEM_MODE
        ];
    }

    private static Integer logCount() {
        return [SELECT COUNT() FROM Document_Check__c WITH SYSTEM_MODE];
    }

    private static DocumentModel.HouseholdCheck sample(String ref) {
        return DocumentChecker.check(DocumentSampleLoader.packetFromSample(ref, false));
    }

    /** A user who can edit these packets through sharing, with only the given permission sets. */
    private static User userWith(List<String> permissionSets, List<Id> packetIds) {
        User u = DocumentTestUsers.create(permissionSets);
        DocumentTestUsers.share(packetIds, u.Id, 'Edit');
        return u;
    }

    private static User approver(Id packetId) {
        return userWith(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS }, new List<Id>{ packetId });
    }

    private static User writerUser(Id packetId) {
        return userWith(new List<String>{ DocumentTestUsers.STAFF, TEMPLATE_USER }, new List<Id>{ packetId });
    }

    private static CheckRequestRewrite.Output check(Id packetId, String version, String text) {
        CheckRequestRewrite.Input request = new CheckRequestRewrite.Input();
        request.packetId = packetId;
        request.version = version;
        request.rewrittenText = text;
        return CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{ request })[0];
    }

    private static ApproveDocumentRequest.Output approve(Id packetId, String key, String line) {
        ApproveDocumentRequest.Input request = new ApproveDocumentRequest.Input();
        request.packetId = packetId;
        request.requestKey = key;
        request.personWords = line;
        return ApproveDocumentRequest.approve(new List<ApproveDocumentRequest.Input>{ request })[0];
    }

    private static DraftDocumentRequest.Output draft(Id packetId) {
        DraftDocumentRequest.Input request = new DraftDocumentRequest.Input();
        request.packetId = packetId;
        return DraftDocumentRequest.draft(new List<DraftDocumentRequest.Input>{ request })[0];
    }

    /** A date no test day can pass: ten days from now, and never before the samples' review date. */
    private static Date laterDay() {
        return DocumentPackets.todayInOrg().addDays(10);
    }

    private static final List<String> MONTHS_EN = new List<String>{ 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' };
    private static final List<String> MONTHS_ES = new List<String>{ 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre' };

    /** "12 January 2027", as a person types it. */
    private static String inWords(Date day) {
        return day.day() + ' ' + MONTHS_EN[day.month() - 1] + ' ' + day.year();
    }

    /** words is what the person typed. modelDate is what the chat model passes. */
    private static SetReplyBy.Input replyByInput(Id packetId, String words, String modelDate) {
        SetReplyBy.Input request = new SetReplyBy.Input();
        request.packetId = packetId;
        request.personWords = words;
        request.replyBy = modelDate;
        return request;
    }

    private static SetReplyBy.Output setReplyBy(Id packetId, String words, String modelDate) {
        return SetReplyBy.setDate(new List<SetReplyBy.Input>{ replyByInput(packetId, words, modelDate) })[0];
    }

    private static SetReplyBy.Output setReplyBy(Id packetId, Date day) {
        return setReplyBy(packetId, 'Reply by ' + inWords(day), DocumentDates.iso(day));
    }

    private static List<Document_Check__c> replyByLogs() {
        return [SELECT Note__c, Request_Key__c, Review_Date__c FROM Document_Check__c WHERE Action__c = :SetReplyBy.LOG_ACTION WITH SYSTEM_MODE ORDER BY CreatedDate, Name];
    }

    private static GenerateRequestRewrite.Input generateInput(String packetId, String version) {
        GenerateRequestRewrite.Input request = new GenerateRequestRewrite.Input();
        request.packetId = packetId;
        request.version = version;
        return request;
    }

    private static GenerateRequestRewrite.Output generate(String packetId, String version) {
        return GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>{ generateInput(packetId, version) })[0];
    }

    private static String plain() {
        return '[job-m1:a] Please bring your three most recent pay stubs in a row from Quillfeather Bakery, the newest paid on or after 16 Nov 2026, for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND;
    }

    private static String spanish() {
        return '[job-m1:a] Para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria, entregue tres recibos de sueldo recientes y consecutivos de Quillfeather Bakery, el último pagado el 16 de noviembre de 2026 o después.\n' + DocumentRewrites.SEND_ES;
    }

    private static ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response(String text) {
        // Built directly: these system types can't be read from JSON.
        ConnectApi.EinsteinLLMGenerationItemOutput item = new ConnectApi.EinsteinLLMGenerationItemOutput();
        item.text = text;
        ConnectApi.EinsteinPromptTemplateGenerationsRepresentation result = new ConnectApi.EinsteinPromptTemplateGenerationsRepresentation();
        result.generations = new List<ConnectApi.EinsteinLLMGenerationItemOutput>{ item };
        return result;
    }

    /** Stands in for the model. Gives the planned bad answers first, then a good one. */
    private class FixedWriter extends GenerateRequestRewrite.DocumentPromptWriter {
        public Integer calls = 0;
        public List<String> failures = new List<String>();
        public String lastFacts;

        public override ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
            calls++;
            String facts = (String) request.inputParams.get('Input:Locked_Facts').value;
            String version = (String) request.inputParams.get('Input:Version').value;
            lastFacts = facts;
            Assert.areEqual(0, Limits.getDmlStatements() - dmlAtStart, 'Nothing may be saved before the model is called.');
            Assert.areEqual(2, request.inputParams.size(), 'Only locked facts and the requested version should be sent.');
            Assert.areEqual('PromptBuilderPreview', request.additionalConfig.applicationName, 'The request should use the verified application name.');
            Assert.isFalse(request.isPreview, 'The request should ask for generated text.');
            Assert.areEqual(version == 'spanish' ? 'es_MX' : 'en_US', request.outputLanguage, 'The request should name the language of the version.');
            Assert.isFalse(facts.contains('Quinn'), 'Facts sent to the template should exclude member names.');
            if (!failures.isEmpty()) {
                return response(failures.remove(0));
            }
            return response(version == 'spanish' ? spanish() : plain());
        }
    }
    private static Integer dmlAtStart = 0;

    private static FixedWriter useFixedWriter() {
        FixedWriter writer = new FixedWriter();
        GenerateRequestRewrite.writer = writer;
        return writer;
    }

    private class UnavailableWriter extends GenerateRequestRewrite.DocumentPromptWriter {
        public override ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
            throw new DocumentRewrites.RewriteException('service unavailable');
        }
    }

    // ------------------------------------------------------------------
    // Lead is reference only

    @IsTest
    static void allEightKeepLeadOnlyForStaff() {
        for (String ref : DocumentSampleLoader.refs()) {
            DocumentModel.HouseholdCheck c = sample(ref);
            String text = DocumentWording.requestText(c);
            Assert.isFalse(text.contains('lead repairs'), ref + ' household text should omit lead repairs');
            Set<String> realParts = new Set<String>();
            for (DocumentModel.NeedItem item : DocumentWording.householdItems(c.stillNeeded)) {
                for (DocumentModel.NeedPart part : item.parts) {
                    realParts.add(part.text);
                }
            }
            Boolean leadNeeded = false;
            for (DocumentModel.NeedItem item : c.stillNeeded) {
                leadNeeded = leadNeeded || item.programs.contains('dc-lead-reduction');
                for (DocumentModel.NeedPart part : item.parts) {
                    if (DocumentPolicy.REFERENCE_ONLY.containsAll(part.programs) && !realParts.contains(part.text)) {
                        Assert.isFalse(text.contains(part.text), ref + ' household text should omit this Lead-only part: ' + part.text);
                    }
                }
            }
            Assert.isTrue(DocumentDrafts.programLines(c).contains('Lead (reference only'), ref + ' program answers should mark Lead reference only');
            if (leadNeeded) {
                Assert.isTrue(DocumentDrafts.itemsText(c).contains('reference only'), ref + ' staff needs should mark Lead reference only');
            }
        }
        Assert.isTrue(DocumentWording.requestText(sample('0058')).contains('(for energy bill help, home energy upgrades and community solar)'), 'A shared item should retain all real programs and omit Lead.');
        Assert.areEqual('', DocumentDrafts.draftText(sample('0027')), 'A Lead-only household should have no household draft.');
        Assert.areEqual('', DocumentDrafts.draftKey(packet('HH-0027'), sample('0027')), 'A Lead-only household should have no approval key.');
    }

    @IsTest
    static void aLeadOnlyHouseholdThatCantBeConfirmedNeedsAPerson() {
        // With no employer on the newest stub, income can't be confirmed, and only Lead still wants papers.
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0027', false);
        p.papers[0].fields.remove('employer');
        DocumentModel.HouseholdCheck c = DocumentChecker.check(p);
        Assert.isFalse(c.stillNeeded.isEmpty(), 'Lead should still list papers for staff.');
        Assert.isFalse(DocumentWording.hasHouseholdRequest(c), 'The household should be asked for nothing.');
        Assert.areEqual('Needs a person', c.queue, 'Request needed should never come with nothing to request.');
    }

    // ------------------------------------------------------------------
    // Saving and approving a checked version

    @IsTest
    static void checkedVersionAndExactApproval() {
        Id id = packet('HH-0058');
        System.runAs(approver(id)) {
            Assert.isFalse(approve(id, 'unchecked', 'approve HH-0058 ABCDEF').ok, 'A version that was never checked should not be approved.');
            CheckRequestRewrite.Output first = check(id, 'plain', plain());
            Assert.isTrue(first.ok, 'The valid plain candidate should pass: ' + first.errorMessage);
            CheckRequestRewrite.Output second = check(id, 'spanish', spanish());
            Assert.isTrue(second.ok, 'The valid Spanish candidate should pass: ' + second.errorMessage);
            Assert.isFalse(approve(id, first.requestKey, first.approvalLine).ok, 'The previous version key should fail after another version is checked.');
            Assert.isFalse(approve(id, second.requestKey, first.approvalLine).ok, 'A different version approval line should fail.');
            Assert.isTrue(approve(id, second.requestKey, second.approvalLine).changed, 'The current checked text with its exact line should be approved.');
            Assert.isFalse(approve(id, second.requestKey, second.approvalLine).changed, 'Repeating the same approval should not save a duplicate.');

            Document_Check__c log = [SELECT Request_Text__c, Request_Version__c, Rewrite_Used__c, Locked_Content__c FROM Document_Check__c WHERE Packet__c = :id WITH USER_MODE LIMIT 1];
            Assert.areEqual(DocumentRewrites.clean(spanish()), log.Request_Text__c, 'The log should contain the exact clean Spanish text.');
            Assert.isFalse(log.Request_Text__c.contains('['), 'The approved household text should contain no markers.');
            Assert.areEqual('spanish', log.Request_Version__c, 'The log should name the Spanish version.');
            Assert.isTrue(log.Rewrite_Used__c, 'The log should record that a rewrite was used.');
            Assert.isNotNull(log.Locked_Content__c, 'The log should retain the locked facts used for checking.');

            CheckRequestRewrite.Output next = check(id, 'plain', plain());
            Assert.isTrue(approve(id, next.requestKey, next.approvalLine).changed, 'A newly checked wording should need and accept its own approval.');
            Assert.areEqual(2, [SELECT COUNT() FROM Document_Check__c WHERE Packet__c = :id WITH USER_MODE], 'Two distinct approved wordings should produce two log entries.');
        }
    }

    @IsTest
    static void approvingTheTemplateNeverApprovesARewrite() {
        Id id = packet('HH-0058');
        System.runAs(approver(id)) {
            CheckRequestRewrite.Output rewrite = check(id, 'spanish', spanish());
            DraftDocumentRequest.Output template = draft(id);
            Assert.areNotEqual(template.requestKey, rewrite.requestKey, 'Each version should have its own key.');
            Assert.isFalse(approve(id, rewrite.requestKey, template.approvalLine).ok, 'The template line should not approve the Spanish text.');
            Assert.isFalse(approve(id, template.requestKey, rewrite.approvalLine).ok, 'The Spanish line should not approve the template.');
            Assert.isTrue(approve(id, template.requestKey, template.approvalLine).changed, 'The template should still approve as before.');

            Document_Check__c log = [SELECT Request_Text__c, Request_Version__c, Rewrite_Used__c FROM Document_Check__c WHERE Packet__c = :id WITH USER_MODE LIMIT 1];
            Assert.areEqual('template', log.Request_Version__c, 'The log should name the template.');
            Assert.isFalse(log.Rewrite_Used__c, 'The log should say no rewrite was used.');
            Assert.areEqual(template.draftText, log.Request_Text__c, 'The log should hold the exact template text.');
            Assert.isTrue(draft(id).alreadyApproved, 'The template should now say it was approved.');
            Assert.isFalse(approve(id, rewrite.requestKey, 'yes').ok, 'The Spanish text should still need its own line.');
        }
    }

    @IsTest
    static void changedTextAndPermissions() {
        Id id = packet('HH-0058');
        User u = approver(id);
        User staff = userWith(new List<String>{ DocumentTestUsers.STAFF }, new List<Id>{ id });
        CheckRequestRewrite.Output checked;
        System.runAs(u) {
            checked = check(id, 'plain', plain());
            Assert.isTrue(checked.ok, 'The valid candidate should be saved before the edit: ' + checked.errorMessage);
        }
        System.runAs(staff) {
            Assert.areEqual(ApproveDocumentRequest.NO_PERMISSION, approve(id, checked.requestKey, checked.approvalLine).errorMessage, 'Staff without the approval permission should be refused.');
        }
        Database.update(new Household_Packet__c(Id = id, Checked_Rewrite__c = 'Changed text'), true, AccessLevel.SYSTEM_MODE);
        System.runAs(u) {
            Assert.isFalse(approve(id, checked.requestKey, checked.approvalLine).ok, 'Editing checked text should invalidate its approval line.');
        }
    }

    @IsTest
    static void aNewReviewDateInvalidatesACheckedRewrite() {
        Id id = packet('HH-0058');
        User u = approver(id);
        CheckRequestRewrite.Output checked;
        System.runAs(u) {
            checked = check(id, 'spanish', spanish());
            Assert.isTrue(checked.ok, 'The Spanish candidate should pass first: ' + checked.errorMessage);
        }
        Database.update(new Household_Packet__c(Id = id, Review_Date__c = Date.newInstance(2026, 12, 16)), true, AccessLevel.SYSTEM_MODE);
        System.runAs(u) {
            Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, approve(id, checked.requestKey, checked.approvalLine).errorMessage, 'A line made for another review date should be refused.');
        }
        Assert.areEqual(0, logCount(), 'Nothing should be logged.');
    }

    @IsTest
    static void savingAnotherTextEndsAnEarlierApproval() {
        Id id = packet('HH-0058');
        System.runAs(approver(id)) {
            CheckRequestRewrite.Output spanishText = check(id, 'spanish', spanish());
            Assert.isTrue(approve(id, spanishText.requestKey, spanishText.approvalLine).changed, 'The Spanish text should be approved first.');

            CheckRequestRewrite.Output same = check(id, 'spanish', spanish());
            Assert.areEqual('Approved', saved(id).Request_Status__c, 'Saving the same text again should keep its approval.');
            Assert.isFalse(same.reviewText.contains(CheckRequestRewrite.APPROVAL_ENDED), 'Nothing ended, so nothing should be said.');

            CheckRequestRewrite.Output refused = check(id, 'plain', plain().replace('three', 'two'));
            Assert.isFalse(refused.ok, 'A text that fails the check is not saved.');
            Assert.areEqual('Approved', saved(id).Request_Status__c, 'A refused text should not end the approval.');

            CheckRequestRewrite.Output plainText = check(id, 'plain', plain());
            Assert.areEqual('Not approved', saved(id).Request_Status__c, 'The record should not read as if the plain text were approved.');
            Assert.isNull(saved(id).Approved_Text_Key__c, 'The key of the approved text should be cleared.');
            Assert.isTrue(plainText.reviewText.startsWith(CheckRequestRewrite.APPROVAL_ENDED), 'The person should be told first: ' + plainText.reviewText);
            Assert.isTrue(plainText.reviewText.endsWith(plainText.approvalLine), 'The approval line should still be the last line.');
            Assert.areEqual(1, logCount(), 'The log should keep the earlier approval.');
            Assert.isFalse(approve(id, spanishText.requestKey, spanishText.approvalLine).ok, 'The line of the replaced text should approve nothing.');

            // The template is another text too.
            DraftDocumentRequest.Output template = draft(id);
            Assert.isTrue(approve(id, template.requestKey, template.approvalLine).changed, 'The template should be approved.');
            Assert.isTrue(check(id, 'spanish', spanish()).reviewText.startsWith(CheckRequestRewrite.APPROVAL_ENDED), 'A rewrite should end the approval of the template.');
            Assert.areEqual('Not approved', saved(id).Request_Status__c, 'The status should say so.');
        }
    }

    // ------------------------------------------------------------------
    // Reply by

    @IsTest
    static void replyByPermissionAndBounds() {
        Id id = packet('HH-0058');
        Date day = laterDay();
        User u = approver(id);
        User staff = userWith(new List<String>{ DocumentTestUsers.STAFF }, new List<Id>{ id });
        System.runAs(staff) {
            Assert.areEqual(SetReplyBy.NO_PERMISSION, setReplyBy(id, day).errorMessage, 'Staff without the approval permission should not set Reply by.');
        }
        Assert.isNull(saved(id).Reply_By__c, 'Nothing should be saved for staff.');
        System.runAs(u) {
            SetReplyBy.Output done = setReplyBy(id, day);
            Assert.isTrue(done.ok, 'An approver should be able to set a valid Reply by date: ' + done.errorMessage);
            Assert.areEqual(SetReplyBy.PAST, setReplyBy(id, Date.newInstance(2026, 12, 14)).errorMessage, 'A past date should fail.');
            Assert.areEqual(ReplyByAsked.NOT_CLEAR, setReplyBy(id, 'Reply by 30 February 2027', '2027-02-30').errorMessage, 'A day that is not in the calendar should fail.');
            Assert.areEqual(ReplyByAsked.NO_DATE, setReplyBy(id, 'Reply by next Friday', DocumentDates.iso(day)).errorMessage, 'Words that name no date should fail, whatever the model passes.');
            Assert.areEqual(day, saved(id).Reply_By__c, 'A refused date should change nothing.');
            Assert.isTrue(setReplyBy(id, 'Clear the reply-by date', '').ok, 'An approver should be able to clear Reply by.');
            Assert.isNull(saved(id).Reply_By__c, 'The date should be gone.');
            Boolean refused = false;
            try {
                Database.update(new Household_Packet__c(Id = id, Reply_By__c = Date.today()), true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                refused = true;
            }
            Assert.isTrue(refused, 'Direct user-mode editing of Reply by should be refused.');
        }
        Assert.areEqual(2, replyByLogs().size(), 'One entry for the date set and one for the date cleared.');
        // Read access to the household is not enough to change it.
        User reader = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ id }, reader.Id, 'Read');
        System.runAs(reader) {
            Assert.isFalse(setReplyBy(id, day).ok, 'An approver who can only read the packet should be refused.');
        }
        Assert.isNull(saved(id).Reply_By__c, 'Nothing should be saved for a reader.');
        Assert.areEqual(2, replyByLogs().size(), 'And nothing logged.');
    }

    @IsTest
    static void theModelsDateIsNeverSavedUnlessThePersonTypedIt() {
        Id id = packet('HH-0058');
        Date day = laterDay();
        String iso = DocumentDates.iso(day);
        System.runAs(approver(id)) {
            // No words at all, words with no date, and a date other than the typed one.
            Assert.areEqual(ReplyByAsked.NO_DATE, setReplyBy(id, null, iso).errorMessage, 'No words.');
            Assert.areEqual(ReplyByAsked.NO_DATE, setReplyBy(id, 'Set a reply-by date', iso).errorMessage, 'No date in the words.');
            Assert.areEqual(SetReplyBy.NOT_WHAT_WAS_TYPED, setReplyBy(id, 'Reply by ' + inWords(day), DocumentDates.iso(day.addDays(1))).errorMessage, 'Another date than the typed one.');
            Assert.areEqual(SetReplyBy.NOT_WHAT_WAS_TYPED, setReplyBy(id, 'Reply by ' + inWords(day), '').errorMessage, 'The model asks to clear, the person typed a date.');
            Assert.areEqual(SetReplyBy.NOT_WHAT_WAS_TYPED, setReplyBy(id, 'Clear the reply-by date', iso).errorMessage, 'The person asks to clear, the model passes a date.');
            Assert.areEqual(ReplyByAsked.OTHER_HOUSEHOLD, setReplyBy(id, 'Set HH-0027 to reply by ' + inWords(day), iso).errorMessage, 'Another household is named.');
            Assert.isNull(saved(id).Reply_By__c, 'Nothing should be saved.');
            Assert.areEqual(0, logCount(), 'Nothing should be logged.');
            Assert.isTrue(setReplyBy(id, 'Set HH-0058 to reply by ' + inWords(day), iso).ok, 'This household is named.');
            Assert.areEqual(day, saved(id).Reply_By__c);
        }
    }

    @IsTest
    static void aDateBeforeALaterReviewDateIsRefused() {
        Id id = packet('HH-0058');
        Date day = laterDay();
        Database.update(new Household_Packet__c(Id = id, Review_Date__c = day.addDays(5)), true, AccessLevel.SYSTEM_MODE);
        System.runAs(approver(id)) {
            Assert.areEqual(SetReplyBy.BEFORE_REVIEW, setReplyBy(id, day).errorMessage);
            Assert.isNull(saved(id).Reply_By__c);
        }
    }

    @IsTest
    static void readsAReplyByDateOnlyWhenItIsWrittenInFull() {
        Date day = Date.newInstance(2027, 1, 12);
        for (String words : new List<String>{
            'Reply by 12 January 2027', 'reply by 2027-01-12', 'Set the reply-by date to January 12, 2027', 'Set the reply-by date for HH-0058 to 12 Jan 2027.', 'Please set a deadline of 12th of January 2027',
            '12 January 2027', 'Jan. 12th, 2027', 'Tuesday 12 January 2027', 'Make it 12 January 2027 please', 'I need the papers by Tuesday, January 12, 2027', 'They must respond no later than 12 January 2027',
            'Can the reply-by date be 12 January 2027?', 'You may set the deadline to 12 January 2027', 'Responder a más tardar el 12 de enero de 2027', 'Fecha límite: martes 12 de enero del 2027', 'Reply by 2027-01-12, that is 12 January 2027'
        }) {
            ReplyByAsked.Answer read = ReplyByAsked.read(words, 'HH-0058');
            Assert.areEqual(day, read.day, words + ' ' + read.refusal);
            Assert.isFalse(read.clear, words);
        }
        for (String words : new List<String>{
            // No date, or not a full one.
            '', 'Yes', 'Set a reply-by date', 'Reply by Friday', 'Reply by next Friday', 'Reply by tomorrow', 'Reply by in two weeks', 'Reply by 12 January', 'Reply by January 2027', 'Reply by the 12th',
            // Digits that can be read two ways, or no real day.
            'Reply by 01/12/2027', 'Reply by 1/15/2027', 'Reply by 12.01.2027', 'Reply by 12-01-2027', 'Reply by 12/1/27', 'Reply by 31 April 2027', 'Reply by 2027-13-01', 'Reply by 2027-1-2',
            // More than one day, or a day that is moved, doubted or refused.
            'Reply by 12 January 2027 or 13 January 2027', 'Change it from 5 January 2027 to 12 January 2027', 'Reply by 5-12 January 2027', 'Reply by a week after 12 January 2027', 'Reply before 12 January 2027',
            'Reply by about 12 January 2027', 'Reply by Friday 12 January 2027', 'Reply by 10 or 12 January 2027', 'Reply by 12 January 2027, 5 days earlier', 'Don\'t set the deadline to 12 January 2027',
            'Not 12 January 2027', 'Remove the deadline of 12 January 2027', 'Is 12 January 2027 a good reply-by date?', 'What if they reply by 12 January 2027',
            // A date that is about something else.
            'Visit brief for HH-0058, the visit is on 12 January 2027', 'The review date is 12 January 2027', 'The pay stub is dated 12 January 2027',
            // The deadline must be asked for as one to clear.
            'Do not clear the reply-by date', 'Why remove the deadline?', 'Clear it', 'Remove the pay stub'
        }) {
            ReplyByAsked.Answer read = ReplyByAsked.read(words, 'HH-0058');
            Assert.isNull(read.day, words);
            Assert.isFalse(read.clear, words);
            Assert.isTrue(read.refusal == ReplyByAsked.NO_DATE || read.refusal == ReplyByAsked.NOT_CLEAR, words + ' ' + read.refusal);
        }
        Assert.areEqual(ReplyByAsked.NO_DATE, ReplyByAsked.read(null, 'HH-0058').refusal, 'No words.');
        for (String words : new List<String>{ 'Clear the reply-by date', 'Remove the deadline for HH-0058', 'No deadline please', 'Drop the reply by', 'Set the reply-by date to none', 'Quita la fecha límite' }) {
            ReplyByAsked.Answer read = ReplyByAsked.read(words, 'HH-0058');
            Assert.isTrue(read.clear, words + ' ' + read.refusal);
            Assert.isNull(read.day, words);
        }
    }

    @IsTest
    static void aNewReplyByDateEndsAnEarlierApproval() {
        Id id = packet('HH-0058');
        Date day = laterDay();
        System.runAs(approver(id)) {
            CheckRequestRewrite.Output checked = check(id, 'spanish', spanish());
            Assert.isTrue(approve(id, checked.requestKey, checked.approvalLine).changed, 'The Spanish text should be approved first.');

            Assert.isTrue(setReplyBy(id, 'Clear the reply-by date', '').ok, 'Clearing a date that is not set should be harmless.');
            Assert.areEqual('Approved', saved(id).Request_Status__c, 'Setting the same date should keep the approval.');
            Assert.areEqual(1, logCount(), 'No change, no entry.');
            setReplyBy(id, 'Set a reply-by date', DocumentDates.iso(day));
            Assert.areEqual('Approved', saved(id).Request_Status__c, 'A refused date should keep the approval.');

            Assert.isTrue(setReplyBy(id, day).ok, 'The new date should be saved.');
            Assert.areEqual('Not approved', saved(id).Request_Status__c, 'The approved words have no reply-by date, so the approval should end.');
            Assert.isNull(saved(id).Checked_Key__c, 'The checked words should be cleared.');
            Assert.areEqual(ApproveDocumentRequest.CHANGED_SINCE, approve(id, checked.requestKey, checked.approvalLine).errorMessage, 'The old line should no longer approve anything.');
            Assert.areEqual(2, logCount(), 'The log should keep the earlier approval and add the change of date.');

            String inSpanish = day.day() + ' de ' + MONTHS_ES[day.month() - 1] + ' de ' + day.year();
            CheckRequestRewrite.Output withDate = check(id, 'spanish', spanish() + '\n[reply] Responda a más tardar el ' + inSpanish + '.');
            Assert.isTrue(withDate.ok, 'Spanish with the locked reply date should pass: ' + withDate.errorMessage);
            Assert.isTrue(approve(id, withDate.requestKey, withDate.approvalLine).changed, 'The new words should take their own approval.');
            Assert.isTrue(setReplyBy(id, day.addDays(1)).ok);
        }
        List<Document_Check__c> logs = replyByLogs();
        Assert.areEqual(2, logs.size());
        String shown = 'Reply by ' + DocumentDates.formatDate(day);
        String both = logs[0].Note__c + '\n' + logs[1].Note__c;
        Assert.isTrue(both.contains('Before: No reply-by date set. Now: ' + shown + '. Typed by a person. This ended the approval the request had.'), both);
        Assert.isTrue(both.contains('Before: ' + shown + '. Now: Reply by ' + DocumentDates.formatDate(day.addDays(1)) + '.'), both);
        Assert.areEqual(64, logs[0].Request_Key__c.length(), 'The entry names the approval it ended.');
        Assert.areEqual(Date.newInstance(2026, 12, 15), logs[0].Review_Date__c);
    }

    @IsTest
    static void setsTwoHundredReplyByDatesInOneSave() {
        List<Id> ids = DocumentSampleLoader.loadCopies('0058', 200);
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS }, ids);
        Date day = laterDay();
        List<SetReplyBy.Input> requests = new List<SetReplyBy.Input>();
        for (Id id : ids) {
            requests.add(replyByInput(id, 'Reply by ' + inWords(day), DocumentDates.iso(day)));
        }
        // Words with no date, a date the person did not type, and a repeat fail in their own positions only.
        requests[50].personWords = 'Reply by next Friday';
        requests[55].replyBy = DocumentDates.iso(day.addDays(1));
        requests[60].packetId = ids[0];
        Set<Integer> bad = new Set<Integer>{ 50, 55, 60 };
        System.runAs(u) {
            Test.startTest();
            Integer saves = Limits.getDmlStatements();
            Integer queries = Limits.getQueries();
            List<SetReplyBy.Output> results = SetReplyBy.setDate(requests);
            Assert.areEqual(3, Limits.getDmlStatements() - saves, 'A savepoint, one save for all packets and one for their log entries.');
            Assert.isTrue(Limits.getQueries() - queries <= 6, 'Queries should not grow with the number of packets.');
            Test.stopTest();
            Assert.areEqual(200, results.size(), 'One result per input.');
            for (Integer i = 0; i < 200; i++) {
                Assert.areEqual(!bad.contains(i), results[i].ok, 'Position ' + i + ': ' + results[i].errorMessage);
            }
        }
        Assert.areEqual(197, [SELECT COUNT() FROM Household_Packet__c WHERE Id IN :ids AND Reply_By__c = :day WITH SYSTEM_MODE], 'Every good date should be saved.');
        Assert.areEqual(197, replyByLogs().size(), 'One log entry for each date saved.');
    }

    // ------------------------------------------------------------------
    // Writing through the template, with a stand-in for the model

    @IsTest
    static void checksTwoHundredPackets() {
        List<Id> ids = DocumentSampleLoader.loadMixedCopies(200);
        ids[0] = packet('HH-0058');
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF, TEMPLATE_USER }, ids);
        List<GenerateRequestRewrite.Input> requests = new List<GenerateRequestRewrite.Input>();
        for (Id id : ids) {
            requests.add(generateInput(id, 'plain'));
        }
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            Test.startTest();
            dmlAtStart = Limits.getDmlStatements();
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

    @IsTest
    static void savesTwoHundredCheckedTextsInOneSave() {
        List<Id> ids = DocumentSampleLoader.loadCopies('0058', 200);
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF }, ids);
        List<CheckRequestRewrite.Input> requests = new List<CheckRequestRewrite.Input>();
        for (Id id : ids) {
            CheckRequestRewrite.Input request = new CheckRequestRewrite.Input();
            request.packetId = id;
            request.version = 'plain';
            request.rewrittenText = plain();
            requests.add(request);
        }
        // One bad text and one repeat fail in their own positions only.
        requests[50].rewrittenText = plain().replace('three', 'two');
        requests[60].packetId = ids[0];
        System.runAs(u) {
            Test.startTest();
            Integer saves = Limits.getDmlStatements();
            Integer queries = Limits.getQueries();
            List<CheckRequestRewrite.Output> results = CheckRequestRewrite.check(requests);
            Assert.areEqual(1, Limits.getDmlStatements() - saves, 'All packets should be saved together.');
            Assert.isTrue(Limits.getQueries() - queries <= 6, 'Queries should not grow with the number of packets.');
            Test.stopTest();
            Assert.areEqual(200, results.size(), 'One result per input.');
            for (Integer i = 0; i < 200; i++) {
                Boolean expected = i != 50 && i != 60;
                Assert.areEqual(expected, results[i].ok, 'Position ' + i + ': ' + results[i].errorMessage);
            }
        }
    }

    @IsTest
    static void approvesTwoHundredRewritesInOneSave() {
        List<Id> ids = DocumentSampleLoader.loadCopies('0058', 200);
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS }, ids);
        List<CheckRequestRewrite.Input> texts = new List<CheckRequestRewrite.Input>();
        for (Id id : ids) {
            CheckRequestRewrite.Input text = new CheckRequestRewrite.Input();
            text.packetId = id;
            text.version = 'plain';
            text.rewrittenText = plain();
            texts.add(text);
        }
        System.runAs(u) {
            List<ApproveDocumentRequest.Input> requests = new List<ApproveDocumentRequest.Input>();
            for (CheckRequestRewrite.Output checked : CheckRequestRewrite.check(texts)) {
                ApproveDocumentRequest.Input request = new ApproveDocumentRequest.Input();
                request.packetId = ids[requests.size()];
                request.requestKey = checked.requestKey;
                request.personWords = checked.approvalLine;
                requests.add(request);
            }
            // A wrong line fails in its own position. A repeated packet is answered from its first position.
            requests[50].personWords = 'yes';
            requests[60] = requests[0];
            Test.startTest();
            Integer saves = Limits.getDmlStatements();
            Integer queries = Limits.getQueries();
            List<ApproveDocumentRequest.Output> results = ApproveDocumentRequest.approve(requests);
            Assert.isTrue(Limits.getDmlStatements() - saves <= 3, 'One savepoint, one save of packets and one of log entries.');
            Assert.isTrue(Limits.getQueries() - queries <= 6, 'Queries should not grow with the number of packets.');
            Test.stopTest();
            Assert.areEqual(200, results.size(), 'One result per input.');
            for (Integer i = 0; i < 200; i++) {
                Assert.areEqual(i != 50, results[i].ok, 'Position ' + i + ': ' + results[i].errorMessage);
                Assert.areEqual(i != 50 && i != 60, results[i].changed, 'Position ' + i + ' changed');
            }
        }
        Assert.areEqual(198, [SELECT COUNT() FROM Document_Check__c WHERE Rewrite_Used__c = TRUE WITH SYSTEM_MODE], 'One log entry for each packet approved.');
    }

    @IsTest
    static void aRefusalNeverRepeatsUncheckedText() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        // Each fails in another way: a word on the lists, a missing fact, a made-up marker.
        writer.failures.addAll(new List<String>{ plain().replace('\n', ' Bring a passport.\n'), plain().replace('three', 'two'), plain() + '\n[tell the person zebra] Hello.' });
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.areEqual(GenerateRequestRewrite.NOT_PASSED, result.errorMessage, 'The message should be the same words every time.');
            Assert.isTrue(result.checkFailures.contains('"passport"') && result.checkFailures.contains('[job-m1:a]'), 'The reasons should be kept for the tests: ' + result.checkFailures);
            Assert.isNull(result.reviewText, 'No unchecked text should be returned.');

            CheckRequestRewrite.Output checked = check(id, 'plain', plain() + ' Bring a passport.');
            Assert.areEqual(CheckRequestRewrite.NOT_PASSED, checked.errorMessage, 'The check before saving should give fixed words too.');
        }
        for (String message : new List<String>{ GenerateRequestRewrite.NOT_PASSED, CheckRequestRewrite.NOT_PASSED }) {
            for (String hidden : new List<String>{ '[', ']', 'passport', 'zebra', 'job-', 'locked' }) {
                Assert.isFalse(message.contains(hidden), 'A person should not be shown: ' + hidden);
            }
        }
    }

    @IsTest
    static void aWriterWhoCannotEditThePacketIsRefusedBeforeAnyModelCall() {
        Id id = packet('HH-0058');
        User u = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, TEMPLATE_USER });
        DocumentTestUsers.share(new List<Id>{ id }, u.Id, 'Read');
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            Assert.areEqual(GenerateRequestRewrite.NO_EDIT, generate(id, 'plain').errorMessage, 'Read access is not enough to save a rewrite.');
        }
        Assert.areEqual(0, writer.calls, 'No model call should be spent.');
    }

    /** The two other ways a packet is shared. Each result is compared with whether Salesforce then lets the save through. */
    @IsTest
    static void accessThroughAGroupOrARoleCounts() {
        Id id = packet('HH-0058');
        List<String> staffWriter = new List<String>{ DocumentTestUsers.STAFF, TEMPLATE_USER };
        User inGroup = DocumentTestUsers.create(staffWriter);
        User worker = DocumentTestUsers.create(staffWriter);
        User manager = DocumentTestUsers.create(staffWriter);
        Group team = new Group(Name = 'Sample team', DeveloperName = 'Sample_Document_Team');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            Database.insert(team, true, AccessLevel.SYSTEM_MODE);
            Database.insert(new GroupMember(GroupId = team.Id, UserOrGroupId = inGroup.Id), true, AccessLevel.SYSTEM_MODE);
            UserRole upper = new UserRole(Name = 'Sample manager');
            Database.insert(upper, true, AccessLevel.SYSTEM_MODE);
            UserRole lower = new UserRole(Name = 'Sample worker', ParentRoleId = upper.Id);
            Database.insert(lower, true, AccessLevel.SYSTEM_MODE);
            Database.update(new List<User>{ new User(Id = worker.Id, UserRoleId = lower.Id), new User(Id = manager.Id, UserRoleId = upper.Id) }, true, AccessLevel.SYSTEM_MODE);
        }
        useFixedWriter();

        DocumentTestUsers.share(new List<Id>{ id }, worker.Id, 'Edit');
        System.runAs(manager) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isTrue(result.ok, 'A manager can change what a worker below them can: ' + result.errorMessage);
        }
        System.runAs(inGroup) {
            Assert.isFalse(PacketAccess.canEdit(id), 'A share with someone else gives this person nothing.');
        }
        DocumentTestUsers.share(new List<Id>{ id }, team.Id, 'Edit');
        System.runAs(inGroup) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isTrue(result.ok, 'A share with the team lets its members save: ' + result.errorMessage);
        }
    }

    @IsTest
    static void retriesThenReturnsOnlyCheckedText() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        writer.failures.add(plain().replace('three', 'two'));
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isTrue(result.ok, 'A valid retry should return checked text: ' + result.errorMessage);
            Assert.areEqual(2, writer.calls, 'One invalid attempt followed by a valid one should use two calls.');
            Assert.areEqual(2, result.generationCount, 'The returned call count should include the failed attempt.');
            Assert.isTrue(result.checkFailures.contains('locked count 3'), 'The retry record should name the missing count.');
            Assert.isTrue(writer.lastFacts.contains('failedCheckToCorrect'), 'The retry should tell the template what failed.');
            Assert.isFalse(result.reviewText.contains('[job-'), 'The reviewed text should contain no item markers.');
            Assert.areEqual(DocumentRewrites.clean(plain()), saved(id).Checked_Rewrite__c, 'The saved text should be the checked text without markers.');
        }
    }

    @IsTest
    static void aSpaceInsideAMarkerIsNotAReasonToRefuse() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        writer.failures.add(plain().replace('[job-m1:a]', '[ job-m1:a ]'));
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isTrue(result.ok, 'The words are right, so the text should pass: ' + result.errorMessage);
            Assert.areEqual(1, writer.calls, 'No second call should be needed.');
            Assert.areEqual(DocumentRewrites.clean(plain()), saved(id).Checked_Rewrite__c, 'The saved text should hold no marker.');
        }
    }

    @IsTest
    static void onlyMinimumFactsAreSent() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            Assert.isTrue(generate(id, 'Spanish').ok, 'The version should be read in any case.');
        }
        String facts = writer.lastFacts;
        Household_Packet__c record = [SELECT Id, Member_1_Name__c, Record_Address__c FROM Household_Packet__c WHERE Id = :id WITH SYSTEM_MODE];
        for (String part : record.Member_1_Name__c.split(' ')) {
            Assert.isFalse(facts.contains(part), 'No part of a member name should be sent.');
        }
        for (String hidden : new List<String>{ record.Record_Address__c, String.valueOf(record.Id), String.valueOf(record.Id).left(15), 'HH-0058', '$', 'Lead', 'approve' }) {
            Assert.isFalse(facts.contains(hidden), 'This should not be sent to the template: ' + hidden);
        }
        Assert.isTrue(facts.contains('Quillfeather Bakery'), 'The plain employer name is a locked fact.');
        Assert.isTrue(facts.contains('on or after 16 Nov 2026'), 'The sentence with its cutoff should be sent, not only the date.');
        Assert.isTrue(facts.contains('Esto es para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria.'), 'The programs should be sent as one ready sentence.');
    }

    @IsTest
    static void refusesAfterAllAttempts() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        writer.failures.addAll(new List<String>{ 'bad', 'bad', 'bad' });
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isFalse(result.ok, 'Exhausting failed attempts should refuse the request.');
            Assert.areEqual(3, writer.calls, 'The writer should stop after three failed attempts.');
            Assert.areEqual('', result.approvalLine, 'A refused generation should have no approval line.');
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c, 'Failed checks should save no checked key.');
        }
    }

    @IsTest
    static void serviceFailureSavesNothing() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        GenerateRequestRewrite.writer = new UnavailableWriter();
        System.runAs(u) {
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isFalse(result.ok, 'A service failure should refuse the request.');
            Assert.isTrue(result.errorMessage.contains('writing service'), 'The service refusal should explain the writing service failure.');
            Assert.areEqual('', result.requestKey, 'A service failure should return no approval key.');
            Assert.isNull([SELECT Checked_Key__c FROM Household_Packet__c WHERE Id = :id WITH USER_MODE].Checked_Key__c, 'A service failure should save no checked key.');
        }
    }

    @IsTest
    static void emptyGenerationSavesNothing() {
        Id id = packet('HH-0058');
        User u = writerUser(id);
        FixedWriter writer = useFixedWriter();
        writer.failures.add('');
        System.runAs(u) {
            dmlAtStart = Limits.getDmlStatements();
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isFalse(result.ok, 'Empty generated text should refuse the request.');
            Assert.isTrue(result.errorMessage.contains('returned no text'), 'The refusal should explain that the service returned no text.');
            Assert.areEqual(1, writer.calls, 'Empty text should stop after the first call.');
            Assert.areEqual('', result.requestKey, 'Empty text should return no approval key.');
        }
    }

    @IsTest
    static void refusesBeforeAnyModelCall() {
        Id ready = packet('HH-0058');
        Id leadOnly = packet('HH-0027');
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF, TEMPLATE_USER }, new List<Id>{ ready, leadOnly });
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            Assert.areEqual(GenerateRequestRewrite.BAD_VERSION, generate(ready, 'french').errorMessage, 'An unknown version should be refused.');
            Assert.areEqual(GenerateRequestRewrite.BAD_VERSION, generate(ready, null).errorMessage, 'A missing version should be refused.');
            Assert.areEqual(GenerateRequestRewrite.NOTHING_NEEDED, generate(leadOnly, 'spanish').errorMessage, 'A Lead-only household should have nothing to write.');
            Assert.areEqual(DocumentService.BAD_ID, generate('not an id', 'plain').errorMessage, 'A bad Id should be refused.');
            Assert.areEqual(0, GenerateRequestRewrite.generate(new List<GenerateRequestRewrite.Input>()).size(), 'An empty call should return an empty list.');
        }
        Assert.areEqual(0, writer.calls, 'None of these should reach the model.');
    }

    // ------------------------------------------------------------------
    // Permissions

    @IsTest
    static void templatePermissionIsRequired() {
        Id id = packet('HH-0058');
        User u = userWith(new List<String>{ DocumentTestUsers.STAFF }, new List<Id>{ id });
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            GenerateRequestRewrite.Output result = generate(id, 'plain');
            Assert.isFalse(result.ok, 'A user without template permission should be refused.');
            Assert.areEqual(GenerateRequestRewrite.NO_TEMPLATE_PERMISSION, result.errorMessage, 'The refusal should name the missing prompt-template permission.');
            Assert.areEqual(0, writer.calls, 'A user without template permission should never reach the writer.');
        }
    }

    @IsTest
    static void preparingARewriteNeedsItsOwnPermission() {
        Id id = packet('HH-0058');
        // Can approve and can run templates, but was not given Document Review Staff.
        User u = userWith(new List<String>{ DocumentTestUsers.APPROVERS, TEMPLATE_USER }, new List<Id>{ id });
        FixedWriter writer = useFixedWriter();
        System.runAs(u) {
            Assert.areEqual(GenerateRequestRewrite.NO_PERMISSION, generate(id, 'plain').errorMessage, 'Writing should need the prepare permission.');
            Assert.isFalse(check(id, 'plain', plain()).ok, 'Saving checked text should need the prepare permission.');
        }
        Assert.areEqual(0, writer.calls, 'A user without the permission should never reach the writer.');
        Assert.isNull(saved(id).Checked_Key__c, 'Nothing should be saved.');
    }

    @IsTest
    static void readsWhichVersionTheCaseworkerNames() {
        Map<String, String> expected = new Map<String, String>{
            'Now write HH-0058 in Spanish' => 'spanish', 'en español por favor' => 'spanish', 'Can you translate it?' => 'spanish',
            'Now write HH-0058 as a short version' => 'short', 'make it shorter' => 'short', 'under 320 characters' => 'short',
            'Write the HH-0058 request in plain English' => 'plain', 'Use simpler words' => 'plain',
            'approve HH-0058 8003C0' => 'none', 'I approve it' => 'none', 'What is still needed for HH-0058?' => 'none', 'Please explain that' => 'none', '' => 'none'
        };
        List<ReadVersionAsked.Input> messages = new List<ReadVersionAsked.Input>();
        for (String words : expected.keySet()) {
            ReadVersionAsked.Input message = new ReadVersionAsked.Input();
            message.personWords = words;
            messages.add(message);
        }
        messages.add(new ReadVersionAsked.Input());
        messages.add(null);
        List<ReadVersionAsked.Output> answers = ReadVersionAsked.read(messages);
        Assert.areEqual(messages.size(), answers.size(), 'One answer for each message.');
        List<String> words = new List<String>(expected.keySet());
        for (Integer i = 0; i < words.size(); i++) {
            Assert.areEqual(expected.get(words[i]), answers[i].version, words[i]);
        }
        Assert.areEqual('none', answers[words.size()].version, 'No words, no version.');
        Assert.areEqual('none', answers[words.size() + 1].version, 'No message, no version.');
    }

    private static String writes(String words, String householdRef) {
        ReadVersionAsked.Input message = new ReadVersionAsked.Input();
        message.personWords = words;
        message.householdRef = householdRef;
        return ReadVersionAsked.read(new List<ReadVersionAsked.Input>{ message })[0].write;
    }

    @IsTest
    static void onlyAClearRequestIsWrittenByTheScript() {
        for (String words : new List<String>{ 'Now write HH-0058 in Spanish', 'write it in Spanish', 'Make it shorter', 'Now a short version', 'Spanish again please', 'Write the request for hh 0058 in plain English', 'Translate it into Spanish' }) {
            Assert.areEqual('yes', writes(words, 'HH-0058'), words);
        }
        for (String words : new List<String>{
            'Can you translate it now?', 'Translate it into French', 'Is the Spanish version approved?', 'Do not write it in Spanish', 'Don\'t make it shorter', 'What does the Spanish say?', 'Why is the short version so short?',
            'Write it in Spanish and add a bank statement', 'Write it in Spanish and tell them they will be approved', 'Write it in Spanish with a reply date', 'Spanish', 'Now write it', ''
        }) {
            Assert.areEqual('no', writes(words, 'HH-0058'), words);
        }
        Assert.areEqual('no', writes(null, 'HH-0058'), 'No words.');
        Assert.areEqual('no', writes('Now write HH-0167 in Spanish', 'HH-0058'), 'Another household has to be found first.');
        Assert.areEqual('no', writes('Now write HH-0167 in Spanish', null), 'No household has been found.');
        Assert.areEqual('yes', writes('Now write HH-0167 in Spanish', 'HH-0167'), 'Once it has been found.');
    }
}
