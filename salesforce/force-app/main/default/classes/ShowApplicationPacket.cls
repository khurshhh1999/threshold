/**
 * Agent action: show the application packet already saved for a household
 * and program, as it stands now, without preparing it again. It shows the
 * status, every line with its source, any correction a reviewer typed, and
 * who reviewed it.
 *
 * It builds no lines and changes no value. The one thing it may save: when a
 * packet is marked Reviewed and the papers, the answer, the review date or a
 * correction have changed since, it sets the status to Out of date. That can
 * only ever end a review, never make one, so it needs no custom permission.
 * If the person can't save to the household, the packet is still shown as
 * Out of date. One result per input, in the same size and order.
 */
public with sharing class ShowApplicationPacket {
    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet.' required=true)
        public String packetId;
        @InvocableVariable(label='Program' description='The one program the packet is for: LIHEAP, DCSEU or Solar. Efficiency is read as DCSEU.' required=true)
        public String program;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when a saved packet was found. False means read errorMessage.')
        public Boolean ok = false;
        @InvocableVariable(label='Error message' description='Why no packet is shown.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0027.')
        public String householdRef;
        @InvocableVariable(label='Program' description='The program the packet is for, for example LIHEAP.')
        public String program;
        @InvocableVariable(label='Status' description='Prepared, Reviewed or Out of date.')
        public String status;
        @InvocableVariable(label='Packet text' description='The whole saved packet as plain lines, with corrections and who reviewed it. Show all of it, word for word.')
        public String packetText;
        @InvocableVariable(label='Needs a person' description='The lines left blank for a person, one per line. Blank when there are none.')
        public String needsAPerson;
        @InvocableVariable(label='Review line' description='The line a reviewer types, for the agent script to compare with what the person typed. Blank when the packet can\'t be reviewed as it is.')
        public String reviewLine = '';
        @InvocableVariable(label='Review key' description='Identifies this exact packet, corrections included. Reviewing takes it back.')
        public String reviewKey = '';
    }

    @InvocableMethod(
        label='Show Application Packet'
        description='Shows the application packet already saved for one household and one program: its status, its lines with their sources, corrections and who reviewed it. Prepares nothing, marks nothing reviewed and submits nothing.'
        category='Threshold Documents'
    )
    public static List<Output> show(List<Input> requests) {
        List<Output> results = new List<Output>();
        List<String> rawIds = new List<String>();
        for (Input r : requests) {
            rawIds.add(r == null ? null : r.packetId);
            results.add(new Output());
        }
        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader());
        Set<Id> found = new Set<Id>();
        for (DocumentService.Row row : rows) {
            if (row.error == null) {
                found.add(row.packetId);
            }
        }
        Map<String, ApplicationPackets.Saved> savedBySlot;
        try {
            savedBySlot = ApplicationPackets.load(found, false);
        } catch (QueryException e) {
            savedBySlot = null;
        }

        // Reviews that no longer match, at most one for each saved packet.
        Map<Id, Application_Packet__c> ended = new Map<Id, Application_Packet__c>();
        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            Output out = results[i];
            if (row.error != null) {
                out.errorMessage = row.error;
                continue;
            }
            if (savedBySlot == null) {
                out.errorMessage = DocumentService.NO_ACCESS;
                continue;
            }
            out.householdRef = row.result.householdRef;
            String program = ApplicationPackets.programId(requests[i].program);
            String refusal = ApplicationPackets.programRefusal(program);
            if (refusal != null) {
                out.errorMessage = refusal;
                continue;
            }
            out.program = ApplicationPackets.shortName(program);
            ApplicationPackets.Saved saved = savedBySlot.get(ApplicationPackets.slot(row.packetId, program));
            if (saved == null) {
                out.errorMessage = 'No ' + out.program + ' application packet has been prepared for ' + out.householdRef + '. Nothing was saved or submitted.';
                continue;
            }
            ApplicationPackets.Standing standing = ApplicationPackets.standing(row, program, saved);
            out.ok = true;
            out.status = ApplicationPackets.statusNow(standing);
            String opening = '';
            if (!standing.savedIsCurrent) {
                opening = 'Something has changed since this packet was prepared: the papers, the checker\'s answer, the review date or the rules. It is shown as it was saved. Prepare it again before anyone relies on it.\n\n';
            }
            out.packetText = opening + ApplicationPackets.savedText(out.householdRef, standing);
            out.needsAPerson = ApplicationPackets.needsAPersonText(saved.lines);
            if (standing.savedIsCurrent && out.status != ApplicationPackets.REVIEWED) {
                out.reviewKey = standing.reviewKey;
                out.reviewLine = ApplicationPackets.reviewLine(out.householdRef, program, standing.reviewKey);
            }
            if (saved.record.Status__c == ApplicationPackets.REVIEWED && out.status == ApplicationPackets.OUT_OF_DATE) {
                ended.put(saved.record.Id, new Application_Packet__c(Id = saved.record.Id, Status__c = ApplicationPackets.OUT_OF_DATE));
            }
        }
        if (!ended.isEmpty()) {
            // Sharing still applies. A person who can't save to the household still sees Out of date above.
            Database.update(ended.values(), false, AccessLevel.SYSTEM_MODE);
        }
        return results;
    }
}
