// Read-only proof. Generated text is not checked, saved or approved.
Household_Packet__c packet = [
    SELECT Id
    FROM Household_Packet__c
    WHERE Household_Ref__c = 'HH-0058'
    WITH USER_MODE
    LIMIT 1
];
DocumentService.Row row = DocumentService.checkRows(
    new List<String>{String.valueOf(packet.Id)},
    new SampleDocumentReader()
)[0];
System.assertEquals(null, row.error, 'The sample must be readable.');
List<DocumentModel.NeedItem> items = DocumentWording.householdItems(row.result.stillNeeded);
System.assertEquals(1, items.size(), 'The proof expects one household item.');
DocumentModel.NeedItem item = items[0];
System.assert(item.stubsWanted.startsWith('the three most recent pay stubs in a row'));
Map<String, Object> facts = new Map<String, Object>{
    'marker' => '[' + item.id + ']',
    'paperNames' => new List<String>{'pay stubs', 'recibos de sueldo'},
    'count' => new List<String>{'3', 'three', 'tres'},
    'conditions' => 'most recent, consecutive; newest paid on or after the cutoff',
    'cutoffEnglish' => DocumentDates.formatDate(row.result.reviewDate.addDays(-29)),
    'cutoffSpanish' => '16 de noviembre de 2026',
    'employer' => DocumentWording.safeEmployer(item.employer),
    'programs' => new List<String>{'energy bill help', 'home energy upgrades', 'community solar'},
    'programsSpanish' => new List<String>{'ayuda con la factura de energía', 'mejoras de energía del hogar', 'energía solar comunitaria'},
    'sendingEnglish' => DocumentRewrites.SEND,
    'sendingSpanish' => DocumentRewrites.SEND_ES
};
if (row.result.replyBy != null) {
    facts.put('replyBy', DocumentDates.formatDate(row.result.replyBy));
}
System.assertEquals(Date.newInstance(2026, 12, 15), row.result.reviewDate);
ConnectApi.WrappedValue lockedInput = new ConnectApi.WrappedValue();
lockedInput.value = JSON.serialize(facts);
ConnectApi.WrappedValue versionInput = new ConnectApi.WrappedValue();
versionInput.value = 'spanish';
ConnectApi.EinsteinPromptTemplateGenerationsInput request = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
request.inputParams = new Map<String, ConnectApi.WrappedValue>{
    'Input:Locked_Facts' => lockedInput,
    'Input:Version' => versionInput
};
request.isPreview = false;
request.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
request.additionalConfig.applicationName = 'PromptBuilderPreview';
Integer dmlBefore = Limits.getDmlStatements();
Integer calloutsBefore = Limits.getCallouts();
Integer cpuBefore = Limits.getCpuTime();
Long started = DateTime.now().getTime();
try {
    ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response =
        ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate('Threshold_Request_Rewrite', request);
    Map<String, Object> evidence = new Map<String, Object>{
        'elapsedMs' => DateTime.now().getTime() - started,
        'dmlDelta' => Limits.getDmlStatements() - dmlBefore,
        'calloutDelta' => Limits.getCallouts() - calloutsBefore,
        'cpuDeltaMs' => Limits.getCpuTime() - cpuBefore,
        'text' => response.generations == null || response.generations.isEmpty() ? null : response.generations[0].text
    };
    System.debug(LoggingLevel.ERROR, 'READER_PROOF=' + JSON.serialize(evidence));
} catch (Exception e) {
    System.debug(LoggingLevel.ERROR, 'READER_PROOF=' + JSON.serialize(new Map<String, Object>{
        'elapsedMs' => DateTime.now().getTime() - started,
        'dmlDelta' => Limits.getDmlStatements() - dmlBefore,
        'calloutDelta' => Limits.getCallouts() - calloutsBefore,
        'errorType' => e.getTypeName(),
        'error' => e.getMessage(),
        'exceptionText' => String.valueOf(e),
        'stackTrace' => e.getStackTraceString()
    }));
}
