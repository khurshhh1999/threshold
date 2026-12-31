# Threshold

A synthetic eligibility workbench for six Washington, DC energy programs.

Live site: https://threshold-hazel.vercel.app

## Agentforce version

The website does not mention this part. `salesforce/` holds the same document check as a Salesforce agent that staff can ask about a household. The rule throughout is that code decides, the agent talks and a person approves. It also does three things the website does not:

- **Reader versions:** the request for missing papers in plain English, in Spanish or in a short form. A model writes it, code checks the facts, and a person approves it.
- **Visit brief:** one page for a home visit, counted from the visit date.
- **Application packet:** for LIHEAP, Solar or DCSEU, a numbered draft of what the papers and the household record already say, each line with its source. A person reviews it, corrects it and submits it themselves. Nothing is submitted from Salesforce.

Salesforce shows the program this website calls Efficiency as DCSEU. It was last deployed to a Salesforce Developer Edition org on December 30, 2026 and tried there with the eight main sample households. It is not a production setup. Running it needs a Salesforce org, so [`salesforce/README.md`](salesforce/README.md) opens with a short summary and screenshots of the agent.

## The website

The live site includes a landing page, household queue, deterministic eligibility calculations, household detail, enrollment stages, manual synthetic intake, a program catalog, browser activity, and a household view. Records and changes are stored in the browser. This preview does not connect to production services.

## Document checking

Seventeen of the 240 sample households have no income on file, so most of their programs say "needs info". The Documents page and the Documents tab on a household help staff get from there to an answer: open the income papers, see which ones each program accepts and the published rule behind each answer, approve one request for what is missing, and confirm the income. Eligibility then updates.

"Usable" means a paper counts as evidence. "Eligible" means the household meets a program's rules. The app keeps the two apart.

Start with `/app/households/HH-0058?tab=documents` (one W-2, judged by four programs) and `/app/households/HH-0027?tab=documents` (from missing income to eligible).

### Who does what

| Step | Done by |
| --- | --- |
| Read the values on a paper | A stored reading, or an AI model when someone asks for a live reading |
| Check values and dates, compare papers with rules, list what is needed | Plain code in `src/lib/documents` |
| Word the request | A template, or the model, then checked by code |
| Correct values, settle questions, approve, confirm income | Caseworker |
| Decide eligibility | The rules engine in `src/lib/engine.ts` |

### What is real and what is not

- **Made up:** every household, employer and paper. Every paper is marked "SAMPLE, SYNTHETIC". The Documents pages have no upload. The Intake page can read an uploaded image, which the app says is not stored.
- **Stored by default:** paper readings are stored with the app. HH-0069 and HH-0073 are stored with a planted mistake, labelled on screen.
- **Live on request:** "Read it live" and "Word it" call the model on the server. Without an API key or Redis, or past the daily spending limit, the app uses the stored reading and the template and says so.
- **Nothing is sent:** approving a request saves it in this browser only.
- **Not confirmed by program staff:** the document rules come from published pages and guides, some of them old. Each shows its source and date. Open questions are listed on the Programs & rules page.
- **Roles are a demo setting in the browser.** Auditors cannot open papers in the app, but the sample pictures are ordinary public files, so this is not a security boundary.
- **Benefits:** SNAP, TANF or SSI meets the income test for LIHEAP, the modeled bill discount, Efficiency and Solar. It settles income, not paperwork, so LIHEAP can say "eligible" and still need papers. Weatherization does not count them, because the sources disagree.
- **Nothing has been measured.** The app makes no claim about time saved.

### Rebuild the generated files

    pnpm papers:build         # sample pictures and value positions (uses macOS fonts)
    pnpm salesforce:generate  # Salesforce rule records and test data

## Run locally

    pnpm install
    pnpm dev

## Credits

UI components adapted from ObsidianUI (MIT).
