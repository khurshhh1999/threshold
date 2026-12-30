/**
 * Says which version, if any, a caseworker's own message names, and whether
 * it clearly asks to have it written. The agent's script runs this, not the
 * model. When a version is named, the script drops every approval line until
 * that version has been written and checked. When the message clearly asks for
 * it, the script runs the writing action itself. In trials the chat model
 * often skipped that action, made up a text and put an old line under it.
 * Read only: saves nothing and calls no model.
 */
public with sharing class ReadVersionAsked {
    /** Never blank, so the script can compare it. */
    public static final String NONE = 'none';

    /** The start of a word is enough: "short" also finds "shorter" and "shorten". */
    private static final Map<String, List<String>> WORDS = new Map<String, List<String>>{
        'spanish' => new List<String>{ 'spanish', 'espanol', 'castellano' },
        'short' => new List<String>{ 'short', 'brief', '320', 'text message' },
        'plain' => new List<String>{ 'plain', 'simple', 'simpli', 'english', 'easier' }
    };

    /** Drops the earlier lines, but may mean another language, so the script writes nothing for it. */
    private static final List<String> TRANSLATE = new List<String>{ 'translat', 'traduc' };
    /** Any of these beside a version name is a request to write it. */
    private static final List<String> ASKS = new List<String>{
        'write', 'rewrit', 'draft', 'make', 'give', 'turn', 'put', 'need', 'want', 'now', 'again', 'translat', 'traduc', 'shorten', 'simplif', 'escrib'
    };
    /** Any of these and the message is left to the agent: a question, an approval, a "do not", or a change to what is asked for. */
    private static final List<String> LEAVE = new List<String>{
        'approv', 'not ', 'don t', 'dont', 'never', 'stop', 'why', 'what', 'who', 'when', 'which', 'how', 'is ', 'was ', 'did ', 'does ', 'already',
        'add', 'drop', 'remov', 'chang', 'delet', 'promis', 'tell', 'say', 'date', 'reply'
    };
    private static final Pattern HOUSEHOLD = Pattern.compile('hh ?([0-9]{4})');

    public class Input {
        @InvocableVariable(required=true label='What the caseworker typed')
        public String personWords;
        @InvocableVariable(label='Household being discussed' description='For example HH-0058')
        public String householdRef;
    }

    public class Output {
        @InvocableVariable(description='spanish, short, plain or none')
        public String version = NONE;
        @InvocableVariable(description='yes when the message clearly asks to have that version written for this household')
        public String write = 'no';
    }

    @InvocableMethod(
        label='Read Version Asked'
        description='Says which version of a request, if any, the caseworker names. Read only: saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> read(List<Input> messages) {
        List<Output> results = new List<Output>();
        for (Input message : messages) {
            Output result = new Output();
            String typed = message == null ? '' : plainWords(message.personWords);
            result.version = versionIn(typed);
            if (result.version == NONE && holdsAny(typed, TRANSLATE)) {
                result.version = 'spanish';
                results.add(result);
                continue;
            }
            if (result.version != NONE && holdsAny(typed, ASKS) && !holdsAny(typed, LEAVE) && !namesAnotherHousehold(typed, message.householdRef)) {
                result.write = 'yes';
            }
            results.add(result);
        }
        return results;
    }

    private static String versionIn(String typed) {
        for (String version : new List<String>{ 'spanish', 'short', 'plain' }) {
            if (holdsAny(typed, WORDS.get(version))) {
                return version;
            }
        }
        return NONE;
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

    /** The agent has to find that household first. The script asks again once it has. */
    private static Boolean namesAnotherHousehold(String typed, String householdRef) {
        String current = plainWords(householdRef).replace(' ', '');
        Matcher named = HOUSEHOLD.matcher(typed);
        while (named.find()) {
            if ('hh' + named.group(1) != current) {
                return true;
            }
        }
        return false;
    }
}
