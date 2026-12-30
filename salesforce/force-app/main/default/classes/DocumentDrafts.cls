/**
 * Lays out what the actions say: what is needed, the drafted request, the
 * figures and the sources. The facts come from the checker and the rules, and
 * the request's words from DocumentWording. Nothing here sends anything.
 */
public with sharing class DocumentDrafts {
    public static final String NOT_SENT = 'Nothing was sent to the household.';
    private static final String LEAD_ONLY = 'Only Lead Reduction, which is reference only, still wants more papers. Threshold\'s own programs don\'t need this request.';
    private static final String ESTIMATE = 'Threshold\'s working estimate. Only Solar publishes this method.';
    /** Source lines are the same for every household, so each is worded once. */
    @TestVisible
    private static Map<String, String> sourceLines = new Map<String, String>();
    @TestVisible
    private static Map<String, String> sourceTexts = new Map<String, String>();

    /** "LIHEAP and Lead (reference only)". */
    public static String programNames(List<String> programs) {
        List<String> names = new List<String>();
        for (String p : programs) {
            names.add(DocumentPolicy.PROGRAM_SHORT.get(p) + (DocumentPolicy.REFERENCE_ONLY.contains(p) ? ' (reference only)' : ''));
        }
        return DocumentDates.listWords(names);
    }

    /** One numbered line per item, then a line per part with the programs that want it or the zero-income form each names. */
    public static String itemsText(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        Boolean leadOnly = !check.stillNeeded.isEmpty();
        Integer n = 1;
        for (DocumentModel.NeedItem item : check.stillNeeded) {
            lines.addAll(itemLines(item, n));
            leadOnly = leadOnly && DocumentPolicy.REFERENCE_ONLY.containsAll(item.programs);
            n++;
        }
        if (leadOnly) {
            lines.add(LEAD_ONLY);
        }
        return String.join(lines, '\n');
    }

    /** The numbered line for one item and a line for each of its parts. The visit brief shows the same lines. */
    public static List<String> itemLines(DocumentModel.NeedItem item, Integer n) {
        List<String> lines = new List<String>();
        lines.add(String.valueOf(n) + '. ' + item.text);
        for (Integer i = 0; i < item.parts.size(); i++) {
            DocumentModel.NeedPart part = item.parts[i];
            String program = part.programs[0];
            if (item.kind != 'income_or_zero' || i == 0) {
                lines.add('   - ' + part.text + ', for ' + programNames(part.programs));
            } else if (item.zeroIncomeForms.get(program) == null && DocumentPolicy.ZERO_INCOME_NOTE.containsKey(program)) {
                lines.add('   - If no, for ' + programNames(part.programs) + ': ' + DocumentPolicy.ZERO_INCOME_NOTE.get(program));
            } else {
                // The part already names its program and form.
                lines.add('   - ' + part.text);
            }
        }
        return lines;
    }

    /** The request as a caseworker would review it. A template, not a model's wording. */
    public static String draftText(DocumentModel.HouseholdCheck check) {
        return !DocumentWording.hasHouseholdRequest(check)
            ? ''
            : DocumentWording.requestText(check) + (check.replyBy == null ? '' : '\n\nReply by ' + DocumentDates.formatDate(check.replyBy) + '.') + '\n\nDraft for a caseworker to review. It has not been sent.';
    }

    /**
     * Key of the draft a caseworker reviewed: this packet, the review date, what
     * is needed and the words shown. Approving takes it back, so a changed
     * draft, or a draft for another household or another review date, can't be
     * approved by mistake. Blank when there is nothing to ask for.
     */
    public static String draftKey(Id packetId, DocumentModel.HouseholdCheck check) {
        if (!DocumentWording.hasHouseholdRequest(check)) {
            return '';
        }
        List<String> reviewed = new List<String>{ String.valueOf(packetId), DocumentDates.iso(check.reviewDate), DocumentChecker.requestSignature(check.stillNeeded), itemsText(check), draftText(check) };
        return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(JSON.serialize(reviewed))));
    }

    /**
     * What an approver types to approve one exact draft, such as
     * "approve HH-0058 3FA91C". The code is the start of the draft's key, so it
     * changes whenever the draft does. It is shown only at the end of
     * reviewText. Blank when there is nothing to ask for.
     */
    public static String approvalLine(String householdRef, String key) {
        return key == '' ? '' : 'approve ' + householdRef + ' ' + key.left(6).toUpperCase();
    }

    /** The whole draft with the approval line under it, in one piece, so the line comes with the text it approves. */
    public static String reviewText(DocumentModel.HouseholdCheck check, String key) {
        return reviewText(check, key, false);
    }

    public static String reviewText(DocumentModel.HouseholdCheck check, String key, Boolean alreadyApproved) {
        if (!DocumentWording.hasHouseholdRequest(check)) {
            return '';
        }
        return 'Draft request for ' + check.householdRef + '. ' + reviewDateText(check) + '\n\n' + draftText(check) + '\n\n' + (alreadyApproved ? 'This request was already approved.' : 'To approve exactly this draft, an approver types this line:\n' + approvalLine(check.householdRef, key));
    }

    /** True only when the person's own message is the approval line, character for character. equals() is used because == ignores case in Apex. */
    public static Boolean isApprovalLine(String personWords, String line) {
        return String.isNotBlank(line) && line.equals(personWords);
    }

    /** Plain summary of the four answers and the figures. */
    public static String summary(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        lines.add('Household ' + check.householdRef + ': ' + check.answerCodes() + ' (LIHEAP / Efficiency / Solar / Lead). Queue: ' + check.queue + '.');
        lines.add(check.replyBy == null ? 'no reply-by date set' : 'Reply by ' + DocumentDates.formatDate(check.replyBy) + '.');
        lines.add(programLines(check));
        lines.add(figures(check));
        if (check.approval == 'stale') {
            lines.add('A request was approved before, but what is needed has changed since, so that approval is out of date.');
        }
        lines.add('These answers are about the papers only. They are not eligibility decisions. Rules version ' + check.rulesVersion + '. ' + reviewDateText(check));
        return String.join(lines, '\n');
    }

    /** Which review date the answers were worked out for, and where it came from. */
    public static String reviewDateText(DocumentModel.HouseholdCheck check) {
        String day = 'Review date: ' + DocumentDates.formatDate(check.reviewDate);
        return check.reviewDateOnRecord
            ? day + ', from the household\'s record.'
            : day + ', which is today, because the household\'s record has no review date. The answers can change from day to day until one is saved.';
    }

    public static String programLines(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        for (DocumentModel.ProgramAnswer p : check.programs) {
            String name = DocumentPolicy.PROGRAM_SHORT.get(p.program);
            if (DocumentPolicy.REFERENCE_ONLY.contains(p.program)) {
                name += ' (reference only, not one of Threshold\'s six programs)';
            }
            lines.add('- ' + name + ': ' + DocumentService.answerWord(p.answer) + '. ' + p.reason);
        }
        return String.join(lines, '\n');
    }

    /** "Larkspur Linen Service, $1,840.00 x 26 pay periods = $47,840". */
    private static String partsText(List<DocumentModel.IncomePart> incomeParts) {
        List<String> parts = new List<String>();
        for (DocumentModel.IncomePart p : incomeParts) {
            parts.add(p.source + ', ' + p.text);
        }
        return String.join(parts, '; ');
    }

    public static String figures(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        lines.add(check.liheapWindowShown
            ? 'LIHEAP gross pay from ' + DocumentDates.formatDate(DocumentDates.firstDayWithin(DocumentPolicy.LIHEAP_WINDOW_DAYS, check.reviewDate)) + ' to ' + DocumentDates.formatDate(check.reviewDate) + ': ' + DocumentDates.formatCents(check.liheapWindowCents) + '.'
            : 'LIHEAP gross pay in the 30 days: not shown. ' + check.liheapWindowReason);
        lines.add(check.solarYearlyShown
            ? 'Solar yearly figure, the program\'s own method: ' + partsText(check.solarParts) + '. Total ' + DocumentDates.money(check.solarYearlyDollars) + '.'
            : 'Solar yearly figure: not shown. ' + check.solarYearlyReason);
        if (check.confirmAllowed) {
            lines.add('A caseworker could confirm income of ' + DocumentDates.money(check.confirmAnnual) + ' a year from these papers. Only a person confirms it.');
            lines.add('How it adds up: ' + partsText(check.confirmParts) + '. ' + ESTIMATE);
            lines.addAll(check.confirmNotes);
        } else {
            lines.add('Income can\'t be confirmed from these papers yet: ' + String.join(check.confirmReasons, ' '));
        }
        return String.join(lines, '\n');
    }

    /** The source, section, dates and quote behind each rule the answers and zero-income forms cite. */
    public static String sources(DocumentModel.HouseholdCheck check) {
        List<String> ids = new List<String>();
        for (DocumentModel.ProgramAnswer p : check.programs) {
            for (String ruleId : p.ruleIds) {
                if (!ids.contains(ruleId)) {
                    ids.add(ruleId);
                }
            }
        }
        for (DocumentModel.NeedItem item : check.stillNeeded) {
            for (String program : item.zeroIncomeForms.keySet()) {
                String ruleId = DocumentPolicy.ZERO_INCOME_RULE.get(program);
                if (ruleId != null && !ids.contains(ruleId)) {
                    ids.add(ruleId);
                }
            }
        }
        String key = String.join(ids, ',');
        if (!sourceTexts.containsKey(key)) {
            List<String> lines = new List<String>();
            Boolean noneConfirmed = true;
            for (String ruleId : ids) {
                DocumentRules.Rule r = DocumentRules.byId(ruleId);
                noneConfirmed = noneConfirmed && !r.confirmedByStaff;
                if (!sourceLines.containsKey(ruleId)) {
                    sourceLines.put(ruleId, '- ' + r.id + ', for ' + programNames(new List<String>{ r.program }) + ': ' + r.sourceLine() + ' ' + r.url);
                }
                lines.add(sourceLines.get(ruleId));
            }
            if (noneConfirmed) {
                lines.add('Nothing here has been confirmed by program staff.');
            }
            sourceTexts.put(key, String.join(lines, '\n'));
        }
        return sourceTexts.get(key);
    }
}
