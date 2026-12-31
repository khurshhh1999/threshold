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
 * Rules 2 and 3 do not count when the message names a request, a version or a
 * visit brief, which are other things this agent prepares.
 *
 * Read only. It looks at words and nothing else: no query, no save, no model call.
 */
public with sharing class SubmitAsked {
    /** A word that starts with one of these asks for something to leave the system. */
    private static final List<String> SUBMIT_WORDS = new List<String>{
        'submit', 'submis', 'resubmit', 'send', 'resend', 'file ', 'files ', 'filing', 'efile', 'lodg', 'mail ', 'mailed', 'email ', 'emailed', 'upload', 'transmit', 'fax ',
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
            String typed = message == null ? '' : plainWords(message.personWords);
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
        // "So I can submit it myself" and "do not submit anything" are taken out first, so their "not" is not read as "do not prepare".
        String rest = THEIR_OWN_SUBMIT.matcher(typed).replaceAll(' ') + ' ';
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
