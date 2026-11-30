import { act, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { Chat, type ChatConfig } from "../../app/javascript/chat";

const labels: ChatConfig["labels"] = {
  placeholder: "Type your message…",
  send: "Send",
  sending: "Sending…",
  typing: "Assistant is typing…",
  choices: "Suggested replies",
  error: "Could not send the message. Please try again.",
  invalidRequest: "This message could not be sent. Reload the conversation and try again.",
  stale: "This conversation has changed or is still replying. Reload it before sending again.",
  reload: "Reload conversation",
  empty: "Ask a question to get started.",
  toolRunning: "Working…",
  toolError: "Could not complete this step.",
  chartData: "Chart data",
  user: "You",
  assistant: "Assistant",
};

function config(messages: ChatConfig["messages"] = []): ChatConfig {
  return { runUrl: "/chats/7/runs", chatUrl: "/chats/7", threadId: "7", messages, labels };
}

function stream() {
  let writer!: ReadableStreamDefaultController<Uint8Array>;
  const body = new ReadableStream<Uint8Array>({ start(controller) { writer = controller; } });
  const response = new Response(body, { headers: { "Content-Type": "text/event-stream" } });
  return {
    response,
    send(...events: Record<string, unknown>[]) {
      for (const event of events) writer.enqueue(new TextEncoder().encode(`data: ${JSON.stringify(event)}\n\n`));
    },
    close() { writer.close(); },
  };
}

const started = (runId = "run-1") => ({ type: "RUN_STARTED", threadId: "7", runId });
const finished = (runId = "run-1") => ({ type: "RUN_FINISHED", threadId: "7", runId });
const textEvents = (text: string, messageId = "message-2") => [
  { type: "TEXT_MESSAGE_START", messageId, role: "assistant" },
  { type: "TEXT_MESSAGE_CONTENT", messageId, delta: text },
  { type: "TEXT_MESSAGE_END", messageId },
];

function choices(label = "Ruby", allowFreeText = false) {
  const freeText = [
    { id: "root", component: "Column", children: ["options", "free-text-row"] },
    { id: "free-text-row", component: "Row", children: ["free-text", "free-text-send"] },
    { id: "free-text", component: "TextField", label: "Or type another answer…", value: { path: "/freeText" } },
    { id: "free-text-send", component: "Button", child: "free-text-send-label",
      action: { event: { name: "submit_free_text", context: { content: { path: "/freeText" } } } } },
    { id: "free-text-send-label", component: "Text", text: "Send reply" },
  ];
  return {
    id: "a2ui-surface-call-1",
    role: "activity" as const,
    activityType: "a2ui-surface",
    content: {
      a2ui_operations: [
        { version: "v0.9.1", createSurface: { surfaceId: "choices-call-1", catalogId: "https://a2ui.org/specification/v0_9/catalogs/basic/catalog.json" } },
        {
          version: "v0.9.1",
          updateComponents: {
            surfaceId: "choices-call-1",
            components: [
              ...(allowFreeText ? freeText : []),
              { id: allowFreeText ? "options" : "root", component: "Row", children: ["choice-0"] },
              { id: "choice-0", component: "Button", child: "label-0", action: { event: { name: "select_choice", context: { content: label } } } },
              { id: "label-0", component: "Text", text: label },
            ],
          },
        },
      ],
    },
  };
}

async function submit(text = "Hello") {
  const user = userEvent.setup();
  const input = await screen.findByLabelText(labels.placeholder);
  await waitFor(() => expect((input as HTMLTextAreaElement).disabled).toBe(false));
  await user.type(input, text);
  await user.click(screen.getByRole("button", { name: labels.send }));
}

describe("Rails assistant-ui chat with the real AG-UI runtime", () => {
  it("hydrates persisted history and keeps system prompts and tool payloads out of the UI", async () => {
    const fetch = vi.fn();
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf" config={config([
      { id: "system-1", role: "system", content: "Private instructions" },
      { id: "user-1", role: "user", content: "Saved **question**" },
      { id: "assistant-1", role: "assistant", content: "Saved **answer**" },
    ])} />);

    expect(await screen.findByText("Saved **question**")).toBeTruthy();
    expect(screen.getByText("answer").tagName).toBe("STRONG");
    expect(screen.queryByText("Private instructions")).toBeNull();
    expect(fetch).not.toHaveBeenCalled();
  });

  it("posts typed messages with CSRF and renders partial SSE text before completion", async () => {
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf-123" config={config()} />);
    expect(await screen.findByText(labels.empty)).toBeTruthy();
    await submit();
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());

    const [url, init] = fetch.mock.calls[0]!;
    expect(url).toBe("/chats/7/runs");
    expect(new Headers(init.headers).get("X-CSRF-Token")).toBe("csrf-123");
    const input = JSON.parse(init.body);
    expect(input).toMatchObject({ threadId: "7", messages: [{ role: "user", content: "Hello" }] });
    expect(input.runId).toEqual(expect.any(String));
    expect((screen.getByLabelText(labels.placeholder) as HTMLTextAreaElement).disabled).toBe(true);

    await act(async () => events.send(started(input.runId),
      { type: "TEXT_MESSAGE_START", messageId: "message-2", role: "assistant" },
      { type: "TEXT_MESSAGE_CONTENT", messageId: "message-2", delta: "First chunk" }));
    expect(await screen.findByText("First chunk")).toBeTruthy();
    expect(screen.getByRole("button", { name: labels.sending })).toBeTruthy();

    await act(async () => {
      events.send({ type: "TEXT_MESSAGE_CONTENT", messageId: "message-2", delta: " and the rest." },
        { type: "TEXT_MESSAGE_END", messageId: "message-2" }, finished(input.runId));
      events.close();
    });
    expect(await screen.findByText("First chunk and the rest.")).toBeTruthy();
    await waitFor(() => expect((screen.getByLabelText(labels.placeholder) as HTMLTextAreaElement).disabled).toBe(false));
  });

  it("renders an executed bar chart from AG-UI, with the exact values available as a table", async () => {
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit("Plot the results");
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const { runId } = JSON.parse(fetch.mock.calls[0]![1].body);
    const data = { chart_type: "bar", title: "Revenue by day", value_label: "BRL",
      points: [{ label: "Mon", value: -12.5 }, { label: "Tue", value: 0 }] };
    await act(async () => {
      events.send(started(runId),
        { type: "TOOL_CALL_START", toolCallId: "chart", toolCallName: "ui--render_chart", parentMessageId: "chart-message" },
        { type: "TOOL_CALL_ARGS", toolCallId: "chart", delta: JSON.stringify(data) },
        { type: "TOOL_CALL_END", toolCallId: "chart" });
    });
    expect(screen.queryByRole("figure", { name: "Revenue by day (BRL)" })).toBeNull();

    await act(async () => {
      events.send({ type: "TOOL_CALL_RESULT", toolCallId: "chart", messageId: "chart-result", role: "tool", content: JSON.stringify(data) },
        ...textEvents("Here is the comparison."), finished(runId));
      events.close();
    });
    const chart = await screen.findByRole("figure", { name: "Revenue by day (BRL)" });
    expect(within(chart).getByRole("img", { name: "bar chart with 2 data points" })).toBeTruthy();
    expect(await screen.findByText("Here is the comparison.")).toBeTruthy();
    await userEvent.click(screen.getByText(labels.chartData));
    const table = screen.getByRole("table", { name: "BRL" });
    expect(within(table).getByRole("row", { name: "Mon -12.5" })).toBeTruthy();
    expect(within(table).getByRole("row", { name: "Tue 0" })).toBeTruthy();
  });

  it("restores charts from history and hides raw diagnostics for rejected chart results", async () => {
    vi.stubGlobal("fetch", vi.fn());
    const data = { chart_type: "line", title: "Daily bookings", value_label: "Bookings",
      points: [{ label: "Mon", value: 2 }, { label: "Tue", value: 5 }] };
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Show bookings over time" },
      { id: "assistant-1", role: "assistant", toolCalls: ["valid", "invalid"].map((id) => ({
        id, type: "function", function: { name: "ui--render_chart", arguments: "{}" },
      })) },
      { id: "result-1", role: "tool", toolCallId: "valid", content: JSON.stringify(data) },
      { id: "result-2", role: "tool", toolCallId: "invalid", content: '{"error":"private validation detail"}' },
    ])} />);
    const chart = await screen.findByRole("figure", { name: "Daily bookings (Bookings)" });
    expect(within(chart).getByRole("img", { name: "line chart with 2 data points" })).toBeTruthy();
    expect(screen.getByText(labels.toolError)).toBeTruthy();
    expect(screen.queryByText("private validation detail")).toBeNull();
  });

  it("renders A2UI v0.9.1 Row/Button/Text and returns its native action with canonical history", async () => {
    const first = stream();
    const second = stream();
    const fetch = vi.fn().mockResolvedValueOnce(first.response).mockResolvedValueOnce(second.response);
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit("Choose a language");
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const userMessage = JSON.parse(fetch.mock.calls[0]![1].body).messages[0];
    const surface = choices();
    await act(async () => {
      first.send(started(), ...textEvents("Which language?"), {
        type: "ACTIVITY_SNAPSHOT", messageId: surface.id,
        activityType: surface.activityType, content: surface.content, replace: true,
      }, finished());
      first.close();
    });

    const choice = await screen.findByRole("button", { name: "Ruby" });
    expect(choice.getAttribute("data-aui")).toBe("button");
    expect(screen.getByRole("group", { name: labels.choices })).toBeTruthy();
    await waitFor(() => expect(choice.matches(":disabled")).toBe(false));
    await userEvent.click(choice);
    await waitFor(() => expect(fetch).toHaveBeenCalledTimes(2));
    const actionRun = JSON.parse(fetch.mock.calls[1]![1].body);
    expect(actionRun.forwardedProps.a2uiAction.userAction).toMatchObject({
      name: "select_choice", surfaceId: "choices-call-1", sourceComponentId: "choice-0",
      context: { content: "Ruby" }, timestamp: expect.any(String),
    });
    expect(actionRun.messages.some((message: { role: string }) => message.role === "activity")).toBe(false);

    await act(async () => {
      second.send(started("run-2"), { type: "MESSAGES_SNAPSHOT", messages: [
        userMessage, { id: "message-2", role: "assistant", content: "Which language?" },
        { id: "message-3", role: "user", content: "Ruby" },
      ] }, ...textEvents("Ruby it is.", "message-4"), finished("run-2"));
      second.close();
    });
    expect(await screen.findByText("Ruby it is.")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Ruby" })).toBeNull();
    const log = screen.getByRole("log");
    expect(within(log).getAllByText("Ruby")).toHaveLength(1);
  });

  it("restores unanswered native A2UI choices from persisted activity history", async () => {
    vi.stubGlobal("fetch", vi.fn());
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Choose" },
      { id: "assistant-1", role: "assistant", content: "Which language?" },
      choices(),
    ])} />);
    expect(await screen.findByRole("button", { name: "Ruby" })).toBeTruthy();
    expect(screen.queryByRole("textbox", { name: "Or type another answer…" })).toBeNull();
    expect(screen.getByRole("textbox", { name: labels.placeholder })).toBeTruthy();
  });

  it("sends the opt-in inline field as one normal reply and takes the answered picker out of the chat", async () => {
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    const history = [
      { id: "user-1", role: "user" as const, content: "What days work?" },
      { id: "assistant-1", role: "assistant" as const, content: "Which day?" },
    ];
    render(<Chat csrfToken="csrf" config={config([...history, choices("Tomorrow", true)])} />);
    const group = await screen.findByRole("group", { name: labels.choices });
    const field = within(group).getByRole("textbox", { name: "Or type another answer…" });
    const send = within(group).getByRole("button", { name: "Send reply" });
    const user = userEvent.setup();
    await user.click(send);
    expect(fetch).not.toHaveBeenCalled();
    expect(within(group).getByRole("button", { name: "Tomorrow" })).toBeTruthy();
    expect((screen.getByRole("textbox", { name: labels.placeholder }) as HTMLTextAreaElement).disabled).toBe(false);
    await user.type(field, "  Saturday morning  ");
    await user.click(send);

    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const input = JSON.parse(fetch.mock.calls[0]![1].body);
    const message = input.messages.at(-1);
    expect(message).toMatchObject({ role: "user", content: "Saturday morning" });
    expect(input.forwardedProps).not.toHaveProperty("a2uiAction");
    await act(async () => {
      events.send(started(input.runId), { type: "MESSAGES_SNAPSHOT", messages: [...history, message] },
        ...textEvents("I can check Saturday."), finished(input.runId));
      events.close();
    });
    expect(await screen.findByText("I can check Saturday.")).toBeTruthy();
    expect(screen.queryByRole("group", { name: labels.choices })).toBeNull();
    expect(within(screen.getByRole("log")).getAllByText("Saturday morning")).toHaveLength(1);
  });

  it("renders tool progress without exposing tool arguments or results", async () => {
    const events = stream();
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(events.response));
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit();
    await act(async () => events.send(started(),
      { type: "TOOL_CALL_START", toolCallId: "call-1", toolCallName: "private_search", parentMessageId: "assistant-tool" },
      { type: "TOOL_CALL_ARGS", toolCallId: "call-1", delta: '{"secret":"hidden argument"}' }));
    expect(await screen.findByText(labels.toolRunning)).toBeTruthy();
    expect(screen.queryByText(/hidden argument/)).toBeNull();
    await act(async () => {
      events.send({ type: "TOOL_CALL_END", toolCallId: "call-1" },
        { type: "TOOL_CALL_RESULT", toolCallId: "call-1", messageId: "tool-1", role: "tool", content: "hidden result" },
        ...textEvents("Here is what I found."), finished());
      events.close();
    });
    expect(await screen.findByText("Here is what I found.")).toBeTruthy();
    expect(screen.queryByText(labels.toolRunning)).toBeNull();
    expect(screen.queryByText("Completed")).toBeNull();
    expect(screen.queryByText(/hidden result/)).toBeNull();
  });

  it.each(["RUN_ERROR", "HTTP error"])("shows a friendly error for %s and re-enables the composer", async (failure) => {
    const events = stream();
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(failure === "HTTP error"
      ? new Response("private backend details", { status: 500 }) : events.response));
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit();
    if (failure === "RUN_ERROR") await act(async () => {
      events.send(started(), { type: "RUN_ERROR", message: "private backend details" });
      events.close();
    });
    expect(await screen.findByRole("alert")).toHaveProperty("textContent", labels.error);
    expect(screen.queryByText("private backend details")).toBeNull();
    expect((screen.getByLabelText(labels.placeholder) as HTMLTextAreaElement).disabled).toBe(false);
  });

  it("keeps Markdown HTML, unsafe links, and A2UI button text inert", async () => {
    const malicious = '<img src=x onerror="alert(1)">';
    const { container } = render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Show a choice" },
      { id: "assistant-1", role: "assistant", content: `<script>alert(1)</script>\n\n${malicious}\n\n[unsafe](javascript:alert(1))` },
      choices(malicious),
    ])} />);
    expect(await screen.findByRole("button", { name: malicious })).toBeTruthy();
    expect(container.querySelector("script, img, [onerror]")).toBeNull();
    expect(container.querySelector('a[href^="javascript:"]')).toBeNull();
    expect(screen.getByText("unsafe").getAttribute("href")).toBe("");
  });

  it.each([400, 409])("offers a safe canonical reload for HTTP %s and prevents stale retries", async (status) => {
    const fetch = vi.fn().mockResolvedValue(new Response('{"error":"private backend details"}', {
      status, headers: { "Content-Type": "application/json" },
    }));
    vi.stubGlobal("fetch", fetch);
    const view = render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Choose" },
      { id: "assistant-1", role: "assistant", content: "Which language?" },
      choices(),
    ])} />);
    await userEvent.click(await screen.findByRole("button", { name: "Ruby" }));
    const alert = await screen.findByRole("alert");
    expect(alert.textContent).toContain(status === 409 ? labels.stale : labels.invalidRequest);
    expect(screen.queryByText(/private backend details/)).toBeNull();
    const reload = within(alert).getByRole("link", { name: labels.reload });
    expect(reload.getAttribute("href")).toBe("/chats/7");
    expect(reload.getAttribute("data-turbo")).toBe("false");
    expect((screen.getByLabelText(labels.placeholder) as HTMLTextAreaElement).disabled).toBe(true);
    expect(screen.getByRole("button", { name: "Ruby" }).matches(":disabled")).toBe(true);
    await userEvent.click(screen.getByRole("button", { name: "Ruby" }));
    expect(fetch).toHaveBeenCalledOnce();

    // The full reload reads Rails' canonical history, discarding the stale tree.
    view.unmount();
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Choose" },
      { id: "assistant-2", role: "assistant", content: "Another tab already answered." },
    ])} />);
    expect(await screen.findByText("Another tab already answered.")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(screen.queryByRole("button", { name: "Ruby" })).toBeNull();
    expect((screen.getByLabelText(labels.placeholder) as HTMLTextAreaElement).disabled).toBe(false);
  });

  it("lets native runtime teardown abort an active stream before mounting another chat", async () => {
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    const error = vi.spyOn(console, "error");
    const first = render(<Chat csrfToken="csrf" config={config()} />);
    await submit();
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    await act(async () => events.send(started(),
      { type: "TEXT_MESSAGE_START", messageId: "message-2", role: "assistant" },
      { type: "TEXT_MESSAGE_CONTENT", messageId: "message-2", delta: "Still streaming" }));
    expect(await screen.findByText("Still streaming")).toBeTruthy();

    first.unmount();
    const signal = fetch.mock.calls[0]![1].signal as AbortSignal;
    await waitFor(() => expect(signal.aborted).toBe(true));
    events.close();
    render(<Chat csrfToken="csrf" config={{ ...config([
      { id: "message-9", role: "user", content: "Another conversation" },
    ]), threadId: "8", runUrl: "/chats/8/runs" }} />);
    expect(await screen.findByText("Another conversation")).toBeTruthy();
    expect(screen.queryByText("Still streaming")).toBeNull();
    expect(screen.queryByRole("alert")).toBeNull();
    expect(error).not.toHaveBeenCalled();
  });
});
