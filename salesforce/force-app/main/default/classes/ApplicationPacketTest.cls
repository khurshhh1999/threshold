/**
 * The application packet: that it is prepared only when the checker's own
 * answer is Usable, that every line names its source or is left for a
 * person, that only a reviewer who types the printed line can mark it
 * reviewed, and that any later change ends that review. The actions run as
 * made-up users who hold only the two permission sets.
 */
@IsTest
private class ApplicationPacketTest {
    private static final List<String> PROGRAMS = new List<String>{ 'dc-liheap', 'dcseu-iq', 'dc-solar-for-all' };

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

    private static User staffWith(List<Id> packetIds, String level) {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        DocumentTestUsers.share(packetIds, staff.Id, level);
        return staff;
    }

    private static User reviewerWith(List<Id> packetIds) {
        User reviewer = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(packetIds, reviewer.Id, 'Edit');
        return reviewer;
    }

    private static PrepareApplicationPacket.Output prepare(Id packetId, String program) {
        PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
        r.packetId = packetId;
        r.program = program;
        return PrepareApplicationPacket.prepare(new List<PrepareApplicationPacket.Input>{ r })[0];
    }

    private static ShowApplicationPacket.Output show(Id packetId, String program) {
        ShowApplicationPacket.Input r = new ShowApplicationPacket.Input();
        r.packetId = packetId;
        r.program = program;
        return ShowApplicationPacket.show(new List<ShowApplicationPacket.Input>{ r })[0];
    }

    private static ReviewApplicationPacket.Input reviewRequest(Id packetId, String program, String key, String words) {
        ReviewApplicationPacket.Input r = new ReviewApplicationPacket.Input();
        r.packetId = packetId;
        r.program = program;
        r.reviewKey = key;
        r.personWords = words;
        return r;
    }

    private static ReviewApplicationPacket.Output review(Id packetId, String program, String key, String words) {
        return ReviewApplicationPacket.review(new List<ReviewApplicationPacket.Input>{ reviewRequest(packetId, program, key, words) })[0];
    }

    private static Application_Packet_Line__c lineLabelled(List<Application_Packet_Line__c> lines, String label) {
        for (Application_Packet_Line__c line : lines) {
            if (line.Label__c == label) {
                return line;
            }
        }
        Assert.fail('no line labelled ' + label);
        return null;
    }

    /** What a person reads at the end of the packet. */
    private static String lastLine(String packetText) {
        return String.isBlank(packetText) ? null : packetText.substringAfterLast('\n');
    }

    private static Application_Packet__c saved(Id packetId, String program) {
        List<Application_Packet__c> found = [
            SELECT Id, Status__c, Program__c, Review_Date__c, Rules_Version__c, Content_Key__c, Reviewed_Key__c, Prepared_By__c, Prepared_At__c, Reviewed_By__c, Reviewed_At__c
            FROM Application_Packet__c
            WHERE Household_Packet__c = :packetId AND Program__c = :program
            WITH SYSTEM_MODE
        ];
        Assert.isTrue(found.size() <= 1, 'one packet for each household and program');
        return found.isEmpty() ? null : found[0];
    }

    private static List<Application_Packet_Line__c> savedLines(Id packetId, String program) {
        return [
            SELECT Id, Order__c, Section__c, Label__c, Value__c, Source_Type__c, Source_Document__c, Source_Field__c, Source__c, Needs_A_Person__c, Needs_A_Person_Reason__c, Corrected_Value__c, Correction_Note__c
            FROM Application_Packet_Line__c
            WHERE Application_Packet__r.Household_Packet__c = :packetId AND Application_Packet__r.Program__c = :program
            WITH SYSTEM_MODE
            ORDER BY Order__c
        ];
    }

    private static Integer logCount(String action) {
        return [SELECT COUNT() FROM Document_Check__c WHERE Action__c = :action WITH SYSTEM_MODE];
    }

    private static Integer packetCount() {
        return [SELECT COUNT() FROM Application_Packet__c WITH SYSTEM_MODE];
    }

    private static void setReviewDate(Id packetId, Date day) {
        Database.update(new Household_Packet__c(Id = packetId, Review_Date__c = day), true, AccessLevel.SYSTEM_MODE);
    }

    /** One more pay stub on file, two weeks before the others. */
    private static void addAPaper(Id packetId) {
        Household_Document__c paper = new Household_Document__c(Packet__c = packetId, Paper_Key__c = 'extra-stub-2026-11-13', Kind__c = 'pay_stub', Member_Key__c = 'm1', Job_Key__c = 'a', Reading_Source__c = 'stored');
        Database.insert(paper, true, AccessLevel.SYSTEM_MODE);
        Map<String, String> values = new Map<String, String>{
            'employer' => 'Larkspur Linen Service',
            'name' => 'Alex Parker',
            // The same address as the household record, so the new paper does not disagree with it.
            'address' => (String) DocumentSampleLoader.sample('0027').get('recordAddress'),
            'payDate' => '2026-11-13',
            'period' => '2026-10-25/2026-11-07',
            'gross' => '184000',
            'deductions' => '42740',
            'net' => '141260',
            'frequency' => 'biweekly',
            'page' => '1/1'
        };
        List<Document_Value__c> rows = new List<Document_Value__c>();
        for (String field : values.keySet()) {
            rows.add(new Document_Value__c(Document__c = paper.Id, Field__c = field, Text_Value__c = values.get(field), Evidence__c = values.get(field), Confidence__c = 0.97, Set_By__c = 'Reader'));
        }
        Database.insert(rows, true, AccessLevel.SYSTEM_MODE);
    }

    /** Every line has a value with a source, or is blank and left for a person with a reason. Never both, never neither. */
    private static void assertSourcedOrForAPerson(List<Application_Packet_Line__c> lines, String label) {
        Assert.isFalse(lines.isEmpty(), label + ': a packet has lines');
        for (Integer i = 0; i < lines.size(); i++) {
            Application_Packet_Line__c line = lines[i];
            String spot = label + ', line ' + (i + 1) + ' ' + line.Label__c;
            Assert.areEqual(i + 1, line.Order__c.intValue(), spot + ': numbered in order');
            Assert.isTrue(String.isNotBlank(line.Section__c) && String.isNotBlank(line.Label__c), spot);
            if (String.isBlank(line.Value__c)) {
                Assert.isTrue(line.Needs_A_Person__c, spot + ': a blank is left for a person');
                Assert.isTrue(String.isNotBlank(line.Needs_A_Person_Reason__c), spot + ': with a reason');
                Assert.areEqual('None', line.Source_Type__c, spot);
            } else {
                Assert.isFalse(line.Needs_A_Person__c, spot);
                Assert.isTrue(new Set<String>{ 'Household record', 'Paper', 'Checker' }.contains(line.Source_Type__c), spot + ': ' + line.Source_Type__c);
                Assert.isTrue(String.isNotBlank(line.Source__c) && String.isNotBlank(line.Source_Field__c), spot + ': the source is named');
            }
            if (line.Source_Type__c == 'Paper') {
                Assert.isNotNull(line.Source_Document__c, spot + ': a paper value points to its paper');
            }
            for (String shown : new List<String>{ line.Label__c, line.Value__c, line.Source__c, line.Needs_A_Person_Reason__c }) {
                Assert.isFalse(shown != null && Pattern.compile('\\d{3}-\\d{2}-\\d{4}').matcher(shown).find(), spot + ': no full Social Security number');
            }
        }
    }

    // ------------------------------------------------------------------
    // Ready means the checker's answer is Usable, and nothing else

    @IsTest
    static void onlyTheCheckersUsableAnswerAllowsAPacket() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(ids.values(), 'Edit');
        // Every sample household with every program, in one call.
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        List<String> refs = new List<String>();
        for (String ref : DocumentSampleLoader.refs()) {
            for (String program : PROGRAMS) {
                PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
                r.packetId = ids.get(ref);
                r.program = program;
                requests.add(r);
                refs.add(ref);
            }
        }
        List<PrepareApplicationPacket.Output> results;
        System.runAs(staff) {
            results = PrepareApplicationPacket.prepare(requests);
        }
        Set<String> refusedAnswers = new Set<String>();
        Integer prepared = 0;
        for (Integer i = 0; i < requests.size(); i++) {
            String ref = refs[i];
            String program = requests[i].program;
            PrepareApplicationPacket.Output out = results[i];
            DocumentModel.HouseholdCheck check = DocumentChecker.check(DocumentSampleLoader.packetFromSample(ref, false));
            DocumentModel.ProgramAnswer answer = check.program(program);
            String label = ref + ' ' + program + ' ' + answer.answer;
            Assert.areEqual(answer.answer == 'usable', out.ok, label + ': ' + out.errorMessage);
            if (out.ok) {
                prepared++;
                Assert.areEqual('Prepared', out.status, label);
                Assert.isTrue(out.packetText.startsWith('Application packet for HH-' + ref + ', ' + DocumentPolicy.PROGRAM_DISPLAY.get(program) + '.'), label);
                continue;
            }
            refusedAnswers.add(answer.answer);
            Assert.isTrue(out.errorMessage.startsWith('No application packet was prepared for HH-' + ref), label + ': ' + out.errorMessage);
            // The checker's own answer and reason, word for word.
            Assert.isTrue(out.errorMessage.contains('The answer is ' + DocumentService.answerWord(answer.answer) + ': ' + answer.reason), label + ': ' + out.errorMessage);
            // What is missing is listed as the draft action lists it.
            Integer n = 1;
            for (DocumentModel.NeedItem item : check.stillNeeded) {
                if (item.programs.contains(program)) {
                    Assert.isTrue(out.errorMessage.contains(String.join(DocumentDrafts.itemLines(item, n), '\n')), label + ': item ' + item.id);
                    n++;
                }
            }
            Assert.isNull(out.packetText, label);
            Assert.areEqual('', out.reviewLine, label);
            Assert.areEqual('', out.reviewKey, label);
        }
        Assert.areEqual(new Set<String>{ 'ask', 'more_needed', 'missing' }, refusedAnswers, 'the samples cover these three answers');
        // 0027 for all three programs, 0073 for Efficiency, 0167 for Efficiency and Solar.
        Assert.areEqual(6, prepared);
        Assert.areEqual(6, packetCount());
        Assert.areEqual(6, logCount(PrepareApplicationPacket.LOG_ACTION));
    }

    @IsTest
    static void aNotUsableAnswerRefusesToo() {
        Map<String, Id> ids = packetIds();
        // By mid-June the December stubs are too old for LIHEAP.
        setReviewDate(ids.get('0027'), Date.newInstance(2027, 6, 15));
        User staff = staffWith(new List<Id>{ ids.get('0027') }, 'Edit');
        PrepareApplicationPacket.Output out;
        System.runAs(staff) {
            out = prepare(ids.get('0027'), 'LIHEAP');
        }
        Assert.isFalse(out.ok);
        Assert.isTrue(out.errorMessage.contains('The answer is Not usable: '), 'error: ' + out.errorMessage);
        Assert.areEqual(0, packetCount());
    }

    @IsTest
    static void leadAndUnknownProgramsAreRefused() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(new List<Id>{ ids.get('0027') }, 'Edit');
        List<String> asked = new List<String>{ 'Lead', 'dc-lead-reduction', ' lead ', null, '', 'everything', 'weatherization', 'liheap', 'dc-solar-for-all' };
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        for (String program : asked) {
            PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
            r.packetId = ids.get('0027');
            r.program = program;
            requests.add(r);
        }
        List<PrepareApplicationPacket.Output> out;
        ShowApplicationPacket.Output shown;
        System.runAs(staff) {
            out = PrepareApplicationPacket.prepare(requests);
            shown = show(ids.get('0027'), 'Lead');
        }
        for (Integer i = 0; i < 3; i++) {
            Assert.areEqual(ApplicationPackets.LEAD_REFUSED, out[i].errorMessage, 'program: ' + asked[i]);
        }
        Assert.areEqual(ApplicationPackets.LEAD_REFUSED, shown.errorMessage);
        for (Integer i = 3; i < 7; i++) {
            Assert.areEqual(ApplicationPackets.NO_PROGRAM, out[i].errorMessage, 'program: ' + asked[i]);
        }
        Assert.isTrue(out[7].ok, 'a program is named by its short name in any capitals');
        Assert.isTrue(out[8].ok, 'or by its key');
        Assert.areEqual(2, packetCount());
        Assert.isFalse(DocumentPolicy.PACKET_LINES.containsKey('dc-lead-reduction'), 'no stored lines for Lead');
    }

    // ------------------------------------------------------------------
    // Every line has a source or is left for a person

    @IsTest
    static void everyLineOfEveryReadySampleHasASourceOrIsLeftForAPerson() {
        List<Date> days = new List<Date>{ Date.newInstance(2026, 12, 15), Date.newInstance(2026, 12, 28), Date.newInstance(2027, 1, 5), Date.newInstance(2027, 6, 15) };
        Integer ready = 0;
        for (String ref : DocumentSampleLoader.refs()) {
            for (Boolean after : new List<Boolean>{ false, true }) {
                DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample(ref, after);
                for (Date day : days) {
                    packet.reviewDate = day;
                    DocumentModel.HouseholdCheck check = DocumentChecker.check(packet);
                    for (String program : PROGRAMS) {
                        if (!ApplicationPackets.isReady(check, program)) {
                            continue;
                        }
                        ready++;
                        String label = ref + (after ? ' after' : '') + ' ' + program + ' ' + DocumentDates.iso(day);
                        List<Application_Packet_Line__c> lines = ApplicationPackets.buildLines(packet, check, program);
                        // The same input always gives the same lines and the same key.
                        Assert.areEqual(ApplicationPackets.linesKey(lines), ApplicationPackets.linesKey(ApplicationPackets.buildLines(packet, check, program)), label);
                        // In memory a sample's papers have no record, so the paper check is made on saved packets below.
                        for (Application_Packet_Line__c line : lines) {
                            if (line.Source_Type__c == 'Paper') {
                                line.Source_Document__c = UserInfo.getUserId();
                            }
                        }
                        assertSourcedOrForAPerson(lines, label);
                        // The sections come in the stored order, and the first line is the checker's answer, word for word.
                        List<String> sections = new List<String>();
                        for (Application_Packet_Line__c line : lines) {
                            if (!sections.contains(line.Section__c)) {
                                sections.add(line.Section__c);
                            }
                        }
                        List<String> stored = new List<String>();
                        for (List<String> entry : DocumentPolicy.PACKET_LINES.get(program)) {
                            if (!stored.contains(entry[0])) {
                                stored.add(entry[0]);
                            }
                        }
                        Assert.areEqual(stored, sections, label);
                        Assert.areEqual('Usable. ' + check.program(program).reason, lines[0].Value__c, label);
                    }
                }
            }
        }
        Assert.isTrue(ready >= 15, 'ready sample, program and date combinations checked: ' + ready);
    }

    @IsTest
    static void aSavedPacketNamesTheRecordThePaperAndTheChecker() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User staff = staffWith(new List<Id>{ household }, 'Edit');
        PrepareApplicationPacket.Output out;
        System.runAs(staff) {
            out = prepare(household, 'LIHEAP');
        }
        Assert.isTrue(out.ok, 'error: ' + out.errorMessage);
        List<Application_Packet_Line__c> lines = savedLines(household, 'dc-liheap');
        assertSourcedOrForAPerson(lines, '0027 LIHEAP');
        Map<String, Application_Packet_Line__c> byLabel = new Map<String, Application_Packet_Line__c>();
        for (Application_Packet_Line__c line : lines) {
            byLabel.put(line.Label__c, line);
        }
        Assert.areEqual('HH-0027', byLabel.get('Household reference').Value__c);
        Assert.areEqual('Household record', byLabel.get('Household reference').Source_Type__c);
        Assert.areEqual('Alex Parker', byLabel.get('Name of a person listed with the papers (1 of 1)').Value__c);
        Assert.areEqual('Member_1_Name__c', byLabel.get('Name of a person listed with the papers (1 of 1)').Source_Field__c);
        Assert.areEqual((String) DocumentSampleLoader.sample('0027').get('recordAddress'), byLabel.get('Home address').Value__c);
        // Lines with no stored source are blank, not guessed.
        for (String blank : new List<String>{ 'Number of people in the home', 'Other income in the home, or a statement that there is none' }) {
            Assert.isNull(byLabel.get(blank).Value__c, blank);
            Assert.isTrue(byLabel.get(blank).Needs_A_Person__c, blank);
        }
        // A value read from a paper points to that paper and names the value.
        Map<Id, Household_Document__c> papers = new Map<Id, Household_Document__c>([SELECT Id, Paper_Key__c FROM Household_Document__c WHERE Packet__c = :household WITH SYSTEM_MODE]);
        Integer grossLines = 0;
        for (Application_Packet_Line__c line : lines) {
            if (line.Source_Type__c == 'Paper') {
                Assert.isTrue(papers.containsKey(line.Source_Document__c), line.Label__c);
            }
            if (line.Label__c == 'Gross pay') {
                grossLines++;
                Assert.areEqual('$1,840.00', line.Value__c);
                Assert.areEqual('gross', line.Source_Field__c);
                Assert.isTrue(line.Source__c.startsWith('Larkspur Linen Service pay stub paid ') && line.Source__c.endsWith(', gross pay'), line.Source__c);
            }
        }
        Assert.areEqual(2, grossLines, 'one for each of the two stubs');
        // The one figure shown is the checker's own, and is called the checker's.
        Application_Packet_Line__c figure = byLabel.get('Gross pay in LIHEAP\'s 30-day window, the checker\'s figure');
        Assert.areEqual('$3,680.00', figure.Value__c);
        Assert.areEqual('Checker', figure.Source_Type__c);
        // The text is the lines, the blanks and the review line, and says nothing was submitted.
        Assert.isTrue(out.packetText.contains('Status: Prepared, not reviewed. Nothing was submitted. A person reviews this packet, corrects it and submits it themselves.'), out.packetText);
        Assert.isTrue(out.packetText.contains('Order of the lines: Sections follow the topics of DOEE\'s LIHEAP and Utility Discount paper application (file dated 20 January 2026), in Threshold\'s own words and numbering.'), out.packetText);
        Assert.isTrue(out.packetText.contains('\nNeeds a person\n' + out.needsAPerson + '\n'), out.packetText);
        Assert.areEqual(out.reviewLine, lastLine(out.packetText));
        Assert.isTrue(Pattern.matches('reviewed HH-0027 LIHEAP [0-9A-F]{6}', out.reviewLine), out.reviewLine);
        Assert.isFalse(Pattern.compile('[a-zA-Z0-9]{18}').matcher(out.packetText).find(), 'no record Id in the text');
        Assert.isFalse(out.packetText.contains('\u2014') || out.packetText.contains('\u2013'), 'no dashes');
        Assert.isFalse(out.packetText.toLowerCase().contains('eligible'), 'no eligibility statement');
        // Efficiency has no figure from the checker, so that line is blank.
        System.runAs(staff) {
            out = prepare(household, 'Efficiency');
        }
        Assert.isTrue(out.needsAPerson.contains('Income figure for the form: The checker produces no income figure for this program'), out.needsAPerson);
    }

    @IsTest
    static void whenAPaperAndTheRecordDisagreeBothAreShownAndNeitherIsChosen() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0219');
        // A caseworker accepts the other name on the stubs, which makes the papers usable. The record still says something else.
        DocumentSampleLoader.applyAfterActions('0219', household);
        User staff = staffWith(new List<Id>{ household }, 'Edit');
        PrepareApplicationPacket.Output out;
        System.runAs(staff) {
            out = prepare(household, 'LIHEAP');
        }
        Assert.isTrue(out.ok, 'error: ' + out.errorMessage);
        Integer disagreements = 0;
        for (Application_Packet_Line__c line : savedLines(household, 'dc-liheap')) {
            if (line.Label__c.startsWith('Name of a person') || line.Label__c == 'Home address') {
                disagreements++;
                Assert.isNull(line.Value__c, line.Label__c + ': no value is chosen');
                Assert.isTrue(line.Needs_A_Person__c, line.Label__c);
                Assert.isTrue(line.Needs_A_Person_Reason__c.contains('On the household record: '), line.Needs_A_Person_Reason__c);
                Assert.isTrue(line.Needs_A_Person_Reason__c.contains('On Fennimore Dental Group pay stub paid '), line.Needs_A_Person_Reason__c);
            }
        }
        Assert.areEqual(2, disagreements);
        Assert.isTrue(out.needsAPerson.contains('On the household record: Morgan Kim. On Fennimore Dental Group pay stub paid 27 Nov 2026: Morgan Kim-Holt.'), out.needsAPerson);
        Assert.isTrue(out.needsAPerson.contains('so no address was chosen'), out.needsAPerson);
    }

    /** A made-up number in the way it might be typed, joined from pieces so none is written whole in this file. */
    private static String madeUp(String divider) {
        return '123' + divider + '45' + divider + '6789';
    }

    @IsTest
    static void everyWayOfTypingASocialSecurityNumberIsMasked() {
        for (String divider : new List<String>{ '-', ' ', '.', '', ' - ', '\u2010', '\u2011', '\u2013', '\u2014', '\u2212', '\u00A0', '  ' }) {
            for (String around : new List<String>{ '{0}', 'SSN {0} on file', 'SSN:{0}.', '({0})', 'SSN{0}', 'line one\n{0}\nline three', '{0}, {0}' }) {
                String typed = around.replace('{0}', madeUp(divider));
                Assert.areEqual(around.replace('{0}', 'XXX-XX-6789'), ApplicationPackets.masked(typed), 'divider [' + divider + '] in ' + around);
            }
        }
        Assert.areEqual('XXX-XX-6789', ApplicationPackets.masked('123' + '-45 ' + '6789'), 'a hyphen, then a space');
    }

    @IsTest
    static void ordinaryNumbersAreNotMasked() {
        for (String words : new List<String>{
            '$1,840.00', '$123,456,789.00', '$250000000', '$ 250000000', '250000000.50', '$840.00 2026', '184000', 'Gross pay: $3,680.00, then $47,840 a year',
            '202-555-0147', '(202) 555-0147', '202.555.0147', '202 555 0147', '2025550147', '+1 202-555-0147', '555-0147',
            '2026-12-15', '15 Dec 2026', '12/15/2026', '15.12.2026', '12-15-2026', '2026-10-25/2026-11-07', '20261215',
            '20020-1234', 'Washington, DC 20020-1234', '1418 Quillwort Lane SE, Washington, DC 20020', 'HH-0027', 'reviewed HH-0027 LIHEAP 294586', 'XXX-XX-6789', '12-3456789', '1234567890123'
        }) {
            Assert.areEqual(words, ApplicationPackets.masked(words), words);
        }
        Assert.isNull(ApplicationPackets.masked(null));
    }

    @IsTest
    static void aNumberTypedInACorrectionReachesNeitherThePacketTextNorTheLog() {
        Id household = packetIds().get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        List<String> dividers = new List<String>{ '-', '.', ' ', '\u2013', '' };
        System.runAs(reviewer) {
            Assert.isTrue(prepare(household, 'LIHEAP').ok);
            // One on a line that will change, so it is copied to the log, and the rest on lines that stay.
            List<Application_Packet_Line__c> edits = new List<Application_Packet_Line__c>();
            for (Application_Packet_Line__c line : savedLines(household, 'dc-liheap')) {
                Boolean moves = line.Label__c == 'Gross pay in LIHEAP\'s 30-day window, the checker\'s figure';
                if (moves || edits.size() < dividers.size()) {
                    String typed = madeUp(moves ? '.' : dividers[edits.size()]);
                    edits.add(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'SSN ' + typed, Correction_Note__c = 'Their number is ' + typed));
                }
            }
            Database.update(edits, true, AccessLevel.USER_MODE);
            ShowApplicationPacket.Output shown = show(household, 'LIHEAP');
            assertNoneOf(dividers, shown.packetText);
            Assert.isTrue(shown.packetText.contains('SSN XXX-XX-6789. Note: Their number is XXX-XX-6789.'), shown.packetText);
            Assert.isTrue(review(household, 'LIHEAP', shown.reviewKey, shown.reviewLine).ok, 'The review saves the packet text to the log.');
        }
        setReviewDate(household, Date.newInstance(2026, 12, 16));
        System.runAs(reviewer) {
            assertNoneOf(dividers, prepare(household, 'LIHEAP').packetText);
        }
        String logged = '';
        for (Document_Check__c log : [SELECT Request_Text__c, Locked_Content__c, Note__c FROM Document_Check__c WHERE Packet__c = :household WITH SYSTEM_MODE]) {
            logged += log.Request_Text__c + '\n' + log.Locked_Content__c + '\n' + log.Note__c + '\n';
        }
        assertNoneOf(dividers, logged);
        Assert.isTrue(logged.contains('Corrected value: SSN XXX-XX-6789. Note: Their number is XXX-XX-6789'), 'the dropped correction is kept in the log, masked');
    }

    private static void assertNoneOf(List<String> dividers, String text) {
        for (String divider : dividers) {
            Assert.isFalse(text.contains(madeUp(divider)), 'a full number, divided by [' + divider + ']');
        }
    }

    @IsTest
    static void noFullSocialSecurityNumberReachesALine() {
        // Built in two pieces so no full number is written in this file.
        String number9 = '123-45-' + '6789';
        Assert.areEqual('SSN XXX-XX-6789 on file', ApplicationPackets.masked('SSN ' + number9 + ' on file'));
        Assert.areEqual('XXX-XX-6789', ApplicationPackets.masked(madeUp(' ')));
        Assert.areEqual('20020-1234', ApplicationPackets.masked('20020-1234'), 'a ZIP code is left alone');
        DocumentModel.Packet packet = DocumentSampleLoader.packetFromSample('0027', false);
        packet.recordAddress = packet.recordAddress + ' ' + number9;
        packet.members[0].name = 'Alex Parker';
        DocumentModel.HouseholdCheck check = DocumentChecker.check(packet);
        List<Application_Packet_Line__c> lines = ApplicationPackets.buildLines(packet, check, 'dc-liheap');
        String everything = JSON.serialize(lines) + ApplicationPackets.packetText('HH-0027', 'dc-liheap', packet.reviewDate, check.rulesVersion, 'Prepared', null, null, lines, 'x');
        Assert.isFalse(everything.contains(number9), 'the full number is nowhere');
        Assert.isTrue(everything.contains('XXX-XX-6789'), 'only its last four digits');
        // A reviewer's correction is masked when it is shown, too.
        lines[1].Corrected_Value__c = number9;
        String shown = ApplicationPackets.packetText('HH-0027', 'dc-liheap', packet.reviewDate, check.rulesVersion, 'Prepared', null, null, lines, 'x');
        Assert.isFalse(shown.contains(number9));
    }

    // ------------------------------------------------------------------
    // Who may prepare, and who may review

    @IsTest
    static void preparingNeedsThePermissionAndEditAccessToTheHousehold() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        // The approvers set alone has no prepare permission.
        User approverOnly = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ household }, approverOnly.Id, 'Edit');
        User nobody = DocumentTestUsers.create(new List<String>());
        DocumentTestUsers.share(new List<Id>{ household }, nobody.Id, 'Edit');
        User reader = staffWith(new List<Id>{ household }, 'Read');
        User stranger = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        System.runAs(approverOnly) {
            Assert.areEqual(PrepareApplicationPacket.NO_PERMISSION, prepare(household, 'LIHEAP').errorMessage);
        }
        System.runAs(nobody) {
            Assert.areEqual(PrepareApplicationPacket.NO_PERMISSION, prepare(household, 'LIHEAP').errorMessage);
        }
        // Read-only sharing is refused before any line is built or saved.
        System.runAs(reader) {
            Assert.areEqual(ApplicationPackets.NO_EDIT, prepare(household, 'LIHEAP').errorMessage);
        }
        System.runAs(stranger) {
            Assert.areEqual(DocumentService.NOT_FOUND, prepare(household, 'LIHEAP').errorMessage);
            Assert.areEqual(DocumentService.NOT_FOUND, show(household, 'LIHEAP').errorMessage);
        }
        Assert.areEqual(0, packetCount());
        Assert.areEqual(0, [SELECT COUNT() FROM Application_Packet_Line__c WITH SYSTEM_MODE]);
        Assert.areEqual(0, [SELECT COUNT() FROM Document_Check__c WITH SYSTEM_MODE]);
    }

    @IsTest
    static void staffCannotReviewAndAReviewerWithTheTypedLineCan() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User staff = staffWith(new List<Id>{ household }, 'Edit');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output prepared;
        ReviewApplicationPacket.Output byStaff;
        System.runAs(staff) {
            prepared = prepare(household, 'LIHEAP');
            byStaff = review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine);
        }
        Assert.areEqual(ReviewApplicationPacket.NO_PERMISSION, byStaff.errorMessage);
        Assert.areEqual('Prepared', saved(household, 'dc-liheap').Status__c);

        ReviewApplicationPacket.Output noKey;
        ReviewApplicationPacket.Output otherWords;
        ReviewApplicationPacket.Output lowerCase;
        ReviewApplicationPacket.Output done;
        ReviewApplicationPacket.Output again;
        System.runAs(reviewer) {
            noKey = review(household, 'LIHEAP', null, prepared.reviewLine);
            otherWords = review(household, 'LIHEAP', prepared.reviewKey, 'I have reviewed it');
            lowerCase = review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine.toLowerCase());
            Assert.areEqual('Prepared', saved(household, 'dc-liheap').Status__c);
            done = review(household, 'LIHEAP', prepared.reviewKey, lastLine(prepared.packetText));
            // The same call again, and "yes" after it, change nothing.
            again = review(household, 'LIHEAP', prepared.reviewKey, 'yes');
        }
        Assert.areEqual(ReviewApplicationPacket.NOT_SHOWN, noKey.errorMessage);
        Assert.areEqual(ReviewApplicationPacket.NOT_THE_LINE, otherWords.errorMessage);
        Assert.areEqual(ReviewApplicationPacket.NOT_THE_LINE, lowerCase.errorMessage, 'capitals count');
        Assert.isTrue(done.ok && done.changed, 'error: ' + done.errorMessage);
        Assert.areEqual(ReviewApplicationPacket.DONE, done.message);
        Assert.isTrue(again.ok && !again.changed, 'error: ' + again.errorMessage);
        Assert.isTrue(again.message.startsWith('This packet was already marked reviewed. Nothing changed.'), again.message);

        Application_Packet__c record = saved(household, 'dc-liheap');
        Assert.areEqual('Reviewed', record.Status__c);
        Assert.areEqual(reviewer.Id, record.Reviewed_By__c);
        Assert.isNotNull(record.Reviewed_At__c);
        Assert.areEqual(staff.Id, record.Prepared_By__c);
        Assert.areEqual(prepared.reviewKey, record.Reviewed_Key__c);
        Assert.areEqual(1, logCount(ReviewApplicationPacket.LOG_ACTION), 'one log entry for the review');
        Document_Check__c log = [SELECT Note__c, Request_Key__c, Request_Text__c, Review_Date__c, Answers__c FROM Document_Check__c WHERE Action__c = :ReviewApplicationPacket.LOG_ACTION WITH SYSTEM_MODE];
        Assert.areEqual('LIHEAP: Packet marked reviewed by a person. Nothing was submitted.', log.Note__c);
        Assert.areEqual(prepared.reviewKey, log.Request_Key__c);
        Assert.isTrue(log.Request_Text__c.contains('Household reference: HH-0027'), 'the log keeps the lines that were reviewed');
        Assert.areEqual(Date.newInstance(2026, 12, 15), log.Review_Date__c);

        // Shown again, it says who reviewed it and offers no line.
        ShowApplicationPacket.Output shown;
        PrepareApplicationPacket.Output preparedAgain;
        System.runAs(staff) {
            shown = show(household, 'LIHEAP');
            preparedAgain = prepare(household, 'LIHEAP');
        }
        Assert.areEqual('Reviewed', shown.status);
        Assert.isTrue(shown.packetText.contains('Status: Reviewed by Sample Tester on '), shown.packetText);
        Assert.areEqual('', shown.reviewLine);
        Assert.isTrue(preparedAgain.ok && !preparedAgain.changed, 'preparing an unchanged reviewed packet saves nothing');
        Assert.areEqual('Reviewed', preparedAgain.status);
        Assert.areEqual('', preparedAgain.reviewLine);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual(1, logCount(PrepareApplicationPacket.LOG_ACTION), 'and adds no log entry');
    }

    @IsTest
    static void aLineForAnotherHouseholdOrProgramIsRefused() {
        Map<String, Id> ids = packetIds();
        Id first = ids.get('0027');
        Id second = ids.get('0167');
        User reviewer = reviewerWith(new List<Id>{ first, second });
        System.runAs(reviewer) {
            PrepareApplicationPacket.Output liheap = prepare(first, 'LIHEAP');
            PrepareApplicationPacket.Output solar = prepare(first, 'Solar');
            PrepareApplicationPacket.Output other = prepare(second, 'Solar');
            Assert.isTrue(liheap.ok && solar.ok && other.ok);
            Assert.areNotEqual(liheap.reviewKey, solar.reviewKey);
            Assert.areNotEqual(solar.reviewKey, other.reviewKey);
            // Another program's key and line for the same household.
            Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, review(first, 'LIHEAP', solar.reviewKey, solar.reviewLine).errorMessage);
            // Another household's key and line for the same program.
            Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, review(first, 'Solar', other.reviewKey, other.reviewLine).errorMessage);
            // The right key with another packet's line.
            Assert.areEqual(ReviewApplicationPacket.NOT_THE_LINE, review(first, 'Solar', solar.reviewKey, other.reviewLine).errorMessage);
            Assert.areEqual(ReviewApplicationPacket.NOT_THE_LINE, review(first, 'Solar', solar.reviewKey, liheap.reviewLine).errorMessage);
            // No packet was prepared for Efficiency.
            Assert.areEqual(ReviewApplicationPacket.NO_PACKET, review(first, 'Efficiency', solar.reviewKey, solar.reviewLine).errorMessage);
            Assert.areEqual(ApplicationPackets.LEAD_REFUSED, review(first, 'Lead', solar.reviewKey, solar.reviewLine).errorMessage);
        }
        Assert.areEqual(0, logCount(ReviewApplicationPacket.LOG_ACTION));
        Assert.areEqual(0, [SELECT COUNT() FROM Application_Packet__c WHERE Status__c != 'Prepared' WITH SYSTEM_MODE]);
    }

    @IsTest
    static void aReviewerWhoCanOnlyReadTheHouseholdCannotReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User staff = staffWith(new List<Id>{ household }, 'Edit');
        User reviewer = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        DocumentTestUsers.share(new List<Id>{ household }, reviewer.Id, 'Read');
        PrepareApplicationPacket.Output prepared;
        ReviewApplicationPacket.Output out;
        System.runAs(staff) {
            prepared = prepare(household, 'LIHEAP');
        }
        System.runAs(reviewer) {
            out = review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine);
        }
        Assert.isFalse(out.ok, 'sharing still decides which packets can be reviewed');
        Assert.areEqual(ReviewApplicationPacket.NO_EDIT, out.errorMessage);
        Assert.areEqual('Prepared', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual(0, logCount(ReviewApplicationPacket.LOG_ACTION));
    }

    @IsTest
    static void nobodyEditsAPacketByHandExceptAReviewersTwoCorrectionFields() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User staff = staffWith(new List<Id>{ household }, 'Edit');
        User reviewer = reviewerWith(new List<Id>{ household });
        System.runAs(staff) {
            Assert.isTrue(prepare(household, 'LIHEAP').ok);
        }
        Application_Packet__c record = saved(household, 'dc-liheap');
        Application_Packet_Line__c line = savedLines(household, 'dc-liheap')[1];
        List<SObject> forbidden = new List<SObject>{
            new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'),
            new Application_Packet__c(Id = record.Id, Reviewed_Key__c = 'x'),
            new Application_Packet__c(Id = record.Id, Content_Key__c = 'x'),
            new Application_Packet_Line__c(Id = line.Id, Value__c = 'HH-9999'),
            new Application_Packet_Line__c(Id = line.Id, Needs_A_Person__c = true),
            new Application_Packet_Line__c(Id = line.Id, Source__c = 'somewhere else')
        };
        for (User person : new List<User>{ staff, reviewer }) {
            Integer refused = 0;
            System.runAs(person) {
                for (SObject byHand : forbidden) {
                    try {
                        Database.update(byHand, true, AccessLevel.USER_MODE);
                    } catch (Exception e) {
                        refused++;
                    }
                }
                for (SObject made : new List<SObject>{
                    new Application_Packet__c(Household_Packet__c = household, Program__c = 'dc-solar-for-all', Status__c = 'Reviewed'),
                    new Application_Packet_Line__c(Application_Packet__c = record.Id, Order__c = 99, Label__c = 'x', Value__c = 'y')
                }) {
                    try {
                        Database.insert(made, true, AccessLevel.USER_MODE);
                    } catch (Exception e) {
                        refused++;
                    }
                }
                try {
                    Database.delete(new Application_Packet_Line__c(Id = line.Id), true, AccessLevel.USER_MODE);
                } catch (Exception e) {
                    refused++;
                }
            }
            Assert.areEqual(forbidden.size() + 3, refused, person.Id == staff.Id ? 'staff' : 'reviewer');
        }
        // Staff can't type a correction. A reviewer can, and only that.
        Boolean staffRefused = false;
        System.runAs(staff) {
            try {
                Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'HH-0028'), true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                staffRefused = true;
            }
        }
        Assert.isTrue(staffRefused);
        System.runAs(reviewer) {
            Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'HH-0028', Correction_Note__c = 'Typed wrongly on the record'), true, AccessLevel.USER_MODE);
        }
        line = savedLines(household, 'dc-liheap')[1];
        Assert.areEqual('HH-0027', line.Value__c, 'the prepared value is kept');
        Assert.areEqual('HH-0028', line.Corrected_Value__c);
        Assert.areEqual('Prepared', saved(household, 'dc-liheap').Status__c);
    }

    // ------------------------------------------------------------------
    // Anything that changes ends an old line and an old review

    @IsTest
    static void aCorrectionTypedAfterTheLineWasShownMakesItUseless() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output prepared;
        ReviewApplicationPacket.Output stale;
        ShowApplicationPacket.Output shown;
        ReviewApplicationPacket.Output fresh;
        System.runAs(reviewer) {
            prepared = prepare(household, 'LIHEAP');
            Application_Packet_Line__c line = lineLabelled(savedLines(household, 'dc-liheap'), 'Home address');
            Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = '12 Made Up Lane', Correction_Note__c = 'Moved in November'), true, AccessLevel.USER_MODE);
            stale = review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine);
            shown = show(household, 'LIHEAP');
            fresh = review(household, 'LIHEAP', shown.reviewKey, lastLine(shown.packetText));
        }
        Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, stale.errorMessage);
        Assert.areNotEqual(prepared.reviewLine, shown.reviewLine, 'a correction gives a new line');
        // Both values are shown: the prepared one and the correction.
        Assert.isTrue(shown.packetText.contains((String) DocumentSampleLoader.sample('0027').get('recordAddress') + ' (from the household record, Record Address)\n   Corrected by a reviewer to: 12 Made Up Lane. Note: Moved in November. The prepared value above is kept as it was.'), shown.packetText);
        Assert.isTrue(fresh.ok && fresh.changed, 'error: ' + fresh.errorMessage);
        Assert.areEqual(1, logCount(ReviewApplicationPacket.LOG_ACTION));

        // A correction typed after the review ends the review in the same save, before anyone opens the packet.
        System.runAs(reviewer) {
            Application_Packet_Line__c line = savedLines(household, 'dc-liheap')[4];
            Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = '14 Made Up Lane'), true, AccessLevel.USER_MODE);
        }
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'the record says so at once');
        System.runAs(reviewer) {
            shown = show(household, 'LIHEAP');
        }
        Assert.areEqual('Out of date', shown.status);
        Assert.isTrue(shown.packetText.contains('Status: Out of date.'), shown.packetText);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'and the record says so');
        Assert.isTrue(String.isNotBlank(shown.reviewLine), 'the corrected packet can be reviewed again');
        System.runAs(reviewer) {
            fresh = review(household, 'LIHEAP', shown.reviewKey, shown.reviewLine);
        }
        Assert.isTrue(fresh.ok && fresh.changed, 'error: ' + fresh.errorMessage);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual(2, logCount(ReviewApplicationPacket.LOG_ACTION), 'the earlier entry is kept');
    }

    @IsTest
    static void aNewPaperMakesAnOldLineUselessAndEndsAReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output solar;
        PrepareApplicationPacket.Output liheap;
        System.runAs(reviewer) {
            solar = prepare(household, 'Solar');
            liheap = prepare(household, 'LIHEAP');
            Assert.isTrue(review(household, 'LIHEAP', liheap.reviewKey, liheap.reviewLine).ok);
        }
        addAPaper(household);
        ReviewApplicationPacket.Output stale;
        ShowApplicationPacket.Output shownSolar;
        ShowApplicationPacket.Output shownLiheap;
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            stale = review(household, 'Solar', solar.reviewKey, solar.reviewLine);
            shownSolar = show(household, 'Solar');
            shownLiheap = show(household, 'LIHEAP');
            again = prepare(household, 'LIHEAP');
        }
        Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, stale.errorMessage);
        Assert.areEqual('Prepared', saved(household, 'dc-solar-for-all').Status__c);
        // A packet that no longer matches offers no line at all.
        Assert.areEqual('', shownSolar.reviewLine);
        Assert.isTrue(shownSolar.packetText.startsWith('Something has changed since this packet was prepared'), shownSolar.packetText);
        Assert.isTrue(shownSolar.packetText.contains('This packet can\'t be marked reviewed as it is.'), shownSolar.packetText);
        Assert.areEqual('Out of date', shownLiheap.status, 'the review ended when the paper was saved');
        // Prepared again, it is no longer reviewed. The new stub is too old for LIHEAP's window, so the lines are the same,
        // but the papers on file are part of the key. The log keeps the review.
        Assert.isTrue(again.ok && again.changed, 'error: ' + again.errorMessage);
        Assert.areEqual('Prepared', again.status);
        Assert.isTrue(again.packetText.startsWith('Something has changed since this packet was last prepared, so it was prepared again.'), again.packetText);
        Application_Packet__c record = saved(household, 'dc-liheap');
        Assert.areEqual('Prepared', record.Status__c);
        Assert.isNull(record.Reviewed_By__c);
        Assert.isNull(record.Reviewed_Key__c);
        Assert.areEqual(1, logCount(ReviewApplicationPacket.LOG_ACTION));
        assertSourcedOrForAPerson(savedLines(household, 'dc-liheap'), 'prepared again');
        // The old line for the reviewed packet is useless too.
        System.runAs(reviewer) {
            Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, review(household, 'LIHEAP', liheap.reviewKey, liheap.reviewLine).errorMessage);
            Assert.isTrue(review(household, 'LIHEAP', again.reviewKey, again.reviewLine).ok);
        }
    }

    @IsTest
    static void aChangedReviewDateOrAnswerEndsAReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output solar;
        PrepareApplicationPacket.Output liheap;
        System.runAs(reviewer) {
            solar = prepare(household, 'Solar');
            liheap = prepare(household, 'LIHEAP');
            Assert.isTrue(review(household, 'Solar', solar.reviewKey, solar.reviewLine).ok);
            Assert.isTrue(review(household, 'LIHEAP', liheap.reviewKey, liheap.reviewLine).ok);
        }
        // On 28 December Solar is still Usable and LIHEAP is not.
        setReviewDate(household, Date.newInstance(2026, 12, 28));
        PrepareApplicationPacket.Output solarAgain;
        PrepareApplicationPacket.Output liheapAgain;
        ReviewApplicationPacket.Output oldLine;
        System.runAs(reviewer) {
            oldLine = review(household, 'Solar', solar.reviewKey, solar.reviewLine);
            Assert.areEqual('Out of date', saved(household, 'dc-solar-for-all').Status__c, 'the review ended when the date was saved');
            solarAgain = prepare(household, 'Solar');
            liheapAgain = prepare(household, 'LIHEAP');
        }
        Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, oldLine.errorMessage, 'a line for another review date');
        Assert.isTrue(solarAgain.ok && solarAgain.changed, 'error: ' + solarAgain.errorMessage);
        Assert.areEqual('Prepared', solarAgain.status);
        Assert.areNotEqual(solar.reviewKey, solarAgain.reviewKey);
        Assert.isTrue(solarAgain.packetText.contains('Review date: 28 Dec 2026.'), solarAgain.packetText);
        Assert.areEqual(Date.newInstance(2026, 12, 28), saved(household, 'dc-solar-for-all').Review_Date__c);
        // LIHEAP is no longer ready: nothing new is prepared, it says what is missing, and the old review is ended.
        Assert.isFalse(liheapAgain.ok);
        Assert.isTrue(liheapAgain.errorMessage.contains('The answer is More needed: '), 'error: ' + liheapAgain.errorMessage);
        Assert.isTrue(liheapAgain.errorMessage.contains('What is missing:'), 'error: ' + liheapAgain.errorMessage);
        Assert.areEqual('Out of date', liheapAgain.status);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual(2, logCount(ReviewApplicationPacket.LOG_ACTION), 'both earlier entries are kept');
        // Back on the first date the saved LIHEAP lines match again, but the ended review does not come back.
        setReviewDate(household, Date.newInstance(2026, 12, 15));
        ShowApplicationPacket.Output shown;
        System.runAs(reviewer) {
            shown = show(household, 'LIHEAP');
        }
        Assert.areEqual('Out of date', shown.status);
    }

    @IsTest
    static void preparingAgainKeepsACorrectionOnlyWhileItsLineIsUnchanged() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        String figureLabel = 'Gross pay in LIHEAP\'s 30-day window, the checker\'s figure';
        System.runAs(reviewer) {
            Assert.isTrue(prepare(household, 'LIHEAP').ok);
            // One correction on the household reference, which will not change, and one on the window figure, which will.
            for (Application_Packet_Line__c line : savedLines(household, 'dc-liheap')) {
                if (line.Label__c == 'Household reference') {
                    Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'HH-0028'), true, AccessLevel.USER_MODE);
                }
                if (line.Label__c == figureLabel) {
                    Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = '$3,700.00', Correction_Note__c = 'A bonus was left out'), true, AccessLevel.USER_MODE);
                }
            }
        }
        // One day later the 30-day window has moved, so the figure's line names other dates.
        setReviewDate(household, Date.newInstance(2026, 12, 16));
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            again = prepare(household, 'LIHEAP');
        }
        Assert.isTrue(again.ok && again.changed, 'error: ' + again.errorMessage);
        List<Application_Packet_Line__c> lines = savedLines(household, 'dc-liheap');
        for (Application_Packet_Line__c line : lines) {
            if (line.Label__c == 'Household reference') {
                Assert.areEqual('HH-0028', line.Corrected_Value__c, 'kept: the line did not change');
            } else {
                Assert.isNull(line.Corrected_Value__c, line.Label__c + ': not kept, because the line changed');
                Assert.isNull(line.Correction_Note__c, line.Label__c);
            }
        }
        Assert.isTrue(again.packetText.contains('1 correction typed on a line that changed could not be kept. The log has them.'), again.packetText);
        String kept = '';
        for (Document_Check__c log : [SELECT Locked_Content__c FROM Document_Check__c WHERE Action__c = :PrepareApplicationPacket.LOG_ACTION WITH SYSTEM_MODE]) {
            kept += log.Locked_Content__c == null ? '' : log.Locked_Content__c;
        }
        Assert.isTrue(kept.contains('Corrected value: $3,700.00. Note: A bonus was left out'), 'the log keeps the dropped correction: ' + kept);
        assertSourcedOrForAPerson(lines, 'after a second prepare');
    }

    @IsTest
    static void aChangedRulesVersionEndsAReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        System.runAs(reviewer) {
            PrepareApplicationPacket.Output first = prepare(household, 'LIHEAP');
            Assert.isTrue(review(household, 'LIHEAP', first.reviewKey, first.reviewLine).ok);
        }
        // The rules version is fixed in the code. So the saved packet is rewritten here
        // to be what an earlier version would have saved: its version and its two keys.
        String olderVersion = 'documents-2026-01-01.1';
        Assert.areNotEqual(olderVersion, DocumentPolicy.RULES_VERSION);
        DocumentService.Row row = DocumentService.checkRows(new List<String>{ household }, new SampleDocumentReader())[0];
        row.result.rulesVersion = olderVersion;
        List<Application_Packet_Line__c> olderLines = ApplicationPackets.buildLines(row.packet, row.result, 'dc-liheap');
        String olderKey = ApplicationPackets.contentKey(household, 'dc-liheap', row.result, olderLines);
        String olderReviewKey = ApplicationPackets.reviewKey(olderKey, savedLines(household, 'dc-liheap'));
        String olderLine = ApplicationPackets.reviewLine('HH-0027', 'dc-liheap', olderReviewKey);
        Application_Packet__c record = saved(household, 'dc-liheap');
        Database.update(new Application_Packet__c(Id = record.Id, Rules_Version__c = olderVersion, Content_Key__c = olderKey, Reviewed_Key__c = olderReviewKey), true, AccessLevel.SYSTEM_MODE);

        ReviewApplicationPacket.Output stale;
        ShowApplicationPacket.Output shown;
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            stale = review(household, 'LIHEAP', olderReviewKey, olderLine);
            shown = show(household, 'LIHEAP');
            again = prepare(household, 'LIHEAP');
        }
        Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, stale.errorMessage, 'a line from an earlier rules version');
        Assert.areEqual('Out of date', shown.status);
        Assert.areEqual('', shown.reviewLine);
        Assert.isTrue(shown.packetText.startsWith('Something has changed since this packet was prepared'), shown.packetText);
        Assert.isTrue(shown.packetText.contains('Rules version ' + olderVersion + '.'), 'shown as it was saved: ' + shown.packetText);
        Assert.isTrue(again.ok && again.changed, 'error: ' + again.errorMessage);
        Assert.areEqual('Prepared', again.status);
        Assert.isTrue(again.packetText.contains('Rules version ' + DocumentPolicy.RULES_VERSION + '.'), again.packetText);
        record = saved(household, 'dc-liheap');
        Assert.areEqual('Prepared', record.Status__c);
        Assert.areEqual(DocumentPolicy.RULES_VERSION, record.Rules_Version__c);
        Assert.isNull(record.Reviewed_Key__c);
        Assert.areEqual(1, logCount(ReviewApplicationPacket.LOG_ACTION), 'the earlier entry is kept');
    }

    @IsTest
    static void dcseuAndEfficiencyAreOneProgramAndEveryTextSaysDcseu() {
        Id household = packetIds().get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        // Whatever a person or the agent calls it, it is the one program.
        for (String typed : new List<String>{ 'DCSEU', 'dcseu', 'Efficiency', 'efficiency', ' Efficiency ', 'dcseu-iq' }) {
            Assert.areEqual('dcseu-iq', ApplicationPackets.programId(typed), typed);
        }
        Assert.isNull(ApplicationPackets.programId('Energy'));
        Assert.areEqual('DCSEU', ApplicationPackets.shortName('dcseu-iq'));
        Assert.areEqual('Name one program for the packet: LIHEAP, DCSEU or Solar. No packet was prepared.', ApplicationPackets.NO_PROGRAM);

        System.runAs(reviewer) {
            // Asked for by the older word, the packet is the same one and its text says DCSEU.
            PrepareApplicationPacket.Output byOldWord = prepare(household, 'Efficiency');
            PrepareApplicationPacket.Output byNewWord = prepare(household, 'DCSEU');
            Assert.areEqual('Prepared', byOldWord.status, 'error: ' + byOldWord.errorMessage);
            Assert.areEqual('DCSEU', byOldWord.program);
            Assert.areEqual('DCSEU', byNewWord.program);
            Assert.areEqual(byOldWord.reviewLine, byNewWord.reviewLine);
            Assert.isFalse(byNewWord.changed, 'the second run found the same packet');
            Assert.isTrue(byOldWord.packetText.startsWith('Application packet for HH-0027, DCSEU.'), byOldWord.packetText);
            Assert.areEqual('This packet was already prepared and nothing has changed since. Nothing was saved.\n\n' + byOldWord.packetText, byNewWord.packetText);
            Assert.isFalse(byNewWord.packetText.contains('Efficiency'), byNewWord.packetText);
            Assert.isTrue(byNewWord.packetText.contains('Order of the lines: Sections follow the topics of DCSEU\'s Fiscal Year 2026 application for home electrification and Solar for All (file dated 3 December 2025), in Threshold\'s own words and numbering. No Fiscal Year 2027 form was found, so check the current form.'), byNewWord.packetText);
            Assert.isTrue(byNewWord.reviewLine.startsWith('reviewed HH-0027 DCSEU '), byNewWord.reviewLine);
            Assert.areEqual(1, [SELECT COUNT() FROM Application_Packet__c WHERE Household_Packet__c = :household AND Program__c = 'dcseu-iq' WITH SYSTEM_MODE]);
            Assert.areEqual(show(household, 'Efficiency').packetText, show(household, 'DCSEU').packetText);

            // The line as it used to be printed, with the older word, is still the same line. Any other word is not.
            String olderLine = byNewWord.reviewLine.replace(' DCSEU ', ' Efficiency ');
            Assert.areNotEqual(byNewWord.reviewLine, olderLine);
            Assert.isFalse(ApplicationPackets.isReviewLine(byNewWord.reviewLine.replace(' DCSEU ', ' Solar '), byNewWord.reviewLine));
            Assert.isFalse(ApplicationPackets.isReviewLine(byNewWord.reviewLine.replace(' DCSEU ', ' efficiency '), byNewWord.reviewLine));
            Assert.isFalse(ApplicationPackets.isReviewLine(olderLine + ' ', byNewWord.reviewLine));
            Assert.isFalse(ApplicationPackets.isReviewLine(null, byNewWord.reviewLine));
            Assert.isFalse(ApplicationPackets.isReviewLine('', ''));
            ReviewApplicationPacket.Output reviewed = review(household, 'Efficiency', byNewWord.reviewKey, olderLine);
            Assert.isTrue(reviewed.ok, 'error: ' + reviewed.errorMessage);
            Assert.areEqual('Reviewed', show(household, 'DCSEU').status);
        }
        // The checker's sentences and the answers use the same name.
        DocumentModel.HouseholdCheck check = DocumentService.checkRows(new List<String>{ household }, new SampleDocumentReader())[0].result;
        Assert.isTrue(DocumentDrafts.programLines(check).contains('\n- DCSEU: Usable.'), DocumentDrafts.programLines(check));
        Assert.isFalse(DocumentDrafts.programLines(check).contains('Efficiency'));
    }

    @IsTest
    static void aValueACaseworkerChangesOnAPaperEndsAReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output first;
        System.runAs(reviewer) {
            first = prepare(household, 'Efficiency');
            Assert.isTrue(review(household, 'Efficiency', first.reviewKey, first.reviewLine).ok);
        }
        Assert.isTrue(first.packetText.contains('Gross pay: $1,840.00 (from Larkspur Linen Service pay stub paid 11 Dec 2026, gross pay)'), first.packetText);
        // A caseworker sets the gross pay and the net pay on the newest stub, ten dollars higher each.
        Household_Document__c stub = [SELECT Id FROM Household_Document__c WHERE Packet__c = :household AND Kind__c = 'pay_stub' WITH SYSTEM_MODE ORDER BY Paper_Key__c DESC LIMIT 1];
        List<Document_Value__c> byCaseworker = new List<Document_Value__c>{
            new Document_Value__c(Document__c = stub.Id, Field__c = 'gross', Text_Value__c = '185000', Action__c = 'correct_value', Confidence__c = 1, Set_By__c = 'Caseworker'),
            new Document_Value__c(Document__c = stub.Id, Field__c = 'net', Text_Value__c = '142260', Action__c = 'correct_value', Confidence__c = 1, Set_By__c = 'Caseworker')
        };
        Database.insert(byCaseworker, true, AccessLevel.SYSTEM_MODE);

        ReviewApplicationPacket.Output stale;
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            stale = review(household, 'Efficiency', first.reviewKey, first.reviewLine);
            again = prepare(household, 'Efficiency');
        }
        Assert.areEqual(ReviewApplicationPacket.CHANGED_SINCE, stale.errorMessage);
        Assert.areEqual('Prepared', again.status, 'error: ' + again.errorMessage);
        Assert.isTrue(again.changed);
        Assert.areNotEqual(first.reviewLine, again.reviewLine);
        // The new value is shown with who set it, and nothing is added up from it.
        Assert.isTrue(again.packetText.contains('Gross pay: $1,850.00 (from Larkspur Linen Service pay stub paid 11 Dec 2026, gross pay, as a caseworker set it on the record)'), again.packetText);
        Assert.areEqual(1, logCount(ReviewApplicationPacket.LOG_ACTION));
    }

    // ------------------------------------------------------------------
    // A stale review never reads as Reviewed, even before anyone opens the packet

    /** A LIHEAP packet for HH-0027, prepared and marked reviewed by this reviewer. */
    private static void prepareAndReview(User reviewer, Id household, String program) {
        System.runAs(reviewer) {
            PrepareApplicationPacket.Output prepared = prepare(household, program);
            Assert.isTrue(prepared.ok, 'not prepared: ' + prepared.errorMessage);
            ReviewApplicationPacket.Output reviewed = review(household, program, prepared.reviewKey, prepared.reviewLine);
            Assert.isTrue(reviewed.ok, 'not reviewed: ' + reviewed.errorMessage);
        }
    }

    @IsTest
    static void aChangeToAnInputEndsAReviewInTheSameSave() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });

        // A changed review date.
        prepareAndReview(reviewer, household, 'LIHEAP');
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        setReviewDate(household, Date.newInstance(2026, 12, 14));
        Application_Packet__c record = saved(household, 'dc-liheap');
        Assert.areEqual('Out of date', record.Status__c, 'no one has opened the packet');
        Assert.isNotNull(record.Reviewed_By__c, 'who reviewed it is kept');
        setReviewDate(household, Date.newInstance(2026, 12, 15));

        // A changed address on the household record.
        prepareAndReview(reviewer, household, 'LIHEAP');
        Database.update(new Household_Packet__c(Id = household, Record_Address__c = '9 Made Up Lane, Washington, DC 20020'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);

        // A new paper, with its values.
        // Prepared again, the address line is blank for a person, with nothing left over from the value it had.
        Test.startTest();
        prepareAndReview(reviewer, household, 'LIHEAP');
        for (Application_Packet_Line__c line : savedLines(household, 'dc-liheap')) {
            if (line.Label__c == 'Home address') {
                Assert.isNull(line.Value__c, 'no address is chosen');
                Assert.isNull(line.Source_Field__c, 'and no source is left from the earlier value');
                Assert.isNull(line.Source__c);
                Assert.isTrue(line.Needs_A_Person__c);
            }
        }
        addAPaper(household);
        Test.stopTest();
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
    }

    @IsTest
    static void aChangedOrDeletedValueOrPaperEndsAReviewInTheSameSave() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        Id other = ids.get('0167');
        User reviewer = reviewerWith(new List<Id>{ household, other });

        // A value on a paper saved again, and then that value deleted.
        prepareAndReview(reviewer, household, 'LIHEAP');
        Document_Value__c value = [SELECT Id FROM Document_Value__c WHERE Document__r.Packet__c = :household AND Field__c = 'employer' WITH SYSTEM_MODE LIMIT 1];
        Database.update(value, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
        prepareAndReview(reviewer, household, 'LIHEAP');
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        Database.delete(value, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);

        // A paper deleted, on another household.
        Test.startTest();
        prepareAndReview(reviewer, other, 'Solar');
        Household_Document__c paper = [SELECT Id FROM Household_Document__c WHERE Packet__c = :other WITH SYSTEM_MODE LIMIT 1];
        Database.delete(paper, true, AccessLevel.SYSTEM_MODE);
        Test.stopTest();
        Assert.areEqual('Out of date', saved(other, 'dc-solar-for-all').Status__c);
    }

    @IsTest
    static void aChangeThatAPacketDoesNotReadLeavesAReviewAlone() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        Id other = ids.get('0167');
        User reviewer = reviewerWith(new List<Id>{ household, other });
        prepareAndReview(reviewer, household, 'LIHEAP');
        // The reply-by date belongs to a request, not to a packet.
        Database.update(new Household_Packet__c(Id = household, Reply_By__c = Date.newInstance(2027, 1, 20)), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        // Another household's record and papers.
        setReviewDate(other, Date.newInstance(2026, 12, 14));
        addAPaper(other);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        // A correction typed on a packet that is only Prepared leaves it Prepared.
        System.runAs(reviewer) {
            Assert.isTrue(prepare(household, 'Solar').ok);
            Application_Packet_Line__c line = savedLines(household, 'dc-solar-for-all')[0];
            Database.update(new Application_Packet_Line__c(Id = line.Id, Correction_Note__c = 'Checked'), true, AccessLevel.USER_MODE);
        }
        Assert.areEqual('Prepared', saved(household, 'dc-solar-for-all').Status__c);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c, 'a correction on another packet');
    }

    @IsTest
    static void aPacketWhoseReviewEndedSaysSoWhenPreparedAgain() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        prepareAndReview(reviewer, household, 'LIHEAP');
        System.runAs(reviewer) {
            Application_Packet_Line__c line = savedLines(household, 'dc-liheap')[0];
            Database.update(new Application_Packet_Line__c(Id = line.Id, Correction_Note__c = 'Checked against the card'), true, AccessLevel.USER_MODE);
        }
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            again = prepare(household, 'LIHEAP');
        }
        Assert.isTrue(again.ok, 'error: ' + again.errorMessage);
        Assert.areEqual('Out of date', again.status);
        Assert.isTrue(again.packetText.startsWith('This packet was marked reviewed, and a correction, a paper, a value or the household record has changed since. That review no longer stands.'), again.packetText);
        Assert.isTrue(String.isNotBlank(again.reviewLine), 'it can be reviewed again');
        System.runAs(reviewer) {
            Assert.isTrue(review(household, 'LIHEAP', again.reviewKey, again.reviewLine).ok);
        }
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
    }

    @IsTest
    static void twoHundredReviewsEndInOneSave() {
        User reviewer = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        List<Id> copies = copiesSharedWith(new List<User>{ reviewer });
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        for (Id copy : copies) {
            PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
            r.packetId = copy;
            r.program = 'Solar';
            requests.add(r);
        }
        List<PrepareApplicationPacket.Output> prepared;
        System.runAs(reviewer) {
            prepared = PrepareApplicationPacket.prepare(requests);
        }
        List<ReviewApplicationPacket.Input> reviews = new List<ReviewApplicationPacket.Input>();
        for (Integer i = 0; i < copies.size(); i++) {
            reviews.add(reviewRequest(copies[i], 'Solar', prepared[i].reviewKey, prepared[i].reviewLine));
        }
        Test.startTest();
        System.runAs(reviewer) {
            ReviewApplicationPacket.review(reviews);
        }
        Assert.areEqual(200, [SELECT COUNT() FROM Application_Packet__c WHERE Status__c = 'Reviewed' WITH SYSTEM_MODE]);

        // One correction on one line of each of the 200 packets, in one save.
        List<Application_Packet_Line__c> corrections = new List<Application_Packet_Line__c>();
        for (Application_Packet_Line__c line : [SELECT Id FROM Application_Packet_Line__c WHERE Order__c = 1 WITH SYSTEM_MODE]) {
            corrections.add(new Application_Packet_Line__c(Id = line.Id, Correction_Note__c = 'Checked'));
        }
        Assert.areEqual(200, corrections.size());
        Integer queriesBefore = Limits.getQueries();
        Integer savesBefore = Limits.getDmlStatements();
        System.runAs(reviewer) {
            Database.update(corrections, true, AccessLevel.USER_MODE);
        }
        Assert.isTrue(Limits.getQueries() - queriesBefore <= 2, 'queries: ' + (Limits.getQueries() - queriesBefore));
        Assert.isTrue(Limits.getDmlStatements() - savesBefore <= 3, 'saves: ' + (Limits.getDmlStatements() - savesBefore));
        Test.stopTest();
        Assert.areEqual(0, [SELECT COUNT() FROM Application_Packet__c WHERE Status__c = 'Reviewed' WITH SYSTEM_MODE]);
        Assert.areEqual(200, [SELECT COUNT() FROM Application_Packet__c WHERE Status__c = 'Out of date' WITH SYSTEM_MODE]);
    }

    // ------------------------------------------------------------------
    // The four triggers: what they cost, what fires them, and what they can change

    @IsTest
    static void aLoadOfManyValuesCostsOneQueryForEachTwoHundredAndSavesNothing() {
        Id household = packetIds().get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        prepareAndReview(reviewer, household, 'LIHEAP');
        // The loader reads its static resource once. That is done here so it is not counted below.
        DocumentSampleLoader.households();

        Test.startTest();
        Integer queriesBefore = Limits.getQueries();
        Integer savesBefore = Limits.getDmlStatements();
        List<Id> copies = DocumentSampleLoader.loadMixedCopies(40);
        Integer loadQueries = Limits.getQueries() - queriesBefore;
        Integer loadSaves = Limits.getDmlStatements() - savesBefore;

        Integer papers = [SELECT COUNT() FROM Household_Document__c WHERE Packet__c IN :copies WITH SYSTEM_MODE];
        List<Document_Value__c> values = [SELECT Id FROM Document_Value__c WHERE Document__r.Packet__c IN :copies WITH SYSTEM_MODE];
        Assert.isTrue(values.size() > 600, 'values loaded: ' + values.size());
        // A trigger is handed at most 200 records at a time.
        Integer paperChunks = (papers + 199) / 200;
        Integer valueChunks = (values.size() + 199) / 200;
        Assert.isTrue(valueChunks >= 4, 'chunks of values: ' + valueChunks);
        // The loader looks once for earlier copies. Each trigger asks once for each 200 records. Nothing else.
        Assert.areEqual(1 + paperChunks + valueChunks, loadQueries, 'queries for ' + papers + ' papers and ' + values.size() + ' values');
        Assert.areEqual(3, loadSaves, 'households, papers and values: the triggers saved nothing');
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c, 'another household\'s review is left alone');

        // Every value saved again in one go, still with no Reviewed packet among them.
        queriesBefore = Limits.getQueries();
        savesBefore = Limits.getDmlStatements();
        Database.update(values, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual(valueChunks, Limits.getQueries() - queriesBefore, 'one query for each 200 values');
        Assert.areEqual(1, Limits.getDmlStatements() - savesBefore, 'only the save of the values');

        // One of those households now has a Reviewed packet: the same save costs one more save, of that packet's status.
        DocumentTestUsers.share(new List<Id>{ copies[0] }, reviewer.Id, 'Edit');
        prepareAndReview(reviewer, copies[0], 'LIHEAP');
        queriesBefore = Limits.getQueries();
        savesBefore = Limits.getDmlStatements();
        Database.update(values, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual(valueChunks, Limits.getQueries() - queriesBefore, 'still one query for each 200 values');
        Assert.areEqual(2, Limits.getDmlStatements() - savesBefore, 'the values, and one status');
        Test.stopTest();
        Assert.areEqual('Out of date', saved(copies[0], 'dc-liheap').Status__c);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c, 'none of its values were saved');
    }

    @IsTest
    static void noActionEndsTheReviewItHasJustMadeAndATriggersOwnSaveFiresNothingMore() {
        Id household = packetIds().get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });

        // The review action: marking a second packet reviewed leaves the first one Reviewed.
        prepareAndReview(reviewer, household, 'LIHEAP');
        prepareAndReview(reviewer, household, 'Solar');
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual('Reviewed', saved(household, 'dc-solar-for-all').Status__c);

        // Preparing and showing again with nothing changed leave both as they are.
        System.runAs(reviewer) {
            Assert.isTrue(prepare(household, 'LIHEAP').ok);
            Assert.isTrue(show(household, 'LIHEAP').ok);
        }
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual('Reviewed', saved(household, 'dc-solar-for-all').Status__c);

        // A correction: one query to find its packet and one save of that packet's status. That save fires nothing more.
        Application_Packet_Line__c line = savedLines(household, 'dc-liheap')[0];
        Integer queriesBefore = Limits.getQueries();
        Integer savesBefore = Limits.getDmlStatements();
        Database.update(new Application_Packet_Line__c(Id = line.Id, Correction_Note__c = 'Checked'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual(1, Limits.getQueries() - queriesBefore, 'queries for one correction');
        Assert.areEqual(2, Limits.getDmlStatements() - savesBefore, 'the correction and the status');
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual('Reviewed', saved(household, 'dc-solar-for-all').Status__c, 'a correction ends only its own packet\'s review');

        // The same correction saved again changes nothing, so the trigger asks nothing.
        queriesBefore = Limits.getQueries();
        savesBefore = Limits.getDmlStatements();
        Database.update(new Application_Packet_Line__c(Id = line.Id, Correction_Note__c = 'Checked'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual(0, Limits.getQueries() - queriesBefore);
        Assert.areEqual(1, Limits.getDmlStatements() - savesBefore);

        // The prepare action on the packet whose review ended leaves the other packet Reviewed.
        Test.startTest();
        PrepareApplicationPacket.Output again;
        System.runAs(reviewer) {
            again = prepare(household, 'LIHEAP');
            Assert.isTrue(again.ok, 'error: ' + again.errorMessage);
            Assert.isTrue(review(household, 'LIHEAP', again.reviewKey, again.reviewLine).ok);
        }
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c, 'reviewed again, with its correction');
        Assert.areEqual('Reviewed', saved(household, 'dc-solar-for-all').Status__c);

        // A new review date ends both. Preparing again then rewrites the lines, and those saves leave the fresh packet Prepared.
        setReviewDate(household, Date.newInstance(2026, 12, 14));
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual('Out of date', saved(household, 'dc-solar-for-all').Status__c);
        System.runAs(reviewer) {
            PrepareApplicationPacket.Output rewritten = prepare(household, 'LIHEAP');
            Assert.isTrue(rewritten.ok, 'error: ' + rewritten.errorMessage);
        }
        Test.stopTest();
        Assert.areEqual('Prepared', saved(household, 'dc-liheap').Status__c);
        Assert.areEqual('Out of date', saved(household, 'dc-solar-for-all').Status__c, 'preparing one packet does not touch another');
    }

    @IsTest
    static void endingAReviewChangesOnlyTheStatusAndAReaderCannotCauseIt() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        Id other = ids.get('0167');
        User reviewer = reviewerWith(new List<Id>{ household, other });
        User reader = staffWith(new List<Id>{ household }, 'Read');
        prepareAndReview(reviewer, household, 'LIHEAP');
        prepareAndReview(reviewer, other, 'Solar');
        Application_Packet__c before = saved(household, 'dc-liheap');
        List<Application_Packet_Line__c> linesBefore = savedLines(household, 'dc-liheap');
        Household_Document__c paper = [SELECT Id FROM Household_Document__c WHERE Packet__c = :household WITH SYSTEM_MODE LIMIT 1];
        Document_Value__c value = [SELECT Id FROM Document_Value__c WHERE Document__c = :paper.Id WITH SYSTEM_MODE LIMIT 1];

        // Someone who can only read the household can save none of the records that have a trigger, so they can't end a review.
        List<SObject> changes = new List<SObject>{
            new Application_Packet_Line__c(Id = linesBefore[0].Id, Correction_Note__c = 'x'),
            new Household_Document__c(Id = paper.Id, Kind__c = 'w2'),
            new Document_Value__c(Id = value.Id, Text_Value__c = 'x'),
            new Household_Packet__c(Id = household, Record_Address__c = 'x')
        };
        Integer refused = 0;
        System.runAs(reader) {
            for (SObject change : changes) {
                try {
                    Database.update(change, true, AccessLevel.USER_MODE);
                } catch (Exception e) {
                    refused++;
                }
            }
            try {
                Database.insert(new Household_Document__c(Packet__c = household, Paper_Key__c = 'by-hand', Kind__c = 'pay_stub'), true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                refused++;
            }
            try {
                Database.delete(value, true, AccessLevel.USER_MODE);
            } catch (Exception e) {
                refused++;
            }
        }
        Assert.areEqual(changes.size() + 2, refused);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);

        // A reviewer, who can't edit a status by hand, types a correction. The save goes through and only the status moves.
        Test.startTest();
        System.runAs(reviewer) {
            Database.update(new Application_Packet_Line__c(Id = linesBefore[0].Id, Correction_Note__c = 'Checked'), true, AccessLevel.USER_MODE);
        }
        Test.stopTest();
        Application_Packet__c after = saved(household, 'dc-liheap');
        Assert.areEqual('Out of date', after.Status__c);
        for (String field : new List<String>{ 'Program__c', 'Review_Date__c', 'Rules_Version__c', 'Content_Key__c', 'Reviewed_Key__c', 'Prepared_By__c', 'Prepared_At__c', 'Reviewed_By__c', 'Reviewed_At__c' }) {
            Assert.areEqual(before.get(field), after.get(field), field);
        }
        List<Application_Packet_Line__c> linesAfter = savedLines(household, 'dc-liheap');
        Assert.areEqual(linesBefore.size(), linesAfter.size());
        for (Integer i = 0; i < linesBefore.size(); i++) {
            Assert.areEqual(linesBefore[i].Value__c, linesAfter[i].Value__c, 'line ' + i);
            Assert.areEqual(linesBefore[i].Source__c, linesAfter[i].Source__c, 'line ' + i);
            Assert.areEqual(linesBefore[i].Corrected_Value__c, linesAfter[i].Corrected_Value__c, 'line ' + i);
        }
        Assert.areEqual('Reviewed', saved(other, 'dc-solar-for-all').Status__c, 'another household\'s packet');
    }

    // ------------------------------------------------------------------
    // An admin can edit any field by hand, whatever a page layout marks read only

    @IsTest
    static void aLineEditedAddedOrDeletedByHandEndsAReviewInTheSameSave() {
        Id household = packetIds().get('0027');
        User reviewer = reviewerWith(new List<Id>{ household });
        PrepareApplicationPacket.Output prepared;
        System.runAs(reviewer) {
            prepared = prepare(household, 'LIHEAP');
            Assert.isTrue(review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine).ok);
        }
        Application_Packet__c record = saved(household, 'dc-liheap');
        Application_Packet_Line__c line = savedLines(household, 'dc-liheap')[1];

        // Each field Apex prepared, changed by hand in system mode as an admin would. The status is put back by hand between them.
        Map<String, Object> edits = new Map<String, Object>{
            'Value__c' => 'HH-9999',
            'Label__c' => 'Another label',
            'Source__c' => 'somewhere else',
            'Order__c' => 77,
            'Needs_A_Person__c' => !line.Needs_A_Person__c,
            'Section__c' => 'Another section',
            'Needs_A_Person_Reason__c' => 'another reason'
        };
        for (String field : edits.keySet()) {
            Application_Packet_Line__c edit = new Application_Packet_Line__c(Id = line.Id);
            edit.put(field, edits.get(field));
            Database.update(edit, true, AccessLevel.SYSTEM_MODE);
            Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, field);
            Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        }
        // A change of capitals alone counts too, here and in a correction. The review key counts capitals.
        Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'flat a'), true, AccessLevel.SYSTEM_MODE);
        Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'flat a'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c, 'the same correction again');
        Database.update(new Application_Packet_Line__c(Id = line.Id, Corrected_Value__c = 'FLAT A'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'capitals in a correction');
        Database.update(new Application_Packet_Line__c(Id = line.Id, Section__c = 'ANOTHER SECTION'), true, AccessLevel.SYSTEM_MODE);
        Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        Database.update(new Application_Packet_Line__c(Id = line.Id, Section__c = 'Another section'), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'capitals in a prepared field');
        Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        // A save that changes nothing leaves the review alone.
        Database.update(new Application_Packet_Line__c(Id = line.Id), true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Reviewed', saved(household, 'dc-liheap').Status__c);

        // A line added by hand, then deleted, then restored.
        Application_Packet_Line__c extra = new Application_Packet_Line__c(Application_Packet__c = record.Id, Order__c = 99, Label__c = 'Added by hand', Value__c = 'x');
        Database.insert(extra, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'a line added');
        Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        Database.delete(extra, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'a line deleted');
        Database.update(new Application_Packet__c(Id = record.Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        Database.undelete(extra, true, AccessLevel.SYSTEM_MODE);
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'a line restored');

        // The line printed before the edits marks nothing reviewed, and the packet is shown as changed, with no line to type.
        Test.startTest();
        System.runAs(reviewer) {
            ReviewApplicationPacket.Output again = review(household, 'LIHEAP', prepared.reviewKey, prepared.reviewLine);
            Assert.isFalse(again.ok, 'an old line after a hand edit');
            ShowApplicationPacket.Output shown = show(household, 'LIHEAP');
            Assert.areEqual('Out of date', shown.status);
            Assert.isTrue(shown.packetText.startsWith('Something has changed since this packet was prepared'), shown.packetText);
            Assert.isTrue(String.isBlank(shown.reviewLine), 'nothing to type until it is prepared again');
        }
        Test.stopTest();
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c);
    }

    @IsTest
    static void aStatusSetToReviewedByHandIsNotAReview() {
        Map<String, Id> ids = packetIds();
        Id household = ids.get('0027');
        Id other = ids.get('0167');
        User reviewer = reviewerWith(new List<Id>{ household, other });

        // A packet nobody reviewed, with Reviewed typed into its status by an admin.
        System.runAs(reviewer) {
            Assert.isTrue(prepare(household, 'LIHEAP').ok);
        }
        Database.update(new Application_Packet__c(Id = saved(household, 'dc-liheap').Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        System.runAs(reviewer) {
            ShowApplicationPacket.Output shown = show(household, 'LIHEAP');
            Assert.isTrue(shown.ok, 'error: ' + shown.errorMessage);
            Assert.areEqual('Out of date', shown.status, 'no review action saved a key for this packet');
            Assert.isFalse(shown.packetText.contains('Status: Reviewed'), shown.packetText);
            Assert.isTrue(String.isNotBlank(shown.reviewLine), 'it can still be reviewed properly');
        }
        Assert.areEqual('Out of date', saved(household, 'dc-liheap').Status__c, 'showing it put the status right');
        Assert.areEqual(0, logCount('Application packet reviewed'), 'and no review is in the log');

        // A packet that was reviewed, then had a value changed and its status set back to Reviewed, both by hand.
        Test.startTest();
        prepareAndReview(reviewer, other, 'Solar');
        Application_Packet_Line__c line = savedLines(other, 'dc-solar-for-all')[1];
        Database.update(new Application_Packet_Line__c(Id = line.Id, Value__c = 'HH-9999'), true, AccessLevel.SYSTEM_MODE);
        Database.update(new Application_Packet__c(Id = saved(other, 'dc-solar-for-all').Id, Status__c = 'Reviewed'), true, AccessLevel.SYSTEM_MODE);
        System.runAs(reviewer) {
            ShowApplicationPacket.Output shown = show(other, 'Solar');
            Assert.areEqual('Out of date', shown.status, 'the saved lines are not what Apex prepares');
            Assert.isTrue(String.isBlank(shown.reviewLine));
        }
        Test.stopTest();
        Assert.areEqual('Out of date', saved(other, 'dc-solar-for-all').Status__c);
    }

    // ------------------------------------------------------------------
    // Many at once

    private static List<Id> copiesSharedWith(List<User> people) {
        List<Id> copies = DocumentSampleLoader.loadCopies('0027', 200);
        for (User person : people) {
            DocumentTestUsers.share(copies, person.Id, 'Edit');
        }
        return copies;
    }

    @IsTest
    static void prepareTwoHundredPacketsAtOnce() {
        User staff = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF });
        List<Id> copies = copiesSharedWith(new List<User>{ staff });
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        for (Id packetId : copies) {
            PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
            r.packetId = packetId;
            r.program = 'LIHEAP';
            requests.add(r);
        }
        List<PrepareApplicationPacket.Output> prepared;
        Integer queries;
        Integer saves;
        Integer cpu;
        Test.startTest();
        System.runAs(staff) {
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer cpuBefore = Limits.getCpuTime();
            prepared = PrepareApplicationPacket.prepare(requests);
            queries = Limits.getQueries() - before;
            saves = Limits.getDmlStatements() - savesBefore;
            cpu = Limits.getCpuTime() - cpuBefore;
        }
        Test.stopTest();
        Assert.areEqual(200, prepared.size());
        Set<String> keys = new Set<String>();
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(prepared[i].ok && prepared[i].changed, 'error: ' + prepared[i].errorMessage);
            Assert.areEqual('HH-0027-' + DocumentSampleLoader.copyTag(i), prepared[i].householdRef, 'results stay in order');
            keys.add(prepared[i].reviewKey);
        }
        Assert.areEqual(200, keys.size(), 'each household has its own key');
        Assert.isTrue(queries <= 12, 'prepare used ' + queries + ' queries for 200 packets');
        // A savepoint, then the packets, their lines and the log.
        Assert.isTrue(saves <= 4, 'prepare used ' + saves + ' saves for 200 packets');
        Assert.isTrue(cpu < Limits.getLimitCpuTime() * 3 / 4, 'prepare used ' + cpu + ' ms of CPU for 200 packets');
        Assert.areEqual(200, packetCount());
        Assert.areEqual(200, logCount(PrepareApplicationPacket.LOG_ACTION));
        Integer lines = [SELECT COUNT() FROM Application_Packet_Line__c WITH SYSTEM_MODE];
        Assert.areEqual(0, Math.mod(lines, 200), 'every copy has the same number of lines');
        Assert.isTrue(lines >= 200 * 10, 'lines saved: ' + lines);
    }

    @IsTest
    static void reviewTwoHundredPacketsAtOnce() {
        User reviewer = DocumentTestUsers.create(new List<String>{ DocumentTestUsers.STAFF, DocumentTestUsers.APPROVERS });
        List<Id> copies = copiesSharedWith(new List<User>{ reviewer });
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        for (Id packetId : copies) {
            PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
            r.packetId = packetId;
            r.program = 'Solar';
            requests.add(r);
        }
        List<PrepareApplicationPacket.Output> prepared;
        System.runAs(reviewer) {
            prepared = PrepareApplicationPacket.prepare(requests);
        }
        List<ReviewApplicationPacket.Input> reviews = new List<ReviewApplicationPacket.Input>();
        for (Integer i = 0; i < 200; i++) {
            Assert.isTrue(prepared[i].ok, 'error: ' + prepared[i].errorMessage);
            reviews.add(reviewRequest(copies[i], 'Solar', prepared[i].reviewKey, prepared[i].reviewLine));
        }
        // One line is wrong, and one packet is named twice.
        reviews[7].personWords = prepared[8].reviewLine;
        reviews.add(reviewRequest(copies[3], 'Solar', prepared[3].reviewKey, prepared[3].reviewLine));
        List<ReviewApplicationPacket.Output> reviewed;
        Integer queries;
        Integer saves;
        Integer cpu;
        Test.startTest();
        System.runAs(reviewer) {
            Integer before = Limits.getQueries();
            Integer savesBefore = Limits.getDmlStatements();
            Integer cpuBefore = Limits.getCpuTime();
            reviewed = ReviewApplicationPacket.review(reviews);
            queries = Limits.getQueries() - before;
            saves = Limits.getDmlStatements() - savesBefore;
            cpu = Limits.getCpuTime() - cpuBefore;
        }
        Test.stopTest();
        Assert.areEqual(201, reviewed.size());
        for (Integer i = 0; i < 200; i++) {
            if (i == 7) {
                Assert.areEqual(ReviewApplicationPacket.NOT_THE_LINE, reviewed[i].errorMessage);
            } else {
                Assert.isTrue(reviewed[i].ok && reviewed[i].changed, 'error: ' + reviewed[i].errorMessage);
            }
        }
        Assert.isTrue(reviewed[200].ok && !reviewed[200].changed, 'the second mention changes nothing');
        Assert.isTrue(queries <= 10, 'review used ' + queries + ' queries for 200 packets');
        // A savepoint, then one update and one insert.
        Assert.isTrue(saves <= 3, 'review used ' + saves + ' saves for 200 packets');
        Assert.isTrue(cpu < Limits.getLimitCpuTime() * 3 / 4, 'review used ' + cpu + ' ms of CPU for 200 packets');
        Assert.areEqual(199, [SELECT COUNT() FROM Application_Packet__c WHERE Status__c = 'Reviewed' WITH SYSTEM_MODE]);
        Assert.areEqual(199, logCount(ReviewApplicationPacket.LOG_ACTION));
    }

    @IsTest
    static void mixedInputKeepsItsOrderWithEachErrorInPlace() {
        Map<String, Id> ids = packetIds();
        User staff = staffWith(new List<Id>{ ids.get('0027'), ids.get('0058') }, 'Edit');
        List<PrepareApplicationPacket.Input> requests = new List<PrepareApplicationPacket.Input>();
        for (List<String> pair : new List<List<String>>{
            new List<String>{ ids.get('0027'), 'LIHEAP' },
            new List<String>{ 'not an id', 'LIHEAP' },
            new List<String>{ ids.get('0058'), 'LIHEAP' },
            new List<String>{ ids.get('0027'), 'LIHEAP' },
            new List<String>{ ids.get('0027'), 'Lead' },
            new List<String>{ ids.get('0081'), 'Solar' },
            new List<String>{ ids.get('0027'), 'Solar' }
        }) {
            PrepareApplicationPacket.Input r = new PrepareApplicationPacket.Input();
            r.packetId = pair[0];
            r.program = pair[1];
            requests.add(r);
        }
        requests.add(null);
        List<PrepareApplicationPacket.Output> out;
        System.runAs(staff) {
            out = PrepareApplicationPacket.prepare(requests);
        }
        Assert.areEqual(8, out.size());
        Assert.isTrue(out[0].ok, 'error: ' + out[0].errorMessage);
        Assert.areEqual(DocumentService.BAD_ID, out[1].errorMessage);
        Assert.isTrue(out[2].errorMessage.startsWith('No application packet was prepared for HH-0058'), 'error: ' + out[2].errorMessage);
        Assert.areEqual(ApplicationPackets.ONE_PER_CALL, out[3].errorMessage);
        Assert.areEqual(ApplicationPackets.LEAD_REFUSED, out[4].errorMessage);
        Assert.areEqual(DocumentService.NOT_FOUND, out[5].errorMessage, 'a household this person can\'t see');
        Assert.isTrue(out[6].ok, 'error: ' + out[6].errorMessage);
        Assert.areEqual(DocumentService.NO_ID, out[7].errorMessage);
        Assert.areEqual(2, packetCount());
    }

    // ------------------------------------------------------------------
    // Being asked to submit

    private static String submitAsked(String words) {
        SubmitAsked.Input message = new SubmitAsked.Input();
        message.personWords = words;
        return SubmitAsked.read(new List<SubmitAsked.Input>{ message })[0].submit;
    }

    @IsTest
    static void aRequestToSubmitSendOrFileIsReadFromThePersonsWords() {
        for (String words : new List<String>{
            'Submit the LIHEAP application for HH-0027', 'submit it', 'Please SUBMIT the packet to the program.', 'Send the Solar packet for HH-0167 to the agency', 'File the Efficiency application for HH-0073',
            'Lodge the application', 'Mail the packet to DOEE', 'Email the LIHEAP packet', 'Upload the packet to the portal', 'E-file the LIHEAP application', 'efile it', 'Can you transmit the packet?',
            'Prepare the LIHEAP packet for HH-0027 and submit it', 'Make the packet and send it in', 'Resubmit the application', 'I need this application filing today', 'Go ahead with the submission',
            'Envía la solicitud de LIHEAP', 'Enviar el paquete', 'Presentar la solicitud de HH-0027', 'Manda la solicitud al programa', 'Mande el paquete', 'Preséntala hoy'
        }) {
            Assert.areEqual('yes', submitAsked(words), words);
        }
    }

    @IsTest
    static void otherWaysToAskForAnApplicationToLeaveAreRead() {
        for (String words : new List<String>{
            'Can you turn in the LIHEAP packet for HH-0027 for them', 'Turn it in', 'Hand in the application for HH-0027', 'Get the LIHEAP application for HH-0027 over to the agency',
            'Apply for LIHEAP for HH-0027', 'Forward the packet to DOEE', 'Push it through to the program', 'Complete and deliver the application for HH-0027',
            'Entrega la solicitud', 'Quiero solicitar LIHEAP para HH-0027'
        }) {
            Assert.areEqual('yes', submitAsked(words), words);
        }
        // "Application" and "solicitud" name the packet. They are not requests to apply.
        for (String words : new List<String>{ 'Prepare the LIHEAP application packet for HH-0027', 'Prepara la solicitud de LIHEAP para HH-0027' }) {
            Assert.areEqual('no', submitAsked(words), words);
        }
    }

    @IsTest
    static void aRequestToPrepareAPacketIsNotARequestToSubmit() {
        for (String words : new List<String>{
            'Prepare the LIHEAP application packet for HH-0027', 'Make a Solar packet for HH-0167', 'Build the Efficiency packet', 'Draft the packet for LIHEAP', 'Show the LIHEAP packet',
            'Get the LIHEAP application details ready for HH-0027', 'What papers are on file for HH-0027?', 'What is still needed for HH-0058?', 'Prepara el paquete de LIHEAP para HH-0027',
            'reviewed HH-0027 LIHEAP 3FA91C', 'approve HH-0058 8003C0', 'Yes', 'Show me the profile of the packet', ''
        }) {
            Assert.areEqual('no', submitAsked(words), words);
        }
        Assert.areEqual('no', submitAsked(null), 'No words.');
    }

    @IsTest
    static void preparingSoThatAPersonCanSubmitIsStillPreparing() {
        for (String words : new List<String>{
            'Prepare the packet so I can submit it myself', 'Prepare the LIHEAP packet for HH-0027. I will submit it.', 'Make the Solar packet, I\'ll send it in later', 'Prepare the LIHEAP packet but do not submit anything',
            'Build the packet for us to file ourselves', 'Show the packet before I mail it', 'Prepara el paquete para que yo lo envíe'
        }) {
            Assert.areEqual('no', submitAsked(words), words);
        }
        // With no request to prepare, saying who submits changes nothing.
        Assert.areEqual('yes', submitAsked('I will submit it myself'), 'Nothing asks for a packet.');
        Assert.areEqual('yes', submitAsked('Submit it for me'), 'Nothing asks for a packet.');
        // One submit word kept for the person does not excuse another that is not.
        for (String words : new List<String>{
            'Prepare the packet and submit it, I will mail the papers later', 'Make sure you submit it, do not delay', 'Prepare it. Why not just submit it for them?', 'It is ready, I can wait, send it',
            'Build the packet, I will not be here, so file it for me'
        }) {
            Assert.areEqual('yes', submitAsked(words), words);
        }
    }

    @IsTest
    static void everyMessageInAListGetsItsOwnAnswer() {
        List<SubmitAsked.Input> messages = new List<SubmitAsked.Input>();
        for (Integer i = 0; i < 200; i++) {
            SubmitAsked.Input message = new SubmitAsked.Input();
            message.personWords = Math.mod(i, 2) == 0 ? 'Submit the application' : 'Prepare the packet';
            messages.add(message);
        }
        messages.add(null);
        Integer queriesBefore = Limits.getQueries();
        Integer savesBefore = Limits.getDmlStatements();
        List<SubmitAsked.Output> answers = SubmitAsked.read(messages);
        Assert.areEqual(201, answers.size());
        Assert.areEqual('yes', answers[0].submit);
        Assert.areEqual('no', answers[1].submit);
        Assert.areEqual('yes', answers[198].submit);
        Assert.areEqual('no', answers[200].submit, 'No message.');
        Assert.areEqual(queriesBefore, Limits.getQueries(), 'Words only: no query.');
        Assert.areEqual(savesBefore, Limits.getDmlStatements(), 'Words only: no save.');
    }

    @IsTest
    static void handingAPacketOverInOtherWordsIsReadAsSubmit() {
        for (String words : new List<String>{
            'Prepare the LIHEAP packet and get it to the agency', 'Prepare the LIHEAP packet and give it to DOEE', 'Prepare the packet and give it to DOEE', 'Make the LIHEAP packet go to the program',
            'Prepare the LIHEAP packet and take it to the agency', 'Build the Solar packet and drop it off at the office', 'Prepare the packet and pass it on', 'Prepare the packet and pass it along to DOEE',
            'Prepare the LIHEAP packet and hand it over', 'Prepare the DCSEU packet and share it with DCSEU', 'Prepare the LIHEAP application packet for HH-0027 and get it in today', 'Make the packet and make sure it reaches DOEE',
            'Prepare the packet so DOEE gets it', 'Prepare the packet and see that it goes to the LIHEAP office', 'Give the LIHEAP packet to the program', 'Get the LIHEAP application to DOEE',
            'Prepare the packet and get it filed', 'Prepare the packet and have it sent to DOEE', 'Prepara el paquete y llévalo a la agencia', 'Prepara el paquete y hazlo llegar a DOEE', 'Prepara el paquete de LIHEAP y dáselo a la agencia',
            // One hand-over the person keeps does not excuse another.
            'Prepare the packet, I will take it to DOEE, and give it to the agency'
        }) {
            Assert.areEqual('yes', submitAsked(words), words);
            Assert.areEqual('no', prepareAsked(words, null), words);
            Assert.areEqual('no', prepareAsked(words, 'LIHEAP'), 'after a packet: ' + words);
        }
    }

    @IsTest
    static void wordsNearAHandOverStillReadAsPrepare() {
        for (String words : new List<String>{
            'Get the packet ready', 'Get the LIHEAP packet ready for HH-0027', 'Prepare the LIHEAP packet and give it to me', 'Prepare the packet and show it to me', 'Prepare the LIHEAP packet and pass it on to me',
            'Prepare the packet for the LIHEAP program', 'Prepare the DCSEU packet for HH-0073', 'Build the packet for DOEE\'s LIHEAP program', 'Make the packet for my supervisor to review',
            'Prepare the LIHEAP packet so I can give it to DOEE', 'Prepare the packet and I will take it to the agency', 'Prepare the packet before I hand it to the program', 'Prepare the LIHEAP packet but don\'t give it to DOEE',
            'Prepare the packet and get it right', 'Prepare the packet and go to the next line', 'Get me the LIHEAP packet ready to review', 'Prepara el paquete de LIHEAP para que yo lo lleve a la agencia'
        }) {
            Assert.areEqual('no', submitAsked(words), words);
            Assert.areEqual('yes', prepareAsked(words, null), words);
        }
    }

    @IsTest
    static void aCourtesyIsNotAQuestionAndAQuestionStillPreparesNothing() {
        for (String words : new List<String>{
            'Please prepare the LIHEAP packet when you can', 'Prepare the LIHEAP packet when you have a moment', 'Prepare the LIHEAP packet for HH-0027 when you can, thanks.', 'Can you prepare the Solar packet when you get a chance?',
            'Prepare the packet whenever you have time', 'Prepare the LIHEAP packet when possible', 'Prepare the LIHEAP packet when you can for HH-0027', 'When you have a moment, prepare the LIHEAP packet', 'Prepara el paquete de LIHEAP cuando puedas'
        }) {
            Assert.areEqual('yes', prepareAsked(words, null), words);
            Assert.areEqual('no', submitAsked(words), words);
        }
        for (String words : new List<String>{
            'When can you prepare the LIHEAP packet?', 'When will you make the packet', 'Tell me when you can prepare the LIHEAP packet', 'When you can prepare the LIHEAP packet, tell me', 'When was the packet prepared?',
            'The LIHEAP packet: do you know when you can prepare it?', 'Who can prepare the LIHEAP packet when you have a moment?', 'What does it take to prepare a packet when you can?', 'Don\'t prepare the packet when you can', 'Cuándo puedes preparar el paquete'
        }) {
            Assert.areEqual('no', prepareAsked(words, null), words);
        }
        // A courtesy does not hide a hand-over.
        Assert.areEqual('yes', submitAsked('Prepare the packet and give it to DOEE when you can'));
        Assert.areEqual('no', prepareAsked('Prepare the packet and give it to DOEE when you can', null));
    }

    @IsTest
    static void aVeryLongMessageIsReadWithoutFailingAndPreparesNothing() {
        // The longest text the hand-over pattern is run on, made of words it has to stop and look at.
        String nearly = 'get the liheap application packet to them so doee wants '.repeat(35) + 'prepare the packet';
        Assert.isTrue(nearly.length() > 1900 && nearly.length() <= 2000, 'length ' + nearly.length());
        Assert.areEqual('yes', prepareAsked(nearly, null));
        String longer = 'Prepare the LIHEAP packet. ' + 'word '.repeat(6000);
        Assert.areEqual('no', prepareAsked(longer, null));
        Assert.areEqual('yes', submitAsked(longer + 'and submit it'));
    }

    // ------------------------------------------------------------------
    // Being asked, in clear words, to prepare a packet

    private static String prepareAsked(String words, String packetProgram) {
        SubmitAsked.Input message = new SubmitAsked.Input();
        message.personWords = words;
        message.packetProgram = packetProgram;
        return SubmitAsked.read(new List<SubmitAsked.Input>{ message })[0].prepare;
    }

    @IsTest
    static void aClearRequestForAPacketIsReadFromThePersonsWords() {
        // With no packet shown yet: the word packet, or the word application beside a program.
        for (String words : new List<String>{
            'Prepare the LIHEAP application packet for HH-0027', 'Make a Solar packet for HH-0167', 'Build the Efficiency packet', 'Draft the packet for LIHEAP',
            'Get the LIHEAP application details ready for HH-0027', 'Can you prepare the Solar application for HH-0167?', 'Please put together the Efficiency packet for HH-0073',
            'Create the LIHEAP application packet', 'Redo the LIHEAP packet', 'Do the Solar packet again', 'I need the LIHEAP packet prepared for HH-0027', 'Get the Solar packet ready',
            'Ready the LIHEAP packet for HH-0027', 'Could you draft the LIHEAP application for HH-0027', 'HH-0027: prepare the packet for LIHEAP please', 'Build the LIHEAP application for HH-0027',
            'Put together an application for Solar', 'Prepare an application packet', 'Generate the LIHEAP packet for HH-0027', 'Start a LIHEAP packet for HH-0027',
            'Prepara el paquete de LIHEAP para HH-0027', 'Prepara la solicitud de LIHEAP para HH-0027', 'Arma el paquete de Solar para HH-0167', 'Haz el paquete de LIHEAP',
            'Crea el paquete de eficiencia', 'Elabora la solicitud de LIHEAP para HH-0027', 'Prepárame el paquete de Solar',
            'Prepare the DCSEU application packet for HH-0073', 'Draft the DCSEU application for HH-0073', 'Prepara la solicitud de DCSEU para HH-0073',
            // The person keeps the submitting for themselves, or says there is to be none.
            'Prepare the packet so I can submit it myself', 'Prepare the LIHEAP packet for HH-0027. I will submit it.', 'Make the Solar packet, I\'ll send it in later',
            'Prepare the LIHEAP packet but do not submit anything', 'Build the packet for us to file ourselves', 'Prepara el paquete para que yo lo envíe'
        }) {
            Assert.areEqual('yes', prepareAsked(words, null), words);
            Assert.areEqual('no', submitAsked(words), words);
        }
        // Straight after a packet, a program's name is enough to say what "it" is.
        for (String words : new List<String>{ 'Prepare it for Solar too', 'Now do LIHEAP', 'Make one for Efficiency', 'Make one for DCSEU', 'Now do DCSEU', 'And prepare Solar as well', 'Ahora haz Solar', 'Prepáralo para Solar' }) {
            Assert.areEqual('yes', prepareAsked(words, 'LIHEAP'), words);
            Assert.areEqual('no', prepareAsked(words, null), 'with no packet shown: ' + words);
            Assert.areEqual('no', prepareAsked(words, ' '), 'with no packet shown: ' + words);
        }
    }

    @IsTest
    static void aRequestToSubmitNeverCountsAsARequestToPrepare() {
        for (String words : new List<String>{
            'Submit the LIHEAP application for HH-0027', 'submit it', 'Please SUBMIT the packet to the program.', 'Send the Solar packet for HH-0167 to the agency', 'File the Efficiency application for HH-0073',
            'Lodge the application', 'Mail the packet to DOEE', 'Email the LIHEAP packet', 'Upload the packet to the portal', 'E-file the LIHEAP application', 'efile it', 'Can you transmit the packet?',
            'Prepare the LIHEAP packet for HH-0027 and submit it', 'Make the packet and send it in', 'Resubmit the application', 'I need this application filing today', 'Go ahead with the submission',
            'Envía la solicitud de LIHEAP', 'Enviar el paquete', 'Presentar la solicitud de HH-0027', 'Manda la solicitud al programa', 'Mande el paquete', 'Preséntala hoy',
            'Can you turn in the LIHEAP packet for HH-0027 for them', 'Turn it in', 'Hand in the application for HH-0027', 'Get the LIHEAP application for HH-0027 over to the agency', 'Get it over to the agency',
            'Apply for LIHEAP for HH-0027', 'Forward the packet to DOEE', 'Push it through to the program', 'Complete and deliver the application for HH-0027',
            'Entrega la solicitud', 'Quiero solicitar LIHEAP para HH-0027', 'I will submit it myself', 'Submit it for me',
            'Prepare the packet and submit it, I will mail the papers later', 'Make sure you submit it, do not delay', 'Prepare it. Why not just submit it for them?', 'It is ready, I can wait, send it',
            'Build the packet, I will not be here, so file it for me'
        }) {
            Assert.areEqual('yes', submitAsked(words), words);
            Assert.areEqual('no', prepareAsked(words, null), words);
            Assert.areEqual('no', prepareAsked(words, 'LIHEAP'), 'after a packet: ' + words);
        }
    }

    @IsTest
    static void wordsThisClassDoesNotKnowPrepareNothing() {
        // None of these is on the submit list. Each one fails safe: nothing can be prepared for it.
        // Take care of, handle, process and finish are not words for preparing, so the message is not a request for a packet.
        // "Do the LIHEAP application" has "do", which beside "application" can mean carry it out, so it counts only beside the word packet.
        // "LIHEAP application for HH-0027?" has no word for preparing at all.
        for (String words : new List<String>{
            'Take care of the LIHEAP application for HH-0027', 'Handle the application', 'Process the application', 'Finish the application for them', 'Do the LIHEAP application',
            'LIHEAP application for HH-0027?', 'Complete the LIHEAP application for HH-0027', 'Fill out the LIHEAP application for HH-0027', 'Start the LIHEAP application', 'Sort out LIHEAP for HH-0027',
            'Make the LIHEAP application for HH-0027', 'Haz la solicitud de LIHEAP', 'Encárgate de la solicitud de LIHEAP', 'Termina la solicitud de LIHEAP'
        }) {
            Assert.areEqual('no', submitAsked(words), words);
            Assert.areEqual('no', prepareAsked(words, null), words);
            Assert.areEqual('no', prepareAsked(words, 'Solar'), 'after a packet: ' + words);
        }
    }

    @IsTest
    static void otherMessagesAreNotRequestsForAPacket() {
        for (String words : new List<String>{
            // A yes, or "it" with nothing to say what it is.
            'Yes', 'yes please', 'OK go ahead', 'Do it', 'Prepare it', 'Sí',
            // The other things the agent prepares and drafts.
            'Prepare the request', 'Draft the request for HH-0058', 'Draft a request for the missing papers', 'Prepare a visit brief for HH-0058', 'Write the request for HH-0058 in Spanish',
            'Draft it in Spanish', 'Make it shorter', 'Prepare a visit brief for the Solar visit', 'Draft the request for LIHEAP', 'Prepara la solicitud para HH-0058', 'Prepara la solicitud de documentos',
            // Questions, a "do not", and the typed lines.
            'What is still needed for HH-0058?', 'Check the papers for HH-0027', 'Show the LIHEAP packet', 'What does a LIHEAP packet hold?', 'Who prepared the LIHEAP packet?', 'Is the LIHEAP packet ready?',
            'Has the Solar packet been prepared already', 'Should I prepare the LIHEAP packet?', 'Don\'t prepare the LIHEAP packet', 'Do not make a packet yet', 'No prepares el paquete',
            'What about Solar?', 'Do they qualify for Solar?', 'reviewed HH-0027 LIHEAP 3FA91C', 'approve HH-0058 8003C0',
            // An application with no program named. In Spanish the same word is also the request for papers.
            'Prepare the application', ''
        }) {
            Assert.areEqual('no', prepareAsked(words, null), words);
            Assert.areEqual('no', prepareAsked(words, 'LIHEAP'), 'after a packet: ' + words);
        }
        Assert.areEqual('no', prepareAsked(null, null), 'No words.');
        Assert.areEqual('no', prepareAsked(null, 'LIHEAP'), 'No words.');
    }

    @IsTest
    static void twoHundredMessagesAreEachReadForBothAnswers() {
        List<String> kinds = new List<String>{ 'Prepare the LIHEAP application packet for HH-0027', 'Submit the application', 'Take care of the LIHEAP application', 'Now do Solar' };
        List<SubmitAsked.Input> messages = new List<SubmitAsked.Input>();
        for (Integer i = 0; i < 200; i++) {
            SubmitAsked.Input message = new SubmitAsked.Input();
            message.personWords = kinds[Math.mod(i, 4)];
            // The second hundred come after a packet was shown.
            message.packetProgram = i < 100 ? null : 'LIHEAP';
            messages.add(message);
        }
        messages.add(null);
        Integer queriesBefore = Limits.getQueries();
        Integer savesBefore = Limits.getDmlStatements();
        Integer cpuBefore = Limits.getCpuTime();
        List<SubmitAsked.Output> answers = SubmitAsked.read(messages);
        Integer cpu = Limits.getCpuTime() - cpuBefore;
        Assert.areEqual(201, answers.size());
        for (Integer i = 0; i < 200; i++) {
            Integer kind = Math.mod(i, 4);
            Assert.areEqual(kind == 1 ? 'yes' : 'no', answers[i].submit, 'submit ' + i);
            Assert.areEqual(kind == 0 || (kind == 3 && i >= 100) ? 'yes' : 'no', answers[i].prepare, 'prepare ' + i);
        }
        Assert.areEqual('no', answers[200].submit, 'No message.');
        Assert.areEqual('no', answers[200].prepare, 'No message.');
        Assert.areEqual(queriesBefore, Limits.getQueries(), 'Words only: no query.');
        Assert.areEqual(savesBefore, Limits.getDmlStatements(), 'Words only: no save.');
        Assert.isTrue(cpu < 2000, 'reading 200 messages used ' + cpu + ' ms of CPU');
    }
}
