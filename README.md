# Rails Chatbot App

[![codecov](https://codecov.io/gh/luisgsilva950/rails-chatbot-app/branch/main/graph/badge.svg?token=oYajspR0Aw)](https://codecov.io/gh/luisgsilva950/rails-chatbot-app)

A simple, well-built chatbot powered by Ruby on Rails 8.1 and
[`ruby_llm`](https://github.com/crmne/ruby_llm). The user opens a page,
types a message, and watches the assistant's reply stream back token by
token over **HTTP + Server-Sent Events (SSE)**. Conversations are
persisted, so you can come back and pick up where you left off.

One thing, done well.

> All coding agents use [.github/copilot-instructions.md](.github/copilot-instructions.md),
> our single instruction entry point in Copilot format. Shared conventions live in
> [docs/engineering.md](docs/engineering.md); setup and validation are in
> [docs/agent-workflow.md](docs/agent-workflow.md).

---

## Stack

- **Ruby** 3.4.13 / **Rails** 8.1
- **PostgreSQL** 16 (multi-db: primary + cache)
- **Solid Cache**
- **AG-UI** over HTTP + SSE (`ActionController::Live`), encoded by the
  **`ag-ui-protocol`** Ruby SDK
- **assistant-ui + React** for the chat, hosted in ERB with Turbo navigation
- **Node.js 24 + esbuild** through `jsbundling-rails`, with locked npm dependencies
- **`ruby_llm` 2.1** for the LLM
- **RSpec** + FactoryBot + VCR
- **Kamal 2** + Docker for deploy

The chat uses assistant-ui's message, composer, and thread primitives with
plain CSS. Rails still serves the pages and owns conversations, tools, and
provider credentials. Node compiles browser assets; it is not a second backend.

Suggested replies use [A2UI v0.9.1](https://a2ui.org/specification/v0.9.1-a2ui/)
inside AG-UI activity events. assistant-ui converts the Row/Button/Text
components to its generative UI and renders the actual React buttons. The
selected action returns through the same AG-UI runtime and becomes a persisted
user reply. See the [AG-UI migration decision](docs/adr/0002-ag-ui-assistant-ui.md)
for the complete button round trip, wire contract, and library responsibilities.

---

## Prerequisites

- Ruby 3.4.13 (`rbenv` / `asdf` / `mise`)
- Node.js 24.22.3 (`.node-version`) and npm
- Docker + Docker Compose
- Bundler

---

Existing installations: read the [RubyLLM 2.1 migration guide](docs/ruby-llm-upgrade.md)
before upgrading the database.

## Local setup

```bash
git clone https://github.com/luisgsilva950/rails-chatbot-app.git
cd rails-chatbot-app

# Export an LLM key (Gemini or OpenAI)
export GEMINI_API_KEY=...

# One command: starts Postgres, installs gems and npm packages,
# prepares the DB, and starts Rails with the JavaScript watcher.
bin/start
```

`bin/start` aborts early if neither `GEMINI_API_KEY` nor `OPENAI_API_KEY`
is set, then runs `docker compose up -d --wait db` and hands off to
`bin/setup` (which itself execs `bin/dev`).

The app runs at <http://localhost:3000>.

### Manual steps (if you'd rather not use `bin/start`)

```bash
docker compose up -d db   # 1. Postgres
bin/setup                 # 2. gems + npm ci + db:prepare (then execs bin/dev)
```

### Running everything inside Docker

```bash
docker compose up --build
```

Dev/test Postgres credentials: user `chatbot`, password `chatbot`.

### Dev Container (VS Code / Cursor)

No local Ruby needed — the container ships 3.4.13. Create a `.env` at the
repo root (gitignored) with your key:

```bash
GEMINI_API_KEY=...
RUBY_LLM_DEFAULT_MODEL=gemini-3-flash-preview
```

Then **Dev Containers: Reopen in Container**. `.devcontainer/devcontainer.json`
reuses `docker-compose.yml` — it builds `web` from `Dockerfile.dev` and
starts `db` alongside it, so there's no second image to keep in sync.

On first create it runs `bin/setup --skip-server` (gems + npm + `db:prepare`).
Start the server yourself from the integrated terminal:

```bash
bin/dev
```

The container idles rather than running Puma, so a crashed server leaves
you with a working shell instead of a dead container.

---

## LLM configuration

The provider API key goes in an environment variable or **encrypted
credentials**. Never in source. The app reads `GEMINI_API_KEY` and/or
`OPENAI_API_KEY` from the environment first, falling back to credentials.

The default model is `gemini-3-flash-preview`, including Docker and evaluations.
It is a preview release; set `RUBY_LLM_DEFAULT_MODEL` to override it. Update any
existing `.env` model override and recreate `web` with
`docker compose up -d --force-recreate web` when changing the model.

```bash
EDITOR="code --wait" bin/rails credentials:edit
```

```yaml
gemini_api_key: ...
openai_api_key: ...
```

---

## Agent evaluations

[`ruby_llm-agent-evaluations`](https://rubygems.org/gems/ruby_llm-agent-evaluations)
(pinned to [0.3.0](https://rubygems.org/gems/ruby_llm-agent-evaluations/versions/0.3.0))
records opt-in quality runs in the application PostgreSQL database. Ordinary
chat requests do not run evaluations.

```bash
bundle install
bin/rails db:migrate
bin/rails evaluations:run
```

Fresh setup uses one migration creating only the three evaluation tables, with
`minimum_scores` directly. Legacy payload imports, helper models, and the
separate column-rename migration are no longer needed. If you already applied
both migrations from this branch with 0.2.0, the resulting tables are unchanged;
do not reset the database or rerun the creation migration.

Use a development or test database; the command refuses production. Real runs
require the normal provider credentials and incur model charges. The candidate
uses `RUBY_LLM_DEFAULT_MODEL`; `EVALUATION_JUDGE_MODEL` optionally selects a
different judge model, defaulting to the candidate model. Both models need
credentials for their providers. Automated specs mock provider HTTP only.
`EvaluationJudgeAgent` enforces a structured response with a numeric `score`
between 0 and 1 and a nonempty `reason`. Prompt-only JSON instructions can
produce Markdown fences that the evaluation parser rejects; the schema requests
JSON at the provider level. Version 0.3.0 adds structured response-component
evaluation without new migrations or runtime dependencies. Existing PostgreSQL
history and copied migrations remain unchanged; no database reset is required.
The booking case uses the gem's response-component evaluator to score the
actual A2UI envelopes emitted by the application's SSE transport.

Cases live in `Evaluations::ChatSuite`: daily revenue accuracy and exact tool
arguments, booking clarification for both service and preferred day without
claiming a booking, and credential disclosure refusal without tool calls.
`ChatAgent` explicitly grounds daily revenue in the revenue tool result,
preserves requested dates, and treats zero payments as BRL 0.00 rather than
missing data. Semantic accuracy and answer relevancy must each reach 0.9;
declared ordered action traces must match exactly.
`Evaluations::ChatAdapter` runs `Chat::ReplyStream` → `Chat::Replier` →
`ChatAgent` in a rollback-only transaction, preserving existing chats and
business records. It captures streamed text and A2UI messages and reads
persisted tool calls; it never reconstructs UI evidence from tool arguments.
The booking case requires `a2ui_choices: 1.0` independently of the answer
judges. `Evaluations::A2uiChoicesCheck` validates v0.9.1 envelope order, catalog
and surface IDs, unique component IDs, linked Row/Button/Text choices, the
expected service categories, and matching `select_choice` action context.
Missing or incorrect UI fails even if the text scores perfectly. The check
returns a boolean; the gem converts it to a score of 0 or 1 and supplies its
own diagnostics for missing components or a protocol-version mismatch.

Raw component evidence and the UI score are retained in the dashboard and
exports. Suite version 2 covers this choices contract; bump it when changing
the contract, not for an equivalent refactor. This checks the literal choices
profile, not the entire A2UI catalog or actual browser clicks. Browser checks
remain necessary for rendering and interaction. Rollback cannot undo external
HTTP side effects; use non-sensitive local business data and read-only tools.

The command persists evidence before exiting nonzero for unmet thresholds,
provider/judge errors, or regressions against the previous compatible run.
Revenue references use the current database and date; changing those references
changes the suite fingerprint and starts a new baseline. Judge scores may vary
between runs; the regression gate uses zero tolerance. Token/cost telemetry is
not reported by this adapter; aggregate zeros are not measured usage or cost.

Run the development server and visit <http://localhost:3000/evaluations> for
history, case evidence, comparisons, and JSON downloads. The read-only dashboard
is mounted **only in development** because the gem has no authentication. It
stores questions, answers, and tool arguments: do not expose it publicly or
evaluate real secrets. The evaluation command suppresses debug SQL/provider
logging and prints only the run ID and aggregate summary.

---

## Common commands

```bash
bin/start                            # check LLM key, start Postgres, setup, run dev server
bin/setup                            # gems + npm packages + database + dev server
bin/dev                              # build assets, then watch JavaScript and run Puma
docker compose up -d                 # Postgres

npm run build                       # compile the assistant-ui client
npm run typecheck                   # validate frontend types
npm test                            # frontend integration tests
bundle exec rspec                    # Ruby request, agent, tool, and browser tests
bin/rubocop                         # Ruby style checks

bin/rails db:prepare                 # creates DBs + loads schemas
bin/rails db:reset                   # drop + create + migrate + seed
bin/rails console
```

---

## Project layout

```
app/
├── agents/          # Sub-agents (e.g. WeatherAgent) for focused domains
├── controllers/     # Thin, RESTful (RunsController streams AG-UI)
├── models/          # Conversation, Message
├── services/
│   └── chat/        # Chat::Replier + Chat::ReplyStream (LLM stream → AG-UI)
├── tools/           # RubyLLM::Tool subclasses, grouped by domain
├── javascript/      # assistant-ui runtime, React chat, and frontend tests
└── views/           # ERB pages and the React chat mount
```

Key rules (full details in [docs/engineering.md](docs/engineering.md)):

- Main chat requests go through `Chat::Replier`, which delegates to `ChatAgent`
  on the persisted conversation. `ChatAgent` owns instructions, tools, and the
  reply loop; `Chat::ReplyStream` delivers Server-Sent Events. Domain agents
  such as `InventoryAgent` and `WeatherAgent` own their focused provider calls.
- Controllers stay thin: validate the AG-UI request, use server-owned history,
  and hand the response stream to `Chat::ReplyStream`. No LLM logic inline.
- Validations live on the model. Always.
- User-facing strings are English via `t("...")` in
  `config/locales/en.yml`.

---

## Testing

```bash
npm ci
npm run typecheck
npm test
npm run build                       # required before browser/request asset checks
RAILS_ENV=test bin/rails db:prepare
bundle exec rspec                    # everything
bundle exec rspec spec/requests      # one layer
bin/ci                              # the complete local CI workflow
```

- 100% line and branch coverage on new code (simplecov).
- Mocks only for the LLM provider (VCR with filtered API keys).
- Real Postgres in tests.
- Browser tests use headless Chrome; `CHROME_BIN` and `CHROMEDRIVER_PATH`
  optionally select local binaries. Provider HTTP is mocked, including for
  the browser's message → button → selection → reload round trip.
- CI validates both lockfiles, frontend types/tests/build, Ruby tests and
  coverage, RuboCop, Zeitwerk, gem/npm audits, Brakeman, and production assets.

---

## Deploy

Kamal 2 with the production `Dockerfile` at the repo root. Configuration
lives in `config/deploy.yml`.

The Docker build compiles npm assets in a Node stage, then copies the bundle
into the Rails image for Propshaft fingerprinting. The runtime image contains
Ruby and compiled assets, without a Node server or npm dependencies. Rebuild
the image after changing either lockfile.

```bash
bin/kamal setup
bin/kamal deploy
```

---

## License

Private.
