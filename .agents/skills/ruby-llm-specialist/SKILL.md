---
name: ruby-llm-specialist
description: >
  Use for RubyLLM development and review in this Rails app: chats, messages,
  agents, tools, prompts, schemas, AG-UI/SSE, file stores, observability,
  evaluations, and version upgrades. Not for general Rails work.
---

# RubyLLM Specialist

## Start with the installed version

- `Gemfile.lock` is the authority. This skill covers RubyLLM **2.2.3**
  (`~> 2.2.0`) and `ruby_llm-agent-evaluations` **0.3.0**. Read the matching
  guide and check the installed source (`bundle info ruby_llm --path`) for
  ambiguous behavior. The [documentation index](https://rubyllm.com/llms.txt)
  identifies its version; `/next/` tracks unreleased code, `/v1/` does not
  apply. The gem also [ships its own version-matched skill](https://rubyllm.com/ai-coding-assistants.md).
- Read `docs/engineering.md`, `docs/ruby-llm-upgrade.md`, and the files
  that own the relevant behavior. Separate upstream defaults from app
  policy. On upgrade, refresh this skill and recheck any private gem APIs
  the app uses.
- Use `acts_as_chat` and `acts_as_message` directly. `use_new_acts_as` is
  ignored in 2.x; don't set it. Keep the app's `Chat` and `Message` records
  and gem-owned `ruby_llm_*` associations. A Rails-backed `RubyLLM::Agent`
  uses `chat_class`; a plain agent needs no AR record.

## How this app runs a turn

- `POST /chats/:chat_id/runs` → `RunsController` → `Chat::RunLock` and
  `Chat::RunInput` → `Chat::ReplyStream` → `ChatAgent`. `ChatAgent` owns
  model selection, instructions, and tools; the persisted chat's `complete`
  runs the loop. Don't add a client wrapper or call the model in the controller.
- The wire contract is typed **AG-UI 1.0 over SSE**, encoded by
  `ag-ui-protocol` and consumed by assistant-ui. Use `before_tool_call`
  and `after_message` at the existing boundaries. Pair tool calls and results
  using RubyLLM's stable call ID, not the raw provider ID. `Chat::AgUiHistory`
  supplies snapshots and initial history. Keep terminal success and error
  events distinct and close the stream in `ensure`.
- Let `acts_as_chat` persist assistant and tool messages. Tool-call-only
  assistant rows can have empty content and are needed in model history.
  Don't validate `Message#content` for presence or manually save chunks.
  Don't send system instructions, thinking, or private tool payloads to
  the browser. Publishing a tool payload is opt-in, including on replay.
- No jobs or Action Cable for chat. The gem's claims protect model and tool
  execution; the app lock also covers accepting AG-UI input, deduplication,
  and the SSE response. Gem leases alone do not replace the app lock.
- `Ui::SuggestChoicesTool` uses `halt(result)` only for valid options: the
  result persists and the turn ends after the other calls in that round.
  A selection becomes a new user message; the app checks stale submissions.
  Native questions resume the same unfinished call and are not a drop-in
  replacement.

## Tools and agents

- Use `ApplicationTool` for app tools. Use `parameters do ... end` for
  typed structured inputs (`params` is the old spelling). Match schema
  keys to `execute` kwargs. Use concise **English** descriptions and
  return serializable values, not AR objects. Recoverable domain failures
  can return `{ error: "..." }`. Mutations need server-side authorization
  and explicit approval; an ordinary picker does not authorize a mutation.
- Prefer a plain tool for a lookup or calculation. For reusable model,
  prompt, tool and schema setup, use `RubyLLM::Agent` and its macros.
  Use `inputs` and callable `instructions` / `tools` for runtime context.
  Prompt templates live in `app/prompts/<agent_path>/`; use `schema` /
  `with_schema` for structured output and read `message.parsed`.
- Native subagents: register an agent class as a tool or use
  `Agent.to_tool(...)` to bind inputs. The model supplies a `task`, and
  only the answer returns to the parent. Before replacing a wrapper,
  check the existing tool name, argument schema, result shape, and
  consumers. The app's weather and inventory wrappers aren't required
  adapters for RubyLLM 2.2.

## File stores and complete tool results

- [`with_file_store(tools: :read)`](https://rubyllm.com/file-stores/)
  enables list/read/search without write/delete tools. The default
  inline limit is **10,000 characters**. On spill, the gem keeps the
  complete result at a `results/` path and saves a **2,000-character
  preview plus a reference** in the tool message. To read the full result,
  use `chat.file_store.read(result.spilled_path)` if `spilled_path` is
  present, otherwise `result.content`.
- **Upstream:** `ruby_llm_chat_files` holds metadata and converted-text
  cache; the default Rails store keeps original bytes in **Active
  Storage**. A row alone doesn't prove where the full payload lives.
  **This app:** `Chat::ResultFileStore` writes new spilled JSON/text to
  `ruby_llm_chat_files.text` without creating a blob. Attachments and
  legacy spilled results can still use Active Storage. The subclass uses
  private gem helpers; verify them against the installed version.
- Published UI results can need the full inline payload for replay;
  `Ui::RenderChartTool` uses `inline_limit false`. A
  [context budget](https://rubyllm.com/chat-request-control/#keeping-tool-results-in-budget)
  is separate from spilling: `per_result` can truncate unspilled results
  before persistence; `per_request` omits older result text only from the
  provider request. Check replay before enabling either. Provider compaction
  is a context feature, not archival storage.

## Native capabilities to check before adding custom code

| Need | RubyLLM API and boundary |
| --- | --- |
| Approvals / human input | [Tool execution](https://rubyllm.com/tool-execution/): `requires_approval`, tool `ask`, `pending_questions`, `answer` / `approve` / `decline`. For `ask`, resuming reruns `execute` from the top; ask before side effects. |
| Run control | [Workflows](https://rubyllm.com/agentic-workflows/) and [durability](https://rubyllm.com/durable-agents/): `step`, `complete?`, `waiting?`, `running?`, queueing, crash claims, cancellation. `with_tool_options` caps rounds/calls or enables concurrency. Keep sequential execution if one tool reads another's persisted result. |
| Tracing / cost | [Callbacks](https://rubyllm.com/chat-callbacks/), [events](https://rubyllm.com/instrumentation-events/), [usage](https://rubyllm.com/cost-and-usage-tracking/): allowlist metadata and use the usage ledger and `RubyLLM.workflow` before writing counters. `request.ruby_llm` spans a request including retries, not each HTTP attempt. |
| External or deferred tools | [MCP](https://rubyllm.com/mcp/), [provider tools](https://rubyllm.com/provider-tools/), [tool search](https://rubyllm.com/tool-search/), [runtime skills](https://rubyllm.com/skills/), and [sandboxed code](https://rubyllm.com/code-execution/) are available, not enabled app features. Don't expose them without an explicit use case and access policy. This coding skill is not a runtime skill. |
| Tests / evals | [RubyLLM test helpers](https://rubyllm.com/testing/) script model replies. This app exercises provider formatting with HTTP-level WebMock and uses `ruby_llm-agent-evaluations` to score answers, actions, and captured AG-UI components. |
| Other operations | The [operations index](https://rubyllm.com/llms-operations.txt) covers embeddings, reranking, OCR, audio, images, moderation, batches, and more. Verify provider support and reuse the native APIs. |

## Review and verification

- Trace input validation, provider request, persisted rows, live events,
  and reload. Before deleting an adapter, compare call IDs, payloads,
  visibility, timing, error handling, and replay. A similar API name
  doesn't prove equivalent behavior.
- For storage changes, run an oversized result and inspect both the
  **full persisted payload and its backing store**. Verify the no-blob
  condition, model preview, browser privacy, chart/reload reads, and legacy
  read path. Check SQL bind logs and app logs; never log prompts, tool
  payloads, provider bodies, or credentials.
- Run the affected RSpec request, agent, or tool specs. Use
  `bin/rails zeitwerk:check` after autoload changes. State what ran;
  distinguish a focused run from the global coverage gate. Follow
  `docs/ruby-llm-upgrade.md` for upgrades, including
  `bin/rails ruby_llm:load_models` to refresh the packaged registry.
