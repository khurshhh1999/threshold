/**
 * Agent action: find a household packet from its reference, such as HH-0058,
 * or from its record Id. Read only, in user mode, so it finds only packets the
 * signed-in person can see. One result per input, same size and order.
 */
public with sharing class FindHouseholdPacket {
    public static final String NO_REFERENCE = 'No household reference was given. It looks like HH-0058.';
    public static final String NOT_FOUND = 'No household packet with that reference, or you don\'t have access to it.';
    public static final String MORE_THAN_ONE = 'More than one household packet has that reference. Use the record Id instead.';

    private static final Pattern RECORD_ID = Pattern.compile('[A-Za-z0-9]{15}|[A-Za-z0-9]{18}');
    private static final Pattern SHORT_REFERENCE = Pattern.compile('(?:HH)?[ -]*(\\d{4})');

    public class Input {
        @InvocableVariable(label='Household reference' description='The household reference, for example HH-0058, or the packet record Id.' required=true)
        public String reference;
    }

    public class Output {
        @InvocableVariable(label='OK' description='True when exactly one packet was found. False means read errorMessage.')
        public Boolean ok;
        @InvocableVariable(label='Error message' description='Why no packet could be chosen for this reference.')
        public String errorMessage;
        @InvocableVariable(label='Packet Id' description='Record Id of the packet found. Blank when none was.')
        public String packetId;
        @InvocableVariable(label='Household reference' description='Reference of the packet found, for example HH-0058.')
        public String householdRef;
    }

    @InvocableMethod(
        label='Find Household Packet'
        description='Finds a household packet from its reference, such as HH-0058, or its record Id. Saves nothing and sends nothing.'
        category='Threshold Documents'
    )
    public static List<Output> find(List<Input> requests) {
        List<String> references = new List<String>();
        List<Id> packetIds = new List<Id>();
        List<Output> results = new List<Output>();
        for (Input r : requests) {
            String raw = r == null || r.reference == null ? '' : r.reference.trim();
            Output out = new Output();
            String reference = null;
            Id packetId = null;
            if (raw == '') {
                fail(out, NO_REFERENCE);
            } else if (RECORD_ID.matcher(raw).matches()) {
                DocumentService.Row row = DocumentService.parse(raw);
                packetId = row.packetId;
                if (row.error != null) {
                    fail(out, row.error);
                }
            } else {
                reference = normalise(raw);
            }
            references.add(reference);
            packetIds.add(packetId);
            results.add(out);
        }

        Map<String, List<Household_Packet__c>> found = new Map<String, List<Household_Packet__c>>();
        String failure = null;
        try {
            for (Household_Packet__c p : [
                SELECT Id, Household_Ref__c
                FROM Household_Packet__c
                WHERE (Household_Ref__c != NULL AND Household_Ref__c IN :references) OR Id IN :packetIds
                WITH USER_MODE
            ]) {
                for (String key : new Set<String>{ normalise(p.Household_Ref__c), String.valueOf(p.Id) }) {
                    if (key != null) {
                        if (!found.containsKey(key)) {
                            found.put(key, new List<Household_Packet__c>());
                        }
                        found.get(key).add(p);
                    }
                }
            }
        } catch (QueryException e) {
            failure = DocumentService.NO_ACCESS;
        } catch (NoAccessException e) {
            failure = DocumentService.NO_ACCESS;
        } catch (SecurityException e) {
            failure = DocumentService.NO_ACCESS;
        }

        for (Integer i = 0; i < results.size(); i++) {
            if (results[i].ok == false) {
                continue;
            }
            if (failure != null) {
                fail(results[i], failure);
            } else {
                choose(results[i], found.get(references[i] != null ? references[i] : String.valueOf(packetIds[i])));
            }
        }
        return results;
    }

    /** "hh 0058" and "0058" both mean HH-0058. Anything else is matched as written, ignoring case. */
    private static String normalise(String raw) {
        if (raw == null) {
            return null;
        }
        String upper = raw.trim().toUpperCase();
        Matcher m = SHORT_REFERENCE.matcher(upper);
        return m.matches() ? 'HH-' + m.group(1) : upper;
    }

    /** One match is the answer. None or several is an error, never a guess. */
    @TestVisible
    private static void choose(Output out, List<Household_Packet__c> matches) {
        if (matches == null || matches.isEmpty()) {
            fail(out, NOT_FOUND);
        } else if (matches.size() > 1) {
            fail(out, MORE_THAN_ONE);
        } else {
            out.ok = true;
            out.packetId = matches[0].Id;
            out.householdRef = matches[0].Household_Ref__c;
        }
    }

    private static void fail(Output out, String message) {
        out.ok = false;
        out.errorMessage = message;
        out.packetId = '';
    }
}
