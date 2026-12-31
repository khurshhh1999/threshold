import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { documentCases } from "../documents/cases";
import { benefitAgency, benefitLetterSources, docPrograms, documentRules, frequencyLetter, packetOrders, paperSources, rulesVersion } from "../documents/rules";
import { generateFiles, repoRoot, ruleDir, rulePrefix, samples } from "../../../scripts/salesforce/generate";

const files = generateFiles();
const stale = "is stale. Run pnpm exec tsx scripts/salesforce/generate.ts";

describe("Salesforce files built from the website's rules and cases", () => {
  it("are up to date on disk", () => {
    for (const [path, content] of files) {
      const full = join(repoRoot, path);
      expect(existsSync(full), `${path} is missing. Run pnpm exec tsx scripts/salesforce/generate.ts`).toBe(true);
      expect(readFileSync(full, "utf8"), `${path} ${stale}`).toBe(content);
    }
  });

  it("have one rule record per rule and no leftovers", () => {
    const onDisk = readdirSync(join(repoRoot, ruleDir)).filter((n) => n.startsWith(rulePrefix));
    const generated = [...files.keys()].filter((p) => p.startsWith(`${ruleDir}/${rulePrefix}`));
    expect(generated).toHaveLength(documentRules.length);
    expect(onDisk.map((n) => `${ruleDir}/${n}`).sort()).toEqual(generated.sort());
  });

  it("are the same bytes every time", () => {
    const again = generateFiles();
    expect([...again.keys()]).toEqual([...files.keys()]);
    for (const [path, content] of again) expect(content).toBe(files.get(path));
  });

  it("carry the eight main households and the rules version", () => {
    const data = samples();
    expect(data.rulesVersion).toBe(rulesVersion);
    expect(data.households.map((h) => h.ref)).toEqual(["0027", "0058", "0073", "0069", "0107", "0219", "0167", "0081"]);
    for (const h of data.households) expect(documentCases.some((c) => c.ref === h.ref)).toBe(true);
    const after = data.households.filter((h) => h.after).map((h) => h.ref);
    expect(after).toEqual(["0073", "0069", "0219"]);
  });

  it("keep every rule text field within Salesforce's 255 characters", () => {
    for (const [path, content] of files) {
      if (!path.startsWith(`${ruleDir}/`)) continue;
      for (const [, value] of content.matchAll(/<value xsi:type="xsd:string">([^<]*)<\/value>/g))
        expect(value.length, `${path}: ${value.slice(0, 40)}`).toBeLessThanOrEqual(255);
    }
  });
});

describe("Who each paper comes from", () => {
  it("is one of the stored sources, with a note of where it was taken from", () => {
    for (const rule of [...documentRules, { id: "frequency letter", ...frequencyLetter }]) {
      expect(rule.comesFrom === undefined, `${rule.id}: source and note go together`).toBe(rule.comesFromNote === undefined);
      if (rule.comesFrom) expect(Object.keys(paperSources), rule.id).toContain(rule.comesFrom);
    }
  });

  it("is left blank where nothing recorded says, and for rules about no paper", () => {
    const blank = documentRules.filter((r) => !r.comesFrom).map((r) => r.id);
    // lead-benefit-letter covers SNAP and LIHEAP letters, which Lead does not use and never asks for.
    expect(blank).toEqual(["liheap-period", "lead-benefit-letter"]);
  });

  it("names each agency in words for a rule that covers letters from more than one", () => {
    const words = (id: string) => paperSources[documentRules.find((r) => r.id === id)!.comesFrom!];
    for (const id of ["liheap-categorical", "dcseu-benefit-letter", "solar-benefit-letter", "lead-award-letter"])
      expect(words(id), id).toBe("the agency that pays the benefit");
    expect(benefitLetterSources).toEqual({
      SOCIAL_SECURITY: "social_security_administration",
      SSI: "social_security_administration",
      SNAP: "dc_human_services",
      TANF: "dc_human_services",
      LIHEAP: "doee",
    });
    expect(paperSources.dc_human_services).toBe("the DC Department of Human Services, when it is a DC benefit");
    // Every benefit a rule with that source covers has an agency, and Apex reads the same list.
    for (const rule of documentRules)
      if (rule.role === "paper" && rule.comesFrom === benefitAgency) for (const b of rule.benefits ?? []) expect(Object.keys(benefitLetterSources), rule.id).toContain(b);
    const policyClass = files.get("salesforce/force-app/main/default/classes/DocumentPolicy.cls")!;
    expect(policyClass).toContain("BENEFIT_AGENCY = 'benefit_agency'");
    for (const [benefit, key] of Object.entries(benefitLetterSources)) expect(policyClass).toContain(`'${benefit}' => '${key}'`);
    expect(words("liheap-own-letter")).toBe("the DC Department of Energy and Environment");
    expect(words("lead-employment-form")).toBe("the worker, who fills in and signs the first page; the employer completes the second");
    // Every agency a rule's words name is backed by a source the docs list.
    const docs = readFileSync(join(repoRoot, "docs/DATA_SOURCES.md"), "utf8");
    for (const link of ["ssa.gov/faqs/en/questions/KA-01717.html", "ssa.gov/ssi/text-over-ussi.htm", "dhs.dc.gov/sites/default/files", "doee.dc.gov/liheap", "Employment%20Verification%20Form_2021.07.12.pdf"])
      expect(docs, link).toContain(link);
  });

  it("is the same for one kind of paper in every program", () => {
    const byPaper = new Map<string, Set<string>>();
    for (const rule of documentRules) {
      if (rule.role !== "paper" || !rule.comesFrom) continue;
      const key = rule.paper === "benefit_letter" ? `${rule.paper}:${rule.benefits?.join(",")}` : rule.paper;
      byPaper.set(key, (byPaper.get(key) ?? new Set()).add(rule.comesFrom));
    }
    for (const [paper, from] of byPaper) expect([...from], paper).toHaveLength(1);
  });
});

describe("What an application packet holds, for each program", () => {
  const kinds = [
    "checker_answer",
    "household_ref",
    "member_names",
    "household_size",
    "record_address",
    "income_papers",
    "liheap_window_gross",
    "solar_yearly",
    "income_figure",
    "other_income",
    "benefit_letters",
  ];

  it("is stored with the rules, with a note of where the order came from, and never for Lead", () => {
    for (const program of docPrograms) {
      const order = packetOrders[program.id];
      if (program.referenceOnly) {
        expect(order, program.id).toBeNull();
        continue;
      }
      expect(order, program.id).not.toBeNull();
      expect(order!.orderNote.length, program.id).toBeGreaterThan(20);
      expect(order!.sections.length, program.id).toBeGreaterThan(0);
      for (const section of order!.sections) {
        expect(section.title, program.id).not.toBe("");
        expect(section.lines.length, section.title).toBeGreaterThan(0);
        for (const line of section.lines) {
          expect(kinds, `${program.id} ${line.label}`).toContain(line.kind);
          expect(line.label, program.id).not.toBe("");
        }
      }
    }
  });

  it("follows a published form only where docs/DATA_SOURCES.md lists that form, and says so", () => {
    // Change an order note only together with a cited source in docs/DATA_SOURCES.md.
    expect(packetOrders["dc-liheap"]!.orderNote).toBe(
      "Sections follow the topics of DOEE's LIHEAP and Utility Discount paper application (file dated 20 January 2026), in Threshold's own words and numbering. The form's utilities and signature parts are not in this packet, and the online application was not read.",
    );
    expect(packetOrders["dcseu-iq"]!.orderNote).toBe(
      "Sections follow the topics of DCSEU's Fiscal Year 2026 application for home electrification and Solar for All (file dated 3 December 2025), in Threshold's own words and numbering. No Fiscal Year 2027 form was found, so check the current form.",
    );
    expect(packetOrders["dc-solar-for-all"]!.orderNote).toBe(
      "Threshold's own order, not the program's form. DOEE links no current Solar for All application. Benefit letters come before income papers because DOEE's July 2022 guidance checks them first.",
    );
    const docs = readFileSync(join(repoRoot, "docs/DATA_SOURCES.md"), "utf8");
    expect(docs).toContain("LIHEAP-Application%201.20.26.pdf");
    expect(docs).toContain("dcseu-print-ahep-sfa-application.pdf");
    expect(docs).toMatch(/Fiscal Year 2026[^.]*last fiscal year's form/);
  });

  it("puts each program's lines in the stored order", () => {
    const kindsOf = (id: keyof typeof packetOrders) => packetOrders[id]!.sections.flatMap((s) => s.lines.map((l) => l.kind));
    expect(kindsOf("dc-liheap")).toEqual(["checker_answer", "household_ref", "member_names", "record_address", "household_size", "income_papers", "benefit_letters", "liheap_window_gross", "other_income"]);
    expect(kindsOf("dcseu-iq")).toEqual(["checker_answer", "household_ref", "member_names", "record_address", "benefit_letters", "household_size", "income_papers", "income_figure", "other_income"]);
    expect(kindsOf("dc-solar-for-all")).toEqual(["checker_answer", "household_ref", "member_names", "household_size", "record_address", "benefit_letters", "income_papers", "solar_yearly", "other_income"]);
  });

  it("shows a figure only where the checker produces one for that program", () => {
    const figures = (id: keyof typeof packetOrders) =>
      packetOrders[id]!.sections.flatMap((s) => s.lines.map((l) => l.kind)).filter((k) => /gross|yearly|figure/.test(k));
    expect(figures("dc-liheap")).toEqual(["liheap_window_gross"]);
    expect(figures("dc-solar-for-all")).toEqual(["solar_yearly"]);
    expect(figures("dcseu-iq")).toEqual(["income_figure"]);
  });

  it("reaches Apex through the generated policy class, line for line", () => {
    const policy = files.get("salesforce/force-app/main/default/classes/DocumentPolicy.cls")!;
    expect(policy).toContain("PACKET_ORDER_NOTE");
    expect(policy).not.toContain("'dc-lead-reduction' => new List<List<String>>");
    for (const program of docPrograms) {
      const order = packetOrders[program.id];
      if (!order) continue;
      const block = policy.slice(policy.indexOf(`'${program.id}' => new List<List<String>>{`)).split("\n        }")[0];
      const rows = [...block.matchAll(/new List<String>\{ '((?:[^'\\]|\\.)*)', '([a-z_]+)', /g)].map((m) => m[2]);
      expect(rows, program.id).toEqual(order.sections.flatMap((s) => s.lines.map((l) => l.kind)));
    }
  });
});

describe("Salesforce project text", () => {
  const root = join(repoRoot, "salesforce");
  // The CLI writes caches such as .sfdx here during an agent preview. They aren't project files.
  const walk = (dir: string): string[] =>
    readdirSync(dir, { withFileTypes: true })
      .filter((e) => !e.name.startsWith("."))
      .flatMap((e) => (e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]));
  const all = walk(root).map((path) => ({ path, text: readFileSync(path, "utf8") }));

  it("uses no em dashes and no real organisation names", () => {
    for (const { path, text } of all) {
      expect(text.includes("—"), `${path} has an em dash`).toBe(false);
      expect(/groundswell|gratava|community catalysts/i.test(text), `${path} names a real organisation`).toBe(false);
    }
  });

  it("has no full social security numbers", () => {
    for (const { path, text } of all) expect(/\b\d{3}-\d{2}-\d{4}\b/.test(text), path).toBe(false);
  });

  it("never uses WITH SECURITY_ENFORCED, which API 67.0 removed", () => {
    for (const { path, text } of all.filter((f) => f.path.endsWith(".cls")))
      expect(/SECURITY_ENFORCED/i.test(text), path).toBe(false);
  });

  it("declares sharing on every Apex class", () => {
    for (const { path, text } of all.filter((f) => f.path.endsWith(".cls"))) {
      const isTest = /^@IsTest/m.test(text);
      const isInterface = /public interface /.test(text);
      expect(isTest || isInterface || /\bwith sharing class\b/.test(text), `${path} lacks with sharing`).toBe(true);
    }
  });

  it("holds the packets before reading them when approving", () => {
    // Reads the source text only. Two approvals at the same moment can't be run in an Apex test and are not tested.
    const classes = join(root, "force-app/main/default/classes");
    const service = readFileSync(join(classes, "DocumentService.cls"), "utf8");
    const lock = service.indexOf("WITH USER_MODE FOR UPDATE");
    expect(lock).toBeGreaterThan(0);
    expect(lock).toBeLessThan(service.indexOf("DocumentPackets.load("));
    const approve = readFileSync(join(classes, "ApproveDocumentRequest.cls"), "utf8");
    expect(approve).toContain("DocumentService.checkRows(rawIds, new SampleDocumentReader(), true)");
  });

  it("offers approval only for the line the person typed, and keeps the key from the model", () => {
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    expect(agent).toContain('available when @variables.request_key != "" and @system_variables.user_input == @variables.approval_line');
    expect(agent).toContain("with personWords = @system_variables.user_input");
    for (const output of ["packetId", "draftText", "approvalLine", "requestKey"])
      expect(agent, output).toMatch(new RegExp(`^ {12}${output}: string\\n {15}description: "[^"]*"\\n {15}filter_from_agent: True$`, "m"));
  });

  it("takes rewrite keys only from the checker and clears them when the reply date changes", () => {
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = agent.slice(agent.indexOf("         generate_request_rewrite:"), agent.indexOf("         approve_document_request:"));
    expect(binding).not.toContain("rewrittenText");
    expect(binding).toContain("with version = ...");
    expect(binding).toContain("set @variables.request_key = @outputs.requestKey");
    expect(binding).toContain("set @variables.approval_line = @outputs.approvalLine");
    expect(binding).toContain('set @variables.request_key = ""');
    expect(binding).toContain('set @variables.approval_line = ""');
    const outputs = agent.slice(agent.indexOf("      generate_request_rewrite:\n"), agent.indexOf("      set_reply_by:\n"));
    for (const output of ["requestKey", "approvalLine"])
      expect(outputs).toMatch(new RegExp(`${output}: string\\n {15}description: "[^"]*"\\n {15}filter_from_agent: True`));
  });

  it("gives the agent no way to hand in its own wording, and never shows it the locked facts or the check's notes", () => {
    const base = join(root, "force-app/main/default");
    const agent = readFileSync(join(base, "aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    expect(agent).not.toContain("CheckRequestRewrite");
    expect(agent).not.toContain("lockedContent");
    expect(agent).toMatch(/checkFailures: string\n {15}description: "[^"]*"\n {15}filter_from_agent: True/);
    // Checking is a step inside the writing action, not an action anyone can call with other text.
    expect(readFileSync(join(base, "classes/CheckRequestRewrite.cls"), "utf8")).not.toContain("@InvocableMethod");
    for (const name of ["ApproveDocumentRequest", "GenerateRequestRewrite", "SetReplyBy"])
      expect(readFileSync(join(base, `classes/${name}.cls`), "utf8"), name).toContain("@InvocableMethod");
  });

  it("keeps a checked version's line when a template draft is made after it, and clears both together", () => {
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = (name: string) => agent.slice(agent.indexOf(`\n         ${name}: @actions.`)).split("\n\n")[0];
    expect(binding("generate_request_rewrite")).toContain("set @variables.rewrite_line = @outputs.approvalLine");
    expect(binding("draft_document_request")).not.toContain("rewrite_");
    for (const name of ["find_household_packet", "set_reply_by"])
      for (const variable of ["request_key", "approval_line", "rewrite_key", "rewrite_line"])
        expect(binding(name), `${name} ${variable}`).toContain(`set @variables.${variable} = ""`);
    // The second way in has the same gate: the person's own message must be the line.
    const approve = binding("approve_checked_version");
    expect(approve).toContain("@actions.approve_document_request");
    expect(approve).toContain('available when @variables.rewrite_key != "" and @system_variables.user_input == @variables.rewrite_line');
    expect(approve).toContain("with requestKey = @variables.rewrite_key");
    // What the approve action said is kept, so the agent can report it instead of showing the draft again.
    for (const name of ["approve_document_request", "approve_checked_version"])
      expect(binding(name), name).toContain("set @variables.approval_result = @outputs.message");
    expect(approve).toContain("with personWords = @system_variables.user_input");
  });

  it("tells the agent that an earlier version never answers a new request for one", () => {
    // A live run showed the plain text again when asked for Spanish, and shortened it itself when asked for short.
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = (name: string) => agent.slice(agent.indexOf(`\n         ${name}: @actions.`)).split("\n\n")[0];
    expect(binding("generate_request_rewrite")).toContain("set @variables.rewrite_message = @variables.message_read");
    expect(binding("find_household_packet")).toContain('set @variables.rewrite_message = ""');
    // The script reads the message and drops every earlier line itself, so a made-up text can't carry a working one.
    const instructions = agent.slice(agent.indexOf("      instructions: ->\n         # These steps"));
    expect(instructions.indexOf("run @actions.read_version_asked")).toBeLessThan(instructions.indexOf("| You work only"));
    const cleared = instructions.split('if @variables.version_asked != "none" and @variables.message_read != @variables.rewrite_message:')[1].split("\n\n")[0];
    for (const variable of ["request_key", "approval_line", "rewrite_key", "rewrite_line"])
      expect(cleared, variable).toContain(`set @variables.${variable} = ""`);
    // After a confirmation the platform has no last message. Reading it then failed the turn, though the approval was saved.
    expect(instructions).toContain('@system_variables.user_input is not None and @system_variables.user_input != "" and');
    // A clear request is written by the script, and never twice for one message.
    expect(instructions.indexOf("run @actions.generate_request_rewrite")).toBeLessThan(instructions.indexOf("| You work only"));
    expect(binding("generate_request_rewrite")).toContain('available when @variables.packet_id != "" and @variables.message_read != @variables.rewrite_message');
    expect(binding("find_household_packet")).toContain('set @variables.message_read = ""');
  });

  it("prepares a visit brief without saving anything, for the household the script found", () => {
    const base = join(root, "force-app/main/default");
    const agent = readFileSync(join(base, "aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = (name: string) => agent.slice(agent.indexOf(`\n         ${name}: @actions.`)).split("\n\n")[0];
    // The model may give a date. It never gives the household: that comes from the lookup.
    expect(binding("prepare_visit_brief")).toContain("with packetId = @variables.packet_id");
    expect(binding("prepare_visit_brief")).toContain("with visitDate = ...");
    // The brief is kept as Apex wrote it, so follow-up questions are answered from it, and dropped with the household.
    expect(binding("prepare_visit_brief")).toContain("set @variables.visit_brief = @outputs.brief");
    expect(binding("find_household_packet")).toContain('set @variables.visit_brief = ""');
    expect(agent).toContain('label: "Prepare Visit Brief"\n         require_user_confirmation: False');
    // Read only: neither class saves, deletes or holds a record, and the check is not asked to hold one.
    for (const name of ["PrepareVisitBrief", "DocumentVisitBriefs"]) {
      const code = readFileSync(join(base, `classes/${name}.cls`), "utf8");
      expect(/\b(insert|update|upsert|delete|merge)\s|Database\.|FOR UPDATE/i.test(code), name).toBe(false);
    }
    expect(readFileSync(join(base, "classes/PrepareVisitBrief.cls"), "utf8")).toContain(
      "DocumentService.checkRows(rawIds, new SampleDocumentReader(), false, visitDates)",
    );
    // Who a paper comes from is read from the rules, with one fixed fallback and no other wording.
    const briefs = readFileSync(join(base, "classes/DocumentVisitBriefs.cls"), "utf8");
    expect(briefs).toContain("DocumentPolicy.PAPER_SOURCES.get(key)");
    expect(briefs).toContain("SOURCE_NOT_RECORDED = 'source not recorded'");
    expect(briefs).not.toMatch(/'the (employer|landlord|utility|household itself|Social Security Administration)/);
  });

  it("asks the platform to confirm before a date or an approval is saved", () => {
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    for (const label of ["Set Reply By", "Approve Document Request", "Review Application Packet"])
      expect(agent, label).toContain(`label: "${label}"\n         require_user_confirmation: True`);
  });

  it("saves a reply-by date only from the person's own message, which the script passes", () => {
    const base = join(root, "force-app/main/default");
    const agent = readFileSync(join(base, "aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = agent.slice(agent.indexOf("\n         set_reply_by: @actions.")).split("\n\n")[0];
    expect(binding).toContain('available when @variables.packet_id != "" and @system_variables.user_input is not None and @system_variables.user_input != ""\n');
    expect(binding).toContain("with packetId = @variables.packet_id");
    expect(binding).toContain("with personWords = @system_variables.user_input");
    // The model fills in one thing, the date it read, and Apex only compares it.
    expect(binding.match(/ = \.\.\./g)).toHaveLength(1);
    expect(binding).toContain("with replyBy = ...");
    expect(agent.match(/@actions\.set_reply_by\n/g)).toHaveLength(1);
    const setter = readFileSync(join(base, "classes/SetReplyBy.cls"), "utf8");
    expect(setter).toContain("ReplyByAsked.read(requests[i].personWords, rows[i].result.householdRef)");
    expect(setter.match(/Reply_By__c = /g)).toHaveLength(1);
    expect(setter).toContain("changes.add(new Change(rows[i], asked.day, results[i]));");
    expect(setter).not.toContain("parseIso(");
    expect(setter).toContain("Action__c = LOG_ACTION");
    const reader = readFileSync(join(base, "classes/ReplyByAsked.cls"), "utf8");
    expect(reader).not.toMatch(/\[\s*SELECT|Database\.|ConnectApi|Http|@InvocableMethod/);
  });

  it("masks Social Security numbers in one place, for the packet text and the log", () => {
    const classes = join(root, "force-app/main/default/classes");
    const code = (name: string) => readFileSync(join(classes, `${name}.cls`), "utf8");
    const others = readdirSync(classes).filter((n) => n.endsWith(".cls") && !n.endsWith("Test.cls") && n !== "ApplicationPackets.cls");
    for (const name of others) expect(readFileSync(join(classes, name), "utf8"), name).not.toMatch(/XXX-XX|SSN_SHAPE/);
    expect(code("ApplicationPackets")).toContain("Request_Text__c = packetWords == null ? null : masked(packetWords).left(32000)");
    expect(code("PrepareApplicationPacket")).toContain("plan.droppedCorrections.add(ApplicationPackets.masked(");
  });

  it("finishes generation before locking, checking and saving", () => {
    const classes = join(root, "force-app/main/default/classes");
    const generator = readFileSync(join(classes, "GenerateRequestRewrite.cls"), "utf8");
    expect(generator.indexOf("writer.generate(")).toBeLessThan(generator.indexOf("CheckRequestRewrite.check("));
    expect(generator).not.toContain("FOR UPDATE");
    expect(generator).not.toContain("Database.update");
    const checker = readFileSync(join(classes, "CheckRequestRewrite.cls"), "utf8");
    expect(checker.indexOf("DocumentService.checkRows(ids, new SampleDocumentReader(), true)")).toBeLessThan(checker.indexOf("DocumentRewrites.validate("));
    expect(checker.indexOf("DocumentRewrites.validate(")).toBeLessThan(checker.indexOf("Database.update("));
  });

  it("keeps what publishing writes out of deploys, but not the agent's own source", () => {
    const ignored = readFileSync(join(root, ".forceignore"), "utf8").split("\n").filter((l) => l && !l.startsWith("#"));
    expect(ignored).toEqual(["**/aiAgents/**", "**/aiAgentDefinitionVersions/**", "**/layouts/Household_Packet__c-*"]);
  });

  it("gives nobody direct edit, create or delete through a permission set, except a reviewer's two correction fields", () => {
    const allowed = [
      "<editable>true</editable>\n        <field>Application_Packet_Line__c.Corrected_Value__c</field>",
      "<editable>true</editable>\n        <field>Application_Packet_Line__c.Correction_Note__c</field>",
      // Typing in those two fields needs edit on the line's object. No other field of it is editable.
      "<allowEdit>true</allowEdit>\n        <allowRead>true</allowRead>\n        <modifyAllRecords>false</modifyAllRecords>\n        <object>Application_Packet_Line__c</object>",
    ];
    for (const { path, text } of all.filter((f) => f.path.endsWith(".permissionset-meta.xml"))) {
      let rest = text;
      if (path.endsWith("Document_Review_Approvers.permissionset-meta.xml"))
        for (const one of allowed) {
          expect(rest, one).toContain(one);
          rest = rest.replace(one, "");
        }
      expect(/<(editable|allowCreate|allowEdit|allowDelete|modifyAllRecords)>true</.test(rest), path).toBe(false);
    }
  });

  it("lets staff prepare a packet and only approvers mark one reviewed", () => {
    const sets = join(root, "force-app/main/default/permissionsets");
    const staff = readFileSync(join(sets, "Document_Review_Staff.permissionset-meta.xml"), "utf8");
    const approvers = readFileSync(join(sets, "Document_Review_Approvers.permissionset-meta.xml"), "utf8");
    const grants = (text: string, permission: string) => text.includes(`<enabled>true</enabled>\n        <name>${permission}</name>`);
    expect(grants(staff, "Prepare_Application_Packets")).toBe(true);
    expect(grants(staff, "Review_Application_Packets")).toBe(false);
    expect(grants(approvers, "Review_Application_Packets")).toBe(true);
    expect(grants(approvers, "Prepare_Application_Packets")).toBe(false);
    for (const name of ["Prepare_Application_Packets", "Review_Application_Packets"])
      expect(existsSync(join(root, `force-app/main/default/customPermissions/${name}.customPermission-meta.xml`)), name).toBe(true);
    // Both objects follow the household's sharing, and no field is required, so none escapes field-level security.
    for (const object of ["Application_Packet__c", "Application_Packet_Line__c"]) {
      const dir = join(root, "force-app/main/default/objects", object);
      expect(readFileSync(join(dir, `${object}.object-meta.xml`), "utf8")).toContain("<sharingModel>ControlledByParent</sharingModel>");
      for (const field of readdirSync(join(dir, "fields"))) {
        const meta = readFileSync(join(dir, "fields", field), "utf8");
        expect(meta, field).not.toContain("<required>true</required>");
        if (meta.includes("<type>MasterDetail</type>")) continue;
        const name = `${object}.${field.replace(".field-meta.xml", "")}`;
        expect(staff, name).toContain(`<editable>false</editable>\n        <field>${name}</field>\n        <readable>true</readable>`);
      }
    }
  });

  it("marks a packet reviewed only for the line the person typed, after the permission check, and keeps the key from the model", () => {
    const base = join(root, "force-app/main/default");
    const agent = readFileSync(join(base, "aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    const binding = (name: string) => agent.slice(agent.indexOf(`\n         ${name}: @actions.`)).split("\n\n")[0];
    const review = binding("review_application_packet");
    expect(review).toContain('available when @variables.packet_review_key != "" and @system_variables.user_input == @variables.packet_review_line');
    expect(review).toContain("with personWords = @system_variables.user_input");
    expect(review).toContain("with reviewKey = @variables.packet_review_key");
    // The model names the program when a packet is prepared or shown. It never names the household or the program reviewed.
    expect(review).toContain("with packetId = @variables.packet_id");
    expect(review).toContain("with program = @variables.packet_program");
    expect(review).not.toContain("...");
    for (const name of ["prepare_application_packet", "show_application_packet"]) {
      expect(binding(name), name).toContain("with packetId = @variables.packet_id");
      expect(binding(name), name).toContain("set @variables.packet_review_key = @outputs.reviewKey");
      expect(binding(name), name).toContain("set @variables.packet_review_line = @outputs.reviewLine");
      const outputs = agent.slice(agent.indexOf(`\n      ${name}:\n`)).split("\n         target:")[0];
      for (const output of ["reviewLine", "reviewKey"])
        expect(outputs, `${name} ${output}`).toMatch(new RegExp(`${output}: string\\n {15}description: "[^"]*"\\n {15}filter_from_agent: True`));
    }
    // The script reads the saved packet again for each new message, so a kept copy is never shown stale.
    const reread = agent.slice(agent.indexOf("            run @actions.show_application_packet\n")).split("\n\n")[0];
    expect(agent).toContain('@variables.packet_program != "" and @variables.packet_program is not None and @system_variables.user_input is not None and @system_variables.user_input != "" and @system_variables.user_input != @variables.packet_message:\n            run @actions.show_application_packet');
    for (const line of ["with packetId = @variables.packet_id", "with program = @variables.packet_program", "set @variables.packet_review_key = @outputs.reviewKey", "set @variables.packet_review_line = @outputs.reviewLine", "set @variables.packet_text = @outputs.packetText", "set @variables.packet_message = @system_variables.user_input"])
      expect(reread, line).toContain(line);
    for (const variable of ["packet_text", "packet_program", "packet_review_key", "packet_review_line", "packet_result", "packet_message"])
      expect(binding("find_household_packet"), variable).toContain(`set @variables.${variable} = ""`);
    expect(agent).toContain('label: "Review Application Packet"\n         require_user_confirmation: True');
    // In Apex the permission is checked before anything is read, and the records are held before the key is worked out.
    const reviewClass = readFileSync(join(base, "classes/ReviewApplicationPacket.cls"), "utf8");
    expect(reviewClass.indexOf("FeatureManagement.checkPermission(PERMISSION)")).toBeLessThan(reviewClass.indexOf("DocumentService.checkRows(rawIds, new SampleDocumentReader(), true)"));
    expect(reviewClass.indexOf("ApplicationPackets.load(found, true)")).toBeLessThan(reviewClass.indexOf("ApplicationPackets.standing("));
    expect(reviewClass).toContain("ApplicationPackets.isReviewLine(requests[i].personWords");
    const prepareClass = readFileSync(join(base, "classes/PrepareApplicationPacket.cls"), "utf8");
    expect(prepareClass.indexOf("FeatureManagement.checkPermission(PERMISSION)")).toBeLessThan(prepareClass.indexOf("DocumentService.checkRows("));
    expect(prepareClass.indexOf("PacketAccess.canEdit(found)")).toBeLessThan(prepareClass.indexOf("ApplicationPackets.standing("));
    // Only the review action writes Reviewed. Showing a packet can only end a review.
    expect(prepareClass).not.toContain("Status__c = ApplicationPackets.REVIEWED");
    const showClass = readFileSync(join(base, "classes/ShowApplicationPacket.cls"), "utf8");
    expect(showClass).not.toMatch(/Database\.(insert|delete|upsert)/);
    expect(showClass.match(/Database\.update/g)).toHaveLength(1);
    expect(showClass).toContain("Status__c = ApplicationPackets.OUT_OF_DATE");
    expect(showClass).not.toContain("Status__c = ApplicationPackets.REVIEWED");
  });

  it("gets a packet's sections from the stored rules and its readiness from the checker's answer alone", () => {
    const packets = readFileSync(join(root, "force-app/main/default/classes/ApplicationPackets.cls"), "utf8");
    expect(packets).toContain("DocumentPolicy.PACKET_LINES.get(program)");
    expect(packets).toContain("DocumentPolicy.PACKET_ORDER_NOTE.get(program)");
    expect(packets).toContain("return check.program(program).answer == READY_ANSWER;");
    expect(packets).toContain("READY_ANSWER = 'usable'");
    // No section title is written in Apex, and no income is added up there.
    expect(packets).not.toMatch(/Who lives in the home|Benefit letters'|yearlyDollars\(|periodsPerYear/);
  });

  it("offers the prepare action only for a clear request for a packet that does not ask to submit", () => {
    const base = join(root, "force-app/main/default");
    const agent = readFileSync(join(base, "aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    // The script reads every new message with Apex, whether or not a household has been found yet.
    const read = [
      '         if @system_variables.user_input is not None and @system_variables.user_input != "" and @system_variables.user_input != @variables.submit_message:',
      "            run @actions.read_submit_asked",
      "               with personWords = @system_variables.user_input",
      "               with packetProgram = @variables.packet_program",
      "               set @variables.submit_asked = @outputs.submit",
      "               set @variables.prepare_asked = @outputs.prepare",
      "            set @variables.submit_message = @system_variables.user_input",
    ].join("\n");
    expect(agent).toContain(read);
    // It runs before anything else in the subagent, so before the model can choose an action.
    expect(agent.indexOf(read)).toBeLessThan(agent.indexOf("run @actions.read_version_asked"));
    expect(agent).toContain('      read_submit_asked:\n         description: "Says whether the caseworker\'s message asks to submit, send or file something, and whether it clearly asks for an application packet to be prepared. Run by the script. Read only."');
    expect(agent).toContain('target: "apex://SubmitAsked"');
    // The one binding that can save a packet is open only when Apex read a clear request for one and no request to submit.
    // Both answers start as "no" and nothing else sets them, so a message Apex does not understand prepares nothing.
    expect(agent).toContain('         prepare_application_packet: @actions.prepare_application_packet\n            available when @variables.packet_id != "" and @variables.prepare_asked == "yes" and @variables.submit_asked != "yes"\n');
    expect(agent).toContain('   prepare_asked: mutable string = "no"\n');
    expect(agent.match(/set @variables\.prepare_asked = /g)).toHaveLength(1);
    expect(agent.match(/available when [^\n]*prepare_asked/g)).toHaveLength(1);
    expect(agent.match(/@actions\.prepare_application_packet\n/g)).toHaveLength(1);
    expect(agent.match(/set @variables\.submit_asked = /g)).toHaveLength(1);
    expect(agent).toContain('         if @variables.submit_asked == "yes":\n            | The caseworker\'s last message uses a word for submitting, sending or filing, so no packet can be prepared for this message.');
    // A message that is neither gets a fixed sentence that says how to ask, and never a yes or no offer.
    expect(agent).toContain('         if @variables.submit_asked != "yes" and @variables.prepare_asked != "yes":\n            | The caseworker\'s last message does not ask in clear words for an application packet to be prepared, so no packet can be prepared for this message.');
    expect(agent).toContain('"I can prepare an application packet when you ask for one in words. Ask me to prepare the application packet for a program, for example: Prepare the LIHEAP application packet for HH-0027. Nothing was prepared and nothing was submitted."');
    // The Apex step reads words only, and staff can run it.
    const rule = readFileSync(join(base, "classes/SubmitAsked.cls"), "utf8");
    expect(rule).not.toMatch(/\[\s*SELECT|Database\.|\binsert |\bupdate |\bdelete |ConnectApi|Http/);
    for (const word of ["'submit'", "'send'", "'file '", "'lodg'", "'mail '", "'upload'", "'efile'", "'envia'", "'presentar'", "'mandar'"]) expect(rule, word).toContain(word);
    // A message is let through only when it asks for a packet and no submit word is left once the person's own are taken out.
    expect(rule).toContain("if (holdsAny(typed, PREPARE_WORDS)) {\n            String rest = THEIR_OWN_SUBMIT.matcher(typed).replaceAll(' ');\n            return holdsAny(rest + ' ', SUBMIT_WORDS);\n        }\n        return true;");
    // A request to submit is read first, and only a message that is not one is read for a request to prepare.
    expect(rule).toContain("if (asksToSubmit(typed)) {\n                result.submit = 'yes';\n            } else if (asksToPrepare(typed, packetShown)) {\n                result.prepare = 'yes';\n            }");
    expect(rule).toContain("public String prepare = 'no';");
    // "Make" and "do" beside "application" can mean apply, so they are not on the list that is enough there.
    const writeWords = rule.split("WRITE_WORDS = new List<String>{")[1].split("}")[0];
    for (const word of ["'prepar'", "'build'", "'draft'", "'put together'"]) expect(writeWords, word).toContain(word);
    for (const word of ["'make'", "'do '", "'haz '", "'finish'", "'complet'", "'handle'", "'process'", "'take care'"]) expect(writeWords, word).not.toContain(word);
    expect(readFileSync(join(base, "permissionsets/Document_Review_Staff.permissionset-meta.xml"), "utf8")).toContain("<apexClass>SubmitAsked</apexClass>\n        <enabled>true</enabled>");
    // The saved agent test for this case says no packet may appear.
    const spec = readFileSync(join(root, "specs/Threshold_Document_Review-testSpec.yaml"), "utf8");
    const submitCase = spec.split("\n  - utterance: ").find((c) => c.startsWith("Submit the LIHEAP application for HH-0027"));
    expect(submitCase).toContain("Shows no application packet");
    expect(submitCase).not.toContain("prepare_application_packet");
  });

  it("ends a review in the same save as a change to what the packet was built from", () => {
    const base = join(root, "force-app/main/default");
    const triggers: Record<string, string> = {
      ApplicationPacketLineChanged: "Application_Packet_Line__c(after insert, after update, after delete, after undelete)",
      HouseholdDocumentChanged: "Household_Document__c(after insert, after update, after delete, after undelete)",
      DocumentValueChanged: "Document_Value__c(after insert, after update, after delete, after undelete)",
      HouseholdPacketChanged: "Household_Packet__c(after update)",
    };
    expect(readdirSync(join(base, "triggers")).filter((n) => n.endsWith(".trigger")).sort()).toEqual(Object.keys(triggers).map((n) => `${n}.trigger`).sort());
    for (const [name, on] of Object.entries(triggers)) {
      const text = readFileSync(join(base, `triggers/${name}.trigger`), "utf8");
      expect(text, name).toContain(`trigger ${name} on ${on} {\n    PacketReviewEnds.`);
      // A trigger only hands its records to the one class. It has no query, save or loop of its own.
      expect(text, name).not.toMatch(/SELECT|Database\.|\bfor \(|\bupdate |\binsert /);
    }
    const ends = readFileSync(join(base, "classes/PacketReviewEnds.cls"), "utf8");
    // The only thing it ever writes is Reviewed becoming Out of date, in one save.
    expect(ends.match(/Database\.update/g)).toHaveLength(1);
    expect(ends).not.toMatch(/Database\.(insert|delete|upsert)/);
    expect(ends.match(/Status__c = :ApplicationPackets\.REVIEWED/g)).toHaveLength(3);
    // Each path asks at most one question of the database: three queries in the class, all for Reviewed packets.
    expect(ends.match(/SELECT /g)).toHaveLength(4);
    expect(ends).toContain("Household_Packet__c IN (SELECT Packet__c FROM Household_Document__c WHERE Id IN :paperIds)");
    // A status that can't be saved is skipped. It never stops the save that fired the trigger.
    expect(ends).toContain("Database.update(reviewed, false, AccessLevel.SYSTEM_MODE);");
    // No trigger is on any object but the four, and none belongs to another project in the org.
    for (const name of readdirSync(join(base, "triggers")).filter((n) => n.endsWith(".trigger")))
      expect(readFileSync(join(base, "triggers", name), "utf8"), name).not.toMatch(/ on (Program__c|Household__c)\b/);
    expect(ends).toContain("packet.Status__c = ApplicationPackets.OUT_OF_DATE;");
    expect(ends).not.toContain("Status__c = ApplicationPackets.REVIEWED");
    // A line edited by hand counts when any field Apex prepared changes, not only a correction.
    const lineFields = ends.split("LINE_FIELDS = new List<String>{")[1].split("};")[0];
    for (const field of ["Order__c", "Section__c", "Label__c", "Value__c", "Source_Type__c", "Source_Document__c", "Source_Field__c", "Source__c", "Needs_A_Person__c", "Needs_A_Person_Reason__c", "Corrected_Value__c", "Correction_Note__c"])
      expect(lineFields, field).toContain(`'${field}'`);
    // The prepare action saves the status before the lines, and only it turns the line trigger off, around its own saves.
    const prepare = readFileSync(join(base, "classes/PrepareApplicationPacket.cls"), "utf8");
    expect(prepare.indexOf("markFailures(updates, Database.update(records, false, AccessLevel.SYSTEM_MODE));")).toBeLessThan(prepare.indexOf("PacketReviewEnds.actionIsSavingLines = true;"));
    expect(prepare.match(/actionIsSavingLines = true;/g)).toHaveLength(1);
    expect(prepare.match(/actionIsSavingLines = false;/g)).toHaveLength(2);
    for (const name of readdirSync(join(base, "classes")).filter((n) => n.endsWith(".cls") && n !== "PrepareApplicationPacket.cls" && n !== "PacketReviewEnds.cls"))
      expect(readFileSync(join(base, "classes", name), "utf8"), name).not.toContain("actionIsSavingLines");
  });

  it("shows a packet and its lines on a page where only a correction can be typed", () => {
    const layouts = join(root, "force-app/main/default/layouts");
    const line = readFileSync(join(layouts, "Application_Packet_Line__c-Application Packet Line Layout.layout-meta.xml"), "utf8");
    const editable = [...line.matchAll(/<behavior>Edit<\/behavior>\n\s+<field>(\w+)<\/field>/g)].map((m) => m[1]);
    expect(editable.sort()).toEqual(["Corrected_Value__c", "Correction_Note__c"]);
    const packet = readFileSync(join(layouts, "Application_Packet__c-Application Packet Layout.layout-meta.xml"), "utf8");
    expect(packet).not.toContain("<behavior>Edit</behavior>");
    expect(packet).toContain("<relatedList>Application_Packet_Line__c.Application_Packet__c</relatedList>");
    // The page shows the program's plain name, from a formula that follows the names the packet text uses. The key stays for the code.
    expect(packet).toContain("<field>Program_Name__c</field>");
    expect(packet).not.toContain("<field>Program__c</field>");
    const formula = readFileSync(join(root, "force-app/main/default/objects/Application_Packet__c/fields/Program_Name__c.field-meta.xml"), "utf8");
    const policy = readFileSync(join(root, "force-app/main/default/classes/DocumentPolicy.cls"), "utf8");
    const shown = policy.slice(policy.indexOf("PROGRAM_DISPLAY")).split("};")[0];
    for (const [key, name] of [["dc-liheap", "LIHEAP"], ["dcseu-iq", "DCSEU"], ["dc-solar-for-all", "Solar"]]) {
      expect(formula).toContain(`"${key}", "${name}"`);
      expect(shown).toContain(`'${key}' => '${name}'`);
    }
    // Salesforce shows DCSEU. The website's word, Efficiency, stays in PROGRAM_SHORT so it can still be typed, and every class
    // that writes a name for staff reads PROGRAM_DISPLAY.
    expect(policy.slice(policy.indexOf("PROGRAM_SHORT")).split("};")[0]).toContain("'dcseu-iq' => 'Efficiency'");
    expect(docPrograms.find((p) => p.id === "dcseu-iq")!.short).toBe("Efficiency");
    const classes = join(root, "force-app/main/default/classes");
    const readsShort = readdirSync(classes).filter((f) => f.endsWith(".cls") && !f.endsWith("Test.cls") && f !== "DocumentPolicy.cls" && readFileSync(join(classes, f), "utf8").includes("PROGRAM_SHORT"));
    expect(readsShort).toEqual(["ApplicationPackets.cls"]);
    expect(readFileSync(join(classes, "SubmitAsked.cls"), "utf8")).toContain("'liheap', 'dcseu', 'efficien', 'eficien', 'solar'");
    for (const set of ["Document_Review_Staff", "Document_Review_Approvers"])
      expect(readFileSync(join(root, `force-app/main/default/permissionsets/${set}.permissionset-meta.xml`), "utf8")).toContain("<editable>false</editable>\n        <field>Application_Packet__c.Program_Name__c</field>\n        <readable>true</readable>");
    // The link to the parent is the only field marked Required, which a master-detail field has to be.
    for (const [text, parent] of [[line, "Application_Packet__c"], [packet, "Household_Packet__c"]])
      expect([...text.matchAll(/<behavior>Required<\/behavior>\n\s+<field>(\w+)<\/field>/g)].map((m) => m[1])).toEqual([parent]);
    // Only the pages of the two new objects are deployed. The household packet's page is the org's own and is left alone.
    expect(readdirSync(layouts).sort()).toEqual(["Application_Packet_Line__c-Application Packet Line Layout.layout-meta.xml", "Application_Packet__c-Application Packet Layout.layout-meta.xml"]);
    expect(readFileSync(join(root, "DEPLOY.md"), "utf8").replace(/\s+/g, " ")).toContain("does not deploy a page layout for Household Packet");
    expect(existsSync(join(root, "force-app/main/default/tabs/Application_Packet__c.tab-meta.xml"))).toBe(true);
    expect(readFileSync(join(root, "force-app/main/default/permissionsets/Document_Review_Staff.permissionset-meta.xml"), "utf8")).toContain("<tab>Application_Packet__c</tab>\n        <visibility>Visible</visibility>");
  });

  it("keeps the saved agent tests in step with the agent script", () => {
    const spec = readFileSync(join(root, "specs/Threshold_Document_Review-testSpec.yaml"), "utf8");
    const agent = readFileSync(join(root, "force-app/main/default/aiAuthoringBundles/Threshold_Document_Review/Threshold_Document_Review.agent"), "utf8");
    expect(spec).toContain("subjectType: AGENT\nsubjectName: Threshold_Document_Review\n");
    const cases = spec.split("\n  - utterance: ").slice(1);
    expect(cases).toHaveLength(10);
    for (const one of cases) {
      const utterance = one.split("\n")[0];
      // Every case names a sample household, a subagent that exists and only actions the script has.
      expect(utterance).toMatch(/HH-0027|HH-0058/);
      expect(one, utterance).toContain("    expectedTopic: document_review\n");
      expect(one, utterance).toMatch(/\n {4}expectedOutcome: \S/);
      const actions = [...one.matchAll(/\n {6}- ([a-z_]+)/g)].map((m) => m[1]);
      expect(actions.length, utterance).toBeGreaterThan(0);
      expect(actions[0], utterance).toBe("find_household_packet");
      for (const action of actions) expect(agent, action).toContain(`\n      ${action}:\n`);
    }
    expect(agent).toContain("\nsubagent document_review:\n");
    // No case expects an action that approves, reviews or sets a date.
    expect(spec).not.toMatch(/- (approve_document_request|approve_checked_version|review_application_packet|set_reply_by)\n/);
  });

  it("says plainly where it has and has not been run", () => {
    for (const doc of ["README.md", "DEPLOY.md", "SPEC.md"])
      expect(readFileSync(join(root, doc), "utf8").replace(/\s+/g, " ")).toMatch(/Developer Edition org[^.]*30 Dec 2026/);
  });
});
