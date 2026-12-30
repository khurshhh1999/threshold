/**
 * Agent action: write a request in plain English, Spanish or a short version.
 *
 * A Salesforce prompt template writes the words from facts Apex locked. Apex
 * checks the result, asks again when it fails, and returns only text that
 * passed. All model calls finish before any packet is held or saved, because
 * a slow call must not keep a record locked. Never approves or sends.
 * One result per input, in the same size and order.
 */
public with sharing class GenerateRequestRewrite {
    /** Each model call takes seconds, so one packet per call. Later positions are told to ask again. */
    public static final Integer MAX_PACKETS = 1;
    public static final Integer MAX_ATTEMPTS = 3;
    /** No new attempt starts after this long. It can't stop a call that is already running. */
    public static final Integer RETRY_WINDOW_MS = 10000;
    private static final String TEMPLATE_NAME = 'Threshold_Request_Rewrite';

    private static final String USE_TEMPLATE = ' Nothing was saved. You can use the original template.';
    public static final String TOO_MANY = 'Ask again with one packet at a time. No rewrite was made for this position.';
    public static final String NO_PERMISSION = 'You do not have permission to prepare a rewrite.' + USE_TEMPLATE;
    public static final String NO_TEMPLATE_PERMISSION = 'You do not have permission to run prompt templates. Ask an administrator for Prompt Template User.' + USE_TEMPLATE;
    public static final String BAD_VERSION = 'Choose plain, spanish or short. Nothing was saved.';
    public static final String NOTHING_NEEDED = 'Nothing needs to be asked of the household. Lead is reference only. There is nothing to approve.';
    public static final String SERVICE_FAILED = 'The writing service is unavailable, over its limit, or refused access.' + USE_TEMPLATE;
    public static final String NO_EDIT = 'You can see this packet but can\'t change it, so no rewrite was made. Ask for edit access to this packet.' + USE_TEMPLATE;
    public static final String NOT_PASSED = 'The writing service was asked, but no version passed the fact check.' + USE_TEMPLATE;
    public static final String NO_TEXT = 'The writing service returned no text.' + USE_TEMPLATE;

    /** The one line that calls the model. Tests replace this class, so no test makes a live call. */
    public virtual class DocumentPromptWriter {
        public virtual ConnectApi.EinsteinPromptTemplateGenerationsRepresentation generate(ConnectApi.EinsteinPromptTemplateGenerationsInput request) {
            return ConnectApi.EinsteinLLM.generateMessagesForPromptTemplate(TEMPLATE_NAME, request);
        }
    }

    @TestVisible
    private static DocumentPromptWriter writer = new DocumentPromptWriter();

    public class Input {
        @InvocableVariable(required=true label='Packet Id')
        public String packetId;
        @InvocableVariable(required=true label='Version' description='plain, spanish or short')
        public String version;
    }

    public class Output {
        @InvocableVariable
        public Boolean ok = false;
        @InvocableVariable
        public String errorMessage;
        @InvocableVariable
        public String reviewText;
        @InvocableVariable
        public String requestKey = '';
        @InvocableVariable
        public String approvalLine = '';
        @InvocableVariable
        public Integer generationCount = 0;
        @InvocableVariable
        public String checkFailures = '';
    }

    @InvocableMethod(
        label='Generate Request Rewrite'
        description='Writes plain, Spanish or short text through the prompt template and checks it before saving. One packet per call. Never approves or sends.'
        category='Threshold Documents'
    )
    public static List<Output> generate(List<Input> requests) {
        List<Output> results = new List<Output>();
        for (Integer i = 0; i < requests.size(); i++) {
            Output result = new Output();
            if (i >= MAX_PACKETS) {
                result.errorMessage = TOO_MANY;
            }
            results.add(result);
        }
        if (!requests.isEmpty()) {
            writeOne(requests[0], results[0]);
        }
        return results;
    }

    private static void writeOne(Input request, Output result) {
        if (!FeatureManagement.checkPermission(CheckRequestRewrite.PERMISSION)) {
            result.errorMessage = NO_PERMISSION;
            return;
        }
        if (!canRunTemplates()) {
            result.errorMessage = NO_TEMPLATE_PERMISSION;
            return;
        }
        String version = request == null || request.version == null ? '' : request.version.trim().toLowerCase();
        if (!DocumentRewrites.WRITTEN_VERSIONS.contains(version)) {
            result.errorMessage = BAD_VERSION;
            return;
        }
        DocumentService.Row row = DocumentService.checkRows(new List<String>{ request.packetId }, new SampleDocumentReader())[0];
        if (row.error != null) {
            result.errorMessage = row.error;
            return;
        }
        if (!DocumentWording.hasHouseholdRequest(row.result)) {
            result.errorMessage = NOTHING_NEEDED;
            return;
        }
        // Checked now, so no model call is spent on text that could not be saved.
        if (!PacketAccess.canEdit(row.packetId)) {
            result.errorMessage = NO_EDIT;
            return;
        }
        try {
            String passed = writeUntilItPasses(DocumentRewrites.locked(row.result, version), result);
            if (passed != null) {
                saveChecked(request.packetId, version, passed, result);
            }
        } catch (DocumentRewrites.RewriteException e) {
            result.errorMessage = e.getMessage();
        }
    }

    /** Text that passed the check, or null with the reason on the result. Each failure is given back to the template once. */
    private static String writeUntilItPasses(DocumentRewrites.Content content, Output result) {
        String failure = null;
        Long started = System.now().getTime();
        for (Integer attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
            if (attempt > 0 && System.now().getTime() - started > RETRY_WINDOW_MS) {
                break;
            }
            ConnectApi.EinsteinPromptTemplateGenerationsInput prompt = promptRequest(DocumentRewrites.promptFacts(content, failure), content.version);
            String text;
            result.generationCount++;
            try {
                text = DocumentRewrites.withTidyMarkers(firstText(writer.generate(prompt)));
            } catch (Exception e) {
                result.errorMessage = SERVICE_FAILED;
                return null;
            }
            if (String.isBlank(text)) {
                result.errorMessage = NO_TEXT;
                return null;
            }
            failure = DocumentRewrites.validate(content, text);
            if (failure == null) {
                return text;
            }
            result.checkFailures += 'Attempt ' + result.generationCount + ': ' + failure + '\n';
        }
        // The reasons stay in checkFailures, which the agent can't see. They can quote unchecked words.
        result.errorMessage = NOT_PASSED;
        return null;
    }

    /** All model calls have finished. This holds the packet, reads the facts again, checks again and saves. */
    private static void saveChecked(String packetId, String version, String text, Output result) {
        CheckRequestRewrite.Input written = new CheckRequestRewrite.Input();
        written.packetId = packetId;
        written.version = version;
        written.rewrittenText = text;
        CheckRequestRewrite.Output checked = CheckRequestRewrite.check(new List<CheckRequestRewrite.Input>{ written })[0];
        result.ok = checked.ok;
        result.errorMessage = checked.errorMessage;
        if (checked.checkFailure != null) {
            result.checkFailures += 'Before saving: ' + checked.checkFailure + '\n';
        }
        result.reviewText = checked.reviewText;
        result.requestKey = checked.requestKey;
        result.approvalLine = checked.approvalLine;
    }

    private static ConnectApi.EinsteinPromptTemplateGenerationsInput promptRequest(String facts, String version) {
        ConnectApi.WrappedValue factsValue = new ConnectApi.WrappedValue();
        factsValue.value = facts;
        ConnectApi.WrappedValue versionValue = new ConnectApi.WrappedValue();
        versionValue.value = version;

        ConnectApi.EinsteinPromptTemplateGenerationsInput prompt = new ConnectApi.EinsteinPromptTemplateGenerationsInput();
        prompt.inputParams = new Map<String, ConnectApi.WrappedValue>{
            'Input:Locked_Facts' => factsValue,
            'Input:Version' => versionValue
        };
        prompt.isPreview = false;
        // Left out, the platform asks for the language of the person signed in, which can contradict a Spanish request.
        prompt.outputLanguage = version == 'spanish' ? 'es_MX' : 'en_US';
        // Without this application name the service returned an internal error. See the README.
        prompt.additionalConfig = new ConnectApi.EinsteinLlmAdditionalConfigInput();
        prompt.additionalConfig.applicationName = 'PromptBuilderPreview';
        return prompt;
    }

    private static String firstText(ConnectApi.EinsteinPromptTemplateGenerationsRepresentation response) {
        if (response == null || response.generations == null || response.generations.isEmpty()) {
            return null;
        }
        return response.generations[0].text;
    }

    /** Whether this person has the standard Execute Prompt Templates permission. Reads permission setup only, no household data. */
    private static Boolean canRunTemplates() {
        List<PermissionSet> fromProfile = [
            SELECT Id
            FROM PermissionSet
            WHERE ProfileId = :UserInfo.getProfileId() AND PermissionsExecutePromptTemplates = TRUE
            WITH USER_MODE
            LIMIT 1
        ];
        List<PermissionSetAssignment> assigned = [
            SELECT Id
            FROM PermissionSetAssignment
            WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSet.PermissionsExecutePromptTemplates = TRUE
            WITH USER_MODE
            LIMIT 1
        ];
        return !fromProfile.isEmpty() || !assigned.isEmpty();
    }
}
