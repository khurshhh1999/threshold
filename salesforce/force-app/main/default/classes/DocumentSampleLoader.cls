/**
 * Loads the made-up sample households from the DocumentSamples static
 * resource (generated from src/lib/documents/cases.ts). For an admin setting
 * up a Developer Edition org, and for Apex tests. No permission set grants
 * this class, and it runs in system mode on purpose: it is setup, not
 * something staff or the agent can call.
 *
 * The expected answers in the resource are read only by tests. They are
 * never loaded into records and never shown as results.
 */
public with sharing class DocumentSampleLoader {
    public static final String RESOURCE = 'DocumentSamples';
    private static Map<String, Map<String, Object>> cache;
    private static Date sampleDate;

    /** Every sample household, by its short reference, for example 0027. */
    public static Map<String, Map<String, Object>> households() {
        if (cache != null) {
            return cache;
        }
        List<StaticResource> found = [SELECT Body FROM StaticResource WHERE Name = :RESOURCE WITH SYSTEM_MODE LIMIT 1];
        if (found.isEmpty()) {
            throw new DocumentRules.RuleException('The DocumentSamples static resource is not deployed.');
        }
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(found[0].Body.toString());
        sampleDate = DocumentDates.parseIso((String) root.get('reviewDate'));
        cache = new Map<String, Map<String, Object>>();
        for (Object h : (List<Object>) root.get('households')) {
            Map<String, Object> household = (Map<String, Object>) h;
            cache.put((String) household.get('ref'), household);
        }
        return cache;
    }

    /** The samples' review date, 15 December 2026. Every sample household is saved with it, so its answers never move. */
    public static Date reviewDate() {
        households();
        return sampleDate;
    }

    public static Map<String, Object> sample(String ref) {
        Map<String, Object> h = households().get(ref);
        if (h == null) {
            throw new DocumentRules.RuleException('No sample household ' + ref);
        }
        return h;
    }

    /** The short references in the order the brief lists them. */
    public static List<String> refs() {
        return new List<String>{ '0027', '0058', '0073', '0069', '0107', '0219', '0167', '0081' };
    }

    private static List<Object> listOf(Object value) {
        return value == null ? new List<Object>() : (List<Object>) value;
    }

    private static Map<String, Object> mapOf(Object value) {
        return (Map<String, Object>) value;
    }

    /** Builds a packet straight from the sample, without the database. withAfter adds the caseworker actions. */
    public static DocumentModel.Packet packetFromSample(String ref, Boolean withAfter) {
        Map<String, Object> h = sample(ref);
        DocumentModel.Packet p = new DocumentModel.Packet();
        p.householdRef = (String) h.get('householdRef');
        p.recordAddress = (String) h.get('recordAddress');
        p.requestStatus = 'Not approved';
        p.reviewDate = reviewDate();
        for (Object m : listOf(h.get('members'))) {
            Map<String, Object> member = mapOf(m);
            p.members.add(new DocumentModel.Member((String) member.get('key'), (String) member.get('name')));
        }
        Map<String, DocumentModel.Paper> byKey = new Map<String, DocumentModel.Paper>();
        for (Object o : listOf(h.get('papers'))) {
            Map<String, Object> raw = mapOf(o);
            DocumentModel.Paper paper = new DocumentModel.Paper();
            paper.key = (String) raw.get('key');
            paper.kind = (String) raw.get('kind');
            paper.memberKey = (String) raw.get('member');
            paper.jobKey = (String) raw.get('job');
            for (Object v : listOf(raw.get('values'))) {
                Map<String, Object> value = mapOf(v);
                DocumentModel.ReadValue r = new DocumentModel.ReadValue();
                r.value = (String) value.get('value');
                r.evidence = (String) value.get('evidence');
                String confidence = (String) value.get('confidence');
                r.confidence = confidence == null ? null : Decimal.valueOf(confidence);
                r.issue = (String) value.get('issue');
                paper.fields.put((String) value.get('field'), r);
            }
            p.papers.add(paper);
            byKey.put(paper.key, paper);
        }
        if (withAfter) {
            for (Object a : afterActions(h)) {
                Map<String, Object> raw = mapOf(a);
                DocumentModel.Paper paper = byKey.get((String) raw.get('paper'));
                DocumentModel.PersonAction action = new DocumentModel.PersonAction();
                action.kind = (String) raw.get('kind');
                action.paperKey = paper.key;
                action.memberKey = paper.memberKey;
                action.jobKey = paper.jobKey;
                action.field = (String) raw.get('field');
                action.value = (String) raw.get('value');
                action.reason = (String) raw.get('reason');
                p.actions.add(action);
            }
        }
        return p;
    }

    private static List<Object> afterActions(Map<String, Object> h) {
        Map<String, Object> after = mapOf(h.get('after'));
        return after == null ? new List<Object>() : listOf(after.get('actions'));
    }

    /** Loads the eight main households, replacing any earlier copies. Returns packet Ids by short reference. */
    public static Map<String, Id> loadMainHouseholds() {
        return load(refs(), false);
    }

    /** Loads n copies of one household, for bulk tests, in order. Each copy gets its own references. */
    public static List<Id> loadCopies(String ref, Integer n) {
        List<String> copies = new List<String>();
        for (Integer i = 0; i < n; i++) {
            copies.add(ref);
        }
        Map<String, Id> byRef = load(copies, true);
        String base = (String) sample(ref).get('householdRef');
        List<Id> out = new List<Id>();
        for (Integer i = 0; i < n; i++) {
            out.add(byRef.get(base + '-' + copyTag(i)));
        }
        return out;
    }

    /** Loads n packets that go round the eight main households in order, for bulk tests with mixed papers. */
    public static List<Id> loadMixedCopies(Integer n) {
        List<String> copies = new List<String>();
        for (Integer i = 0; i < n; i++) {
            copies.add(refs()[Math.mod(i, refs().size())]);
        }
        Map<String, Id> byRef = load(copies, true);
        List<Id> out = new List<Id>();
        for (Integer i = 0; i < n; i++) {
            out.add(byRef.get((String) sample(copies[i]).get('householdRef') + '-' + copyTag(i)));
        }
        return out;
    }

    /** "c000", "c001" and so on: the tag on a copy's references. */
    public static String copyTag(Integer i) {
        return 'c' + String.valueOf(1000 + i).substring(1);
    }

    /** One delete, three inserts, any number of households. */
    private static Map<String, Id> load(List<String> sampleRefs, Boolean asCopies) {
        List<String> householdRefs = new List<String>();
        List<String> prefixes = new List<String>();
        for (Integer i = 0; i < sampleRefs.size(); i++) {
            String base = (String) sample(sampleRefs[i]).get('householdRef');
            String prefix = asCopies ? copyTag(i) + '-' : '';
            prefixes.add(prefix);
            householdRefs.add(asCopies ? base + '-' + prefix.removeEnd('-') : base);
        }
        List<Household_Packet__c> old = [SELECT Id FROM Household_Packet__c WHERE Household_Ref__c IN :householdRefs WITH SYSTEM_MODE];
        if (!old.isEmpty()) {
            Database.delete(old, true, AccessLevel.SYSTEM_MODE);
        }

        List<Household_Packet__c> packets = new List<Household_Packet__c>();
        for (Integer i = 0; i < sampleRefs.size(); i++) {
            Map<String, Object> h = sample(sampleRefs[i]);
            List<Object> members = listOf(h.get('members'));
            packets.add(new Household_Packet__c(
                Name = householdRefs[i],
                Household_Ref__c = householdRefs[i],
                Record_Address__c = (String) h.get('recordAddress'),
                Member_1_Name__c = members.size() > 0 ? (String) mapOf(members[0]).get('name') : null,
                Member_2_Name__c = members.size() > 1 ? (String) mapOf(members[1]).get('name') : null,
                Request_Status__c = 'Not approved',
                Review_Date__c = reviewDate()
            ));
        }
        Database.insert(packets, true, AccessLevel.SYSTEM_MODE);

        List<Household_Document__c> documents = new List<Household_Document__c>();
        List<List<Object>> documentValues = new List<List<Object>>();
        for (Integer i = 0; i < sampleRefs.size(); i++) {
            for (Object o : listOf(sample(sampleRefs[i]).get('papers'))) {
                Map<String, Object> raw = mapOf(o);
                documents.add(new Household_Document__c(
                    Packet__c = packets[i].Id,
                    Paper_Key__c = prefixes[i] + (String) raw.get('key'),
                    Kind__c = (String) raw.get('kind'),
                    Member_Key__c = (String) raw.get('member'),
                    Job_Key__c = (String) raw.get('job'),
                    Reading_Source__c = (String) raw.get('source')
                ));
                documentValues.add(listOf(raw.get('values')));
            }
        }
        if (!documents.isEmpty()) {
            Database.insert(documents, true, AccessLevel.SYSTEM_MODE);
        }

        List<Document_Value__c> values = new List<Document_Value__c>();
        for (Integer d = 0; d < documents.size(); d++) {
            for (Object v : documentValues[d]) {
                Map<String, Object> value = mapOf(v);
                String confidence = (String) value.get('confidence');
                values.add(new Document_Value__c(
                    Document__c = documents[d].Id,
                    Field__c = (String) value.get('field'),
                    Text_Value__c = (String) value.get('value'),
                    Evidence__c = (String) value.get('evidence'),
                    Confidence__c = confidence == null ? null : Decimal.valueOf(confidence),
                    Issue__c = (String) value.get('issue'),
                    Set_By__c = 'Reader'
                ));
            }
        }
        if (!values.isEmpty()) {
            Database.insert(values, true, AccessLevel.SYSTEM_MODE);
        }

        Map<String, Id> out = new Map<String, Id>();
        for (Integer i = 0; i < sampleRefs.size(); i++) {
            out.put(asCopies ? householdRefs[i] : sampleRefs[i], packets[i].Id);
        }
        return out;
    }

    /** Saves the sample's caseworker actions (for 0073, 0069 and 0219) on a loaded main household. */
    public static void applyAfterActions(String ref, Id packetId) {
        Map<String, Id> documentByKey = new Map<String, Id>();
        for (Household_Document__c d : [SELECT Id, Paper_Key__c FROM Household_Document__c WHERE Packet__c = :packetId WITH SYSTEM_MODE]) {
            documentByKey.put(d.Paper_Key__c, d.Id);
        }
        List<Document_Value__c> rows = new List<Document_Value__c>();
        for (Object a : afterActions(sample(ref))) {
            Map<String, Object> raw = mapOf(a);
            rows.add(new Document_Value__c(
                Document__c = documentByKey.get((String) raw.get('paper')),
                Field__c = (String) raw.get('field'),
                Text_Value__c = (String) raw.get('value'),
                Reason__c = (String) raw.get('reason'),
                Action__c = (String) raw.get('kind'),
                Confidence__c = 1,
                Set_By__c = 'Caseworker'
            ));
        }
        if (!rows.isEmpty()) {
            Database.insert(rows, true, AccessLevel.SYSTEM_MODE);
        }
    }
}
