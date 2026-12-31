/**
 * Builds, words and fingerprints an application packet: one program's
 * details for one household, each line with the record or paper it came
 * from, for a person to review, correct and submit themselves.
 *
 * Nothing here decides anything. Whether a packet may be prepared is the
 * checker's own answer for the program. Which lines a packet has, and their
 * order, come from DocumentPolicy.PACKET_LINES, which is generated from the
 * stored rules. A line with no stored source is left blank for a person.
 * Nothing here adds income up, and nothing is submitted anywhere.
 */
public with sharing class ApplicationPackets {
    /** The one checker answer that allows a packet. */
    public static final String READY_ANSWER = 'usable';
    public static final String PREPARED = 'Prepared';
    public static final String REVIEWED = 'Reviewed';
    public static final String OUT_OF_DATE = 'Out of date';

    public static final String NOT_SUBMITTED = 'Nothing was submitted.';
    public static final String PERSON_SUBMITS = 'A person reviews this packet, corrects it and submits it themselves.';
    public static final String NO_PROGRAM = 'Name one program for the packet: LIHEAP, DCSEU or Solar. No packet was prepared.';
    public static final String LEAD_REFUSED = 'Lead is reference only, so no application packet is prepared for it. Nothing was saved or submitted.';
    public static final String NO_EDIT = 'You can see this household but can\'t change it, so no packet was saved. Ask for edit access to this household\'s packet. Nothing was submitted.';
    public static final String NOT_SAVED = 'The packet could not be saved, so nothing was kept. Nothing was submitted.';
    public static final String ONE_PER_CALL = 'This household and program were already handled earlier in this request. Nothing more was changed.';

    private static final String FROM_RECORD = 'Household record';
    private static final String FROM_PAPER = 'Paper';
    private static final String FROM_CHECKER = 'Checker';
    private static final String FROM_NOTHING = 'None';
    private static final Integer TEXT_LIMIT = 255;
    private static final String GAP = '[ \\t\\u00A0\\u2000-\\u200A\\u202F]';
    /** A hyphen or a longer dash, with or without spaces around it, or spaces alone. */
    private static final String DIVIDER = '(?:' + GAP + '*[\\u002D\\u2010-\\u2015\\u2212]' + GAP + '*|' + GAP + '+)';
    /**
     * What is read as a Social Security number. Nine digits, with no other digit touching them, written as:
     *   1. three, two and four digits, divided both times by a hyphen, a long dash or spaces
     *   2. three, two and four digits, divided both times by a dot
     *   3. nine digits in a row, unless a dollar sign stands before them or cents such as .00 after them
     * A phone number (ten digits, or three and four), a ZIP+4 (five, then four), a date (its year or
     * day comes first) and an amount with commas or cents have none of these shapes, so they are left alone.
     * A ZIP+4 typed as nine digits in a row can't be told apart, so it is masked.
     */
    private static final List<Pattern> SSN_SHAPES = new List<Pattern>{
        Pattern.compile('(?<!\\d)\\d{3}' + DIVIDER + '\\d{2}' + DIVIDER + '(\\d{4})(?!\\d)'),
        Pattern.compile('(?<!\\d)\\d{3}\\.\\d{2}\\.(\\d{4})(?!\\d)'),
        Pattern.compile('(?<![\\d$])(?<!\\$ )\\d{5}(\\d{4})(?!\\d)(?!\\.\\d{2}(?!\\d))')
    };

    /** Values on a paper that are money in cents, and values that are dates. */
    private static final Set<String> MONEY_FIELDS = new Set<String>{ 'gross', 'deductions', 'net', 'monthlyAmount' };
    private static final Set<String> DATE_FIELDS = new Set<String>{ 'payDate', 'letterDate' };

    // ------------------------------------------------------------------
    // Programs

    /**
     * The program key for what a person or the agent called it: "LIHEAP", "solar" or "dc-liheap". Null when it names none.
     * A program is read by the name Salesforce shows and by the website's short name, so "DCSEU" and "Efficiency" are one program.
     */
    public static String programId(String asked) {
        if (String.isBlank(asked)) {
            return null;
        }
        String wanted = asked.trim().toLowerCase();
        for (String program : DocumentPolicy.PROGRAM_IDS) {
            if (wanted == program || wanted == DocumentPolicy.PROGRAM_DISPLAY.get(program).toLowerCase() || wanted == DocumentPolicy.PROGRAM_SHORT.get(program).toLowerCase()) {
                return program;
            }
        }
        return null;
    }

    /** The name staff see: "LIHEAP", "DCSEU" or "Solar". */
    public static String shortName(String program) {
        return DocumentPolicy.PROGRAM_DISPLAY.get(program);
    }

    /** Why this program can't have a packet at all, or null when it can. */
    public static String programRefusal(String program) {
        if (program == null) {
            return NO_PROGRAM;
        }
        if (DocumentPolicy.REFERENCE_ONLY.contains(program) || !DocumentPolicy.PACKET_LINES.containsKey(program)) {
            return LEAD_REFUSED;
        }
        return null;
    }

    /** True only when the checker's own answer for the program is Usable. */
    public static Boolean isReady(DocumentModel.HouseholdCheck check, String program) {
        return check.program(program).answer == READY_ANSWER;
    }

    /** The checker's own items that name this program, as the draft action lists them. */
    private static List<DocumentModel.NeedItem> needsFor(DocumentModel.HouseholdCheck check, String program) {
        List<DocumentModel.NeedItem> items = new List<DocumentModel.NeedItem>();
        for (DocumentModel.NeedItem item : check.stillNeeded) {
            if (item.programs.contains(program)) {
                items.add(item);
            }
        }
        return items;
    }

    /** What to say when the program is not ready: the checker's answer, its reason and what is missing. */
    public static String notReadyText(DocumentModel.HouseholdCheck check, String program) {
        DocumentModel.ProgramAnswer answer = check.program(program);
        List<String> lines = new List<String>();
        lines.add('No application packet was prepared for ' + check.householdRef + ', ' + shortName(program) + '.');
        lines.add('A packet is prepared only when the checker\'s answer for the program is Usable. The answer is ' + DocumentService.answerWord(answer.answer) + ': ' + answer.reason);
        List<DocumentModel.NeedItem> items = needsFor(check, program);
        if (items.isEmpty()) {
            lines.add('The checker lists nothing to ask the household for this program. A person has to settle the question on the papers first.');
        } else {
            lines.add('What is missing:');
            Integer n = 1;
            for (DocumentModel.NeedItem item : items) {
                lines.addAll(DocumentDrafts.itemLines(item, n));
                n++;
            }
        }
        lines.add(DocumentDrafts.reviewDateText(check));
        lines.add('This is about the papers only. It is not an eligibility decision. Nothing was saved or submitted.');
        return String.join(lines, '\n');
    }

    // ------------------------------------------------------------------
    // Building the lines

    /** Collects the lines of one packet in order. */
    private class Builder {
        public List<Application_Packet_Line__c> lines = new List<Application_Packet_Line__c>();

        /** A line with a value and where it came from. */
        public void add(String section, String label, String value, String sourceType, Id documentId, String sourceField, String source) {
            Application_Packet_Line__c line = new Application_Packet_Line__c();
            line.Order__c = lines.size() + 1;
            line.Section__c = section;
            line.Label__c = clip(label);
            line.Value__c = clip(value);
            line.Source_Type__c = sourceType;
            line.Source_Document__c = documentId;
            line.Source_Field__c = sourceField;
            line.Source__c = clip(source);
            line.Needs_A_Person__c = false;
            // Set to nothing on purpose. When this line is saved over a blank one, the old reason must not stay.
            line.Needs_A_Person_Reason__c = null;
            lines.add(line);
        }

        /** A line left blank for a person, with the reason. */
        public void blank(String section, String label, String reason) {
            Application_Packet_Line__c line = new Application_Packet_Line__c();
            line.Order__c = lines.size() + 1;
            line.Section__c = section;
            line.Label__c = clip(label);
            // Set to nothing on purpose. When this line is saved over one that had a value, the old value and source must not stay.
            line.Value__c = null;
            line.Source_Document__c = null;
            line.Source_Field__c = null;
            line.Source__c = null;
            line.Source_Type__c = FROM_NOTHING;
            line.Needs_A_Person__c = true;
            line.Needs_A_Person_Reason__c = masked(reason).trim();
            lines.add(line);
        }
    }

    /**
     * Leaves only the last four digits of a Social Security number. Used for every line, for everything
     * a packet shows, corrections included, and for everything a packet action writes to the log.
     */
    public static String masked(String text) {
        if (text == null) {
            return null;
        }
        for (Pattern shape : SSN_SHAPES) {
            text = shape.matcher(text).replaceAll('XXX-XX-$1');
        }
        return text;
    }

    private static String clip(String text) {
        String safe = masked(text);
        // Salesforce drops spaces at the ends when it saves, so they are dropped here too.
        return safe == null ? null : safe.left(TEXT_LIMIT).trim();
    }

    /**
     * The lines of a packet for one program, in the stored order. Each line
     * is filled from the household record, from a value on a paper, or from
     * the checker's result. The records are built in memory and not saved.
     */
    public static List<Application_Packet_Line__c> buildLines(DocumentModel.Packet packet, DocumentModel.HouseholdCheck check, String program) {
        Builder b = new Builder();
        for (List<String> entry : DocumentPolicy.PACKET_LINES.get(program)) {
            String section = entry[0];
            String kind = entry[1];
            String label = entry[2];
            if (kind == 'checker_answer') {
                DocumentModel.ProgramAnswer answer = check.program(program);
                b.add(section, label, DocumentService.answerWord(answer.answer) + '. ' + answer.reason, FROM_CHECKER, null, 'answer', 'the checker, about the papers only. It is not an eligibility decision');
            } else if (kind == 'household_ref') {
                b.add(section, label, check.householdRef, FROM_RECORD, null, 'Household_Ref__c', 'the household record, Household Reference');
            } else if (kind == 'member_names') {
                memberLines(b, section, label, packet, check, program);
            } else if (kind == 'household_size') {
                b.blank(section, label, 'The household record does not hold the number of people in the home. The names above are only the people listed with the papers.');
            } else if (kind == 'record_address') {
                addressLine(b, section, label, packet, check, program);
            } else if (kind == 'income_papers') {
                paperLines(b, section, label, check, program, false);
            } else if (kind == 'benefit_letters') {
                paperLines(b, section, label, check, program, true);
            } else if (kind == 'liheap_window_gross') {
                liheapFigure(b, section, label, check);
            } else if (kind == 'solar_yearly') {
                solarFigure(b, section, label, check);
            } else if (kind == 'income_figure') {
                b.blank(section, label, 'The checker produces no income figure for this program, and nothing here adds one up. A person works it out from the papers.');
            } else if (kind == 'other_income') {
                b.blank(section, label, 'Nothing stored says whether anyone else in the home has income. A person asks and fills this in.');
            } else {
                // A kind this code does not know is never guessed at.
                b.blank(section, label, 'This line has no stored source. A person fills it in.');
            }
        }
        return b.lines;
    }

    /** The papers the checker calls usable or supporting for the program, in the checker's own order. */
    private static List<DocumentModel.PaperOnFile> usedPapers(DocumentModel.HouseholdCheck check, String program) {
        List<DocumentModel.PaperOnFile> used = new List<DocumentModel.PaperOnFile>();
        for (DocumentModel.PaperOnFile paper : check.papers) {
            DocumentModel.PaperAnswer answer = check.paperAnswers.get(paper.key).get(program);
            if (answer != null && (answer.label == 'usable' || answer.label == 'supporting')) {
                used.add(paper);
            }
        }
        return used;
    }

    /** Two texts are the same when only capitals and spacing differ. */
    private static Boolean sameText(String a, String b) {
        if (a == null || b == null) {
            return a == b;
        }
        return a.trim().toLowerCase().replaceAll('\\s+', ' ') == b.trim().toLowerCase().replaceAll('\\s+', ' ');
    }

    /** One line per person on the household record. When a paper used here carries another name, both are shown and neither is chosen. */
    private static void memberLines(Builder b, String section, String label, DocumentModel.Packet packet, DocumentModel.HouseholdCheck check, String program) {
        if (packet.members.isEmpty()) {
            b.blank(section, label, 'The household record names no one.');
            return;
        }
        List<DocumentModel.PaperOnFile> used = usedPapers(check, program);
        for (Integer i = 0; i < packet.members.size(); i++) {
            DocumentModel.Member member = packet.members[i];
            String lineLabel = label + ' (' + (i + 1) + ' of ' + packet.members.size() + ')';
            String field = 'Member_' + (i + 1) + '_Name__c';
            List<String> others = new List<String>();
            for (DocumentModel.PaperOnFile paper : used) {
                String onPaper = paper.values.get('name');
                if (paper.memberKey == member.key && onPaper != null && !sameText(onPaper, member.name)) {
                    others.add('On ' + paper.description + ': ' + onPaper + '.');
                }
            }
            if (others.isEmpty()) {
                b.add(section, lineLabel, member.name, FROM_RECORD, null, field, 'the household record, Member ' + (i + 1) + ' Name');
            } else {
                b.blank(section, lineLabel, 'The household record and a paper disagree, so no name was chosen. On the household record: ' + member.name + '. ' + String.join(others, ' '));
            }
        }
    }

    /** The address on the household record. When a paper used here carries another address, both are shown and neither is chosen. */
    private static void addressLine(Builder b, String section, String label, DocumentModel.Packet packet, DocumentModel.HouseholdCheck check, String program) {
        if (String.isBlank(packet.recordAddress)) {
            b.blank(section, label, 'The household record holds no address.');
            return;
        }
        List<String> others = new List<String>();
        for (DocumentModel.PaperOnFile paper : usedPapers(check, program)) {
            String onPaper = paper.values.get('address');
            if (onPaper != null && !sameText(onPaper, packet.recordAddress)) {
                others.add('On ' + paper.description + ': ' + onPaper + '.');
            }
        }
        if (others.isEmpty()) {
            b.add(section, label, packet.recordAddress, FROM_RECORD, null, 'Record_Address__c', 'the household record, Record Address');
        } else {
            b.blank(section, label, 'The household record and a paper disagree, so no address was chosen. On the household record: ' + packet.recordAddress + '. ' + String.join(others, ' '));
        }
    }

    /**
     * For each paper used for the program: one line naming the paper and the
     * checker's answer for it, then one line for each value the program's
     * stored rule reads from it. letters chooses benefit letters or the rest.
     */
    private static void paperLines(Builder b, String section, String label, DocumentModel.HouseholdCheck check, String program, Boolean letters) {
        Integer found = 0;
        for (DocumentModel.PaperOnFile paper : usedPapers(check, program)) {
            if ((paper.kind == 'benefit_letter') != letters) {
                continue;
            }
            found++;
            DocumentModel.PaperAnswer answer = check.paperAnswers.get(paper.key).get(program);
            String word = answer.label == 'usable' ? 'Usable' : 'a supporting paper';
            b.add(section, label, paper.description, FROM_CHECKER, paper.recordId, 'label', 'the checker, which calls this paper ' + word + ' for ' + shortName(program) + ' on the review date');
            for (String field : fieldsToShow(paper, program)) {
                valueLine(b, section, paper, field);
            }
        }
        if (found == 0) {
            String none = letters ? 'No benefit letter on file is used for this program.' : 'No pay stub, W-2 or employer form on file is used for this program.';
            b.add(section, label, none, FROM_CHECKER, null, 'papers', 'the checker\'s list of the papers on file');
        }
    }

    /** The employer first, when the paper has one, then the values the program's stored rule reads. The name is compared above, not repeated. */
    private static List<String> fieldsToShow(DocumentModel.PaperOnFile paper, String program) {
        List<String> fields = new List<String>();
        if (paper.values.containsKey('employer')) {
            fields.add('employer');
        }
        DocumentRules.Rule rule;
        try {
            rule = DocumentRules.paperRule(program, paper.kind, paper.values.get('benefitProgram'));
        } catch (DocumentRules.RuleException e) {
            return fields;
        }
        for (String field : rule.uses) {
            if (field != 'name' && !fields.contains(field)) {
                fields.add(field);
            }
        }
        return fields;
    }

    /** One value from one paper, with the paper and the value named as its source. */
    private static void valueLine(Builder b, String section, DocumentModel.PaperOnFile paper, String field) {
        // "the gross pay" becomes "Gross pay".
        String name = DocumentChecker.FIELD_NAMES.get(field).removeStart('the ');
        String label = DocumentDates.capitalise(name);
        String source = paper.description + ', ' + name;
        String raw = paper.values.get(field);
        if (raw == null) {
            b.blank(section, label + ' on ' + paper.description, 'This value could not be read from the paper. A person reads it from the paper.');
            b.lines[b.lines.size() - 1].Source_Document__c = paper.recordId;
            b.lines[b.lines.size() - 1].Source_Field__c = field;
            return;
        }
        String shown = shownValue(field, raw);
        if (shown == null) {
            b.blank(section, label + ' on ' + paper.description, 'The employer\'s name on the paper is not a plain business name, so it is not shown here. A person reads it from the paper.');
            b.lines[b.lines.size() - 1].Source_Document__c = paper.recordId;
            b.lines[b.lines.size() - 1].Source_Field__c = field;
            return;
        }
        if (paper.setByPerson.contains(field)) {
            source += ', as a caseworker set it on the record';
        }
        b.add(section, label, shown, FROM_PAPER, paper.recordId, field, source);
    }

    /** A stored value in the words used everywhere else: "$1,840.00", "11 Dec 2026". Null when it must not be shown. */
    private static String shownValue(String field, String raw) {
        if (field == 'employer') {
            return DocumentWording.safeEmployer(raw);
        }
        if (MONEY_FIELDS.contains(field)) {
            return DocumentDates.formatCents(Long.valueOf(raw));
        }
        if (DATE_FIELDS.contains(field)) {
            return DocumentDates.formatDate(DocumentDates.parseIso(raw));
        }
        if (field == 'frequency' && DocumentDates.FREQUENCY_WORDS.containsKey(raw)) {
            return 'Paid ' + DocumentDates.FREQUENCY_WORDS.get(raw);
        }
        if (field == 'benefitProgram') {
            return raw == 'SOCIAL_SECURITY' ? 'Social Security' : raw;
        }
        return raw;
    }

    /** LIHEAP's gross pay in its window, only when the checker shows it, and as the checker's figure. */
    private static void liheapFigure(Builder b, String section, String label, DocumentModel.HouseholdCheck check) {
        if (!check.liheapWindowShown) {
            b.blank(section, label, 'The checker shows no figure. ' + check.liheapWindowReason);
            return;
        }
        String window = DocumentDates.formatDate(DocumentDates.firstDayWithin(DocumentPolicy.LIHEAP_WINDOW_DAYS, check.reviewDate)) + ' to ' + DocumentDates.formatDate(check.reviewDate);
        b.add(section, label, DocumentDates.formatCents(check.liheapWindowCents), FROM_CHECKER, null, 'liheapWindowCents', 'the checker, from the usable papers paid from ' + window + '. A person confirms it');
    }

    /** Solar's yearly figure, only when the checker shows it, with how the checker got it. */
    private static void solarFigure(Builder b, String section, String label, DocumentModel.HouseholdCheck check) {
        if (!check.solarYearlyShown) {
            b.blank(section, label, 'The checker shows no figure. ' + check.solarYearlyReason);
            return;
        }
        List<String> parts = new List<String>();
        for (DocumentModel.IncomePart part : check.solarParts) {
            parts.add(part.source + ', ' + part.text);
        }
        b.add(section, label, DocumentDates.money(check.solarYearlyDollars), FROM_CHECKER, null, 'solarYearlyDollars', 'the checker, by the program\'s published method: ' + String.join(parts, '; ') + '. A person confirms it');
    }

    // ------------------------------------------------------------------
    // Fingerprints

    private static String text(Object value) {
        return value == null ? '' : String.valueOf(value);
    }

    /** Everything Apex prepared on each line, without any correction. */
    private static List<Object> preparedParts(List<Application_Packet_Line__c> lines) {
        List<Object> parts = new List<Object>();
        for (Application_Packet_Line__c line : lines) {
            parts.add(new List<String>{
                text(line.Order__c == null ? null : line.Order__c.intValue()),
                text(line.Section__c),
                text(line.Label__c),
                text(line.Value__c),
                text(line.Source_Type__c),
                text(line.Source_Document__c),
                text(line.Source_Field__c),
                text(line.Source__c),
                text(line.Needs_A_Person__c),
                text(line.Needs_A_Person_Reason__c)
            });
        }
        return parts;
    }

    private static String digest(List<Object> parts) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(parts))));
    }

    /** Fingerprint of the lines alone, as prepared. Used to see that saved lines are still what Apex would prepare. */
    public static String linesKey(List<Application_Packet_Line__c> lines) {
        return digest(preparedParts(lines));
    }

    /**
     * Fingerprint of a packet as prepared: the household, the program, the
     * review date, the rules version, the checker's answer and what it still
     * needs for the program, every line, and every paper on file. Any change
     * to one of these gives another key.
     */
    public static String contentKey(Id householdPacketId, String program, DocumentModel.HouseholdCheck check, List<Application_Packet_Line__c> lines) {
        DocumentModel.ProgramAnswer answer = check.program(program);
        List<Object> parts = new List<Object>{
            String.valueOf(householdPacketId),
            program,
            DocumentDates.iso(check.reviewDate),
            check.rulesVersion,
            answer.answer,
            answer.reason,
            DocumentChecker.requestSignature(needsFor(check, program)),
            linesKey(lines)
        };
        // Every paper on file and what the checker calls it for this program, so a new paper always gives another key.
        for (DocumentModel.PaperOnFile paper : check.papers) {
            DocumentModel.PaperAnswer label = check.paperAnswers.get(paper.key).get(program);
            parts.add(new List<String>{ paper.key, paper.description, label == null ? '' : text(label.label), label == null ? '' : text(label.reason) });
        }
        return digest(parts);
    }

    /** The content key with every correction a reviewer typed. A correction typed later gives another key. */
    public static String reviewKey(String contentKey, List<Application_Packet_Line__c> savedLines) {
        List<Object> parts = new List<Object>{ contentKey };
        for (Application_Packet_Line__c line : savedLines) {
            parts.add(new List<String>{ text(line.Order__c == null ? null : line.Order__c.intValue()), text(line.Corrected_Value__c), text(line.Correction_Note__c) });
        }
        return digest(parts);
    }

    /** What a reviewer types to mark one exact packet reviewed, such as "reviewed HH-0027 LIHEAP 3FA91C". */
    public static String reviewLine(String householdRef, String program, String reviewKey) {
        return String.isBlank(reviewKey) ? '' : 'reviewed ' + householdRef + ' ' + shortName(program) + ' ' + reviewKey.left(6).toUpperCase();
    }

    /** True only when the person's own message is the review line, character for character. equals() is used because == ignores case in Apex. */
    public static Boolean isReviewLine(String personWords, String line) {
        if (String.isBlank(line) || String.isBlank(personWords)) {
            return false;
        }
        if (line.equals(personWords)) {
            return true;
        }
        // The same line with the website's short name for the program, "Efficiency" for "DCSEU", is the same line.
        for (String program : DocumentPolicy.PROGRAM_IDS) {
            String shown = ' ' + DocumentPolicy.PROGRAM_DISPLAY.get(program) + ' ';
            String older = ' ' + DocumentPolicy.PROGRAM_SHORT.get(program) + ' ';
            if (shown != older && line.contains(shown) && line.replace(shown, older).equals(personWords)) {
                return true;
            }
        }
        return false;
    }

    // ------------------------------------------------------------------
    // Saved packets

    /** A saved packet with its lines in order. */
    public class Saved {
        public Application_Packet__c record;
        public List<Application_Packet_Line__c> lines = new List<Application_Packet_Line__c>();
    }

    public static String slot(Id householdPacketId, String program) {
        return String.valueOf(householdPacketId) + '|' + program;
    }

    /**
     * The saved packets of these households, by household and program, in
     * two queries. In user mode, so a person gets only what they can see.
     * With lock, the packets are held for this transaction first.
     */
    public static Map<String, Saved> load(Set<Id> householdPacketIds, Boolean lock) {
        Map<String, Saved> bySlot = new Map<String, Saved>();
        Map<Id, Saved> byId = new Map<Id, Saved>();
        if (householdPacketIds.isEmpty()) {
            return bySlot;
        }
        if (lock) {
            List<Application_Packet__c> held = [SELECT Id FROM Application_Packet__c WHERE Household_Packet__c IN :householdPacketIds WITH USER_MODE FOR UPDATE];
        }
        for (Application_Packet__c record : [
            SELECT Id, Household_Packet__c, Program__c, Status__c, Review_Date__c, Rules_Version__c, Content_Key__c, Reviewed_Key__c, Prepared_At__c, Reviewed_By__c, Reviewed_By__r.Name, Reviewed_At__c
            FROM Application_Packet__c
            WHERE Household_Packet__c IN :householdPacketIds
            WITH USER_MODE
            ORDER BY CreatedDate, Id
        ]) {
            String key = slot(record.Household_Packet__c, record.Program__c);
            // One packet for each household and program. An extra one made by hand is ignored.
            if (bySlot.containsKey(key)) {
                continue;
            }
            Saved saved = new Saved();
            saved.record = record;
            bySlot.put(key, saved);
            byId.put(record.Id, saved);
        }
        Set<Id> packetIds = byId.keySet();
        for (Application_Packet_Line__c line : [
            SELECT Id, Application_Packet__c, Order__c, Section__c, Label__c, Value__c, Source_Type__c, Source_Document__c, Source_Field__c, Source__c, Needs_A_Person__c, Needs_A_Person_Reason__c, Corrected_Value__c, Correction_Note__c
            FROM Application_Packet_Line__c
            WHERE Application_Packet__c IN :packetIds
            WITH USER_MODE
            ORDER BY Application_Packet__c, Order__c, Id
        ]) {
            byId.get(line.Application_Packet__c).lines.add(line);
        }
        return bySlot;
    }

    /**
     * Where one household and program stand right now: what Apex would
     * prepare today, what is saved, and whether the two still agree.
     */
    public class Standing {
        public String program;
        public Boolean ready = false;
        /** The lines Apex would prepare now. Empty when the program is not ready. */
        public List<Application_Packet_Line__c> freshLines = new List<Application_Packet_Line__c>();
        public String freshKey;
        public Saved saved;
        /** True when a packet is saved and it is exactly what Apex would prepare now. */
        public Boolean savedIsCurrent = false;
        /** The key for the saved lines with their corrections. Blank when nothing current is saved. */
        public String reviewKey = '';
        /** True when the saved packet is marked reviewed and nothing has changed since, corrections included. */
        public Boolean reviewStands = false;
    }

    public static Standing standing(DocumentService.Row row, String program, Saved saved) {
        Standing s = new Standing();
        s.program = program;
        s.saved = saved;
        s.ready = isReady(row.result, program);
        if (s.ready) {
            s.freshLines = buildLines(row.packet, row.result, program);
            s.freshKey = contentKey(row.packetId, program, row.result, s.freshLines);
        }
        if (saved == null) {
            return s;
        }
        // Both must hold: the key saved when it was prepared, and the saved lines themselves.
        s.savedIsCurrent = s.ready && s.freshKey.equals(saved.record.Content_Key__c) && linesKey(s.freshLines).equals(linesKey(saved.lines));
        if (s.savedIsCurrent) {
            s.reviewKey = reviewKey(s.freshKey, saved.lines);
            s.reviewStands = saved.record.Status__c == REVIEWED && s.reviewKey.equals(saved.record.Reviewed_Key__c);
        }
        return s;
    }

    /** The status to show: a review that no longer matches is Out of date, whatever the record still says. */
    public static String statusNow(Standing s) {
        String status = s.saved.record.Status__c;
        if (status == REVIEWED && !s.reviewStands) {
            return OUT_OF_DATE;
        }
        return status;
    }

    // ------------------------------------------------------------------
    // Words

    /** The lines left for a person, one per line. Blank when there are none. */
    public static String needsAPersonText(List<Application_Packet_Line__c> lines) {
        List<String> out = new List<String>();
        for (Application_Packet_Line__c line : lines) {
            if (line.Needs_A_Person__c == true) {
                out.add('- Line ' + line.Order__c.intValue() + ', ' + line.Label__c + ': ' + line.Needs_A_Person_Reason__c);
            }
        }
        return masked(String.join(out, '\n'));
    }

    /**
     * The whole packet as plain lines, for the agent to show word for word.
     * status is the status to show. reviewedBy and reviewedAt are used only
     * for a review that still stands. line is the review line, or blank.
     */
    public static String packetText(String householdRef, String program, Date reviewDate, String rulesVersion, String status, String reviewedBy, Datetime reviewedAt, List<Application_Packet_Line__c> lines, String line) {
        List<String> out = new List<String>();
        out.add('Application packet for ' + householdRef + ', ' + shortName(program) + '.');
        if (status == REVIEWED) {
            out.add('Status: Reviewed' + (reviewedBy == null ? '' : ' by ' + reviewedBy) + (reviewedAt == null ? '' : ' on ' + DocumentDates.formatDate(reviewedAt.date())) + '. ' + NOT_SUBMITTED + ' A person submits it themselves.');
        } else if (status == OUT_OF_DATE) {
            out.add('Status: Out of date. It was marked reviewed, and something has changed since, so that review no longer stands. ' + NOT_SUBMITTED);
        } else {
            out.add('Status: Prepared, not reviewed. ' + NOT_SUBMITTED + ' ' + PERSON_SUBMITS);
        }
        out.add('Review date: ' + DocumentDates.formatDate(reviewDate) + '. Rules version ' + rulesVersion + '.');
        out.add('Order of the lines: ' + DocumentPolicy.PACKET_ORDER_NOTE.get(program));
        out.add('Each line says where its value came from. A line with no stored source is left blank for a person.');

        String section = null;
        for (Application_Packet_Line__c l : lines) {
            if (l.Section__c != section) {
                section = l.Section__c;
                out.add('');
                out.add(section);
            }
            String start = l.Order__c.intValue() + '. ' + l.Label__c + ': ';
            if (String.isBlank(l.Value__c)) {
                out.add(start + 'left blank. Needs a person.');
            } else {
                out.add(start + l.Value__c + ' (from ' + l.Source__c + ')');
            }
            if (String.isNotBlank(l.Corrected_Value__c) || String.isNotBlank(l.Correction_Note__c)) {
                String corrected = '   Corrected by a reviewer';
                corrected += String.isBlank(l.Corrected_Value__c) ? '.' : ' to: ' + l.Corrected_Value__c + '.';
                corrected += String.isBlank(l.Correction_Note__c) ? '' : ' Note: ' + l.Correction_Note__c.removeEnd('.') + '.';
                out.add(corrected + ' The prepared value above is kept as it was.');
            }
        }

        out.add('');
        out.add('Needs a person');
        String needs = needsAPersonText(lines);
        out.add(needs == '' ? 'No line is left blank for a person.' : needs);
        out.add('');
        if (status == REVIEWED) {
            out.add('This packet was already marked reviewed. ' + NOT_SUBMITTED);
        } else if (String.isBlank(line)) {
            out.add('This packet can\'t be marked reviewed as it is. Prepare it again first. ' + NOT_SUBMITTED);
        } else {
            out.add('A correction is typed by a reviewer on the line\'s record, and changes the line below. ' + NOT_SUBMITTED + ' To mark exactly this packet reviewed, a reviewer types this line:');
            out.add(line);
        }
        return masked(String.join(out, '\n'));
    }

    /** The text for a saved packet as it stands now. */
    public static String savedText(String householdRef, Standing s) {
        Application_Packet__c record = s.saved.record;
        String status = statusNow(s);
        String line = s.savedIsCurrent ? reviewLine(householdRef, s.program, s.reviewKey) : '';
        return packetText(householdRef, s.program, record.Review_Date__c, record.Rules_Version__c, status, record.Reviewed_By__r?.Name, record.Reviewed_At__c, s.saved.lines, line);
    }

    // ------------------------------------------------------------------
    // The log

    /** One log entry, in the shape the approval log already has. The program is named in the note. */
    public static Document_Check__c logEntry(DocumentService.Row row, String program, String action, String key, String packetWords, String note) {
        return new Document_Check__c(
            Packet__c = row.packetId,
            Action__c = action,
            Answers__c = row.result.answerCodes(),
            Rules_Version__c = row.result.rulesVersion,
            Review_Date__c = row.result.reviewDate,
            Request_Key__c = key,
            Request_Text__c = packetWords == null ? null : masked(packetWords).left(32000),
            Note__c = masked(shortName(program) + ': ' + note).left(TEXT_LIMIT)
        );
    }

    public static Boolean isAboutAccess(Database.SaveResult saved) {
        for (Database.Error e : saved.getErrors()) {
            if (String.valueOf(e.getStatusCode()).startsWith('INSUFFICIENT_ACCESS')) {
                return true;
            }
        }
        return false;
    }
}
