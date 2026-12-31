/**
 * Agent action: mark an application packet reviewed.
 *
 * Checks the Review_Application_Packets custom permission, holds the records,
 * works the packet's key out again from the saved lines and their
 * corrections, and compares it and the review line with what came in, exactly
 * and with capitals counted. Only then does it save the status, who reviewed
 * and when, and one log entry. A changed paper, answer, review date or
 * correction makes an old line useless. Marking the same packet reviewed
 * again changes nothing. It submits nothing.
 * One result per input, in the same size and order.
 */
public with sharing class ReviewApplicationPacket {
    public static final String PERMISSION = 'Review_Application_Packets';
    public static final String LOG_ACTION = 'Application packet reviewed';
    public static final String NO_PERMISSION = 'You don\'t have permission to mark application packets reviewed. Nothing was saved or submitted.';
    public static final String NO_PACKET = 'No application packet has been prepared for this household and program, so there is nothing to mark reviewed. Nothing was saved or submitted.';
    public static final String NOT_SHOWN = 'No packet was given to mark reviewed. Nothing was saved or submitted. Look at the packet first.';
    public static final String CHANGED_SINCE = 'The packet has changed since it was shown, or that line is for another household or program. Nothing was marked reviewed or submitted. Look at the packet again first.';
    public static final String NOT_THE_LINE = 'Nothing was marked reviewed, saved or submitted. Read the packet, then type the review line printed at the end of it, on its own.';
    public static final String NO_EDIT = 'You can see this household but can\'t change it, so the review was not saved. Nothing was submitted.';
    public static final String NOT_SAVED = 'The review could not be saved, so nothing was kept. Nothing was submitted.';
    public static final String DONE = 'Packet marked reviewed and saved with a log entry. Nothing was submitted. A person submits it themselves.';

    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet.' required=true)
        public String packetId;
        @InvocableVariable(label='Program' description='The program the packet is for: LIHEAP, DCSEU or Solar. Efficiency is read as DCSEU.' required=true)
        public String program;
        @InvocableVariable(label='Review key' description='The reviewKey returned with the packet the person looked at. Without it, or when the packet has changed since, nothing is marked reviewed.')
        public String reviewKey;
        @InvocableVariable(label='What the person typed' description='The person\'s own last message, passed by the agent script and never written by the model. It must be the review line printed under the packet, such as reviewed HH-0027 LIHEAP 3FA91C.')
        public String personWords;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when the packet is marked reviewed, now or before. False means read errorMessage.')
        public Boolean ok = false;
        @InvocableVariable(label='Error message' description='Why the packet was not marked reviewed.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0027.')
        public String householdRef;
        @InvocableVariable(label='Changed' description='True only when this call saved the review.')
        public Boolean changed = false;
        @InvocableVariable(label='Status' description='The packet\'s status after this call.')
        public String status;
        @InvocableVariable(label='Message' description='What happened, in plain words. Always says nothing was submitted.')
        public String message;
    }

    @InvocableMethod(
        label='Review Application Packet'
        description='Marks the application packet a person has just read as reviewed. Refused if the packet has changed since it was shown. Saves the status, who reviewed and a log entry. Submits nothing. Needs the Review application packets permission.'
        category='Threshold Documents'
    )
    public static List<Output> review(List<Input> requests) {
        List<Output> results = new List<Output>();
        List<String> rawIds = new List<String>();
        for (Input r : requests) {
            rawIds.add(r == null ? null : r.packetId);
            results.add(new Output());
        }
        if (!FeatureManagement.checkPermission(PERMISSION)) {
            for (Output out : results) {
                out.errorMessage = NO_PERMISSION;
            }
            return results;
        }

        // Holds the households, then their packets, so two reviews at once can't both save.
        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader(), true);
        Set<Id> found = new Set<Id>();
        for (DocumentService.Row row : rows) {
            if (row.error == null) {
                found.add(row.packetId);
            }
        }
        Map<String, ApplicationPackets.Saved> savedBySlot = ApplicationPackets.load(found, true);

        // The reviews to save, at most one for each saved packet.
        Map<String, Review> reviews = new Map<String, Review>();
        // Reviews found to be out of date along the way.
        Map<Id, Application_Packet__c> ended = new Map<Id, Application_Packet__c>();
        List<Integer> repeats = new List<Integer>();
        List<String> repeatSlots = new List<String>();

        for (Integer i = 0; i < rows.size(); i++) {
            DocumentService.Row row = rows[i];
            Output out = results[i];
            if (row.error != null) {
                out.errorMessage = row.error;
                continue;
            }
            out.householdRef = row.result.householdRef;
            String program = ApplicationPackets.programId(requests[i].program);
            String refusal = ApplicationPackets.programRefusal(program);
            if (refusal != null) {
                out.errorMessage = refusal;
                continue;
            }
            String slot = ApplicationPackets.slot(row.packetId, program);
            ApplicationPackets.Saved saved = savedBySlot.get(slot);
            if (saved == null) {
                out.errorMessage = NO_PACKET;
                continue;
            }
            // Worked out again from the records, never from what the agent says.
            ApplicationPackets.Standing standing = ApplicationPackets.standing(row, program, saved);
            out.status = ApplicationPackets.statusNow(standing);
            if (saved.record.Status__c == ApplicationPackets.REVIEWED && !standing.reviewStands) {
                ended.put(saved.record.Id, new Application_Packet__c(Id = saved.record.Id, Status__c = ApplicationPackets.OUT_OF_DATE));
            }
            if (String.isBlank(requests[i].reviewKey)) {
                out.errorMessage = NOT_SHOWN;
                continue;
            }
            if (!standing.savedIsCurrent || !requests[i].reviewKey.equals(standing.reviewKey)) {
                out.errorMessage = CHANGED_SINCE;
                continue;
            }
            if (standing.reviewStands) {
                out.ok = true;
                out.message = 'This packet was already marked reviewed. Nothing changed. ' + ApplicationPackets.NOT_SUBMITTED;
                continue;
            }
            if (!ApplicationPackets.isReviewLine(requests[i].personWords, ApplicationPackets.reviewLine(out.householdRef, program, standing.reviewKey))) {
                out.errorMessage = NOT_THE_LINE;
                continue;
            }
            if (reviews.containsKey(slot)) {
                // Filled in after saving, from the first row that reviews this packet.
                repeats.add(i);
                repeatSlots.add(slot);
                continue;
            }
            reviews.put(slot, new Review(row, standing, out));
        }

        save(reviews.values(), ended);

        // A packet reviewed twice in one call: the first decides, the rest change nothing.
        for (Integer j = 0; j < repeats.size(); j++) {
            Output earlier = reviews.get(repeatSlots[j]).result;
            Output out = results[repeats[j]];
            out.ok = earlier.ok;
            out.status = earlier.status;
            out.errorMessage = earlier.errorMessage;
            out.message = earlier.ok ? 'Already handled earlier in this request. Nothing changed. ' + ApplicationPackets.NOT_SUBMITTED : null;
        }
        return results;
    }

    /** Everything needed to save one review and to report on it. */
    private class Review {
        public DocumentService.Row row;
        public ApplicationPackets.Standing standing;
        /** The result to fill in, already in its place in the returned list. */
        public Output result;

        public Review(DocumentService.Row row, ApplicationPackets.Standing standing, Output result) {
            this.row = row;
            this.standing = standing;
            this.result = result;
        }

        public Application_Packet__c packetUpdate() {
            return new Application_Packet__c(
                Id = standing.saved.record.Id,
                Status__c = ApplicationPackets.REVIEWED,
                Reviewed_Key__c = standing.reviewKey,
                Reviewed_By__c = UserInfo.getUserId(),
                Reviewed_At__c = System.now()
            );
        }

        public Document_Check__c logEntry() {
            String words = ApplicationPackets.packetText(
                row.result.householdRef,
                standing.program,
                standing.saved.record.Review_Date__c,
                standing.saved.record.Rules_Version__c,
                ApplicationPackets.PREPARED,
                null,
                null,
                standing.saved.lines,
                ApplicationPackets.reviewLine(row.result.householdRef, standing.program, standing.reviewKey)
            );
            return ApplicationPackets.logEntry(row, standing.program, LOG_ACTION, standing.reviewKey, words, 'Packet marked reviewed by a person. ' + ApplicationPackets.NOT_SUBMITTED);
        }
    }

    /**
     * Saves the status, then one log entry for each packet saved. If the log
     * can't be saved, nothing is kept. Nobody is given edit on the status or
     * create on the log, so this is the only step that skips object and field
     * access. It runs after the permission check, and sharing still applies: a
     * packet of a household the person can't edit is not saved.
     */
    private static void save(List<Review> reviews, Map<Id, Application_Packet__c> ended) {
        Savepoint sp = Database.setSavepoint();
        List<Review> savedReviews = new List<Review>();
        try {
            List<Application_Packet__c> records = new List<Application_Packet__c>();
            for (Review review : reviews) {
                records.add(review.packetUpdate());
                // This packet is being reviewed now, so it is not also set out of date.
                ended.remove(review.standing.saved.record.Id);
            }
            if (!ended.isEmpty()) {
                Database.update(ended.values(), false, AccessLevel.SYSTEM_MODE);
            }
            if (records.isEmpty()) {
                return;
            }
            // One result comes back for each packet, in the same order.
            List<Database.SaveResult> saved = Database.update(records, false, AccessLevel.SYSTEM_MODE);
            List<Document_Check__c> logs = new List<Document_Check__c>();
            for (Integer i = 0; i < reviews.size(); i++) {
                if (saved[i].isSuccess()) {
                    logs.add(reviews[i].logEntry());
                    savedReviews.add(reviews[i]);
                } else {
                    reviews[i].result.errorMessage = ApplicationPackets.isAboutAccess(saved[i]) ? NO_EDIT : NOT_SAVED;
                }
            }
            if (!logs.isEmpty()) {
                Database.insert(logs, true, AccessLevel.SYSTEM_MODE);
            }
        } catch (Exception e) {
            Database.rollback(sp);
            for (Review review : reviews) {
                review.result.ok = false;
                review.result.errorMessage = NOT_SAVED;
            }
            return;
        }
        for (Review review : savedReviews) {
            review.result.ok = true;
            review.result.changed = true;
            review.result.status = ApplicationPackets.REVIEWED;
            review.result.message = DONE;
        }
    }
}
