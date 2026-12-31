/**
 * The visit brief: that its facts are the checker's own for the visit date,
 * that who a paper comes from is read from the stored rules and never
 * guessed, and that the action is read only and runs for restricted staff.
 * Tests that need a fixed date build the packet from the sample without the
 * database. Tests through the action use dates counted from today, because
 * the action refuses a visit date in the past.
 */
@IsTest
private class DocumentVisitBriefTest {
    private static final Date SAMPLE_DAY = Date.newInstance(2026, 12, 15);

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

    private static PrepareVisitBrief.Input request(String rawId, String visitDate) {
        PrepareVisitBrief.Input r = new PrepareVisitBrief.Input();
        r.packetId = rawId;
        r.visitDate = visitDate;
        return r;
    }

    private static User staffWith(List<Id> packetIds) {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(packetIds, staff.Id, 'Read');
        return staff;
    }

    /** The checker's result for a sample on a chosen date, without the database. */
    private static DocumentModel.HouseholdCheck checkOn(DocumentModel.Packet packet, Date day) {
        DocumentModel.Packet dated = packet.clone();
        dated.reviewDate = day;
        return DocumentChecker.check(dated);
    }

    /** The brief for a sample when the person asked for that visit date on that same day. */
    private static String briefOn(String ref, Date day) {
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample(ref, false);
        return DocumentVisitBriefs.brief(packet, checkOn(packet, day), true, day);
    }

    private static String section(String brief, String heading, String nextHeading) {
        String rest = brief.substringAfter(heading + '\n');
        return nextHeading == null ? rest : rest.substringBefore('\n\n' + nextHeading);
    }

    // ------------------------------------------------------------------
    // The facts are the checker's own

    @IsTest
    static void everyAnswerAndItemIsTheCheckersOwn() {
        List<Date> days = new List<Date>{ SAMPLE_DAY, Date.newInstance(2026, 12, 28), Date.newInstance(2027, 1, 5), Date.newInstance(2027, 6, 15) };
        for (String ref : DocumentSampleLoader.refs()) {
            DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample(ref, false);
            for (Date day : days) {
                DocumentModel.HouseholdCheck check = checkOn(packet, day);
                String brief = DocumentVisitBriefs.brief(packet, check, true, day);
                String label = ref + ' on ' + DocumentDates.iso(day);
                Assert.isTrue(brief.startsWith('Visit brief for HH-' + ref + '.\nVisit date: ' + DocumentDates.formatDate(day) + ', as asked.'), label + ': ' + brief.left(200));
                // Each program's answer and reason, exactly as the check action words them.
                Assert.isTrue(brief.contains('\n' + DocumentDrafts.programLines(check) + '\n'), label + ': program answers');
                Assert.isTrue(brief.contains('They are not eligibility decisions.'), label);
                // Every item and part, exactly as the draft action lists them.
                Integer n = 1;
                for (DocumentModel.NeedItem item : check.stillNeeded) {
                    Assert.isTrue(brief.contains(String.join(DocumentDrafts.itemLines(item, n), '\n')), label + ': item ' + item.id);
                    n++;
                }
                Assert.areEqual(check.stillNeeded.isEmpty(), brief.contains('Nothing to collect from the household.'), label);
                // Every paper on file is named once or twice, and never dropped.
                for (DocumentModel.PaperOnFile paper : check.papers) {
                    Assert.isTrue(brief.contains('- ' + paper.description), label + ': paper ' + paper.key);
                }
                Assert.areEqual(packet.papers.size(), check.papers.size(), label + ': one line of description per paper');
                Assert.isTrue(brief.contains(DocumentVisitBriefs.NOTHING_SAVED), label);
                Assert.isFalse(brief.contains('\u2014') || brief.contains('\u2013'), label + ': no dashes');
                Assert.isFalse(Pattern.compile('\\d{3}-\\d{2}-\\d{4}').matcher(brief).find(), label + ': no Social Security number');
                Assert.isFalse(Pattern.compile('[a-zA-Z0-9]{18}').matcher(brief).find(), label + ': no record Id');
            }
        }
    }

    @IsTest
    static void everyPartSaysWhichPaperItAsksFor() {
        Set<String> known = new Set<String>{ 'pay_stub', 'w2', 'employment_verification', DocumentModel.FREQUENCY_LETTER, DocumentModel.ZERO_INCOME_FORM };
        List<Date> days = new List<Date>{ SAMPLE_DAY, Date.newInstance(2026, 12, 28), Date.newInstance(2027, 1, 5), Date.newInstance(2027, 6, 15) };
        Integer parts = 0;
        for (String ref : DocumentSampleLoader.refs()) {
            for (Boolean after : new List<Boolean>{ false, true }) {
                DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample(ref, after);
                for (Date day : days) {
                    for (DocumentModel.NeedItem item : checkOn(packet, day).stillNeeded) {
                        for (DocumentModel.NeedPart part : item.parts) {
                            parts++;
                            // Only "no published form, so a person decides" asks for no paper.
                            Assert.areEqual(part.text.contains('no published form'), part.papers.isEmpty(), ref + ': ' + part.text);
                            for (String asked : part.papers) {
                                Assert.isTrue(known.contains(asked) || asked.startsWith('benefit_letter:'), ref + ': ' + asked);
                            }
                        }
                    }
                }
            }
        }
        Assert.isTrue(parts > 50, 'the samples give many parts to check: ' + parts);
    }

    @IsTest
    static void household0058OnItsReviewDate() {
        String brief = briefOn('0058', SAMPLE_DAY);
        String toCollect = section(brief, 'Papers and proofs to collect', 'Confirm in person');
        Assert.isTrue(toCollect.contains('1. Quillfeather Bakery: the four most recent pay stubs in a row, the newest paid on or after 16 Nov 2026, and the first page of the Employment Verification Form.'), toCollect);
        Assert.isTrue(toCollect.contains('   - a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, for LIHEAP'), toCollect);
        Assert.isTrue(toCollect.contains('   - the first page of the Employment Verification Form, for Lead (reference only)'), toCollect);
        Assert.isTrue(toCollect.contains('   - Pay stubs: the employer.'), toCollect);
        Assert.isTrue(toCollect.contains('   - Employment Verification Form: the worker, who fills in and signs the first page; the employer completes the second.'), toCollect);
        // What counts is the stored rule's own reason, word for word.
        for (String ruleId : new List<String>{ 'liheap-pay-stub', 'dcseu-pay-stub', 'solar-pay-stub', 'lead-pay-stub', 'lead-employment-form' }) {
            Assert.isTrue(toCollect.contains(': ' + DocumentRules.byId(ruleId).reason), ruleId + ': ' + toCollect);
        }
        Assert.isTrue(toCollect.contains('\n- Pay stubs, for Lead (reference only): '), toCollect);
        Assert.isTrue(brief.contains('- Lead (reference only, not one of Threshold\'s six programs): More needed.'), brief);
    }

    @IsTest
    static void twoJobsShareOneLineForEachRule() {
        String brief = briefOn('0107', SAMPLE_DAY);
        String rules = section(brief, 'What counts, in each stored rule\'s own words', 'Confirm in person');
        Assert.areEqual(1, rules.countMatches('- Pay stubs, for Lead (reference only): '), rules);
        Assert.areEqual(1, rules.countMatches('- Pay stubs, for LIHEAP: '), rules);
        // Each job still says who its own papers come from.
        Assert.areEqual(2, brief.countMatches('   - Pay stubs: the employer.'), brief);
    }

    // ------------------------------------------------------------------
    // The visit date moves what counts

    @IsTest
    static void aPaperThatCountsTodayStopsCountingOnALaterVisitDate() {
        String sooner = briefOn('0027', SAMPLE_DAY);
        String counted = section(sooner, 'Papers on file that count on the visit date', 'Papers and proofs to collect');
        Assert.isTrue(counted.contains('- Larkspur Linen Service pay stub paid 11 Dec 2026: Usable for LIHEAP, DCSEU and Solar.'), counted);
        Assert.isTrue(sooner.contains('- LIHEAP: Usable.'), sooner);

        Date later = Date.newInstance(2027, 3, 15);
        String afterwards = briefOn('0027', later);
        Assert.isTrue(afterwards.startsWith('Visit brief for HH-0027.\nVisit date: 15 Mar 2027, as asked. Every age, window and year in this brief is counted from that date.'), afterwards.left(300));
        Assert.isTrue(afterwards.contains('No paper on file is usable for any program on the visit date.'), afterwards);
        String stale = section(afterwards, 'Papers on file that are not enough or not usable on the visit date', 'Papers and proofs to collect');
        Assert.isTrue(stale.contains('- Larkspur Linen Service pay stub paid 11 Dec 2026\n'), stale);
        Assert.isTrue(stale.contains('   - LIHEAP: Not usable. '), stale);
        Assert.isFalse(afterwards.contains('- LIHEAP: Usable.'), afterwards);
        // The window in what to collect is counted from the visit date too.
        Assert.isTrue(afterwards.contains('from 14 Feb 2027 to 15 Mar 2027'), afterwards);
        Assert.isFalse(afterwards.contains('16 Nov 2026 to 15 Dec 2026'), afterwards);
    }

    @IsTest
    static void theBriefSaysWhichDateWasUsedAndWhy() {
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample('0058', false);
        Date today = Date.newInstance(2026, 12, 30);
        Date visit = Date.newInstance(2027, 1, 12);

        String asked = DocumentVisitBriefs.dateLine(packet, checkOn(packet, visit), true, today);
        Assert.areEqual('Visit date: 12 Jan 2027, as asked. Every age, window and year in this brief is counted from that date. The household\'s review date on record is 15 Dec 2026, so the check and any request made for that date can differ from this brief.', asked);

        String fromRecord = DocumentVisitBriefs.dateLine(packet, checkOn(packet, SAMPLE_DAY), false, today);
        Assert.areEqual('Visit date: 15 Dec 2026, the household\'s review date, because no visit date was given. Every age, window and year in this brief is counted from that date. That date is before today, 30 Dec 2026. Ask again with the visit date to count from the day of the visit.', fromRecord);

        String onTheDay = DocumentVisitBriefs.dateLine(packet, checkOn(packet, SAMPLE_DAY), false, SAMPLE_DAY);
        Assert.isFalse(onTheDay.contains('before today'), onTheDay);

        // A record with no review date: the loader has already put today there.
        packet.reviewDateOnRecord = false;
        packet.reviewDate = today;
        String noDate = DocumentVisitBriefs.dateLine(packet, checkOn(packet, today), false, today);
        Assert.areEqual('Visit date: 30 Dec 2026, which is today, because no visit date was given and the household\'s record has no review date. Every age, window and year in this brief is counted from that date.', noDate);
        String askedNoRecord = DocumentVisitBriefs.dateLine(packet, checkOn(packet, visit), true, today);
        Assert.isFalse(askedNoRecord.contains('on record'), askedNoRecord);
    }

    // ------------------------------------------------------------------
    // Who a paper comes from

    @IsTest
    static void whoAPaperComesFromIsReadFromTheStoredRules() {
        // Nothing on file: income papers from the employer or Social Security, and each program's form from the household.
        String nothing = briefOn('0081', SAMPLE_DAY);
        Assert.isTrue(nothing.contains('No papers are on file.'), nothing);
        Assert.isTrue(nothing.contains('   - Pay stubs: the employer.'), nothing);
        Assert.isTrue(nothing.contains('   - Social Security letter: the Social Security Administration.'), nothing);
        Assert.isTrue(nothing.contains('   - Zero-income form: the household itself.'), nothing);
        Assert.isTrue(nothing.contains('\n- Zero-income form, for LIHEAP: ' + DocumentRules.byId('liheap-zero-income').reason), nothing);
        // DCSEU does not name a Social Security letter, and the brief says so in the rule's words.
        Assert.isTrue(nothing.contains('\n- Social Security letter, for DCSEU: ' + DocumentRules.byId('dcseu-social-security').reason), nothing);

        Assert.areEqual('the employer', DocumentVisitBriefs.comesFrom(DocumentModel.FREQUENCY_LETTER, new List<String>{ 'dc-liheap' }));
        Assert.areEqual('the employer', DocumentVisitBriefs.comesFrom('w2', DocumentPolicy.PROGRAM_IDS));
    }

    @IsTest
    static void aPaperWithNoStoredSourceSaysSo() {
        // One rule can cover letters from several agencies. The brief names the agency that pays the benefit the letter is for,
        // from the sources in docs/DATA_SOURCES.md, and names it once however many programs want the letter.
        String humanServices = 'the DC Department of Human Services, when it is a DC benefit';
        Assert.areEqual(humanServices, DocumentVisitBriefs.comesFrom('benefit_letter:SNAP', DocumentPolicy.PROGRAM_IDS));
        Assert.areEqual(humanServices, DocumentVisitBriefs.comesFrom('benefit_letter:TANF', DocumentPolicy.PROGRAM_IDS));
        Assert.areEqual('the Social Security Administration', DocumentVisitBriefs.comesFrom('benefit_letter:SSI', DocumentPolicy.PROGRAM_IDS));
        Assert.areEqual('the Social Security Administration', DocumentVisitBriefs.comesFrom('benefit_letter:SOCIAL_SECURITY', DocumentPolicy.PROGRAM_IDS));
        Assert.areEqual('the Social Security Administration', DocumentVisitBriefs.comesFrom('benefit_letter:SOCIAL_SECURITY', new List<String>{ 'dc-lead-reduction' }));
        Assert.areEqual('the DC Department of Energy and Environment', DocumentVisitBriefs.comesFrom('benefit_letter:LIHEAP', DocumentPolicy.PROGRAM_IDS));
        // A benefit the stored list does not hold gets the general words, never a guess at an agency.
        for (DocumentRules.Rule r : DocumentRules.all()) {
            if (r.id == 'dcseu-benefit-letter') {
                r.benefits = new List<String>{ 'WIC' };
            }
        }
        Assert.areEqual('the agency that pays the benefit', DocumentVisitBriefs.comesFrom('benefit_letter:WIC', new List<String>{ 'dcseu-iq' }));
        // A letter with no benefit named has no rule at all, and Lead's rule for SNAP and LIHEAP letters, which it does not use, names nobody.
        Assert.areEqual(DocumentVisitBriefs.SOURCE_NOT_RECORDED, DocumentVisitBriefs.comesFrom('benefit_letter:', DocumentPolicy.PROGRAM_IDS));
        Assert.areEqual(DocumentVisitBriefs.SOURCE_NOT_RECORDED, DocumentVisitBriefs.comesFrom('benefit_letter:SNAP', new List<String>{ 'dc-lead-reduction' }));

        // Take the stored source away and the brief stops naming one. It never falls back to a guess.
        for (DocumentRules.Rule r : DocumentRules.all()) {
            r.comesFrom = null;
        }
        String brief = briefOn('0058', SAMPLE_DAY);
        Assert.isTrue(brief.contains('   - Pay stubs: source not recorded.'), brief);
        Assert.isTrue(brief.contains('   - Employment Verification Form: source not recorded.'), brief);
        Assert.isFalse(brief.contains('the employer.'), brief);
    }

    @IsTest
    static void aSourceKeyWithNoWordsIsNotShown() {
        for (DocumentRules.Rule r : DocumentRules.all()) {
            r.comesFrom = 'someone_new';
        }
        Assert.areEqual(DocumentVisitBriefs.SOURCE_NOT_RECORDED, DocumentVisitBriefs.comesFrom('pay_stub', DocumentPolicy.PROGRAM_IDS));
    }

    // ------------------------------------------------------------------
    // What to confirm in person

    @IsTest
    static void aNameThatDiffersIsConfirmedInPerson() {
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample('0219', false);
        DocumentModel.HouseholdCheck check = checkOn(packet, SAMPLE_DAY);
        String confirm = section(DocumentVisitBriefs.brief(packet, check, true, SAMPLE_DAY), 'Confirm in person', null);
        Assert.isTrue(confirm.startsWith('The checker could not settle these from the papers. A person decides each one.'), confirm);
        Assert.isTrue(confirm.contains('The name differs from the record. On the paper: '), confirm);
        Assert.isTrue(confirm.contains('On the record: ' + packet.members[0].name + '.'), confirm);
        // The address is never printed, on the paper or on the record.
        Assert.isFalse(confirm.contains(packet.recordAddress), confirm);
        // Each line is one of the checker's own held checks, or a program it answered Ask a person.
        Set<String> held = new Set<String>();
        for (DocumentModel.PaperOnFile paper : check.papers) {
            for (DocumentModel.PaperCheck c : check.paperChecks.get(paper.key)) {
                if (DocumentChecker.blocking(c)) {
                    held.add(c.detail);
                    Assert.isTrue(confirm.contains(': ' + c.detail), c.detail);
                    Assert.isTrue(confirm.contains(paper.description), 'every held paper is named: ' + paper.description);
                }
            }
        }
        Integer asks = 0;
        for (DocumentModel.ProgramAnswer p : check.programs) {
            if (p.answer == 'ask') {
                asks++;
                Assert.isTrue(confirm.contains(' answer is Ask a person: ' + p.reason), p.reason);
            }
        }
        Assert.isTrue(held.size() > 0 && asks == 4, held.size() + ' held, ' + asks + ' asks');
        // Papers held for the same reason share a line.
        Assert.areEqual(held.size() + asks + 1, confirm.split('\n').size(), 'nothing else is listed: ' + confirm);
    }

    @IsTest
    static void aReadingTheReaderWasNotSureOfIsConfirmedInPerson() {
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample('0027', false);
        String before = section(DocumentVisitBriefs.brief(packet, checkOn(packet, SAMPLE_DAY), true, SAMPLE_DAY), 'Confirm in person', null);
        Assert.areEqual('The checker found nothing to confirm in person.', before);

        packet.papers[0].fields.get('gross').confidence = 0.4;
        String after = section(DocumentVisitBriefs.brief(packet, checkOn(packet, SAMPLE_DAY), true, SAMPLE_DAY), 'Confirm in person', null);
        Assert.isTrue(after.contains('The reader wasn\'t sure of the gross pay. A person checks it against the paper.'), after);
    }

    @IsTest
    static void twoPeopleInOneHouseholdAreToldApart() {
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample('0027', false);
        packet.members.add(new DocumentModel.Member('m2', 'Sample Second'));
        String brief = DocumentVisitBriefs.brief(packet, checkOn(packet, SAMPLE_DAY), true, SAMPLE_DAY);
        Assert.isTrue(brief.contains('pay stub paid 11 Dec 2026, filed under ' + packet.members[0].name + ':'), brief);
    }

    // ------------------------------------------------------------------
    // The action, as restricted staff

    @IsTest
    static void staffGetABriefAndNothingIsSaved() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(new List<Id>{ ids.get('0058') });
        Household_Packet__c before = [SELECT Review_Date__c, Request_Status__c, LastModifiedDate FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE];
        List<PrepareVisitBrief.Output> results;
        Integer saves;
        Test.startTest();
        System.runAs(staff) {
            Integer savesBefore = Limits.getDmlStatements();
            results = PrepareVisitBrief.prepare(new List<PrepareVisitBrief.Input>{ request(ids.get('0058'), null) });
            saves = Limits.getDmlStatements() - savesBefore;
        }
        Test.stopTest();
        Assert.isTrue(results[0].ok, 'error: ' + results[0].errorMessage);
        Assert.areEqual('HH-0058', results[0].householdRef);
        Assert.areEqual('15 Dec 2026', results[0].visitDateUsed);
        Assert.isTrue(results[0].brief.contains('Visit date: 15 Dec 2026, the household\'s review date, because no visit date was given.'), results[0].brief);
        // With no visit date the brief is the saved review date's, so it matches the sample word for word.
        DocumentModel.Packet sample = DocumentSampleLoader.packetFromSample('0058', false);
        String expected = DocumentVisitBriefs.brief(sample, DocumentChecker.check(sample), false, DocumentPackets.todayInOrg());
        Assert.areEqual(expected, results[0].brief);

        Assert.areEqual(0, saves, 'a brief saves nothing');
        Household_Packet__c after = [SELECT Review_Date__c, Request_Status__c, LastModifiedDate FROM Household_Packet__c WHERE Id = :ids.get('0058') WITH SYSTEM_MODE];
        Assert.areEqual(before.Review_Date__c, after.Review_Date__c, 'the visit date is never saved as the review date');
        Assert.areEqual(before.Request_Status__c, after.Request_Status__c);
        Assert.areEqual(before.LastModifiedDate, after.LastModifiedDate);
        Assert.areEqual(0, [SELECT COUNT() FROM Document_Check__c WITH SYSTEM_MODE], 'no log entry');
    }

    @IsTest
    static void aVisitDateIsCountedFromAndNeverSaved() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(new List<Id>{ ids.get('0027') });
        Date today = DocumentPackets.todayInOrg();
        Date far = today.addDays(200);
        List<PrepareVisitBrief.Output> results;
        System.runAs(staff) {
            // One call, one household, three dates: the rows do not leak into each other.
            results = PrepareVisitBrief.prepare(
                new List<PrepareVisitBrief.Input>{
                    request(ids.get('0027'), DocumentDates.iso(far)),
                    request(ids.get('0027'), null),
                    request(ids.get('0027'), ' ' + DocumentDates.iso(today) + ' ')
                }
            );
        }
        Assert.isTrue(results[0].ok, 'error: ' + results[0].errorMessage);
        Assert.areEqual(DocumentDates.formatDate(far), results[0].visitDateUsed);
        Assert.isTrue(results[0].brief.contains('Visit date: ' + DocumentDates.formatDate(far) + ', as asked.'), results[0].brief);
        Assert.isTrue(results[0].brief.contains('The household\'s review date on record is 15 Dec 2026'), results[0].brief);
        // 200 days on, the December stubs are older than LIHEAP's 90 days.
        Assert.isTrue(results[0].brief.contains('No paper on file is usable for any program on the visit date.'), results[0].brief);
        DocumentModel.Packet sample = DocumentSampleLoader.packetFromSample('0027', false);
        Assert.isTrue(results[0].brief.contains(DocumentDrafts.programLines(checkOn(sample, far))), 'the answers are the checker\'s for that date');

        Assert.areEqual('15 Dec 2026', results[1].visitDateUsed, 'a blank date still means the saved review date');
        Assert.isTrue(results[1].brief.contains('Usable for LIHEAP, DCSEU and Solar.'), results[1].brief);
        Assert.areEqual(DocumentDates.formatDate(today), results[2].visitDateUsed, 'today is allowed');
        Assert.areEqual(SAMPLE_DAY, [SELECT Review_Date__c FROM Household_Packet__c WHERE Id = :ids.get('0027') WITH SYSTEM_MODE].Review_Date__c);
    }

    @IsTest
    static void aPastOrUnreadableVisitDateIsRefusedInItsOwnPlace() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(new List<Id>{ ids.get('0058') });
        Date today = DocumentPackets.todayInOrg();
        List<PrepareVisitBrief.Output> results;
        System.runAs(staff) {
            results = PrepareVisitBrief.prepare(
                new List<PrepareVisitBrief.Input>{
                    request(ids.get('0058'), DocumentDates.iso(today.addDays(-1))),
                    request(ids.get('0058'), 'next Tuesday'),
                    request(ids.get('0058'), '2027-02-30'),
                    request(ids.get('0058'), DocumentDates.iso(today.addDays(14))),
                    request(null, null),
                    null,
                    request('not an id', DocumentDates.iso(today.addDays(14)))
                }
            );
        }
        Assert.areEqual(7, results.size());
        Assert.areEqual(DocumentVisitBriefs.pastDate(today.addDays(-1), today), results[0].errorMessage);
        Assert.isTrue(results[0].errorMessage.contains('is before today'), results[0].errorMessage);
        Assert.areEqual(DocumentVisitBriefs.BAD_DATE, results[1].errorMessage);
        Assert.areEqual(DocumentVisitBriefs.BAD_DATE, results[2].errorMessage);
        for (Integer i : new List<Integer>{ 0, 1, 2, 4, 5, 6 }) {
            Assert.isFalse(results[i].ok, 'row ' + i);
            Assert.isNull(results[i].brief, 'row ' + i + ' has no brief');
        }
        Assert.isTrue(results[3].ok, 'error: ' + results[3].errorMessage);
        Assert.areEqual(DocumentService.NO_ID, results[4].errorMessage);
        Assert.areEqual(DocumentService.NO_ID, results[5].errorMessage);
        Assert.areEqual(DocumentService.BAD_ID, results[6].errorMessage);
    }

    @IsTest
    static void aPersonWithoutAccessGetsNoBrief() {
        Map<String, Id> ids = packetIds();
        User nobody = DocumentTestUsers.create(new List<String>());
        User staffNoShare = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        List<PrepareVisitBrief.Output> none;
        List<PrepareVisitBrief.Output> unshared;
        System.runAs(nobody) {
            none = PrepareVisitBrief.prepare(new List<PrepareVisitBrief.Input>{ request(ids.get('0058'), null) });
        }
        System.runAs(staffNoShare) {
            unshared = PrepareVisitBrief.prepare(new List<PrepareVisitBrief.Input>{ request(ids.get('0058'), null) });
        }
        Assert.isFalse(none[0].ok);
        Assert.isNotNull(none[0].errorMessage);
        Assert.isNull(none[0].brief, 'nothing leaks without access');
        Assert.isFalse(unshared[0].ok);
        Assert.areEqual(DocumentService.NOT_FOUND, unshared[0].errorMessage);
        Assert.isNull(unshared[0].brief);
    }

    @IsTest
    static void twoHundredBriefsInOneCall() {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        List<Id> copies = DocumentSampleLoader.loadMixedCopies(200);
        DocumentTestUsers.share(copies, staff.Id, 'Read');
        Date today = DocumentPackets.todayInOrg();
        List<PrepareVisitBrief.Input> requests = new List<PrepareVisitBrief.Input>();
        for (Integer i = 0; i < 200; i++) {
            // Every third row has no visit date, and the others are spread over the next weeks.
            requests.add(request(copies[i], Math.mod(i, 3) == 0 ? null : DocumentDates.iso(today.addDays(Math.mod(i, 40)))));
        }
        List<PrepareVisitBrief.Output> results;
        Integer queries;
        Integer saves;
        Integer cpu;
        Integer heap;
        Test.startTest();
        System.runAs(staff) {
            DocumentRules.cache = null;
            DocumentRules.paperCache = new Map<String, DocumentRules.Rule>();
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer cpuBefore = Limits.getCpuTime();
            results = PrepareVisitBrief.prepare(requests);
            queries = Limits.getQueries() - before;
            saves = Limits.getDmlStatements() - savesBefore;
            cpu = Limits.getCpuTime() - cpuBefore;
            heap = Limits.getHeapSize();
        }
        Test.stopTest();
        Assert.areEqual(200, results.size());
        List<String> refs = DocumentSampleLoader.refs();
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(results[i].ok, 'row ' + i + ': ' + results[i].errorMessage);
            String ref = 'HH-' + refs[Math.mod(i, refs.size())] + '-' + DocumentSampleLoader.copyTag(i);
            Assert.areEqual(ref, results[i].householdRef, 'same order as the input');
            Date expectedDay = Math.mod(i, 3) == 0 ? SAMPLE_DAY : today.addDays(Math.mod(i, 40));
            Assert.areEqual(DocumentDates.formatDate(expectedDay), results[i].visitDateUsed, 'row ' + i);
            Assert.isTrue(results[i].brief.startsWith('Visit brief for ' + ref + '.'), 'row ' + i);
        }
        Assert.areEqual(0, saves, 'briefs save nothing');
        Assert.isTrue(queries <= 7, 'briefs used ' + queries + ' queries for 200 packets');
        // Half the synchronous limit, so a slower org still has room.
        Assert.isTrue(cpu < Limits.getLimitCpuTime() / 2, 'briefs used ' + cpu + ' ms of CPU for 200 packets');
        Assert.isTrue(heap < Limits.getLimitHeapSize() / 2, 'briefs used ' + heap + ' bytes of heap for 200 packets');
    }
}
