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

There is one active protocol: AG-UI. The former form message endpoint, custom
SSE payloads, Stimulus chat controller, and A2UI choice surfaces are removed.

## Responsibilities

| Layer | Responsibility |
| --- | --- |
| RubyLLM and `ChatAgent` | Model/provider access, tools, persisted messages, and the step loop |
| `Chat::ReplyStream` and `ag-ui-protocol` | Translate real agent callbacks into typed, encoded AG-UI SSE events |
| `HttpAgent` and `useAgUiRuntime` | Consume the stream, update assistant-ui state, and submit user turns |
| assistant-ui | Render the thread, composer, and named tool results such as the picker and chart |
| Rails and PostgreSQL | Validate input, protect CSRF, own history, reject duplicates/concurrent turns |

Tool results carry data, not component trees. The application registers a
renderer for each user-facing tool result it supports.

## How a button is rendered and clicked

1. The model calls `ui--suggest_choices` with two to five options and can set
   `allow_free_text` when the listed replies are suggestions, not a closed set.
   `ChatAgent` stops after the tool succeeds.
2. Rails sends `{ options, allow_free_text }` in the standard AG-UI
   `TOOL_CALL_RESULT`. assistant-ui passes it to the fixed React picker
   registered for `ui--suggest_choices`.
3. Clicking **Wash** appends a normal user message with text `Wash`. The client
   also sets `forwardedProps.runConfig.choiceToolCallId`. Rails checks that
   the call belongs to the pending picker and that `Wash` is a valid option.
4. The canonical message snapshot reconciles the user reply and retires the
   answered picker. An unanswered picker is restored from persisted history
   on reload without running the tool again.

The optional inline text field and the main composer send normal replies
without choice metadata. Either kind of reply closes the picker. A choice
is user input, not permission to execute an arbitrary tool or mutation.

## Inline charts

`ui--render_chart` takes a `sources` array. Each entry names a tool
and optionally a 1-based result number. By default it uses the latest
completed result from that tool in the same chat turn. Short results come
directly from the tool message; long ones (over 10,000 characters) come from
RubyLLM's native FileStore.
The model sends fields and transformations, not data rows or file paths.

Any tool that completed in the current turn can supply structured rows. Each
source selects its label and value fields independently and may aggregate
repeated labels. If `rows_key` is omitted, the renderer uses `rows` or the only
top-level array; other results with multiple arrays need an explicit key.
Set `fill_dates: true` only when the query defines missing days as zero and
reports the complete range in `start_date` and `end_date`.

A scatter plot takes two sources, for X and Y. Rails matches rows by their
selected label and plots only observations present in both sources.

Line charts can overlay up to six named series with the same Y unit. Rails
aligns them on every label that appears in any source. A missing observation
leaves a gap and appears as a dash in the tooltip; an actual zero is plotted.
Series can use different results or different projections of the same result.
The tooltip shows each series for the selected label.

`scheduling--appointments` lists individual appointments in pages or, in
`daily_summary` mode, counts and sums all matching appointments per day over
the requested period. For charts of a whole period, use the summary rather
than a page of results. Booked means scheduled or in progress; appointment
values are not payment totals.

The standard AG-UI `TOOL_CALL_RESULT` carries the final chart to assistant-ui,
which renders it with Recharts. Hover, tap, or use the arrow keys to see
exact values. Single-series and scatter charts can include horizontal
`thresholds` or point `markers`. Reloading shows
the saved chart without re-querying the source.

## Request and stream contract

- `POST /chats/:chat_id/runs` accepts JSON `RunAgentInput`; the response is
  `text/event-stream`. The browser sends the Rails CSRF header and same-origin
  session cookies.
- The route's chat must match `threadId`. Rails accepts a new user turn and
  validates button metadata when present. Uploaded assistant/system messages,
  tool results, and tool definitions cannot overwrite server history or register tools.
- Stable message/run identities prevent duplicated user turns. Runs on one
  chat are serialized; a conflicting request is rejected instead of
  interleaving provider results.
- Every SSE `data:` frame contains an event with a `type`. Run/text/tool
  lifecycle events preserve ordering and IDs. `TOOL_CALL_END` ends streamed
  arguments. `TOOL_CALL_RESULT` reports completion. Only the chart and picker
  publish their payloads; other results carry `{"status":"completed"}` in
  both live events and saved history. RubyLLM and PostgreSQL still receive the
  full result. Tool arguments and assistant replies are unchanged.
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
- **Reusable rendering:** fixed, named renderers consume standard tool results
  without a second wire protocol.
- **Clearer lifecycle and errors:** tool arguments, execution results, message
  completion, and run failure are explicit protocol events.
- **Incremental extensibility:** another supported component or registered
  renderer can be added without inventing another SSE event name.
- **Repeatable builds:** both ecosystems have committed lockfiles, and CI
  exercises the runtime, Rails request flow, browser interaction,
  security checks, and production asset compilation.

## Validation

Request and service specs cover event lifecycle, real tool execution,
authoritative history, selection persistence, invalid requests, duplicate and
concurrent submissions, errors, and stream closure. Evaluations continue to
score the actual picker tool result carried by AG-UI.

Frontend integration tests use the actual `HttpAgent` and assistant-ui runtime,
stubbing only HTTP. A headless browser test exercises Rails end to end: type a
message, see the reply/buttons, click a choice, and reload persisted history.
Provider HTTP is mocked; no paid model request or credential is required.

## References

- [AG-UI protocol and Ruby SDK](https://github.com/ag-ui-protocol/ag-ui/tree/main/sdks/community/ruby)
- [assistant-ui AG-UI runtime](https://www.assistant-ui.com/docs/runtimes/ag-ui/overview)
- [Rails JavaScript bundling](https://github.com/rails/jsbundling-rails)
