/**
 * Agent action: prepare an application packet for one household and one
 * program, for a person to review, correct and submit themselves.
 *
 * Checks the Prepare_Application_Packets custom permission, runs the checker,
 * and refuses unless the checker's own answer for the program is Usable. It
 * then builds the lines, each with its source, and saves the packet, its
 * lines and one log entry. Preparing again when nothing has changed saves
 * nothing. Preparing again after a change rewrites the lines and ends an
 * earlier review. It never marks a packet reviewed and submits nothing.
 * One result per input, in the same size and order.
 */
public with sharing class PrepareApplicationPacket {
    public static final String PERMISSION = 'Prepare_Application_Packets';
    public static final String NO_PERMISSION = 'You don\'t have permission to prepare application packets. Nothing was saved or submitted.';
    public static final String LOG_ACTION = 'Application packet prepared';

    public class Input {
        @InvocableVariable(label='Packet Id' description='Record Id of the Household Packet.' required=true)
        public String packetId;
        @InvocableVariable(label='Program' description='The one program the packet is for: LIHEAP, DCSEU or Solar. Efficiency is read as DCSEU.' required=true)
        public String program;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when a packet is prepared, now or before. False means read errorMessage.')
        public Boolean ok = false;
        @InvocableVariable(label='Error message' description='Why no packet was prepared. When the program is not ready, this says what is missing.')
        public String errorMessage;
        @InvocableVariable(label='Household reference' description='For example HH-0027.')
        public String householdRef;
        @InvocableVariable(label='Program' description='The program the packet is for, for example LIHEAP.')
        public String program;
        @InvocableVariable(label='Changed' description='True only when this call saved something.')
        public Boolean changed = false;
        @InvocableVariable(label='Status' description='Prepared, Reviewed or Out of date.')
        public String status;
        @InvocableVariable(label='Packet text' description='The whole packet as plain lines, each with its source, then the lines that need a person, then the line a reviewer types. Show all of it, word for word.')
        public String packetText;
        @InvocableVariable(label='Needs a person' description='The lines left blank for a person, one per line. Blank when there are none.')
        public String needsAPerson;
        @InvocableVariable(label='Review line' description='The line a reviewer types, for the agent script to compare with what the person typed. Blank when there is nothing to review.')
        public String reviewLine = '';
        @InvocableVariable(label='Review key' description='Identifies this exact packet, corrections included. Reviewing takes it back.')
        public String reviewKey = '';
    }

    @InvocableMethod(
        label='Prepare Application Packet'
        description='Prepares an application packet for one household and one program, only when the checker says the program\'s papers are Usable. Saves the packet for a person to review. Marks nothing reviewed and submits nothing. Needs the Prepare application packets permission.'
        category='Threshold Documents'
    )
    public static List<Output> prepare(List<Input> requests) {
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

        // Holds the households first, so two people preparing at once can't both save.
        List<DocumentService.Row> rows = DocumentService.checkRows(rawIds, new SampleDocumentReader(), true);
        Set<Id> found = new Set<Id>();
        for (DocumentService.Row row : rows) {
            if (row.error == null) {
                found.add(row.packetId);
            }
        }
        // Asked before any line is built, so no work is done for a household this person could not save to.
        Set<Id> editable = PacketAccess.canEdit(found);
        Map<String, ApplicationPackets.Saved> savedBySlot = ApplicationPackets.load(found, true);

        List<Plan> plans = new List<Plan>();
        Set<String> seen = new Set<String>();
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
            out.program = ApplicationPackets.shortName(program);
            if (!editable.contains(row.packetId)) {
                out.errorMessage = ApplicationPackets.NO_EDIT;
                continue;
            }
            String slot = ApplicationPackets.slot(row.packetId, program);
            if (!seen.add(slot)) {
                out.errorMessage = ApplicationPackets.ONE_PER_CALL;
                continue;
            }
            ApplicationPackets.Standing standing = ApplicationPackets.standing(row, program, savedBySlot.get(slot));
            Plan plan = new Plan(row, standing, out);
            if (!standing.ready) {
                out.errorMessage = ApplicationPackets.notReadyText(row.result, program);
                // A packet reviewed earlier no longer matches the papers.
                if (standing.saved != null && standing.saved.record.Status__c == ApplicationPackets.REVIEWED) {
                    plan.kind = 'end_review';
                    plans.add(plan);
                } else if (standing.saved != null && standing.saved.record.Status__c == ApplicationPackets.OUT_OF_DATE) {
                    // The review was already ended when the change was saved.
                    out.status = ApplicationPackets.OUT_OF_DATE;
                }
                continue;
            }
            if (standing.saved == null) {
                plan.kind = 'create';
            } else if (!standing.savedIsCurrent) {
                plan.kind = 'rewrite';
            } else if (standing.saved.record.Status__c == ApplicationPackets.REVIEWED && !standing.reviewStands) {
                // The lines are the same, but a correction was typed after the review.
                plan.kind = 'end_review';
            } else {
                plan.kind = 'keep';
            }
            plans.add(plan);
        }

        save(plans);
        return results;
    }

    /** What to do for one household and program, and the result to fill in. */
    private class Plan {
        public DocumentService.Row row;
        public ApplicationPackets.Standing standing;
        public Output result;
        /** create, rewrite, end_review or keep. */
        public String kind;
        public Application_Packet__c record;
        /** The lines as they will be after saving. */
        public List<Application_Packet_Line__c> lines = new List<Application_Packet_Line__c>();
        /** Corrections on lines that changed, so they could not be carried over. Kept in the log. */
        public List<String> droppedCorrections = new List<String>();
        public Boolean failed = false;

        public Plan(DocumentService.Row row, ApplicationPackets.Standing standing, Output result) {
            this.row = row;
            this.standing = standing;
            this.result = result;
        }
    }

    /** The packet's own fields for a packet prepared now. */
    private static Application_Packet__c preparedRecord(Plan plan) {
        Application_Packet__c record = new Application_Packet__c();
        record.Status__c = ApplicationPackets.PREPARED;
        record.Review_Date__c = plan.row.result.reviewDate;
        record.Rules_Version__c = plan.row.result.rulesVersion;
        record.Content_Key__c = plan.standing.freshKey;
        record.Prepared_By__c = UserInfo.getUserId();
        record.Prepared_At__c = System.now();
        record.Reviewed_Key__c = null;
        record.Reviewed_By__c = null;
        record.Reviewed_At__c = null;
        return record;
    }

    /**
     * Saves everything in one go: new packets, changed packets, their lines
     * and one log entry for each packet prepared. Nobody is given create or
     * edit on these objects, so the saves skip object and field access. They
     * run after the permission check, and sharing still applies. If the lines
     * or the log can't be saved, nothing is kept.
     */
    private static void save(List<Plan> plans) {
        List<Plan> creates = new List<Plan>();
        List<Plan> updates = new List<Plan>();
        for (Plan plan : plans) {
            if (plan.kind == 'create') {
                plan.record = preparedRecord(plan);
                plan.record.Household_Packet__c = plan.row.packetId;
                plan.record.Program__c = plan.standing.program;
                creates.add(plan);
            } else if (plan.kind == 'rewrite') {
                plan.record = preparedRecord(plan);
                plan.record.Id = plan.standing.saved.record.Id;
                updates.add(plan);
            } else if (plan.kind == 'end_review') {
                plan.record = new Application_Packet__c(Id = plan.standing.saved.record.Id, Status__c = ApplicationPackets.OUT_OF_DATE);
                updates.add(plan);
            }
        }

        Savepoint sp = Database.setSavepoint();
        try {
            if (!creates.isEmpty()) {
                List<Application_Packet__c> records = new List<Application_Packet__c>();
                for (Plan plan : creates) {
                    records.add(plan.record);
                }
                markFailures(creates, Database.insert(records, false, AccessLevel.SYSTEM_MODE));
            }
            if (!updates.isEmpty()) {
                List<Application_Packet__c> records = new List<Application_Packet__c>();
                for (Plan plan : updates) {
                    records.add(plan.record);
                }
                markFailures(updates, Database.update(records, false, AccessLevel.SYSTEM_MODE));
            }

            List<Application_Packet_Line__c> toInsert = new List<Application_Packet_Line__c>();
            List<Application_Packet_Line__c> toUpdate = new List<Application_Packet_Line__c>();
            List<Application_Packet_Line__c> toDelete = new List<Application_Packet_Line__c>();
            for (Plan plan : plans) {
                if (plan.failed) {
                    continue;
                }
                if (plan.kind == 'create') {
                    for (Application_Packet_Line__c line : plan.standing.freshLines) {
                        line.Application_Packet__c = plan.record.Id;
                        toInsert.add(line);
                    }
                    plan.lines = plan.standing.freshLines;
                } else if (plan.kind == 'rewrite') {
                    rewriteLines(plan, toInsert, toUpdate, toDelete);
                } else {
                    plan.lines = plan.standing.saved.lines;
                }
            }
            // Each of these packets has just been saved as Prepared, so the line trigger has no review to end.
            PacketReviewEnds.actionIsSavingLines = true;
            if (!toInsert.isEmpty()) {
                Database.insert(toInsert, true, AccessLevel.SYSTEM_MODE);
            }
            if (!toUpdate.isEmpty()) {
                Database.update(toUpdate, true, AccessLevel.SYSTEM_MODE);
            }
            if (!toDelete.isEmpty()) {
                Database.delete(toDelete, true, AccessLevel.SYSTEM_MODE);
            }
            PacketReviewEnds.actionIsSavingLines = false;

            List<Document_Check__c> logs = new List<Document_Check__c>();
            for (Plan plan : plans) {
                if (!plan.failed) {
                    fill(plan);
                    if (plan.kind == 'create' || plan.kind == 'rewrite') {
                        logs.add(logFor(plan));
                    }
                }
            }
            if (!logs.isEmpty()) {
                Database.insert(logs, true, AccessLevel.SYSTEM_MODE);
            }
        } catch (Exception e) {
            PacketReviewEnds.actionIsSavingLines = false;
            Database.rollback(sp);
            for (Plan plan : plans) {
                refuse(plan, ApplicationPackets.NOT_SAVED);
            }
        }
    }

    /** One result comes back for each record, in the same order. A record that was not saved fails its own row only. */
    private static void markFailures(List<Plan> saved, List<Database.SaveResult> results) {
        for (Integer i = 0; i < saved.size(); i++) {
            if (!results[i].isSuccess()) {
                refuse(saved[i], ApplicationPackets.isAboutAccess(results[i]) ? ApplicationPackets.NO_EDIT : ApplicationPackets.NOT_SAVED);
            }
        }
    }

    private static void refuse(Plan plan, String message) {
        plan.failed = true;
        // A program that is not ready keeps its own message, which says what is missing.
        if (plan.standing.ready) {
            plan.result.ok = false;
            plan.result.changed = false;
            plan.result.errorMessage = message;
            plan.result.packetText = null;
            plan.result.needsAPerson = null;
            plan.result.reviewLine = '';
            plan.result.reviewKey = '';
        }
    }

    /**
     * Puts the new lines over the saved ones, place by place. A saved line
     * that is exactly what Apex prepares now is left alone, so a reviewer's
     * correction on it stays. A line that changed is rewritten and its
     * correction is cleared, because it was typed against another value.
     */
    private static void rewriteLines(Plan plan, List<Application_Packet_Line__c> toInsert, List<Application_Packet_Line__c> toUpdate, List<Application_Packet_Line__c> toDelete) {
        List<Application_Packet_Line__c> saved = plan.standing.saved.lines;
        List<Application_Packet_Line__c> fresh = plan.standing.freshLines;
        for (Integer i = 0; i < fresh.size(); i++) {
            Application_Packet_Line__c line = fresh[i];
            if (i >= saved.size()) {
                line.Application_Packet__c = plan.record.Id;
                toInsert.add(line);
                plan.lines.add(line);
                continue;
            }
            Application_Packet_Line__c old = saved[i];
            Boolean same = ApplicationPackets.linesKey(new List<Application_Packet_Line__c>{ old }).equals(ApplicationPackets.linesKey(new List<Application_Packet_Line__c>{ line }));
            if (same) {
                plan.lines.add(old);
                continue;
            }
            noteDropped(plan, old);
            line.Id = old.Id;
            line.Corrected_Value__c = null;
            line.Correction_Note__c = null;
            toUpdate.add(line);
            plan.lines.add(line);
        }
        for (Integer i = fresh.size(); i < saved.size(); i++) {
            noteDropped(plan, saved[i]);
            toDelete.add(saved[i]);
        }
    }

    private static void noteDropped(Plan plan, Application_Packet_Line__c old) {
        if (String.isNotBlank(old.Corrected_Value__c) || String.isNotBlank(old.Correction_Note__c)) {
            // Masked here, because this text goes to the log, which nobody can edit afterwards.
            plan.droppedCorrections.add(ApplicationPackets.masked('Line ' + old.Order__c.intValue() + ', ' + old.Label__c + '. Prepared value: ' + old.Value__c + '. Corrected value: ' + old.Corrected_Value__c + '. Note: ' + old.Correction_Note__c));
        }
    }

    /** The result for a plan whose records are saved, or that needed no save. */
    private static void fill(Plan plan) {
        Output out = plan.result;
        if (!plan.standing.ready) {
            // The earlier review was ended. The message already says what is missing.
            out.status = ApplicationPackets.OUT_OF_DATE;
            out.changed = true;
            return;
        }
        String householdRef = plan.row.result.householdRef;
        String program = plan.standing.program;
        Application_Packet__c before = plan.standing.saved?.record;
        String status = ApplicationPackets.PREPARED;
        String opening = '';
        if (plan.kind == 'keep') {
            status = before.Status__c;
            opening = 'This packet was already prepared and nothing has changed since. Nothing was saved.\n\n';
            if (status == ApplicationPackets.OUT_OF_DATE) {
                opening = 'This packet was marked reviewed, and a correction, a paper, a value or the household record has changed since. That review no longer stands. Its lines are as they were saved, so nothing was saved now.\n\n';
            }
        } else if (plan.kind == 'end_review') {
            status = ApplicationPackets.OUT_OF_DATE;
            opening = 'This packet was marked reviewed, and a correction has been typed since. That review no longer stands.\n\n';
        } else if (plan.kind == 'rewrite') {
            opening = 'Something has changed since this packet was last prepared, so it was prepared again.';
            // Out of date is only ever reached from Reviewed.
            if (before.Status__c != ApplicationPackets.PREPARED) {
                opening += ' It had been marked reviewed. That review no longer stands.';
            }
            if (!plan.droppedCorrections.isEmpty()) {
                opening += ' ' + plan.droppedCorrections.size() + ' correction' + (plan.droppedCorrections.size() == 1 ? '' : 's') + ' typed on a line that changed could not be kept. The log has them.';
            }
            opening += '\n\n';
        }
        out.reviewKey = ApplicationPackets.reviewKey(plan.standing.freshKey, plan.lines);
        out.reviewLine = ApplicationPackets.reviewLine(householdRef, program, out.reviewKey);
        // A review that still stands has nothing left to type.
        Boolean reviewed = status == ApplicationPackets.REVIEWED;
        out.packetText = opening + ApplicationPackets.packetText(
            householdRef,
            program,
            plan.row.result.reviewDate,
            plan.row.result.rulesVersion,
            status,
            reviewed ? before.Reviewed_By__r?.Name : null,
            reviewed ? before.Reviewed_At__c : null,
            plan.lines,
            reviewed ? '' : out.reviewLine
        );
        if (reviewed) {
            out.reviewLine = '';
            out.reviewKey = '';
        }
        out.needsAPerson = ApplicationPackets.needsAPersonText(plan.lines);
        out.status = status;
        out.changed = plan.kind != 'keep';
        out.ok = true;
    }

    private static Document_Check__c logFor(Plan plan) {
        String note = 'Packet prepared for a person to review. ' + ApplicationPackets.NOT_SUBMITTED;
        if (plan.kind == 'rewrite' && plan.standing.saved.record.Status__c != ApplicationPackets.PREPARED) {
            note += ' An earlier review ended because the packet changed.';
        }
        Document_Check__c log = ApplicationPackets.logEntry(plan.row, plan.standing.program, LOG_ACTION, plan.result.reviewKey, plan.result.packetText, note);
        if (!plan.droppedCorrections.isEmpty()) {
            log.Locked_Content__c = ('Corrections that could not be kept, because their lines changed:\n' + String.join(plan.droppedCorrections, '\n')).left(16000);
        }
        return log;
    }
}
