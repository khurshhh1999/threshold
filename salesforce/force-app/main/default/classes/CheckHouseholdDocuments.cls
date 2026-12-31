/**
 * Agent action: check a household's papers. Read only: it saves nothing.
 * Takes packet Ids and returns one result per Id, in the same size and order.
 * The answers are about papers, never about eligibility.
 */
public with sharing class CheckHouseholdDocuments {
    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet to check.' required=true)
        public String packetId;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when the check ran. False means read errorMessage.')
        public Boolean ok;
        @InvocableVariable(label='Error message' description='Why the check could not run for this Id.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0027.')
        public String householdRef;
        @InvocableVariable(label='Answer codes' description='LIHEAP / DCSEU / Solar / Lead, each U Usable, M More needed, N Not usable, A Ask a person or X Missing.')
        public String answerCodes;
        @InvocableVariable(label='Program answers' description='One line per program: the answer and a plain reason.')
        public String programAnswers;
        @InvocableVariable(label='Figures' description='LIHEAP gross pay in the 30 days, Solar yearly figure, and whether income could be confirmed, with how the estimate adds up and what it leaves out.')
        public String figures;
        @InvocableVariable(label='Queue status' description='Needs a person, Ready to confirm, Request needed or Done.')
        public String queueStatus;
        @InvocableVariable(label='Request status' description='Approved, Not approved, or Out of date when what is needed has changed since the approval. Worked out now, not read from the saved field.')
        public String requestStatus;
        @InvocableVariable(label='Still needed' description='What the household still needs to send: one numbered line per item, then a line per part with the programs that want it or the zero-income form each names.')
        public String stillNeeded;
        @InvocableVariable(label='Summary' description='Everything above in plain words.')
        public String summary;
        @InvocableVariable(label='Sources' description='For each rule cited and each zero-income form asked for: the published source, section, dates, a quote where there is one, and whether program staff have confirmed it.')
        public String sources;
        @InvocableVariable(label='Rules version' description='Version of the document rules used.')
        public String rulesVersion;
    }

    @InvocableMethod(
        label='Check Household Documents'
        description='Checks the papers in a household packet against each program\'s published document rules. Returns answers about the papers only. Saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> check(List<Input> requests) {
        List<String> rawIds = new List<String>();
        for (Input r : requests) {
            rawIds.add(r == null ? null : r.packetId);
        }
        List<Output> results = new List<Output>();
        for (DocumentService.Row row : DocumentService.checkRows(rawIds, new SampleDocumentReader())) {
            Output out = new Output();
            if (row.error != null) {
                out.ok = false;
                out.errorMessage = row.error;
                results.add(out);
                continue;
            }
            DocumentModel.HouseholdCheck c = row.result;
            out.ok = true;
            out.householdRef = c.householdRef;
            out.answerCodes = c.answerCodes();
            out.programAnswers = DocumentDrafts.programLines(c);
            out.figures = DocumentDrafts.figures(c);
            out.queueStatus = c.queue;
            out.requestStatus = c.requestStatus();
            out.stillNeeded = c.stillNeeded.isEmpty() ? 'Nothing to ask the household for.' : DocumentDrafts.itemsText(c);
            out.summary = DocumentDrafts.summary(c);
            out.sources = DocumentDrafts.sources(c);
            out.rulesVersion = c.rulesVersion;
            results.add(out);
        }
        return results;
    }
}
