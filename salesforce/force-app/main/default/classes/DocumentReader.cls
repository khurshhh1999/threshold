/**
 * Gives the checker what each paper says. The checker never reads a paper
 * itself, only what a reader returns.
 *
 * SampleDocumentReader returns stored, made-up readings saved with the sample
 * households. In production this is where Salesforce's own document
 * extraction would plug in. That has not been chosen or tested here.
 *
 * An implementation must respect the running user's access: query in user
 * mode and return nothing for papers the user can't see.
 */
public interface DocumentReader {
    /** Papers and their readings for each packet Id the user can see. */
    Map<Id, List<DocumentModel.Paper>> readPapers(Set<Id> packetIds);
}
