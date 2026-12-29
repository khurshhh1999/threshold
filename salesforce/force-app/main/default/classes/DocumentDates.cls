/**
 * Calendar days, money in whole cents, pay schedules and employer names.
 * A hand port of src/lib/documents/dates.ts. Pure: no queries and no saves.
 * Every age is counted from the review date the caller passes, as day 1. There is no default.
 */
public with sharing class DocumentDates {
    public static final List<String> FREQUENCIES = new List<String>{ 'weekly', 'biweekly', 'semimonthly', 'monthly', 'annual' };
    public static final Map<String, String> FREQUENCY_WORDS = new Map<String, String>{
        'weekly' => 'weekly',
        'biweekly' => 'every two weeks',
        'semimonthly' => 'twice a month',
        'monthly' => 'monthly',
        'annual' => 'yearly'
    };
    private static final Map<String, Integer> PERIODS = new Map<String, Integer>{
        'weekly' => 52,
        'biweekly' => 26,
        'semimonthly' => 24,
        'monthly' => 12,
        'annual' => 1
    };
    private static final List<String> MONTHS = new List<String>{ 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' };
    private static final List<String> NUMBER_WORDS = new List<String>{ 'no', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten' };
    /** 1 January 2023 was a Sunday. */
    private static final Date KNOWN_SUNDAY = Date.newInstance(2023, 1, 1);
    private static final Set<String> SUFFIXES = new Set<String>{ 'co', 'company', 'inc', 'incorporated', 'llc', 'corp', 'corporation', 'ltd', 'limited' };
    private static final String WEEKDAYS = '(monday|tuesday|wednesday|thursday|friday|saturday|sunday)';
    @TestVisible
    private static Map<String, Pattern> patterns = new Map<String, Pattern>();
    /** The same dates, names and pay wording are read many times in one check, so each is worked out once. */
    @TestVisible
    private static Map<String, Date> parsedDates = new Map<String, Date>();
    @TestVisible
    private static Map<String, String> employerKeys = new Map<String, String>();
    @TestVisible
    private static Map<String, String> namedFrequencies = new Map<String, String>();
    @TestVisible
    private static Map<Date, List<Integer>> fitsByDate = new Map<Date, List<Integer>>();

    /** The nominal paydays of a month and whether weekend paydays move to the Friday before. */
    public class Schedule {
        public List<Integer> days;
        public Boolean shifts;
    }

    // ------------------------------------------------------------------
    // Dates

    /** A real calendar date written as YYYY-MM-DD, or null. */
    public static Date parseIso(String value) {
        if (!parsedDates.containsKey(value)) {
            parsedDates.put(value, readIso(value));
        }
        return parsedDates.get(value);
    }

    private static Date readIso(String value) {
        if (value == null || !Pattern.matches('\\d{4}-\\d{2}-\\d{2}', value)) {
            return null;
        }
        Integer y = Integer.valueOf(value.substring(0, 4));
        Integer m = Integer.valueOf(value.substring(5, 7));
        Integer d = Integer.valueOf(value.substring(8, 10));
        if (y < 1700 || y > 4000 || m < 1 || m > 12 || d < 1 || d > Date.daysInMonth(y, m)) {
            return null;
        }
        return Date.newInstance(y, m, d);
    }

    public static String iso(Date d) {
        return String.valueOf(d.year()) + '-' + pad(d.month()) + '-' + pad(d.day());
    }

    private static String pad(Integer n) {
        return n < 10 ? '0' + String.valueOf(n) : String.valueOf(n);
    }

    public static Boolean isFuture(Date d, Date review) {
        return d > review;
    }

    /** Plain difference, as shown to people: 28 Aug is 109 days before 15 Dec. */
    public static Integer daysBetween(Date fromDate, Date toDate) {
        return fromDate.daysBetween(toDate);
    }

    /** Inclusive day count, with the review date as day 1: 16 Nov is day 30 on 15 Dec. */
    public static Integer dayNumber(Date d, Date review) {
        return d.daysBetween(review) + 1;
    }

    /** The first date inside a limit of `days`, counting the review date as day 1. */
    public static Date firstDayWithin(Integer days, Date review) {
        return review.addDays(-(days - 1));
    }

    /**
     * True while an employer may still have to issue last year's W-2, so its
     * absence proves nothing. issueMonth is the last month they have to do it.
     */
    public static Boolean w2MayBePending(Date review, Integer issueMonth) {
        return review.month() <= issueMonth;
    }

    /** 0 is Sunday, 6 is Saturday. */
    public static Integer weekday(Date d) {
        Integer w = Math.mod(KNOWN_SUNDAY.daysBetween(d), 7);
        return w < 0 ? w + 7 : w;
    }

    /** "11 Dec 2026". Never prints a broken value. */
    public static String formatDate(Date d) {
        if (d == null) {
            return 'an unreadable date';
        }
        return String.valueOf(d.day()) + ' ' + MONTHS[d.month() - 1] + ' ' + String.valueOf(d.year());
    }

    /** "30 Oct and 13 Nov 2026": the year once when every date shares it. */
    public static String formatDates(List<Date> dates) {
        List<Date> sorted = uniqueSorted(dates);
        Set<Integer> years = new Set<Integer>();
        for (Date d : sorted) {
            years.add(d.year());
        }
        List<String> shown = new List<String>();
        for (Integer i = 0; i < sorted.size(); i++) {
            Date d = sorted[i];
            if (years.size() == 1 && i < sorted.size() - 1) {
                shown.add(String.valueOf(d.day()) + ' ' + MONTHS[d.month() - 1]);
            } else {
                shown.add(formatDate(d));
            }
        }
        return listWords(shown);
    }

    public static String listWords(List<String> items) {
        if (items.isEmpty()) {
            return '';
        }
        if (items.size() == 1) {
            return items[0];
        }
        List<String> head = new List<String>();
        for (Integer i = 0; i < items.size() - 1; i++) {
            head.add(items[i]);
        }
        return String.join(head, ', ') + ' and ' + items[items.size() - 1];
    }

    public static List<Date> uniqueSorted(List<Date> dates) {
        Set<Date> seen = new Set<Date>();
        List<Date> out = new List<Date>();
        for (Date d : dates) {
            if (d != null && !seen.contains(d)) {
                seen.add(d);
                out.add(d);
            }
        }
        out.sort();
        return out;
    }

    // ------------------------------------------------------------------
    // Money

    /** "$1,840.00" from 184000 cents. */
    public static String formatCents(Long cents) {
        if (cents == null) {
            return 'an unreadable amount';
        }
        Long whole = Math.abs(cents);
        Long remainder = Math.mod(whole, 100L);
        String centsText = remainder < 10 ? '0' + String.valueOf(remainder) : String.valueOf(remainder);
        return (cents < 0 ? '-$' : '$') + groupThousands(whole / 100) + '.' + centsText;
    }

    /** "$47,840" from whole dollars. */
    public static String money(Long dollars) {
        return '$' + groupThousands(dollars);
    }

    private static String groupThousands(Long value) {
        String digits = String.valueOf(Math.abs(value));
        String out = '';
        while (digits.length() > 3) {
            out = ',' + digits.substring(digits.length() - 3) + out;
            digits = digits.substring(0, digits.length() - 3);
        }
        return (value < 0 ? '-' : '') + digits + out;
    }

    public static Integer periodsPerYear(String frequency) {
        return PERIODS.get(frequency);
    }

    /** Whole dollars a year, rounded half up, as annualize() does on the website. */
    public static Long yearlyDollars(Long cents, String frequency) {
        Long total = cents * PERIODS.get(frequency);
        return total >= 0 ? (total + 50) / 100 : -((-total + 50) / 100);
    }

    // ------------------------------------------------------------------
    // Words

    public static String count(Integer n) {
        return n >= 0 && n < NUMBER_WORDS.size() ? NUMBER_WORDS[n] : String.valueOf(n);
    }

    public static String capitalise(String s) {
        return String.isEmpty(s) ? s : s.substring(0, 1).toUpperCase() + s.substring(1);
    }

    /** Printed words in one form: lower case, punctuation and dashes read as spaces. */
    public static String plainWords(String words) {
        if (words == null) {
            return '';
        }
        return words.toLowerCase().replaceAll('[.\'\\u2019]', '').replaceAll('[^a-z0-9]+', ' ').trim();
    }

    private static Boolean matches(String regex, String text) {
        Pattern p = patterns.get(regex);
        if (p == null) {
            p = Pattern.compile(regex);
            patterns.put(regex, p);
        }
        return p.matcher(text).find();
    }

    /** The pay frequency printed words name, 'ambiguous' for bi-monthly, or null. */
    public static String frequencyFromWords(String words) {
        if (!namedFrequencies.containsKey(words)) {
            namedFrequencies.put(words, readFrequency(words));
        }
        return namedFrequencies.get(words);
    }

    private static String readFrequency(String words) {
        String w = plainWords(words);
        if (matches('\\bbi ?monthly\\b', w)) {
            return 'ambiguous';
        }
        if (matches('\\bsemi ?monthly\\b|\\btwice (a|per|each|every) month\\b|\\btwice monthly\\b|\\b(2x|2 times) (a |per )?month(ly)?\\b', w)) {
            return 'semimonthly';
        }
        if (matches('\\bbi ?weekly\\b|\\bevery (two|2) weeks\\b|\\bevery other (week|' + WEEKDAYS + ')\\b|\\bfortnightly\\b', w)) {
            return 'biweekly';
        }
        if (matches('\\bweekly\\b|\\bevery week\\b|\\bonce (a|per) week\\b|\\bevery ' + WEEKDAYS + '\\b', w)) {
            return 'weekly';
        }
        if (matches('\\bmonthly\\b|\\bevery month\\b|\\bonce (a|per) month\\b', w)) {
            return 'monthly';
        }
        if (matches('\\bannual(ly)?\\b|\\byearly\\b|\\bonce (a|per) year\\b', w)) {
            return 'annual';
        }
        return null;
    }

    // ------------------------------------------------------------------
    // Pay schedules

    private static Integer monthIndex(Date d) {
        return d.year() * 12 + d.month() - 1;
    }

    private static Date plainPayday(Integer y, Integer m, Integer day) {
        return Date.newInstance(y, m, Math.min(day, Date.daysInMonth(y, m)));
    }

    /** The plain payday, moved to the weekday before when it falls on a weekend. */
    private static Date shiftedPayday(Integer y, Integer m, Integer day) {
        Date plain = plainPayday(y, m, day);
        Integer w = weekday(plain);
        if (w == 6) {
            return plain.addDays(-1);
        }
        if (w == 0) {
            return plain.addDays(-2);
        }
        return plain;
    }

    /** 2 on the day, 1 moved before a weekend, 0 not at all. */
    private static Integer fit(Date d, Integer day) {
        Integer y = d.year();
        Integer m = d.month();
        for (Integer i = 0; i < 2; i++) {
            // A payday moved back a few days can land in the month before.
            Integer yy = i == 0 ? y : (m == 12 ? y + 1 : y);
            Integer mm = i == 0 ? m : (m == 12 ? 1 : m + 1);
            if (d == plainPayday(yy, mm, day)) {
                return 2;
            }
            if (d == shiftedPayday(yy, mm, day)) {
                return 1;
            }
        }
        return 0;
    }

    /** How well a date fits each payday of the month, 1 to 31. Position 0 is unused. */
    private static List<Integer> fits(Date d) {
        if (!fitsByDate.containsKey(d)) {
            List<Integer> byDay = new List<Integer>{ 0 };
            for (Integer day = 1; day <= 31; day++) {
                byDay.add(fit(d, day));
            }
            fitsByDate.put(d, byDay);
        }
        return fitsByDate.get(d);
    }

    /** The nominal paydays of a month that best explain the dates, or null if none do. */
    private static Schedule monthSchedule(List<Date> dates, String frequency) {
        List<List<Integer>> sets = new List<List<Integer>>();
        if (frequency == 'monthly') {
            for (Integer d = 1; d <= 31; d++) {
                sets.add(new List<Integer>{ d });
            }
        } else {
            for (Integer a = 1; a <= 31; a++) {
                for (Integer b = a + 13; b <= Math.min(31, a + 17); b++) {
                    sets.add(new List<Integer>{ a, b });
                }
            }
        }
        List<List<Integer>> dateFits = new List<List<Integer>>();
        for (Date d : dates) {
            dateFits.add(fits(d));
        }
        Schedule best = null;
        Integer bestScore = -1;
        for (List<Integer> candidate : sets) {
            Integer score = 0;
            Boolean shifts = false;
            Boolean ok = true;
            for (List<Integer> byDay : dateFits) {
                Integer f = 0;
                for (Integer day : candidate) {
                    f = Math.max(f, byDay[day]);
                }
                if (f == 0) {
                    ok = false;
                    break;
                }
                score += f;
                if (f == 1) {
                    shifts = true;
                }
            }
            if (ok && (best == null || score > bestScore)) {
                best = new Schedule();
                best.days = candidate;
                best.shifts = shifts;
                bestScore = score;
            }
        }
        return best;
    }

    /** When no schedule fits: the latest date's day, and for twice a month the day half a month away. */
    private static Schedule fallbackSchedule(List<Date> sorted, String frequency) {
        Integer day = sorted[sorted.size() - 1].day();
        Schedule s = new Schedule();
        s.shifts = false;
        if (frequency == 'monthly') {
            s.days = new List<Integer>{ day };
        } else {
            s.days = day <= 15 ? new List<Integer>{ day, Math.min(31, day + 15) } : new List<Integer>{ day - 15, day };
        }
        return s;
    }

    private static List<Integer> gaps(List<Date> sorted) {
        List<Integer> out = new List<Integer>();
        for (Integer i = 1; i < sorted.size(); i++) {
            out.add(sorted[i - 1].daysBetween(sorted[i]));
        }
        return out;
    }

    /** True when every pay date fits the frequency. Needs two dates to mean anything. */
    public static Boolean fitsFrequency(List<Date> dates, String frequency) {
        List<Date> sorted = uniqueSorted(dates);
        List<Integer> g = gaps(sorted);
        if (frequency == 'weekly' || frequency == 'biweekly') {
            Integer step = frequency == 'weekly' ? 7 : 14;
            for (Integer gap : g) {
                if (gap <= 0 || Math.mod(gap, step) != 0) {
                    return false;
                }
            }
            return true;
        }
        if (frequency == 'semimonthly') {
            return monthSchedule(sorted, 'semimonthly') != null;
        }
        if (frequency == 'monthly') {
            Set<Integer> indexes = new Set<Integer>();
            for (Date d : sorted) {
                indexes.add(monthIndex(d));
            }
            return indexes.size() == sorted.size() && monthSchedule(sorted, 'monthly') != null;
        }
        if (frequency == 'annual') {
            for (Integer gap : g) {
                if (gap < 365 || gap > 366) {
                    return false;
                }
            }
            return true;
        }
        return false;
    }

    private static Integer floorDiv(Integer a, Integer b) {
        Integer q = a / b;
        if (Math.mod(a, b) != 0 && a < 0) {
            q -= 1;
        }
        return q;
    }

    private static Integer ceilDiv(Integer a, Integer b) {
        return -floorDiv(-a, b);
    }

    /** Paydays the frequency and known pay dates imply between start and end, inclusive. */
    public static List<Date> expectedPaydays(List<Date> dates, String frequency, Date startDate, Date endDate) {
        List<Date> sorted = uniqueSorted(dates);
        List<Date> out = new List<Date>();
        if (sorted.isEmpty() || startDate == null || endDate == null || startDate > endDate || frequency == null) {
            return out;
        }
        if (frequency == 'weekly' || frequency == 'biweekly') {
            Integer step = frequency == 'weekly' ? 7 : 14;
            Date anchor = sorted[sorted.size() - 1];
            Integer firstStep = ceilDiv(anchor.daysBetween(startDate), step);
            Integer lastStep = floorDiv(anchor.daysBetween(endDate), step);
            for (Integer i = firstStep; i <= lastStep; i++) {
                out.add(anchor.addDays(i * step));
            }
            return out;
        }
        if (frequency == 'annual') {
            return out;
        }
        Schedule schedule = monthSchedule(sorted, frequency);
        if (schedule == null) {
            schedule = fallbackSchedule(sorted, frequency);
        }
        Set<Date> seen = new Set<Date>();
        for (Integer index = monthIndex(startDate) - 1; index <= monthIndex(endDate) + 1; index++) {
            Integer y = index / 12;
            Integer m = Math.mod(index, 12) + 1;
            for (Integer day : schedule.days) {
                Date d = schedule.shifts ? shiftedPayday(y, m, day) : plainPayday(y, m, day);
                if (d >= startDate && d <= endDate && !seen.contains(d)) {
                    seen.add(d);
                    out.add(d);
                }
            }
        }
        out.sort();
        return out;
    }

    /** The `n` paydays of the schedule ending at `latest`, oldest first. */
    public static List<Date> paydaysEndingAt(List<Date> dates, String frequency, Date latest, Integer n) {
        List<Date> out = new List<Date>();
        if (frequency == 'annual' || n <= 0 || latest == null) {
            return out;
        }
        Map<String, Integer> spans = new Map<String, Integer>{ 'weekly' => 7, 'biweekly' => 14, 'semimonthly' => 16, 'monthly' => 31 };
        Integer span = spans.get(frequency) * (n + 1);
        List<Date> withLatest = new List<Date>(dates);
        withLatest.add(latest);
        List<Date> allDays = expectedPaydays(withLatest, frequency, latest.addDays(-span), latest);
        for (Integer i = Math.max(0, allDays.size() - n); i < allDays.size(); i++) {
            out.add(allDays[i]);
        }
        return out;
    }

    /** How many stubs fall on consecutive paydays of the schedule, ending at the latest one. */
    public static Integer runByFrequency(List<Date> dates, String frequency) {
        List<Date> sorted = uniqueSorted(dates);
        if (sorted.isEmpty() || frequency == 'annual') {
            return Math.min(sorted.size(), 1);
        }
        Date latest = sorted[sorted.size() - 1];
        Set<Date> given = new Set<Date>(sorted);
        List<Date> walk = paydaysEndingAt(sorted, frequency, latest, sorted.size());
        Integer run = 0;
        for (Integer i = walk.size() - 1; i >= 0; i--) {
            if (!given.contains(walk[i])) {
                break;
            }
            run++;
        }
        return Math.max(run, 1);
    }

    /** When the frequency is unsettled: a gap over 1.5 times the shortest breaks the run. */
    public static Integer runEndingAtLatest(List<Date> dates) {
        List<Date> sorted = uniqueSorted(dates);
        if (sorted.size() < 2) {
            return sorted.size();
        }
        List<Integer> g = gaps(sorted);
        Integer shortest = g[0];
        for (Integer gap : g) {
            shortest = Math.min(shortest, gap);
        }
        Integer run = 1;
        for (Integer i = g.size() - 1; i >= 0 && g[i] * 2 <= shortest * 3; i--) {
            run++;
        }
        return run;
    }

    // ------------------------------------------------------------------
    // Employer names

    /** An employer name in one form: case, punctuation and company suffixes ignored. */
    public static String employerKey(String name) {
        if (!employerKeys.containsKey(name)) {
            employerKeys.put(name, readEmployerKey(name));
        }
        return employerKeys.get(name);
    }

    private static String readEmployerKey(String name) {
        if (String.isBlank(name)) {
            return null;
        }
        String plain = plainWords(name.replace('&', ' and '));
        if (String.isBlank(plain)) {
            return null;
        }
        List<String> words = plain.split(' ');
        while (words.size() > 1 && SUFFIXES.contains(words[words.size() - 1])) {
            words.remove(words.size() - 1);
        }
        String key = String.join(words, ' ');
        return String.isBlank(key) ? null : key;
    }

    public static Boolean sameEmployer(String a, String b) {
        String x = employerKey(a);
        return x != null && x.equals(employerKey(b));
    }

    private static Integer editDistance(String a, String b) {
        List<Integer> row = new List<Integer>();
        for (Integer j = 0; j <= b.length(); j++) {
            row.add(j);
        }
        for (Integer i = 1; i <= a.length(); i++) {
            List<Integer> nextRow = new List<Integer>{ i };
            for (Integer j = 1; j <= b.length(); j++) {
                Integer cost = a.substring(i - 1, i).equals(b.substring(j - 1, j)) ? 0 : 1;
                nextRow.add(Math.min(Math.min(row[j] + 1, nextRow[j - 1] + 1), row[j - 1] + cost));
            }
            row = nextRow;
        }
        return row[b.length()];
    }

    /** Different names that could be the same employer: the same first word, or a slip of a letter or two. */
    public static Boolean nearEmployer(String a, String b) {
        String x = employerKey(a);
        String y = employerKey(b);
        if (x == null || y == null || x.equals(y)) {
            return false;
        }
        return x.split(' ')[0].equals(y.split(' ')[0]) || editDistance(x, y) <= 2;
    }
}
