/**
 * Checks model-written text against the facts Apex locked. It checks words,
 * not meaning: it can't tell a good translation from a poor one, or "bring"
 * from "do not bring".
 *
 * 1. locked() turns what the checker asks for into facts, one per thing asked.
 * 2. promptFacts() is all the writing template is given.
 * 3. validate() refuses text that drops, changes or adds a fact.
 * 4. key() ties an approval line to the exact text and the exact facts.
 */
public with sharing class DocumentRewrites {
    public static final Integer MAX_TEXT = 4000;
    public static final Integer MAX_SHORT = 320;
    public static final Integer MAX_LOCKS = 16000;
    public static final String SEND = 'You can give copies of these papers to the person helping you.';
    public static final String SEND_ES = 'Puede entregar copias de estos documentos a la persona que le ayuda.';
    public static final Set<String> WRITTEN_VERSIONS = new Set<String>{ 'plain', 'spanish', 'short' };
    private static final String TEMPLATE = 'template';
    private static final String CANNOT_LOCK = 'This request asks for something the rewrite check does not know, so it can only be sent as the original template. Nothing was saved.';
    /** Stands in for a phrase already checked, so what is left can be searched for additions. */
    private static final String DONE = ' _ ';
    private static final String NUMBER_WORDS = String.join(DocumentGlossary.NUMBERS, '|') + '|' + String.join(DocumentGlossary.NUMBERS_ES, '|');
    private static final String PRINTED_DATE = '\\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \\d{4}';

    public class RewriteException extends Exception {}

    /** A date and what the sentence says about it. A window has two dates, the rest have one. */
    public class LockedDate {
        /** since: that day or later. window: from one day to another. by: that day at the latest. on: exactly that day. */
        public String relation;
        public List<String> english = new List<String>();
        public List<String> spanish = new List<String>();
    }

    /** One thing the household is asked for. The rewrite must give it one block, starting with the marker. */
    public class Fact {
        public String marker;
        /** The checker's own sentence. Everything below is read from it. */
        public String wanted;
        public String employer;
        public List<LockedDate> dates = new List<LockedDate>();
        public List<Integer> counts = new List<Integer>();
        public List<Integer> years = new List<Integer>();
        /** Names of glossary terms: papers and conditions. */
        public List<String> terms = new List<String>();
        public List<String> programs = new List<String>();
    }

    public class Content {
        public List<Fact> items = new List<Fact>();
        public String version;
        public String snapshot;
    }

    /** What is saved beside the clean text, so approving can run the whole check again. */
    public class Stored {
        public String facts;
        public String markedText;
    }

    // ------------------------------------------------------------------
    // 1. The facts to lock

    /** The facts for one version. The template version is Apex's own text, so its facts are kept as sentences and not read further. */
    public static Content locked(DocumentModel.HouseholdCheck check, String version) {
        if (version != TEMPLATE && !WRITTEN_VERSIONS.contains(version)) {
            throw new RewriteException('Choose template, plain English, Spanish or short.');
        }
        requireUsableReplyBy(check);
        Content content = new Content();
        content.version = version;
        for (DocumentModel.NeedItem item : DocumentWording.householdItems(check.stillNeeded)) {
            content.items.addAll(factsFor(item));
        }
        if (!content.items.isEmpty() && check.replyBy != null) {
            Fact reply = new Fact();
            reply.marker = '[reply]';
            reply.wanted = 'reply by ' + DocumentDates.formatDate(check.replyBy);
            content.items.add(reply);
        }
        if (version != TEMPLATE) {
            for (Fact fact : content.items) {
                readFacts(fact);
            }
        }
        content.snapshot = JSON.serialize(content.items);
        if (content.snapshot.length() > MAX_LOCKS) {
            throw new RewriteException('The locked facts are too long. Use the original template.');
        }
        return content;
    }

    public static void requireUsableReplyBy(DocumentModel.HouseholdCheck check) {
        if (check.replyBy != null && check.replyBy < check.reviewDate) {
            throw new RewriteException('The reply-by date is before the review date. An approver needs to correct it.');
        }
    }

    /** One fact for each thing an item asks for, so a date or a count can't move from one paper to another. */
    private static List<Fact> factsFor(DocumentModel.NeedItem item) {
        List<Fact> facts = new List<Fact>();
        if (item.kind == 'income_or_zero') {
            addFact(facts, item, 'if someone has income: ' + item.parts[0].text.removeStart('If yes: '), item.parts[0].programs);
            for (String program : item.programs) {
                String form = item.zeroIncomeForms.get(program);
                String wanted = form != null ? form : 'there is no form to send, so please tell the person helping you';
                addFact(facts, item, 'if no one has income: ' + wanted, new List<String>{ program });
            }
            return facts;
        }
        Integer firstPart = 0;
        if (item.stubsWanted != null) {
            // The stubs are asked for once, in one sentence that covers the first parts.
            List<String> programs = new List<String>();
            for (Integer i = 0; i < item.stubParts; i++) {
                programs.addAll(item.parts[i].programs);
            }
            addFact(facts, item, item.stubsWanted, programs);
            firstPart = item.stubParts;
        }
        for (Integer i = firstPart; i < item.parts.size(); i++) {
            addFact(facts, item, item.parts[i].text, item.parts[i].programs);
        }
        if (item.kind == 'member_income') {
            addFact(facts, item, 'if no one has income: please tell the person helping you', new List<String>());
        }
        return facts;
    }

    private static void addFact(List<Fact> facts, DocumentModel.NeedItem item, String wanted, List<String> programs) {
        Fact fact = new Fact();
        fact.marker = facts.isEmpty() ? '[' + item.id + ']' : '[' + item.id + '#' + (facts.size() + 1) + ']';
        fact.employer = DocumentWording.safeEmployer(item.employer);
        fact.wanted = whose(item, fact.employer) + wanted;
        for (String program : DocumentPolicy.PROGRAM_IDS) {
            if (programs.contains(program)) {
                fact.programs.add(program);
            }
        }
        facts.add(fact);
    }

    /** Says whose paper it is when no employer name does. A person's name is never used. */
    private static String whose(DocumentModel.NeedItem item, String employer) {
        if (employer != null) {
            return '';
        }
        if (item.kind == 'pay_stubs' || item.kind == 'pay_frequency') {
            return 'from ' + DocumentWording.jobWords(item.memberKey, item.jobKey, null) + ': ';
        }
        Boolean someoneElse = item.memberKey != null && item.memberKey != 'm1';
        return someoneElse ? 'for another person in your home: ' : '';
    }

    /**
     * Reads the dates, numbers, papers and conditions from the checker's own
     * sentence. If any word is left over, there is a fact here this class
     * can't lock, so no rewrite is allowed.
     */
    private static void readFacts(Fact fact) {
        String rest = withFullDates(fact.wanted);
        rest = readDates(fact, 'window', 'from (' + PRINTED_DATE + ') to (' + PRINTED_DATE + ')', rest);
        rest = readDates(fact, 'since', 'on or after (' + PRINTED_DATE + ')', rest);
        rest = readDates(fact, 'since', '(' + PRINTED_DATE + ') or later', rest);
        rest = readDates(fact, 'by', 'by (' + PRINTED_DATE + ')', rest);
        rest = readDates(fact, 'on', '(' + PRINTED_DATE + ')', rest);

        Matcher years = Pattern.compile('\\b20\\d{2}\\b').matcher(rest);
        while (years.find()) {
            fact.years.add(Integer.valueOf(years.group()));
        }
        rest = years.replaceAll(DONE);

        for (DocumentGlossary.Term term : DocumentGlossary.TERMS) {
            if (term.source == null) {
                continue;
            }
            Matcher found = DocumentGlossary.words(term.source, rest);
            if (found.find()) {
                fact.terms.add(term.name);
                rest = found.replaceAll(DONE);
            }
        }
        for (Integer n = 0; n < DocumentGlossary.NUMBERS.size(); n++) {
            Matcher found = DocumentGlossary.words(DocumentGlossary.NUMBERS[n] + '|' + n, rest);
            if (found.find()) {
                fact.counts.add(n);
                rest = found.replaceAll(DONE);
            }
        }
        Matcher leftOver = Pattern.compile('[A-Za-z0-9]{2,}|\\d').matcher(rest);
        while (leftOver.find()) {
            if (!DocumentGlossary.FILLER.contains(leftOver.group().toLowerCase())) {
                throw new RewriteException(CANNOT_LOCK);
            }
        }
    }

    /** "13 Nov and 27 Nov 2026" names a year once. Each date is given its own, so none is missed. */
    private static String withFullDates(String sentence) {
        String full = sentence;
        Pattern shortDate = Pattern.compile('(\\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec))((?:,| and) [^;]*?)(\\d{4})');
        Integer passes = 0;
        Matcher m = shortDate.matcher(full);
        while (m.find() && passes < 20) {
            full = full.substring(0, m.start()) + m.group(1) + ' ' + m.group(3) + m.group(2) + m.group(3) + full.substring(m.end());
            m = shortDate.matcher(full);
            passes++;
        }
        return full;
    }

    private static String readDates(Fact fact, String relation, String expression, String sentence) {
        Matcher found = Pattern.compile(expression).matcher(sentence);
        while (found.find()) {
            LockedDate day = new LockedDate();
            day.relation = relation;
            for (Integer i = 1; i <= found.groupCount(); i++) {
                day.english.add(found.group(i));
                day.spanish.add(spanishDate(found.group(i)));
            }
            fact.dates.add(day);
        }
        return found.replaceAll(DONE);
    }

    /** "16 Nov 2026" as "16 de noviembre de 2026". */
    private static String spanishDate(String printed) {
        List<String> parts = printed.split(' ');
        Integer month = DocumentGlossary.MONTHS.indexOf(parts[1]);
        return parts[0] + ' de ' + DocumentGlossary.MONTHS_ES[month] + ' de ' + parts[2];
    }

    // ------------------------------------------------------------------
    // 2. What the writing template is given

    /** The facts, with the words to use for each in the version's language. No names of people, addresses, amounts, record Ids or keys. */
    public static String promptFacts(Content content, String failure) {
        Boolean inSpanish = content.version == 'spanish';
        List<Map<String, Object>> items = new List<Map<String, Object>>();
        for (Fact fact : content.items) {
            Map<String, Object> item = new Map<String, Object>{
                'marker' => fact.marker,
                'meaning' => withFullDates(fact.wanted),
                'useOnePhraseFromEachList' => phraseLists(fact, inSpanish)
            };
            if (fact.employer != null) {
                item.put('papersAreFromEmployer', fact.employer);
            }
            if (!fact.programs.isEmpty()) {
                item.put('lastSentenceOfThisItem', programSentence(fact, inSpanish));
            }
            items.add(item);
        }
        Map<String, Object> data = new Map<String, Object>{
            'askForPapersWith' => inSpanish ? 'Por favor, entregue' : 'Please send',
            'items' => items,
            'sendingSentenceWrittenOnceAfterTheLastItem' => inSpanish ? SEND_ES : SEND
        };
        if (failure != null) {
            data.put('failedCheckToCorrect', failure);
        }
        return JSON.serialize(data);
    }

    /** For example "This is for energy bill help, home energy upgrades and community solar." */
    private static String programSentence(Fact fact, Boolean inSpanish) {
        List<String> names = new List<String>();
        for (String program : fact.programs) {
            names.add(DocumentGlossary.byName(program).phrases(inSpanish)[0]);
        }
        String last = names.remove(names.size() - 1);
        String all = names.isEmpty() ? last : String.join(names, ', ') + (inSpanish ? ' y ' : ' and ') + last;
        return (inSpanish ? 'Esto es para ' : 'This is for ') + all + '.';
    }

    /** One pay stub or several, as the checker's sentence says it. */
    private static List<String> payStubPhrases(Fact fact, Boolean inSpanish) {
        if (fact.wanted.contains('pay stubs')) {
            return new List<String>{ inSpanish ? 'recibos de sueldo' : 'pay stubs' };
        }
        return new List<String>{ inSpanish ? 'recibo de sueldo' : 'pay stub' };
    }

    private static List<List<String>> phraseLists(Fact fact, Boolean inSpanish) {
        List<List<String>> phrases = new List<List<String>>();
        for (Integer n : fact.counts) {
            phrases.add(new List<String>{ inSpanish ? DocumentGlossary.NUMBERS_ES[n] : DocumentGlossary.NUMBERS[n] });
        }
        for (Integer year : fact.years) {
            phrases.add(new List<String>{ String.valueOf(year) });
        }
        for (String name : fact.terms) {
            phrases.add(name == 'pay stub' ? payStubPhrases(fact, inSpanish) : DocumentGlossary.byName(name).phrases(inSpanish));
        }
        for (LockedDate day : fact.dates) {
            phrases.add(datePhrases(day, inSpanish));
        }
        return phrases;
    }

    private static List<String> datePhrases(LockedDate day, Boolean inSpanish) {
        String first = inSpanish ? day.spanish[0] : day.english[0];
        if (day.relation == 'since') {
            return inSpanish
                ? new List<String>{ 'el ' + first + ' o después', 'a partir del ' + first }
                : new List<String>{ 'on or after ' + first, first + ' or later' };
        }
        if (day.relation == 'window') {
            return new List<String>{ inSpanish ? 'del ' + first + ' al ' + day.spanish[1] : 'from ' + first + ' to ' + day.english[1] };
        }
        if (day.relation == 'by') {
            return new List<String>{ inSpanish ? 'a más tardar el ' + first : 'by ' + first };
        }
        return new List<String>{ inSpanish ? 'el ' + first : first };
    }

    // ------------------------------------------------------------------
    // 3. The check

    /** Null when every fact is there and nothing recognised was added. Otherwise the first thing that is wrong. */
    public static String validate(Content content, String text) {
        if (content.items.isEmpty()) {
            return 'Nothing needs to be asked of the household. Lead is reference only. There is nothing to approve.';
        }
        if (String.isBlank(text)) {
            return 'The rewritten text is missing.';
        }
        String cleaned = clean(text);
        if (content.version == 'short' && cleaned.length() > MAX_SHORT) {
            return 'The short version is longer than ' + MAX_SHORT + ' characters.';
        }
        if (text.length() > MAX_TEXT) {
            return 'The rewrite is longer than ' + MAX_TEXT + ' characters.';
        }
        if (Pattern.compile('[^A-Za-z0-9áéíóúüñÁÉÍÓÚÜÑ¿ .,;:()\'"\u2018\u2019\u201C\u201D&\\r\\n-]').matcher(cleaned).find()) {
            return 'The rewrite uses a symbol that is not plain writing, such as a currency sign, a bracket or an exclamation mark.';
        }
        String send = content.version == 'spanish' ? SEND_ES : SEND;
        if (cleaned.countMatches(send) != 1) {
            return 'The fixed sentence saying how to send the papers is missing, changed or repeated.';
        }
        String failure = markerFailure(content, text);
        if (failure != null) {
            return failure;
        }
        Map<String, String> blocks = blocksByMarker(text.replace(send, ''));
        for (Fact fact : content.items) {
            failure = blockFailure(fact, blocks.get(fact.marker), content.version);
            if (failure != null) {
                return 'Item ' + fact.marker + ': ' + failure;
            }
        }
        // Words before the first marker belong to no item, so they may hold no facts at all.
        String opening = blocks.get('');
        failure = opening == '' ? null : additionFailure(new Fact(), DocumentGlossary.fold(opening), opening);
        return failure == null ? null : 'Before the first item: ' + failure;
    }

    /** The template sometimes writes "[ item]" for "[item]". Only spaces just inside a bracket are removed, never words. */
    public static String withTidyMarkers(String text) {
        return text == null ? null : text.replaceAll('\\[ +', '[').replaceAll(' +\\]', ']');
    }

    /** Each marker once, at the start of a line, and no others. */
    private static String markerFailure(Content content, String text) {
        Set<String> missing = new Set<String>();
        Set<String> expected = new Set<String>();
        for (Fact fact : content.items) {
            expected.add(fact.marker);
            missing.add(fact.marker);
        }
        Matcher markers = markerPattern().matcher(text);
        while (markers.find()) {
            String marker = markers.group();
            if (!expected.contains(marker)) {
                return 'The text has a marker that was not supplied. Copy each marker exactly, with no space inside its brackets.';
            }
            if (!missing.remove(marker)) {
                return 'Repeated item marker: ' + marker + '.';
            }
            if (markers.start() > 0 && text.substring(markers.start() - 1, markers.start()) != '\n') {
                return 'Start a new line for item ' + marker + '.';
            }
        }
        for (Fact fact : content.items) {
            if (missing.contains(fact.marker)) {
                return 'Item ' + fact.marker + ': the locked item is missing.';
            }
        }
        return null;
    }

    private static Pattern markerPattern() {
        return Pattern.compile('\\[[^\\]\\r\\n]+\\]');
    }

    /** The text after each marker, up to the next one. Words before the first marker are under a blank key. */
    private static Map<String, String> blocksByMarker(String text) {
        Map<String, String> blocks = new Map<String, String>();
        Matcher markers = markerPattern().matcher(text);
        String current = '';
        Integer start = 0;
        while (markers.find()) {
            blocks.put(current, text.substring(start, markers.start()).trim());
            current = markers.group();
            start = markers.end();
        }
        blocks.put(current, text.substring(start).trim());
        return blocks;
    }

    /**
     * Looks for each locked fact in one block and crosses it off when found.
     * Whatever is left then goes to additionFailure. The employer goes first,
     * so words inside its name are never read as facts.
     */
    private static String blockFailure(Fact fact, String block, String version) {
        Boolean inSpanish = version == 'spanish';
        String left = DocumentGlossary.fold(block);
        if (fact.employer != null) {
            Matcher employer = Pattern.compile('(?<![A-Za-z0-9])' + Pattern.quote(fact.employer) + '(?![A-Za-z0-9])').matcher(left);
            if (!employer.find()) {
                return 'the exact employer name is missing or changed.';
            }
            left = employer.replaceAll(DONE);
        }
        for (LockedDate day : fact.dates) {
            Matcher found = DocumentGlossary.words(dateExpression(day, inSpanish), left);
            if (!found.find()) {
                return 'the locked date is missing or changed. Write it as "' + datePhrases(day, inSpanish)[0] + '".';
            }
            left = found.replaceAll(DONE);
        }
        for (Integer year : fact.years) {
            Matcher found = DocumentGlossary.words(String.valueOf(year), left);
            if (!found.find()) {
                return 'the locked year ' + year + ' is missing or changed.';
            }
            left = found.replaceAll(DONE);
        }
        for (Integer n : fact.counts) {
            String numeral = (inSpanish ? DocumentGlossary.NUMBERS_ES[n] : DocumentGlossary.NUMBERS[n]) + '|' + n;
            // The number has to count the paper: at most five words between them, and no punctuation.
            Matcher counted = DocumentGlossary.words('(?:' + numeral + ')(?=(?: +[A-Za-z_-]+){0,5} +(?:' + paperExpression(fact, inSpanish) + '))', left);
            if (!counted.find()) {
                return 'the locked count ' + n + ' is missing or changed. Put it just before the paper it counts.';
            }
            left = DocumentGlossary.words(numeral, left).replaceAll(DONE);
        }
        for (String name : fact.terms) {
            DocumentGlossary.Term term = DocumentGlossary.byName(name);
            // Each fact uses up one mention, so "most recent" can't stand for "the newest" as well.
            Matcher found = DocumentGlossary.words(term.expression(inSpanish), left);
            if (!found.find()) {
                return 'the ' + term.kind + ' is missing: ' + name + '. Say it with words such as "' + term.phrases(inSpanish)[0] + '".';
            }
            left = left.substring(0, found.start()) + DONE + left.substring(found.end());
        }
        // Short may leave out which programs want the papers. The others may not.
        for (String program : fact.programs) {
            Matcher found = DocumentGlossary.words(DocumentGlossary.byName(program).expression(inSpanish), left);
            if (!found.find() && version != 'short') {
                return 'a program that wants this is missing: ' + DocumentGlossary.byName(program).phrases(inSpanish)[0] + '.';
            }
            left = found.replaceAll(DONE);
        }
        return additionFailure(fact, left, block);
    }

    /** The paper names a count may stand in front of. */
    private static String paperExpression(Fact fact, Boolean inSpanish) {
        List<String> papers = new List<String>();
        for (String name : fact.terms) {
            DocumentGlossary.Term term = DocumentGlossary.byName(name);
            if (term.kind == 'paper') {
                papers.add(term.expression(inSpanish));
            }
        }
        return String.join(papers, '|');
    }

    /** The date with the words that say how it applies, so "on or after" can't become "on" or "before". */
    private static String dateExpression(LockedDate day, Boolean inSpanish) {
        List<String> dates = new List<String>();
        for (Integer i = 0; i < day.english.size(); i++) {
            dates.add(inSpanish ? '(?:' + day.spanish[i] + '|' + day.english[i] + ')' : day.english[i]);
        }
        String first = dates[0];
        if (day.relation == 'since') {
            return inSpanish
                ? '(?:a partir del?|desde el) (?:dia )?' + first + '|' + first + ',? o (?:despues|posterior|mas tarde|en una fecha posterior|una fecha posterior)'
                : 'on or after ' + first + '|' + first + ',? or later';
        }
        if (day.relation == 'window') {
            return inSpanish
                ? '(?:del?|desde el|entre el) ' + first + ' (?:al?|hasta el|y el) ' + dates[1]
                : '(?:from|between) ' + first + ' (?:to|through|and) ' + dates[1];
        }
        if (day.relation == 'by') {
            return inSpanish
                ? '(?:a mas tardar el|no mas tarde del|hasta el) (?:dia )?' + first
                : '(?:by|on or before|no later than) ' + first;
        }
        return first;
    }

    /**
     * What is left after the locked facts are crossed off may hold no other
     * fact this class can recognise. `block` is the same words with their
     * accents, which Spanish needs to tell "will" endings from other words.
     */
    private static String additionFailure(Fact fact, String left, String block) {
        for (String name : fact.terms) {
            left = DocumentGlossary.words(DocumentGlossary.byName(name).expressionWithShorterWords(), left).replaceAll(DONE);
        }
        for (DocumentGlossary.Term term : DocumentGlossary.TERMS) {
            if (!term.mayBeAdded && DocumentGlossary.words(term.expressionInBoth(), left).find()) {
                return 'it adds a ' + term.kind + ' that is not locked here: ' + term.name + '.';
            }
        }
        for (String reason : DocumentGlossary.NOT_ALLOWED.keySet()) {
            Matcher found = DocumentGlossary.words(DocumentGlossary.NOT_ALLOWED.get(reason), left);
            if (found.find()) {
                return 'it adds ' + reason + ': "' + found.group() + '".';
            }
        }
        // Spanish says "will" with an ending: recibirá, aprobarán, daremos.
        if (Pattern.compile('\\p{L}(?:rá|rán|ré|[aei]remos)(?!\\p{L})').matcher(block.toLowerCase()).find()) {
            return 'it adds a promise about the future.';
        }
        if (Pattern.compile('[A-Za-z0-9]\\.[A-Za-z0-9]').matcher(left).find()) {
            return 'it adds a web address, or has no space after a full stop.';
        }
        if (Pattern.compile('\\d').matcher(left).find() || DocumentGlossary.words(NUMBER_WORDS, left).find()) {
            return 'it adds or changes a number, a date or a year.';
        }
        // A capital letter is expected only where a sentence starts.
        if (Pattern.compile('[^.:?\\s][ \\t]+[("\']*[A-Z][A-Za-z]+').matcher(left).find()) {
            return 'it adds a name, or a capital letter in the middle of a sentence.';
        }
        return null;
    }

    /** The words the household would read. Markers are only for the check. */
    public static String clean(String text) {
        return text.replaceAll('\\[[^\\]\\r\\n]+\\][ \\t]*', '').trim();
    }

    // ------------------------------------------------------------------
    // 4. What is saved, and the key an approval needs

    public static String stored(Content content, String text) {
        Stored saved = new Stored();
        saved.facts = content.snapshot;
        saved.markedText = text;
        String result = JSON.serialize(saved);
        if (result.length() > MAX_LOCKS) {
            throw new RewriteException('The checked facts are too long to save. Use the original template.');
        }
        return result;
    }

    /** True when the saved text still matches today's facts and still passes the whole check. */
    public static Boolean validStored(Content content, String cleanText, String snapshot) {
        try {
            Stored saved = (Stored) JSON.deserialize(snapshot, Stored.class);
            return content.snapshot.equals(saved.facts)
                && clean(saved.markedText).equals(cleanText)
                && validate(content, saved.markedText) == null;
        } catch (Exception e) {
            return false;
        }
    }

    /** Changes when the packet, the needed items, the review date, the version, the facts or one letter of the text changes. */
    public static String key(Id packetId, DocumentModel.HouseholdCheck check, Content content, String text) {
        List<String> approved = new List<String>{
            String.valueOf(packetId),
            DocumentChecker.requestSignature(check.stillNeeded),
            DocumentDates.iso(check.reviewDate),
            content.version,
            content.snapshot,
            text
        };
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(approved))));
    }

    /** What the person reads: which version it is, the exact text, and the line that approves only this text. */
    public static String review(DocumentModel.HouseholdCheck check, String version, String text, String key) {
        List<String> sections = new List<String>{
            'Checked ' + version + ' request for ' + check.householdRef + '. ' + DocumentDrafts.reviewDateText(check),
            text,
            'Draft for a caseworker to review. It has not been sent.\nTo approve exactly this text, an approver types this line:\n' + DocumentDrafts.approvalLine(check.householdRef, key)
        };
        return String.join(sections, '\n\n');
    }
}
