// Saves the caseworker actions for 0073, 0069 and 0219 (confirm a pay
// frequency, correct a value, accept a name), so the after state can be tried.
// Run with: sf apex run --file scripts/apply-after-actions.apex
Map<String, Id> ids = new Map<String, Id>();
for (Household_Packet__c p : [SELECT Id, Household_Ref__c FROM Household_Packet__c WHERE Household_Ref__c IN ('HH-0073', 'HH-0069', 'HH-0219') WITH USER_MODE]) {
    ids.put(p.Household_Ref__c.removeStart('HH-'), p.Id);
}
for (String ref : ids.keySet()) {
    DocumentSampleLoader.applyAfterActions(ref, ids.get(ref));
    System.debug(LoggingLevel.INFO, 'Saved caseworker actions on HH-' + ref);
}
