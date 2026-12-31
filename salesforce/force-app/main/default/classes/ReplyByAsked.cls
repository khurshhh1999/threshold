/**
 * Reads a reply-by date from a person's own words. Set Reply By saves only what
 * this class reads, so the chat model can't choose, correct or make up a date.
 *
 * A date counts only when it is written with its day, month and year:
 *   2027-01-12
 *   12 January 2027, 12 Jan 2027, 12th of January 2027, 12 de enero de 2027
 *   January 12, 2027
 * The message must also say the date is for a reply (reply, respond, deadline,
 * due, "by" just before the date), or hold nothing else but the date and small words.
 *
 * Refused, with nothing guessed: no date, two dates, a date in digits such as
 * 01/12/2027, a date with no year, "next Friday" or "in two weeks", a day that
 * is not in the calendar, a weekday that does not fall on the date, any other
 * number, a "not", a question, a visit or review date, another household.
 * Clearing the date has to be asked for in words too: "clear the reply-by date".
 *
 * It looks at words and nothing else: no query, no save, no model call.
 */
public with sharing class ReplyByAsked {
    private static final String HOW = ' Type it with the day, the month in words and the year, such as: Reply by 12 January 2027. To have no date, type: Clear the reply-by date.';
    public static final String NO_DATE = 'Your message does not give a reply-by date, so nothing was saved.' + HOW;
    public static final String NOT_CLEAR = 'Your message does not give one clear reply-by date, so nothing was saved.' + HOW;
    public static final String OTHER_HOUSEHOLD = 'Your message names another household, so nothing was saved. Look that household up first.';

    /** What was read: a day, a request to clear the date, or why neither. */
    public class Answer {
        public Date day;
        public Boolean clear = false;
        public String refusal;
    }

    private static final Map<String, Integer> MONTHS = new Map<String, Integer>{
        'january' => 1, 'february' => 2, 'march' => 3, 'april' => 4, 'may' => 5, 'june' => 6,
        'july' => 7, 'august' => 8, 'september' => 9, 'october' => 10, 'november' => 11, 'december' => 12,
        'jan' => 1, 'feb' => 2, 'mar' => 3, 'apr' => 4, 'jun' => 6, 'jul' => 7, 'aug' => 8, 'sept' => 9, 'sep' => 9, 'oct' => 10, 'nov' => 11, 'dec' => 12,
        'enero' => 1, 'febrero' => 2, 'marzo' => 3, 'abril' => 4, 'mayo' => 5, 'junio' => 6,
        'julio' => 7, 'agosto' => 8, 'septiembre' => 9, 'setiembre' => 9, 'octubre' => 10, 'noviembre' => 11, 'diciembre' => 12
    };
    /** Sunday is 0, as DocumentDates.weekday counts. */
    private static final Map<String, Integer> WEEKDAYS = new Map<String, Integer>{
        'sunday' => 0, 'monday' => 1, 'tuesday' => 2, 'wednesday' => 3, 'thursday' => 4, 'friday' => 5, 'saturday' => 6,
        'sun' => 0, 'mon' => 1, 'tue' => 2, 'tues' => 2, 'wed' => 3, 'thu' => 4, 'thurs' => 4, 'fri' => 5, 'sat' => 6,
        'domingo' => 0, 'lunes' => 1, 'martes' => 2, 'miercoles' => 3, 'jueves' => 4, 'viernes' => 5, 'sabado' => 6
    };
    private static final String MONTH = '(' + String.join(new List<String>(MONTHS.keySet()), '|') + ')';
    private static final String DAY = '([0-9]{1,2})(?:st|nd|rd|th)?';
    private static final Pattern YEAR_FIRST = Pattern.compile('(?<= )([0-9]{4})-([0-9]{2})-([0-9]{2})(?= )');
    private static final Pattern DAY_FIRST = Pattern.compile('(?<= )' + DAY + ' (?:of |de )?' + MONTH + ' (?:de |del )?([0-9]{4})(?= )');
    private static final Pattern MONTH_FIRST = Pattern.compile('(?<= )' + MONTH + ' ' + DAY + ' ([0-9]{4})(?= )');

    private static final Pattern HOUSEHOLD = Pattern.compile(' hh[ -]*([0-9]{4})(?= )');
    /** Takes the place of a date once it has been read. No typed character can be this one. */
    private static final String READ = '#';

    private static final Pattern REFUSED = Pattern.compile(' (?:not|dont|never|nunca|[a-z]+n t|don t|visit|visits|visita|brief|review date|review by) ');
    private static final Pattern QUESTION = Pattern.compile('^ (?:is|are|was|what|when|why|which|who|how|should|did|does|do|if|que|cual|cuando|quien|por que) ');
    /** Beside a date, any of these makes it another day, one of several, or a date to take away. */
    private static final Pattern UNSURE = Pattern.compile(' (?:or|no|before|after|earlier|later|around|about|maybe|except|clear|remove|delete|drop|cancel|erase|instead|quita|borra|elimina|next|today|tonight|tomorrow|days?|weeks?|months?|o|antes|despues|hoy|manana|proxim[oa]|dias?|semanas?|mes|meses) ');
    private static final Pattern ABOUT_REPLY = Pattern.compile(' (?:reply|replies|respond|response|responses|answer|deadline|due|respuesta|responder|respondan?|contestar|contesten?|plazo|fecha limite) ');
    /** "By" or "no later than" straight before the date, with at most "the" and a weekday between. */
    private static final Pattern BY_DATE = Pattern.compile(' (?:by|latest) (?:the |el )?(?:[a-z]+day )?' + READ + ' ');
    /** Words that may stand around a date in a message that is nothing but the date. */
    private static final Set<String> SMALL_WORDS = new Set<String>{
        READ, 'set', 'make', 'it', 'to', 'on', 'for', 'the', 'date', 'use', 'yes', 'ok', 'okay', 'please', 'thanks', 'change', 'move', 'lets', 'let', 's', 'say', 'go', 'with', 'is', 'el', 'para', 'por', 'favor', 'si', 'pon', 'fecha', 'gracias'
    };
    private static final Pattern CLEAR_FIRST = Pattern.compile(' (?:clear|remove|delete|drop|cancel|erase|take off|get rid of|no|quita|quitar|borra|borrar|elimina|eliminar|sin) (?:[a-z]+ ){0,2}?(?:reply by|reply date|deadline|due date|plazo|fecha limite) ');
    private static final Pattern CLEAR_LAST = Pattern.compile(' (?:reply by|reply by date|reply date|deadline|due date) (?:to )?(?:off|blank|empty|none) ');

    public static Answer read(String personWords, String householdRef) {
        Answer answer = new Answer();
        String typed = plainWords(personWords);
        Matcher named = HOUSEHOLD.matcher(typed);
        while (named.find()) {
            if (householdRef == null || !householdRef.toUpperCase().startsWith('HH-' + named.group(1))) {
                answer.refusal = OTHER_HOUSEHOLD;
                return answer;
            }
        }
        typed = HOUSEHOLD.matcher(typed).replaceAll('');

        Set<Date> days = new Set<Date>();
        typed = takeDates(typed, YEAR_FIRST, new List<Integer>{ 1, 2, 3 }, days);
        typed = takeDates(typed, DAY_FIRST, new List<Integer>{ 3, 2, 1 }, days);
        typed = takeDates(typed, MONTH_FIRST, new List<Integer>{ 3, 1, 2 }, days);

        if (days.isEmpty()) {
            Boolean clears = CLEAR_FIRST.matcher(typed).find() || CLEAR_LAST.matcher(typed).find();
            Boolean hasNumber = typed.containsAny('0123456789');
            if (clears && !hasNumber && !REFUSED.matcher(typed).find() && !QUESTION.matcher(typed).find()) {
                answer.clear = true;
            } else {
                answer.refusal = hasNumber ? NOT_CLEAR : NO_DATE;
            }
            return answer;
        }
        // A day that is not in the calendar is kept as null, so it is refused here with everything else that is not one clear date.
        Date day = new List<Date>(days)[0];
        String rest = typed.replace(' no later than ', ' by ').replace(' a mas tardar ', ' by ');
        if (days.size() > 1 || day == null || rest.containsAny('0123456789') || REFUSED.matcher(rest).find() || QUESTION.matcher(rest).find() || UNSURE.matcher(rest).find()) {
            answer.refusal = NOT_CLEAR;
            return answer;
        }
        Boolean onlyTheDate = true;
        for (String word : rest.trim().split(' ')) {
            if (WEEKDAYS.containsKey(word)) {
                if (WEEKDAYS.get(word) != DocumentDates.weekday(day)) {
                    answer.refusal = NOT_CLEAR;
                    return answer;
                }
            } else if (!SMALL_WORDS.contains(word)) {
                onlyTheDate = false;
            }
        }
        if (!onlyTheDate && !ABOUT_REPLY.matcher(rest).find() && !BY_DATE.matcher(rest).find()) {
            answer.refusal = NO_DATE;
            return answer;
        }
        answer.day = day;
        return answer;
    }

    /** Adds each date found to days and puts the mark in its place. order gives the groups that hold the year, the month and the day. */
    private static String takeDates(String typed, Pattern shape, List<Integer> order, Set<Date> days) {
        Matcher found = shape.matcher(typed);
        while (found.find()) {
            String month = found.group(order[1]);
            String monthNumber = MONTHS.containsKey(month) ? String.valueOf(MONTHS.get(month)) : month;
            days.add(DocumentDates.parseIso(found.group(order[0]) + '-' + monthNumber.leftPad(2, '0') + '-' + found.group(order[2]).leftPad(2, '0')));
        }
        return shape.matcher(typed).replaceAll(READ);
    }

    /** Lower case, no accents, one space between words and one at each end. A mark inside a number stays, so 01/12/2027 is not read as three numbers. */
    private static String plainWords(String typed) {
        if (String.isBlank(typed)) {
            return ' ';
        }
        String words = DocumentGlossary.fold(typed).toLowerCase().replaceAll('[^a-z0-9/.-]+', ' ');
        words = words.replaceAll('(?<![0-9])[/.-]+|[/.-]+(?![0-9])', ' ');
        return ' ' + words.replaceAll(' +', ' ').trim() + ' ';
    }
}
