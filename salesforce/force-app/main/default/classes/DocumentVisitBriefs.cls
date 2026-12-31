/**
 * Lays out a visit brief: one page a worker takes to a visit with a
 * household. Every fact on it comes from the checker's result for the visit
 * date and from the stored rules. Nothing here decides anything, and nothing
 * is saved or sent.
 *
 * The brief has five parts: the date it was counted from, where the household
 * stands for each program, the papers on file, what is still to collect (with
 * who each paper comes from and what counts), and what to confirm in person.
 * It is laid out as plain lines so the chat model can show it whole.
 */
public with sharing class DocumentVisitBriefs {
    public static final String BAD_DATE = 'Give the visit date as YYYY-MM-DD, or leave it blank. No brief was prepared.';
    public static final String SOURCE_NOT_RECORDED = 'source not recorded';
    public static final String NOTHING_SAVED = 'Nothing was saved or sent.';

    /** Names for what a needed part asks for. A letter for a benefit not listed here is named by its benefit. */
    private static final Map<String, String> PAPER_NAMES = new Map<String, String>{
        'pay_stub' => 'Pay stubs',
        'w2' => 'W-2',
        'employment_verification' => 'Employment Verification Form',
        'benefit_letter:SOCIAL_SECURITY' => 'Social Security letter',
        'benefit_letter:' => 'Benefit letter',
        'frequency_letter' => 'Letter saying how often they are paid',
        'zero_income_form' => 'Zero-income form'
    };

    /** Why a visit date before today is refused. */
    public static String pastDate(Date visitDate, Date today) {
        return 'The visit date ' + DocumentDates.formatDate(visitDate) + ' is before today, ' + DocumentDates.formatDate(today) + '. Give today or a later date. No brief was prepared.';
    }

    /**
     * The whole brief as plain lines.
     * packet is the household as its record has it. check is the checker's
     * result for the visit date. dateAsked is true when the person gave the
     * visit date, and false when the packet's own date was used.
     */
    public static String brief(DocumentModel.Packet packet, DocumentModel.HouseholdCheck check, Boolean dateAsked, Date today) {
        List<String> lines = new List<String>();
        lines.add('Visit brief for ' + check.householdRef + '.');
        lines.add(dateLine(packet, check, dateAsked, today));
        lines.add('Rules version ' + check.rulesVersion + '. ' + NOTHING_SAVED);
        lines.add('');
        lines.add('Where the household stands');
        lines.add('These answers are about the papers only. They are not eligibility decisions.');
        lines.add(DocumentDrafts.programLines(check));
        lines.add('');
        lines.addAll(papersOnFile(packet, check));
        lines.add('');
        lines.addAll(toCollect(check));
        lines.add('');
        lines.addAll(confirmInPerson(packet, check));
        return String.join(lines, '\n');
    }

    /** Which date everything was counted from, and why that one. */
    @TestVisible
    private static String dateLine(DocumentModel.Packet packet, DocumentModel.HouseholdCheck check, Boolean dateAsked, Date today) {
        String day = 'Visit date: ' + DocumentDates.formatDate(check.reviewDate);
        String counted = ' Every age, window and year in this brief is counted from that date.';
        if (dateAsked) {
            String asked = day + ', as asked.' + counted;
            if (packet.reviewDateOnRecord && packet.reviewDate != check.reviewDate) {
                asked += ' The household\'s review date on record is ' + DocumentDates.formatDate(packet.reviewDate) + ', so the check and any request made for that date can differ from this brief.';
            }
            return asked;
        }
        if (!packet.reviewDateOnRecord) {
            return day + ', which is today, because no visit date was given and the household\'s record has no review date.' + counted;
        }
        String fromRecord = day + ', the household\'s review date, because no visit date was given.' + counted;
        if (check.reviewDate < today) {
            fromRecord += ' That date is before today, ' + DocumentDates.formatDate(today) + '. Ask again with the visit date to count from the day of the visit.';
        }
        return fromRecord;
    }

    /** "Larkspur Linen Service pay stub paid 11 Dec 2026", with the person it is filed under when there are two. */
    private static String paperName(DocumentModel.Packet packet, DocumentModel.PaperOnFile paper) {
        if (packet.members.size() < 2) {
            return paper.description;
        }
        for (DocumentModel.Member m : packet.members) {
            if (m.key == paper.memberKey) {
                return paper.description + ', filed under ' + m.name;
            }
        }
        return paper.description;
    }

    /** Two lists: papers that count for a program on the visit date, and papers that do not, with the checker's reason. */
    private static List<String> papersOnFile(DocumentModel.Packet packet, DocumentModel.HouseholdCheck check) {
        List<String> counted = new List<String>();
        List<String> notCounted = new List<String>();
        for (DocumentModel.PaperOnFile paper : check.papers) {
            Map<String, DocumentModel.PaperAnswer> answers = check.paperAnswers.get(paper.key);
            List<String> usable = new List<String>();
            List<String> supporting = new List<String>();
            // Programs that gave the same answer for the same reason share one line.
            List<String> otherKeys = new List<String>();
            Map<String, List<String>> otherPrograms = new Map<String, List<String>>();
            for (String program : DocumentPolicy.PROGRAM_IDS) {
                DocumentModel.PaperAnswer a = answers.get(program);
                if (a == null || a.label == 'not_used') {
                    continue;
                }
                if (a.label == 'usable') {
                    usable.add(program);
                } else if (a.label == 'supporting') {
                    supporting.add(program);
                } else {
                    String key = DocumentService.answerWord(a.label) + '. ' + a.reason;
                    if (!otherPrograms.containsKey(key)) {
                        otherPrograms.put(key, new List<String>());
                        otherKeys.add(key);
                    }
                    otherPrograms.get(key).add(program);
                }
            }
            String name = paperName(packet, paper);
            List<String> good = new List<String>();
            if (!usable.isEmpty()) {
                good.add('Usable for ' + DocumentDrafts.programNames(usable) + '.');
            }
            if (!supporting.isEmpty()) {
                good.add('Supporting paper for ' + DocumentDrafts.programNames(supporting) + '.');
            }
            if (!good.isEmpty()) {
                counted.add('- ' + name + ': ' + String.join(good, ' '));
            }
            if (!otherKeys.isEmpty()) {
                notCounted.add('- ' + name);
                for (String key : otherKeys) {
                    notCounted.add('   - ' + DocumentDrafts.programNames(otherPrograms.get(key)) + ': ' + key);
                }
            } else if (good.isEmpty()) {
                notCounted.add('- ' + name + ': no program here uses this kind of paper.');
            }
        }

        List<String> lines = new List<String>();
        lines.add('Papers on file that count on the visit date');
        if (check.noPapers) {
            lines.add('No papers are on file.');
            return lines;
        }
        if (counted.isEmpty()) {
            lines.add('No paper on file is usable for any program on the visit date.');
        }
        lines.addAll(counted);
        if (!notCounted.isEmpty()) {
            lines.add('');
            lines.add('Papers on file that are not enough or not usable on the visit date');
            lines.addAll(notCounted);
        }
        return lines;
    }

    /** The stored rule for what a part asks for, in one program. Null when no rule covers it. */
    private static DocumentRules.Rule ruleFor(String asked, String program) {
        if (asked == DocumentModel.FREQUENCY_LETTER) {
            return null;
        }
        if (asked == DocumentModel.ZERO_INCOME_FORM) {
            String ruleId = DocumentPolicy.ZERO_INCOME_RULE.get(program);
            return ruleId == null ? null : DocumentRules.byId(ruleId);
        }
        String kind = asked.substringBefore(':');
        String benefit = asked.contains(':') ? asked.substringAfter(':') : null;
        if (kind == 'benefit_letter' && String.isBlank(benefit)) {
            return null;
        }
        try {
            return DocumentRules.paperRule(program, kind, benefit);
        } catch (DocumentRules.RuleException e) {
            return null;
        }
    }

    private static String askedName(String asked) {
        if (PAPER_NAMES.containsKey(asked)) {
            return PAPER_NAMES.get(asked);
        }
        // "benefit_letter:SNAP" reads "SNAP letter".
        return asked.substringAfter(':') + ' letter';
    }

    /** Who a paper comes from, from the stored rules of the programs that want it. Never guessed. */
    @TestVisible
    private static String comesFrom(String asked, List<String> programs) {
        List<String> keys = new List<String>();
        if (asked == DocumentModel.FREQUENCY_LETTER) {
            keys.add(DocumentPolicy.FREQUENCY_LETTER_FROM);
        }
        for (String program : programs) {
            DocumentRules.Rule rule = ruleFor(asked, program);
            String key = rule == null ? null : rule.comesFrom;
            // One rule can cover letters from several agencies. The stored list says which agency pays the benefit this letter is for.
            String benefit = asked.substringAfter(':');
            if (key == DocumentPolicy.BENEFIT_AGENCY && DocumentPolicy.BENEFIT_LETTER_SOURCES.containsKey(benefit)) {
                key = DocumentPolicy.BENEFIT_LETTER_SOURCES.get(benefit);
            }
            if (key != null && !keys.contains(key)) {
                keys.add(key);
            }
        }
        List<String> words = new List<String>();
        for (String key : keys) {
            if (DocumentPolicy.PAPER_SOURCES.containsKey(key)) {
                words.add(DocumentPolicy.PAPER_SOURCES.get(key));
            }
        }
        return words.isEmpty() ? SOURCE_NOT_RECORDED : DocumentDates.listWords(words);
    }

    /**
     * Each thing still needed, as the checker lists it, with who each paper
     * comes from. Then what counts for each paper, once, in the stored rule's
     * own words. The windows and dates are in the checker's lines above them.
     */
    private static List<String> toCollect(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        lines.add('Papers and proofs to collect');
        if (check.stillNeeded.isEmpty()) {
            lines.add('Nothing to collect from the household.');
            return lines;
        }
        List<String> rules = new List<String>();
        Integer n = 1;
        for (DocumentModel.NeedItem item : check.stillNeeded) {
            lines.addAll(DocumentDrafts.itemLines(item, n));
            n++;

            // What the item's parts ask for, and which programs want each.
            List<String> askedOrder = new List<String>();
            Map<String, List<String>> wantedBy = new Map<String, List<String>>();
            for (DocumentModel.NeedPart part : item.parts) {
                for (String asked : part.papers) {
                    if (!wantedBy.containsKey(asked)) {
                        wantedBy.put(asked, new List<String>());
                        askedOrder.add(asked);
                    }
                    for (String program : part.programs) {
                        if (!wantedBy.get(asked).contains(program)) {
                            wantedBy.get(asked).add(program);
                        }
                    }
                }
            }
            if (askedOrder.isEmpty()) {
                continue;
            }
            lines.add('   Who it comes from, as stored with the rules:');
            for (String asked : askedOrder) {
                lines.add('   - ' + askedName(asked) + ': ' + comesFrom(asked, wantedBy.get(asked)) + '.');
            }
            for (String asked : askedOrder) {
                // Program order, so Lead comes last.
                for (String program : DocumentPolicy.PROGRAM_IDS) {
                    if (!wantedBy.get(asked).contains(program)) {
                        continue;
                    }
                    DocumentRules.Rule rule = ruleFor(asked, program);
                    if (rule == null) {
                        continue;
                    }
                    String line = '- ' + askedName(asked) + ', for ' + DocumentDrafts.programNames(new List<String>{ program }) + ': ' + rule.reason;
                    // Two items that ask for the same paper share one line.
                    if (!rules.contains(line)) {
                        rules.add(line);
                    }
                }
            }
        }
        if (!rules.isEmpty()) {
            lines.add('');
            lines.add('What counts, in each stored rule\'s own words');
            lines.addAll(rules);
        }
        return lines;
    }

    /**
     * What the checker could not settle from the papers: a check that found a
     * disagreement or an unsure reading, and any program whose answer is Ask a
     * person. Both come from the checker as they are.
     */
    private static List<String> confirmInPerson(DocumentModel.Packet packet, DocumentModel.HouseholdCheck check) {
        // Papers held for the same reason share one line.
        List<String> reasons = new List<String>();
        Map<String, List<String>> papersHeld = new Map<String, List<String>>();
        for (DocumentModel.PaperOnFile paper : check.papers) {
            for (DocumentModel.PaperCheck c : check.paperChecks.get(paper.key)) {
                if (!DocumentChecker.blocking(c)) {
                    continue;
                }
                String reason = c.detail != null ? c.detail : c.label + ' could not be settled.';
                for (DocumentModel.Difference d : c.differences) {
                    if (d.label == 'Name') {
                        reason += ' On the paper: ' + d.onPaper + '. On the record: ' + d.onRecord + '.';
                    } else {
                        // Addresses stay on the record. The worker is told to look.
                        reason += ' The ' + d.label.toLowerCase() + ' on the paper also differs from the record.';
                    }
                }
                if (!papersHeld.containsKey(reason)) {
                    papersHeld.put(reason, new List<String>());
                    reasons.add(reason);
                }
                papersHeld.get(reason).add(paperName(packet, paper));
            }
        }
        List<String> found = new List<String>();
        for (String reason : reasons) {
            found.add('- ' + String.join(papersHeld.get(reason), '; ') + ': ' + reason);
        }
        for (DocumentModel.ProgramAnswer p : check.programs) {
            if (p.answer == 'ask') {
                found.add('- ' + DocumentDrafts.programNames(new List<String>{ p.program }) + ' answer is Ask a person: ' + p.reason);
            }
        }
        List<String> lines = new List<String>();
        lines.add('Confirm in person');
        if (found.isEmpty()) {
            lines.add('The checker found nothing to confirm in person.');
            return lines;
        }
        lines.add('The checker could not settle these from the papers. A person decides each one.');
        lines.addAll(found);
        return lines;
    }
}
