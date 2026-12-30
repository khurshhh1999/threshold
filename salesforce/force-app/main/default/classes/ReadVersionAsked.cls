/**
 * Says which version, if any, a caseworker's own message names. The agent's
 * script runs this, not the model. When a version is named, the script drops
 * every approval line until that version has been written and checked. In
 * trials the chat model sometimes made up a translation and put the last
 * text's line under it. Read only: saves nothing and calls no model.
 */
public with sharing class ReadVersionAsked {
    /** Never blank, so the script can compare it. */
    public static final String NONE = 'none';

    /** The start of a word is enough: "short" also finds "shorter" and "shorten". */
    private static final Map<String, List<String>> WORDS = new Map<String, List<String>>{
        'spanish' => new List<String>{ 'spanish', 'espanol', 'castellano', 'translat', 'traduc' },
        'short' => new List<String>{ 'short', 'brief', '320', 'text message' },
        'plain' => new List<String>{ 'plain', 'simple', 'simpli', 'english', 'easier' }
    };

    public class Input {
        @InvocableVariable(required=true label='What the caseworker typed')
        public String personWords;
    }

    public class Output {
        @InvocableVariable(description='spanish, short, plain or none')
        public String version = NONE;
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
            result.version = versionIn(message == null ? null : message.personWords);
            results.add(result);
        }
        return results;
    }

    private static String versionIn(String typed) {
        if (String.isBlank(typed)) {
            return NONE;
        }
        String message = ' ' + DocumentGlossary.fold(typed).toLowerCase().replaceAll('[^a-z0-9]+', ' ');
        for (String version : new List<String>{ 'spanish', 'short', 'plain' }) {
            for (String start : WORDS.get(version)) {
                if (message.contains(' ' + start)) {
                    return version;
                }
            }
        }
        return NONE;
    }
}
