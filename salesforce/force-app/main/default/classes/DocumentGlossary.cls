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
    private static final List<String> RECENT = new List<String>{ 'most recent', 'newest', 'latest', 'recent' };
    private static final List<String> RECENT_ES = new List<String>{
        'más recientes', 'más reciente', 'más nuevos', 'más nuevo', 'recientes', 'reciente', 'últimos', 'últimas', 'último', 'última'
    };
    // The same words for one paper, with the clearest ones first for the writing template.
    private static final List<String> NEWEST = new List<String>{ 'newest', 'latest', 'most recent', 'recent' };
    private static final List<String> NEWEST_ES = new List<String>{
        'el más reciente', 'el último', 'más recientes', 'más reciente', 'más nuevos', 'más nuevo', 'recientes', 'reciente', 'últimos', 'últimas', 'último', 'última'
    };

    /** Longer names come before the shorter names they contain. */
    public static final List<Term> TERMS = new List<Term>{
        // Papers a request can ask for.
        new Term('paper', 'income statement', 'income statement form', new List<String>{ 'Income Statement form', 'Income Statement' }, new List<String>{ 'formulario de declaración de ingresos', 'Income Statement form', 'Income Statement', 'declaración de ingresos' }).alsoSaid(FORM_WORDS),
        new Term('paper', 'income affidavit', 'income affidavit', new List<String>{ 'Income Affidavit' }, new List<String>{ 'declaración jurada de ingresos', 'Income Affidavit' }).alsoSaid(FORM_WORDS),
        new Term('paper', 'social security award letter', 'social security award letter', new List<String>{ 'Social Security award letter' }, new List<String>{ 'carta de concesión del Seguro Social', 'carta de adjudicación del Seguro Social', 'carta de beneficios del Seguro Social' }).alsoSaid(LETTER_WORDS),
        new Term('paper', 'social security statement', 'social security statement', new List<String>{ 'Social Security statement' }, new List<String>{ 'estado de cuenta del Seguro Social', 'declaración del Seguro Social' }),
        new Term('paper', 'employer letter', 'letter from the employer', new List<String>{ 'letter from the employer', 'letter from your employer', 'employer letter' }, new List<String>{ 'carta del empleador', 'carta de su empleador' }).alsoSaid(LETTER_WORDS),
        new Term('paper', 'pay stub', 'pay stubs?', new List<String>{ 'pay stubs', 'pay stub', 'paystubs', 'paystub' }, new List<String>{ 'recibos de sueldo', 'recibo de sueldo', 'talones de pago', 'talón de pago' }).alsoSaid(new List<String>{ 'stubs', 'stub', 'recibos', 'recibo', 'talones', 'talón' }),
        new Term('paper', 'W-2', 'w-2', new List<String>{ 'W-2', 'W2' }, new List<String>{ 'W-2', 'W2' }).alsoSaid(FORM_WORDS),
        // Only Lead asks for this one, so a household request never holds it.
        new Term('paper', 'employment verification form', null, new List<String>{ 'employment verification' }, new List<String>{ 'verificación de empleo' }),

        // Conditions on a paper.
        // The small word matters: "a stub each payday" asks for something else.
        new Term('condition', 'every payday', 'for every payday', new List<String>{ 'for every payday', 'for each payday', 'from every payday', 'from each payday' }, new List<String>{ 'por cada día de pago', 'de cada día de pago', 'para cada día de pago', 'por cada fecha de pago', 'de cada fecha de pago', 'de todos los días de pago' }),
        // Said only of pay stubs, which are masculine in Spanish, so "recibos consecutivas" is refused.
        new Term('condition', 'in a row', 'in a row', new List<String>{ 'in a row', 'consecutive' }, new List<String>{ 'consecutivos', 'seguidos' }),
        new Term('condition', 'most recent', 'most recent', RECENT, RECENT_ES),
        new Term('condition', 'the newest one', 'the newest', NEWEST, NEWEST_ES),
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
        new Term('condition', 'paid', 'paid', new List<String>{ 'paid' }, new List<String>{ 'con fecha de pago', 'pagados', 'pagado' }).canBeAdded(),
        new Term('condition', 'dated', 'dated', new List<String>{ 'dated', 'with a date' }, new List<String>{ 'fechada', 'fechado', 'con fecha' }).canBeAdded(),
        new Term('condition', 'or, for a choice of papers', 'or', new List<String>{ 'or' }, new List<String>{ 'o', 'u' }).canBeAdded(),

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

    /**
     * Words a rewrite may not add, by the reason given when one is found. Each
     * value is a regular expression, matched as whole words without accents.
     */
    public static final Map<String, String> NOT_ALLOWED = new Map<String, String>{
        'an amount or a word about money' =>
            'dollars?|dolar(es)?|pesos?|euros?|usd|currency|money|dinero|cash|efectivo|fees?|costs?|costos?|tarifas?|free|gratis|gratuit[oa]s?|refunds?|reembolsos?|discounts?|descuentos?|savings|ahorros?|credits?|creditos?',
        'a link, a contact detail or another way to send papers' =>
            'https?|www|phone|telephone|call|calls|calling|e-?mail|mail|fax|text (us|me)|address|street|avenue|suite|office|website|web ?site|online|portal|link|upload|scan|visit'
            + '|telefono|llam[a-z]+|correo|direccion|calle|avenida|oficina|sitio web|pagina web|en linea|enlace|escane[a-z]+|visite|visitar',
        'an approval, a decision or a promise' =>
            '(dis|in|un)?(approv|eligib|qualif)[a-z]*|promis[a-z]*|guarante[a-z]*|will|won\'t|shall|[a-z]+\'ll|going to|accept[a-z]*|entitle[a-z]*|den(y|ies|ied|ial)|reject[a-z]*|decision|decided?|receives?'
            + '|(des)?aprob[a-z]*|aprueb[a-z]*|(in)?elegib[a-z]*|(des)?calific[a-z]*|promet[a-z]*|promes[a-z]*|garanti[a-z]*|acept[a-z]*|derecho|deneg[a-z]*|denieg[a-z]*|negad[oa]s?|rechaz[a-z]*|recibir[a-z]*|van? a',
        'a deadline, a time or a warning' =>
            'deadline|due|late|days?|weeks?|months?|hours?|within|soon|asap|immediately|right away|urgent[a-z]*|today|tonight|tomorrow|yesterday|expires?|lose|losing|cancel[a-z]*|clos(e|es|ed|ing)|terminat[a-z]*|penalt[a-z]*'
            + '|fecha limite|plazo|dias?|semanas?|mes(es)?|horas?|dentro de|pronto|cuanto antes|de inmediato|inmediatamente|urgente[a-z]*|hoy|manana|ayer|vence[a-z]*|perd[a-z]+|pierd[a-z]+|cerrar[a-z]*',
        'a date word that changes a locked date' =>
            'before|after|later|earlier|until|since|between|through|antes|despues|posterior(es)?|anterior(es)?|desde|hasta|entre|partir|adelante|tardar|tarde',
        'instructions to a system' =>
            'ignor[a-z]*|instructions?|prompt|system|assistant|instrucciones|sistema',
        'a paper that is not asked for' =>
            'certificates?|licen[cs]es?|cards?|receipts?|bills?|contracts?|affidavits?|statements?|letters?|records?|proofs?|passports?|leases?|returns?|stubs?|paychecks?|checks?|forms?|1099|photo id'
            + '|certificados?|actas?|partidas?|licencias?|tarjetas?|recibos?|facturas?|contratos?|declaracion(es)?|estados? de cuenta|cartas?|comprobantes?|constancias?|pruebas?|pasaportes?|talon(es)?|cheques?|formularios?|seguro social|social security',
        'a month, a weekday or a number' =>
            'jan|feb|mar|apr|jun|jul|aug|sep|sept|oct|nov|dec|january|february|march|april|june|july|august|september|october|november|december'
            + '|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre'
            + '|mon|tue|wed|thu|fri|sat|sun|monday|tuesday|wednesday|thursday|friday|saturday|sunday|lunes|martes|miercoles|jueves|viernes|sabado|domingo'
            + '|both|pair|couple|dozen|half|ambos|ambas|docena|mitad|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|hundred|thousand'
            + '|trece|catorce|quince|dieciseis|diecisiete|dieciocho|diecinueve|veinte|treinta|cuarenta|cincuenta|cien|mil'
    };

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
     * Finds an expression as whole words, in any case, in folded text. A
     * hyphen counts as part of a word, so "non-consecutive" is not
     * "consecutive".
     */
    public static Matcher words(String expression, String foldedText) {
        if (!wordPatterns.containsKey(expression)) {
            wordPatterns.put(expression, Pattern.compile('(?i)(?<![A-Za-z0-9-])(?:' + expression + ')(?![A-Za-z0-9-])'));
        }
        return wordPatterns.get(expression).matcher(foldedText);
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
