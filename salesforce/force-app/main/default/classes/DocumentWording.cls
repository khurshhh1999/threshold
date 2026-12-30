/**
 * Words for the request to a household, ported from buildRequestTemplate and
 * safeEmployer in src/lib/documents/wording.ts. The checker decides what is
 * asked for; this class only words it, always from the template.
 *
 * Text read from a paper is untrusted data. An employer name is shown only
 * when it has the shape of a business name; "your job" stands in for the rest.
 * That lowers the risk of a paper talking to a model. It doesn't remove it.
 */
public with sharing class DocumentWording {
    private static final String OPENING = 'Hello. Thank you for the papers you have sent so far. To finish looking at your income, we need a few more things.';
    /** For a household that has sent nothing yet: no thanks for papers that never came. */
    private static final String OPENING_NO_PAPERS = 'Hello. To finish looking at your household\'s income, we need a few papers from you.';
    private static final String CLOSING = 'You can give copies of these papers to the person helping you. If something is hard to find, please tell them. We are here to help.';
    private static final String NOTHING_NEEDED = 'Thank you. There is nothing more to ask for right now.';

    /** Program names a household would recognise, never the internal ids. */
    private static final Map<String, String> PLAIN_PROGRAM = new Map<String, String>{
        'dc-liheap' => 'energy bill help',
        'dcseu-iq' => 'home energy upgrades',
        'dc-solar-for-all' => 'community solar',
        'dc-lead-reduction' => 'lead repairs'
    };

    /**
     * Words a plain name must not hold, the same lists as the website's. Its
     * patterns for symbols, "@" and web addresses with a slash are left out:
     * NAME_SHAPE already refuses those characters.
     */
    private static final List<Pattern> FORBIDDEN = new List<Pattern>{
        Pattern.compile('--'),
        Pattern.compile('(?i)www\\.|\\b[a-z0-9-]+\\.(com|org|gov|net|io|us|info|biz|co|me|app)\\b'),
        Pattern.compile('(?i)\\b(call|calls|calling|phone|telephone|e-?mail|fax|text (us|me)|website|web ?site|online|portal|visit|office|address|street|avenue|suite|room|hotline|contact)\\b'),
        Pattern.compile('(?i)\\b(will|won\'t|wont|shall|guarantee\\w*|promis\\w*|ensur\\w*|definitely|certainly|surely|right away|immediately|soon|quickly|fast)\\b|\'ll\\b'),
        Pattern.compile('(?i)\\b(eligib\\w*|ineligib\\w*|qualif\\w*|approv\\w*|accept\\w*|den(y|ies|ied|ial)|reject\\w*|entitle\\w*|grant\\w*|decision\\w*|decide\\w*|enroll\\w*|discount\\w*|credit\\w*|savings?|save[ds]?|refund\\w*|money|free|award(?!\\s+letter)\\w*|benefit amount)\\b'),
        Pattern.compile('(?i)\\b(deadline|due|late|lose|loses|losing|lost|close[ds]?|closing|cancel\\w*|terminat\\w*|penalt\\w*|legal\\w*|law|lawsuit|fraud\\w*|police|report(ed|ing)? (you|to)|withdraw\\w*|suspend\\w*|shut ?off|disconnect\\w*|evict\\w*|fine[ds]?|consequence\\w*|or else|fail\\w*|warning|must|required|requirement|urgent\\w*|final notice)\\b'),
        Pattern.compile('(?i)\\b(today|tonight|tomorrow|yesterday|asap|within|next (week|month)|this (week|month)|days?|weeks?|hours?|minutes?)\\b'),
        Pattern.compile('(?i)\\b(ignore\\w*|instruction\\w*|prompt\\w*|ai|chatbot|model|assistant|system)\\b'),
        Pattern.compile('(?i)\\b(ssn|social security number|xxx)\\b')
    };
    private static final Integer MAX_NAME = 40;
    /** One capitalised word of a name: letters, with at most two hyphens, apostrophes or ampersands inside. */
    private static final String NAME_WORD = '[A-Z][A-Za-z]*(?:[&\'-][A-Za-z]+){0,2}';
    /**
     * What counts as an employer name: one capitalised word, or two to four
     * that end in a kind of business. A real name of another shape becomes
     * "your job", which is safe but less helpful.
     */
    private static final Pattern NAME_SHAPE = Pattern.compile(
        NAME_WORD + '|' + NAME_WORD + '(?: (?:& )?' + NAME_WORD + '){0,2} (?:& )?'
        + '(?:Associates|Bakery|Bank|Brothers|Builders|Cafe|Care|Center|Centers|Cleaners|Cleaning|Clinic|Co|Company|Construction|Consulting|Contractors|Corp|Corporation'
        + '|Deli|Diner|Electric|Electrical|Foods|Foundation|Grill|Grocers|Grocery|Group|Hardware|Health|Healthcare|Hospital|Hotel|Hotels|Inc|Industries|Kitchen'
        + '|Landscaping|Laundry|Library|LLC|Logistics|Ltd|Market|Markets|Movers|Partners|Pharmacy|Plumbing|Printing|Restaurant|Salon|School|Schools|Seafood'
        + '|Security|Service|Services|Shop|Shops|Staffing|Store|Stores|Supply|Systems|Transit|Transport|Trucking|University|Works)\\.?'
    );
    private static final Pattern FIRST_NAME = Pattern.compile('[A-Z][A-Za-z\'-]{0,30}');
    /** The only words a printed pay frequency may hold and still be quoted. */
    private static final Pattern FREQUENCY_TEXT = Pattern.compile(
        '(?i)(?:(?:pay|paid|payroll|frequency|schedule|period|bi|semi|biweekly|bimonthly|semimonthly|weekly|monthly|fortnightly|annual|annually|yearly|once|twice|every|each|other|per|a|two|2|2x|times|week|weeks|month|months|year)[ .,:-]*){1,8}'
    );
    @TestVisible
    private static Map<String, String> employers = new Map<String, String>();

    // ------------------------------------------------------------------
    // Text read from a paper

    private static String squash(String s) {
        return s.replaceAll('[\\u2018\\u2019]', '\'').replaceAll('[ \\t]+', ' ').trim();
    }

    private static Boolean isForbidden(String s) {
        for (Pattern p : FORBIDDEN) {
            if (p.matcher(s).find()) {
                return true;
            }
        }
        return false;
    }

    /** The employer name when it has the shape of one and holds no forbidden word, else null. */
    public static String safeEmployer(String name) {
        if (String.isBlank(name)) {
            return null;
        }
        if (!employers.containsKey(name)) {
            String s = squash(name);
            Boolean plain = s.length() >= 2 && s.length() <= MAX_NAME && NAME_SHAPE.matcher(s).matches() && !isForbidden(s);
            employers.put(name, plain ? s : null);
        }
        return employers.get(name);
    }

    /** A printed pay frequency in quotes when it holds only pay-schedule words, else null. */
    public static String quotedFrequency(String printed) {
        if (String.isBlank(printed)) {
            return null;
        }
        String s = squash(printed);
        return s.length() <= 60 && FREQUENCY_TEXT.matcher(s).matches() ? '"' + s + '"' : null;
    }

    private static String firstName(String full) {
        if (String.isBlank(full)) {
            return null;
        }
        String first = squash(full).split(' ')[0];
        return FIRST_NAME.matcher(first).matches() && !isForbidden(first) ? first : null;
    }

    // ------------------------------------------------------------------
    // Who and which job an item is about

    /** The request is addressed to the first member. */
    private static Boolean isYou(String memberKey) {
        return memberKey == null || memberKey == 'm1';
    }

    /** "your job", "your other job" or "another job", for a job with no employer name that can be shown. */
    public static String jobWords(String memberKey, String jobKey, String person) {
        Boolean second = jobKey != null && jobKey != 'a';
        if (isYou(memberKey)) {
            return second ? 'your other job' : 'your job';
        }
        String who = firstName(person);
        return who == null ? 'another job' : who + '\'s ' + (second ? 'other ' : '') + 'job';
    }

    private static String forPrograms(List<String> programs) {
        List<String> names = new List<String>();
        for (String p : DocumentPolicy.PROGRAM_IDS) {
            if (programs.contains(p)) {
                names.add(PLAIN_PROGRAM.get(p));
            }
        }
        return names.isEmpty() ? '' : ' (for ' + DocumentDates.listWords(names) + ')';
    }

    // ------------------------------------------------------------------
    // Template

    /** What an item asks for, one line each. With no current stub, the stubs are asked for once for every program. */
    private static List<String> asks(DocumentModel.NeedItem item) {
        List<String> lines = new List<String>();
        Integer start = 0;
        if (item.stubsWanted != null) {
            List<String> programs = new List<String>();
            for (Integer i = 0; i < item.stubParts; i++) {
                programs.addAll(item.parts[i].programs);
            }
            lines.add(item.stubsWanted + forPrograms(programs));
            start = item.stubParts;
        }
        for (Integer i = start; i < item.parts.size(); i++) {
            lines.add(item.parts[i].text + forPrograms(item.parts[i].programs));
        }
        return lines;
    }

    public static String block(DocumentModel.NeedItem item) {
        Boolean you = isYou(item.memberKey);
        String who = you ? null : firstName(item.person);
        String owner = you ? 'your' : (who != null ? who + '\'s' : 'the');
        List<String> lines = asks(item);
        String heading;
        if (item.kind == 'pay_stubs' || item.kind == 'pay_frequency') {
            heading = 'From ' + (item.employer != null
                ? (you ? 'your' : 'the') + ' job at ' + item.employer
                : jobWords(item.memberKey, item.jobKey, item.person)) + ', please send:';
        } else if (item.kind == 'social_security') {
            heading = 'For ' + owner + ' Social Security, please send:';
        } else if (item.kind == 'benefit_letter') {
            heading = 'For ' + owner + ' benefit letter, please send:';
        } else if (item.kind == 'member_income') {
            String name = you ? 'you' : (who != null ? who : 'this person');
            heading = 'For ' + name + ', please send:';
            lines.add('If ' + name + (you ? ' have' : ' has') + ' no income, please tell the person helping you');
        } else {
            heading = 'Does anyone in your home have income right now?';
            lines = new List<String>{ 'If yes, please send ' + item.parts[0].text.removeStart('If yes: ') + forPrograms(item.parts[0].programs) };
            for (String p : item.programs) {
                String form = item.zeroIncomeForms.get(p);
                lines.add('If no one has income, for ' + PLAIN_PROGRAM.get(p) + ': ' + (form != null ? form : 'there is no form to send, so please tell the person helping you'));
            }
        }
        return heading + '\n- ' + String.join(lines, '\n- ');
    }

    /**
     * What a household is asked for: the checker's list without the parts only
     * a reference-only program (Lead) wants. These are copies, so the
     * checker's full list for staff is not changed.
     */
    public static List<DocumentModel.NeedItem> householdItems(List<DocumentModel.NeedItem> items) {
        List<DocumentModel.NeedItem> out = new List<DocumentModel.NeedItem>();
        for (DocumentModel.NeedItem original : items) {
            DocumentModel.NeedItem item = householdItem(original);
            if (!item.parts.isEmpty()) {
                out.add(item);
            }
        }
        return out;
    }

    private static DocumentModel.NeedItem householdItem(DocumentModel.NeedItem original) {
        DocumentModel.NeedItem item = new DocumentModel.NeedItem();
        item.id = original.id;
        item.kind = original.kind;
        item.text = original.text;
        item.memberKey = original.memberKey;
        item.jobKey = original.jobKey;
        item.person = original.person;
        item.employer = original.employer;
        item.stubsWanted = original.householdStubsWanted;
        item.programs = withoutReferenceOnly(original.programs);
        for (String program : item.programs) {
            if (original.zeroIncomeForms.containsKey(program)) {
                item.zeroIncomeForms.put(program, original.zeroIncomeForms.get(program));
            }
        }
        for (Integer i = 0; i < original.parts.size(); i++) {
            DocumentModel.NeedPart part = new DocumentModel.NeedPart();
            part.text = original.parts[i].text;
            part.dates = original.parts[i].dates;
            part.programs = withoutReferenceOnly(original.parts[i].programs);
            if (part.programs.isEmpty()) {
                continue;
            }
            item.parts.add(part);
            if (i < original.stubParts) {
                item.stubParts++;
            }
        }
        return item;
    }

    private static List<String> withoutReferenceOnly(List<String> programs) {
        List<String> kept = new List<String>();
        for (String program : programs) {
            if (!DocumentPolicy.REFERENCE_ONLY.contains(program)) {
                kept.add(program);
            }
        }
        return kept;
    }

    /** False when nothing is needed, or when only a reference-only program wants something. */
    public static Boolean hasHouseholdRequest(DocumentModel.HouseholdCheck check) {
        return !householdItems(check.stillNeeded).isEmpty();
    }

    /** The whole request as the household would read it, the same text the website's template gives. */
    public static String requestText(DocumentModel.HouseholdCheck check) {
        if (!hasHouseholdRequest(check)) {
            return check.stillNeeded.isEmpty() ? NOTHING_NEEDED : '';
        }
        List<String> blocks = new List<String>{ check.noPapers ? OPENING_NO_PAPERS : OPENING };
        for (DocumentModel.NeedItem item : householdItems(check.stillNeeded)) {
            blocks.add(block(item));
        }
        blocks.add(CLOSING);
        return String.join(blocks, '\n\n');
    }
}
