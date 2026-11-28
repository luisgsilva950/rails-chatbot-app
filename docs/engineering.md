# Engineering conventions

## Project Brief

A simple, well-built **chatbot** powered by `ruby_llm`. The user opens a
page, types a message, and watches the assistant's reply stream back token
by token over **HTTP + Server-Sent Events (SSE)**. Conversations are
persisted so the user can come back and pick up where they left off.

The chat exposes scheduling, customer lookup, cash-flow, inventory, and
weather tools. Inventory and weather have focused domain agents under
`app/agents/`. Keep new features within the requested scope; do not add
unrelated authentication, multi-tenancy, or an admin dashboard.

**Tone:** clear, direct, helpful. The chatbot is a tool, not a personality.

**Language:** everything in **English** — user-facing strings, code,
schema, identifiers, and commit messages. Names that come from stored
data (e.g. the service catalog) keep their original spelling.

---

## Stack

| Layer        | Technology                                                |
| ------------ | --------------------------------------------------------- |
| Backend      | Ruby on Rails 8.1, Ruby 3.4.13                             |
| Database     | PostgreSQL 16 (primary + cache in production)                 |
| Cache        | Solid Cache                                               |
| Realtime     | AG-UI via `ag-ui-protocol` + `ActionController::Live`     |
| Frontend     | assistant-ui + React in ERB; Turbo navigation; esbuild   |
| Styling      | Plain CSS in `app/assets/stylesheets/` — small and boring |
| LLM          | `ruby_llm` (provider-agnostic; configured per env)        |
| Testing      | RSpec, FactoryBot, VCR, WebMock                           |
| Deploy       | Kamal 2 + Docker                                          |
| Local dev    | `docker compose up -d` (Postgres) + `bin/dev`             |

The user-requested AG-UI migration introduces a React chat island and an
esbuild asset build. Keep the rest of the application in Rails/ERB, with
plain CSS and Turbo navigation. No Vite, Tailwind, Sidekiq/Redis, ActionCable,
or background jobs: the reply streams inside the request. No OmniAuth/Pundit
until a real auth requirement appears. Add a tool only when the **second
consumer** appears.

---

## Core Philosophy

Three references guide every decision:

- **Sandi Metz** — small classes, single responsibility, simple OO.
- **Avdi Grimm** — confident code that doesn't hesitate. Convert at
  boundaries, fail explicitly, never silently return nil.
- **DHH** — Convention over Configuration. Use Rails the way it was
  designed. Resist the temptation to abstract too early.

The golden rule: **simplicity above all**. Every decision must pass YAGNI
and KISS. If a solution feels complicated, it's probably wrong. This is a
chatbot — keep it that way.

---

## Engineering Mindset

Think like a **principal engineer**: choose the simplest thing that solves
the problem. Clever code is not good code — clear code is good code.

### Plan before you code

For anything beyond a trivial change, plan first. Break it into small,
concrete steps. If the plan looks complex, simplify before writing code.

### Prefer model validations — always

Data integrity belongs in the model, not in POROs or controllers.

```ruby
class Message < ApplicationRecord
  belongs_to :conversation

  ROLES = %w[user assistant system].freeze

  validates :role,    presence: true, inclusion: { in: ROLES }
  validates :content, presence: true
end
```

### Eliminate conditional complexity

Avoid `if/else` chains. Prefer:

1. **Guard clauses** — return early, keep the happy path flat.
2. **Polymorphism** — replace conditionals with objects sharing an interface.
3. **Hash lookups / constants** — replace `if/elsif` chains with mappings.
4. **ActiveRecord scopes and validations** — let the framework do the work.
5. **Default values** — eliminate nil checks with sensible defaults.

```ruby
# Good
def call(message)
  return unless message.user?

  reply_to(message)
end
```

### When in doubt, simplify

- If a method needs an `else`, question whether the `if` is necessary.
- If a class needs more than one public method, question whether it's doing too much.
- If a feature requires more than 3 new files, question the approach.
- If you can't explain the solution in one sentence, it's too complex.

---

## Sandi Metz's Rules

1. **Classes ≤ 100 lines.**
2. **Methods ≤ 5 lines.**
3. **Methods take ≤ 4 parameters** (a hash counts as one).
4. **Controllers: a single instance variable passed to the view.**

Breaking a rule requires an explicit, justified comment.

---

## SOLID

SRP and DIP matter most.

### Single Responsibility

- **Models:** validations, associations, scopes, enums. Nothing else.
- **Controllers:** receive request → delegate → respond (or stream).
- **POROs:** one business operation, one public method (`#call`).
- **Views/partials:** presentation only.

### Dependency Inversion

High-level code depends on abstractions, not concrete implementations. Pass
collaborators in the constructor with sensible defaults so tests can swap
them.

```ruby
class Chat::Replier
  def initialize(agent: ChatAgent.new)
    @agent = agent
  end

  def call(chat, on_tool_call: nil, &on_chunk)
    @agent.call(chat, on_tool_call: on_tool_call, &on_chunk)
  end
end
```

---

## Confident Code (Avdi Grimm)

### Convert at the boundary

Validate and normalize input where it enters the system. Inside, trust it.

### Never return nil silently

Use exceptions, NullObject, or a sensible default — but don't hand back
`nil` and hope.

### Guard clauses over nesting

```ruby
def stream(conversation)
  return if conversation.discarded?
  return if conversation.messages.empty?

  perform_stream(conversation)
end
```

---

## Architectural Rules

### Controllers

- Thin: fetch data → delegate → render. ~5 lines per action.
- Stick to RESTful actions. Add custom actions only when truly needed.
- Never put business logic in `before_action`.

The streaming endpoint is `RunsController#create`: it acquires the chat's
run lock, accepts a validated AG-UI turn, sets the response headers, and
calls `Chat::ReplyStream`. This is the explicit request boundary; keep the
provider loop in `ChatAgent`.

### Models

- Embrace Active Record: validations, associations, scopes, enums.
- **Always prefer model validations.**
- **Callbacks scoped to the aggregate root only.** A `Message` callback
  may touch its `Conversation`. It must **not** call the LLM, send email,
  or trigger unrelated side effects.
- Cross-cutting side effects (LLM calls, streaming) → **explicit calls
  in the controller, delegated to a PORO**.

### Business logic extraction

When logic outgrows the model or controller, extract a PORO under
`app/services/`, organized by domain (`app/services/chat/`,
`app/services/llm/`).

- Single public entry point: `#call`.
- `VerbSubject` naming: `Chat::Replier`, `Chat::ReplyStream`.
- Receive collaborators in the constructor (kw args + defaults).

### Streaming (AG-UI over HTTP + SSE)

- Replies are generated inside `POST /chats/:chat_id/runs`, with JSON
  `RunAgentInput` and an SSE response. There are no background jobs or
  ActionCable.
- `Chat::ReplyStream` uses the `ag-ui-protocol` SDK's typed events and SSE
  encoder. Every frame contains one JSON event with a `type` discriminator.
  The former `chunk` / `tool` / `done` payloads and named `a2ui` event are gone.
- Emit run start, ordered text start/content/end, tool call start/args/end
  and results, then run finish. Tool-call end means arguments are complete;
  the tool result records execution. Errors use `RUN_ERROR`, never a fake
  successful finish, and the response stream always closes.
- PostgreSQL owns conversation history. Uploaded system messages, tool results,
  assistant text, and tool definitions cannot replace the server's history or
  registered Ruby tools. Validate the thread, new user turn, and action at
  the request boundary; reject malformed, duplicated, and concurrent turns.
- Choices remain A2UI v0.9.1 Row/Button/Text operations. Carry both creation
  and component updates in an AG-UI `ACTIVITY_SNAPSHOT`, with
  `activityType: "a2ui-surface"` and `content.a2ui_operations`.
- assistant-ui converts that activity to its `present` tool UI. Its action
  hook sends a selection as `forwardedProps.a2uiAction.userAction`. Validate
  the action against the chat's pending choices and persist the selected
  text as a normal user message. This is a completed tool turn followed by
  a new user turn, not an agent approval/interrupt flow.
- Canonical message snapshots reconcile persisted message IDs and server-side
  action replies with the browser. Preserve pending choices on reload from
  their saved tool call; never execute the tool again to reconstruct the UI.
- Keep the same-origin session and CSRF check. Set `Content-Type:
  text/event-stream`, `Cache-Control: no-cache`, and `X-Accel-Buffering: no`.
- A streaming request holds a Puma thread and a database connection. Size
  `RAILS_MAX_THREADS` and the connection pool with that in mind.

See [ADR 0002](adr/0002-ag-ui-assistant-ui.md) for the button round trip,
SDK compatibility boundaries, and validation contract.

### Routing

- RESTful. Prefer `resources` and `resource`.
- Runs are **nested under chats**; messages and their identities belong to
  the persisted chat.
- Max 2 levels of nesting.

---

## Frontend conventions

- Rails serves ERB pages. Mount one assistant-ui React chat on the show page;
  Turbo remains responsible for navigation. Unmount on Turbo cache/navigation
  so requests, subscriptions, and React roots do not leak between chats.
- Use `HttpAgent` and `useAgUiRuntime` for the AG-UI connection. Do not add a
  custom SSE parser or duplicate assistant-ui's message/composer state machine.
- Use assistant-ui primitives for the thread, messages, composer, and tool
  UI. Register the library's generative `present` renderer and action hook
  for A2UI; do not rebuild Row/Button/Text through direct DOM manipulation.
- Use plain CSS in `app/assets/stylesheets/`, without a second design system.
  npm/esbuild builds into `app/assets/builds/`; only source and lockfiles are
  committed. Production serves fingerprinted Propshaft assets.
- English UI labels come from `config/locales/en.yml`, serialized safely by
  the ERB host. Never interpolate model text into JavaScript or raw HTML.
- Render Markdown with an HTML-safe React renderer. Keep scriptable URLs and
  model-supplied HTML inert. Labels and action values remain untrusted data.
- Preserve labelled input, a live message log, keyboard-operable buttons,
  visible focus states, loading feedback, and a recoverable error state.
- Test the actual AG-UI runtime/converter at the fetch boundary and the full
  Rails/browser round trip. A hand-written test renderer cannot prove library
  compatibility.

---

## LLM Conventions (`ruby_llm`)

- **The main chat goes through `Chat::Replier`**, which delegates to `ChatAgent`
  on the existing persisted `Chat`. `ChatAgent` owns model configuration,
  instructions, tools, and the `step` loop, pausing after valid choices.
  Evaluations invoke that same path through `Evaluations::ChatAdapter`,
  capturing actual `Chat::ReplyStream` SSE output for response-component checks.
  `acts_as_chat` remains the persistence boundary, not a separate client layer.
- **Invoked from the request through `Chat::ReplyStream`**, which writes
  the reply to the SSE response stream — never called directly from a
  controller action body.
- `acts_as_chat` persists every assistant message (`role: "assistant"`,
  content, token usage if available) once on completion.
- **Streaming:** `Chat::ReplyStream` yields chunks from `Chat::Replier`
  and writes each one as an SSE event. The full message is saved once on
  completion — never persist partial content mid-stream.
- Errors are caught, logged (without prompt body), and surfaced to the
  UI as a friendly English string.
- API keys live in **encrypted credentials** or environment variables.
  Never in source.

The concrete lifecycle lives in
[`Chat::ReplyStream`](../app/services/chat/reply_stream.rb) and its AG-UI
adapter. Evaluations call that same path rather than inventing separate
protocol evidence.

---

## Data Modeling

### Language

- **All schema, code, and identifiers in English.**
- **All user-facing strings in English via `t('…')`.** Never hardcode
  user strings.

### Schema

- Snake_case plural tables. Snake_case columns.
- Timestamps on every table.
- `null: false` wherever the domain demands it.
- Foreign keys at the DB level (`foreign_key: true`).
- Indexes on FKs and on columns used in `WHERE` / `ORDER BY`.
- Use JSONB for flexible payloads (e.g. `Message#metadata` for token
  usage or tool calls if/when they appear).

### Enums

Enums must be **explicit, readable strings — never integers**. Reading a
row in `psql` should tell you what the value means without consulting Ruby.

- The DB column is `string`, `null: false`, with a `CHECK` constraint or
  Postgres native `ENUM` type listing every allowed value.
- The Rails enum maps each symbol to its **string** backing.
- Constants list the values in one place; the enum and the validation read
  from that constant.
- Add an index on the column when it's used in `WHERE`/`ORDER BY`.

```ruby
# Migration
class CreateMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :messages do |t|
      t.references :conversation, null: false, foreign_key: true
      t.string  :role,    null: false
      t.string  :status,  null: false, default: "pending"
      t.text    :content, null: false
      t.timestamps
    end

    add_check_constraint :messages,
      "role IN ('user','assistant','system')",
      name: "messages_role_check"

    add_check_constraint :messages,
      "status IN ('pending','streaming','completed','failed')",
      name: "messages_status_check"

    add_index :messages, :status
  end
end
```

```ruby
# Model
class Message < ApplicationRecord
  ROLES    = %w[user assistant system].freeze
  STATUSES = %w[pending streaming completed failed].freeze

  enum :role,   ROLES.index_with(&:itself)
  enum :status, STATUSES.index_with(&:itself), default: "pending"

  validates :role,   presence: true, inclusion: { in: ROLES }
  validates :status, presence: true, inclusion: { in: STATUSES }
end
```

`ROLES.index_with(&:itself)` produces `{ "user" => "user", ... }`, which
makes Rails store the literal string. Never write `enum :role, %i[user
assistant system]` — that maps to integers (`0`, `1`, `2`) and ruins
auditability.

For sets that change rarely and need DB-level enforcement, prefer a
**Postgres native `ENUM` type** over a `CHECK` constraint:

```ruby
def up
  create_enum :message_role, %w[user assistant system]
  add_column :messages, :role, :message_role, null: false
end
```

### Multi-database (gotcha)

Production uses separate primary and cache databases. Development and
test each use a single database, as defined in `config/database.yml`.
After a schema or migration change, run `bin/rails db:prepare` for the
relevant environment. Do not add production services to local setup unless
the requested workflow needs them.

---

## Security

- Don't log message content or LLM prompts/responses verbatim. Tag logs
  with `conversation_id` only.
- Rate-limit message creation per IP / conversation (Rails 8
  `rate_limit`).
- CSRF tokens on every form. The SSE stream is the response to the
  authenticated message `POST` — same session/cookie, same CSRF check.
- LLM provider API keys via `Rails.application.credentials` or ENV.
  Never hardcoded, never in logs.
- Sanitize what you render. The chatbot's reply is **plain text** by
  default; if Markdown is rendered, render it through a safe pipeline.

---

## Testing

**Test behavior, not implementation.** Integration tests are the default.

### Mandatory

- Behavior changes ship with tests. Documentation-only changes require
  checking commands, links, and instruction consistency.
- **100% line and branch coverage on every feature.** Measured with
  `simplecov` and enforced in CI.
- Untestable code is a design smell — refactor until it's testable.
- Truly uncoverable code carries an explicit `# :nocov:` block with a
  one-line justification. Reviewed case by case.
- Bug fixes start with a regression test that fails before the fix.

### Principles

- **RSpec.** Do not introduce Minitest.
- Tests hit a **real Postgres**. Never mock Active Record.
- Mock only **external boundaries** — the LLM provider. Use VCR
  cassettes filtered for API keys.
- Use FactoryBot factories. Keep them minimal.
- Tests are independent — no order dependencies, no shared mutable
  state.

### Layers (in order of preference)

1. **Request specs** — primary layer. Happy path (including the SSE
   body) + validation failure + rate-limit / auth where applicable.
2. **Model specs** — validations, scopes, instance methods.
3. **Agent and PORO specs** — `ChatAgent`, domain agents, and `Chat::ReplyStream`,
   with provider HTTP mocked and real PostgreSQL persistence.
4. **System specs** — Capybara for one golden path: send a message, see
   the streamed reply appear.

---

## What NOT to do

| Anti-pattern                              | Why                                                                 |
| ----------------------------------------- | ------------------------------------------------------------------- |
| Service objects for trivial CRUD          | Indirection with no value.                                          |
| Callbacks triggering external effects     | Hidden, untestable, ordering nightmares.                            |
| LLM logic inline in a controller          | Controllers orchestrate. Logic lives in a PORO (`Chat::ReplyStream`). |
| Sidekiq, Solid Queue, ActionCable         | The reply streams inside the request over SSE. No async pipeline.  |
| Hardcoded user strings                    | Always `t("...")`, even with one locale.                            |
| Tailwind, shadcn, styled-components       | Not part of this stack. Plain CSS only.                             |
| Additional frontend runtimes or SPA routers | The assistant-ui island and Rails/Turbo already own navigation.   |
| Service objects without `#call`           | Single public entry point keeps POROs honest.                       |
| `app/services/` grab-bag                  | Use domain-named subfolders (`chat/`, `llm/`).                      |
| Non-English schema/code                   | Codebase must be universally readable.                              |
| `rescue Exception`                        | Use `rescue StandardError` or specific exceptions.                  |
| Logging full prompts/responses            | Privacy + cost noise. Log IDs and metadata only.                    |
| API keys in source                        | Credentials or ENV — always.                                        |
| Adding gems "we might need"               | Wait until the second consumer appears.                             |
| Integer-backed enums in the DB            | Always store the literal string. See the Enums section.             |

---

## Naming

- Classes: nouns or `VerbSubject` for POROs (`Chat::Replier`,
  `Chat::ReplyStream`).
- Methods: descriptive verbs.
- Variables: descriptive. No abbreviations.
- Scopes: composable (`recent`, `with_pending_reply`).
- No `get_` / `set_` prefixes — Ruby doesn't use them.

---

## i18n

- Every user-facing string goes through `t("...")` and lives in
  `config/locales/en.yml`.
- Tone: clear, direct, helpful. No forced legalese, no slang.
- Keep keys nested by feature: `conversations.created`, `messages.failed`.

---

## RuboCop

- `rubocop-rails-omakase` is the base style.
- **Zero offenses required** — enforced in CI.
- Disable rules only with an explicit, justified `# rubocop:disable`
  comment.
- Run `bin/rubocop` to check style. Use `bin/rubocop -a` for safe
  autocorrections; `-A` also applies unsafe corrections and needs review.

---

## Common commands

See [the agent workflow](agent-workflow.md) for native and Docker setup,
RSpec, and CI commands. Read [the repository instructions](../.github/copilot-instructions.md) first
for the repository-wide working agreement.

---

## PR checklist

- [ ] Single responsibility per class?
- [ ] Classes ≤ 100 lines, methods ≤ 5 lines?
- [ ] Controllers thin (≤ 5 lines per action, one ivar to the view)?
- [ ] Business logic in POROs, not controllers?
- [ ] Validations on the model — not in POROs / controllers?
- [ ] Runtime LLM calls go through `Chat::Replier` / `ChatAgent` (main chat,
      streamed by `Chat::ReplyStream`) or a domain agent; evaluations use agents directly?
- [ ] Strings in `en.yml`, accessed via `t(...)`?
- [ ] Request / PORO specs cover happy path + failure?
- [ ] **100% line + branch coverage on new/changed code** (`simplecov`)?
- [ ] No mocks for Active Record? VCR for the LLM provider only?
- [ ] `bin/rubocop` passes with zero offenses?
- [ ] No prompt content / response bodies in logs?
