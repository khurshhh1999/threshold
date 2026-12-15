/**
 * Words the request for papers from a template. The items come from the
 * checker; this class only lays them out. Nothing here sends anything.
 */
public with sharing class DocumentDrafts {
    public static final String NOT_SENT = 'Nothing was sent to the household.';

    /** One line per item, with the programs that want it. */
    public static String itemsText(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        Integer n = 1;
        for (DocumentModel.NeedItem item : check.stillNeeded) {
            lines.add(String.valueOf(n) + '. ' + item.text);
            n++;
        }
        return String.join(lines, '\n');
    }

    /** The request as a caseworker would review it. A template, not a model's wording. */
    public static String draftText(DocumentModel.HouseholdCheck check) {
        if (check.stillNeeded.isEmpty()) {
            return '';
        }
        List<String> lines = new List<String>{
            'Hello,',
            '',
            'We are checking the papers for your household (' + check.householdRef + '). To finish, please send us:',
            '',
            itemsText(check),
            '',
            'If anything here is unclear, reply to this message or call your caseworker.',
            '',
            'Draft for a caseworker to review. It has not been sent.'
        };
        return String.join(lines, '\n');
    }

    /** Fingerprint of what is needed, the same one the checker compares, so approving the same request twice changes nothing. */
    public static String requestKey(DocumentModel.HouseholdCheck check) {
        return DocumentChecker.requestSignature(check.stillNeeded);
    }

    /** Plain summary of the four answers, the figures and where each rule comes from. */
    public static String summary(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        lines.add('Household ' + check.householdRef + ': ' + check.answerCodes() + ' (LIHEAP / Efficiency / Solar / Lead). Queue: ' + check.queue + '.');
        lines.add(programLines(check));
        lines.add(figures(check));
        if (check.approval == 'stale') {
            lines.add('A request was approved before, but what is needed has changed since, so that approval is out of date.');
        }
        lines.add('These answers are about the papers only. They are not eligibility decisions. Rules version ' + check.rulesVersion + ', review date ' + DocumentDates.formatDate(check.reviewDate) + '.');
        return String.join(lines, '\n');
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

    public static String figures(DocumentModel.HouseholdCheck check) {
        List<String> lines = new List<String>();
        lines.add(check.liheapWindowShown
            ? 'LIHEAP gross pay from ' + DocumentDates.formatDate(DocumentDates.firstDayWithin(DocumentPolicy.LIHEAP_WINDOW_DAYS)) + ' to ' + DocumentDates.formatDate(check.reviewDate) + ': ' + DocumentDates.formatCents(check.liheapWindowCents) + '.'
            : 'LIHEAP gross pay in the 30 days: not shown. ' + check.liheapWindowReason);
        if (check.solarYearlyShown) {
            List<String> parts = new List<String>();
            for (DocumentModel.IncomePart p : check.solarParts) {
                parts.add(p.text);
            }
            lines.add('Solar yearly figure, the program\'s own method: ' + String.join(parts, '; ') + '. Total ' + DocumentDates.money(check.solarYearlyDollars) + '.');
        } else {
            lines.add('Solar yearly figure: not shown. ' + check.solarYearlyReason);
        }
        if (check.confirmAllowed) {
            lines.add('A caseworker could confirm income of ' + DocumentDates.money(check.confirmAnnual) + ' a year from these papers. That is Threshold\'s working estimate, and only a person confirms it.');
        } else {
            lines.add('Income can\'t be confirmed from these papers yet: ' + String.join(check.confirmReasons, ' '));
        }
        return String.join(lines, '\n');
    }

    /** The source and date behind each rule the answers cite. */
    public static String sources(DocumentModel.HouseholdCheck check) {
        List<String> ids = new List<String>();
        for (DocumentModel.ProgramAnswer p : check.programs) {
            for (String ruleId : p.ruleIds) {
                if (!ids.contains(ruleId)) {
                    ids.add(ruleId);
                }
            }
        }
        List<String> lines = new List<String>();
        for (String ruleId : ids) {
            DocumentRules.Rule r = DocumentRules.byId(ruleId);
            lines.add('- ' + r.id + ': ' + r.sourceLine() + '. ' + r.url);
        }
        return String.join(lines, '\n');
    }
}
