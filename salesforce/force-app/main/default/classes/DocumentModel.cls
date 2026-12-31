/**
 * Plain data shapes for the document check, shared by the reader, the
 * checker and the three agent actions. No logic beyond small accessors.
 *
 * A paper is kept in layers so a reading is never edited: the reader's values
 * (DocumentReader), then a caseworker's actions on top (PersonAction).
 */
public with sharing class DocumentModel {
    public class Packet {
        public Id recordId;
        public String householdRef;
        public String recordAddress;
        public String requestStatus;
        public String approvedRequestKey;
        public String checkedRewrite;
        public String checkedLocks;
        public String checkedVersion;
        public String checkedKey;
        public String approvedTextKey;
        /** The date every age, window and year is counted from. The checker refuses a packet without one. */
        public Date reviewDate;
        public Date replyBy;
        /** False when the household's record has no review date, so today was used. */
        public Boolean reviewDateOnRecord = true;
        public List<Member> members = new List<Member>();
        public List<Paper> papers = new List<Paper>();
        public List<PersonAction> actions = new List<PersonAction>();
    }

    public class Member {
        public String key;
        public String name;
        public Member(String key, String name) {
            this.key = key;
            this.name = name;
        }
    }

    /** One value as read. Money is whole cents, dates are YYYY-MM-DD, a page is "1/2". */
    public class ReadValue {
        public String value;
        public String evidence;
        public Decimal confidence;
        public String issue;
        /** True when the paper has readings of this value that disagree. The value is then left empty. */
        public Boolean conflict = false;
    }

    public class Paper {
        public Id recordId;
        public String key;
        public String kind;
        public String memberKey;
        public String jobKey;
        public Map<String, ReadValue> fields = new Map<String, ReadValue>();
    }

    /**
     * A caseworker's action. kind is correct_value (paperKey, field, value),
     * confirm_frequency (memberKey, jobKey, value) or accept_name
     * (memberKey, value is the name on the paper, reason).
     */
    public class PersonAction {
        public String kind;
        public String paperKey;
        public String memberKey;
        public String jobKey;
        public String field;
        public String value;
        public String reason;
    }

    public class Difference {
        public String label;
        public String onPaper;
        public String onRecord;
    }

    public class PaperCheck {
        public String id;
        public String label;
        /** passed, failed, unconfirmed, incomplete, settled or not_checked. */
        public String state;
        public List<String> fields = new List<String>();
        public String detail;
        public List<Difference> differences = new List<Difference>();
    }

    public class PaperAnswer {
        /** usable, more_needed, not_usable, ask, supporting or not_used. */
        public String label;
        public String reason;
        public List<String> ruleIds = new List<String>();
        public String heldBy;
        /** True when the published rule itself leaves the question open, so another paper's shortfall must not hide it. */
        public Boolean ruleOpen = false;
    }

    public class ProgramAnswer {
        public String program;
        /** usable, more_needed, not_usable, ask or missing. */
        public String answer;
        /** Which of the six lines decided it. */
        public Integer line;
        public String reason;
        public List<String> ruleIds = new List<String>();
    }

    public class IncomePart {
        public String memberKey;
        public String source;
        public Long amount;
        public String frequency;
        public Integer periods;
        public Long annual;
        public String text;
    }

    /** Two things a part can ask for that are not one of the four kinds of paper. */
    public static final String FREQUENCY_LETTER = 'frequency_letter';
    public static final String ZERO_INCOME_FORM = 'zero_income_form';

    public class NeedPart {
        public String text;
        public List<String> programs = new List<String>();
        public List<Date> dates = new List<Date>();
        /**
         * What the part asks for: pay_stub, w2, employment_verification,
         * "benefit_letter:" and the benefit, frequency_letter or
         * zero_income_form. The request's wording never reads this. The visit
         * brief uses it to find the stored rule for each paper.
         */
        public List<String> papers = new List<String>();
    }

    /** One paper the household has given, described as the checker describes it. */
    public class PaperOnFile {
        public String key;
        /** "Larkspur Linen Service pay stub paid 11 Dec 2026". */
        public String description;
        public String memberKey;
        /** The paper's record, when it was read from one. */
        public Id recordId;
        /** pay_stub, w2, employment_verification or benefit_letter. */
        public String kind;
        /** Each value as the checker used it: corrections applied, and null when it could not be read or can't stand. */
        public Map<String, String> values = new Map<String, String>();
        /** The values a caseworker set on the record, in place of the reading. */
        public List<String> setByPerson = new List<String>();
    }

    public class NeedItem {
        public String id;
        /** pay_stubs, pay_frequency, social_security, benefit_letter, member_income or income_or_zero. */
        public String kind;
        public String text;
        public List<String> programs = new List<String>();
        public List<NeedPart> parts = new List<NeedPart>();
        public String memberKey;
        public String jobKey;
        /** The employer when its name is plain enough to show. */
        public String employer;
        /** The person the item is about, when no employer names it. */
        public String person;
        /** With no current stub: the stubs asked for once for every program, and how many of the first parts that covers. */
        public String stubsWanted;
        public String householdStubsWanted;
        public Integer stubParts = 0;
        /** For income_or_zero: each program's zero-income form, or null when none is published. */
        public Map<String, String> zeroIncomeForms = new Map<String, String>();
    }

    public class HouseholdCheck {
        public String householdRef;
        public String rulesVersion;
        public Date reviewDate;
        public Date replyBy;
        /** False when the household's record has no review date, so today was used. */
        public Boolean reviewDateOnRecord = true;
        public List<ProgramAnswer> programs = new List<ProgramAnswer>();
        /** Paper key, then program id, to the paper's label for that program. */
        public Map<String, Map<String, PaperAnswer>> paperAnswers = new Map<String, Map<String, PaperAnswer>>();
        public Map<String, List<PaperCheck>> paperChecks = new Map<String, List<PaperCheck>>();
        /** Every paper on file, in the order the checker worked through them. */
        public List<PaperOnFile> papers = new List<PaperOnFile>();
        /** Gross pay in LIHEAP's window, in cents. Never a yearly figure. */
        public Boolean liheapWindowShown = false;
        public Long liheapWindowCents;
        public String liheapWindowReason;
        /** Solar's own yearly figure, in whole dollars: the only published method. */
        public Boolean solarYearlyShown = false;
        public Long solarYearlyDollars;
        public String solarYearlyReason;
        public List<IncomePart> solarParts = new List<IncomePart>();
        /** Whether income could be confirmed from these papers. Confirming is not done here. */
        public Boolean confirmAllowed = false;
        public Long confirmAnnual;
        public List<IncomePart> confirmParts = new List<IncomePart>();
        public List<String> confirmReasons = new List<String>();
        public List<String> confirmNotes = new List<String>();
        public List<NeedItem> stillNeeded = new List<NeedItem>();
        /** True when the household has sent no papers at all. */
        public Boolean noPapers = false;
        /** none, current, or stale when what is needed has changed since the approval. */
        public String approval = 'none';
        public String queue;

        /**
         * The request status to show anyone. It is worked out from what is needed now, so a request
         * whose approval has lapsed is Out of date, even while the saved field still says Approved.
         */
        public String requestStatus() {
            return approval == 'current' ? 'Approved' : (approval == 'stale' ? 'Out of date' : 'Not approved');
        }

        public ProgramAnswer program(String programId) {
            for (ProgramAnswer p : programs) {
                if (p.program == programId) {
                    return p;
                }
            }
            return null;
        }

        /** Answers as the brief writes them: LIHEAP / DCSEU / Solar / Lead, for example U/U/U/M. */
        public String answerCodes() {
            Map<String, String> code = new Map<String, String>{
                'usable' => 'U',
                'more_needed' => 'M',
                'not_usable' => 'N',
                'ask' => 'A',
                'missing' => 'X'
            };
            List<String> out = new List<String>();
            for (ProgramAnswer p : programs) {
                out.add(code.get(p.answer));
            }
            return String.join(out, '/');
        }
    }
}
