/**
 * The Apex checker against the website's eight main households, without the
 * database. Expected answers come from cases.ts through the generated
 * static resource; they are compared here and never used as results. The
 * still-needed wording is copied from src/lib/__tests__/documents.test.ts.
 */
@IsTest
private class DocumentCheckerTest {
    private static DocumentModel.HouseholdCheck run(String ref, Boolean after) {
        return DocumentChecker.check(DocumentSampleLoader.packetFromSample(ref, after));
    }

    private static Long longOrNull(Object value) {
        return value == null ? null : Long.valueOf((String) value);
    }

    /** Checks answers, queue and figures against what cases.ts expects. */
    private static void assertExpected(String ref, Boolean after) {
        Map<String, Object> h = DocumentSampleLoader.sample(ref);
        Map<String, Object> expected = (Map<String, Object>) (after ? ((Map<String, Object>) h.get('after')).get('expected') : h.get('expected'));
        DocumentModel.HouseholdCheck c = run(ref, after);
        String label = ref + (after ? ' after actions' : '');

        Assert.areEqual((String) expected.get('answers'), c.answerCodes(), label + ': answers');
        Assert.areEqual((String) expected.get('queue'), c.queue, label + ': queue');
        Assert.areEqual((Boolean) expected.get('confirm'), c.confirmAllowed, label + ': income could be confirmed. ' + String.join(c.confirmReasons, ' '));
        Long window = longOrNull(expected.get('liheapWindow'));
        Assert.areEqual(window != null, c.liheapWindowShown, label + ': LIHEAP window shown');
        Assert.areEqual(window, c.liheapWindowShown ? c.liheapWindowCents : null, label + ': LIHEAP window cents');
        Long solar = longOrNull(expected.get('solarYearly'));
        Assert.areEqual(solar != null, c.solarYearlyShown, label + ': Solar yearly shown');
        Assert.areEqual(solar, c.solarYearlyShown ? c.solarYearlyDollars : null, label + ': Solar yearly dollars');
        Assert.areEqual(longOrNull(expected.get('annual')), c.confirmAllowed ? c.confirmAnnual : null, label + ': annual estimate');
        Assert.areEqual(DocumentPolicy.RULES_VERSION, c.rulesVersion, label + ': rules version');
    }

    @IsTest
    static void household0027() {
        assertExpected('0027', false);
    }

    @IsTest
    static void household0058() {
        assertExpected('0058', false);
    }

    @IsTest
    static void household0073() {
        assertExpected('0073', false);
    }

    @IsTest
    static void household0073AfterFrequencyConfirmed() {
        assertExpected('0073', true);
    }

    @IsTest
    static void household0069() {
        assertExpected('0069', false);
    }

    @IsTest
    static void household0069AfterCorrection() {
        assertExpected('0069', true);
    }

    @IsTest
    static void household0107() {
        assertExpected('0107', false);
    }

    @IsTest
    static void household0219() {
        assertExpected('0219', false);
    }

    @IsTest
    static void household0219AfterNameAccepted() {
        assertExpected('0219', true);
    }

    @IsTest
    static void household0167() {
        assertExpected('0167', false);
    }

    @IsTest
    static void household0081() {
        assertExpected('0081', false);
    }

    @IsTest
    static void snapOnlyHouseholdAsksLiheapOnly() {
        List<DocumentModel.NeedItem> items = run('0167', false).stillNeeded;
        Assert.areEqual(1, items.size(), 'one item');
        Assert.areEqual('income_or_zero', items[0].kind);
        Assert.areEqual(new List<String>{ 'dc-liheap' }, items[0].programs);
        Assert.areEqual('DOEE\'s signed, notarized Income Statement form', items[0].zeroIncomeForms.get('dc-liheap'));
        Assert.areEqual(1, items[0].zeroIncomeForms.size());
    }

    @IsTest
    static void recentStubsAreOneItemForTheJob() {
        List<DocumentModel.NeedItem> items = run('0058', false).stillNeeded;
        Assert.areEqual(1, items.size(), 'one item');
        Assert.areEqual('pay_stubs', items[0].kind);
        Assert.areEqual(DocumentPolicy.PROGRAM_IDS, items[0].programs);
        List<List<Object>> expected = new List<List<Object>>{
            new List<Object>{ 'a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026', new List<String>{ 'dc-liheap' } },
            new List<Object>{ 'the most recent pay stub, paid on or after 16 Nov 2026', new List<String>{ 'dcseu-iq', 'dc-solar-for-all' } },
            new List<Object>{ 'the four most recent pay stubs in a row', new List<String>{ 'dc-lead-reduction' } },
            new List<Object>{ 'the first page of the Employment Verification Form', new List<String>{ 'dc-lead-reduction' } }
        };
        Assert.areEqual(expected.size(), items[0].parts.size(), 'parts');
        for (Integer i = 0; i < expected.size(); i++) {
            Assert.areEqual((String) expected[i][0], items[0].parts[i].text);
            Assert.areEqual((List<String>) expected[i][1], items[0].parts[i].programs);
        }
        Assert.areEqual(
            'Quillfeather Bakery: the four most recent pay stubs in a row, the newest paid on or after 16 Nov 2026, and the first page of the Employment Verification Form.',
            items[0].text
        );
    }

    @IsTest
    static void noIncomeAsksTheQuestionWithEachForm() {
        DocumentModel.NeedItem item = run('0081', false).stillNeeded[0];
        Assert.areEqual('income_or_zero', item.kind);
        Assert.isTrue(item.text.startsWith('Is there any income in the household?'), item.text);
        Assert.areEqual('DOEE\'s signed, notarized Income Statement form', item.zeroIncomeForms.get('dc-liheap'));
        Assert.areEqual('the Income Affidavit, which DOEE must approve', item.zeroIncomeForms.get('dcseu-iq'));
        Assert.isTrue(item.zeroIncomeForms.containsKey('dc-solar-for-all'));
        Assert.isNull(item.zeroIncomeForms.get('dc-solar-for-all'));
        Assert.areEqual('a notarized Income Affidavit', item.zeroIncomeForms.get('dc-lead-reduction'));
    }

    @IsTest
    static void bothPagesOfJobB() {
        DocumentModel.NeedItem jobB = null;
        for (DocumentModel.NeedItem item : run('0107', false).stillNeeded) {
            if (item.jobKey == 'b') {
                jobB = item;
            }
        }
        Assert.isNotNull(jobB, 'an item for job B');
        Assert.areEqual('pay_stubs', jobB.kind);
        Assert.areEqual(DocumentPolicy.PROGRAM_IDS, jobB.programs);
        Assert.areEqual('both pages of the pay stub paid 11 Dec 2026, with the gross pay and the deductions total readable', jobB.parts[0].text);
        Assert.areEqual(DocumentPolicy.PROGRAM_IDS, jobB.parts[0].programs);
        Assert.isTrue(jobB.text.startsWith('Marrowbone Print Shop: both pages of the pay stub paid 11 Dec 2026'), jobB.text);
    }

    @IsTest
    static void leadStubsListedWhileReadyToConfirm() {
        DocumentModel.HouseholdCheck c = run('0027', false);
        Assert.areEqual(1, c.stillNeeded.size());
        Assert.areEqual(
            'Larkspur Linen Service: two more pay stubs in a row, paid 30 Oct and 13 Nov 2026, for Lead; the first page of the Employment Verification Form, for Lead.',
            c.stillNeeded[0].text
        );
        Assert.areEqual('Ready to confirm', c.queue);
    }

    @IsTest
    static void neverAsksForAUsableProgram() {
        for (String ref : DocumentSampleLoader.refs()) {
            DocumentModel.HouseholdCheck c = run(ref, false);
            Set<String> usable = new Set<String>();
            for (DocumentModel.ProgramAnswer p : c.programs) {
                if (p.answer == 'usable') {
                    usable.add(p.program);
                }
            }
            for (DocumentModel.NeedItem item : c.stillNeeded) {
                for (String program : item.programs) {
                    Assert.isFalse(usable.contains(program), ref + ' asks for ' + program + ', which is already Usable');
                }
            }
        }
    }

    @IsTest
    static void invalidActionsChangeNothing() {
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0069', false);
        DocumentModel.PersonAction bad = new DocumentModel.PersonAction();
        bad.kind = 'correct_value';
        bad.paperKey = p.papers[0].key;
        bad.field = 'gross';
        bad.value = '-5';
        p.actions.add(bad);
        Assert.areEqual(run('0069', false).answerCodes(), DocumentChecker.check(p).answerCodes());
    }

    @IsTest
    static void paperOrderDoesNotChangeTheAnswer() {
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0107', false);
        List<DocumentModel.Paper> reversed = new List<DocumentModel.Paper>();
        for (Integer i = p.papers.size() - 1; i >= 0; i--) {
            reversed.add(p.papers[i]);
        }
        p.papers = reversed;
        DocumentModel.HouseholdCheck c = DocumentChecker.check(p);
        Assert.areEqual(run('0107', false).answerCodes(), c.answerCodes());
        Assert.areEqual(run('0107', false).stillNeeded.size(), c.stillNeeded.size());
    }

    private static DocumentModel.ReadValue readValue(String value, String evidence) {
        DocumentModel.ReadValue r = new DocumentModel.ReadValue();
        r.value = value;
        r.evidence = evidence;
        r.confidence = 0.97;
        return r;
    }

    @IsTest
    static void approvalCountsOnlyWhileTheRequestIsUnchanged() {
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0058', false);
        DocumentModel.HouseholdCheck before = DocumentChecker.check(p);
        Assert.areEqual('none', before.approval);

        p.requestStatus = 'Approved';
        p.approvedRequestKey = DocumentChecker.requestSignature(before.stillNeeded);
        DocumentModel.HouseholdCheck approved = DocumentChecker.check(p);
        Assert.areEqual('current', approved.approval);
        Assert.areEqual('Done', approved.queue);

        // An approval of a different request is out of date: the queue is what it would be without it.
        p.approvedRequestKey = DocumentChecker.requestSignature(run('0027', false).stillNeeded);
        DocumentModel.HouseholdCheck stale = DocumentChecker.check(p);
        Assert.areEqual('stale', stale.approval);
        Assert.areEqual(before.queue, stale.queue);
        Assert.isTrue(DocumentDrafts.summary(stale).contains('that approval is out of date'));
    }

    @IsTest
    static void approvalDoesNotHideWhatIsLeft() {
        for (String ref : new List<String>{ '0027', '0073' }) {
            DocumentModel.Packet p = DocumentSampleLoader.packetFromSample(ref, false);
            DocumentModel.HouseholdCheck before = DocumentChecker.check(p);
            p.requestStatus = 'Approved';
            p.approvedRequestKey = DocumentChecker.requestSignature(before.stillNeeded);
            DocumentModel.HouseholdCheck approved = DocumentChecker.check(p);
            Assert.areEqual('current', approved.approval, ref);
            Assert.areEqual(before.queue, approved.queue, ref);
            Assert.areNotEqual('Done', approved.queue, ref);
        }
    }

    @IsTest
    static void requestSignatureFollowsTheItems() {
        List<DocumentModel.NeedItem> items = run('0058', false).stillNeeded;
        Assert.areEqual(DocumentChecker.requestSignature(items), DocumentChecker.requestSignature(run('0058', false).stillNeeded));
        Assert.areEqual(64, DocumentChecker.requestSignature(items).length());
        items[0].parts[0].programs = new List<String>{ 'dc-liheap', 'dcseu-iq' };
        Assert.areNotEqual(DocumentChecker.requestSignature(run('0058', false).stillNeeded), DocumentChecker.requestSignature(items));
    }

    @IsTest
    static void oneStubFiledUnderTwoJobsGoesToAPerson() {
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0027', false);
        List<DocumentModel.Paper> copies = new List<DocumentModel.Paper>();
        for (DocumentModel.Paper original : p.papers) {
            DocumentModel.Paper copy = new DocumentModel.Paper();
            copy.key = original.key + '-job-b';
            copy.kind = original.kind;
            copy.memberKey = original.memberKey;
            copy.jobKey = 'b';
            copy.fields = original.fields;
            copies.add(copy);
        }
        p.papers.addAll(copies);
        DocumentModel.HouseholdCheck c = DocumentChecker.check(p);
        Assert.areEqual('Needs a person', c.queue);
        Assert.isFalse(c.confirmAllowed, 'income is not counted twice');
        for (DocumentModel.Paper paper : p.papers) {
            Boolean flagged = false;
            for (DocumentModel.PaperCheck k : c.paperChecks.get(paper.key)) {
                if (k.id == 'same_payday' && k.state == 'failed' && k.detail.contains('is filed under two jobs')) {
                    flagged = true;
                }
            }
            Assert.isTrue(flagged, paper.key + ' is flagged as filed under two jobs');
        }
    }

    @IsTest
    static void socialSecurityConfirmsIncomeOnlyWhenPaidMonthly() {
        String reason = 'The Social Security letter was read as paid yearly, not monthly. A person checks the letter.';
        for (String frequency : new List<String>{ 'monthly', 'annual' }) {
            DocumentModel.Packet p = DocumentSampleLoader.packetFromSample('0167', false);
            DocumentModel.Paper letter = p.papers[0];
            letter.fields.put('benefitProgram', readValue('SOCIAL_SECURITY', 'Social Security'));
            letter.fields.put('monthlyAmount', readValue('150000', '$1,500.00'));
            letter.fields.put('benefitYear', readValue('2026', '2026'));
            letter.fields.put('frequency', readValue(frequency, frequency == 'monthly' ? 'Paid monthly' : ''));
            DocumentModel.HouseholdCheck c = DocumentChecker.check(p);
            if (frequency == 'monthly') {
                Assert.isFalse(c.confirmReasons.contains(reason), String.join(c.confirmReasons, ' '));
            } else {
                Assert.isTrue(c.confirmReasons.contains(reason), String.join(c.confirmReasons, ' '));
                Assert.isFalse(c.confirmAllowed);
                Assert.areEqual('Needs a person', c.queue);
                Assert.isFalse(c.solarYearlyShown, 'Solar counts a letter only as a monthly amount');
            }
        }
    }
}
