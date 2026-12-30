/**
 * The closed list of words the rewrite check knows, in English and Spanish.
 * This class holds the lists and small text helpers. DocumentRewrites decides
 * what must be present and what may not be added.
 *
 * Each Term is one fact a request can ask for: a paper, a condition on it, or
 * the program that wants it. A fact with no Term here can't be locked, so a
 * request that needs one keeps the original template.
 */
public with sharing class DocumentGlossary {
    public class Term {
        public String name;
        /** paper, condition or program. Used in the message when a check fails. */
        public String kind;
        /** How the checker's own English sentence says it, as an expression. Null when no request asks for it. */
        public String source;
        public List<String> english;
        public List<String> spanish;
        /** Shorter words the rewrite may also use, once the full name is there. */
        public List<String> also = new List<String>();
        /** True for plain connecting words that change nothing when they are added. */
        public Boolean mayBeAdded = false;

        public Term(String kind, String name, String source, List<String> english, List<String> spanish) {
            this.kind = kind;
            this.name = name;
            this.source = source;
            this.english = english;
            this.spanish = spanish;
        }

        public Term alsoSaid(List<String> words) {
            this.also = words;
            return this;
        }

        public Term canBeAdded() {
            this.mayBeAdded = true;
            return this;
        }

        public List<String> phrases(Boolean inSpanish) {
            return inSpanish ? spanish : english;
        }

        /** Matches any phrase of this term in one language. */
        public String expression(Boolean inSpanish) {
            return anyOf(name + (inSpanish ? '|es' : '|en'), phrases(inSpanish));
        }

        /** Matches any phrase of this term in either language. */
        public String expressionInBoth() {
            List<String> all = new List<String>(english);
            all.addAll(spanish);
            return anyOf(name + '|both', all);
        }

        /** The same, with the shorter words that may be used once the term is locked. */
        public String expressionWithShorterWords() {
            List<String> all = new List<String>(english);
            all.addAll(spanish);
            all.addAll(also);
            return anyOf(name + '|also', all);
        }
    }

    private static final List<String> LETTER_WORDS = new List<String>{ 'letters', 'letter', 'cartas', 'carta' };
    private static final List<String> FORM_WORDS = new List<String>{ 'forms', 'form', 'formularios', 'formulario' };
    /** Said of several stubs or of one: how new they are. */
    private static final List<String> RECENT = new List<String>{ 'most recent', 'latest', 'recent' };
    private static final List<String> RECENT_ES = new List<String>{ 'más recientes', 'más reciente', 'más nuevos', 'más nuevo', 'recientes', 'reciente', 'últimos', 'últimas', 'último', 'última' };
    /**
     * Said of one stub out of several: which one a date is about. "Recent" on
     * its own is never enough. "Latest" can mean either, so DocumentRewrites
     * looks at its place: it means the newest one only just before the date.
     */
    private static final List<String> NEWEST = new List<String>{ 'the newest one', 'the newest', 'newest one', 'newest', 'the latest one', 'the latest', 'latest one', 'latest', 'the most recent one', 'the most recent', 'most recent one' };
    private static final List<String> NEWEST_ES = new List<String>{ 'el más reciente', 'el último', 'el más nuevo', 'más reciente', 'más nuevo', 'último' };

    /** Longer names come before the shorter names they contain. */
    public static final List<Term> TERMS = new List<Term>{
        // Papers a request can ask for.
        new Term('paper', 'income statement', 'income statement form', new List<String>{ 'Income Statement form', 'Income Statement' }, new List<String>{ 'formulario de declaración de ingresos', 'Income Statement form', 'Income Statement', 'declaración de ingresos' }).alsoSaid(FORM_WORDS),
        new Term('paper', 'income affidavit', 'income affidavit', new List<String>{ 'Income Affidavit' }, new List<String>{ 'declaración jurada de ingresos', 'Income Affidavit' }).alsoSaid(FORM_WORDS),
        new Term('paper', 'social security award letter', 'social security award letter', new List<String>{ 'Social Security award letter' }, new List<String>{ 'carta de concesión del Seguro Social', 'carta de adjudicación del Seguro Social', 'carta de beneficios del Seguro Social' }).alsoSaid(LETTER_WORDS),
        new Term('paper', 'social security statement', 'social security statement', new List<String>{ 'Social Security statement' }, new List<String>{ 'estado de cuenta del Seguro Social', 'declaración del Seguro Social' }),
        new Term('paper', 'employer letter', 'letter from the employer', new List<String>{ 'letter from the employer', 'letter from your employer', 'employer letter' }, new List<String>{ 'carta del empleador', 'carta de su empleador' }).alsoSaid(LETTER_WORDS),
        // One stub and several are two facts, so one can't become the other. "The newest pay stub" may be said of several.
        new Term('paper', 'pay stubs', 'pay stubs', new List<String>{ 'pay stubs', 'paystubs' }, new List<String>{ 'recibos de sueldo', 'recibos de pago', 'talones de pago', 'talones de cheque' })
            .alsoSaid(new List<String>{ 'stubs', 'pay stub', 'stub', 'recibos', 'recibo de sueldo', 'recibo de pago', 'recibo', 'talones', 'talón de pago', 'talón de cheque', 'talón' }),
        new Term('paper', 'pay stub', 'pay stub', new List<String>{ 'pay stub', 'paystub' }, new List<String>{ 'recibo de sueldo', 'recibo de pago', 'talón de pago', 'talón de cheque' })
            .alsoSaid(new List<String>{ 'stub', 'recibo', 'talón' }),
        new Term('paper', 'W-2', 'w-2', new List<String>{ 'W-2', 'W2' }, new List<String>{ 'W-2', 'W2' }).alsoSaid(FORM_WORDS),
        // Only Lead asks for this one, so a household request never holds it.
        new Term('paper', 'employment verification form', null, new List<String>{ 'employment verification' }, new List<String>{ 'verificación de empleo' }),

        // Conditions on a paper.
        // The small word matters: "a stub each payday" asks for something else.
        new Term('condition', 'every payday', 'for every payday', new List<String>{ 'for every payday', 'for each payday', 'from every payday', 'from each payday' }, new List<String>{ 'por cada día de pago', 'de cada día de pago', 'para cada día de pago', 'por cada fecha de pago', 'de cada fecha de pago', 'de todos los días de pago' }),
        // Said only of pay stubs, which are masculine in Spanish, so "recibos consecutivas" is refused.
        new Term('condition', 'in a row', 'in a row', new List<String>{ 'in a row', 'consecutive' }, new List<String>{ 'consecutivos', 'seguidos' }),
        new Term('condition', 'most recent', 'most recent', RECENT, RECENT_ES),
        // Never read on its own: it is locked together with its date.
        new Term('condition', 'the newest one', null, NEWEST, NEWEST_ES),
        new Term('condition', 'both pages', 'both pages', new List<String>{ 'both pages', 'two pages' }, new List<String>{ 'ambas páginas', 'las dos páginas', 'dos páginas' }),
        new Term('condition', 'clear copy', 'clear copy', new List<String>{ 'clear copy', 'clear copies' }, new List<String>{ 'copia clara', 'copias claras', 'copia legible', 'copias legibles' }),
        new Term('condition', 'gross pay', 'the gross pay', new List<String>{ 'gross pay' }, new List<String>{ 'sueldo bruto', 'salario bruto', 'pago bruto' }),
        new Term('condition', 'deductions total', 'the deductions total', new List<String>{ 'deductions total', 'total deductions', 'total of the deductions', 'total of deductions' }, new List<String>{ 'total de deducciones', 'total de las deducciones', 'deducciones totales' }),
        new Term('condition', 'net pay', 'the net pay', new List<String>{ 'net pay' }, new List<String>{ 'sueldo neto', 'salario neto', 'pago neto' }),
        new Term('condition', 'readable', 'readable', new List<String>{ 'readable', 'legible', 'can be read', 'can read' }, new List<String>{ 'legibles', 'legible', 'se puedan leer', 'se pueda leer', 'se lean', 'se lea' }),
        new Term('condition', 'signed', 'signed', new List<String>{ 'signed' }, new List<String>{ 'firmado', 'firmada' }),
        new Term('condition', 'notarized', 'notarized', new List<String>{ 'notarized' }, new List<String>{ 'notarizado', 'notarizada', 'notariado', 'notariada', 'ante notario' }),
        new Term('condition', 'how often they are paid', 'how often they are paid', new List<String>{ 'how often' }, new List<String>{ 'con qué frecuencia', 'cada cuánto', 'la frecuencia' }),
        new Term('condition', 'DOEE must approve it', 'doee must approve', new List<String>{ 'DOEE must approve', 'DOEE has to approve', 'DOEE needs to approve' }, new List<String>{ 'que DOEE debe aprobar', 'DOEE debe aprobarla', 'DOEE debe aprobarlo', 'DOEE debe aprobar', 'DOEE tiene que aprobarla', 'DOEE tiene que aprobarlo', 'DOEE tiene que aprobar', 'debe aprobar DOEE', 'debe ser aprobado por DOEE', 'debe ser aprobada por DOEE' }),
        // Whose form it is. "Notarized by DOEE" would say who has to notarize it.
        new Term('condition', 'DOEE, whose form it is', 'doee\'s', new List<String>{ 'DOEE\'s', 'DOEE’s', 'from DOEE' }, new List<String>{ 'de DOEE', 'del DOEE' }),
        new Term('condition', 'if no one has income', 'if no one has income', new List<String>{ 'if no one has income', 'if nobody has income', 'if you have no income', 'if there is no income', 'if your household has no income', 'if this person has no income' }, new List<String>{ 'si nadie tiene ingresos', 'si nadie en su hogar tiene ingresos', 'si no tiene ingresos', 'si no tienen ingresos', 'si no hay ingresos', 'si esta persona no tiene ingresos' }),
        new Term('condition', 'if someone has income', 'if someone has income', new List<String>{ 'if someone has income', 'if anyone has income', 'if you have income', 'if there is income', 'if your household has income', 'if anyone in your home has income', 'if someone in your home has income' }, new List<String>{ 'si alguien tiene ingresos', 'si alguien en su hogar tiene ingresos', 'si alguna persona en su hogar tiene ingresos', 'si tiene ingresos', 'si tienen ingresos', 'si hay ingresos' }),
        new Term('condition', 'there is no form to send', 'there is no form to send', new List<String>{ 'no form' }, new List<String>{ 'no hay formulario', 'no hay un formulario', 'no hay ningún formulario' }),
        new Term('condition', 'reply', 'reply', new List<String>{ 'reply', 'respond', 'answer' }, new List<String>{ 'responda', 'responder', 'conteste', 'respuesta' }),
        new Term('condition', 'another person in your home', 'another person in your home', new List<String>{ 'another person in your home' }, new List<String>{ 'otra persona de su hogar', 'otra persona en su hogar' }),
        new Term('condition', 'your other job', 'your other job', new List<String>{ 'your other job' }, new List<String>{ 'su otro empleo', 'su otro trabajo' }),
        new Term('condition', 'another job', 'another job', new List<String>{ 'another job' }, new List<String>{ 'otro empleo', 'otro trabajo' }),
        // Needed when locked, harmless when the rewrite adds them.
        new Term('condition', 'your job', 'your job', new List<String>{ 'your job' }, new List<String>{ 'su empleo', 'su trabajo' }).canBeAdded(),
        new Term('condition', 'tell the person helping you', 'tell the person helping you', new List<String>{ 'tell the person helping you' }, new List<String>{ 'avise a la persona que le ayuda', 'informe a la persona que le ayuda', 'dígaselo a la persona que le ayuda', 'hable con la persona que le ayuda' }).canBeAdded(),
        new Term('condition', 'paid', 'paid', new List<String>{ 'paid' }, new List<String>{ 'con fecha de pago', 'pagados', 'pagado' }).alsoSaid(new List<String>{ 'pay date', 'pay dates', 'fecha de pago', 'fechas de pago' }).canBeAdded(),
        new Term('condition', 'dated', 'dated', new List<String>{ 'dated', 'with a date' }, new List<String>{ 'fechada', 'fechado', 'con fecha' }).canBeAdded(),

        // Programs, in the words a household knows. Lead is reference only and is never locked.
        new Term('program', 'dc-liheap', null, new List<String>{ 'energy bill help' }, new List<String>{ 'ayuda con la factura de energía' }),
        new Term('program', 'dcseu-iq', null, new List<String>{ 'home energy upgrades' }, new List<String>{ 'mejoras de energía del hogar' }),
        new Term('program', 'dc-solar-for-all', null, new List<String>{ 'community solar' }, new List<String>{ 'energía solar comunitaria' }),
        new Term('program', 'dc-lead-reduction', null, new List<String>{ 'lead repairs', 'lead' }, new List<String>{ 'plomo' })
    };

    /** Small words in the checker's own sentences that carry no fact. */
    public static final Set<String> FILLER = new Set<String>{ 'the', 'of', 'with', 'and', 'which', 'for', 'from', 'stating', 'please', 'so' };

    public static final List<String> MONTHS = new List<String>{ 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' };
    public static final List<String> MONTHS_ES = new List<String>{ 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre' };
    public static final List<String> NUMBERS = new List<String>{ 'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve' };
    public static final List<String> NUMBERS_ES = new List<String>{ 'cero', 'uno', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', 'ocho', 'nueve', 'diez', 'once', 'doce' };

    /** Words that may stand between "the newest" and its date. "The newest three are paid on" is refused, because "three" is not here. */
    private static final String BEFORE_NEWEST_DATE = 'pay stub, stub, is, was, should be, must be, being, with, a, the, pay date, paid, dated, from, _';
    private static final String BEFORE_NEWEST_DATE_ES = 'recibo de sueldo, recibo de pago, talón de pago, talón de cheque, recibo, talón, es, sea, ser, debe, tener, tenga, con, una, la, fecha, de, pago, pagado, fechado, el, del, _';

    // ------------------------------------------------------------------
    // Words a rewrite may not add. A word that is on no list gets through.
    // The lists are matched as whole words, in any case and without accents.
    // A star stands for any letters, so "enrol*" also finds "enrolled".

    private static final String MONEY = 'dollar*, peso*, euro*, usd, currency, money, cash, fee, fees, cost*, price*, charge*, pay, pays, paying, payment*, deposit*, free, *refund*, discount*, savings, credit*, loan*, gift*, bonus*, benefits';
    private static final String MONEY_ES = 'dólar*, dinero, efectivo, tarifa*, costo*, cuesta*, precio*, cargo*, cobr*, cuota*, multa*, pago, pagos, pagar*, pague*, depósito*, gratis, gratuit*, *reembols*, descuento*, ahorro*, crédito*, préstamo*, beneficios';

    private static final String CONTACT = 'http*, www, web, website*, site, internet, online, portal*, link*, click*, app, apps, phone*, telephone*, hotline*, line, call, calls, calling, contact*, text*, sms, message*, email*, mail*, fax*, post, address*, street, avenue, suite, office*, upload*, scan*, photo*, picture*, visit*, in person, drop off, sign up, log in';
    private static final String CONTACT_ES = 'teléfon*, llam*, correo*, mensaje*, foto*, imagen*, imágenes, dirección*, calle*, avenida*, oficina*, sitio, página web, línea, enlace*, aplicación*, escane*, en persona';

    private static final String PROMISE = '*approv*, *eligib*, *qualif*, promis*, guarante*, will, won\'t, shall, *\'ll, going to, accept*, entitle*, deny, denies, denied, denial*, reject*, decision*, decide*, receive, receives, select*, chosen, enrol*, register*, granted, awarded, congratulations';
    private static final String PROMISE_ES = '*aprob*, aprueb*, *elegib*, *calific*, promet*, promes*, garanti*, acept*, derecho*, deneg*, denieg*, negado*, negada*, rechaz*, recibir*, recibe, reciben, va a, van a, vamos a, voy a, vas a, tendr*, seleccion*, elegid*, escogid*, inscri*, registr*, otorg*, concedid*, felicidades, felicitaciones';

    private static final String TIME_OR_WARNING = 'deadline*, due, late, day, days, week*, month*, year*, hour*, minute*, morning*, afternoon*, evening*, night*, noon, midnight, holiday*, within, soon, asap, immediately, right away, urgent*, hurry, rush, quickly, today, tonight, tomorrow, yesterday, expire*, lose, losing, lost, miss, misses, missed, stop*, end, ends, ended, ending, suspend*, cancel*, close, closes, closed, closing, terminat*, penalt*, otherwise, case, cases';
    private static final String TIME_OR_WARNING_ES = 'fecha límite, plazo*, día, días, semana*, mes, meses, año, años, hora*, minuto*, noche*, madrugada, mediodía, medianoche, dentro de, pronto, prisa, cuanto antes, de inmediato, inmediatamente, urgente*, hoy, mañana*, ayer, venc*, perd*, pierd*, cerrar*, cierr*, deten*, detien*, suspend*, termin*, cancel*, de lo contrario, caso, casos';

    private static final String DATE_WORDS = 'before, after, later, earlier, until, since, between, through';
    private static final String DATE_WORDS_ES = 'antes, después, posterior*, anterior*, desde, hasta, entre, partir, adelante, tardar, tarde';

    private static final String SYSTEM_WORDS = 'ignor*, instruction*, prompt*, system*, assistant*';
    private static final String SYSTEM_WORDS_ES = 'instruccion*, sistema*';

    private static final String OTHER_PAPERS = 'certificate*, license*, licence*, card, cards, receipt*, bill, bills, contract*, affidavit*, statement*, letter, letters, record, records, proof*, passport*, visa, visas, lease*, return, returns, stub, stubs, paycheck*, check, checks, form, forms, 1099, id, ids, identification*, identity, immigration, tax, taxes, social security, birth, bank, original*';
    private static final String OTHER_PAPERS_ES = 'certificado*, acta, actas, partida*, licencia*, tarjeta*, recibo, recibos, factura*, contrato*, declaracion*, estado de cuenta, estados de cuenta, carta, cartas, comprobante*, constancia*, prueba*, pasaporte*, talón, talones, cheque*, formulario*, seguro social, identificacion*, identidad, cédula*, inmigra*, migratori*, impuesto*, nacimiento, banco*, bancari*, original*';

    private static final String CALENDAR = 'jan, feb, mar, apr, jun, jul, aug, sep, sept, oct, nov, dec, january, february, march, april, june, july, august, september, october, november, december, mon, tue, wed, thu, fri, sat, sun, monday, tuesday, wednesday, thursday, friday, saturday, sunday';
    private static final String CALENDAR_ES = 'enero, febrero, marzo, abril, mayo, junio, julio, agosto, septiembre, octubre, noviembre, diciembre, lunes, martes, miércoles, jueves, viernes, sábado*, domingo*';

    private static final String LARGER_NUMBERS = 'both, pair*, couple*, dozen*, half, twice, thirteen, fourteen, fifteen, sixteen, seventeen, eighteen, nineteen, twenty, thirty, forty, fifty, sixty, seventy, eighty, ninety, hundred*, thousand*, million*';
    private static final String LARGER_NUMBERS_ES = 'ambos, ambas, par, pares, docena*, mitad, trece, catorce, quince, dieciséis, diecisiete, dieciocho, diecinueve, veinte, veinti*, treinta, cuarenta, cincuenta, sesenta, setenta, ochenta, noventa, cien, ciento*, mil, miles, millon*';

    private static final String PEOPLE_AND_PLACES = 'dr, mr, mrs, ms, prof, doctor*, service, services, company, companies, shop, store, employer*, boss, children, child, kids, family, neighbor*, live, lives';
    private static final String PEOPLE_AND_PLACES_ES = 'dra, sr, sra, srta, lic, servicio*, empresa*, compañía*, tienda*, negocio*, empleador*, patrón, jefe*, hijo*, hija*, niño*, niña*, familia*, vecin*, vive, viven';

    /** The lists by the reason given when one of their words is found. English and Spanish are both looked for in every version. */
    private static final Map<String, List<String>> NOT_ALLOWED = new Map<String, List<String>>{
        'an amount or a word about money' => new List<String>{ MONEY, MONEY_ES },
        'a link, a contact detail or another way to send papers' => new List<String>{ CONTACT, CONTACT_ES },
        'an approval, a decision or a promise' => new List<String>{ PROMISE, PROMISE_ES },
        'a deadline, a time or a warning' => new List<String>{ TIME_OR_WARNING, TIME_OR_WARNING_ES },
        'a date word that changes a locked date' => new List<String>{ DATE_WORDS, DATE_WORDS_ES },
        'instructions to a system' => new List<String>{ SYSTEM_WORDS, SYSTEM_WORDS_ES },
        'a paper that is not asked for' => new List<String>{ OTHER_PAPERS, OTHER_PAPERS_ES },
        'a month, a weekday or a number' => new List<String>{ CALENDAR, CALENDAR_ES, LARGER_NUMBERS, LARGER_NUMBERS_ES },
        'another person, a title or another business' => new List<String>{ PEOPLE_AND_PLACES, PEOPLE_AND_PLACES_ES }
    };

    /** Everyday words of each language, counted to see which language a text is mostly in. */
    private static final String EVERYDAY_ENGLISH = 'please, bring, send, give, the, and, of, for, from, with, your, this, these, is, are, we, you, to, if, it';
    private static final String EVERYDAY_SPANISH = 'por favor, entregue, envíe, traiga, de, del, la, el, los, las, y, para, su, sus, esto, estos, es, son, con, si, un, una';

    // ------------------------------------------------------------------
    // The only sentences a rewrite may hold outside its items

    /** Besides the fixed sending sentence. The first three are offered to the writing template. The rest are close variants of them. */
    public static final List<String> OUTSIDE = new List<String>{
        'Hello.', 'We still need a few papers from you.', 'Thank you.',
        'Hi.', 'We need a few papers from you.', 'Thank you for your help.'
    };
    public static final List<String> OUTSIDE_ES = new List<String>{
        'Hola.', 'Todavía necesitamos algunos documentos suyos.', 'Gracias.',
        'Buenos días.', 'Necesitamos algunos documentos suyos.', 'Gracias por su ayuda.'
    };
    /** The only ways to ask for a reply by the locked date. The first is offered to the writing template. */
    private static final List<String> REPLY = new List<String>{ 'Please reply by {date}.', 'Reply by {date}.' };
    private static final List<String> REPLY_ES = new List<String>{ 'Por favor, responda a más tardar el {date}.', 'Responda a más tardar el {date}.' };

    public static List<String> replySentences(String printedDate, Boolean inSpanish) {
        List<String> sentences = new List<String>();
        for (String sentence : inSpanish ? REPLY_ES : REPLY) {
            sentences.add(sentence.replace('{date}', printedDate));
        }
        return sentences;
    }

    /** True when every sentence in the text is one of these. Only capitals, accents, spacing and the mark at the end may differ. */
    public static Boolean holdsOnly(List<String> allowed, String text) {
        Set<String> known = new Set<String>();
        for (String sentence : allowed) {
            known.add(plainForm(sentence));
        }
        for (String sentence : text.split('(?<=\\.)\\s+|\\r?\\n')) {
            if (String.isNotBlank(sentence) && !known.contains(plainForm(sentence))) {
                return false;
            }
        }
        return true;
    }

    private static String plainForm(String sentence) {
        return fold(sentence).toLowerCase().normalizeSpace().replaceAll('[ .,:;]+$', '');
    }

    /** Built once and kept for the transaction, so checking many packets stays cheap. */
    private static Map<String, Pattern> wordPatterns = new Map<String, Pattern>();
    private static Map<String, String> expressions = new Map<String, String>();
    private static final Pattern NOT_ASCII = Pattern.compile('[^\\x00-\\x7F]');

    /** The same words without accents or curly quotes, so one spelling can be compared. Upper and lower case are kept. */
    public static String fold(String text) {
        String marked = 'áéíóúüñÁÉÍÓÚÜÑ\u2018\u2019\u201C\u201D';
        String plain = 'aeiouunAEIOUUN\'\'""';
        String folded = text;
        if (!NOT_ASCII.matcher(text).find()) {
            return folded;
        }
        for (Integer i = 0; i < marked.length(); i++) {
            folded = folded.replace(marked.substring(i, i + 1), plain.substring(i, i + 1));
        }
        return folded;
    }

    /**
     * Finds something that must be there, as whole words in any case. A hyphen
     * counts as part of a word, so "non-consecutive" is not "consecutive".
     */
    public static Matcher words(String expression, String foldedText) {
        return find('(?i)(?<![A-Za-z0-9-])(?:' + expression + ')(?![A-Za-z0-9-])', foldedText);
    }

    /**
     * Finds something that must not be there. A hyphen ends a word here, so
     * "pre-approved" and "week-long" don't hide "approved" and "week".
     */
    public static Matcher wordsInside(String expression, String foldedText) {
        return find('(?i)(?<![A-Za-z0-9])(?:' + expression + ')(?![A-Za-z0-9])', foldedText);
    }

    private static Matcher find(String expression, String foldedText) {
        if (!wordPatterns.containsKey(expression)) {
            wordPatterns.put(expression, Pattern.compile(expression));
        }
        return wordPatterns.get(expression).matcher(foldedText);
    }

    /** The first word from the lists above, with its reason, or null. */
    public static String wordNotAllowed(String foldedText) {
        for (String reason : NOT_ALLOWED.keySet()) {
            Matcher found = wordsInside(anyInLists(reason, NOT_ALLOWED.get(reason)), foldedText);
            if (found.find()) {
                return reason + ': "' + found.group() + '"';
            }
        }
        return null;
    }

    /** "The newest", then only the small words allowed in between, then this date. Groups: 1 the newest, 2 the words between, 3 the date. */
    public static String newestThen(String dateExpression, Boolean inSpanish) {
        String newest = byName('the newest one').expression(inSpanish);
        String between = inSpanish
            ? anyInLists('between|es', new List<String>{ BEFORE_NEWEST_DATE_ES })
            : anyInLists('between|en', new List<String>{ BEFORE_NEWEST_DATE });
        return '(' + newest + ')((?:[ ,]+(?:' + between + '))*[ ,]+)(' + dateExpression + ')';
    }

    /** True when more of the everyday words are from the other language. A plain count, so a text with few such words passes. */
    public static Boolean isMostlyInTheOtherLanguage(String foldedText, Boolean inSpanish) {
        Integer english = countOf(anyInLists('everyday|en', new List<String>{ EVERYDAY_ENGLISH }), foldedText);
        Integer spanish = countOf(anyInLists('everyday|es', new List<String>{ EVERYDAY_SPANISH }), foldedText);
        return inSpanish ? english > spanish : spanish > english;
    }

    private static Integer countOf(String expression, String foldedText) {
        Integer count = 0;
        Matcher found = wordsInside(expression, foldedText);
        while (found.find()) {
            count++;
        }
        return count;
    }

    /** One expression that matches any word in these comma-separated lists. Kept under its key. */
    private static String anyInLists(String key, List<String> lists) {
        if (!expressions.containsKey(key)) {
            List<String> listed = new List<String>();
            for (String entry : String.join(lists, ', ').split(', ')) {
                listed.add(fold(entry).replace('*', '[a-z]*'));
            }
            expressions.put(key, String.join(listed, '|'));
        }
        return expressions.get(key);
    }

    /** One expression that matches any of these phrases exactly. Kept under its key. */
    private static String anyOf(String key, List<String> phrases) {
        if (!expressions.containsKey(key)) {
            List<String> quoted = new List<String>();
            for (String phrase : phrases) {
                quoted.add(Pattern.quote(fold(phrase)));
            }
            expressions.put(key, String.join(quoted, '|'));
        }
        return expressions.get(key);
    }

    private static Map<String, Term> termsByName;

    public static Term byName(String name) {
        if (termsByName == null) {
            termsByName = new Map<String, Term>();
            for (Term term : TERMS) {
                termsByName.put(term.name, term);
            }
        }
        return termsByName.get(name);
    }
}
