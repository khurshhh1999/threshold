/**
 * Shared by the three agent actions: turns a list of packet Ids into one row
 * per input, in the same order, each with either an error or a checked
 * packet. Bad, duplicate and inaccessible Ids get an error in their own
 * position. No query or save runs inside a loop.
 */
public with sharing class DocumentService {
    public static final String NO_ID = 'No packet Id was given.';
    public static final String BAD_ID = 'That is not a valid record Id.';
    public static final String WRONG_TYPE = 'That Id is not a household packet.';
    public static final String NOT_FOUND = 'No household packet with that Id, or you don\'t have access to it.';
    public static final String NO_ACCESS = 'You don\'t have access to household packets or their papers.';

    public class Row {
        public String rawId;
        public Id packetId;
        public String error;
        /** True when the same packet appeared earlier in this request. */
        public Boolean repeat = false;
        public DocumentModel.Packet packet;
        public DocumentModel.HouseholdCheck result;
    }

    public static List<Row> checkRows(List<String> rawIds, DocumentReader reader) {
        List<Row> rows = new List<Row>();
        Set<Id> ids = new Set<Id>();
        for (String raw : rawIds) {
            Row r = new Row();
            r.rawId = raw;
            r.error = parseId(raw, r);
            if (r.error == null) {
                r.repeat = ids.contains(r.packetId);
                ids.add(r.packetId);
            }
            rows.add(r);
        }
        if (ids.isEmpty()) {
            return rows;
        }

        Map<Id, DocumentModel.Packet> packets;
        try {
            // Rules load once here, before the loop below, in one query.
            DocumentRules.all();
            packets = DocumentPackets.load(ids, reader);
        } catch (DocumentRules.RuleException e) {
            return failAll(rows, e.getMessage());
        } catch (QueryException e) {
            return failAll(rows, NO_ACCESS);
        } catch (NoAccessException e) {
            return failAll(rows, NO_ACCESS);
        } catch (SecurityException e) {
            return failAll(rows, NO_ACCESS);
        }

        Map<Id, DocumentModel.HouseholdCheck> checked = new Map<Id, DocumentModel.HouseholdCheck>();
        Map<Id, String> failed = new Map<Id, String>();
        for (Id packetId : packets.keySet()) {
            try {
                checked.put(packetId, DocumentChecker.check(packets.get(packetId)));
            } catch (DocumentRules.RuleException e) {
                failed.put(packetId, e.getMessage());
            } catch (QueryException e) {
                failed.put(packetId, NO_ACCESS);
            }
        }
        for (Row r : rows) {
            if (r.error != null) {
                continue;
            }
            if (!packets.containsKey(r.packetId)) {
                r.error = NOT_FOUND;
            } else if (failed.containsKey(r.packetId)) {
                r.error = failed.get(r.packetId);
            } else {
                r.packet = packets.get(r.packetId);
                r.result = checked.get(r.packetId);
            }
        }
        return rows;
    }

    private static List<Row> failAll(List<Row> rows, String message) {
        for (Row r : rows) {
            if (r.error == null) {
                r.error = message;
            }
        }
        return rows;
    }

    private static String parseId(String raw, Row r) {
        if (String.isBlank(raw)) {
            return NO_ID;
        }
        Id parsed;
        Schema.SObjectType objectType;
        try {
            parsed = Id.valueOf(raw.trim());
            objectType = parsed.getSObjectType();
        } catch (Exception e) {
            return BAD_ID;
        }
        if (objectType != Household_Packet__c.SObjectType) {
            return WRONG_TYPE;
        }
        r.packetId = parsed;
        return null;
    }

    /** "LIHEAP: Usable. Accepted papers cover the household's income." */
    public static String answerWord(String answer) {
        Map<String, String> words = new Map<String, String>{
            'usable' => 'Usable',
            'more_needed' => 'More needed',
            'not_usable' => 'Not usable',
            'ask' => 'Ask a person',
            'missing' => 'Missing'
        };
        return words.get(answer);
    }
}
