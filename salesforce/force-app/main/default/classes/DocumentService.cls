/**
 * Shared by the agent actions: turns a list of packet Ids into one row
 * per input, in the same order, each with either an error or a checked
 * packet. Bad, duplicate and inaccessible Ids get an error in their own
 * position. No query or save runs inside a loop.
 * Approving also holds the packets for its transaction before they are read.
 */
public with sharing class DocumentService {
    public static final String NO_ID = 'No packet Id was given.';
    public static final String BAD_ID = 'That is not a valid record Id.';
    public static final String WRONG_TYPE = 'That Id is not a household packet.';
    public static final String NOT_FOUND = 'No household packet with that Id, or you don\'t have access to it.';
    public static final String NO_ACCESS = 'You don\'t have access to household packets or their papers.';
    public static final String BUSY = 'Someone else is changing this packet right now. Nothing was saved or sent. Try again in a moment.';

    public class Row {
        public String rawId;
        public Id packetId;
        public String error;
        public DocumentModel.Packet packet;
        public DocumentModel.HouseholdCheck result;
    }

    public static List<Row> checkRows(List<String> rawIds, DocumentReader reader) {
        return checkRows(rawIds, reader, false);
    }

    /**
     * With lock, the packets are held for this transaction before anything is
     * read, so a second approval waits, then sees what the first one saved.
     */
    public static List<Row> checkRows(List<String> rawIds, DocumentReader reader, Boolean lock) {
        List<Row> rows = new List<Row>();
        Set<Id> ids = new Set<Id>();
        for (String raw : rawIds) {
            Row r = parse(raw);
            if (r.error == null) {
                ids.add(r.packetId);
            }
            rows.add(r);
        }
        if (ids.isEmpty()) {
            return rows;
        }

        if (lock) {
            try {
                List<Household_Packet__c> held = [SELECT Id FROM Household_Packet__c WHERE Id IN :ids WITH USER_MODE FOR UPDATE];
            } catch (Exception e) {
                return failAll(rows, e.getMessage().containsIgnoreCase('lock') || e.getMessage().containsIgnoreCase('currently unavailable') ? BUSY : NO_ACCESS);
            }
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

    /** A row with the packet Id, or what is wrong with it. Reads no records. */
    public static Row parse(String raw) {
        Row r = new Row();
        r.rawId = raw;
        r.error = parseId(raw, r);
        return r;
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
