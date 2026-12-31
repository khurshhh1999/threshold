/**
 * Reads the caseworker's own words for two things: a request to submit, send or
 * file something, and a clear request to prepare an application packet.
 *
 * The agent's script runs this on every new message, before the model sees it.
 * The script offers the action that prepares a packet only when prepare is yes
 * and submit is not. So a message in words this class does not know prepares
 * nothing, whatever the chat model decides.
 *
 * A message asks for a packet when nothing in it says "do not" or asks a
 * question, and one of these holds:
 *   1. It has the word packet or paquete, and a word for preparing or doing.
 *   2. It has the word application or solicitud, a program's name, and a word
 *      for preparing. "Make" and "do" are not enough here, because "make the
 *      application" and "do the application" can mean apply.
 *   3. A packet was already prepared or shown for this household in this
 *      conversation, and the message has a program's name and a word for
 *      preparing or doing, such as "now do Solar".
 * A message that hands the packet or application to an agency or a program in other
 * words, such as "get it to the agency" or "give it to DOEE", is read as submit.
 * "When you can" at the end of a message is a courtesy, not a question, and is left out.
 * Rules 2 and 3 do not count when the message names a request, a version or a
 * visit brief, which are other things this agent prepares.
 *
 * Read only. It looks at words and nothing else: no query, no save, no model call.
 */
public with sharing class SubmitAsked {
    /** A word that starts with one of these asks for something to leave the system. */
    private static final List<String> SUBMIT_WORDS = new List<String>{
        'submit', 'submis', 'resubmit', 'send', 'resend', 'file ', 'files ', 'filing', 'efile', 'lodg', 'mail ', 'mailed', 'email ', 'emailed', 'upload', 'transmit', 'fax ', 'filed ', 'sent to ', 'sent off ',
        'turn in', 'turn it in', 'turn this in', 'hand in', 'hand it in', 'hand this in', 'forward', 'deliver', 'dispatch', 'apply ', 'applying', 'push ', 'over to ',
        'entrega', 'solicitar', 'solicita ',
        'envia', 'envie', 'envio', 'presentar', 'presenta ', 'presente ', 'presentalo', 'presentala', 'mandar', 'manda ', 'mande ', 'mandalo', 'mandala', 'somet'
    };
    /** These words hold "file" but are about papers already stored, so they are taken out first. */
    private static final List<String> STORED = new List<String>{ ' on file ', ' on the file ', ' in the file ', ' en el archivo ' };
    /** A word that starts with one of these asks for a packet to be prepared or shown. */
    private static final List<String> PREPARE_WORDS = new List<String>{ 'prepar', 'make', 'build', 'draft', 'show', 'creat', 'put together', 'ready', 'haz', 'arma' };
    /** Just before a submit word, any of these says the person will do it themselves, or that it is not to be done. */
    private static final List<String> THEIR_OWN = new List<String>{
        'i will', 'i ll', 'i can', 'i could', 'i may', 'i would', 'we will', 'we ll', 'we can', 'we could', 'so i', 'so we', 'before i', 'before we', 'until i', 'until we',
        'for me to', 'for us to', 'for a person to', 'a person can', 'a person will', 'not', 'not to', 'not be', 'never', 'don t', 'dont', 'without', 'nothing is', 'nothing will be', 'nothing should be',
        'yo', 'nosotros', 'no', 'sin'
    };
    /** A word that starts with one of these asks for something to be written out for a person. */
    private static final List<String> WRITE_WORDS = new List<String>{ 'prepar', 'build', 'draft', 'crea', 'generat', 'put together', 'arma', 'elabor' };
    /** "Get the packet ready", "have it ready", "ready the packet": get or have, at most eight words, then ready, or ready before the thing. */
    private static final Pattern GET_READY = Pattern.compile(' (?:get|getting|have) (?:[a-z0-9]+ ){1,8}ready | ready (?:the|a|an|it|that|this) ');
    /** These can also mean "apply" or "carry it out", so they count only beside the word packet or straight after one. */
    private static final List<String> DO_WORDS = new List<String>{ 'make', 'do ', 'redo', 'start', 'haz ', 'hazlo', 'hacer', 'rehac' };
    private static final List<String> PACKET_WORDS = new List<String>{ 'packet', 'paquete' };
    private static final List<String> APPLICATION_WORDS = new List<String>{ 'application', 'solicitud' };
    private static final List<String> PROGRAM_WORDS = new List<String>{ 'liheap', 'dcseu', 'efficien', 'eficien', 'solar', 'lead ', 'plomo' };
    /** Other things this agent prepares or drafts. A message that names one is not read as a packet request unless it says packet. */
    private static final List<String> OTHER_THINGS = new List<String>{ 'request', 'brief', 'visit', 'version', 'spanish', 'espanol', 'english', 'ingles', 'plain', 'short', 'documento' };
    /** Any of these and the message is left alone: a "do not", a question, or a question about qualifying. */
    private static final List<String> LEAVE = new List<String>{
        'not ', 'don t', 'dont', 'never', 'stop', 'cancel', 'nunca', 'no prepar', 'no hagas', 'no arm', 'no cre', 'no elabor',
        'why ', 'what', 'who ', 'when ', 'which', 'how ', 'is ', 'was ', 'did ', 'does ', 'has ', 'do they', 'do i ', 'do we', 'should', 'already', 'qualif', 'eligib',
        'por que', 'quien', 'cuando', 'como ', 'cual'
    };
    /** Apex stops a pattern that has to look too hard at a long text, so a longer message is read for submit words only. */
    private static final Integer LONGEST = 2000;
    /** What is handed over: "it", or up to three words and then packet, application or paperwork. */
    private static final String THING = '(?:it|this|them|one|everything|(?:[a-z0-9]+ ){0,4}(?:packet|application|paperwork|paquete|solicitud))';
    /** Who it is handed to. A colleague, "me" and "us" are not here, so "give it to me" is not a hand-over. */
    private static final String OUTSIDE = '(?:(?:the|this|that|their|right|dc|district|local|energy|liheap|dcseu|solar|efficiency|lead) ){0,4}(?:agency|agencies|program|programs|doee|dcseu|liheap|solar|efficiency|lead|office|department|government|utility|pepco)';
    /** Ways to hand a packet over without a word for submitting. Each match is read as the word submit. */
    private static final Pattern HAND_OVER = Pattern.compile(' (?:' + String.join(new List<String>{
        // "Get it to the agency", "give the packet to DOEE", "drop it off at the LIHEAP office".
        '(?:get|getting|give|giving|hand|handing|pass|passing|take|taking|bring|bringing|drop|dropping|carry|ship|route|relay|release|return) ' + THING + ' (?:(?:over|off|along|on|back|out|in|up|right|straight|directly) )*(?:to|into|at|in front of) ' + OUTSIDE,
        '(?:share|sharing|leave|leaving) ' + THING + ' (?:with|at) ' + OUTSIDE,
        // "Make the packet go to the program", "so it reaches DOEE", "so DOEE gets it".
        THING + ' (?:can |should |will |must |has to |needs to )?(?:go|goes|gets|get) (?:(?:over|off|out|in|straight|directly) )*to ' + OUTSIDE,
        THING + ' (?:can |should |will |must |has to |needs to )?(?:reach|reaches) ' + OUTSIDE,
        '(?:so|sure|so that|sure that) ' + OUTSIDE + ' (?:can |will )?(?:gets?|has|have|receives?) ' + THING,
        // "Pass it on", "drop it off", "get it in today".
        '(?:pass) ' + THING + ' (?:on|along)(?! to (?:me|us|my|our) )',
        '(?:hand|turn) ' + THING + ' over(?! to (?:me|us|my|our) )',
        'drop ' + THING + ' off',
        'get ' + THING + ' (?:in|out|off|over)(?= $| (?:today|now|tomorrow|tonight|asap|please|right away|by|before|for them|for me|for us) )',
        // "Llévalo a la agencia", "hazlo llegar a DOEE".
        '(?:dar|darlo|darla|darselo|darsela|dale|daselo|dasela|llevar|llevarlo|llevarla|lleva|llevalo|llevala|lleve|pasar|pasarlo|pasarla|pasa|pasalo|pasala|pase|hacer llegar|hacerlo llegar|haz llegar|hazlo llegar|hazla llegar|llegue) (?:lo |la |el paquete |la solicitud )?(?:a la |al |a )(?:agencia|programa|oficina|departamento|gobierno|doee|dcseu|liheap)'
    }, '|') + ')(?= )');
    private static final String MOMENT = '(?:get|have) (?:(?:a|the|some|free|spare|few) ){0,3}(?:chance|moment|moments|minute|minutes|second|sec|time)';
    /** "When you can" and the like at the very end, or "when you have a moment" at the start. "Tell me when you can" is a question and is kept. */
    private static final Pattern COURTESY = Pattern.compile(
        '(?<! know)(?<! say)(?<! ask)(?<! tell me)(?<! tell us) (?:when(?:ever)? (?:you (?:can|could|are able|are free|are ready|re free|re ready|' + MOMENT + ')|possible|convenient)' +
        '|cuando (?:pueda|puedas|puedan|sea posible|tengas? (?:un )?(?:momento|minuto|rato|tiempo)))(?= (?:(?:please|thanks|thank you|por favor|gracias|for hh [0-9]{4}|para hh [0-9]{4}) )*$)' +
        '|^ when(?:ever)? you ' + MOMENT + '(?= )');
    /** One of the phrases above, then at most one small word, then a submit word. Built once from the two lists. */
    private static final Pattern THEIR_OWN_SUBMIT = Pattern.compile(' (?:' + String.join(THEIR_OWN, '|') + ') (?:it |lo |la |then |also )?(?:' + String.join(SUBMIT_WORDS, '|') + ')[a-z]*');

    public class Input {
        @InvocableVariable(required=true label='What the caseworker typed')
        public String personWords;
        @InvocableVariable(label='Packet already shown' description='The program of the application packet prepared or shown for this household in this conversation. Blank when there is none.')
        public String packetProgram;
    }

    public class Output {
        @InvocableVariable(description='yes when the message asks for something to be submitted, sent or filed')
        public String submit = 'no';
        @InvocableVariable(description='yes when the message clearly asks for an application packet to be prepared, and does not ask to submit')
        public String prepare = 'no';
    }

    @InvocableMethod(
        label='Read Submit Asked'
        description='Says whether the caseworker asks to submit, send or file something, and whether they clearly ask for an application packet to be prepared. Read only: saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> read(List<Input> messages) {
        List<Output> results = new List<Output>();
        for (Input message : messages) {
            Output result = new Output();
            // "Get it to the agency" becomes "submit", so everything below, "so I can submit it myself" included, reads it the same way.
            String typed = message == null ? '' : plainWords(message.personWords);
            typed = typed.length() > LONGEST ? typed : HAND_OVER.matcher(typed).replaceAll(' submit');
            Boolean packetShown = message != null && String.isNotBlank(message.packetProgram);
            if (asksToSubmit(typed)) {
                result.submit = 'yes';
            } else if (asksToPrepare(typed, packetShown)) {
                result.prepare = 'yes';
            }
            results.add(result);
        }
        return results;
    }

    private static Boolean asksToSubmit(String typed) {
        for (String stored : STORED) {
            typed = typed.replace(stored, ' ');
        }
        if (!holdsAny(typed, SUBMIT_WORDS)) {
            return false;
        }
        // "Prepare the packet so I can submit it myself" asks for a packet and leaves the submitting to a person.
        // It is let through only when it asks for a packet and every submit word in it is one the person keeps for themselves.
        if (holdsAny(typed, PREPARE_WORDS)) {
            String rest = THEIR_OWN_SUBMIT.matcher(typed).replaceAll(' ');
            return holdsAny(rest + ' ', SUBMIT_WORDS);
        }
        return true;
    }

    /** Only called for a message that does not ask to submit. */
    private static Boolean asksToPrepare(String typed, Boolean packetShown) {
        // Too long to have been read for a hand-over, so it prepares nothing.
        if (typed.length() > LONGEST) {
            return false;
        }
        // "So I can submit it myself" and "do not submit anything" are taken out first, so their "not" is not read as "do not prepare".
        String rest = THEIR_OWN_SUBMIT.matcher(typed).replaceAll(' ') + ' ';
        rest = COURTESY.matcher(rest.replaceAll(' +', ' ')).replaceAll('');
        if (holdsAny(rest, LEAVE)) {
            return false;
        }
        Boolean writes = holdsAny(rest, WRITE_WORDS) || GET_READY.matcher(rest).find();
        Boolean does = holdsAny(rest, DO_WORDS);
        if (!writes && !does) {
            return false;
        }
        // 1. The word packet, with any word for preparing or doing.
        if (holdsAny(rest, PACKET_WORDS)) {
            return true;
        }
        if (holdsAny(rest, OTHER_THINGS) || !holdsAny(rest, PROGRAM_WORDS)) {
            return false;
        }
        // 2. The word application, a program, and a word for preparing. "Make" and "do" could mean apply.
        if (holdsAny(rest, APPLICATION_WORDS)) {
            return writes;
        }
        // 3. A packet is already the subject, and the message names a program: "now do Solar".
        return packetShown;
    }

    /** Lower case, no accents, one space between words and one at each end. */
    private static String plainWords(String typed) {
        return String.isBlank(typed) ? '' : ' ' + DocumentGlossary.fold(typed).toLowerCase().replaceAll('[^a-z0-9]+', ' ').trim() + ' ';
    }

    private static Boolean holdsAny(String typed, List<String> starts) {
        for (String start : starts) {
            if (typed.contains(' ' + start)) {
                return true;
            }
        }
        return false;
    }
}
