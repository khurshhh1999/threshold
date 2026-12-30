// Read-only proof: one live call to the writing template, with the same facts,
// request and check the agent action uses. The text is not saved or approved.
// Change the two values below to try another sample household or version.
String householdRef = 'HH-0058';
String version = 'spanish';

Household_Packet__c packet = [
    SELECT Id
    FROM Household_Packet__c
    WHERE Household_Ref__c = :householdRef
    WITH USER_MODE
    LIMIT 1
];
DocumentService.Row row = DocumentService.checkRows(new List<String>{ packet.Id }, new SampleDocumentReader())[0];
System.assertEquals(null, row.error, 'The sample must be readable.');
DocumentRewrites.Content content = DocumentRewrites.locked(row.result, version);

ConnectApi.WrappedValue factsValue = new ConnectApi.WrappedValue();
factsValue.value = DocumentRewrites.promptFacts(content, null);
ConnectApi.WrappedValue versionValue = new ConnectApi.WrappedValue();
versionValue.value = version;
ConnectApi.EinsteinPromptTemplateGenerationsInput request = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
request.inputParams = new Map<String, ConnectApi.WrappedValue>{
    'Input:Locked_Facts' => factsValue,
    'Input:Version' => versionValue
};
request.isPreview = false;
request.outputLanguage = version == 'spanish' ? 'es_MX' : 'en_US';
request.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
request.additionalConfig.applicationName = 'PromptBuilderPreview';

Integer dmlBefore = Limits.getDmlStatements();
Integer calloutsBefore = Limits.getCallouts();
Integer cpuBefore = Limits.getCpuTime();
Long started = System.now().getTime();
Map<String, Object> evidence = new Map<String, Object>{ 'household' => householdRef, 'version' => version };
try {
    ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response =
        ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate('Threshold_Request_Rewrite', request);
    evidence.put('elapsedMs', System.now().getTime() - started);
    evidence.put('cpuDeltaMs', Limits.getCpuTime() - cpuBefore);
    String text = response.generations == null || response.generations.isEmpty() ? null : response.generations[0].text;
    evidence.put('text', text);
    evidence.put('checkFailure', DocumentRewrites.validate(content, DocumentRewrites.withTidyMarkers(text)));
} catch (Exception e) {
    evidence.put('elapsedMs', System.now().getTime() - started);
    evidence.put('errorType', e.getTypeName());
    evidence.put('error', e.getMessage());
}
evidence.put('dmlDelta', Limits.getDmlStatements() - dmlBefore);
evidence.put('calloutDelta', Limits.getCallouts() - calloutsBefore);
System.debug(LoggingLevel.ERROR, 'READER_PROOF=' + JSON.serialize(evidence));
