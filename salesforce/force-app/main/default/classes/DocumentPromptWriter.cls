/** Small boundary around the model service, replaced with fixed text in tests. */
public virtual with sharing class DocumentPromptWriter {
    public virtual String generate(String facts, String version) {
        ConnectApi.WrappedValue lockedInput = new ConnectApi.WrappedValue();
        lockedInput.value = facts;
        ConnectApi.WrappedValue versionInput = new ConnectApi.WrappedValue();
        versionInput.value = version;
        ConnectApi.EinsteinPromptTemplateGenerationsInput request = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
        request.inputParams = new Map<String, ConnectApi.WrappedValue>{
            'Input:Locked_Facts' => lockedInput,
            'Input:Version' => versionInput
        };
        request.isPreview = false;
        request.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
        request.additionalConfig.applicationName = 'PromptBuilderPreview';
        ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response =
            ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate('Threshold_Request_Rewrite', request);
        if (response.generations == null || response.generations.isEmpty()) {
            return null;
        }
        return response.generations[0].text;
    }
}
