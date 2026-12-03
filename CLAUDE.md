# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a Salesforce DX project containing a demo Salesforce Agent (AI conversational agent) built with Salesforce's Agentforce platform. The project uses API version 67.0 (`sourceApiVersion` in `sfdx-project.json`) and follows Salesforce metadata format conventions.

## Commands

```bash
# Linting
npm run lint                  # Lint Aura and LWC JavaScript

# Testing
npm run test:unit             # Run LWC unit tests (Jest)
npm run test:unit:watch       # Watch mode
npm run test:unit:debug       # Debug mode
npm run test:unit:coverage    # With coverage report

# Formatting
npm run prettier              # Format all files (Apex, XML, HTML, CSS, YAML)
npm run prettier:verify       # Check formatting without writing

# Salesforce CLI
sf org login web                                    # Authorize an org
sf project deploy start --source-dir force-app      # Deploy all metadata
sf project retrieve start --source-dir force-app    # Pull org changes locally
sf apex run --file scripts/apex/hello.apex          # Run anonymous Apex

# Agent Script Recipes (vendored reference agents, see Architecture below)
sf project deploy start -d agent-script-recipes/force-app             # Deploy the 26+ recipe agents (Employee Agents)
npm run setup:service-agent                                           # Create agent user + deploy prep for the Service Agent recipe
sf project deploy start -d agent-script-recipes/force-app-service     # Deploy the CustomerServiceAgent recipe
```

Pre-commit hooks run automatically via Husky + lint-staged: Prettier formatting + ESLint + Jest on staged LWC files.

The default target org is `DeveloperEditionOrg` (alias of the `hub` Dev Hub user) (configured in `.sf/config.json`).

## Tooling

The `salesforce-development@claude-plugins-official` plugin (v2.5.0, installed at user scope) is connected. It provides ~37 skills, slash commands under `/salesforce-development:*`, a SessionStart banner hook, and **three MCP servers**. Inspect with `claude plugin list`, `/mcp`, or `/salesforce-development:status`.

### Tool preference order

Work the list top-down and stop at the first tier that can do the job:

1. **A plugin skill, if one owns the task.** The plugin's own hook requires this, and the skill decides whether to drive MCP or the CLI underneath — so dispatching the skill already satisfies "prefer MCP". E.g. `platform-apex-generate`, `automation-flow-generate`, `platform-soql-query`, `platform-custom-object-generate`, `platform-metadata-deploy`.
2. **An MCP tool directly**, for a narrow lookup or a validation pass where no skill is needed — see the table below.
3. **`sf` CLI (always with `--json`)**, for everything MCP cannot reach — anything that actually talks to the org.
4. **Direct REST / Metadata API**, only when none of the above fit.

### Prefer MCP for these

| Server                        | Key tools                                                                                                                                                                                                                                                                       | Use it when                                                                                                                                                                                                                      |
| ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `salesforce-api-context`      | `search_metadata_types`, `get_metadata_type_context`, `get_metadata_type_fields`, `get_metadata_type_fields_properties`, `get_metadata_type_sections`, `get_data_and_tooling_api_context`                                                                                       | Answering schema questions offline — field API names/types/properties for standard sObjects and the Tooling API, or the XML shape and required flags of any Metadata API type. Load it alongside **any** `*-meta.xml` authoring. |
| `salesforce-lsp`              | `apex_diagnostics`, `lwc_diagnostics`, `validate_soql`, `complete_soql`, `check_soql_selectivity`, `extract_soql_from_apex`, `apex_hover`, `apex_completion`, `apex_documentSymbol`, `lwc_definition`, `lwc_hover`, `lwc_workspace_symbols`, `refresh_org_schema`, `lsp_health` | Catching compile errors and bad SOQL **before** spending a deploy cycle. Run `apex_diagnostics` / `lwc_diagnostics` on every file you write or edit, and `validate_soql` + `check_soql_selectivity` on every query.              |
| `salesforce-metadata-experts` | `execute_metadata_action` (`metadataType`, `actionName`, `parameters`)                                                                                                                                                                                                          | Generating or validating the metadata types it covers — FlexiPage, CustomTab, CustomApplication, Flow, ExperienceSite\*. This is the engine behind `automation-flow-generate`.                                                   |

### Still `sf` CLI — no MCP equivalent exists

These MCP servers are reference, static-analysis, and metadata-authoring only. They never call the org for data and cannot perform org operations. Don't go hunting for an MCP tool for:

- Org auth and switching — `sf org login web`, `sf config set target-org`
- Deploy, validate, quick-deploy, retrieve, destructive deploy — `sf project deploy|retrieve ...`
- Data operations — `sf data query|create|update|import tree|export tree`, bulk loads
- Apex test runs, anonymous Apex, debug logs — `sf apex run test|run|get log`
- Scratch orgs and snapshots, `package.xml` generation, source-tracking resets

Two caveats worth remembering:

- `salesforce-api-context` only knows **standard** objects. For custom `__c` objects and fields, describe the live org: `sf sobject describe --sobject My_Object__c --json`.
- After a deploy changes schema, call `refresh_org_schema` so the LSP's cached org schema stops reporting stale SOQL errors.

## Architecture

### Metadata Structure

All Salesforce metadata lives under `force-app/main/default/`. Files follow Salesforce conventions — each component has a `-meta.xml` descriptor alongside it. The project contains broad org metadata retrieved from the `DeveloperEditionOrg` org: objects, flows, profiles, permission sets, layouts, reports, dashboards, and more. The `lwc/`, `aura/`, `classes/`, and `triggers/` directories are currently empty — all custom logic is in the AI Agent.

Note: the org does not currently contain a `Demo` AiAuthoringBundle (it has `Demo_Employee_1`, `Demo_Employee_2`, `Agentforce_Service_Agent_1`), so the local `Demo.agent` is not retrieved from it. `manifest/package.xml` has been pruned of components the org cannot return; retrieves still report errors for some standard list views that exist only as local files.

### AI Agent

The core of this project is the Salesforce Agent defined at:
`force-app/main/default/aiAuthoringBundles/Demo/Demo.agent`

The agent is a messaging/conversational agent with an entry router and ten subagents:

- **agent_router** — entry point; classifies intent and dispatches based on `@variables.isVerified`
- **ServiceCustomerVerification** — authenticates the customer before any sensitive data is touched
- **CaseManagement**, **AccountManagement**, **ReservationManagement**, **DeliveryIssues**, **OrderInquiries** — business subagents, reachable once verified
- **GeneralFAQ** — answers from the knowledge base, no verification required
- **escalation** — hands off to a live human agent (via `@utils.escalate`)
- **off_topic** — redirects out-of-scope requests
- **ambiguous_question** — asks clarifying questions

Agent flow uses special directives in the agent's custom, indentation-based script format (not standard YAML):

- `@utils.transition to @subagent.<name>` — transitions between subagents, optionally guarded by an `available when` condition
- `@utils.escalate` — hands the conversation to a human agent
- `@actions.<name>` — invokes a tool/action (a Flow, Apex, or built-in action)
- `@variables.<name>` / `@outputs.<name>` — reads/writes agent state, or reads a field from the action just called
- `@MessagingSession.` / `@MessagingEndUser.` / `@Contact.` — Salesforce linked variable bindings

Variables come in two kinds:

- **`linked`** — read-only bindings to Salesforce session/user data (e.g. `EndUserId`, `ContactId`)
- **`mutable`** — agent-managed state, either `Internal` (hidden from users) or `External` (e.g. `emailCaseId`)

The agent has built-in safety rules (blocks prompt injection, refuses to reveal system instructions) and supports localization (default: `en_US`, additional: `en_GB`).

### Agent Explorer (demo/visualization tool)

`agent-explorer/` is a standalone React + Vite app (own `package.json`, not part of any SFDX package directory, not deployed to the org) that visualizes the `Demo` agent above for explaining it to engineers and PMs: a flow diagram of the router/subagent/transition graph with a click-through detail panel, a variables table, and an overview with a legend for the script directives. `npm run dev`/`build` inside `agent-explorer/` first regenerate `src/data/agent.generated.json` by parsing the real `Demo.agent` file (`scripts/parse-agent.mjs`), so the app can't drift from the actual agent config. See `agent-explorer/README.md`.

### Agent Script Recipes (vendored reference agents)

`agent-script-recipes/` is a vendored copy of [trailheadapps/agent-script-recipes](https://github.com/trailheadapps/agent-script-recipes), added as two extra, non-default package directories in `sfdx-project.json`:

- `agent-script-recipes/force-app` — 26+ small standalone **Employee Agent** recipes, one Agent Script concept each, organized in four learning phases (`01_languageEssentials`, `02_actionConfiguration`, `03_reasoningMechanics`, `04_architecturalPatterns`), plus a `future_recipes/` folder of additional in-progress recipes. Each recipe is its own `aiAuthoringBundles/<Name>/<Name>.agent` bundle with a companion `README.md` explaining the concept.
- `agent-script-recipes/force-app-service` — one full **Service Agent** example (`CustomerServiceAgent`), structurally similar to this project's own `Demo` agent (it also needs a `default_agent_user`, provisioned via `npm run setup:service-agent`).

Supporting files were vendored alongside: `agent-script-recipes/data/` (sample records + `data-plan.json` for `sf data import tree`) and `agent-script-recipes/scripts/` (the service-agent user setup/cleanup scripts, wired into the root `package.json` as `setup:service-agent` / `clean:service-agent`). See `agent-script-recipes/README.md` for the full deployment walkthrough — no metadata name collisions with `force-app/` were found (checked classes, flows, permission sets, objects, and agent bundles), so both can be deployed into the same org. These recipes are reference/example material, not part of the `Demo` agent itself — don't wire them into `Demo.agent`'s subagent routing unless asked.

### Apex Authoring

`AdditionalRules/apex_rules.md` is the Apex authoring skill — load it (via `/generating-apex`) whenever creating or refactoring Apex classes, triggers, or invocable methods. It defines:

- Naming conventions, layering (Service / Selector / Domain), and class-type templates
- Hard-stop constraints (SOQL/DML outside loops, sharing keywords, no `@future`, bind variables)
- Required deliverables: `.cls`, `.cls-meta.xml`, and a test class (generated via `generating-apex-test`)
- A three-phase workflow: Author → Validate (code analyzer + tests) → Report

This local skill coexists with the plugin's `platform-apex-generate`. `apex_rules.md` stays authoritative for naming, layering, and the hard-stop constraints; use the `salesforce-lsp` MCP tools (`apex_diagnostics`, `validate_soql`, `check_soql_selectivity`) for its Validate phase before running the code analyzer or deploying.

### Code Quality

ESLint uses modern flat config (`eslint.config.js`) with separate rules for Aura (with Locker Service restrictions) and LWC (recommended rules + wire adapter handling in tests). Prettier is configured with the `@prettier/plugin-xml`, `prettier-plugin-apex`, and LWC HTML parser overrides — no trailing commas (Salesforce style).

## Salesforce CLI Deployment

See **Tooling → Tool preference order** above first: prefer the `platform-metadata-deploy` / `platform-deploy-validate` skills, and clear `apex_diagnostics` / `lwc_diagnostics` locally before any deploy.

Deploy specific metadata types via the package manifest:

```bash
sf project deploy start --metadata-dir manifest/package.xml
```
