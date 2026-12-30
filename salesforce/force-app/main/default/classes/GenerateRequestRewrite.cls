/** Generates before taking locks or saving. Only checked household text is returned. */
public with sharing class GenerateRequestRewrite {
    public static final Integer MAX_PACKETS = 1;
    public static final Integer MAX_ATTEMPTS = 3;
    public static final Integer RETRY_WINDOW_MS = 10000;
    // Only this service call is replaced in unit tests. All surrounding logic runs.
    public virtual class DocumentPromptWriter {
        public virtual ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
            return ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate('Threshold_Request_Rewrite', request);
        }
    }
    private static ConnectApi.EinsteinPromptTemplateGenerationsInput promptRequest(String facts, String version) {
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
        return request;
    }
    private static String firstText(ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response) {
        if (response == null || response.generations == null || response.generations.isEmpty()) {
            return null;
        }
        return response.generations[0].text;
    }
    public static final String TOO_MANY = 'Ask again with one packet at a time. No rewrite was made for this position.';
    public static final String NO_TEMPLATE_PERMISSION = 'You do not have permission to run prompt templates. Ask an administrator for Prompt Template User. Nothing was saved. You can use the original template.';
    @TestVisible private static DocumentPromptWriter writer = new DocumentPromptWriter();

    public class Input {
        @InvocableVariable(required=true label='Packet Id') public String packetId;
        @InvocableVariable(required=true label='Version' description='plain, spanish or short') public String version;
    }
    public class Output {
        @InvocableVariable public Boolean ok;
        @InvocableVariable public String errorMessage;
        @InvocableVariable public String reviewText;
        @InvocableVariable public String requestKey;
        @InvocableVariable public String approvalLine;
        @InvocableVariable public Integer generationCount;
        @InvocableVariable public String checkFailures;
    }
    private static Output empty() {
        Output output = new Output();
        output.ok = false;
        output.requestKey = '';
        output.approvalLine = '';
        output.generationCount = 0;
        output.checkFailures = '';
        return output;
    }
    private static Boolean canRunTemplate() {
        Id userId = UserInfo.getUserId();
        Id profileId = UserInfo.getProfileId();
        // Setup access only. No household data is read by these permission queries.
        List<PermissionSet> profileSets = [
            SELECT Id FROM PermissionSet
            WHERE ProfileId = :profileId AND PermissionsExecutePromptTemplates = true
            WITH USER_MODE
        ];
        if (!profileSets.isEmpty()) {
            return true;
        }
        return ![
            SELECT Id FROM PermissionSetAssignment
            WHERE AssigneeId = :userId AND PermissionSet.PermissionsExecutePromptTemplates = true
            WITH USER_MODE LIMIT 1
        ].isEmpty();
    }
    @InvocableMethod(label='Generate Request Rewrite' description='Writes plain, Spanish or short text through the prompt template and checks it before saving. One packet per call. Never approves or sends.' category='Threshold Documents')
    public static List<Output> generate(List<Input> requests) {
        List<Output> outputs = new List<Output>();
        for (Integer i = 0; i < requests.size(); i++) {
            Output output = empty();
            if (i >= MAX_PACKETS) {
                output.errorMessage = TOO_MANY;
            }
            outputs.add(output);
        }
        if (requests.isEmpty()) {
            return outputs;
        }
        Output output = outputs[0];
        if (!FeatureManagement.checkPermission('Prepare_Document_Rewrites')) {
            output.errorMessage = 'You do not have permission to prepare a rewrite. Nothing was saved. You can use the original template.';
            return outputs;
        }
        if (!canRunTemplate()) {
            output.errorMessage = NO_TEMPLATE_PERMISSION;
            return outputs;
        }
        Input input = requests[0];
        if (input == null || !new Set<String>{'plain','spanish','short'}.contains(input.version)) {
            output.errorMessage = 'Choose plain, spanish or short. Nothing was saved.';
            return outputs;
        }
        List<DocumentService.Row> rows = DocumentService.checkRows(new List<String>{input.packetId}, new SampleDocumentReader());
        DocumentService.Row row = rows[0];
        if (row.error != null) {
            output.errorMessage = row.error;
            return outputs;
        }
        try {
            DocumentRewrites.Content content = DocumentRewrites.locked(row.result, input.version);
            if (content.items.isEmpty()) {
                output.errorMessage = 'Nothing needs to be asked of the household. Lead is reference only. There is nothing to approve.';
                return outputs;
            }
            String candidate;
            String failure;
            Long started = DateTime.now().getTime();
            for (Integer attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
                // Do not start another slow call. This is a retry guard, not a service timeout.
                if (attempt > 0 && DateTime.now().getTime() - started > RETRY_WINDOW_MS) {
                    break;
                }
                try {
                    ConnectApi.EinsteinPromptTemplateGenerationsInput request = promptRequest(DocumentRewrites.promptFacts(content, failure), input.version);
                    output.generationCount++;
                    candidate = firstText(writer.generate(request));
                } catch (Exception e) {
                    output.errorMessage = 'The writing service is unavailable, over its limit, or refused access. Nothing was saved. You can use the original template.';
                    return outputs;
                }
                if (String.isBlank(candidate)) {
                    output.errorMessage = 'The writing service returned no text. Nothing was saved. You can use the original template.';
                    return outputs;
                }
                failure = DocumentRewrites.validate(content, candidate);
                if (failure == null) {
                    break;
                }
                output.checkFailures += 'Attempt ' + output.generationCount + ': ' + failure + '\n';
            }
            if (failure != null) {
                output.errorMessage = 'No version passed the check. ' + failure + ' Nothing was saved. You can use the original template. Every locked fact is required.';
                return outputs;
            }
            // All model calls have finished. The helper now locks, rereads, checks and saves.
            CheckRequestRewrite.Input checkedInput = new CheckRequestRewrite.Input();
            checkedInput.packetId = input.packetId;
            checkedInput.version = input.version;
            checkedInput.rewrittenText = candidate;
            CheckRequestRewrite.Output checked = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{checkedInput})[0];
            output.ok = checked.ok;
            output.errorMessage = checked.errorMessage;
            output.reviewText = checked.reviewText;
            output.requestKey = checked.requestKey;
            output.approvalLine = checked.approvalLine;
        } catch (DocumentRewrites.RewriteException e) {
            output.errorMessage = e.getMessage();
        }
        return outputs;
    }
}
