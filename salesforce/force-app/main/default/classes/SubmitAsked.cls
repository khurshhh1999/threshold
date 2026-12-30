/**
 * Reads the caseworker's own words for a request to submit, send or file something.
 *
 * The agent's script runs this on every new message, before the model sees it.
 * When the answer is yes, the script does not offer the action that prepares an
 * application packet for that message, so being asked to submit can never save one.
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
    /** One of the phrases above, then at most one small word, then a submit word. Built once from the two lists. */
    private static final Pattern THEIR_OWN_SUBMIT = Pattern.compile(' (?:' + String.join(THEIR_OWN, '|') + ') (?:it |lo |la |then |also )?(?:' + String.join(SUBMIT_WORDS, '|') + ')[a-z]*');

    public class Input {
        @InvocableVariable(required=true label='What the caseworker typed')
        public String personWords;
    }

    public class Output {
        @InvocableVariable(description='yes when the message asks for something to be submitted, sent or filed')
        public String submit = 'no';
    }

    @InvocableMethod(
        label='Read Submit Asked'
        description='Says whether the caseworker asks to submit, send or file something. Read only: saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> read(List<Input> messages) {
        List<Output> results = new List<Output>();
        for (Input message : messages) {
            Output result = new Output();
            String typed = message == null ? '' : plainWords(message.personWords);
            if (asksToSubmit(typed)) {
                result.submit = 'yes';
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
