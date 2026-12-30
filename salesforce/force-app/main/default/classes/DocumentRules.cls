/**
 * Reads the document rules from Document_Rule__mdt. The records are generated
 * from src/lib/documents/rules.ts, so the website and Salesforce read the same
 * rules. One query per transaction, in user mode.
 */
public with sharing class DocumentRules {
    public class RuleException extends Exception {
    }

    public class Rule {
        public String id;
        public String program;
        public String role;
        public String paper;
        public String outcome;
        public String reason;
        public String quote;
        public String section;
        public String conflict;
        public String sourceTitle;
        public String url;
        public String sourceDate;
        public String sourceDateNote;
        public Boolean confirmedByStaff = false;
        public String checkedOn;
        public String caveat;
        public String form;
        /** Who the paper or form comes from: a key of DocumentPolicy.PAPER_SOURCES, or null when nothing recorded says. */
        public String comesFrom;
        /** Where comesFrom was taken from. */
        public String comesFromNote;
        public List<String> benefits = new List<String>();
        public List<String> uses = new List<String>();
        public List<String> alsoCites = new List<String>();
        /** Age bands, oldest limit last: days and the label inside that limit. */
        public List<Integer> ageDays = new List<Integer>();
        public List<String> ageLabels = new List<String>();
        public String ageOtherwise;
        public String ageAssumption;
        public Integer windowDays;
        public String windowAssumption;
        public Map<String, Integer> perYear = new Map<String, Integer>();
        public String yearlyOtherwise;
        public Integer consecutiveMin;
        public Boolean consecutiveNeedsForm = false;
        public Integer pastYearsCount;
        public Boolean pastYearsSameEmployer = false;
        public Boolean pastYearsNeedsForm = false;
        public Boolean calendarYear = false;
        public Boolean coversHousehold = false;

        public Boolean hasAge() {
            return !ageDays.isEmpty();
        }
        public Boolean hasYearly() {
            return yearlyOtherwise != null;
        }
        /** A source date as precise as the source allows: a day, a month or a year. */
        private String sourceDateText() {
            if (sourceDate == null) {
                return sourceDateNote != null ? sourceDateNote : 'No date recorded';
            }
            Date day = DocumentDates.parseIso(sourceDate);
            if (day != null) {
                return 'Source date ' + DocumentDates.formatDate(day);
            }
            Date month = DocumentDates.parseIso(sourceDate + '-01');
            return 'Source date ' + (month != null ? DocumentDates.formatDate(month).substringAfter(' ') : sourceDate);
        }
        /** Title, section, dates, quote, caveat and conflict, as the website lists them. */
        public String sourceLine() {
            return sourceTitle + (section != null ? ', section ' + section : '') + '. ' + sourceDateText() +
                '. Checked ' + DocumentDates.formatDate(DocumentDates.parseIso(checkedOn)) +
                '. Confirmed by program staff: ' + (confirmedByStaff ? 'Yes' : 'No') + '.' +
                (quote != null ? ' Quote: "' + quote + '"' : '') +
                (caveat != null ? ' Caveat: ' + caveat + '.' : '') +
                (conflict != null ? ' Conflict: ' + conflict : '');
        }
    }

    @TestVisible
    private static List<Rule> cache;

    public static List<Rule> all() {
        if (cache != null) {
            return cache;
        }
        List<Rule> loaded = new List<Rule>();
        for (Document_Rule__mdt r : [
            SELECT
                DeveloperName,
                Rule_Id__c,
                Program__c,
                Role__c,
                Paper__c,
                Benefits__c,
                Outcome__c,
                Uses__c,
                Age_Bands__c,
                Age_Otherwise__c,
                Age_Assumption__c,
                Window_Days__c,
                Window_Assumption__c,
                Yearly_Per_Year__c,
                Yearly_Otherwise__c,
                Consecutive_Min__c,
                Consecutive_Needs_Form__c,
                Past_Years_Count__c,
                Past_Years_Same_Employer__c,
                Past_Years_Needs_Form__c,
                Calendar_Year__c,
                Covers_Household__c,
                Reason__c,
                Quote__c,
                Section__c,
                Conflict__c,
                Also_Cites__c,
                Source_Title__c,
                Source_URL__c,
                Source_Date__c,
                Source_Date_Note__c,
                Confirmed_By_Staff__c,
                Checked_On__c,
                Caveat__c,
                Form__c,
                Comes_From__c,
                Comes_From_Note__c,
                Sort_Order__c
            FROM Document_Rule__mdt
            WITH USER_MODE
            ORDER BY Sort_Order__c
        ]) {
            loaded.add(toRule(r));
        }
        if (loaded.isEmpty()) {
            throw new RuleException('No document rules are loaded. Deploy the Document_Rule__mdt records.');
        }
        cache = loaded;
        return cache;
    }

    private static List<String> split(String value) {
        return String.isBlank(value) ? new List<String>() : value.split(';');
    }

    private static Integer whole(Decimal value) {
        return value == null ? null : value.intValue();
    }

    private static Rule toRule(Document_Rule__mdt r) {
        Rule rule = new Rule();
        rule.id = r.Rule_Id__c;
        rule.program = r.Program__c;
        rule.role = r.Role__c;
        rule.paper = r.Paper__c;
        rule.outcome = r.Outcome__c;
        rule.reason = r.Reason__c;
        rule.quote = r.Quote__c;
        rule.section = r.Section__c;
        rule.conflict = r.Conflict__c;
        rule.sourceTitle = r.Source_Title__c;
        rule.url = r.Source_URL__c;
        rule.sourceDate = r.Source_Date__c;
        rule.sourceDateNote = r.Source_Date_Note__c;
        rule.confirmedByStaff = r.Confirmed_By_Staff__c == true;
        rule.checkedOn = r.Checked_On__c;
        rule.caveat = r.Caveat__c;
        rule.form = r.Form__c;
        rule.comesFrom = r.Comes_From__c;
        rule.comesFromNote = r.Comes_From_Note__c;
        rule.benefits = split(r.Benefits__c);
        rule.uses = split(r.Uses__c);
        rule.alsoCites = split(r.Also_Cites__c);
        for (String band : split(r.Age_Bands__c)) {
            List<String> pair = band.split(':');
            rule.ageDays.add(Integer.valueOf(pair[0]));
            rule.ageLabels.add(pair[1]);
        }
        rule.ageOtherwise = r.Age_Otherwise__c;
        rule.ageAssumption = r.Age_Assumption__c;
        rule.windowDays = whole(r.Window_Days__c);
        rule.windowAssumption = r.Window_Assumption__c;
        for (String entry : split(r.Yearly_Per_Year__c)) {
            List<String> pair = entry.split(':');
            rule.perYear.put(pair[0], Integer.valueOf(pair[1]));
        }
        rule.yearlyOtherwise = r.Yearly_Otherwise__c;
        rule.consecutiveMin = whole(r.Consecutive_Min__c);
        rule.consecutiveNeedsForm = r.Consecutive_Needs_Form__c == true;
        rule.pastYearsCount = whole(r.Past_Years_Count__c);
        rule.pastYearsSameEmployer = r.Past_Years_Same_Employer__c == true;
        rule.pastYearsNeedsForm = r.Past_Years_Needs_Form__c == true;
        rule.calendarYear = r.Calendar_Year__c == true;
        rule.coversHousehold = r.Covers_Household__c == true;
        return rule;
    }

    public static Rule byId(String ruleId) {
        for (Rule r : all()) {
            if (r.id == ruleId) {
                return r;
            }
        }
        throw new RuleException('Unknown document rule ' + ruleId);
    }

    @TestVisible
    private static Map<String, Rule> paperCache = new Map<String, Rule>();

    /** The first paper rule for this program, kind of paper and, for letters, benefit. */
    public static Rule paperRule(String program, String paperKind, String benefit) {
        String cacheKey = program + '|' + paperKind + '|' + benefit;
        Rule cached = paperCache.get(cacheKey);
        if (cached != null) {
            return cached;
        }
        for (Rule r : all()) {
            if (r.role != 'paper' || r.program != program || r.paper != paperKind) {
                continue;
            }
            if (paperKind != 'benefit_letter' || (benefit != null && r.benefits.contains(benefit))) {
                paperCache.put(cacheKey, r);
                return r;
            }
        }
        throw new RuleException('No ' + program + ' rule for ' + paperKind + (benefit != null ? ' (' + benefit + ')' : ''));
    }
}
