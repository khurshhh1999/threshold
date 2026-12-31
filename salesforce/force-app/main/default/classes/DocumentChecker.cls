/**
 * The document check, hand-ported from src/lib/documents (papers.ts,
 * crosschecks.ts, labels.ts, programs.ts and requests.ts). Pure: it reads a
 * DocumentModel.Packet and the rules, and never queries or saves records
 * itself. The same packet always gives the same result. The packet carries the
 * review date every age, window and year is counted from; the checker never
 * looks at today's date.
 *
 * What this port leaves out, on purpose, is listed in salesforce/README.md.
 * In short: two copies of one paper, or two Social Security letters for one
 * person, go to a person here instead of being counted once; recorded income
 * and benefits on the household are not compared; and income is never
 * confirmed here.
 *
 * The checker reads values and a caseworker's actions, never anything a
 * paper's text asks for. It never decides eligibility.
 */
public with sharing class DocumentChecker {
    private static final String LIHEAP = 'dc-liheap';
    private static final String SOLAR = 'dc-solar-for-all';
    private static final String LEAD = 'dc-lead-reduction';
    private static final List<String> WHOLE_PAPER = new List<String>{ 'date', 'same_payday', 'duplicate' };
    // What a needed part asks for, for NeedPart.papers. The visit brief reads who each comes from off the stored rules.
    private static final List<String> STUB = new List<String>{ 'pay_stub' };
    private static final List<String> FORM = new List<String>{ 'employment_verification' };
    private static final List<String> SOCIAL_SECURITY_LETTER = new List<String>{ 'benefit_letter:SOCIAL_SECURITY' };
    private static final List<String> STUB_OR_LETTER = new List<String>{ 'pay_stub', 'benefit_letter:SOCIAL_SECURITY' };
    private static final List<String> FREQUENCY_LETTER = new List<String>{ DocumentModel.FREQUENCY_LETTER };
    private static final List<String> ZERO_INCOME_FORM = new List<String>{ DocumentModel.ZERO_INCOME_FORM };
    private static final List<String> NO_PAPER = new List<String>();
    public static final List<String> FIELD_ORDER = new List<String>{
        'employer',
        'name',
        'address',
        'payDate',
        'period',
        'gross',
        'deductions',
        'net',
        'frequency',
        'page',
        'taxYear',
        'benefitProgram',
        'letterDate',
        'benefitYear',
        'monthlyAmount',
        'note'
    };
    public static final Map<String, String> FIELD_NAMES = new Map<String, String>{
        'employer' => 'the employer',
        'name' => 'the name',
        'address' => 'the address',
        'payDate' => 'the pay date',
        'period' => 'the pay period',
        'gross' => 'the gross pay',
        'deductions' => 'the deductions total',
        'net' => 'the net pay',
        'frequency' => 'the pay frequency',
        'page' => 'the page number',
        'taxYear' => 'the tax year',
        'benefitProgram' => 'the benefit program',
        'letterDate' => 'the letter date',
        'benefitYear' => 'the benefit year',
        'monthlyAmount' => 'the monthly amount',
        'note' => 'the note'
    };
    private static final List<String> BENEFITS = new List<String>{ 'SNAP', 'TANF', 'SSI', 'LIHEAP', 'SOCIAL_SECURITY' };
    private static final Map<String, String> BENEFIT_NAMES = new Map<String, String>{
        'SNAP' => 'SNAP',
        'TANF' => 'TANF',
        'SSI' => 'SSI',
        'LIHEAP' => 'LIHEAP',
        'SOCIAL_SECURITY' => 'Social Security'
    };
    public static final List<String> NAME_REASONS = new List<String>{
        'Same person, name has changed',
        'Same person, the paper uses a longer form of the name',
        'Same person, confirmed with the household'
    };
    private static final Map<String, List<String>> CORRECTABLE = new Map<String, List<String>>{
        'pay_stub' => new List<String>{ 'gross', 'deductions', 'net', 'payDate', 'employer' },
        'w2' => new List<String>{ 'gross', 'taxYear', 'employer' },
        'benefit_letter' => new List<String>{ 'monthlyAmount', 'letterDate', 'benefitYear', 'frequency', 'benefitProgram' },
        'employment_verification' => new List<String>{ 'employer' }
    };
    /** Values income confirmation reads. */
    private static final List<String> CONFIRM_FIELDS = new List<String>{
        'name',
        'employer',
        'gross',
        'deductions',
        'net',
        'payDate',
        'frequency',
        'monthlyAmount',
        'benefitYear',
        'letterDate'
    };
    private static final Map<String, String> ISSUE_WORDS = new Map<String, String>{
        'cut_off' => 'is cut off',
        'unreadable' => 'can\'t be read',
        'on_a_later_page' => 'is on a later page'
    };

    // ------------------------------------------------------------------
    // Working state

    /** One paper with its values as used and its checks. */
    public class Work {
        public DocumentModel.Paper paper;
        public Map<String, DocumentModel.ReadValue> values = new Map<String, DocumentModel.ReadValue>();
        public List<String> invalid = new List<String>();
        /** Values a caseworker set in place of the reading. */
        public List<String> setByPerson = new List<String>();
        public List<DocumentModel.PaperCheck> checks = new List<DocumentModel.PaperCheck>();

        public String text(String field) {
            DocumentModel.ReadValue r = values.get(field);
            return r == null ? null : r.value;
        }
        public Long cents(String field) {
            String v = text(field);
            return v == null ? null : Long.valueOf(v);
        }
        public Integer whole(String field) {
            String v = text(field);
            return v == null ? null : Integer.valueOf(v);
        }
        public Date day(String field) {
            return DocumentDates.parseIso(text(field));
        }
        public String kind() {
            return paper.kind;
        }
        public String key() {
            return paper.key;
        }
    }

    /** Papers to treat as if their held checks had passed, and papers to leave out. */
    public class View {
        public Set<String> assumeGood = new Set<String>();
        public Set<String> excluded = new Set<String>();
    }

    /** An income source: a job, a person's Social Security, or a benefit paid with an amount. */
    public class Source {
        public String key;
        public String memberKey;
        public String jobKey;
        /** job, social_security or benefit. */
        public String kind;
        public List<Work> papers = new List<Work>();
    }

    public class ProgramResult {
        public DocumentModel.ProgramAnswer answer;
        public Map<String, DocumentModel.PaperAnswer> labels;
    }

    private class FormMatch {
        public Work exact;
        public Work near;
        public Boolean otherEmployer = false;
    }

    private class Confirmation {
        public Boolean allowed = false;
        public Long annual;
        public List<DocumentModel.IncomePart> parts = new List<DocumentModel.IncomePart>();
        public List<String> reasons = new List<String>();
        public List<String> notes = new List<String>();
        public Boolean byPerson = false;
    }

    private class Parts {
        public List<DocumentModel.NeedPart> items = new List<DocumentModel.NeedPart>();
    }

    private DocumentModel.Packet packet;
    private Date reviewDate;
    private List<DocumentModel.PersonAction> actions = new List<DocumentModel.PersonAction>();
    private List<Work> working = new List<Work>();
    private Date windowStart;
    private List<Source> sources = new List<Source>();
    private Map<String, ProgramResult> results = new Map<String, ProgramResult>();

    private DocumentChecker(DocumentModel.Packet packet) {
        this.packet = packet;
        this.reviewDate = packet.reviewDate;
    }

    /** Checks one household's papers. */
    public static DocumentModel.HouseholdCheck check(DocumentModel.Packet packet) {
        if (packet.reviewDate == null) {
            throw new DocumentRules.RuleException('No review date was given for this check.');
        }
        return new DocumentChecker(packet).run();
    }

    private DocumentModel.HouseholdCheck run() {
        // An action that can't apply to this packet changes nothing.
        for (DocumentModel.PersonAction a : packet.actions) {
            if (validateAction(a, packet.actions) == null) {
                actions.add(a);
            }
        }
        Integer windowDays = DocumentRules.paperRule(LIHEAP, 'pay_stub', null).windowDays;
        windowStart = DocumentDates.firstDayWithin(windowDays != null ? windowDays : DocumentPolicy.LIHEAP_WINDOW_DAYS, reviewDate);

        // Papers are worked through in a fixed order, so the order they were given in never changes a result.
        List<String> keys = new List<String>();
        Map<String, DocumentModel.Paper> byKey = new Map<String, DocumentModel.Paper>();
        for (DocumentModel.Paper p : packet.papers) {
            keys.add(p.key);
            byKey.put(p.key, p);
        }
        keys.sort();
        for (String k : keys) {
            Work w = new Work();
            w.paper = byKey.get(k);
            applyValues(w, w.paper, actions);
            w.checks = paperChecks(w);
            working.add(w);
        }
        crossChecks();
        sources = incomeSources();
        for (String program : DocumentPolicy.PROGRAM_IDS) {
            results.put(program, answerProgram(program));
        }

        DocumentModel.HouseholdCheck out = new DocumentModel.HouseholdCheck();
        out.householdRef = packet.householdRef;
        out.rulesVersion = DocumentPolicy.RULES_VERSION;
        out.reviewDate = reviewDate;
        out.replyBy = packet.replyBy;
        out.reviewDateOnRecord = packet.reviewDateOnRecord;
        for (String program : DocumentPolicy.PROGRAM_IDS) {
            out.programs.add(results.get(program).answer);
        }
        for (Work w : working) {
            Map<String, DocumentModel.PaperAnswer> byProgram = new Map<String, DocumentModel.PaperAnswer>();
            for (String program : DocumentPolicy.PROGRAM_IDS) {
                byProgram.put(program, results.get(program).labels.get(w.key()));
            }
            out.paperAnswers.put(w.key(), byProgram);
            out.paperChecks.put(w.key(), w.checks);
            DocumentModel.PaperOnFile onFile = new DocumentModel.PaperOnFile();
            onFile.key = w.key();
            onFile.description = describe(w, true);
            onFile.memberKey = w.paper.memberKey;
            onFile.recordId = w.paper.recordId;
            onFile.kind = w.kind();
            for (String field : w.values.keySet()) {
                onFile.values.put(field, w.values.get(field).value);
            }
            onFile.setByPerson = w.setByPerson;
            out.papers.add(onFile);
        }

        Confirmation c = confirm();
        out.confirmAllowed = c.allowed;
        out.confirmAnnual = c.annual;
        out.confirmParts = c.parts;
        out.confirmReasons = c.reasons;
        out.confirmNotes = c.notes;
        liheapWindow(out);
        solarYearly(out);
        out.stillNeeded = stillNeeded();
        out.noPapers = working.isEmpty();

        Boolean needsPerson = c.byPerson;
        for (DocumentModel.ProgramAnswer p : out.programs) {
            if (p.line == 1) {
                needsPerson = true;
            }
        }
        // An approval counts only while what is needed is exactly what was approved.
        if (packet.requestStatus == 'Approved' && String.isNotBlank(packet.approvedRequestKey)) {
            out.approval = packet.approvedRequestKey.equals(requestSignature(out.stillNeeded)) ? 'current' : 'stale';
        }
        // It finishes the packet only when the request was all that was left to do.
        if (needsPerson) {
            out.queue = 'Needs a person';
        } else if (c.allowed) {
            out.queue = 'Ready to confirm';
        } else if (out.approval == 'current') {
            out.queue = 'Done';
        } else {
            out.queue = 'Request needed';
        }
        // Nothing to ask the household for and nothing to confirm: a person has to look. Lead's own list is staff reference only.
        if (out.queue == 'Request needed' && !DocumentWording.hasHouseholdRequest(out)) {
            out.queue = 'Needs a person';
        }
        return out;
    }

    /**
     * Fingerprint of what is needed: each item's id, kind, text, member, job,
     * programs, parts and zero-income forms. The same items always give the
     * same fingerprint, so a changed request makes an earlier approval stale.
     */
    public static String requestSignature(List<DocumentModel.NeedItem> items) {
        List<Object> canonical = new List<Object>();
        for (DocumentModel.NeedItem i : items) {
            List<Object> parts = new List<Object>();
            for (DocumentModel.NeedPart p : i.parts) {
                List<String> dates = new List<String>();
                for (Date d : p.dates) {
                    dates.add(DocumentDates.iso(d));
                }
                parts.add(new List<Object>{ p.text, p.programs, dates });
            }
            List<Object> forms = new List<Object>();
            for (String program : DocumentPolicy.PROGRAM_IDS) {
                if (i.zeroIncomeForms.containsKey(program)) {
                    forms.add(new List<Object>{ program, i.zeroIncomeForms.get(program) });
                }
            }
            canonical.add(new List<Object>{ i.id, i.kind, i.text, i.memberKey == null ? '' : i.memberKey, i.jobKey == null ? '' : i.jobKey, i.programs, parts, forms });
        }
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(canonical))));
    }

    // ------------------------------------------------------------------
    // Small helpers

    private static String fieldName(String field) {
        String name = FIELD_NAMES.get(field);
        return name != null ? name : 'the value';
    }

    private static Boolean sameText(String a, String b) {
        if (a == null || b == null) {
            return false;
        }
        return a.trim().replaceAll('\\s+', ' ').toLowerCase().equals(b.trim().replaceAll('\\s+', ' ').toLowerCase());
    }

    private static void addDistinct(List<String> target, List<String> items) {
        for (String s : items) {
            if (!target.contains(s)) {
                target.add(s);
            }
        }
    }

    /** Program ids in the website's order. */
    private static List<String> inOrder(List<String> ids) {
        Set<String> wanted = new Set<String>(ids);
        List<String> out = new List<String>();
        for (String p : DocumentPolicy.PROGRAM_IDS) {
            if (wanted.contains(p)) {
                out.add(p);
            }
        }
        return out;
    }

    /** The name staff see in Salesforce, which for one program is not the website's short name. */
    private static String shortName(String program) {
        return DocumentPolicy.PROGRAM_DISPLAY.get(program);
    }

    private static String forPrograms(List<String> programs) {
        List<String> names = new List<String>();
        for (String p : programs) {
            names.add(shortName(p));
        }
        return DocumentDates.listWords(names);
    }

    private static DocumentModel.PaperCheck newCheck(String id, String label, String state, List<String> fields, String detail) {
        DocumentModel.PaperCheck c = new DocumentModel.PaperCheck();
        c.id = id;
        c.label = label;
        c.state = state;
        c.fields = fields;
        c.detail = detail;
        return c;
    }

    private static DocumentModel.PaperAnswer paperAnswer(String label, String reason, List<String> ruleIds, String heldBy) {
        DocumentModel.PaperAnswer a = new DocumentModel.PaperAnswer();
        a.label = label;
        a.reason = reason;
        a.ruleIds = ruleIds;
        a.heldBy = heldBy;
        return a;
    }

    private static DocumentModel.ProgramAnswer programAnswer(String program, String answer, Integer line, String reason, List<String> ruleIds) {
        DocumentModel.ProgramAnswer a = new DocumentModel.ProgramAnswer();
        a.program = program;
        a.answer = answer;
        a.line = line;
        a.reason = reason;
        a.ruleIds = ruleIds;
        return a;
    }

    /** True when a check sends its paper to a person: the values disagree, or a reading was not sure enough. */
    public static Boolean blocking(DocumentModel.PaperCheck c) {
        return c.state == 'failed' || c.state == 'unconfirmed';
    }

    /** Whether a check is about any value a program uses. Date, payday and repeated-reading clashes hold the whole paper. */
    private static Boolean touches(DocumentModel.PaperCheck c, List<String> uses) {
        if (WHOLE_PAPER.contains(c.id)) {
            return true;
        }
        for (String f : c.fields) {
            if (uses.contains(f)) {
                return true;
            }
        }
        return false;
    }

    private static Boolean touchesIncomplete(DocumentModel.PaperCheck c, List<String> uses) {
        return c.state == 'incomplete' && (c.id == 'pages' || c.fields.contains('page') || touches(c, uses));
    }

    private static Boolean hasIncomplete(Work w) {
        for (DocumentModel.PaperCheck c : w.checks) {
            if (c.state == 'incomplete') {
                return true;
            }
        }
        return false;
    }

    private static String benefitOf(Work w) {
        return w.kind() == 'benefit_letter' ? w.text('benefitProgram') : null;
    }

    private static String employerOf(Work w) {
        return w == null ? null : w.text('employer');
    }

    /** The employer as it may be shown to people: a plain name, or null. Matching uses employerOf. */
    private static String shownEmployer(Work w) {
        return DocumentWording.safeEmployer(employerOf(w));
    }

    private static Date stubDate(Work w) {
        return w.kind() == 'pay_stub' ? w.day('payDate') : null;
    }

    private static Date paperDate(Work w) {
        if (w.kind() == 'pay_stub') {
            return w.day('payDate');
        }
        if (w.kind() == 'benefit_letter') {
            return w.day('letterDate');
        }
        return null;
    }

    private static Boolean sameJob(DocumentModel.Paper a, DocumentModel.Paper b) {
        return a.memberKey == b.memberKey && a.jobKey == b.jobKey;
    }

    /** A stub with a real pay date on or before the review date. */
    private Boolean datedStub(Work w) {
        Date d = stubDate(w);
        return w.kind() == 'pay_stub' && d != null && !DocumentDates.isFuture(d, reviewDate);
    }

    private Boolean isCurrent(Work w) {
        return datedStub(w) && DocumentDates.dayNumber(stubDate(w), reviewDate) <= DocumentPolicy.CURRENT_DAYS;
    }

    private static String article(String benefitName) {
        return benefitName == 'SSI' ? 'An' : 'A';
    }

    /** "Larkspur Linen Service pay stub paid 11 Dec 2026". */
    private static String describe(Work w, Boolean withEmployer) {
        String employer = withEmployer ? shownEmployer(w) : null;
        String employerPart = employer != null ? employer + ' ' : '';
        if (w.kind() == 'pay_stub') {
            Date d = stubDate(w);
            return employerPart + 'pay stub ' + (d != null ? 'paid ' + DocumentDates.formatDate(d) : 'with no readable pay date');
        }
        if (w.kind() == 'w2') {
            Integer year = w.whole('taxYear');
            return employerPart + 'W-2' + (year != null ? ' for ' + String.valueOf(year) : '');
        }
        if (w.kind() == 'employment_verification') {
            return employerPart + 'Employment Verification Form';
        }
        String b = benefitOf(w);
        Date letterDay = w.day('letterDate');
        return (b != null ? BENEFIT_NAMES.get(b) + ' ' : 'benefit ') + 'letter' + (letterDay != null ? ' dated ' + DocumentDates.formatDate(letterDay) : '');
    }

    private static List<Work> sortedByDate(List<Work> papers, Boolean newestFirst) {
        // Sort keys are "YYYY-MM-DD|paper key"; a paper with no date sorts as the oldest.
        Map<String, Work> byKey = new Map<String, Work>();
        List<String> keys = new List<String>();
        for (Work w : papers) {
            Date d = paperDate(w);
            String k = (d != null ? DocumentDates.iso(d) : '0000-00-00') + '|' + w.key();
            keys.add(k);
            byKey.put(k, w);
        }
        keys.sort();
        List<Work> out = new List<Work>();
        if (newestFirst) {
            for (Integer i = keys.size() - 1; i >= 0; i--) {
                out.add(byKey.get(keys[i]));
            }
        } else {
            for (String k : keys) {
                out.add(byKey.get(k));
            }
        }
        return out;
    }

    // ------------------------------------------------------------------
    // Step 1: values as used, validation and checks on one paper

    /** Null when the value can stand for the field; otherwise what is wrong, in plain words. */
    public static String validateValue(String field, String value) {
        String what = DocumentDates.capitalise(fieldName(field));
        if (field == 'gross' || field == 'monthlyAmount' || field == 'deductions' || field == 'net') {
            Long n = parseLong(value);
            Boolean positive = field == 'gross' || field == 'monthlyAmount';
            if (n != null && (positive ? n > 0 : n >= 0)) {
                return null;
            }
            return positive ? what + ' must be a whole number of cents above zero.' : what + ' must be a whole number of cents, zero or more.';
        }
        if (field == 'payDate' || field == 'letterDate') {
            return DocumentDates.parseIso(value) != null ? null : what + ' must be a real date.';
        }
        if (field == 'taxYear' || field == 'benefitYear') {
            Long y = parseLong(value);
            return y != null && y >= 1900 && y <= 2100 ? null : what + ' must be a year.';
        }
        if (field == 'frequency') {
            return DocumentDates.FREQUENCIES.contains(value) ? null : what + ' must be a known pay frequency.';
        }
        if (field == 'benefitProgram') {
            return BENEFITS.contains(value) ? null : what + ' must be a known benefit.';
        }
        if (field == 'page') {
            List<Integer> page = parsePage(value);
            return page != null && page[0] >= 1 && page[0] <= page[1] ? null : what + ' must be a page of the paper.';
        }
        if (field == 'period') {
            List<String> parts = value == null ? new List<String>() : value.split('/');
            if (parts.size() == 2) {
                Date s = DocumentDates.parseIso(parts[0]);
                Date e = DocumentDates.parseIso(parts[1]);
                if (s != null && e != null && s <= e) {
                    return null;
                }
            }
            return what + ' must run between two real dates.';
        }
        return String.isNotBlank(value) ? null : what + ' must be written out.';
    }

    private static Long parseLong(String value) {
        if (value == null || !Pattern.matches('-?\\d{1,15}', value)) {
            return null;
        }
        return Long.valueOf(value);
    }

    private static List<Integer> parsePage(String value) {
        if (value == null || !Pattern.matches('\\d{1,4}/\\d{1,4}', value)) {
            return null;
        }
        List<String> parts = value.split('/');
        return new List<Integer>{ Integer.valueOf(parts[0]), Integer.valueOf(parts[1]) };
    }

    private DocumentModel.Paper paperByKey(String key) {
        for (DocumentModel.Paper p : packet.papers) {
            if (p.key == key) {
                return p;
            }
        }
        return null;
    }

    /**
     * Null when a person's action can be applied to this packet; otherwise why
     * not. Invalid actions are ignored. `others` are the other actions taken.
     */
    public String validateAction(DocumentModel.PersonAction a, List<DocumentModel.PersonAction> others) {
        if (a == null) {
            return 'Unknown action.';
        }
        if (a.kind == 'correct_value') {
            DocumentModel.Paper paper = paperByKey(a.paperKey);
            if (paper == null) {
                return 'That paper isn\'t in this household\'s papers.';
            }
            List<String> allowed = CORRECTABLE.get(paper.kind);
            if (allowed == null || !allowed.contains(a.field)) {
                return DocumentDates.capitalise(fieldName(a.field)) + ' can\'t be corrected on this paper.';
            }
            return validateValue(a.field, a.value);
        }
        if (a.kind == 'confirm_frequency') {
            Boolean hasJob = false;
            for (DocumentModel.Paper p : packet.papers) {
                if (p.memberKey == a.memberKey && p.jobKey == a.jobKey) {
                    hasJob = true;
                }
            }
            if (!hasJob) {
                return 'No papers for that job.';
            }
            String invalidFrequency = validateValue('frequency', a.value);
            if (invalidFrequency != null) {
                return invalidFrequency;
            }
            // A confirmation settles unclear wording or a doubtful reading. It can't overrule the pay dates or clear printed words.
            List<DocumentModel.PersonAction> corrections = new List<DocumentModel.PersonAction>();
            for (DocumentModel.PersonAction o : others) {
                if (o != null && o.kind == 'correct_value' && validateAction(o, new List<DocumentModel.PersonAction>()) == null) {
                    corrections.add(o);
                }
            }
            List<Date> dates = new List<Date>();
            for (DocumentModel.Paper p : packet.papers) {
                if (p.kind != 'pay_stub' || p.memberKey != a.memberKey || p.jobKey != a.jobKey) {
                    continue;
                }
                Work w = new Work();
                w.paper = p;
                applyValues(w, p, corrections);
                Date d = w.day('payDate');
                if (d != null && !DocumentDates.isFuture(d, reviewDate)) {
                    dates.add(d);
                }
                DocumentModel.ReadValue frequencyRead = w.values.get('frequency');
                String printedText = frequencyRead != null && frequencyRead.evidence != null ? frequencyRead.evidence : '';
                String named = DocumentDates.frequencyFromWords(printedText);
                if (named != null && named != 'ambiguous' && named != a.value) {
                    return 'The stub prints "' + printedText + '", which isn\'t paid ' + DocumentDates.FREQUENCY_WORDS.get(a.value) + '. Ask the employer how often they pay.';
                }
            }
            List<Date> unique = DocumentDates.uniqueSorted(dates);
            if (unique.size() > 1 && !DocumentDates.fitsFrequency(unique, a.value)) {
                return 'The pay dates ' + DocumentDates.formatDates(unique) + ' don\'t fit being paid ' + DocumentDates.FREQUENCY_WORDS.get(a.value) + '. Ask the employer how often they pay.';
            }
            return null;
        }
        if (a.kind == 'accept_name') {
            Boolean known = false;
            for (DocumentModel.Member m : packet.members) {
                if (m.key == a.memberKey) {
                    known = true;
                }
            }
            if (!known) {
                return 'That person isn\'t in this household.';
            }
            if (!NAME_REASONS.contains(a.reason)) {
                return 'Choose one of the listed reasons.';
            }
            return validateValue('name', a.value);
        }
        return 'Unknown action.';
    }

    private static DocumentModel.ReadValue copyOf(DocumentModel.ReadValue r) {
        DocumentModel.ReadValue c = new DocumentModel.ReadValue();
        c.value = r.value;
        c.evidence = r.evidence;
        c.confidence = r.confidence;
        c.issue = r.issue;
        c.conflict = r.conflict;
        return c;
    }

    private static DocumentModel.ReadValue byCaseworker(String value, DocumentModel.ReadValue before) {
        DocumentModel.ReadValue c = new DocumentModel.ReadValue();
        c.value = value;
        c.evidence = before != null && before.evidence != null ? before.evidence : '';
        c.confidence = 1;
        return c;
    }

    /** Values as used: corrections applied; unreadable, blank and impossible values set to null. */
    private static void applyValues(Work w, DocumentModel.Paper paper, List<DocumentModel.PersonAction> applied) {
        w.values = new Map<String, DocumentModel.ReadValue>();
        w.invalid = new List<String>();
        for (String key : FIELD_ORDER) {
            DocumentModel.ReadValue read = paper.fields.get(key);
            // A printed note is data. It is never used, so it is left out entirely.
            if (key == 'note' || read == null) {
                continue;
            }
            w.values.put(key, copyOf(read));
        }
        for (DocumentModel.PersonAction a : applied) {
            if (a.kind == 'correct_value' && a.paperKey == paper.key) {
                w.values.put(a.field, byCaseworker(a.value, paper.fields.get(a.field)));
                if (!w.setByPerson.contains(a.field)) {
                    w.setByPerson.add(a.field);
                }
            }
            if (a.kind == 'confirm_frequency' && paper.kind == 'pay_stub' && a.memberKey == paper.memberKey && a.jobKey == paper.jobKey) {
                w.values.put('frequency', byCaseworker(a.value, paper.fields.get('frequency')));
                if (!w.setByPerson.contains('frequency')) {
                    w.setByPerson.add('frequency');
                }
            }
        }
        for (String key : FIELD_ORDER) {
            DocumentModel.ReadValue read = w.values.get(key);
            if (read == null) {
                continue;
            }
            if (read.issue != null || String.isBlank(read.value)) {
                read.value = null;
            } else if (validateValue(key, read.value) != null) {
                w.invalid.add(key);
                read.value = null;
            }
        }
    }

    /** Values each paper must show before any program or the income figure can rely on it. */
    private static List<String> requiredFields(Work w) {
        if (w.kind() == 'pay_stub') {
            return new List<String>{ 'name', 'employer', 'payDate', 'gross', 'deductions', 'net', 'frequency' };
        }
        if (w.kind() == 'w2') {
            return new List<String>{ 'name', 'employer', 'taxYear', 'gross' };
        }
        if (w.kind() == 'employment_verification') {
            return new List<String>{ 'name', 'employer' };
        }
        List<String> required = new List<String>{ 'name', 'benefitProgram', 'letterDate' };
        String benefit = w.text('benefitProgram');
        if (benefit == 'SOCIAL_SECURITY') {
            required.addAll(new List<String>{ 'monthlyAmount', 'frequency', 'benefitYear' });
        } else if (benefit == 'SSI' || benefit == 'TANF') {
            required.addAll(new List<String>{ 'monthlyAmount', 'frequency' });
        }
        return required;
    }

    private DocumentModel.PersonAction nameAccepted(String memberKey, String name) {
        for (DocumentModel.PersonAction a : actions) {
            if (a.kind == 'accept_name' && a.memberKey == memberKey && sameText(a.value, name)) {
                return a;
            }
        }
        return null;
    }

    private Boolean frequencySettled(DocumentModel.Paper paper) {
        for (DocumentModel.PersonAction a : actions) {
            if (a.kind == 'confirm_frequency' && a.memberKey == paper.memberKey && a.jobKey == paper.jobKey) {
                return true;
            }
        }
        return false;
    }

    private List<DocumentModel.PaperCheck> paperChecks(Work w) {
        List<DocumentModel.PaperCheck> checks = new List<DocumentModel.PaperCheck>();
        DocumentModel.Member member = null;
        for (DocumentModel.Member m : packet.members) {
            if (m.key == w.paper.memberKey) {
                member = m;
            }
        }
        String readName = w.text('name');

        if (readName != null) {
            if (member == null) {
                checks.add(newCheck('name', 'Name matches the household member', 'failed', new List<String>{ 'name' }, 'The paper is filed under someone who isn\'t listed with the household\'s papers.'));
            } else {
                List<DocumentModel.Difference> differences = new List<DocumentModel.Difference>();
                if (!sameText(readName, member.name)) {
                    differences.add(difference('Name', readName, member.name));
                }
                String readAddress = w.text('address');
                if (!differences.isEmpty() && readAddress != null && !sameText(readAddress, packet.recordAddress)) {
                    differences.add(difference('Address', readAddress, packet.recordAddress));
                }
                DocumentModel.PersonAction accepted = nameAccepted(w.paper.memberKey, readName);
                String state = differences.isEmpty() ? 'passed' : (accepted != null ? 'settled' : 'failed');
                String detail = null;
                if (!differences.isEmpty()) {
                    detail = accepted != null ? 'Accepted by a caseworker: ' + accepted.reason : 'The name differs from the record.';
                }
                DocumentModel.PaperCheck nameCheck = newCheck('name', 'Name matches the household member', state, new List<String>{ 'name' }, detail);
                nameCheck.differences = differences;
                checks.add(nameCheck);
            }
        }

        // Required values that are missing, and any value the paper hides.
        List<String> required = requiredFields(w);
        List<String> missing = new List<String>();
        List<String> conflicting = new List<String>();
        for (String k : FIELD_ORDER) {
            DocumentModel.ReadValue read = w.values.get(k);
            if (read != null && read.conflict) {
                conflicting.add(k);
                continue;
            }
            if (k == 'note' || w.invalid.contains(k)) {
                continue;
            }
            if ((read != null && read.issue != null) || (required.contains(k) && w.text(k) == null)) {
                missing.add(k);
            }
        }
        if (!missing.isEmpty()) {
            Boolean unchecked = w.kind() == 'pay_stub' && (missing.contains('deductions') || missing.contains('net')) && !missing.contains('gross');
            List<String> words = new List<String>();
            for (String k : missing) {
                DocumentModel.ReadValue read = w.values.get(k);
                String issue = read != null ? read.issue : null;
                words.add(fieldName(k) + ' ' + (issue != null && ISSUE_WORDS.containsKey(issue) ? ISSUE_WORDS.get(issue) : 'wasn\'t read'));
            }
            List<String> fields = new List<String>(missing);
            if (unchecked) {
                fields.add('gross');
            }
            checks.add(newCheck('complete', 'Every value can be read', 'incomplete', fields, DocumentDates.capitalise(String.join(words, '; ')) + (unchecked ? ', so the gross pay can\'t be checked against it' : '')));
        }

        if (!w.invalid.isEmpty()) {
            Boolean arithmetic = w.kind() == 'pay_stub' && (w.invalid.contains('deductions') || w.invalid.contains('net'));
            List<String> fields = new List<String>(w.invalid);
            if (arithmetic && !w.invalid.contains('gross')) {
                fields.add('gross');
            }
            List<String> names = new List<String>();
            for (String k : w.invalid) {
                names.add(fieldName(k));
            }
            Boolean several = w.invalid.size() > 1;
            checks.add(newCheck('valid', 'Every value is possible', 'failed', fields, DocumentDates.capitalise(DocumentDates.listWords(names)) + ' as read ' + (several ? 'aren\'t' : 'isn\'t') + ' possible. A person enters ' + (several ? 'them' : 'it') + ' from the paper.'));
        }

        // Saved readings of this paper that disagree. None is picked, and the whole paper waits for a person.
        if (!conflicting.isEmpty()) {
            List<String> names = new List<String>();
            for (String k : conflicting) {
                names.add(fieldName(k));
            }
            checks.add(newCheck('duplicate', 'Each value was read once', 'failed', conflicting, 'This paper has different readings saved for ' + DocumentDates.listWords(names) + '. A person checks the paper.'));
        }

        // Values the reader wasn't sure of. A reading with no confidence counts as unsure.
        List<String> unsure = new List<String>();
        for (String k : required) {
            DocumentModel.ReadValue read = w.values.get(k);
            if (read == null || read.value == null || (read.confidence != null && read.confidence >= DocumentPolicy.MIN_CONFIDENCE)) {
                continue;
            }
            if (k == 'name' && readName != null && nameAccepted(w.paper.memberKey, readName) != null) {
                continue;
            }
            unsure.add(k);
        }
        if (!unsure.isEmpty()) {
            List<String> names = new List<String>();
            for (String k : unsure) {
                names.add(fieldName(k));
            }
            checks.add(newCheck('confidence', 'Every value was read with confidence', 'unconfirmed', unsure, 'The reader wasn\'t sure of ' + DocumentDates.listWords(names) + '. A person checks it against the paper.'));
        }

        // Dates after the review date.
        Date d = paperDate(w);
        Integer taxYear = w.kind() == 'w2' ? w.whole('taxYear') : null;
        if ((d != null && DocumentDates.isFuture(d, reviewDate)) || (taxYear != null && taxYear > reviewDate.year())) {
            String dateField = w.kind() == 'w2' ? 'taxYear' : (w.kind() == 'pay_stub' ? 'payDate' : 'letterDate');
            String detail = d != null
                ? 'Dated ' + DocumentDates.formatDate(d) + ', after the review date of ' + DocumentDates.formatDate(reviewDate) + '. A person checks it, and it doesn\'t count toward any total.'
                : 'The W-2 is for ' + String.valueOf(taxYear) + ', after the review date. A person checks it.';
            checks.add(newCheck('date', 'Dated on or before the review date', 'failed', new List<String>{ dateField }, detail));
        }

        if (w.kind() != 'pay_stub') {
            return checks;
        }

        List<Integer> page = parsePage(w.text('page'));
        if (page != null && page[0] < page[1]) {
            checks.add(newCheck('pages', 'Every page is here', 'incomplete', new List<String>{ 'page' }, 'Only page ' + page[0] + ' of ' + page[1] + ' is here'));
        }

        Long gross = w.cents('gross');
        Long deductions = w.cents('deductions');
        Long net = w.cents('net');
        List<String> sums = new List<String>{ 'gross', 'deductions', 'net' };
        if (gross == null || deductions == null || net == null) {
            checks.add(newCheck('arithmetic', 'Gross minus deductions equals net', 'not_checked', sums, 'A value is missing, so gross minus deductions can\'t be checked.'));
        } else if (gross - deductions == net) {
            checks.add(newCheck('arithmetic', 'Gross minus deductions equals net', 'passed', sums, DocumentDates.formatCents(gross) + ' - ' + DocumentDates.formatCents(deductions) + ' = ' + DocumentDates.formatCents(net)));
        } else {
            checks.add(newCheck('arithmetic', 'Gross minus deductions equals net', 'failed', sums, 'Gross minus deductions doesn\'t equal net. ' + DocumentDates.formatCents(gross) + ' - ' + DocumentDates.formatCents(deductions) + ' = ' + DocumentDates.formatCents(gross - deductions) + ', but net is ' + DocumentDates.formatCents(net) + '.'));
        }

        String frequency = w.text('frequency');
        DocumentModel.ReadValue frequencyRead = w.values.get('frequency');
        String wording = frequencyRead != null && frequencyRead.evidence != null ? frequencyRead.evidence.trim() : '';
        String named = String.isNotBlank(wording) ? DocumentDates.frequencyFromWords(wording) : null;
        List<String> frequencyField = new List<String>{ 'frequency' };
        String label = 'Printed pay frequency agrees with the reading';
        if (frequency == null) {
            checks.add(newCheck('frequency_wording', label, 'not_checked', frequencyField, 'The pay frequency wasn\'t read.'));
        } else if (String.isBlank(wording)) {
            checks.add(newCheck('frequency_wording', label, 'not_checked', frequencyField, 'No printed pay frequency was read, so the reading is used as is.'));
        } else if (named != null && named != 'ambiguous') {
            if (named == frequency) {
                checks.add(newCheck('frequency_wording', label, 'passed', frequencyField, null));
            } else {
                String quoted = DocumentWording.quotedFrequency(wording);
                checks.add(newCheck('frequency_wording', label, 'failed', frequencyField, 'The paper says ' + (quoted != null ? quoted : 'paid ' + DocumentDates.FREQUENCY_WORDS.get(named)) + ', but it was read as paid ' + DocumentDates.FREQUENCY_WORDS.get(frequency) + '. A person confirms it.'));
            }
        } else if (frequencySettled(w.paper)) {
            checks.add(newCheck('frequency_wording', label, 'settled', frequencyField, 'Confirmed by a caseworker.'));
        } else {
            // Quoted only when it is nothing but pay-schedule words; other printed text is never repeated.
            String quoted = DocumentWording.quotedFrequency(wording);
            String unclear = named == 'ambiguous'
                ? (quoted != null ? quoted : 'The printed pay frequency') + ' can mean twice a month or every two months. A person confirms it.'
                : (quoted != null ? 'The paper says ' + quoted + ', which' : 'What the paper prints there') + ' doesn\'t name a pay frequency. A person confirms it.';
            checks.add(newCheck('frequency_wording', label, 'unconfirmed', frequencyField, unclear));
        }
        return checks;
    }

    private static DocumentModel.Difference difference(String label, String onPaper, String onRecord) {
        DocumentModel.Difference d = new DocumentModel.Difference();
        d.label = label;
        d.onPaper = onPaper;
        d.onRecord = onRecord;
        return d;
    }

    // ------------------------------------------------------------------
    // Checks that compare papers

    /** A value two papers can be compared on: readable and read with confidence. Employers by their plain key. */
    private static String comparable(Work w, String field) {
        DocumentModel.ReadValue read = w.values.get(field);
        if (read == null || read.value == null || read.confidence == null || read.confidence < DocumentPolicy.MIN_CONFIDENCE) {
            return null;
        }
        return field == 'employer' ? DocumentDates.employerKey(read.value) : read.value;
    }

    private static DocumentModel.PaperCheck clashCheck(String detail) {
        return newCheck('same_payday', 'One paper for each payday', 'failed', new List<String>{ 'payDate', 'letterDate', 'gross', 'monthlyAmount' }, detail);
    }

    /**
     * Two papers for one payday or one letter date, and more than one Social
     * Security letter for one person, go to a person. The website counts an
     * identical copy once and uses the newest letter; this port does not.
     */
    private void crossChecks() {
        Map<String, List<Work>> groups = new Map<String, List<Work>>();
        List<String> keyOrder = new List<String>();
        Map<String, List<Work>> socialSecurity = new Map<String, List<Work>>();
        List<String> memberKeys = new List<String>();
        for (Work w : working) {
            String k = null;
            Date d = paperDate(w);
            if (w.kind() == 'pay_stub' && d != null) {
                k = 'stub|' + w.paper.memberKey + '|' + w.paper.jobKey + '|' + DocumentDates.iso(d);
            } else if (w.kind() == 'benefit_letter' && d != null && benefitOf(w) != null) {
                k = 'letter|' + w.paper.memberKey + '|' + benefitOf(w) + '|' + DocumentDates.iso(d);
            }
            if (k != null) {
                if (!groups.containsKey(k)) {
                    groups.put(k, new List<Work>());
                    keyOrder.add(k);
                }
                groups.get(k).add(w);
            }
            if (benefitOf(w) == 'SOCIAL_SECURITY' && d != null && !DocumentDates.isFuture(d, reviewDate)) {
                if (!socialSecurity.containsKey(w.paper.memberKey)) {
                    socialSecurity.put(w.paper.memberKey, new List<Work>());
                    memberKeys.add(w.paper.memberKey);
                }
                socialSecurity.get(w.paper.memberKey).add(w);
            }
        }
        for (String k : keyOrder) {
            List<Work> same = groups.get(k);
            if (same.size() < 2) {
                continue;
            }
            for (Work w : same) {
                String what = w.kind() == 'pay_stub' ? 'Two pay stubs from this job dated ' : 'Two letters for this benefit dated ';
                w.checks.add(clashCheck(what + DocumentDates.formatDate(paperDate(w)) + ' are here. This Salesforce version does not pick a copy, so a person checks them.'));
            }
        }
        for (String member : memberKeys) {
            List<Work> letters = socialSecurity.get(member);
            Set<Date> dates = new Set<Date>();
            for (Work w : letters) {
                dates.add(paperDate(w));
            }
            if (dates.size() < 2) {
                continue;
            }
            for (Work w : letters) {
                w.checks.add(clashCheck('More than one Social Security letter for this person. This Salesforce version does not pick the newest, so a person checks which is current.'));
            }
        }

        // The same stub filed under two jobs would be counted twice.
        Map<String, List<Work>> sameStub = new Map<String, List<Work>>();
        List<String> stubOrder = new List<String>();
        for (Work w : working) {
            if (w.kind() != 'pay_stub') {
                continue;
            }
            List<String> values = new List<String>();
            for (String f : new List<String>{ 'payDate', 'employer', 'gross', 'deductions', 'net' }) {
                values.add(comparable(w, f));
            }
            if (values.contains(null)) {
                continue;
            }
            String k = w.paper.memberKey + '|' + String.join(values, '|');
            if (!sameStub.containsKey(k)) {
                sameStub.put(k, new List<Work>());
                stubOrder.add(k);
            }
            sameStub.get(k).add(w);
        }
        for (String k : stubOrder) {
            List<Work> same = sameStub.get(k);
            Set<String> jobs = new Set<String>();
            for (Work w : same) {
                jobs.add(w.paper.jobKey == null ? '' : w.paper.jobKey);
            }
            if (same.size() < 2 || jobs.size() < 2) {
                continue;
            }
            for (Work w : same) {
                w.checks.add(clashCheck('The same pay stub, paid ' + DocumentDates.formatDate(stubDate(w)) + ', is filed under two jobs. A person checks which job it belongs to.'));
            }
        }

        // Pay dates against the pay frequency, per job.
        for (Work w : working) {
            if (w.kind() != 'pay_stub') {
                continue;
            }
            String frequency = w.text('frequency');
            List<Date> dates = new List<Date>();
            for (Work s : working) {
                if (datedStub(s) && sameJob(s.paper, w.paper)) {
                    dates.add(stubDate(s));
                }
            }
            dates = DocumentDates.uniqueSorted(dates);
            List<String> frequencyField = new List<String>{ 'frequency' };
            String label = 'Pay frequency fits the gaps between pay dates';
            if (frequency == null) {
                w.checks.add(newCheck('frequency_gaps', label, 'not_checked', frequencyField, 'The pay frequency wasn\'t read.'));
            } else if (dates.size() < 2) {
                w.checks.add(newCheck('frequency_gaps', label, 'not_checked', frequencyField, 'Only one pay date, so there are no gaps to compare.'));
            } else if (DocumentDates.fitsFrequency(dates, frequency)) {
                w.checks.add(newCheck('frequency_gaps', label, 'passed', frequencyField, 'Paid ' + DocumentDates.FREQUENCY_WORDS.get(frequency) + ' on ' + DocumentDates.formatDates(dates)));
            } else {
                w.checks.add(newCheck('frequency_gaps', label, 'failed', frequencyField, 'Read as paid ' + DocumentDates.FREQUENCY_WORDS.get(frequency) + ', but the pay dates ' + DocumentDates.formatDates(dates) + ' don\'t fit that. A person confirms the pay frequency.'));
            }
        }
    }

    // ------------------------------------------------------------------
    // Step 2: how each program labels each paper

    /** The rule a program applies to this paper, or null when a letter names no benefit. */
    private DocumentRules.Rule ruleFor(Work w, String program) {
        if (w.kind() == 'benefit_letter' && benefitOf(w) == null) {
            return null;
        }
        return DocumentRules.paperRule(program, w.kind(), benefitOf(w));
    }

    private static DocumentModel.PaperCheck firstBlocking(Work w) {
        for (DocumentModel.PaperCheck c : w.checks) {
            if (blocking(c)) {
                return c;
            }
        }
        return null;
    }

    /** The check that sends this paper to a person for this program, if any. */
    private DocumentModel.PaperCheck holdFor(Work w, String program) {
        DocumentRules.Rule rule = ruleFor(w, program);
        if (rule == null) {
            return firstBlocking(w);
        }
        if (rule.outcome == 'not_used' || rule.outcome == 'refused' || rule.outcome == 'ask') {
            return null;
        }
        for (DocumentModel.PaperCheck c : w.checks) {
            if (blocking(c) && touches(c, rule.uses)) {
                return c;
            }
        }
        return null;
    }

    /** Usable for counting toward Lead's terms: complete and not held for that program. */
    private Boolean good(Work w, String program, View view) {
        if (view.excluded.contains(w.key())) {
            return false;
        }
        DocumentRules.Rule rule = ruleFor(w, program);
        if (rule == null) {
            return false;
        }
        for (DocumentModel.PaperCheck c : w.checks) {
            if (touchesIncomplete(c, rule.uses) || (c.id == 'date' && blocking(c))) {
                return false;
            }
        }
        return holdFor(w, program) == null || view.assumeGood.contains(w.key());
    }

    /** The job's pay frequency when nothing about it is in doubt; otherwise null. */
    private String settledFrequency(DocumentModel.Paper paper) {
        List<Work> stubs = new List<Work>();
        for (Work w : working) {
            if (datedStub(w) && sameJob(w.paper, paper)) {
                stubs.add(w);
            }
        }
        if (stubs.isEmpty()) {
            return null;
        }
        Work latest = sortedByDate(stubs, true)[0];
        for (DocumentModel.PaperCheck c : latest.checks) {
            if (c.fields.contains('frequency') && (blocking(c) || c.state == 'incomplete')) {
                return null;
            }
        }
        return latest.text('frequency');
    }

    /** Lead's run: good stubs from the newest stub's employer, in a row by the settled frequency. Index 0 is the run. */
    private Integer leadRun(DocumentModel.Paper paper, String program, View view, List<String> employerOut) {
        List<Work> stubs = new List<Work>();
        for (Work w : working) {
            if (w.kind() == 'pay_stub' && sameJob(w.paper, paper) && datedStub(w) && good(w, program, view)) {
                stubs.add(w);
            }
        }
        stubs = sortedByDate(stubs, false);
        String employer = stubs.isEmpty() ? null : employerOf(stubs[stubs.size() - 1]);
        employerOut.add(employer);
        List<Date> dates = new List<Date>();
        for (Work w : stubs) {
            if (DocumentDates.sameEmployer(employerOf(w), employer)) {
                dates.add(stubDate(w));
            }
        }
        if (dates.isEmpty()) {
            return 0;
        }
        String frequency = settledFrequency(paper);
        return frequency != null ? DocumentDates.runByFrequency(dates, frequency) : DocumentDates.runEndingAtLatest(dates);
    }

    /** The job's Employment Verification Form when complete, unheld and naming the employer. */
    private FormMatch goodForm(DocumentModel.Paper paper, String employer, String program, View view) {
        List<Work> forms = new List<Work>();
        for (Work w : working) {
            if (w.kind() == 'employment_verification' && sameJob(w.paper, paper) && good(w, program, view)) {
                forms.add(w);
            }
        }
        FormMatch result = new FormMatch();
        for (Work w : forms) {
            if (employer == null || DocumentDates.sameEmployer(employerOf(w), employer)) {
                result.exact = w;
                break;
            }
        }
        if (result.exact == null) {
            for (Work w : forms) {
                if (DocumentDates.nearEmployer(employerOf(w), employer)) {
                    result.near = w;
                    break;
                }
            }
        }
        result.otherEmployer = result.exact == null && result.near == null && !forms.isEmpty();
        return result;
    }

    private DocumentModel.PaperAnswer labelPaper(Work w, String program, View view) {
        Boolean assumed = view.assumeGood.contains(w.key());
        DocumentRules.Rule rule = ruleFor(w, program);
        if (rule == null) {
            DocumentModel.PaperCheck letterHold = holdFor(w, program);
            if (letterHold != null && !assumed) {
                return paperAnswer('ask', letterHold.detail != null ? letterHold.detail : 'A person checks this paper.', new List<String>(), letterHold.id);
            }
            return paperAnswer('more_needed', 'The letter\'s benefit program can\'t be read, so no rule applies yet.', new List<String>(), null);
        }
        List<String> ruleIds = new List<String>{ rule.id };
        ruleIds.addAll(rule.alsoCites);
        if (rule.outcome == 'not_used') {
            return paperAnswer('not_used', rule.reason, ruleIds, null);
        }
        if (rule.outcome == 'refused') {
            return paperAnswer('not_usable', rule.reason, ruleIds, null);
        }
        if (rule.outcome == 'ask') {
            return paperAnswer('ask', rule.reason, ruleIds, null);
        }
        DocumentModel.PaperCheck held = holdFor(w, program);
        if (held != null && !assumed) {
            return paperAnswer('ask', held.detail != null ? held.detail : 'A person checks this paper.', ruleIds, held.id);
        }
        if (rule.outcome == 'supporting') {
            return paperAnswer('supporting', rule.reason, ruleIds, null);
        }
        if (rule.outcome == 'more_needed') {
            return paperAnswer('more_needed', rule.reason, ruleIds, null);
        }
        return accepted(w, program, rule, view, ruleIds);
    }

    private DocumentModel.PaperAnswer accepted(Work w, String program, DocumentRules.Rule rule, View view, List<String> ruleIds) {
        DocumentModel.PaperCheck incomplete = null;
        for (DocumentModel.PaperCheck c : w.checks) {
            if (touchesIncomplete(c, rule.uses)) {
                incomplete = c;
                break;
            }
        }
        Date d = paperDate(w);
        Integer reviewYear = reviewDate.year();

        if (rule.hasAge()) {
            if (d == null) {
                return paperAnswer('more_needed', incomplete != null ? incomplete.detail + '.' : 'The date can\'t be read.', ruleIds, null);
            }
            Integer n = DocumentDates.dayNumber(d, reviewDate);
            Integer band = null;
            for (Integer i = 0; i < rule.ageDays.size(); i++) {
                if (n <= rule.ageDays[i]) {
                    band = i;
                    break;
                }
            }
            String label = band != null ? rule.ageLabels[band] : rule.ageOtherwise;
            if (label != 'usable') {
                String what = w.kind() == 'pay_stub' ? 'Pay stub paid' : 'Dated';
                String limitText = band != null
                    ? 'outside the last ' + String.valueOf(rule.windowDays != null ? rule.windowDays : rule.ageDays[0]) + ' days'
                    : 'older than ' + String.valueOf(rule.ageDays[rule.ageDays.size() - 1]) + ' days';
                String note = rule.ageAssumption != null ? ' ' + rule.ageAssumption : '';
                return paperAnswer(label, what + ' ' + DocumentDates.formatDate(d) + ', ' + DocumentDates.daysBetween(d, reviewDate) + ' days ago: ' + limitText + '.' + note, ruleIds, null);
            }
        }
        if (incomplete != null) {
            return paperAnswer('more_needed', incomplete.detail + '.', ruleIds, null);
        }

        if (rule.calendarYear) {
            Integer year = w.whole('benefitYear');
            if (year != reviewYear) {
                return paperAnswer('not_usable', year == null ? 'The statement doesn\'t say which year it covers.' : 'The statement covers ' + String.valueOf(year) + ', not ' + String.valueOf(reviewYear) + '.', ruleIds, null);
            }
        }

        if (rule.hasYearly() && w.kind() == 'pay_stub') {
            String frequency = w.text('frequency');
            if (frequency == null || !rule.perYear.containsKey(frequency)) {
                return paperAnswer(rule.yearlyOtherwise, 'Paid ' + (frequency != null ? DocumentDates.FREQUENCY_WORDS.get(frequency) : 'on an unknown schedule') + '. The guidance has no method for this pay frequency.', ruleIds, null);
            }
        }

        if (rule.consecutiveMin != null) {
            List<String> employerOut = new List<String>();
            Integer run = leadRun(w.paper, program, view, employerOut);
            String employer = employerOut[0];
            FormMatch f = goodForm(w.paper, employer, program, view);
            Integer minimum = rule.consecutiveMin;
            if (rule.consecutiveNeedsForm && f.near != null && run >= minimum) {
                return nearForm(f.near, employer, ruleIds);
            }
            List<String> shortfalls = new List<String>();
            if (run < minimum) {
                shortfalls.add(run == 0 ? 'no usable pay stubs in a row yet, of the ' + DocumentDates.count(minimum) + ' needed' : DocumentDates.count(run) + ' of ' + DocumentDates.count(minimum) + ' pay stubs in a row');
            }
            if (rule.consecutiveNeedsForm && f.exact == null) {
                shortfalls.add(f.otherEmployer ? 'the Employment Verification Form names a different employer' : 'no Employment Verification Form');
            }
            if (!shortfalls.isEmpty()) {
                return paperAnswer('more_needed', DocumentDates.capitalise(String.join(shortfalls, ', and ')) + '.', ruleIds, null);
            }
        }

        if (rule.pastYearsCount != null) {
            Integer lastYear = reviewYear - 1;
            List<Integer> years = new List<Integer>();
            for (Integer i = 0; i < rule.pastYearsCount; i++) {
                years.add(lastYear - i);
            }
            // Early in the year last year's W-2 may not exist yet, and the published rule doesn't say which years count then.
            Boolean open = DocumentDates.w2MayBePending(reviewDate, DocumentPolicy.W2_ISSUE_MONTH);
            Boolean unreadYear = false;
            Map<Integer, List<Work>> byYear = new Map<Integer, List<Work>>();
            for (Integer i = 0; i <= rule.pastYearsCount; i++) {
                byYear.put(lastYear - i, new List<Work>());
            }
            for (Work x : working) {
                if (x.kind() != 'w2' || !sameJob(x.paper, w.paper)) {
                    continue;
                }
                Integer y = x.whole('taxYear');
                open = open && y != lastYear;
                unreadYear = unreadYear || y == null;
                if (byYear.containsKey(y) && good(x, program, view)) {
                    byYear.get(y).add(x);
                }
            }
            if (open) {
                if (unreadYear) {
                    return paperAnswer('more_needed', 'A W-2 for this job has no readable tax year. A clear copy is needed to tell which years are here.', ruleIds, null);
                }
                List<Integer> older = new List<Integer>();
                List<String> missing = new List<String>();
                for (Integer y : years) {
                    older.add(y - 1);
                    if (y != lastYear && byYear.get(y).isEmpty()) {
                        missing.add(String.valueOf(y));
                    }
                }
                if (byYear.get(older[older.size() - 1]).isEmpty()) {
                    Integer n = missing.size() + 1;
                    return paperAnswer('more_needed', DocumentDates.capitalise(DocumentDates.count(n)) + ' more ' + (n == 1 ? 'W-2 is' : 'W-2s are') + ' needed, whichever years count: ' + String.join(years, ' and ') + ', or ' + String.join(older, ' and ') + '.', ruleIds, null);
                }
                if (!missing.isEmpty()) {
                    return paperAnswer('more_needed', 'A W-2 for ' + String.join(missing, ' and ') + ' is also needed.', ruleIds, null);
                }
                // The older years are all here. They still have to pass the checks below before a person is asked.
                years = older;
            }
            List<String> missingYears = new List<String>();
            for (Integer y : years) {
                if (byYear.get(y).isEmpty()) {
                    missingYears.add(String.valueOf(y));
                }
            }
            if (!missingYears.isEmpty()) {
                return paperAnswer('more_needed', 'A W-2 for ' + String.join(missingYears, ' and ') + ' is also needed.', ruleIds, null);
            }
            List<String> yearWords = new List<String>();
            for (Integer y : years) {
                yearWords.add(String.valueOf(y));
            }
            // Any one employer with a W-2 for every year, whatever else is here.
            String employer = null;
            if (rule.pastYearsSameEmployer) {
                for (Work firstW2 : byYear.get(years[0])) {
                    Boolean everyYear = true;
                    for (Integer y : years) {
                        Boolean found = false;
                        for (Work x : byYear.get(y)) {
                            if (DocumentDates.sameEmployer(employerOf(x), employerOf(firstW2))) {
                                found = true;
                            }
                        }
                        everyYear = everyYear && found;
                    }
                    if (everyYear) {
                        employer = employerOf(firstW2);
                        break;
                    }
                }
                if (employer == null) {
                    for (Work firstW2 : byYear.get(years[0])) {
                        Boolean closeEnough = true;
                        for (Integer i = 1; i < years.size(); i++) {
                            Boolean found = false;
                            for (Work x : byYear.get(years[i])) {
                                if (DocumentDates.nearEmployer(employerOf(firstW2), employerOf(x))) {
                                    found = true;
                                }
                            }
                            closeEnough = closeEnough && found;
                        }
                        if (closeEnough) {
                            return paperAnswer('ask', 'The ' + String.join(yearWords, ' and ') + ' W-2s name employers that are close but not the same. A person checks they are one employer.', ruleIds, null);
                        }
                    }
                    if (open) {
                        return paperAnswer('more_needed', 'The ' + String.join(yearWords, ' and ') + ' W-2s are from different employers, so one more is needed, whichever years count.', ruleIds, null);
                    }
                    return paperAnswer('not_usable', 'The ' + String.join(yearWords, ' and ') + ' W-2s are from different employers.', ruleIds, null);
                }
            } else {
                employer = employerOf(byYear.get(years[0])[0]);
            }
            FormMatch f = goodForm(w.paper, employer, program, view);
            if (rule.pastYearsNeedsForm && f.exact == null && f.near != null) {
                return nearForm(f.near, employer, ruleIds);
            }
            if (rule.pastYearsNeedsForm && f.exact == null) {
                return paperAnswer('more_needed', f.otherEmployer ? 'The Employment Verification Form names a different employer.' : 'No Employment Verification Form.', ruleIds, null);
            }
            if (open) {
                DocumentModel.PaperAnswer question = paperAnswer('ask', 'The rule asks for W-2s for the past ' + DocumentDates.count(years.size()) + ' years. No ' + String.valueOf(lastYear) + ' W-2 is here, and employers have until the end of January to issue it. A person decides which years count.', ruleIds, null);
                question.ruleOpen = true;
                return question;
            }
        }

        return paperAnswer('usable', rule.reason, ruleIds, null);
    }

    private static DocumentModel.PaperAnswer nearForm(Work form, String employer, List<String> ruleIds) {
        String onForm = shownEmployer(form);
        String onPapers = DocumentWording.safeEmployer(employer);
        String names = onForm != null && onPapers != null ? onForm + ', close to ' + onPapers : 'an employer close to the one on the pay papers';
        return paperAnswer('ask', 'The Employment Verification Form names ' + names + ' but not the same. A person checks it is the same employer.', ruleIds, null);
    }

    // ------------------------------------------------------------------
    // Step 3: one answer per program

    private List<Source> incomeSources() {
        Map<String, Source> byKey = new Map<String, Source>();
        List<String> keyOrder = new List<String>();
        for (Work w : working) {
            String benefit = benefitOf(w);
            if (w.kind() == 'benefit_letter' && benefit != 'SOCIAL_SECURITY' && benefit != 'SSI' && benefit != 'TANF') {
                continue;
            }
            String kind = w.kind() != 'benefit_letter' ? 'job' : (benefit == 'SOCIAL_SECURITY' ? 'social_security' : 'benefit');
            String key = kind == 'job'
                ? w.paper.memberKey + ':' + (w.paper.jobKey != null ? w.paper.jobKey : 'job')
                : w.paper.memberKey + ':' + kind + ':' + benefit;
            Source s = byKey.get(key);
            if (s == null) {
                s = new Source();
                s.key = key;
                s.memberKey = w.paper.memberKey;
                s.jobKey = kind == 'job' ? w.paper.jobKey : null;
                s.kind = kind;
                byKey.put(key, s);
                keyOrder.add(key);
            }
            s.papers.add(w);
        }
        // A job documented only by the Employment Verification Form shows no income yet.
        List<Source> out = new List<Source>();
        for (String key : keyOrder) {
            Source s = byKey.get(key);
            for (Work w : s.papers) {
                if (w.kind() != 'employment_verification') {
                    out.add(s);
                    break;
                }
            }
        }
        return out;
    }

    /** Everyone the papers must cover: the people listed with them, and anyone a paper is filed under. */
    private List<DocumentModel.Member> people(List<Source> sourceList) {
        List<DocumentModel.Member> out = new List<DocumentModel.Member>();
        Set<String> seen = new Set<String>();
        for (DocumentModel.Member m : packet.members) {
            if (!seen.contains(m.key)) {
                seen.add(m.key);
                out.add(m);
            }
        }
        for (Source s : sourceList) {
            if (!seen.contains(s.memberKey)) {
                seen.add(s.memberKey);
                out.add(new DocumentModel.Member(s.memberKey, 'a person not listed'));
            }
        }
        return out;
    }

    private DocumentModel.Member person(String memberKey) {
        for (DocumentModel.Member m : packet.members) {
            if (m.key == memberKey) {
                return m;
            }
        }
        return new DocumentModel.Member(memberKey, 'a person not listed');
    }

    /** The job's employer now: newest stub, else the form, else the latest W-2. */
    private String currentEmployer(Source source) {
        List<Work> stubs = new List<Work>();
        Work formPaper = null;
        Work latestW2 = null;
        Work firstNamed = null;
        for (Work w : source.papers) {
            if (employerOf(w) == null) {
                continue;
            }
            if (firstNamed == null) {
                firstNamed = w;
            }
            if (w.kind() == 'pay_stub' && datedStub(w)) {
                stubs.add(w);
            }
            if (formPaper == null && w.kind() == 'employment_verification') {
                formPaper = w;
            }
            if (w.kind() == 'w2') {
                Integer year = w.whole('taxYear');
                Integer best = latestW2 == null ? null : latestW2.whole('taxYear');
                if (latestW2 == null || (year != null ? year : 0) > (best != null ? best : 0)) {
                    latestW2 = w;
                }
            }
        }
        Work latest = !stubs.isEmpty() ? sortedByDate(stubs, true)[0] : (formPaper != null ? formPaper : (latestW2 != null ? latestW2 : firstNamed));
        return employerOf(latest);
    }

    /** The pay frequency as read from the job's newest dated stub. */
    private String jobFrequency(Source source) {
        List<Work> stubs = new List<Work>();
        for (Work w : source.papers) {
            if (datedStub(w)) {
                stubs.add(w);
            }
        }
        return stubs.isEmpty() ? null : sortedByDate(stubs, true)[0].text('frequency');
    }

    private List<Date> windowPaydays(Source source, Set<String> excluded) {
        String frequency = jobFrequency(source);
        List<Date> dates = new List<Date>();
        for (Work w : source.papers) {
            if (datedStub(w) && !excluded.contains(w.key())) {
                dates.add(stubDate(w));
            }
        }
        if (frequency == null || dates.isEmpty()) {
            return null;
        }
        return DocumentDates.expectedPaydays(dates, frequency, windowStart, reviewDate);
    }

    private Map<String, DocumentModel.PaperAnswer> labelsFor(String program, View view) {
        Map<String, DocumentModel.PaperAnswer> labels = new Map<String, DocumentModel.PaperAnswer>();
        for (Work w : working) {
            labels.put(w.key(), labelPaper(w, program, view));
        }
        return labels;
    }

    private static String labelOf(Map<String, DocumentModel.PaperAnswer> labels, Work w) {
        DocumentModel.PaperAnswer a = labels.get(w.key());
        return a == null ? null : a.label;
    }

    private Boolean covers(String program, Source source, Map<String, DocumentModel.PaperAnswer> labels, Set<String> excluded) {
        List<Work> usable = new List<Work>();
        for (Work w : source.papers) {
            if (!excluded.contains(w.key()) && labelOf(labels, w) == 'usable') {
                usable.add(w);
            }
        }
        if (usable.isEmpty()) {
            return false;
        }
        if (source.kind != 'job') {
            return true;
        }
        // A current stub, or one whose date can't be read, keeps the job open while it can't be read in full.
        for (Work w : source.papers) {
            if (w.kind() == 'pay_stub' && (isCurrent(w) || stubDate(w) == null) && !excluded.contains(w.key()) && labelOf(labels, w) == 'more_needed' && hasIncomplete(w)) {
                return false;
            }
        }
        Integer windowDays = DocumentRules.paperRule(program, 'pay_stub', null).windowDays;
        if (windowDays == null) {
            return true;
        }
        List<Date> expected = windowPaydays(source, excluded);
        Set<Date> paid = new Set<Date>();
        for (Work w : usable) {
            if (w.kind() == 'pay_stub') {
                paid.add(stubDate(w));
            }
        }
        if (expected == null || expected.isEmpty()) {
            return false;
        }
        for (Date d : expected) {
            if (!paid.contains(d)) {
                return false;
            }
        }
        return true;
    }

    private Work householdLetter(String program, Map<String, DocumentModel.PaperAnswer> labels, Set<String> excluded) {
        for (Work w : working) {
            if (excluded.contains(w.key()) || labelOf(labels, w) != 'usable') {
                continue;
            }
            DocumentRules.Rule rule = ruleFor(w, program);
            if (rule != null && rule.coversHousehold) {
                return w;
            }
        }
        return null;
    }

    /** Lines 2 to 6 of the brief's answer, from labels already given. */
    private DocumentModel.ProgramAnswer answerFromLabels(String program, Map<String, DocumentModel.PaperAnswer> labels, Set<String> excluded) {
        List<Work> proof = new List<Work>();
        List<String> ruleIds = new List<String>();
        for (Work w : working) {
            if (excluded.contains(w.key())) {
                continue;
            }
            String label = labelOf(labels, w);
            if (label != 'not_used' && label != 'supporting') {
                proof.add(w);
            }
            addDistinct(ruleIds, labels.get(w.key()).ruleIds);
        }

        Work letter = householdLetter(program, labels, excluded);
        if (letter != null) {
            String b = benefitOf(letter);
            return programAnswer(program, 'usable', 2, 'The ' + (b != null ? BENEFIT_NAMES.get(b) : 'benefit') + ' letter is accepted on its own.', ruleIds);
        }
        List<DocumentModel.Member> withoutPapers = new List<DocumentModel.Member>();
        for (DocumentModel.Member p : people(sources)) {
            Boolean has = false;
            for (Source s : sources) {
                if (s.memberKey == p.key) {
                    has = true;
                }
            }
            if (!has) {
                withoutPapers.add(p);
            }
        }
        // An SSI or TANF letter is income only to a program that accepts it as proof of income.
        List<Source> required = new List<Source>();
        for (Source s : sources) {
            Boolean counts = s.kind != 'benefit';
            if (!counts) {
                for (Work w : s.papers) {
                    DocumentRules.Rule r = ruleFor(w, program);
                    if (r != null && r.outcome == 'accepted') {
                        counts = true;
                    }
                }
            }
            if (counts) {
                required.add(s);
            }
        }
        List<Source> uncovered = new List<Source>();
        for (Source s : required) {
            if (!covers(program, s, labels, excluded)) {
                uncovered.add(s);
            }
        }
        if (!required.isEmpty() && uncovered.isEmpty() && withoutPapers.isEmpty()) {
            return programAnswer(program, 'usable', 2, required.size() > 1 ? 'Accepted papers cover every earner and job.' : 'Accepted papers cover the household\'s income.', ruleIds);
        }

        // A question the published rule leaves open could settle its job, so what another paper lacks doesn't hide it.
        for (Source s : uncovered) {
            for (Work w : s.papers) {
                if (labels.get(w.key()).ruleOpen) {
                    return programAnswer(program, 'ask', 4, labels.get(w.key()).reason, ruleIds);
                }
            }
        }

        Boolean someProof = false;
        for (Work w : proof) {
            String label = labelOf(labels, w);
            if (label == 'usable' || label == 'more_needed') {
                someProof = true;
            }
        }
        DocumentRules.Rule stubRule = DocumentRules.paperRule(program, 'pay_stub', null);
        if (someProof) {
            // A job with usable stubs but a payday missing from the window: say which, and that the rule is assumed.
            if (stubRule.windowDays != null) {
                for (Source s : uncovered) {
                    if (s.kind != 'job') {
                        continue;
                    }
                    Set<Date> paid = new Set<Date>();
                    Boolean usableStub = false;
                    Boolean unread = false;
                    for (Work w : s.papers) {
                        String label = labelOf(labels, w);
                        if (label == 'usable') {
                            paid.add(stubDate(w));
                            if (w.kind() == 'pay_stub') {
                                usableStub = true;
                            }
                        }
                        if (w.kind() == 'pay_stub' && label == 'more_needed' && isCurrent(w)) {
                            unread = true;
                        }
                    }
                    if (!usableStub) {
                        continue;
                    }
                    List<Date> expected = windowPaydays(s, excluded);
                    List<Date> gaps = new List<Date>();
                    if (expected != null) {
                        for (Date d : expected) {
                            if (!paid.contains(d)) {
                                gaps.add(d);
                            }
                        }
                    }
                    if (!gaps.isEmpty() && !unread) {
                        String assumption = stubRule.windowAssumption != null ? ' ' + stubRule.windowAssumption : '';
                        return programAnswer(program, 'more_needed', 3, 'No usable stub for the payday on ' + DocumentDates.formatDates(gaps) + '.' + assumption, ruleIds);
                    }
                }
            }
            Work firstNeed = null;
            for (Source s : uncovered) {
                for (Work w : s.papers) {
                    if (firstNeed == null && !excluded.contains(w.key()) && labelOf(labels, w) == 'more_needed') {
                        firstNeed = w;
                    }
                }
            }
            if (firstNeed == null) {
                for (Work w : proof) {
                    if (firstNeed == null && labelOf(labels, w) == 'more_needed') {
                        firstNeed = w;
                    }
                }
            }
            if (firstNeed != null) {
                return programAnswer(program, 'more_needed', 3, labels.get(firstNeed.key()).reason, ruleIds);
            }
            String fallback;
            if (!withoutPapers.isEmpty()) {
                List<String> names = new List<String>();
                for (DocumentModel.Member m : withoutPapers) {
                    names.add(m.name);
                }
                fallback = 'No income papers for ' + String.join(names, ' or ') + '.';
            } else if (stubRule.windowDays != null) {
                fallback = ('Not every payday from ' + DocumentDates.formatDate(windowStart) + ' to ' + DocumentDates.formatDate(reviewDate) + ' has a usable stub. ' + (stubRule.windowAssumption != null ? stubRule.windowAssumption : '')).trim();
            } else {
                fallback = 'Not every earner and job is covered yet.';
            }
            return programAnswer(program, 'more_needed', 3, fallback, ruleIds);
        }
        for (Work w : proof) {
            if (labelOf(labels, w) == 'ask') {
                return programAnswer(program, 'ask', 4, labels.get(w.key()).reason, ruleIds);
            }
        }
        if (!proof.isEmpty()) {
            return programAnswer(program, 'not_usable', 5, labels.get(proof[0].key()).reason, ruleIds);
        }
        List<String> missingIds = new List<String>(ruleIds);
        addDistinct(missingIds, new List<String>{ stubRule.id });
        String zeroRule = DocumentPolicy.ZERO_INCOME_RULE.get(program);
        if (zeroRule != null) {
            addDistinct(missingIds, new List<String>{ zeroRule });
        }
        return programAnswer(program, 'missing', 6, 'Nothing this program accepts was given.', missingIds);
    }

    /**
     * Line 1. Held papers are judged together: if the program is Usable without
     * them, they are set aside; otherwise each one the program would use goes
     * to a person. A held stub that may be the newest pay always goes to a
     * person unless a household letter settles the program.
     */
    private ProgramResult answerProgram(String program) {
        Map<String, DocumentModel.PaperAnswer> labels = labelsFor(program, new View());
        List<Work> held = new List<Work>();
        Set<String> heldIds = new Set<String>();
        for (Work w : working) {
            if (labels.get(w.key()).heldBy != null) {
                held.add(w);
                heldIds.add(w.key());
            }
        }
        DocumentModel.ProgramAnswer withoutHeld = null;
        if (!held.isEmpty()) {
            View leaveOut = new View();
            leaveOut.excluded = heldIds;
            withoutHeld = answerFromLabels(program, labelsFor(program, leaveOut), heldIds);
        }
        View assume = new View();
        assume.assumeGood = heldIds;
        Map<String, DocumentModel.PaperAnswer> ifGood = labelsFor(program, assume);
        Work letter = householdLetter(program, labels, heldIds);

        List<Work> mattering = new List<Work>();
        List<Work> setAside = new List<Work>();
        for (Work w : held) {
            Boolean newestPay = false;
            for (DocumentModel.PaperCheck c : w.checks) {
                if (blocking(c) && (c.id == 'date' || c.id == 'same_payday')) {
                    newestPay = true;
                }
            }
            Date d = stubDate(w);
            if (w.kind() == 'pay_stub' && (d == null || DocumentDates.isFuture(d, reviewDate) || isCurrent(w))) {
                newestPay = true;
            }
            Boolean matters = letter == null && (newestPay || ((withoutHeld == null || withoutHeld.answer != 'usable') && labelOf(ifGood, w) != 'not_used'));
            if (matters) {
                mattering.add(w);
            } else {
                setAside.add(w);
            }
        }
        Set<String> setAsideIds = new Set<String>();
        for (Work w : setAside) {
            DocumentModel.PaperAnswer was = labels.get(w.key());
            labels.put(w.key(), paperAnswer('not_used', ('Set aside for this program: it can\'t change the answer. ' + was.reason).trim(), was.ruleIds, null));
            setAsideIds.add(w.key());
        }

        ProgramResult result = new ProgramResult();
        result.labels = labels;
        if (!mattering.isEmpty()) {
            List<String> ruleIds = new List<String>();
            for (Work w : working) {
                addDistinct(ruleIds, labels.get(w.key()).ruleIds);
            }
            result.answer = programAnswer(program, 'ask', 1, labels.get(mattering[0].key()).reason, ruleIds);
        } else {
            result.answer = answerFromLabels(program, labels, setAsideIds);
        }
        return result;
    }

    private Boolean coversSource(String program, Source s) {
        return covers(program, s, results.get(program).labels, new Set<String>());
    }

    // ------------------------------------------------------------------
    // Income confirmation: whether it could be confirmed, never confirming it

    private static String letterReason(Work w) {
        String b = benefitOf(w);
        String name = b != null ? BENEFIT_NAMES.get(b) : 'benefit';
        return article(name) + ' ' + name + ' letter shows a benefit, not current income.';
    }

    private static DocumentModel.IncomePart incomePart(String memberKey, String source, Long amount, String frequency) {
        DocumentModel.IncomePart p = new DocumentModel.IncomePart();
        p.memberKey = memberKey;
        p.source = source;
        p.amount = amount;
        p.frequency = frequency;
        p.periods = DocumentDates.periodsPerYear(frequency);
        p.annual = DocumentDates.yearlyDollars(amount, frequency);
        String unit = frequency == 'monthly' ? 'month' : (frequency == 'annual' ? 'year' : 'pay period');
        p.text = DocumentDates.formatCents(amount) + ' x ' + p.periods + ' ' + unit + (p.periods == 1 ? '' : 's') + ' = ' + DocumentDates.money(p.annual);
        return p;
    }

    /** The employer named beside an amount, or "Pay" when no name can be shown. */
    private static String payName(Work stub) {
        String employer = shownEmployer(stub);
        return employer != null ? employer : 'Pay';
    }

    /** The Social Security letter a person's income comes from: the newest for the review year, dated on or before the review date. */
    private Work chosenLetter(List<Work> papers) {
        List<Work> dated = new List<Work>();
        for (Work w : papers) {
            Date d = w.day('letterDate');
            if (d != null && !DocumentDates.isFuture(d, reviewDate)) {
                dated.add(w);
            }
        }
        List<Work> forYear = new List<Work>();
        for (Work w : dated) {
            if (w.whole('benefitYear') == reviewDate.year()) {
                forYear.add(w);
            }
        }
        List<Work> pool = forYear.isEmpty() ? dated : forYear;
        return pool.isEmpty() ? null : sortedByDate(pool, true)[0];
    }

    private static void block(Confirmation c, String why, Boolean byPerson) {
        if (!c.reasons.contains(why)) {
            c.reasons.add(why);
        }
        if (byPerson) {
            c.byPerson = true;
        }
    }

    private void checkForConfirm(Confirmation c, Work w, String place) {
        String employer = shownEmployer(w);
        for (DocumentModel.PaperCheck k : w.checks) {
            if (!touches(k, CONFIRM_FIELDS) && k.id != 'pages') {
                continue;
            }
            if (k.id == 'name' && blocking(k)) {
                String what = w.kind() == 'pay_stub' ? (employer != null ? employer + ' ' : '') + 'pay stubs' : describe(w, true);
                block(c, 'The name on the ' + what + ' differs from the record.', true);
            } else if (k.fields.contains('frequency') && blocking(k) && w.kind() == 'pay_stub') {
                block(c, 'The ' + (employer != null ? employer + ' ' : '') + 'pay frequency needs a person to confirm it.', true);
            } else if (blocking(k)) {
                block(c, DocumentDates.capitalise(place) + ': ' + k.detail, true);
            } else if (k.state == 'incomplete') {
                block(c, DocumentDates.capitalise(place) + ': ' + k.detail + '.', false);
            }
        }
    }

    private Confirmation confirm() {
        Confirmation c = new Confirmation();
        List<Work> used = new List<Work>();
        List<Source> income = new List<Source>();
        for (Source s : sources) {
            if (s.kind != 'benefit') {
                income.add(s);
            }
        }
        List<Work> letters = new List<Work>();
        for (Work w : working) {
            if (w.kind() == 'benefit_letter') {
                letters.add(w);
            }
        }

        if (income.isEmpty()) {
            for (Work l : letters) {
                block(c, letterReason(l), false);
            }
            if (letters.isEmpty()) {
                block(c, 'No income papers yet.', false);
            }
        } else {
            for (DocumentModel.Member p : people(sources)) {
                Boolean has = false;
                for (Source s : income) {
                    if (s.memberKey == p.key) {
                        has = true;
                    }
                }
                if (has) {
                    continue;
                }
                Boolean theirs = false;
                for (Work l : letters) {
                    if (l.paper.memberKey == p.key) {
                        block(c, letterReason(l), false);
                        theirs = true;
                    }
                }
                if (!theirs) {
                    block(c, 'No income papers for ' + p.name + '.', false);
                }
            }
        }

        for (Source source : income) {
            // Papers dated after the review date never count and always go to a person.
            for (Work w : source.papers) {
                for (DocumentModel.PaperCheck k : w.checks) {
                    if (k.id == 'date' && blocking(k)) {
                        block(c, DocumentDates.capitalise(describe(w, true)) + ': ' + k.detail, true);
                    }
                }
            }

            if (source.kind == 'social_security') {
                Work letter = chosenLetter(source.papers);
                if (letter == null) {
                    Boolean dateCheck = false;
                    for (Work w : source.papers) {
                        for (DocumentModel.PaperCheck k : w.checks) {
                            if (k.id == 'date') {
                                dateCheck = true;
                            }
                        }
                    }
                    if (!dateCheck) {
                        block(c, 'The Social Security letter\'s date can\'t be read.', false);
                    }
                    continue;
                }
                checkForConfirm(c, letter, describe(letter, true));
                Integer year = letter.whole('benefitYear');
                Long monthly = letter.cents('monthlyAmount');
                // Only a monthly amount is multiplied by twelve. Read as anything else, a person looks.
                String letterFrequency = letter.text('frequency');
                if (monthly != null && letterFrequency != null && letterFrequency != 'monthly') {
                    block(c, 'The Social Security letter was read as paid ' + DocumentDates.FREQUENCY_WORDS.get(letterFrequency) + ', not monthly. A person checks the letter.', true);
                }
                // A letter with no readable date might be the newer one.
                for (Work w : source.papers) {
                    if (w.day('letterDate') == null && w.cents('monthlyAmount') != monthly) {
                        block(c, 'A Social Security letter with no readable date shows a different amount. A person checks which letter is current.', true);
                    }
                }
                if (year != null && year != reviewDate.year()) {
                    block(c, 'The Social Security letter is for ' + String.valueOf(year) + ', not ' + String.valueOf(reviewDate.year()) + '.', false);
                }
                if (monthly != null && year != null && letterFrequency == 'monthly') {
                    c.parts.add(incomePart(source.memberKey, 'Social Security', monthly, 'monthly'));
                }
                used.add(letter);
                continue;
            }

            // A stub whose date can't be read might be the newest, so income waits for it.
            for (Work w : source.papers) {
                if (w.kind() == 'pay_stub' && stubDate(w) == null) {
                    checkForConfirm(c, w, describe(w, true));
                }
            }
            // Current income comes only from stubs paid within the current-days limit.
            List<Work> current = new List<Work>();
            Boolean hasW2 = false;
            List<Work> dated = new List<Work>();
            for (Work w : source.papers) {
                if (isCurrent(w)) {
                    current.add(w);
                }
                if (datedStub(w)) {
                    dated.add(w);
                }
                if (w.kind() == 'w2') {
                    hasW2 = true;
                }
            }
            current = sortedByDate(current, true);
            if (current.isEmpty()) {
                if (hasW2) {
                    block(c, 'A W-2 shows past pay, not current income.', false);
                }
                if (!dated.isEmpty()) {
                    Work newest = sortedByDate(dated, true)[0];
                    String what = describe(newest, true);
                    Integer cut = what.indexOf(' paid ');
                    if (cut >= 0) {
                        what = what.substring(0, cut);
                    }
                    block(c, 'The newest ' + what + ' is ' + DocumentDates.daysBetween(stubDate(newest), reviewDate) + ' days old. Current income needs a stub paid in the last ' + DocumentPolicy.CURRENT_DAYS + ' days.', false);
                } else if (!hasW2) {
                    String currentName = DocumentWording.safeEmployer(currentEmployer(source));
                    block(c, 'No current pay stub' + (currentName != null ? ' from ' + currentName : '') + '.', false);
                }
                continue;
            }
            for (Work w : current) {
                checkForConfirm(c, w, describe(w, true));
            }
            Map<String, String> employers = new Map<String, String>();
            List<String> employerNames = new List<String>();
            for (Work w : current) {
                String k = DocumentDates.employerKey(employerOf(w));
                if (k != null && !employers.containsKey(k)) {
                    employers.put(k, employerOf(w));
                    employerNames.add(shownEmployer(w));
                }
            }
            if (employerNames.size() > 1) {
                block(c, 'Current pay stubs filed under one job name different employers' + (employerNames.contains(null) ? '' : ': ' + DocumentDates.listWords(employerNames)) + '. A person checks them.', true);
            }
            Work latest = current[0];
            Long gross = latest.cents('gross');
            String frequency = latest.text('frequency');
            String employer = employerOf(latest);
            if (gross != null && frequency != null && employer != null) {
                c.parts.add(incomePart(source.memberKey, payName(latest), gross, frequency));
            }
            used.addAll(current);
        }

        if (c.reasons.isEmpty() && c.parts.size() < income.size()) {
            block(c, 'Not every source of income shows an amount and how often it is paid.', false);
        }
        if (c.reasons.isEmpty()) {
            Boolean because = false;
            for (String program : DocumentPolicy.PROGRAM_IDS) {
                ProgramResult r = results.get(program);
                if (r.answer.answer != 'usable') {
                    continue;
                }
                for (Work w : used) {
                    if (labelOf(r.labels, w) == 'usable') {
                        because = true;
                    }
                }
            }
            if (!because) {
                block(c, 'No program\'s answer is Usable because of these papers.', false);
            }
        }
        Long annual = 0;
        for (DocumentModel.IncomePart p : c.parts) {
            annual += p.annual;
        }
        if (c.reasons.isEmpty() && !(annual > 0)) {
            block(c, 'These papers show no income to confirm.', false);
        }
        if (!c.reasons.isEmpty()) {
            c.parts = new List<DocumentModel.IncomePart>();
            return c;
        }
        c.allowed = true;
        c.annual = annual;
        List<String> left = new List<String>();
        for (Source s : sources) {
            if (s.kind != 'benefit') {
                continue;
            }
            for (Work w : s.papers) {
                String b = benefitOf(w);
                if (b != null && !left.contains(BENEFIT_NAMES.get(b))) {
                    left.add(BENEFIT_NAMES.get(b));
                }
            }
        }
        if (!left.isEmpty()) {
            c.notes.add(DocumentDates.listWords(left) + ' income is not in this total. The estimate counts pay and Social Security only.');
        }
        return c;
    }

    // ------------------------------------------------------------------
    // Each program's own figure

    private void liheapWindow(DocumentModel.HouseholdCheck out) {
        ProgramResult r = results.get(LIHEAP);
        if (r.answer.answer != 'usable') {
            out.liheapWindowReason = 'LIHEAP is not Usable yet: ' + r.answer.reason;
            return;
        }
        Long cents = 0;
        for (Source s : sources) {
            List<Work> usable = new List<Work>();
            for (Work w : s.papers) {
                if (labelOf(r.labels, w) == 'usable') {
                    usable.add(w);
                }
            }
            if (s.kind == 'job') {
                for (Work w : usable) {
                    if (w.kind() == 'pay_stub' && w.cents('gross') != null) {
                        cents += w.cents('gross');
                    }
                }
            } else if (s.kind == 'social_security') {
                // A Social Security letter counts as one month's gross, once per person.
                Work letter = chosenLetter(usable);
                if (letter != null && letter.cents('monthlyAmount') != null) {
                    cents += letter.cents('monthlyAmount');
                }
            }
        }
        if (!(cents > 0)) {
            out.liheapWindowReason = 'These papers show no gross pay in LIHEAP\'s window.';
            return;
        }
        out.liheapWindowShown = true;
        out.liheapWindowCents = cents;
    }

    private void solarYearly(DocumentModel.HouseholdCheck out) {
        ProgramResult r = results.get(SOLAR);
        if (r.answer.answer != 'usable') {
            out.solarYearlyReason = 'Solar is not Usable: ' + r.answer.reason;
            return;
        }
        List<DocumentModel.IncomePart> parts = new List<DocumentModel.IncomePart>();
        for (Source s : sources) {
            List<Work> usable = new List<Work>();
            for (Work w : s.papers) {
                if (labelOf(r.labels, w) == 'usable') {
                    usable.add(w);
                }
            }
            Work latest = s.kind == 'social_security' ? chosenLetter(usable) : (usable.isEmpty() ? null : sortedByDate(usable, true)[0]);
            if (latest == null) {
                break;
            }
            DocumentRules.Rule rule = ruleFor(latest, SOLAR);
            Boolean stub = latest.kind() == 'pay_stub';
            String read = latest.text('frequency');
            // A letter's amount counts only as a monthly amount.
            String frequency = stub ? read : (read == 'monthly' ? 'monthly' : null);
            Long amount = stub ? latest.cents('gross') : latest.cents('monthlyAmount');
            // The rule decides whether a frequency has a published multiplier.
            if (rule == null || frequency == null || amount == null || rule.perYear.get(frequency) != DocumentDates.periodsPerYear(frequency)) {
                break;
            }
            parts.add(incomePart(s.memberKey, stub ? payName(latest) : 'Social Security', amount, frequency));
        }
        Boolean everyone = true;
        for (DocumentModel.Member p : people(sources)) {
            Boolean has = false;
            for (Source s : sources) {
                if (s.memberKey == p.key) {
                    has = true;
                }
            }
            everyone = everyone && has;
        }
        if (sources.isEmpty() || parts.size() < sources.size() || !everyone) {
            Work letter = householdLetter(SOLAR, r.labels, new Set<String>());
            String b = letter != null ? benefitOf(letter) : null;
            out.solarYearlyReason = b != null
                ? 'Solar accepts the ' + BENEFIT_NAMES.get(b) + ' letter without pay papers, so there is no yearly figure.'
                : 'Not every earner has a paper Solar can turn into a yearly figure.';
            return;
        }
        Long dollars = 0;
        for (DocumentModel.IncomePart p : parts) {
            dollars += p.annual;
        }
        out.solarYearlyShown = true;
        out.solarYearlyDollars = dollars;
        out.solarParts = parts;
    }

    // ------------------------------------------------------------------
    // Step 4: what is still needed

    /** The paper a part asks for, as NeedPart.papers names it: the kind, and for a letter the benefit after a colon. */
    private static List<String> paperAsked(Work w) {
        if (w.kind() != 'benefit_letter') {
            return new List<String>{ w.kind() };
        }
        String benefit = benefitOf(w);
        return new List<String>{ 'benefit_letter:' + (benefit == null ? '' : benefit) };
    }

    private static void addPart(Parts parts, String text, List<String> programs, List<Date> dates, List<String> papers) {
        List<String> ids = inOrder(programs);
        if (ids.isEmpty()) {
            return;
        }
        for (DocumentModel.NeedPart p : parts.items) {
            if (p.text == text) {
                List<String> merged = new List<String>(p.programs);
                merged.addAll(ids);
                p.programs = inOrder(merged);
                addDistinct(p.papers, papers);
                return;
            }
        }
        DocumentModel.NeedPart part = new DocumentModel.NeedPart();
        part.text = text;
        part.programs = ids;
        part.papers = new List<String>(papers);
        if (dates != null) {
            part.dates = dates;
        }
        parts.items.add(part);
    }

    private static String sentence(String heading, List<DocumentModel.NeedPart> parts) {
        List<String> pieces = new List<String>();
        for (DocumentModel.NeedPart p : parts) {
            pieces.add(p.programs.isEmpty() ? p.text : p.text + ', for ' + forPrograms(p.programs));
        }
        return heading + ': ' + String.join(pieces, '; ') + '.';
    }

    private static List<String> allPrograms(List<DocumentModel.NeedPart> parts) {
        List<String> ids = new List<String>();
        for (DocumentModel.NeedPart p : parts) {
            ids.addAll(p.programs);
        }
        return inOrder(ids);
    }

    /** The most paydays a window of `days` can hold at this frequency. */
    private static Integer span(String frequency, Integer days) {
        if (frequency == 'weekly' || frequency == 'biweekly') {
            return (days - 1) / (frequency == 'weekly' ? 7 : 14) + 1;
        }
        if (frequency == 'semimonthly') {
            return 3;
        }
        return frequency == 'monthly' ? 2 : 1;
    }

    /**
     * "a 2026 Social Security award letter", dated when a program wanting it
     * limits the letter's age. Early in a year that limit reaches back into last
     * year, so the year is then named only for a program whose rule asks for it.
     */
    private String socialSecurityLetter(List<String> programs) {
        Integer days = null;
        Boolean calendarYear = false;
        for (String p : programs) {
            for (DocumentRules.Rule r : DocumentRules.all()) {
                if (r.role != 'paper' || r.program != p || r.paper != 'benefit_letter' || !r.benefits.contains('SOCIAL_SECURITY') || r.outcome != 'accepted') {
                    continue;
                }
                calendarYear = calendarYear || r.calendarYear;
                for (Integer i = 0; i < r.ageLabels.size(); i++) {
                    if (r.ageLabels[i] == 'usable') {
                        days = days == null ? r.ageDays[i] : Math.min(days, r.ageDays[i]);
                        break;
                    }
                }
                break;
            }
        }
        String year = String.valueOf(reviewDate.year()) + ' ';
        if (days == null) {
            return 'a ' + year + 'Social Security award letter';
        }
        Date since = DocumentDates.firstDayWithin(days, reviewDate);
        Boolean yearMatters = calendarYear || since.year() == reviewDate.year();
        return 'a ' + (yearMatters ? year : '') + 'Social Security award letter dated ' + DocumentDates.formatDate(since) + ' or later';
    }

    /** Pay frequencies the job's pay dates and clear printed words both allow. */
    private List<String> possibleFrequencies(Source source) {
        List<Date> dates = new List<Date>();
        List<String> printed = new List<String>();
        for (Work w : source.papers) {
            if (w.kind() != 'pay_stub') {
                continue;
            }
            if (datedStub(w)) {
                dates.add(stubDate(w));
            }
            DocumentModel.ReadValue r = w.values.get('frequency');
            String named = DocumentDates.frequencyFromWords(r != null ? r.evidence : '');
            if (named != null && named != 'ambiguous') {
                printed.add(named);
            }
        }
        List<Date> unique = DocumentDates.uniqueSorted(dates);
        List<String> out = new List<String>();
        for (String f : DocumentDates.FREQUENCIES) {
            Boolean ok = unique.size() < 2 || DocumentDates.fitsFrequency(unique, f);
            for (String p : printed) {
                if (p != f) {
                    ok = false;
                }
            }
            if (ok) {
                out.add(f);
            }
        }
        return out;
    }

    /** "both pages of the pay stub paid 11 Dec 2026, with the gross pay readable". */
    private static String copyText(Work w) {
        List<Integer> page = parsePage(w.text('page'));
        Boolean undated = w.kind() == 'pay_stub' && stubDate(w) == null;
        String what = undated ? 'pay stub whose pay date can\'t be read' : describe(w, false);
        String opening = page != null && page[0] < page[1]
            ? (page[1] == 2 ? 'both' : 'all ' + page[1]) + ' pages of the ' + what
            : 'a clear copy of the ' + what;
        List<String> unread = new List<String>();
        for (DocumentModel.PaperCheck c : w.checks) {
            if (c.id != 'complete') {
                continue;
            }
            for (String f : c.fields) {
                if (f != 'page' && w.text(f) == null && !(undated && f == 'payDate') && !unread.contains(f)) {
                    unread.add(f);
                }
            }
            break;
        }
        if (unread.isEmpty()) {
            return opening;
        }
        List<String> names = new List<String>();
        for (String f : unread) {
            names.add(fieldName(f));
        }
        return opening + ', with ' + DocumentDates.listWords(names) + ' readable';
    }

    private DocumentModel.NeedItem jobItem(Source source, List<String> wants) {
        Parts parts = new Parts();
        String stubsWanted = null;
        String householdStubsWanted = null;
        Set<String> stubTexts = new Set<String>();
        String window = 'from ' + DocumentDates.formatDate(windowStart) + ' to ' + DocumentDates.formatDate(reviewDate);
        List<String> windowPrograms = new List<String>();
        List<String> runPrograms = new List<String>();
        List<String> currentPrograms = new List<String>();
        for (String p : wants) {
            DocumentRules.Rule r = DocumentRules.paperRule(p, 'pay_stub', null);
            if (r.windowDays != null) {
                windowPrograms.add(p);
            } else if (r.consecutiveMin != null) {
                runPrograms.add(p);
            } else {
                currentPrograms.add(p);
            }
        }
        Integer minRun = runPrograms.isEmpty() ? 0 : DocumentRules.paperRule(runPrograms[0], 'pay_stub', null).consecutiveMin;
        List<Work> present = new List<Work>();
        Boolean current = false;
        for (Work w : source.papers) {
            if (datedStub(w)) {
                present.add(w);
                if (isCurrent(w)) {
                    current = true;
                }
            }
        }
        present = sortedByDate(present, false);
        List<Date> presentDates = new List<Date>();
        for (Work w : present) {
            presentDates.add(stubDate(w));
        }
        // Dates are named only from a pay frequency nobody doubts.
        String frequency = settledFrequency(source.papers[0].paper);
        Map<String, List<Date>> wanted = new Map<String, List<Date>>();
        List<String> wantedOrder = new List<String>();
        Map<String, List<Date>> have = new Map<String, List<Date>>();

        if (current) {
            for (String p : windowPrograms) {
                if (frequency == null) {
                    addPart(parts, 'a pay stub for every payday ' + window, new List<String>{ p }, null, STUB);
                    continue;
                }
                for (Date d : DocumentDates.expectedPaydays(presentDates, frequency, windowStart, reviewDate)) {
                    want(wanted, wantedOrder, p, d);
                }
            }
            for (String p : currentPrograms) {
                Work latestCurrent = null;
                for (Work w : present) {
                    if (isCurrent(w)) {
                        latestCurrent = w;
                    }
                }
                if (latestCurrent != null) {
                    want(wanted, wantedOrder, p, stubDate(latestCurrent));
                }
            }
            for (String p : runPrograms) {
                Work latest = present[present.size() - 1];
                List<Date> dates = new List<Date>();
                for (Work w : present) {
                    if (DocumentDates.sameEmployer(employerOf(w), employerOf(latest))) {
                        dates.add(stubDate(w));
                    }
                }
                // Stubs from another employer don't fill Lead's run.
                have.put(p, dates);
                if (frequency != null) {
                    for (Date d : DocumentDates.paydaysEndingAt(dates, frequency, stubDate(latest), minRun)) {
                        want(wanted, wantedOrder, p, d);
                    }
                } else {
                    Integer run = DocumentDates.runEndingAtLatest(dates);
                    for (Integer i = Math.max(0, dates.size() - run); i < dates.size(); i++) {
                        want(wanted, wantedOrder, p, dates[i]);
                    }
                    if (run < minRun) {
                        Integer more = minRun - run;
                        Date before = dates[Math.max(0, dates.size() - run)];
                        addPart(parts, DocumentDates.count(more) + ' more pay stub' + (more == 1 ? '' : 's') + ' in a row before the one paid ' + DocumentDates.formatDate(before), new List<String>{ p }, null, STUB);
                    }
                }
            }

            // Stubs that are here but can't be read in full.
            for (Work w : source.papers) {
                if (w.kind() == 'employment_verification' || !hasIncomplete(w)) {
                    continue;
                }
                Date d = stubDate(w);
                List<String> programs = new List<String>();
                for (String p : wants) {
                    if (labelOf(results.get(p).labels, w) != 'more_needed') {
                        continue;
                    }
                    if (w.kind() != 'pay_stub' || d == null || (wanted.containsKey(p) && wanted.get(p).contains(d))) {
                        programs.add(p);
                    }
                }
                addPart(parts, copyText(w), programs, null, paperAsked(w));
            }

            // Paydays with no stub at all, grouped by the programs that want them.
            Map<Date, List<String>> missing = new Map<Date, List<String>>();
            List<Date> missingOrder = new List<Date>();
            for (String p : wantedOrder) {
                List<Date> held = have.containsKey(p) ? have.get(p) : presentDates;
                for (Date d : wanted.get(p)) {
                    if (held.contains(d)) {
                        continue;
                    }
                    if (!missing.containsKey(d)) {
                        missing.put(d, new List<String>());
                        missingOrder.add(d);
                    }
                    List<String> ps = new List<String>(missing.get(d));
                    ps.add(p);
                    missing.put(d, inOrder(ps));
                }
            }
            Map<String, List<Date>> groups = new Map<String, List<Date>>();
            List<String> groupOrder = new List<String>();
            for (Date d : missingOrder) {
                String key = String.join(missing.get(d), ',');
                if (!groups.containsKey(key)) {
                    groups.put(key, new List<Date>());
                    groupOrder.add(key);
                }
                groups.get(key).add(d);
            }
            // Newest group first; ties keep their order.
            List<String> sortKeys = new List<String>();
            Map<String, String> groupBySortKey = new Map<String, String>();
            for (Integer i = 0; i < groupOrder.size(); i++) {
                List<Date> ds = DocumentDates.uniqueSorted(groups.get(groupOrder[i]));
                Date newest = ds[ds.size() - 1];
                String sortKey = String.valueOf(99999999 - Integer.valueOf(DocumentDates.iso(newest).replace('-', ''))) + '|' + String.valueOf(1000 + i);
                sortKeys.add(sortKey);
                groupBySortKey.put(sortKey, groupOrder[i]);
            }
            sortKeys.sort();
            for (String sortKey : sortKeys) {
                String key = groupBySortKey.get(sortKey);
                List<String> ps = key.split(',');
                List<Date> sorted = DocumentDates.uniqueSorted(groups.get(key));
                String text;
                if (sorted.size() == 1) {
                    text = 'the pay stub paid ' + DocumentDates.formatDate(sorted[0]);
                } else if (ps.size() == 1 && ps[0] == LEAD) {
                    text = DocumentDates.count(sorted.size()) + ' more pay stubs in a row, paid ' + DocumentDates.formatDates(sorted);
                } else {
                    text = 'the pay stubs paid ' + DocumentDates.formatDates(sorted);
                }
                addPart(parts, text, ps, sorted, STUB);
            }
        } else {
            // No current stub: the schedule since the last one isn't known, so no dates are named.
            String since = 'paid on or after ' + DocumentDates.formatDate(windowStart);
            if (!windowPrograms.isEmpty()) {
                String t = 'a pay stub for every payday ' + window;
                stubTexts.add(t);
                addPart(parts, t, windowPrograms, null, STUB);
            }
            if (!currentPrograms.isEmpty()) {
                String t = 'the most recent pay stub, ' + since;
                stubTexts.add(t);
                addPart(parts, t, currentPrograms, null, STUB);
            }
            if (!runPrograms.isEmpty()) {
                String t = 'the ' + DocumentDates.count(minRun) + ' most recent pay stubs in a row';
                stubTexts.add(t);
                addPart(parts, t, runPrograms, null, STUB);
            }
            // One line for the household: enough recent stubs in a row for every program.
            Integer windowDays = windowPrograms.isEmpty() ? 0 : DocumentRules.paperRule(windowPrograms[0], 'pay_stub', null).windowDays;
            Integer n = Math.max(Math.max(runPrograms.isEmpty() ? 0 : minRun, !windowPrograms.isEmpty() && frequency != null ? span(frequency, windowDays) : 0), 1);
            Boolean dated = !windowPrograms.isEmpty() || !currentPrograms.isEmpty();
            if (!windowPrograms.isEmpty() && frequency == null) {
                stubsWanted = 'a pay stub for every payday ' + window + (!runPrograms.isEmpty() ? ', and the ones before them to make ' + DocumentDates.count(minRun) + ' in a row' : '');
            } else if (n == 1) {
                stubsWanted = 'the most recent pay stub' + (dated ? ', ' + since : '');
            } else {
                stubsWanted = 'the ' + DocumentDates.count(n) + ' most recent pay stubs in a row' + (dated ? ', the newest ' + since : '');
            }
            // The same line for the household, with reference-only programs left out.
            List<String> householdWindow = DocumentWording.withoutReferenceOnly(windowPrograms);
            List<String> householdRun = DocumentWording.withoutReferenceOnly(runPrograms);
            List<String> householdCurrent = DocumentWording.withoutReferenceOnly(currentPrograms);
            Integer householdMinRun = 0;
            if (!householdRun.isEmpty()) {
                householdMinRun = DocumentRules.paperRule(householdRun[0], 'pay_stub', null).consecutiveMin;
            }
            Integer householdCount = Math.max(householdMinRun, 1);
            if (!householdWindow.isEmpty() && frequency != null) {
                householdCount = Math.max(householdCount, span(frequency, windowDays));
            }
            Boolean householdDated = !householdWindow.isEmpty() || !householdCurrent.isEmpty();
            if (!householdWindow.isEmpty() && frequency == null) {
                householdStubsWanted = 'a pay stub for every payday ' + window;
                if (!householdRun.isEmpty()) {
                    householdStubsWanted += ', and the ones before them to make ' + DocumentDates.count(householdMinRun) + ' in a row';
                }
            } else if (householdCount == 1) {
                householdStubsWanted = 'the most recent pay stub';
                if (householdDated) {
                    householdStubsWanted += ', ' + since;
                }
            } else {
                householdStubsWanted = 'the ' + DocumentDates.count(householdCount) + ' most recent pay stubs in a row';
                if (householdDated) {
                    householdStubsWanted += ', the newest ' + since;
                }
            }
            for (Work w : source.papers) {
                if (w.kind() != 'w2' || !hasIncomplete(w)) {
                    continue;
                }
                List<String> programs = new List<String>();
                for (String p : wants) {
                    if (labelOf(results.get(p).labels, w) == 'more_needed') {
                        programs.add(p);
                    }
                }
                addPart(parts, copyText(w), programs, null, paperAsked(w));
            }
        }

        // Lead's Employment Verification Form.
        if (wants.contains(LEAD)) {
            DocumentRules.Rule formRule = DocumentRules.paperRule(LEAD, 'employment_verification', null);
            Boolean needsForm = DocumentRules.paperRule(LEAD, 'pay_stub', null).consecutiveNeedsForm || DocumentRules.paperRule(LEAD, 'w2', null).pastYearsNeedsForm;
            String employer = currentEmployer(source);
            FormMatch f = goodForm(source.papers[0].paper, employer, LEAD, new View());
            Boolean anyForm = false;
            for (Work w : source.papers) {
                if (w.kind() == 'employment_verification') {
                    anyForm = true;
                }
            }
            // A form naming a close match is for a person to check, not to send again.
            if (formRule.outcome == 'supporting' && needsForm && f.exact == null && f.near == null) {
                String formText = f.otherEmployer
                    ? 'the first page of the Employment Verification Form, filled in by this employer'
                    : (anyForm ? 'a clear copy of the first page of the Employment Verification Form' : 'the first page of the Employment Verification Form');
                addPart(parts, formText, new List<String>{ LEAD }, null, FORM);
            }
        }

        if (parts.items.isEmpty()) {
            return null;
        }
        DocumentModel.NeedItem item = new DocumentModel.NeedItem();
        String heading = nameItem(item, source, ', job ' + (String.isNotBlank(source.jobKey) ? source.jobKey.toUpperCase() : 'A'));
        item.id = 'job-' + source.key;
        item.kind = 'pay_stubs';
        item.parts = parts.items;
        item.programs = allPrograms(parts.items);
        item.memberKey = source.memberKey;
        item.jobKey = source.jobKey;
        item.stubsWanted = stubsWanted;
        item.householdStubsWanted = householdStubsWanted;
        item.stubParts = stubTexts.size();
        if (stubsWanted != null) {
            List<String> asked = new List<String>{ stubsWanted };
            for (DocumentModel.NeedPart p : parts.items) {
                if (!stubTexts.contains(p.text)) {
                    asked.add(p.text);
                }
            }
            String joined = asked[0];
            if (asked.size() > 1) {
                List<String> head = new List<String>();
                for (Integer i = 0; i < asked.size() - 1; i++) {
                    head.add(asked[i]);
                }
                joined = String.join(head, ', ') + ', and ' + asked[asked.size() - 1];
            }
            item.text = heading + ': ' + joined + '.';
        } else {
            item.text = sentence(heading, parts.items);
        }
        return item;
    }

    /**
     * Names a job's item: the employer when it is a plain name, "your job" when
     * the name can't be shown, or the person when no employer was read.
     */
    private String nameItem(DocumentModel.NeedItem item, Source source, String afterPerson) {
        String employer = currentEmployer(source);
        item.employer = DocumentWording.safeEmployer(employer);
        if (item.employer != null) {
            return item.employer;
        }
        if (employer != null) {
            return DocumentWording.jobWords(source.memberKey, source.jobKey, null);
        }
        item.person = person(source.memberKey).name;
        return item.person + afterPerson;
    }

    private static void want(Map<String, List<Date>> wanted, List<String> wantedOrder, String program, Date d) {
        if (!wanted.containsKey(program)) {
            wanted.put(program, new List<Date>());
            wantedOrder.add(program);
        }
        if (!wanted.get(program).contains(d)) {
            wanted.get(program).add(d);
        }
    }

    private DocumentModel.NeedItem socialSecurityItem(Source source, List<String> wants) {
        Parts parts = new Parts();
        Work letter = chosenLetter(source.papers);
        if (letter == null) {
            for (Work w : source.papers) {
                if (hasIncomplete(w)) {
                    addPart(parts, copyText(w), wants, null, paperAsked(w));
                }
            }
        } else {
            for (String p : wants) {
                DocumentRules.Rule rule = ruleFor(letter, p);
                if (rule == null || rule.outcome != 'accepted') {
                    continue;
                }
                if (labelOf(results.get(p).labels, letter) == 'usable') {
                    continue;
                }
                for (DocumentModel.PaperCheck c : letter.checks) {
                    Boolean uses = false;
                    for (String f : c.fields) {
                        if (rule.uses.contains(f)) {
                            uses = true;
                        }
                    }
                    if (c.state == 'incomplete' && uses) {
                        addPart(parts, copyText(letter), new List<String>{ p }, null, paperAsked(letter));
                        break;
                    }
                }
                Date d = letter.day('letterDate');
                Integer usableDays = null;
                for (Integer i = 0; i < rule.ageLabels.size(); i++) {
                    if (rule.ageLabels[i] == 'usable') {
                        usableDays = rule.ageDays[i];
                        break;
                    }
                }
                if (usableDays != null && d != null && DocumentDates.dayNumber(d, reviewDate) > usableDays) {
                    addPart(parts, 'a Social Security award letter dated on or after ' + DocumentDates.formatDate(DocumentDates.firstDayWithin(usableDays, reviewDate)), new List<String>{ p }, null, SOCIAL_SECURITY_LETTER);
                }
                Integer year = reviewDate.year();
                if (rule.calendarYear && letter.whole('benefitYear') != year) {
                    addPart(parts, 'a Social Security statement for ' + String.valueOf(year), new List<String>{ p }, null, SOCIAL_SECURITY_LETTER);
                }
            }
        }
        if (parts.items.isEmpty()) {
            return null;
        }
        DocumentModel.NeedItem item = new DocumentModel.NeedItem();
        item.id = 'ss-' + source.key;
        item.kind = 'social_security';
        item.text = sentence(person(source.memberKey).name + ', Social Security', parts.items);
        item.parts = parts.items;
        item.programs = allPrograms(parts.items);
        item.memberKey = source.memberKey;
        item.person = person(source.memberKey).name;
        return item;
    }

    private List<DocumentModel.NeedItem> stillNeeded() {
        List<DocumentModel.NeedItem> items = new List<DocumentModel.NeedItem>();
        Boolean noPapers = working.isEmpty();
        // Lead is reference only: it joins once the household has given something Lead looks at, or nothing at all.
        Boolean leadInPlay = false;
        for (Work w : working) {
            DocumentRules.Rule r = ruleFor(w, LEAD);
            if (r != null && (r.outcome == 'accepted' || r.outcome == 'supporting' || r.outcome == 'more_needed')) {
                leadInPlay = true;
            }
        }
        // Programs a person can settle now (line 1) need nothing sent.
        List<String> needy = new List<String>();
        for (String p : DocumentPolicy.PROGRAM_IDS) {
            DocumentModel.ProgramAnswer a = results.get(p).answer;
            if (a.answer != 'usable' && a.line != 1 && (p != LEAD || leadInPlay || noPapers)) {
                needy.add(p);
            }
        }
        String window = 'from ' + DocumentDates.formatDate(windowStart) + ' to ' + DocumentDates.formatDate(reviewDate);
        List<Source> income = new List<Source>();
        for (Source s : sources) {
            if (s.kind != 'benefit') {
                income.add(s);
            }
        }

        // Pay dates and printed words that fit no pay frequency: only the employer can say how often they pay.
        for (Source source : income) {
            if (source.kind != 'job' || !possibleFrequencies(source).isEmpty()) {
                continue;
            }
            List<String> programs = new List<String>();
            for (String p : DocumentPolicy.PROGRAM_IDS) {
                DocumentModel.ProgramAnswer a = results.get(p).answer;
                if (a.answer != 'usable' && (p != LEAD || leadInPlay)) {
                    programs.add(p);
                }
            }
            if (programs.isEmpty()) {
                continue;
            }
            Parts parts = new Parts();
            addPart(parts, 'a letter from the employer stating how often they are paid', programs, null, FREQUENCY_LETTER);
            DocumentModel.NeedItem item = new DocumentModel.NeedItem();
            item.id = 'frequency-' + source.key;
            item.kind = 'pay_frequency';
            item.text = sentence(nameItem(item, source, '\'s employer'), parts.items);
            item.programs = programs;
            item.parts = parts.items;
            item.memberKey = source.memberKey;
            item.jobKey = source.jobKey;
            items.add(item);
        }
        if (needy.isEmpty()) {
            return items;
        }

        // Benefit letters that can't be read in full.
        for (Work w : working) {
            if (w.kind() != 'benefit_letter' || benefitOf(w) == 'SOCIAL_SECURITY') {
                continue;
            }
            List<String> programs = new List<String>();
            for (String p : needy) {
                DocumentRules.Rule rule = ruleFor(w, p);
                if (rule == null) {
                    programs.add(p);
                    continue;
                }
                if (rule.outcome != 'accepted') {
                    continue;
                }
                for (DocumentModel.PaperCheck c : w.checks) {
                    Boolean uses = false;
                    for (String f : c.fields) {
                        if (rule.uses.contains(f)) {
                            uses = true;
                        }
                    }
                    if (c.state == 'incomplete' && uses) {
                        programs.add(p);
                        break;
                    }
                }
            }
            if (programs.isEmpty()) {
                continue;
            }
            Parts parts = new Parts();
            addPart(parts, copyText(w), programs, null, paperAsked(w));
            DocumentModel.NeedItem item = new DocumentModel.NeedItem();
            item.id = 'letter-' + w.key();
            item.kind = 'benefit_letter';
            item.text = sentence(person(w.paper.memberKey).name, parts.items);
            item.programs = inOrder(programs);
            item.parts = parts.items;
            item.memberKey = w.paper.memberKey;
            item.person = person(w.paper.memberKey).name;
            items.add(item);
        }

        if (income.isEmpty()) {
            Parts parts = new Parts();
            addPart(parts, 'If yes: a pay stub for every payday ' + window + ', or ' + socialSecurityLetter(needy), needy, null, STUB_OR_LETTER);
            DocumentModel.NeedItem item = new DocumentModel.NeedItem();
            String onlyForm = null;
            for (String p : needy) {
                String ruleId = DocumentPolicy.ZERO_INCOME_RULE.get(p);
                String formName = ruleId != null ? DocumentRules.byId(ruleId).form : null;
                item.zeroIncomeForms.put(p, formName);
                onlyForm = formName;
                String reference = DocumentPolicy.REFERENCE_ONLY.contains(p) ? ' (reference only)' : '';
                List<String> formAsked = formName != null ? ZERO_INCOME_FORM : NO_PAPER;
                addPart(parts, 'If no, for ' + shortName(p) + reference + ': ' + (formName != null ? formName : 'no published form, so a person decides'), new List<String>{ p }, null, formAsked);
            }
            item.id = 'income-or-zero';
            item.kind = 'income_or_zero';
            String ifNo = needy.size() > 1
                ? 'each program\'s zero-income form'
                : (onlyForm != null ? shortName(needy[0]) + '\'s zero-income form' : 'a person confirms it with the household');
            item.text = 'Is there any income in the household? If yes, income papers. If no, ' + ifNo + '.';
            item.programs = needy;
            item.parts = parts.items;
            items.add(item);
            return items;
        }

        for (DocumentModel.Member p : people(sources)) {
            Boolean hasIncome = false;
            for (Source s : income) {
                if (s.memberKey == p.key) {
                    hasIncome = true;
                }
            }
            if (hasIncome) {
                continue;
            }
            List<String> programs = new List<String>();
            for (String program : needy) {
                Boolean covered = false;
                for (Source s : sources) {
                    if (s.memberKey == p.key && coversSource(program, s)) {
                        covered = true;
                    }
                }
                if (!covered) {
                    programs.add(program);
                }
            }
            if (programs.isEmpty()) {
                continue;
            }
            Parts parts = new Parts();
            addPart(parts, 'a pay stub for every payday ' + window + ', or ' + socialSecurityLetter(programs), programs, null, STUB_OR_LETTER);
            DocumentModel.NeedItem item = new DocumentModel.NeedItem();
            item.id = 'person-' + p.key;
            item.kind = 'member_income';
            item.text = sentence(p.name, parts.items) + ' If ' + p.name + ' has no income, a person confirms it with the household.';
            item.programs = programs;
            item.parts = parts.items;
            item.memberKey = p.key;
            item.person = p.name;
            items.add(item);
        }

        for (Source source : income) {
            List<String> wants = new List<String>();
            for (String p : needy) {
                if (!coversSource(p, source)) {
                    wants.add(p);
                }
            }
            if (wants.isEmpty()) {
                continue;
            }
            DocumentModel.NeedItem item = source.kind == 'job' ? jobItem(source, wants) : socialSecurityItem(source, wants);
            if (item != null) {
                items.add(item);
            }
        }
        return items;
    }
}
