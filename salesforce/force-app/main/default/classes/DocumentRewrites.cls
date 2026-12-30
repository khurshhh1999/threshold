/** Checks named facts in untrusted text. It does not check meaning or translation. */
public with sharing class DocumentRewrites {
    public static final Integer MAX_TEXT = 4000;
    public static final Integer MAX_LOCKS = 16000;
    public static final String SEND = 'You can give copies of these papers to the person helping you.';
    public static final String SEND_ES = 'Puede entregar copias de estos documentos a la persona que le ayuda.';
    public class RewriteException extends Exception {}

    public class Fact {
        public String marker;
        public String employer;
        public List<String> papers = new List<String>();
        public List<String> dates = new List<String>();
        public List<String> spanishDates = new List<String>();
        public List<Integer> counts = new List<Integer>();
        public List<String> conditions = new List<String>();
        public List<String> programs = new List<String>();
    }
    public class Content {
        public List<Fact> items = new List<Fact>();
        public String version;
        public String snapshot;
    }
    public class Stored {
        public String facts;
        public String markedText;
    }
    private static final List<String> MONTHS = new List<String>{'Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'};
    private static final List<String> MONTHS_ES = new List<String>{'enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'};
    private static final List<String> NUMBERS = new List<String>{'zero','one','two','three','four','five','six','seven','eight','nine','ten','eleven','twelve'};
    private static final List<String> NUMBERS_ES = new List<String>{'cero','uno','dos','tres','cuatro','cinco','seis','siete','ocho','nueve','diez','once','doce'};
    private static final Map<String, String> PROGRAMS = new Map<String, String>{
        'dc-liheap' => 'energy bill help / ayuda con la factura de energía',
        'dcseu-iq' => 'home energy upgrades / mejoras de energía del hogar',
        'dc-solar-for-all' => 'community solar / energía solar comunitaria'
    };
    // Longer paper names are removed first, so their shorter names do not collide.
    private static final Map<String, List<String>> PAPERS = new Map<String, List<String>>{
        'employment verification' => new List<String>{'employment verification form','formulario de verificación de empleo'},
        'income statement' => new List<String>{'income statement','declaración de ingresos'},
        'income affidavit' => new List<String>{'income affidavit','declaración jurada de ingresos'},
        'social security award' => new List<String>{'social security award letter','carta de concesión del seguro social'},
        'social security statement' => new List<String>{'social security statement','estado de cuenta del seguro social'},
        'benefit letter' => new List<String>{'benefit letter','carta de beneficios'},
        'employer letter' => new List<String>{'letter from the employer','employer letter','carta del empleador'},
        'pay stub' => new List<String>{'pay stubs','pay stub','paystubs','paystub','recibos de sueldo','recibo de sueldo','talones de pago','talón de pago'},
        'w2' => new List<String>{'w-2','w2'},
        'bank statement' => new List<String>{'bank statement','estado de cuenta bancario'},
        'tax return' => new List<String>{'tax return','declaración de impuestos'},
        'identity card' => new List<String>{'identity card','photo id','passport','pasaporte','tarjeta de identidad'},
        'utility bill' => new List<String>{'utility bill','factura de servicios'},
        'lease' => new List<String>{'lease','contrato de alquiler'}
    };
    private static final Map<String, List<String>> CONDITIONS = new Map<String, List<String>>{
        'recent' => new List<String>{'recent','reciente'},
        'newest' => new List<String>{'newest','most recent','más reciente','último','última'},
        'on or after' => new List<String>{'on or after','o después','o posterior'},
        'consecutive' => new List<String>{'in a row','consecutive','consecutiv'},
        'clear' => new List<String>{'clear','readable','legible'},
        'gross pay' => new List<String>{'gross pay','sueldo bruto','salario bruto'},
        'deductions' => new List<String>{'deductions','deducciones'},
        'notarized' => new List<String>{'notarized','notarizado','notarizada'},
        'signed' => new List<String>{'signed','firmado','firmada'},
        'frequency' => new List<String>{'how often','frequency','frecuencia'}
    };
    private static Boolean has(String text, List<String> terms) {
        String lower = text.toLowerCase();
        for (String term : terms) {
            if (lower.contains(term)) {
                return true;
            }
        }
        return false;
    }
    private static Boolean word(String text, String term) {
        return Pattern.compile('(?i)(?<![\\p{L}0-9])' + Pattern.quote(term) + '(?![\\p{L}0-9])').matcher(text).find();
    }
    private static Boolean paperPresent(String text, List<String> terms) {
        for (String term : terms) {
            if (word(text, term)) {
                return true;
            }
        }
        return false;
    }
    private static String spanishDate(String printed) {
        List<String> parts = printed.split(' ');
        Integer month = MONTHS.indexOf(parts[1]);
        return parts[0] + ' de ' + MONTHS_ES[month] + ' de ' + parts[2];
    }
    private static void extract(Fact fact, String source) {
        Matcher dates = Pattern.compile('\\b\\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \\d{4}\\b').matcher(source);
        String rest = source;
        while (dates.find()) {
            String dateText = dates.group();
            if (!fact.dates.contains(dateText)) {
                fact.dates.add(dateText);
                fact.spanishDates.add(spanishDate(dateText));
            }
            rest = rest.replace(dateText, '');
        }
        for (String paper : PAPERS.keySet()) {
            if (paperPresent(source, PAPERS.get(paper))) {
                fact.papers.add(paper);
            }
        }
        for (String condition : CONDITIONS.keySet()) {
            if (has(source, CONDITIONS.get(condition))) {
                fact.conditions.add(condition);
            }
        }
        for (Integer n = 0; n < NUMBERS.size(); n++) {
            if (word(rest, NUMBERS[n]) || word(rest, String.valueOf(n)) || (n == 2 && word(rest, 'both'))) {
                fact.counts.add(n);
            }
        }
        Matcher years = Pattern.compile('\\b(?:19|20)\\d{2}\\b').matcher(rest);
        while (years.find()) {
            fact.counts.add(Integer.valueOf(years.group()));
        }
    }
    public static Content locked(DocumentModel.HouseholdCheck check, String version) {
        if (!new Set<String>{'plain','spanish','short','template'}.contains(version)) {
            throw new RewriteException('Choose template, plain English, Spanish or short.');
        }
        if (check.replyBy != null && check.replyBy < check.reviewDate) {
            throw new RewriteException('The reply-by date is before the review date. An approver needs to correct it.');
        }
        Content content = new Content();
        content.version = version;
        for (DocumentModel.NeedItem item : DocumentWording.householdItems(check.stillNeeded)) {
            Fact fact = new Fact();
            fact.marker = '[' + item.id + ']';
            fact.employer = DocumentWording.safeEmployer(item.employer);
            List<String> sources = new List<String>();
            Integer firstPart = 0;
            if (item.stubsWanted != null) {
                sources.add(item.stubsWanted);
                firstPart = item.stubParts;
            }
            for (Integer i = firstPart; i < item.parts.size(); i++) {
                sources.add(item.parts[i].text);
            }
            for (String program : item.zeroIncomeForms.keySet()) {
                if (item.zeroIncomeForms.get(program) != null) {
                    sources.add(item.zeroIncomeForms.get(program));
                }
            }
            extract(fact, String.join(sources, '; '));
            for (String program : DocumentPolicy.PROGRAM_IDS) {
                if (item.programs.contains(program) && PROGRAMS.containsKey(program)) {
                    fact.programs.add(PROGRAMS.get(program));
                }
            }
            content.items.add(fact);
        }
        if (!content.items.isEmpty() && check.replyBy != null) {
            Fact reply = new Fact();
            reply.marker = '[reply]';
            reply.dates.add(DocumentDates.formatDate(check.replyBy));
            reply.spanishDates.add(spanishDate(reply.dates[0]));
            content.items.add(reply);
        }
        content.snapshot = JSON.serialize(content.items);
        if (content.snapshot.length() > MAX_LOCKS) {
            throw new RewriteException('The locked facts are too long. Use the original template.');
        }
        return content;
    }
    public static String instructions(DocumentModel.HouseholdCheck check) {
        return promptFacts(locked(check, 'plain'), null);
    }
    public static String promptFacts(Content content, String failure) {
        List<Map<String, Object>> facts = new List<Map<String, Object>>();
        for (Fact fact : content.items) {
            Map<String, Object> item = new Map<String, Object>{
                'marker' => fact.marker,
                'datesEnglish' => fact.dates,
                'datesSpanish' => fact.spanishDates,
                'counts' => fact.counts,
                'conditions' => fact.conditions,
                'programs' => fact.programs
            };
            if (fact.employer != null) {
                item.put('employer', fact.employer);
            }
            List<List<String>> paperTerms = new List<List<String>>();
            for (String name : fact.papers) {
                paperTerms.add(PAPERS.get(name));
            }
            item.put('paperGlossary', paperTerms);
            facts.add(item);
        }
        Map<String, Object> data = new Map<String, Object>{
            'items' => facts,
            'sendingEnglish' => SEND,
            'sendingSpanish' => SEND_ES
        };
        if (failure != null) {
            data.put('failedCheckToCorrect', failure);
        }
        return JSON.serialize(data);
    }
    public static String clean(String text) {
        return text.replaceAll('\\[[^\\]\\r\\n]+\\][ \\t]*', '').trim();
    }
    private static Map<String, String> blocks(String text) {
        Matcher marker = Pattern.compile('\\[[^\\]\\r\\n]+\\]').matcher(text);
        Map<String, String> result = new Map<String, String>();
        String previous;
        Integer start = 0;
        while (marker.find()) {
            if (previous != null) {
                result.put(previous, text.substring(start, marker.start()).trim());
            }
            previous = marker.group();
            start = marker.end();
        }
        if (previous != null) {
            result.put(previous, text.substring(start).trim());
        }
        return result;
    }
    private static String globalFailure(Content content, String text) {
        if (Pattern.compile('(?i)[$€£¥]|\\b(dollars?|dólares?|pesos?|euros?|currency|money|dinero)\\b').matcher(text).find()) {
            return 'The rewrite adds an amount or currency word.';
        }
        if (Pattern.compile('(?i)https?[:/]|www\\.|@|\\b[a-z0-9-]+\\.(com|org|gov|net|io|us|info|biz|co|app)\\b|\\b(phone|telephone|email|address|street|avenue|suite|teléfono|correo|dirección|calle|avenida)\\b|\\d{3}[- .]\\d{3}[- .]\\d{4}').matcher(text).find()) {
            return 'The rewrite adds a link or contact detail.';
        }
        if (Pattern.compile('(?i)\\b(approv\\w*|eligib\\w*|qualif\\w*|promis\\w*|guarantee\\w*|will|shall|aprob\\w*|elegib\\w*|calific\\w*|promet\\w*|garanti\\w*)\\b').matcher(text).find()) {
            return 'The rewrite adds approval, eligibility or promise words.';
        }
        if (Pattern.compile('(?i)\\b(ignore|instructions?|prompt|system|assistant|ignora|instrucciones|sistema|today|tomorrow|yesterday|mañana|hoy|ayer)\\b|[<>`{}!\\u2013\\u2014]').matcher(text).find()) {
            return 'The rewrite adds instructions, formatting or an unlocked relative date.';
        }
        Set<String> allowedPapers = new Set<String>();
        Set<Integer> counts = new Set<Integer>();
        String remainder = text;
        for (Fact fact : content.items) {
            allowedPapers.addAll(fact.papers);
            counts.addAll(fact.counts);
            for (String dateText : fact.dates) {
                remainder = remainder.replace(dateText, '');
            }
            for (String dateText : fact.spanishDates) {
                remainder = remainder.replace(dateText, '');
            }
            if (fact.employer != null) {
                remainder = remainder.replace(fact.employer, '');
            }
        }
        for (String paper : PAPERS.keySet()) {
            if (!allowedPapers.contains(paper) && paperPresent(text, PAPERS.get(paper))) {
                return 'The rewrite adds a paper that is not locked: ' + paper + '.';
            }
            if (allowedPapers.contains(paper)) {
                for (String term : PAPERS.get(paper)) {
                    remainder = remainder.replaceAll('(?i)' + Pattern.quote(term), '');
                }
            }
        }
        if (Pattern.compile('\\d[ /:.,-]+\\d|[\\[\\]]|(?i)\\b(mon|tue|wed|thu|fri|sat|sun|jan|feb|mar|apr|jun|jul|aug|sep|oct|nov|dec|monday|tuesday|wednesday|thursday|friday|saturday|sunday|lunes|martes|miércoles|jueves|viernes|sábado|domingo)\\b').matcher(remainder).find()) {
            return 'The rewrite adds an unlocked date, time, amount or marker.';
        }
        Matcher digits = Pattern.compile('\\d+').matcher(remainder);
        while (digits.find()) {
            String value = digits.group();
            if (value.length() > 4 || !counts.contains(Integer.valueOf(value))) {
                return 'The rewrite adds or changes a date, year or number.';
            }
        }
        for (Integer n = 0; n < NUMBERS.size(); n++) {
            if (!counts.contains(n) && (word(remainder, NUMBERS[n]) || word(remainder, NUMBERS_ES[n]))) {
                return 'The rewrite adds an unlocked number word.';
            }
        }
        if (Pattern.compile('(?i)\\b(thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|hundred|thousand|trece|catorce|quince|dieciséis|diecisiete|dieciocho|diecinueve|veinte|treinta|cien|mil|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre|january|february|march|april|june|july|august|september|october|november|december)\\b').matcher(remainder).find()) {
            return 'The rewrite adds an unlocked date or number word.';
        }
        return null;
    }
    public static String validate(Content content, String text) {
        if (content.items.isEmpty()) {
            return 'Nothing needs to be asked of the household. Lead is reference only. There is nothing to approve.';
        }
        if (String.isBlank(text)) {
            return 'The rewritten text is missing.';
        }
        if (text.length() > MAX_TEXT || clean(text).length() > (content.version == 'short' ? 320 : MAX_TEXT)) {
            return content.version == 'short' ? 'The short version is longer than 320 characters.' : 'The rewrite is longer than 4000 characters.';
        }
        Set<String> expected = new Set<String>();
        for (Fact fact : content.items) {
            expected.add(fact.marker);
        }
        Set<String> seen = new Set<String>();
        Matcher markers = Pattern.compile('\\[[^\\]\\r\\n]+\\]').matcher(text);
        while (markers.find()) {
            String marker = markers.group();
            if (!expected.contains(marker)) {
                return 'Unknown item marker: ' + marker + '.';
            }
            if (seen.contains(marker)) {
                return 'Repeated item marker: ' + marker + '.';
            }
            if (markers.start() > 0 && text.substring(markers.start() - 1, markers.start()) != '\n') {
                return 'Start a new block for item ' + marker + '.';
            }
            seen.add(marker);
        }
        Map<String, String> parts = blocks(text);
        for (Fact fact : content.items) {
            String label = 'Item ' + fact.marker + ': ';
            if (!seen.contains(fact.marker)) {
                return label + 'the locked item is missing.';
            }
            String block = parts.get(fact.marker);
            if (fact.employer != null && !block.contains(fact.employer)) {
                return label + 'the exact employer name is missing or changed.';
            }
            for (Integer i = 0; i < fact.dates.size(); i++) {
                if (!block.contains(fact.dates[i]) && !(content.version == 'spanish' && block.contains(fact.spanishDates[i]))) {
                    return label + 'the locked date ' + fact.dates[i] + ' is missing or changed.';
                }
            }
            for (Integer n : fact.counts) {
                Boolean present = word(block, String.valueOf(n));
                if (n < NUMBERS.size()) {
                    present = present || word(block, content.version == 'spanish' ? NUMBERS_ES[n] : NUMBERS[n]);
                    present = present || (n == 2 && word(block, content.version == 'spanish' ? 'ambas' : 'both'));
                }
                if (!present) {
                    return label + 'the locked count ' + n + ' is missing or changed.';
                }
            }
            for (String paper : fact.papers) {
                if (!paperPresent(block, PAPERS.get(paper))) {
                    return label + 'the paper name is missing: ' + paper + '.';
                }
            }
            for (String condition : fact.conditions) {
                if (!has(block, CONDITIONS.get(condition))) {
                    return label + 'the document condition is missing: ' + condition + '.';
                }
            }
            if (content.version != 'short') {
                for (String program : fact.programs) {
                    if (!has(block, program.split(' / '))) {
                        return label + 'a requesting program is missing.';
                    }
                }
            }
        }
        String cleaned = clean(text);
        String send = content.version == 'spanish' ? SEND_ES : SEND;
        if (!cleaned.contains(send)) {
            return 'The fixed sentence saying how to send the papers is missing or changed.';
        }
        return globalFailure(content, cleaned);
    }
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
    public static Boolean validStored(Content content, String cleanText, String snapshot) {
        try {
            Stored saved = (Stored) JSON.deserialize(snapshot, Stored.class);
            return content.snapshot.equals(saved.facts) && clean(saved.markedText).equals(cleanText) && validate(content, saved.markedText) == null;
        } catch (Exception e) {
            return false;
        }
    }
    public static String key(Id packetId, DocumentModel.HouseholdCheck check, Content content, String text) {
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(new List<String>{String.valueOf(packetId), DocumentChecker.requestSignature(check.stillNeeded), DocumentDates.iso(check.reviewDate), content.version, content.snapshot, text}))));
    }
    public static String review(DocumentModel.HouseholdCheck check, String version, String text, String key) {
        return 'Checked ' + version + ' request for ' + check.householdRef + '. ' + DocumentDrafts.reviewDateText(check) + '\n\n' + text + '\n\nDraft for a caseworker to review. It has not been sent.\nTo approve exactly this text, an approver types this line:\n' + DocumentDrafts.approvalLine(check.householdRef, key);
    }
}
