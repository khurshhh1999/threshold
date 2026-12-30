/**
 * Checks model-written text against the facts Apex locked. It checks words,
 * not meaning: it can't tell a good translation from a poor one, or "bring"
 * from "do not bring".
 *
 * 1. locked() turns what the checker asks for into facts, one per thing asked.
 * 2. promptFacts() is all the writing template is given.
 * 3. validate() refuses text that drops, changes or adds a fact. Outside the
 *    items it accepts only a short list of fixed sentences.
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
    public static final String NOT_ON_THE_LIST = 'a sentence outside the items is not one of the allowed ones. Keep each item on one line, and write nothing else except the sending sentence and the sentences you were given for use outside the items.';
    private static final String REPLY_MARKER = '[reply]';
    /** Stands in for a phrase already checked, so what is left can be searched for additions. */
    private static final String DONE = ' _ ';
    private static final String NUMBER_WORDS = String.join(DocumentGlossary.NUMBERS, '|') + '|' + String.join(DocumentGlossary.NUMBERS_ES, '|');
    private static final String PRINTED_DATE = '\\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \\d{4}';

    public class RewriteException extends Exception {}

    /** A date and what the sentence says about it. A window has two dates, the rest have one. */
    public class LockedDate {
        /** newest: the newest one is from that day or later. since: that day or later. window: from one day to another. by: that day at the latest. on: exactly that day. */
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
        /** For "one paper or another": the two papers, each with its own dates, year and conditions. Empty for everything else. */
        public List<Fact> choices = new List<Fact>();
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
            reply.marker = REPLY_MARKER;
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
     * Reads one fact. "If someone has income: a stub ..., or a letter ..."
     * holds two papers, so each is read into its own choice and a date can't
     * later be checked against the wrong paper.
     */
    private static void readFacts(Fact fact) {
        Integer introEnd = fact.wanted.lastIndexOf(': ') + 1;
        List<String> papers = fact.wanted.substring(introEnd).split(', or ');
        if (papers.size() == 1) {
            readSentence(fact, fact.wanted);
            return;
        }
        if (papers.size() > 2) {
            throw new RewriteException(CANNOT_LOCK);
        }
        // The words before the colon cover both papers.
        readSentence(fact, fact.wanted.substring(0, introEnd));
        for (String paper : papers) {
            Fact choice = new Fact();
            choice.wanted = paper;
            readSentence(choice, paper);
            fact.choices.add(choice);
        }
    }

    /**
     * Reads the dates, numbers, papers and conditions from the checker's own
     * words. If any word is left over, there is a fact here this class can't
     * lock, so no rewrite is allowed.
     */
    private static void readSentence(Fact fact, String sentence) {
        String rest = withFullDates(sentence);
        rest = readDates(fact, 'window', 'from (' + PRINTED_DATE + ') to (' + PRINTED_DATE + ')', rest);
        // Puts "the newest" beside its date, so the two are read as one fact. "Paid" is read below.
        rest = rest.replace('the newest paid on or after ', 'paid, the newest since ');
        rest = readDates(fact, 'newest', 'the newest since (' + PRINTED_DATE + ')', rest);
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

    /**
     * "13 Nov and 27 Nov 2026" names a year once. Each date is given its own,
     * so none is missed. Reads the words from last to first, keeps the last
     * year seen, and adds it after a day and month that have none.
     */
    private static String withFullDates(String sentence) {
        List<String> words = sentence.split(' ');
        String year = null;
        for (Integer i = words.size() - 1; i > 0; i--) {
            if (startsWithYear(words[i])) {
                year = words[i].left(4);
                continue;
            }
            String month = words[i].removeEnd(',');
            Boolean isDayAndMonth = DocumentGlossary.MONTHS.contains(month) && words[i - 1].isNumeric();
            Boolean hasItsYear = i + 1 < words.size() && startsWithYear(words[i + 1]);
            if (isDayAndMonth && !hasItsYear && year != null) {
                String comma = words[i].endsWith(',') ? ',' : '';
                words[i] = month + ' ' + year + comma;
            }
        }
        return String.join(words, ' ');
    }

    private static Boolean startsWithYear(String word) {
        return word.length() >= 4 && word.left(4).isNumeric();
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
        List<String> lineStarts = new List<String>();
        for (Fact fact : content.items) {
            Map<String, Object> item = new Map<String, Object>{
                'marker' => fact.marker,
                'meaning' => withFullDates(fact.wanted),
                'useOnePhraseFromEachList' => phraseLists(fact, inSpanish)
            };
            if (fact.employer != null) {
                item.put('papersAreFromEmployer', fact.employer);
            }
            if (fact.marker == REPLY_MARKER) {
                item.put('writeExactlyThisSentence', replySentences(fact, inSpanish)[0]);
            }
            // Short leaves the programs out when every item is for the same ones, so nobody is left guessing which paper is for what.
            if (!fact.programs.isEmpty() && !(content.version == 'short' && everyItemIsForTheSamePrograms(content))) {
                item.put('lastSentenceOfThisItem', programSentence(fact, inSpanish));
            }
            items.add(item);
            lineStarts.add(fact.marker);
        }
        Map<String, Object> data = new Map<String, Object>{
            'askForPapersWith' => inSpanish ? 'Por favor, entregue' : 'Please send',
            'items' => items,
            'howToLayItOut' => 'Each item is one paragraph on one line. It starts with its marker, copied letter for letter in lower case. Everything about an item stays on that line.',
            'itemLinesStartWith' => lineStarts,
            'sendingSentenceWrittenOnceAfterTheLastItem' => inSpanish ? SEND_ES : SEND
        };
        // Short needs its characters for the items, so it is offered none of these.
        List<String> outside = inSpanish ? DocumentGlossary.OUTSIDE_ES : DocumentGlossary.OUTSIDE;
        data.put(
            'onlyOtherSentencesAllowedOutsideTheItems',
            content.version == 'short' ? new List<String>() : new List<String>{ outside[0], outside[1], outside[2] }
        );
        if (failure != null) {
            data.put('failedCheckToCorrect', failure);
        }
        return JSON.serialize(data);
    }

    /** False for a single item, which has room to say what it is for. */
    private static Boolean everyItemIsForTheSamePrograms(Content content) {
        Set<String> differentLists = new Set<String>();
        Integer itemsWithPrograms = 0;
        for (Fact fact : content.items) {
            if (!fact.programs.isEmpty()) {
                differentLists.add(String.join(fact.programs, ','));
                itemsWithPrograms++;
            }
        }
        return itemsWithPrograms > 1 && differentLists.size() == 1;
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

    /** The phrases to use, in lists. The template picks one from each list. */
    private static List<List<String>> phraseLists(Fact fact, Boolean inSpanish) {
        List<List<String>> phrases = new List<List<String>>();
        Boolean hasNewest = false;
        for (LockedDate day : fact.dates) {
            hasNewest = hasNewest || day.relation == 'newest';
        }
        // Facts said in one breath are given as one phrase. Given apart, the template sometimes left one out.
        Set<String> inPaperPhrase = new Set<String>{ 'in a row', 'most recent' };
        for (String name : fact.terms) {
            DocumentGlossary.Term term = DocumentGlossary.byName(name);
            if (term.kind == 'paper') {
                phrases.add(paperPhrases(fact, term, inSpanish));
            } else if (name == 'paid' && hasNewest) {
                // "The newest paid on or after" already says it.
                continue;
            } else if (!inPaperPhrase.contains(name)) {
                phrases.add(term.phrases(inSpanish));
            }
        }
        for (LockedDate day : fact.dates) {
            phrases.add(datePhrases(day, inSpanish));
        }
        if (!fact.choices.isEmpty()) {
            phrases.addAll(phraseLists(fact.choices[0], inSpanish));
            phrases.add(new List<String>{ inSpanish ? 'o' : 'or' });
            phrases.addAll(phraseLists(fact.choices[1], inSpanish));
        }
        return phrases;
    }

    /** "Three most recent pay stubs in a row", or "2026 Social Security award letter": the paper with its count, year and order. */
    private static List<String> paperPhrases(Fact fact, DocumentGlossary.Term paper, Boolean inSpanish) {
        List<String> names = paper.phrases(inSpanish);
        if (paper.name.startsWith('pay stub')) {
            // Pay stubs have many names. The template is given one, so its wording stays steady.
            names = new List<String>{ names[0] };
        }
        List<String> phrases = new List<String>();
        for (String name : names) {
            List<String> parts = new List<String>{ name };
            if (inSpanish) {
                for (Integer n : fact.counts) {
                    parts.add(0, DocumentGlossary.NUMBERS_ES[n]);
                }
                if (fact.terms.contains('in a row')) {
                    parts.add('consecutivos');
                }
                if (fact.terms.contains('most recent')) {
                    parts.add(paper.name == 'pay stubs' ? 'más recientes' : 'más reciente');
                }
                for (Integer year : fact.years) {
                    parts.add('de ' + year);
                }
            } else {
                if (fact.terms.contains('most recent')) {
                    parts.add(0, 'most recent');
                }
                for (Integer n : fact.counts) {
                    parts.add(0, DocumentGlossary.NUMBERS[n]);
                }
                for (Integer year : fact.years) {
                    parts.add(0, String.valueOf(year));
                }
                if (fact.terms.contains('in a row')) {
                    parts.add('in a row');
                }
            }
            phrases.add(String.join(parts, ' '));
        }
        return phrases;
    }

    private static List<String> datePhrases(LockedDate day, Boolean inSpanish) {
        String first = inSpanish ? day.spanish[0] : day.english[0];
        if (day.relation == 'newest') {
            return inSpanish
                ? new List<String>{ 'el más reciente con fecha de pago el ' + first + ' o después', 'el último pagado el ' + first + ' o después' }
                : new List<String>{ 'the newest paid on or after ' + first };
        }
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

    /**
     * Null when every fact is there, no item holds a word from the lists, and
     * every sentence outside the items is an allowed one. Otherwise the first
     * thing that is wrong.
     */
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
        if (Pattern.compile('[^A-Za-z0-9áéíóúüñÁÉÍÓÚÜÑ .,;:()\'"\u2018\u2019\u201C\u201D&\\r\\n-]').matcher(cleaned).find()) {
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
        // The sending sentence ends an item, so words after it are outside.
        Layout layout = new Layout(text.replace(send, '\n'));
        for (Fact fact : content.items) {
            failure = blockFailure(fact, layout.items.get(fact.marker), content.version);
            if (failure != null) {
                return 'Item ' + fact.marker + ': ' + failure;
            }
        }
        List<String> allowed = content.version == 'spanish' ? DocumentGlossary.OUTSIDE_ES : DocumentGlossary.OUTSIDE;
        return DocumentGlossary.holdsOnly(allowed, String.join(layout.outside, '\n')) ? null : NOT_ON_THE_LIST;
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
                return 'The text has a marker that was not supplied. Copy each marker exactly, in lower case, with nothing added inside its brackets.';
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

    /** Sorts the lines of a text. An item is its marker and the rest of that line. Every other line is outside the items. */
    private class Layout {
        public Map<String, String> items = new Map<String, String>();
        public List<String> outside = new List<String>();

        public Layout(String text) {
            for (String line : text.split('\\r?\\n')) {
                Matcher marker = markerPattern().matcher(line);
                if (marker.find()) {
                    items.put(marker.group(), line.substring(marker.end()).trim());
                } else if (String.isNotBlank(line)) {
                    outside.add(line);
                }
            }
        }
    }

    /** One block while it is being checked. Each fact found is crossed off `left`. The first problem is kept in `failure`. */
    private class Reading {
        public String left;
        public String failure;

        public Reading(String text) {
            this.left = text;
        }

        /** Crosses off one mention. */
        public void crossOff(Integer start, Integer finish) {
            left = left.substring(0, start) + DONE + left.substring(finish);
        }
    }

    /**
     * Looks for each locked fact in one block and crosses it off when found.
     * Whatever is left then goes to additionFailure. The employer goes first,
     * so words inside its name are never read as facts.
     */
    private static String blockFailure(Fact fact, String block, String version) {
        Boolean inSpanish = version == 'spanish';
        Reading reading = new Reading(DocumentGlossary.fold(block));
        if (fact.employer != null) {
            Matcher employer = Pattern.compile('(?<![A-Za-z0-9])' + Pattern.quote(fact.employer) + '(?![A-Za-z0-9])').matcher(reading.left);
            if (!employer.find()) {
                return 'the exact employer name is missing or changed.';
            }
            reading.left = employer.replaceAll(DONE);
        }
        crossOffFacts(reading, fact, inSpanish);
        crossOffPrograms(reading, fact, version);
        if (reading.failure != null) {
            return reading.failure;
        }
        if (fact.marker == REPLY_MARKER && !DocumentGlossary.holdsOnly(replySentences(fact, inSpanish), block)) {
            return 'write only this sentence: "' + replySentences(fact, inSpanish)[0] + '"';
        }
        return fact.choices.isEmpty()
            ? additionFailure(fact.terms, reading.left, block, inSpanish)
            : choiceFailure(fact, reading.left, block, inSpanish);
    }

    private static List<String> replySentences(Fact reply, Boolean inSpanish) {
        LockedDate day = reply.dates[0];
        return DocumentGlossary.replySentences(inSpanish ? day.spanish[0] : day.english[0], inSpanish);
    }

    private static void crossOffFacts(Reading reading, Fact fact, Boolean inSpanish) {
        for (LockedDate day : fact.dates) {
            crossOffDate(reading, day, inSpanish);
        }
        for (Integer year : fact.years) {
            Matcher found = DocumentGlossary.words(String.valueOf(year), reading.left);
            if (found.find()) {
                reading.left = found.replaceAll(DONE);
            } else if (reading.failure == null) {
                reading.failure = 'the locked year ' + year + ' is missing or changed.';
            }
        }
        for (Integer n : fact.counts) {
            crossOffCount(reading, n, fact, inSpanish);
        }
        for (String name : fact.terms) {
            DocumentGlossary.Term term = DocumentGlossary.byName(name);
            Matcher found = DocumentGlossary.words(term.expression(inSpanish), reading.left);
            if (found.find()) {
                // Each fact uses up one mention, so one word can't stand for two facts.
                reading.crossOff(found.start(), found.end());
            } else if (reading.failure == null) {
                reading.failure = 'the ' + term.kind + ' is missing: ' + name + '. Say it with words such as "' + term.phrases(inSpanish)[0] + '".';
            }
        }
    }

    private static void crossOffDate(Reading reading, LockedDate day, Boolean inSpanish) {
        String expression = dateExpression(day, inSpanish);
        if (day.relation == 'newest') {
            // "The newest" has to come just before its date. Only those two are crossed off, not the words between them.
            Matcher newest = DocumentGlossary.words(DocumentGlossary.newestThen(expression, inSpanish), reading.left);
            if (newest.find()) {
                String wordsBetween = newest.group(2);
                reading.left = reading.left.substring(0, newest.start()) + DONE + wordsBetween + DONE + reading.left.substring(newest.end());
                return;
            }
        } else {
            Matcher found = DocumentGlossary.words(expression, reading.left);
            if (found.find()) {
                reading.left = found.replaceAll(DONE);
                return;
            }
        }
        if (reading.failure == null) {
            reading.failure = 'the locked date is missing or changed. Write it as "' + datePhrases(day, inSpanish)[0] + '".';
        }
    }

    /**
     * The number has to count the paper. Between the two there may be only this
     * fact's own conditions, as in "three most recent pay stubs", or the
     * employer. So "three copies of your pay stubs" is refused. The number is
     * crossed off there and nowhere else.
     */
    private static void crossOffCount(Reading reading, Integer n, Fact fact, Boolean inSpanish) {
        String count = (inSpanish ? DocumentGlossary.NUMBERS_ES[n] : DocumentGlossary.NUMBERS[n]) + '|' + n;
        List<String> papers = new List<String>();
        List<String> mayComeBetween = new List<String>{ '_' };
        for (String name : fact.terms) {
            DocumentGlossary.Term term = DocumentGlossary.byName(name);
            if (term.kind == 'paper') {
                papers.add(term.expression(inSpanish));
            } else {
                mayComeBetween.add(term.expression(inSpanish));
            }
        }
        // Group 1 is the number.
        String expression = '(' + count + ')(?:[ ,]+(?:' + String.join(mayComeBetween, '|') + '))*[ ,]+(?:' + String.join(papers, '|') + ')';
        Matcher found = DocumentGlossary.words(expression, reading.left);
        if (found.find()) {
            reading.crossOff(found.start(1), found.end(1));
        } else if (reading.failure == null) {
            reading.failure = 'the locked count ' + n + ' is missing or changed. Put it just before the paper it counts.';
        }
    }

    /** Short may leave out which programs want the papers. The others may not. */
    private static void crossOffPrograms(Reading reading, Fact fact, String version) {
        Boolean inSpanish = version == 'spanish';
        for (String program : fact.programs) {
            Matcher found = DocumentGlossary.words(DocumentGlossary.byName(program).expression(inSpanish), reading.left);
            if (found.find()) {
                reading.left = found.replaceAll(DONE);
            } else if (version != 'short' && reading.failure == null) {
                reading.failure = 'a program that wants this is missing: ' + DocumentGlossary.byName(program).phrases(inSpanish)[0] + '.';
            }
        }
    }

    /**
     * For "one paper or another". The text has to hold an "or" with the whole
     * of one paper on one side of it, and the whole of the other on the other
     * side: its name, its dates, its year and its conditions. Either paper may
     * come first.
     */
    private static String choiceFailure(Fact fact, String left, String block, Boolean inSpanish) {
        Fact first = fact.choices[0];
        Fact second = fact.choices[1];

        // The whole block first, so a fact that is missing or added is named.
        Reading whole = new Reading(left);
        crossOffFacts(whole, first, inSpanish);
        crossOffFacts(whole, second, inSpanish);
        if (whole.failure != null) {
            return whole.failure;
        }
        List<String> allTerms = new List<String>(fact.terms);
        allTerms.addAll(first.terms);
        allTerms.addAll(second.terms);
        String added = additionFailure(allTerms, whole.left, block, inSpanish);
        if (added != null) {
            return added;
        }

        // The "and" in a list of programs joins no papers. The programs are crossed off, so it stands between two marks.
        String papers = left.replaceAll('_[ ,]+(?:and|y)[ ]+_', '_');
        Matcher orWord = DocumentGlossary.words(inSpanish ? 'o|u' : 'or', papers);
        while (orWord.find()) {
            String before = papers.substring(0, orWord.start());
            String after = papers.substring(orWord.end());
            if (holdsOnePaper(first, before, inSpanish) && holdsOnePaper(second, after, inSpanish)) {
                return null;
            }
            if (holdsOnePaper(second, before, inSpanish) && holdsOnePaper(first, after, inSpanish)) {
                return null;
            }
        }
        return 'this is a choice of two papers. Write "' + (inSpanish ? 'o' : 'or') + '" between them, never "and", and keep each paper\'s dates, year and conditions beside that paper.';
    }

    /** True when these words hold everything about this paper, nothing about the other one, and no "and". */
    private static Boolean holdsOnePaper(Fact paper, String words, Boolean inSpanish) {
        Reading reading = new Reading(words);
        crossOffFacts(reading, paper, inSpanish);
        if (reading.failure != null || DocumentGlossary.wordsInside('and|plus|also|y|e|ademas|tambien', reading.left).find()) {
            return false;
        }
        return additionFailure(paper.terms, reading.left, words, inSpanish) == null;
    }

    /** The date with the words that say how it applies, so "on or after" can't become "on" or "before". */
    private static String dateExpression(LockedDate day, Boolean inSpanish) {
        List<String> dates = new List<String>();
        for (Integer i = 0; i < day.english.size(); i++) {
            dates.add(inSpanish ? '(?:' + day.spanish[i] + '|' + day.english[i] + ')' : day.english[i]);
        }
        String first = dates[0];
        if (day.relation == 'since' || day.relation == 'newest') {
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
     * What is left after the locked facts are crossed off may hold no fact and
     * no word from the glossary's lists. A word that is on no list gets
     * through. `block` is the same words with their accents, which Spanish
     * needs to tell "will" endings from other words.
     */
    private static String additionFailure(List<String> lockedTerms, String left, String block, Boolean inSpanish) {
        // A locked paper or condition may be mentioned again, and a few plain words change nothing.
        for (DocumentGlossary.Term term : DocumentGlossary.TERMS) {
            if (term.mayBeAdded || lockedTerms.contains(term.name)) {
                left = DocumentGlossary.words(term.expressionWithShorterWords(), left).replaceAll(DONE);
            }
        }
        for (DocumentGlossary.Term term : DocumentGlossary.TERMS) {
            if (DocumentGlossary.wordsInside(term.expressionInBoth(), left).find()) {
                return 'it adds a ' + term.kind + ' that is not locked here: ' + term.name + '.';
            }
        }
        String notAllowed = DocumentGlossary.wordNotAllowed(left);
        if (notAllowed != null) {
            return 'it adds ' + notAllowed + '.';
        }
        // Spanish says "will" with an ending: recibirá, tendrás, aprobarán, daremos.
        if (Pattern.compile('\\p{L}(?:rá|rás|rán|ré|réis|remos)(?!\\p{L})').matcher(block.toLowerCase()).find()) {
            return 'it adds a promise about the future.';
        }
        if (Pattern.compile('[A-Za-z0-9]\\.[A-Za-z0-9]').matcher(left).find()) {
            return 'it adds a web address, or has no space after a full stop.';
        }
        if (Pattern.compile('\\d').matcher(left).find() || DocumentGlossary.wordsInside(NUMBER_WORDS, left).find()) {
            return 'it adds or changes a number, a date or a year.';
        }
        // The locked employer is crossed off, so "from" may lead only to that mark, "you" or "your".
        if (DocumentGlossary.wordsInside('from +(?!your?(?![a-z]))[a-z]+', left).find()) {
            return 'it says a paper comes from somewhere that is not locked here.';
        }
        if (hasCapitalInsideASentence(left)) {
            return 'it adds a name, or a capital letter in the middle of a sentence.';
        }
        if (DocumentGlossary.isMostlyInTheOtherLanguage(left, inSpanish)) {
            return 'it is mostly in the wrong language.';
        }
        return null;
    }

    /** A capital letter is expected only where a sentence or a line starts. Anywhere else it may be a name. */
    private static Boolean hasCapitalInsideASentence(String left) {
        for (String line : left.split('\\r?\\n')) {
            Boolean sentenceStarts = true;
            for (String word : line.trim().split('\\s+')) {
                String letters = word.replaceAll('[^A-Za-z]', '');
                Boolean hasCapital = letters.length() > 1 && letters.left(1).isAllUpperCase();
                if (hasCapital && !sentenceStarts) {
                    return true;
                }
                sentenceStarts = word.endsWith('.') || word.endsWith(':');
            }
        }
        return false;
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
