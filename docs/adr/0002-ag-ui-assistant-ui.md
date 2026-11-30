# ADR 0002 — AG-UI transport and assistant-ui rendering

- **Status:** Accepted
- **Date:** 2026-11-28
- **Supersedes:** ADR 0001's custom SSE transport and browser renderer

## Context

The application owned its SSE parsing, message/composer state, streamed text
updates, and a restricted A2UI DOM renderer. Adding a protocol event or UI
component required coordinated changes to both those custom implementations.
The user requested a complete migration to the `ag-ui-protocol` Ruby gem and
assistant-ui, including working choice buttons and CI.

## Decision

Keep Rails, PostgreSQL, RubyLLM, the existing domain tools, and the
caller-controlled agent loop. Replace the chat's transport with AG-UI and
its browser implementation with an assistant-ui React island. Turbo still
handles Rails page navigation. esbuild bundles npm dependencies through
jsbundling-rails; styling remains ordinary CSS.

There is one active protocol and renderer. The former form message endpoint,
`chunk` / `tool` / `done` payloads, named `a2ui` SSE events, Stimulus chat
controller, and hand-written A2UI DOM renderer are removed.

## Responsibilities

| Layer | Responsibility |
| --- | --- |
| RubyLLM and `ChatAgent` | Model/provider access, tools, persisted messages, and the step loop |
| `Chat::ReplyStream` and `ag-ui-protocol` | Translate real agent callbacks into typed, encoded AG-UI SSE events |
| `HttpAgent` and `useAgUiRuntime` | Consume the stream, update assistant-ui state, and submit turns/actions |
| assistant-ui primitives | Render the thread, messages, composer, loading, and errors |
| assistant-ui generative UI | Convert A2UI surfaces and render their registered React components |
| Rails and PostgreSQL | Validate input, protect CSRF, own history, reject duplicates/concurrent turns |

AG-UI standardizes communication. A2UI describes a component tree inside that
communication. assistant-ui renders the tree. These responsibilities remain
separate; installing a transport protocol does not provide arbitrary UI or
automatically implement authorization, storage, or business operations.

## How a button is rendered and clicked

1. The model calls `ui--suggest_choices` with two to five options and can set
   `allow_free_text` when the listed replies are suggestions, not a closed set.
   The tool normalizes the options and returns an ordinary persisted tool result.
   `ChatAgent` stops after that valid choice tool, avoiding an unnecessary
   follow-up provider call.
2. `Ui::A2uiChoices` builds the existing A2UI v0.9.1 basic-catalog operations:
   a `createSurface`, then `updateComponents` containing a root `Row`, a
   `Button` per option, and its `Text` label. The button action is
   `select_choice`, with the selected reply in `context.content`.
3. Rails sends those operations inside one AG-UI `ACTIVITY_SNAPSHOT`, with
   `activityType: "a2ui-surface"` and `content.a2ui_operations`. Ordinary text
   and tool events use the same typed AG-UI stream.
4. `useAgUiRuntime` converts the surface into a synthetic `present` tool part.
   The registered `JSONGenerativeUI` renderer and its component library render
   the Row/Button/Text data as React elements. Application code no longer
   creates those buttons with `document.createElement` or parses SSE frames.
5. Clicking a rendered button invokes the registered `a2ui:action` handler.
   `useAgUiSendA2uiAction` starts a new run with the action under
   `forwardedProps.a2uiAction.userAction`, including surface/component IDs,
   timestamp, and selected content.
6. Rails validates the action against the chat's current pending choices and
   persists the selection as one ordinary user message. A canonical
   `MESSAGES_SNAPSHOT` reconciles that message with the browser before the
   next reply. A reload reads the same persisted conversation and any still
   unanswered choice surface.

When enabled, the surface also renders a bound `TextField` and a **Send reply**
button. The client submits nonblank text as an ordinary user message, not as a
`select_choice` action. Either kind of reply closes the picker. The main chat
composer stays available whether or not the picker has an inline field.

For example, the UI operations for **Wash** contain a Button whose child is
the Text **Wash**, with `context: { content: "Wash" }`. That label is rendered
by the library, and clicking it records the user text **Wash**. The action is
user input; it does not authorize arbitrary tool calls or database mutations.

The `present` part is a frontend representation of an activity. It is not a
new LLM tool call and is not replayed into model history. The real
`ui--suggest_choices` call/result remain in the server's conversation history.

## Inline charts

The assistant can call `ui--render_chart` with a title, a measure, and ordered
data points. The tool validates the series for a bar or line chart. Its
ordinary AG-UI `TOOL_CALL_RESULT` is rendered by a named assistant-ui tool
component. Saved results restore the same chart on reload; no separate
activity or chart service is needed. Each chart also exposes its exact values.

## Request and stream contract

- `POST /chats/:chat_id/runs` accepts JSON `RunAgentInput`; the response is
  `text/event-stream`. The browser sends the Rails CSRF header and same-origin
  session cookies.
- The route's chat must match `threadId`. Rails accepts a new user turn or a
  validated A2UI action; uploaded assistant/system messages, tool results,
  and tool definitions cannot overwrite server history or register tools.
- Stable message/run identities prevent duplicated user turns. Runs on one
  chat are serialized; a conflicting request is rejected instead of
  interleaving provider results.
- Every SSE `data:` frame contains an event with a `type`. Run/text/tool
  lifecycle events preserve ordering and IDs. `TOOL_CALL_END` ends streamed
  arguments; `TOOL_CALL_RESULT` reports the executed result.
- Successful runs finish with `RUN_FINISHED`. Failures use `RUN_ERROR` and a
  safe English message. Logs contain identifiers/error classes, not prompts,
  provider bodies, or secrets. The stream closes on success, error, and client
  disconnect.
- Canonical history is read from PostgreSQL and sent through message snapshots
  or initial history. Browser reloads do not call the provider to restore it.

The integration targets the event types actually used here and tests them
against the installed JavaScript runtime. `ag-ui-protocol` 0.2.0 is a
community Ruby SDK; using it is not a claim that every newer AG-UI feature,
transport, interrupt mode, or durable reconnect mechanism is implemented.

## Benefits and boundaries

- **Less application-specific protocol code:** typed events and encoding
  replace several private payload shapes and a hand-written stream parser.
- **Consistent UI state:** assistant-ui owns streamed messages and composer
  behavior, while Rails remains authoritative for persistence.
- **Reusable rendering:** A2UI choices use the library's converter and React
  components, providing a foundation for additional supported controls.
- **Clearer lifecycle and errors:** tool arguments, execution results, message
  completion, and run failure are explicit protocol events.
- **Incremental extensibility:** another supported component or registered
  renderer can be added without inventing another SSE event name.
- **Repeatable builds:** both ecosystems have committed lockfiles, and CI
  exercises the runtime/converter, Rails request flow, browser interaction,
  security checks, and production asset compilation.

The choice surface uses basic-catalog components. Other product controls still
need a supported schema, renderer, action validation, and behavior tests.

## Validation

Request and service specs cover event lifecycle, real tool execution,
authoritative history, selection persistence, invalid requests, duplicate and
concurrent submissions, errors, and stream closure. Evaluations continue to
capture the real transport's A2UI operations rather than reconstructing
evidence from tool arguments.

Frontend integration tests use the actual `HttpAgent`, assistant-ui runtime,
A2UI converter, and generative renderer, stubbing only HTTP. A headless browser
test exercises Rails end to end: type a message, see the reply/buttons, click
a choice, and reload persisted history. Provider HTTP is mocked in automated
tests; no paid model request or credential is required.

## References

- [AG-UI protocol and Ruby SDK](https://github.com/ag-ui-protocol/ag-ui/tree/main/sdks/community/ruby)
- [assistant-ui AG-UI runtime](https://www.assistant-ui.com/docs/runtimes/ag-ui/overview)
- [assistant-ui A2UI integration](https://www.assistant-ui.com/docs/tools/a2ui)
- [Rails JavaScript bundling](https://github.com/rails/jsbundling-rails)
