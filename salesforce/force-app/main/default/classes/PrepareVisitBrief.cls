/**
 * Agent action: prepare a visit brief for a household. Read only: it saves
 * nothing and sends nothing. The checker is run with the visit date as its
 * date, so every window, age and year is counted from the day of the visit.
 * One result per input, in the same size and order.
 */
public with sharing class PrepareVisitBrief {
    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet the visit is for.' required=true)
        public String packetId;
        @InvocableVariable(label='Visit date' description='The day of the visit as YYYY-MM-DD, only when the person gave one. Blank uses the household\'s review date. Never invent a date.')
        public String visitDate;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when the brief was prepared. False means read errorMessage.')
        public Boolean ok = false;
        @InvocableVariable(label='Error message' description='Why no brief was prepared.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0058.')
        public String householdRef;
        @InvocableVariable(label='Visit date used' description='The date everything in the brief was counted from.')
        public String visitDateUsed;
        @InvocableVariable(label='Brief' description='The whole visit brief as plain lines: the date used, each program\'s answer, the papers on file, what to collect with who it comes from and what counts, and what to confirm in person. Show all of it, word for word.')
        public String brief;
    }

    @InvocableMethod(
        label='Prepare Visit Brief'
        description='Prepares one page for a visit with a household, counted from the visit date: each program\'s answer on the papers, the papers on file, what to collect and who it comes from, and what to confirm in person. Saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> prepare(List<Input> requests) {
        // One query, before any loop. A visit can't be in the past where the organisation is.
        Date today = DocumentPackets.todayInOrg();

        List<Output> results = new List<Output>();
        List<String> rawIds = new List<String>();
        List<Date> visitDates = new List<Date>();
        for (Input request : requests) {
            Output out = new Output();
            String typed = request == null ? null : request.visitDate;
            // Null when the text is blank, or is not a real calendar date.
            Date visitDate = String.isBlank(typed) ? null : DocumentDates.parseIso(typed.trim());
            if (String.isNotBlank(typed) && visitDate == null) {
                out.errorMessage = DocumentVisitBriefs.BAD_DATE;
            } else if (visitDate != null && visitDate < today) {
                out.errorMessage = DocumentVisitBriefs.pastDate(visitDate, today);
            }
            // A refused row still takes its place, with no Id, so the rows stay in step.
            rawIds.add(out.errorMessage != null || request == null ? null : request.packetId);
            visitDates.add(visitDate);
            results.add(out);
        }

        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader(), false, visitDates);
        for (Integer i = 0; i < rows.size(); i++) {
            Output out = results[i];
            if (out.errorMessage != null) {
                continue;
            }
            if (rows[i].error != null) {
                out.errorMessage = rows[i].error;
                continue;
            }
            DocumentModel.HouseholdCheck check = rows[i].result;
            out.ok = true;
            out.householdRef = check.householdRef;
            out.visitDateUsed = DocumentDates.formatDate(check.reviewDate);
            out.brief = DocumentVisitBriefs.brief(rows[i].packet, check, visitDates[i] != null, today);
        }
        return results;
    }
}
