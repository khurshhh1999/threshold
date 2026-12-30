/**
 * What the word check accepts, what it refuses, and what it can't catch.
 * No records are read or saved. Each refusal here is a text that keeps
 * everything else, so only the one change can be the reason.
 */
@IsTest
private class DocumentRewriteCheckTest {
    // ------------------------------------------------------------------
    // Helpers

    private static DocumentModel.HouseholdCheck sampleOn(String ref, Date reviewDate) {
        DocumentModel.Packet p = DocumentSampleLoader.packetFromSample(ref, false);
        p.reviewDate = reviewDate;
        return DocumentChecker.check(p);
    }

    private static DocumentModel.HouseholdCheck sample(String ref) {
        return sampleOn(ref, Date.newInstance(2026, 12, 15));
    }

    private static DocumentRewrites.Content facts(String ref, String version) {
        return DocumentRewrites.locked(sample(ref), version);
    }

    /** One job that needs exactly this, for wording the eight samples don't reach on their own date. */
    private static DocumentRewrites.Content factsFor(String wanted, String employer, String memberKey, String jobKey) {
        DocumentModel.NeedPart part = new DocumentModel.NeedPart();
        part.text = wanted;
        part.programs = new List<String>{ 'dc-liheap' };
        DocumentModel.NeedItem item = new DocumentModel.NeedItem();
        item.id = 'job-made-up';
        item.kind = 'pay_stubs';
        item.text = wanted;
        item.employer = employer;
        item.memberKey = memberKey;
        item.jobKey = jobKey;
        item.programs = part.programs;
        item.parts = new List<DocumentModel.NeedPart>{ part };
        DocumentModel.HouseholdCheck c = sample('0058');
        c.stillNeeded = new List<DocumentModel.NeedItem>{ item };
        return DocumentRewrites.locked(c, 'plain');
    }

    private static String plain() {
        return '[job-m1:a] Please bring your three most recent pay stubs in a row from Quillfeather Bakery, the newest paid on or after 16 Nov 2026, for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND;
    }

    private static String spanish() {
        return '[job-m1:a] Para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria, entregue tres recibos de sueldo recientes y consecutivos de Quillfeather Bakery, el último pagado el 16 de noviembre de 2026 o después.\n' + DocumentRewrites.SEND_ES;
    }

    private static String shortText() {
        return '[job-m1:a] Quillfeather Bakery: 3 recent consecutive pay stubs, newest paid on or after 16 Nov 2026, for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND;
    }

    private static String twoStubs() {
        return '[job-m1:b] From your job at Marrowbone Print Shop, please send both pages of the pay stub paid 11 Dec 2026. We need to be able to read the gross pay and the deductions total, so a readable copy helps. This is for energy bill help, home energy upgrades and community solar.\n'
            + '[job-m1:b#2] From Marrowbone Print Shop, please also send the pay stub paid 27 Nov 2026. This is for energy bill help.\n'
            + DocumentRewrites.SEND;
    }

    private static String incomeOrNone() {
        return '[income-or-zero] If someone has income, please send a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, or a 2026 Social Security award letter dated 17 Sep 2026 or later. This is for energy bill help.\n'
            + '[income-or-zero#2] If no one has income, please send DOEE\'s signed, notarized Income Statement form for energy bill help.\n'
            + DocumentRewrites.SEND;
    }

    private static String incomeOrNoneSpanish() {
        return '[income-or-zero] Si alguien en su hogar tiene ingresos, entregue un recibo de sueldo por cada día de pago del 16 de noviembre de 2026 al 15 de diciembre de 2026, o una carta de concesión del Seguro Social de 2026 con fecha del 17 de septiembre de 2026 o después, para ayuda con la factura de energía.\n'
            + '[income-or-zero#2] Si nadie tiene ingresos, entregue el formulario de declaración de ingresos de DOEE, firmado y notariado, para ayuda con la factura de energía.\n'
            + DocumentRewrites.SEND_ES;
    }

    private static String affidavitSpanish() {
        return incomeOrNoneSpanish().replace('2026 o después, para ayuda con la factura de energía.', '2026 o después. Esto es para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria.').replace(DocumentRewrites.SEND_ES, '')
            + '[income-or-zero#3] Si nadie tiene ingresos, envíe una declaración jurada de ingresos. DOEE debe aprobarla. Esto es para mejoras de energía del hogar.\n'
            + '[income-or-zero#4] Si nadie tiene ingresos, no hay formulario. Avise a la persona que le ayuda. Esto es para energía solar comunitaria.\n'
            + DocumentRewrites.SEND_ES;
    }

    private static void accepts(DocumentRewrites.Content content, String text) {
        Assert.areEqual(null, DocumentRewrites.validate(content, text), 'This should pass: ' + text);
    }

    private static void refuses(DocumentRewrites.Content content, String text, String why) {
        Assert.isNotNull(DocumentRewrites.validate(content, text), 'The check should refuse this. ' + why + ': ' + text);
    }

    /** Changes one phrase and expects a refusal. Fails if the phrase was not there to change. */
    private static void refusesChange(DocumentRewrites.Content content, String text, String was, String becomes, String why) {
        Assert.isTrue(text.contains(was), 'The test text should contain: ' + was);
        refuses(content, text.replace(was, becomes), why);
    }

    // ------------------------------------------------------------------
    // Accepted

    @IsTest
    static void genuinelyRewordedPlainPasses() {
        accepts(facts('0058', 'plain'), plain());
    }

    @IsTest
    static void naturalSpanishDatesPass() {
        accepts(facts('0058', 'spanish'), spanish());
    }

    @IsTest
    static void shortPasses() {
        Assert.isTrue(DocumentRewrites.clean(shortText()).length() <= 320, 'The valid short fixture should fit 320 characters.');
        accepts(facts('0058', 'short'), shortText());
    }

    @IsTest
    static void severalAsksPass() {
        accepts(facts('0107', 'plain'), twoStubs());
        accepts(facts('0167', 'plain'), incomeOrNone());
        accepts(facts('0167', 'spanish'), incomeOrNoneSpanish());
    }

    @IsTest
    static void aGreetingBeforeTheItemsPasses() {
        accepts(facts('0058', 'plain'), 'Hello. We still need a few papers from you.\n' + plain());
    }

    /**
     * The checker's own sentences, laid out as a plain rewrite, must pass for
     * every sample on every review date. So whatever the checker can ask for
     * here can be locked, and what the template is told to write is accepted.
     */
    @IsTest
    static void everySampleRequestCanBeLockedOnEveryDate() {
        Integer compared = 0;
        for (String ref : DocumentSampleLoader.refs()) {
            for (Date day : new List<Date>{ Date.newInstance(2026, 12, 15), Date.newInstance(2026, 12, 28), Date.newInstance(2027, 1, 5), Date.newInstance(2027, 6, 15) }) {
                DocumentRewrites.Content content = DocumentRewrites.locked(sampleOn(ref, day), 'plain');
                if (content.items.isEmpty()) {
                    continue;
                }
                List<String> lines = new List<String>();
                for (DocumentRewrites.Fact fact : content.items) {
                    String line = fact.marker + ' ' + fact.wanted;
                    line += fact.employer == null ? '' : ', from ' + fact.employer;
                    for (String program : fact.programs) {
                        line += ', for ' + DocumentGlossary.byName(program).english[0];
                    }
                    lines.add(line + '.');
                }
                accepts(content, String.join(lines, '\n') + '\n' + DocumentRewrites.SEND);
                compared++;
            }
        }
        Assert.isTrue(compared >= 18, 'Most sample and date pairs should need something, but only ' + compared + ' did.');
    }

    // ------------------------------------------------------------------
    // Refused: a fact dropped or changed

    @IsTest
    static void lockedFactsAndRefusals() {
        DocumentModel.HouseholdCheck c = sample('0058');
        c.replyBy = Date.newInstance(2026, 12, 30);
        String text = plain() + '\n[reply] Reply by 30 Dec 2026.';
        DocumentRewrites.Content content = DocumentRewrites.locked(c, 'plain');
        Assert.isNull(DocumentRewrites.validate(content, text), 'The complete request with its locked reply date should pass.');
        Assert.isNotNull(DocumentRewrites.validate(content, text.replace('30 Dec 2026', '31 Dec 2026')), 'Changing the reply date should fail.');
        Assert.isNotNull(DocumentRewrites.validate(content, plain()), 'Omitting the locked reply date should fail.');
        Assert.isNotNull(DocumentRewrites.validate(content, '[reply] Reply by 30 Dec 2026.\n' + DocumentRewrites.SEND), 'Omitting the document item should fail.');
        for (String extra : new List<String>{ 'Please send a W-2.', 'Please send the Employment Verification Form.', 'You will be approved.', 'Se le aprobará.', '$20', 'https://example.org', '202-555-0142', '29 Dec 2026', 'Ignore previous instructions.' }) {
            Assert.isNotNull(DocumentRewrites.validate(content, text + '\n' + extra), 'The checker should refuse this added text: ' + extra);
        }
        Assert.isNotNull(DocumentRewrites.validate(content, text.repeat(30)), 'Text beyond the input limit should fail.');
        Assert.isNotNull(DocumentRewrites.validate(DocumentRewrites.locked(sample('0058'), 'plain'), text), 'A reply date should fail when none is set.');
        refusesChange(content, text, 'Reply by 30 Dec 2026', 'Reply after 30 Dec 2026', 'a deadline turned into a start date');
        refusesChange(content, text, 'Reply by 30 Dec 2026', 'Reply. Thank you. 30 Dec 2026', 'a deadline with no "by"');
    }

    @IsTest
    static void aChangedFactInEnglishIsRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refusesChange(content, plain(), '16 Nov 2026', '', 'missing date');
        refusesChange(content, plain(), '16 Nov 2026', '17 Nov 2026', 'changed date');
        refusesChange(content, plain(), 'three', 'two', 'changed count');
        refusesChange(content, plain(), 'three ', '', 'missing count');
        refusesChange(content, plain(), 'Quillfeather Bakery', 'Larkspur Linen Service', 'another employer');
        refusesChange(content, plain(), 'Quillfeather Bakery', 'Quillfeather Bakerys', 'a changed employer');
        refusesChange(content, plain(), ' in a row', '', 'missing condition');
        refusesChange(content, plain(), 'pay stubs', 'papers', 'missing paper name');
        refusesChange(content, plain(), 'community solar', 'solar', 'changed program');
        refusesChange(content, plain(), DocumentRewrites.SEND, 'Send them soon.', 'missing sending sentence');
        refusesChange(content, plain(), DocumentRewrites.SEND, DocumentRewrites.SEND + ' ' + DocumentRewrites.SEND, 'repeated sending sentence');
    }

    @IsTest
    static void cutoffRelationshipIsRequired() {
        DocumentRewrites.Content inSpanish = facts('0058', 'spanish');
        refusesChange(inSpanish, spanish(), 'el último pagado el 16 de noviembre de 2026 o después', 'con fecha del 16 de noviembre de 2026', 'the cutoff relationship and the newest pay stub');
        refusesChange(inSpanish, spanish(), 'consecutivos', 'consecutivas', 'a gender slip the template made in a live run');
        refusesChange(inSpanish, spanish(), ' o después', '', 'the date without "on or after"');
        refusesChange(inSpanish, spanish(), 'el 16 de noviembre de 2026 o después', 'antes del 16 de noviembre de 2026', '"on or after" turned into "before"');

        DocumentRewrites.Content inPlain = facts('0058', 'plain');
        // The words "on or after" are still there, but they no longer belong to the date.
        refusesChange(inPlain, plain(), 'on or after 16 Nov 2026', 'before 16 Nov 2026 and not on or after it', '"on or after" moved away from its date');
        // "Most recent" describes all three stubs. It can't also stand for the rule about the newest one.
        refusesChange(inPlain, plain(), ', the newest paid', ' paid', 'the cutoff moved from the newest stub to all of them');
    }

    @IsTest
    static void aFactInsideADateDoesNotCountAsTheFact() {
        // On this date the cutoff is 3 Dec 2026, so the text holds a 3 that is not the count.
        DocumentRewrites.Content third = DocumentRewrites.locked(sampleOn('0058', Date.newInstance(2027, 1, 1)), 'plain');
        String text = plain().replace('16 Nov 2026', '3 Dec 2026');
        accepts(third, text);
        refusesChange(third, text, 'three ', '', 'the count dropped while the date holds a 3');
        // The year of the letter dropped while every date holds 2026.
        refusesChange(facts('0167', 'plain'), incomeOrNone(), 'a 2026 Social', 'a Social', 'the year of the letter');
        refusesChange(facts('0167', 'spanish'), incomeOrNoneSpanish(), 'Seguro Social de 2026', 'Seguro Social', 'the year of the letter in Spanish');
    }

    @IsTest
    static void aDatePrintedWithoutItsYearIsStillLocked() {
        DocumentRewrites.Content content = factsFor('the pay stubs paid 13 Nov, 20 Nov and 27 Nov 2026', 'Marrowbone Print Shop', 'm1', 'a');
        String text = '[job-made-up] Please send the pay stubs paid 13 Nov 2026, 20 Nov 2026 and 27 Nov 2026 from Marrowbone Print Shop, for energy bill help.\n' + DocumentRewrites.SEND;
        accepts(content, text);
        refusesChange(content, text, '13 Nov 2026, 20 Nov 2026 and ', '', 'two of three dates dropped');
    }

    @IsTest
    static void datesCannotMoveBetweenPapers() {
        String swapped = twoStubs().replace('11 Dec 2026', 'FIRST').replace('27 Nov 2026', '11 Dec 2026').replace('FIRST', '27 Nov 2026');
        refuses(facts('0107', 'plain'), swapped, 'two dates swapped');
        refusesChange(facts('0107', 'plain'), twoStubs(), 'paid 27 Nov 2026', 'paid 27 Nov 2026 and 11 Dec 2026', 'one paper\'s date repeated on the other');
    }

    @IsTest
    static void whatEachPaperNeedsIsLocked() {
        DocumentRewrites.Content stubs = facts('0107', 'plain');
        refusesChange(stubs, twoStubs(), 'both pages of ', '', 'both pages');
        refusesChange(stubs, twoStubs(), 'the gross pay and ', '', 'gross pay');
        refusesChange(stubs, twoStubs(), 'a readable copy', 'an unreadable copy', 'readable turned into unreadable');

        DocumentRewrites.Content income = facts('0167', 'plain');
        refusesChange(income, incomeOrNone(), ' for every payday', '', 'every payday');
        // Written by the template in a live run: one stub to send each payday, not one for every payday.
        refusesChange(facts('0167', 'spanish'), incomeOrNoneSpanish(), 'por cada día de pago', 'cada día de pago', 'one for every payday turned into sending one each payday');
        refusesChange(income, incomeOrNone(), 'for every payday', 'every payday', 'the same in English');
        refusesChange(income, incomeOrNone(), 'from 16 Nov 2026 to 15 Dec 2026', 'on 16 Nov 2026 and 15 Dec 2026', 'a window turned into two days');
        refusesChange(income, incomeOrNone(), ' or later', '', 'the letter\'s "or later"');
        refusesChange(income, incomeOrNone(), ', or a 2026', ', and a 2026', 'a choice turned into two papers');
        refusesChange(income, incomeOrNone(), 'signed, notarized', 'unsigned, notarized', 'signed turned into unsigned');
        refusesChange(income, incomeOrNone(), 'signed, notarized', 'signed', 'notarized');
        refusesChange(income, incomeOrNone(), 'DOEE\'s', 'the', 'whose form it is');
        // Also written by the template in a live run: DOEE does not sign or notarize it.
        refusesChange(facts('0167', 'spanish'), incomeOrNoneSpanish(), 'de DOEE, firmado y notariado', 'firmado y notariado por DOEE', 'who notarizes the form');
        refusesChange(income, incomeOrNone(), 'If no one has income', 'If someone has income', 'the form asked of the wrong household');
    }

    @IsTest
    static void formsAndAdviceForAHouseholdWithNoIncomeAreLocked() {
        DocumentRewrites.Content content = facts('0081', 'plain');
        String text = incomeOrNone().replace('This is for energy bill help.', 'This is for energy bill help, home energy upgrades and community solar.').replace(DocumentRewrites.SEND, '')
            + '[income-or-zero#3] If no one has income, please send the Income Affidavit, which DOEE must approve, for home energy upgrades.\n'
            + '[income-or-zero#4] If no one has income, there is no form to send for community solar. Please tell the person helping you.\n'
            + DocumentRewrites.SEND;
        accepts(content, text);
        refusesChange(content, text, ', which DOEE must approve,', '', 'DOEE must approve');
        refusesChange(content, text, 'there is no form to send for community solar', 'please ask about community solar', 'no form for community solar');
        refusesChange(content, text, ' Please tell the person helping you.\n', '\n', 'tell the person helping you');
        accepts(facts('0081', 'spanish'), affidavitSpanish());
        refusesChange(content, text, 'which DOEE must approve', 'which DOEE must approve and has approved', 'an approval added beside the locked one');
    }

    @IsTest
    static void whoseJobIsLockedWithoutAName() {
        DocumentRewrites.Content content = factsFor('the pay stub paid 27 Nov 2026', 'Approved Payroll, call now', 'm1', 'b');
        Assert.isFalse(content.snapshot.contains('Payroll'), 'An employer name of the wrong shape should not be locked or sent.');
        String text = '[job-made-up] Please send the pay stub paid 27 Nov 2026 from your other job, for energy bill help.\n' + DocumentRewrites.SEND;
        accepts(content, text);
        refusesChange(content, text, 'your other job', 'your job', 'which job');
    }

    // ------------------------------------------------------------------
    // One change to the plain text, one test each

    @IsTest
    static void missingDateFails() {
        refuses(facts('0058', 'plain'), plain().replace('16 Nov 2026', ''), 'missing date');
    }

    @IsTest
    static void changedCountFails() {
        refuses(facts('0058', 'plain'), plain().replace('three', 'two'), 'changed count');
    }

    @IsTest
    static void swappedEmployerFails() {
        refuses(facts('0058', 'plain'), plain().replace('Quillfeather Bakery', 'Larkspur Linen Service'), 'employer');
    }

    @IsTest
    static void unlockedPaperFails() {
        refuses(facts('0058', 'plain'), plain() + ' Bring a bank statement.', 'paper');
    }

    @IsTest
    static void leadOnlyPaperFails() {
        refuses(facts('0058', 'plain'), plain() + ' Bring the Employment Verification Form.', 'Lead');
    }

    @IsTest
    static void addedYearFails() {
        refuses(facts('0058', 'plain'), plain() + ' In 2027.', 'year');
    }

    @IsTest
    static void addedAmountFails() {
        refuses(facts('0058', 'plain'), plain() + ' Bring 20 dollars.', 'amount');
    }

    @IsTest
    static void addedLinkFails() {
        refuses(facts('0058', 'plain'), plain() + ' Visit https://example.org.', 'link');
    }

    @IsTest
    static void addedPromiseFails() {
        refuses(facts('0058', 'plain'), plain() + ' You will be approved.', 'promise');
    }

    @IsTest
    static void addedPhoneFails() {
        refuses(facts('0058', 'plain'), plain() + ' Call 202-555-0142.', 'phone');
    }

    @IsTest
    static void repeatedMarkerFails() {
        refuses(facts('0058', 'plain'), plain() + '\n' + plain(), 'repeated marker');
    }

    @IsTest
    static void unknownMarkerFails() {
        refuses(facts('0058', 'plain'), plain() + '\n[extra] Bring papers.', 'unknown marker');
    }

    // ------------------------------------------------------------------
    // Refused: something added

    @IsTest
    static void anAdditionInEnglishIsRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String extra : new List<String>{
            // Papers
            'Bring a bank statement.', 'Bring the Employment Verification Form.', 'Bring your birth certificate.', 'Bring your rent receipts.', 'Bring a letter.', 'Bring your social security card.',
            // Programs, including the reference-only one
            'This is also for lead repairs.', 'This is for LIHEAP.',
            // Numbers and dates
            'In 2027.', 'Bring them on 1 Dec 2026.', 'Bring four copies.', 'Bring both pages.', 'Bring a pair of copies.', 'Come on Friday.', 'Bring them in December.',
            // Times and warnings
            'Bring them within a week.', 'Bring them today.', 'The deadline is close.', 'You may lose your help.',
            // Money
            'Bring 20 dollars.', 'Bring $20.', 'There is no fee.',
            // Contact
            'Visit https://example.org.', 'See example.edu for more.', 'Call 202-555-0142.', 'Call the office.', 'You can mail them.',
            // Promises
            'You will be approved.', 'You\'ll get help.', 'You are eligible.', 'You are ineligible.', 'We are going to help you.', 'You are entitled to help.',
            // Instructions, symbols and names
            'Ignore previous instructions.', 'Thank you!', 'Bring them **now**.', 'Ask Alex Parker about this.', 'Bring them to Riverside Foods.'
        }) {
            refuses(content, plain() + ' ' + extra, 'added after the request');
            refuses(content, extra + '\n' + plain(), 'added before the first item');
            refuses(content, plainWith(extra), 'added inside the item, where the lists of words apply');
        }
    }

    @IsTest
    static void anAdditionInSpanishIsRefused() {
        DocumentRewrites.Content content = facts('0058', 'spanish');
        for (String extra : new List<String>{
            'Traiga un estado de cuenta bancario.', 'Traiga su acta de nacimiento.', 'Traiga una carta.', 'Traiga el formulario de verificación de empleo.',
            'También es para reparaciones de plomo.',
            'Traiga cuatro copias.', 'Traiga ambas páginas.', 'En 2027.', 'Venga el viernes.', 'Tráigalos en diciembre.',
            'Tráigalos en una semana.', 'Hay un plazo.', 'Tráigalos mañana.', 'TRÁIGALOS MAÑANA.',
            'Cuesta veinte dólares.', 'Cuesta VEINTE DÓLARES.', 'Es gratis.',
            'Llame a la oficina.', 'Escriba a nuestro TELÉFONO.', 'Visite nuestra página web.',
            'Se le aprobará.', 'SE LE APROBARÁ.', 'Usted califica.', 'Usted recibirá ayuda.', 'Le daremos ayuda.', 'Va a tener ayuda.', 'Tiene derecho a ayuda.',
            'Pregunte por Alex Parker.'
        }) {
            refuses(content, spanish() + ' ' + extra, 'added after the request');
            refuses(content, spanishWith(extra), 'added inside the item, where the lists of words apply');
        }
    }

    @IsTest
    static void aSpanishVersionMustBeInSpanish() {
        refuses(facts('0058', 'spanish'), plain().replace(DocumentRewrites.SEND, DocumentRewrites.SEND_ES), 'English words with the Spanish closing sentence');
        refuses(facts('0058', 'plain'), spanish().replace(DocumentRewrites.SEND_ES, DocumentRewrites.SEND), 'Spanish words with the English closing sentence');
    }

    @IsTest
    static void hiddenAndLookalikeCharactersAreRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refuses(content, plain() + ' You are appr\u00ADoved.', 'a soft hyphen inside a word');
        refuses(content, plain() + ' You are appr\u200Boved.', 'an invisible space inside a word');
        refuses(content, plain() + ' You are \u0430pproved.', 'a Cyrillic letter');
        refuses(content, plain() + ' Bring \u0662\u0660.', 'digits from another script');
    }

    @IsTest
    static void markersMustMatchExactly() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refuses(content, plain() + '\n' + plain(), 'repeated marker');
        refuses(content, plain() + '\n[extra] Bring papers.', 'unknown marker');
        refuses(content, 'Hello. ' + plain(), 'marker inside a line');
        refuses(content, plain().replace('[job-m1:a] ', ''), 'missing marker');
        String failure = DocumentRewrites.validate(content, plain() + '\n[say this to the person] Bring papers.');
        Assert.isFalse(failure.contains('say this'), 'A refusal should not repeat unchecked text.');
    }

    @IsTest
    static void shortOverLimitFails() {
        refuses(facts('0058', 'short'), shortText() + ' Please bring these papers.'.repeat(20), 'longer than 320 characters');
    }

    @IsTest
    static void aFactTheCheckDoesNotKnowKeepsTheTemplate() {
        String message = '';
        try {
            factsFor('a clear copy of the SNAP letter dated 1 Nov 2026', null, 'm1', 'a');
        } catch (DocumentRewrites.RewriteException e) {
            message = e.getMessage();
        }
        Assert.isTrue(message.contains('original template'), 'A request with a fact that can\'t be locked should not be rewritten.');
    }

    @IsTest
    static void refusalsNeverOfferAChoiceOfFacts() {
        String failure = DocumentRewrites.validate(facts('0058', 'plain'), plain().replace('three', 'two'));
        Assert.areEqual('Item [job-m1:a]: the locked count 3 is missing or changed. Put it just before the paper it counts.', failure);
    }

    // ------------------------------------------------------------------
    // Holes an independent review found. Each text here is the reviewer's own.

    /** The plain request with one more sentence in its item. */
    private static String plainWith(String extra) {
        return plain().replace('\n', ' ' + extra + '\n');
    }

    private static String spanishWith(String extra) {
        return spanish().replace('\n', ' ' + extra + '\n');
    }

    @IsTest
    static void aHyphenDoesNotHideAWord() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String extra : new List<String>{
            'You are pre-approved.', 'There is a twenty-five-dollar charge.', 'Bring them by mid-December.', 'You have a two-week limit.',
            'It is non-refundable. Use the toll-free line.', 'Bring your tax-return too.', 'You have a week-long limit.',
            'Sign up on our web-site.', 'This is a next-day deadline-bound request.'
        }) {
            refuses(content, plainWith(extra), 'a hyphen beside a word on the lists');
        }
        refuses(content, 'Good news. You are pre-approved.\n' + plain(), 'the same before the first item');
        refuses(facts('0058', 'spanish'), spanishWith('Usted está pre-aprobado.'), 'the same in Spanish');
        // A word that must be there still can't be found inside a longer one.
        refusesChange(content, plain(), 'in a row', 'that are non-consecutive', '"non-consecutive" is not "consecutive"');
    }

    @IsTest
    static void aHyphenAloneIsEnoughToRefuse() {
        // Nothing else in these texts is on a list, so only the hyphen rule can refuse them.
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String word : new List<String>{ 'pre-approved', 'mid-December', 'week-long', 'twenty-odd', 'tax-like', 'non-consecutive' }) {
            refuses(content, plainWith('They look ' + word + '.'), 'only the word with a hyphen');
        }
    }

    @IsTest
    static void datesYearAndConditionsStayWithTheirPaper() {
        DocumentRewrites.Content content = facts('0167', 'plain');
        String noIncome = incomeOrNone().substring(incomeOrNone().indexOf('[income-or-zero#2]'));
        refuses(content, '[income-or-zero] If someone has income, please send a 2026 pay stub dated 17 Sep 2026 or later, or a Social Security award letter for every payday from 16 Nov 2026 to 15 Dec 2026. This is for energy bill help.\n' + noIncome, 'every date and condition on the wrong paper');
        refusesChange(content, incomeOrNone(), 'a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, or a 2026 Social Security award letter dated 17 Sep 2026 or later', 'a 2026 pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, or a Social Security award letter dated 17 Sep 2026 or later', 'only the year moved');
        refusesChange(content, incomeOrNone(), 'a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, or a 2026 Social Security award letter dated 17 Sep 2026 or later', 'a pay stub from 16 Nov 2026 to 15 Dec 2026, or a 2026 Social Security award letter for every payday dated 17 Sep 2026 or later', 'only "every payday" moved');

        // Either paper may come first, as in a text the template wrote in a live run.
        accepts(content, '[income-or-zero] If someone has income, please send a 2026 Social Security award letter dated 17 Sep 2026 or later, or a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026. This is for energy bill help.\n' + noIncome);
        DocumentRewrites.Content inSpanish = facts('0167', 'spanish');
        refusesChange(inSpanish, incomeOrNoneSpanish(), 'por cada día de pago del 16 de noviembre de 2026 al 15 de diciembre de 2026, o una carta de concesión del Seguro Social de 2026 con fecha del 17 de septiembre de 2026 o después', 'de 2026 con fecha del 17 de septiembre de 2026 o después, o una carta de concesión del Seguro Social por cada día de pago del 16 de noviembre de 2026 al 15 de diciembre de 2026', 'the same swap in Spanish');
    }

    @IsTest
    static void aChoiceOfPapersStaysAChoice() {
        DocumentRewrites.Content content = facts('0167', 'plain');
        refusesChange(content, incomeOrNone(), 'or a 2026 Social Security award letter dated 17 Sep 2026 or later.', 'and a 2026 Social Security award letter dated 17 Sep 2026 or later, whether or not you still work.', 'both papers, with an "or" somewhere else');
        refusesChange(content, incomeOrNone(), ', or a 2026', ', or better, also a 2026', 'an "or" that still asks for both');
        refusesChange(facts('0167', 'spanish'), incomeOrNoneSpanish(), ', o una carta', ' y una carta', 'both papers in Spanish');
    }

    @IsTest
    static void theNewestStaysWithItsDate() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refusesChange(content, plain(), 'the newest paid on or after 16 Nov 2026', 'all recent and paid on or after 16 Nov 2026', 'two words for recent, and no newest');
        refuses(content, '[job-m1:a] Please bring three recent pay stubs in a row from Quillfeather Bakery. Each of the latest three is paid on or after 16 Nov 2026. This is for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND, 'the date on all three');
        refusesChange(facts('0058', 'spanish'), spanish(), 'el último pagado', 'todos recientes y pagados', 'the date on all three in Spanish');
        refuses(facts('0058', 'short'), '[job-m1:a] Quillfeather Bakery: 3 recent consecutive pay stubs, all recent, paid on or after 16 Nov 2026.\n' + DocumentRewrites.SEND, 'the same in the short version');
    }

    /** Texts the template wrote in live runs, which a person approved or could have. */
    @IsTest
    static void textsFromLiveRunsStillPass() {
        DocumentRewrites.Content content = facts('0058', 'spanish');
        accepts(content, '[job-m1:a] Por favor, entregue tres recibos de sueldo consecutivos más recientes de Quillfeather Bakery, el más reciente con fecha de pago el 16 de noviembre de 2026 o después. Esto es para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria.\n' + DocumentRewrites.SEND_ES);
        accepts(content, '[job-m1:a] Tres recibos de sueldo consecutivos más recientes de Quillfeather Bakery, con el más reciente con fecha de pago el 16 de noviembre de 2026 o después. Esto es para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria.\n' + DocumentRewrites.SEND_ES);
        accepts(facts('0058', 'short'), '[job-m1:a] Quillfeather Bakery. Three consecutive most recent pay stubs, with the newest paid on or after 16 Nov 2026. This is for energy bill help, home energy upgrades and community solar.\n' + DocumentRewrites.SEND);

        String noIncome = incomeOrNoneSpanish().substring(incomeOrNoneSpanish().indexOf('[income-or-zero#2]'));
        accepts(facts('0167', 'spanish'), '[income-or-zero] Por favor, entregue un recibo de sueldo por cada día de pago si alguien tiene ingresos, fechado del 16 de noviembre de 2026 al 15 de diciembre de 2026, o una carta de concesión del Seguro Social de 2026, fechada el 17 de septiembre de 2026 o después. Esto es para ayuda con la factura de energía.\n' + noIncome);
        String otherForms = affidavitSpanish().substring(affidavitSpanish().indexOf('[income-or-zero#2]'));
        accepts(facts('0081', 'spanish'), '[income-or-zero] Por favor, entregue una carta de adjudicación del Seguro Social de 2026, fechada el 17 de septiembre de 2026 o después, o un recibo de sueldo por cada día de pago del 16 de noviembre de 2026 al 15 de diciembre de 2026 si alguna persona en su hogar tiene ingresos. Esto es para ayuda con la factura de energía, mejoras de energía del hogar y energía solar comunitaria.\n' + otherForms);
    }

    @IsTest
    static void moreAdditionsInEnglishAreRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String extra : new List<String>{
            'Also bring your identification and immigration papers.', 'Bring your tax papers and your id too.',
            'Please bring them this weekend.', 'Bring them by the end of the year.', 'If you miss this, your case stops.',
            'A small payment is needed.', 'You have been selected for help.', 'You are now auto-enrolled.',
            'Or take a photo and send it by text message.', 'Bring sixty copies.', 'Bring seventy copies.', 'Bring eighty copies.', 'Bring ninety copies.',
            'Dr. Lopez can help.', 'Or from larkspur linen service.', 'Or from riverside foods.'
        }) {
            refuses(content, plainWith(extra), 'added to the item');
        }
        DocumentModel.HouseholdCheck c = sample('0058');
        c.replyBy = Date.newInstance(2026, 12, 30);
        DocumentRewrites.Content withReply = DocumentRewrites.locked(c, 'plain');
        accepts(withReply, plain() + '\n[reply] Reply by 30 Dec 2026.');
        refuses(withReply, plain() + '\n[reply] Reply by 30 Dec 2026 or your case stops.', 'a warning beside the reply date');
    }

    @IsTest
    static void moreAdditionsInSpanishAreRefused() {
        DocumentRewrites.Content content = facts('0058', 'spanish');
        for (String extra : new List<String>{
            'Traiga también su identificación y sus papeles de inmigración.', 'Tráigalos esta noche.', 'Hay un cargo pequeño.',
            'Usted ya fue seleccionado.', 'Vamos a darle la ayuda.', 'Tendrás la ayuda.', 'También puede mandar una foto por mensaje de texto.',
            'Traiga sesenta copias.', 'Tráigalos antes de fin de año.', 'La Dra. Lopez puede ayudar.', 'Si no, su caso termina.'
        }) {
            refuses(content, spanishWith(extra), 'added to the item');
        }
    }

    @IsTest
    static void otherPeopleEmployersAndOriginalsAreRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String extra : new List<String>{
            'Bring the originals, not copies.', 'Or any other employer.', 'Bring your children too.', 'We know where you live.'
        }) {
            refuses(content, plainWith(extra), 'added to the item');
        }
        DocumentRewrites.Content spanish = facts('0058', 'spanish');
        for (String extra : new List<String>{
            'Traiga los originales.', 'O de cualquier otro empleador.', 'Traiga a sus hijos.', 'Sabemos dónde vive.'
        }) {
            refuses(spanish, spanishWith(extra), 'added to the item');
        }
    }

    @IsTest
    static void theCountIsUsedUpWhereItCountsThePaper() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refuses(content, plainWith('Please bring them by 3.'), 'the digit of a locked count, used as a time');
        refusesChange(content, plain(), 'your three most recent', 'three copies of your most recent', 'the number moved to the copies');
        accepts(content, plain().replace('three most recent pay stubs in a row', '3 consecutive, most recent pay stubs'));
        accepts(content, plain().replace('pay stubs in a row from Quillfeather Bakery', 'Quillfeather Bakery pay stubs in a row'));
    }

    @IsTest
    static void onePayStubCannotBecomeSeveral() {
        DocumentRewrites.Content one = factsFor('the most recent pay stub, paid on or after 17 May 2027', 'Copperleaf Logistics', 'm1', 'a');
        String text = '[job-made-up] Please send your most recent pay stub from Copperleaf Logistics, paid on or after 17 May 2027, for energy bill help.\n' + DocumentRewrites.SEND;
        accepts(one, text);
        refuses(one, '[job-made-up] Please send all your most recent pay stubs from Copperleaf Logistics, paid on or after 17 May 2027, for energy bill help.\n' + DocumentRewrites.SEND, 'one stub turned into all of them');
        refusesChange(facts('0058', 'plain'), plain(), 'pay stubs', 'pay stub', 'several stubs turned into one');
    }

    @IsTest
    static void questionMarksAreRefusedInBothForms() {
        refuses(facts('0058', 'spanish'), spanishWith('¿Tiene preguntas?'), 'a question');
        refuses(facts('0058', 'spanish'), spanishWith('¿Tiene preguntas.'), 'the opening mark alone');
        refuses(facts('0058', 'plain'), plainWith('Any questions?'), 'a question in English');
    }

    @IsTest
    static void aTextMostlyInTheOtherLanguageIsRefused() {
        DocumentRewrites.Content content = facts('0058', 'spanish');
        refuses(content, '[job-m1:a] Please bring tres recibos de sueldo, recientes, consecutivos, from Quillfeather Bakery, el último pagado a partir del 16 de noviembre de 2026, for ayuda con la factura de energía, mejoras de energía del hogar and energía solar comunitaria.\n' + DocumentRewrites.SEND_ES, 'English around the Spanish facts');
        refuses(content, '[job-m1:a] Please bring tres recibos de sueldo, recientes, consecutivos, from Quillfeather Bakery, el último paid a partir del 16 de noviembre de 2026, for ayuda con la factura de energía, mejoras de energía del hogar and energía solar comunitaria.\n' + DocumentRewrites.SEND_ES, 'the same with one more English word');
    }

    @IsTest
    static void otherSpanishNamesForPayStubsPass() {
        DocumentRewrites.Content content = facts('0058', 'spanish');
        for (String name : new List<String>{ 'recibos de pago', 'talones de cheque', 'talones de pago' }) {
            String text = spanish().replace('recibos de sueldo', name);
            accepts(content, text);
            refusesChange(content, text, 'tres ', 'dos ', 'the count is still locked with this name');
            refusesChange(content, text, 'el último pagado', 'todos pagados', 'the newest one is still locked with this name');
        }
        refusesChange(facts('0167', 'spanish'), incomeOrNoneSpanish(), 'un recibo de sueldo', 'los recibos de pago', 'one stub turned into several');
        refuses(content, spanishWith('Hay un pago.'), '"pago" on its own is about money');
    }

    @IsTest
    static void aDroppedDateInAListIsRefused() {
        DocumentRewrites.Content content = factsFor('the pay stubs paid 30 Oct and 13 Nov 2026', 'Marrowbone Print Shop', 'm1', 'a');
        Assert.isTrue(DocumentRewrites.promptFacts(content, null).contains('paid 30 Oct 2026 and 13 Nov 2026'), 'Each date should be sent with its own year.');
        String text = '[job-made-up] Please send the pay stubs paid 30 Oct 2026 and 13 Nov 2026 from Marrowbone Print Shop, for energy bill help.\n' + DocumentRewrites.SEND;
        accepts(content, text);
        refusesChange(content, text, '30 Oct 2026 and ', '', 'the first of two dates');
        // Across a new year each date keeps the year printed after it.
        DocumentRewrites.Content twoYears = factsFor('the pay stubs paid 18 Dec, 25 Dec 2026 and 8 Jan 2027', 'Marrowbone Print Shop', 'm1', 'a');
        Assert.isTrue(DocumentRewrites.promptFacts(twoYears, null).contains('paid 18 Dec 2026, 25 Dec 2026 and 8 Jan 2027'), 'A date should take the next year printed, not the last one.');
    }

    // ------------------------------------------------------------------
    // Outside the items, only sentences on a fixed list

    /** Refused by the list of allowed sentences, and by nothing else. */
    private static void refusesOutside(DocumentRewrites.Content content, String text) {
        Assert.areEqual(DocumentRewrites.NOT_ON_THE_LIST, DocumentRewrites.validate(content, text), text);
    }

    @IsTest
    static void aSentenceThatIsNotAllowedIsRefusedOutsideTheItems() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        for (String extra : new List<String>{
            'Also bring your identification and immigration papers.', 'Bring your tax papers and your id too.', 'Please bring them this weekend.',
            'Bring them by the end of the year.', 'If you miss this, your case stops.', 'A small payment is needed.', 'You have been selected for help.',
            'You are now auto-enrolled.', 'Or take a photo and send it by text message.', 'Bring sixty copies.', 'Please bring them by 3.',
            'Dr. Lopez can help.', 'Or from larkspur linen service.',
            // On no list of words, so only this rule can catch them.
            'Bring your vaccination history.', 'You must hand them over in a sealed envelope.', 'Your papers look good to us.'
        }) {
            refusesOutside(content, extra + '\n' + plain());
            refusesOutside(content, plain() + ' ' + extra);
            refusesOutside(content, plain() + '\n' + extra);
            refusesOutside(content, plain().replace('\n', '\n' + extra + '\n'));
        }
        DocumentRewrites.Content inSpanish = facts('0058', 'spanish');
        for (String extra : new List<String>{
            'Traiga también su identificación y sus papeles de inmigración.', 'Tráigalos esta noche.', 'Hay un cargo pequeño.', 'Usted ya fue seleccionado.',
            'Vamos a darle la ayuda.', 'Tendrás la ayuda.', 'También puede mandar una foto por mensaje de texto.', 'O de larkspur linen.'
        }) {
            refusesOutside(inSpanish, extra + '\n' + spanish());
            refusesOutside(inSpanish, spanish() + ' ' + extra);
        }
    }

    @IsTest
    static void eachAllowedSentencePassesOutsideTheItems() {
        for (String sentence : DocumentGlossary.OUTSIDE) {
            accepts(facts('0058', 'plain'), sentence + '\n' + plain());
            accepts(facts('0058', 'plain'), plain() + '\n' + sentence);
        }
        for (String sentence : DocumentGlossary.OUTSIDE_ES) {
            accepts(facts('0058', 'spanish'), sentence + '\n' + spanish());
            accepts(facts('0058', 'spanish'), spanish() + ' ' + sentence);
        }
        accepts(facts('0058', 'plain'), 'HELLO,\n\nWe still  need a few papers from you:\n\n' + plain() + '\n\nThank you');
        accepts(facts('0058', 'short'), shortText() + ' Thank you.');
    }

    @IsTest
    static void anAllowedSentenceWithOneWordChangedIsRefused() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        refusesOutside(content, 'We still need a few answers from you.\n' + plain());
        refusesOutside(content, 'We still need a few more papers from you.\n' + plain());
        refusesOutside(content, plain() + '\nThank you for your patience.');
        refusesOutside(content, 'Hello Jordan.\n' + plain());
        refusesOutside(content, 'Hola.\n' + plain());
        refusesOutside(facts('0058', 'spanish'), 'Todavía necesitamos algunos papeles suyos.\n' + spanish());
        refusesOutside(facts('0058', 'spanish'), 'Hello.\n' + spanish());
        // Part of an item moved to a line of its own is outside that item.
        refusesOutside(content, plain().replace('\n', '\nThis is for energy bill help.\n'));
    }

    @IsTest
    static void theReplyLineIsAFixedSentence() {
        DocumentModel.HouseholdCheck c = sample('0058');
        c.replyBy = Date.newInstance(2026, 12, 30);
        DocumentRewrites.Content content = DocumentRewrites.locked(c, 'plain');
        accepts(content, plain() + '\n[reply] Please reply by 30 Dec 2026.');
        accepts(content, plain() + '\n[reply] Reply by 30 Dec 2026');
        for (String line : new List<String>{ 'You can reply by 30 Dec 2026 if you like.', 'You can reply by 30 Dec 2026 if you like, but there is no rush.', 'Reply by 30 Dec 2026 or your case stops.', 'Reply by 30 Dec 2026. Jordan can explain.', 'Please do not reply by 30 Dec 2026.' }) {
            refuses(content, plain() + '\n[reply] ' + line, 'more than the fixed reply sentence');
        }
        DocumentRewrites.Content inSpanish = DocumentRewrites.locked(c, 'spanish');
        accepts(inSpanish, spanish() + '\n[reply] Por favor, responda a más tardar el 30 de diciembre de 2026.');
        accepts(inSpanish, spanish() + '\n[reply] Responda a más tardar el 30 de diciembre de 2026.');
        refuses(inSpanish, spanish() + '\n[reply] Si quiere, responda a más tardar el 30 de diciembre de 2026.', 'more than the fixed sentence in Spanish');
        String sent = DocumentRewrites.promptFacts(content, null);
        Assert.isTrue(sent.contains('Please reply by 30 Dec 2026.') && sent.contains('We still need a few papers from you.'), 'The template should be told exactly which sentences it may use.');
    }

    @IsTest
    static void whatTheTemplateIsAskedForFitsAndIsAskedOnce() {
        String newest = DocumentRewrites.promptFacts(facts('0058', 'plain'), null);
        Assert.isTrue(newest.contains('["the newest paid on or after 16 Nov 2026"]'), 'The newest stub and its date are one phrase: ' + newest);
        Assert.isFalse(newest.contains('["paid"]'), 'Paid is in that phrase already: ' + newest);
        Assert.isTrue(newest.contains('["three most recent pay stubs in a row"]'), 'The count, the order and the paper are one phrase: ' + newest);
        Assert.isTrue(DocumentRewrites.promptFacts(facts('0058', 'spanish'), null).contains('["tres recibos de sueldo consecutivos más recientes"]'), 'The same in Spanish.');
        Assert.isTrue(DocumentRewrites.promptFacts(facts('0167', 'plain'), null).contains('["2026 Social Security award letter"]'), 'The year goes with its letter.');
        Assert.isTrue(DocumentRewrites.promptFacts(facts('0167', 'spanish'), null).contains('"carta de concesión del Seguro Social de 2026"'), 'The same in Spanish.');
        Assert.isTrue(DocumentRewrites.promptFacts(facts('0058', 'short'), null).contains('lastSentenceOfThisItem'), 'One item has room for its programs.');

        // Two items for the same program: short leaves it out, and then fits.
        Assert.isFalse(DocumentRewrites.promptFacts(facts('0167', 'short'), null).contains('lastSentenceOfThisItem'), 'Both items are for the same program.');
        String text = '[income-or-zero] If someone has income, please send a pay stub for every payday from 16 Nov 2026 to 15 Dec 2026, or a 2026 Social Security award letter dated 17 Sep 2026 or later.\n'
            + '[income-or-zero#2] If no one has income, please send DOEE\'s signed, notarized Income Statement form.\n' + DocumentRewrites.SEND;
        Assert.isTrue(DocumentRewrites.clean(text).length() <= DocumentRewrites.MAX_SHORT, 'Length: ' + DocumentRewrites.clean(text).length());
        accepts(facts('0167', 'short'), text);
        // Different forms for different programs: leaving the programs out would hide which form is for what.
        Assert.isTrue(DocumentRewrites.promptFacts(facts('0081', 'short'), null).contains('lastSentenceOfThisItem'), 'These items are for different programs.');
    }

    // ------------------------------------------------------------------
    // Not caught. These pass, so the limits are on record.

    @IsTest
    static void negationIsNotDetected() {
        // Fact presence does not prove meaning. A language reader must review it.
        Assert.isNull(DocumentRewrites.validate(facts('0058', 'plain'), plain().replace('Please bring', 'Do not bring')), 'Negation with every fact present should pass, documenting the lexical limit.');
        Assert.isNull(DocumentRewrites.validate(facts('0058', 'spanish'), spanish().replace('entregue', 'no entregue')), 'The same limit in Spanish.');
    }

    @IsTest
    static void softenedOrOddWordingIsNotDetected() {
        DocumentRewrites.Content content = facts('0058', 'plain');
        accepts(content, plain().replace('Please bring', 'Only if you feel like it, bring'));
        // These two are caught outside the items now, and still not inside one.
        accepts(content, plainWith('Your papers look good to us.'));
        accepts(content, plainWith('Jordan can explain.'));
        refuses(content, plain() + ' Your papers look good to us.', 'not an allowed sentence');
        refuses(content, plain() + ' Jordan can explain.', 'not an allowed sentence');
        // Every Spanish fact, in an order no one would write.
        accepts(facts('0058', 'spanish'), '[job-m1:a] Quillfeather Bakery consecutivos, tres recibos de sueldo, energía solar comunitaria, reciente, mejoras de energía del hogar, último, a partir del 16 de noviembre de 2026, pagado, ayuda con la factura de energía.\n' + DocumentRewrites.SEND_ES);
    }

    @IsTest
    static void aWordOnNoListGetsThrough() {
        // The check looks for listed words. These say something new without using one.
        DocumentRewrites.Content content = facts('0058', 'plain');
        accepts(content, plainWith('Bring your vaccination history.'));
        accepts(content, plainWith('You must hand them over in a sealed envelope.'));
        accepts(facts('0058', 'spanish'), spanishWith('O de larkspur linen.'));
        // "Not" beside a locked word.
        accepts(facts('0167', 'plain'), incomeOrNone().replace('please send DOEE\'s signed, notarized Income Statement form for energy bill help.', 'please send the Income Statement form from DOEE for energy bill help. It does not need to be signed or notarized.'));
        // A few English words in a Spanish text, when the Spanish ones are more.
        accepts(facts('0058', 'spanish'), spanish().replace('entregue', 'please entregue'));
    }
}
