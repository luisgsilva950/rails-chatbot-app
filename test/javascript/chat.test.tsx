import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { Chat, type ChatConfig } from "../../app/javascript/chat";

const labels: ChatConfig["labels"] = {
  placeholder: "Type your message…",
  send: "Send",
  sending: "Sending…",
  typing: "Assistant is typing…",
  choices: "Suggested replies",
  choicePlaceholder: "Or type another answer…",
  choiceSend: "Send reply",
  error: "Could not send the message. Please try again.",
  invalidRequest: "This message could not be sent. Reload the conversation and try again.",
  stale: "This conversation has changed or is still replying. Reload it before sending again.",
  reload: "Reload conversation",
  empty: "Ask a question to get started.",
  toolRunning: "Working…",
  toolError: "Could not complete this step.",
  chartPoints: "Chart points (use the arrow keys to navigate)",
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

function measureCharts() {
  vi.spyOn(HTMLElement.prototype, "clientWidth", "get").mockReturnValue(600);
  vi.spyOn(HTMLElement.prototype, "clientHeight", "get").mockReturnValue(280);
  vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockReturnValue(600);
  vi.spyOn(HTMLElement.prototype, "offsetHeight", "get").mockReturnValue(280);
  vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockReturnValue(new DOMRect(0, 0, 600, 280));
}

function choiceHistory(label = "Ruby", allowFreeText = false, question = "Which language?", pending = true): ChatConfig["messages"] {
  const payload = { options: [label, "Other"], allow_free_text: allowFreeText };
  return [
    { id: "message-2", role: "assistant", content: question, toolCalls: [
      { id: "choice-call", type: "function", function: { name: "ui--suggest_choices", arguments: JSON.stringify(payload) } },
    ] },
    { id: "choice-result", role: "tool", toolCallId: "choice-call",
      content: pending ? JSON.stringify(payload) : "Presented 2 options to the user." },
  ];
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

  it("renders a bar chart with generic references and markers and reveals exact values on hover", async () => {
    measureCharts();
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit("Plot the results");
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const { runId } = JSON.parse(fetch.mock.calls[0]![1].body);
    const data = { chart_type: "bar", title: "Revenue by day", value_label: "BRL",
      points: [{ label: "Mon", value: -12.5 }, { label: "Tue", value: 0 }],
      thresholds: [{ label: "Target", value: 15 }],
      markers: [{ label: "Campaign launch", point_index: 1 }] };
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
    const plot = await within(chart).findByRole("application", { name: "Revenue by day" });
    expect(within(chart).getByText("Target:")).toBeTruthy();
    expect(within(chart).getByText("Campaign launch:")).toBeTruthy();
    expect(await screen.findByText("Here is the comparison.")).toBeTruthy();
    const wrapper = plot.closest(".recharts-wrapper")!;
    expect(within(chart).queryByText("Chart data")).toBeNull();
    expect(within(chart).queryByText("Mon: -12.5 BRL")).toBeNull();
    fireEvent.mouseMove(wrapper, { clientX: 180, clientY: 120 });
    expect(await within(chart).findByText("Mon: -12.5 BRL")).toBeTruthy();
    fireEvent.mouseMove(wrapper, { clientX: 440, clientY: 120 });
    expect(await within(chart).findByText("Tue: 0 BRL")).toBeTruthy();
    expect(within(chart).getByText("Campaign launch")).toBeTruthy();
    expect(within(chart).queryByText("Mon: -12.5 BRL")).toBeNull();
    fireEvent.mouseLeave(wrapper);
    await waitFor(() => expect(within(chart).queryByText("Tue: 0 BRL")).toBeNull());
  });

  it("restores keyboard-navigable charts from history without exposing raw errors", async () => {
    measureCharts();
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
    const plot = await within(chart).findByRole("application", { name: "Daily bookings" });
    const user = userEvent.setup();
    expect(within(chart).queryByRole("list")).toBeNull();
    await user.tab();
    expect(document.activeElement).toBe(plot);
    expect(await within(chart).findByText("Mon: 2 Bookings")).toBeTruthy();
    await user.keyboard("{ArrowRight}");
    expect(await within(chart).findByText("Tue: 5 Bookings")).toBeTruthy();
    await user.keyboard("{ArrowLeft}");
    expect(await within(chart).findByText("Mon: 2 Bookings")).toBeTruthy();
    await user.tab();
    expect(document.activeElement).toBe(screen.getByRole("textbox", { name: labels.placeholder }));
    expect(within(chart).queryByText("Mon: 2 Bookings")).toBeNull();
    expect(screen.getByText(labels.toolError)).toBeTruthy();
    expect(screen.queryByText("private validation detail")).toBeNull();
  });

  it("restores a scatter chart and reveals the paired date and values on hover", async () => {
    measureCharts();
    const data = { chart_type: "scatter", title: "Revenue vs. rainfall", x_value_label: "Rainfall (mm)",
      value_label: "Revenue (BRL)", points: [
        { label: "2026-04-25", x: 28, value: 125.5 }, { label: "2026-04-27", x: 0, value: 0 },
      ] };
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Compare sales with rain." },
      { id: "assistant-1", role: "assistant", toolCalls: [
        { id: "plot", type: "function", function: { name: "ui--render_chart", arguments: "{}" } },
      ] },
      { id: "result-1", role: "tool", toolCallId: "plot", content: JSON.stringify(data) },
    ])} />);
    const chart = await screen.findByRole("figure", { name: "Revenue vs. rainfall" });
    const plot = await within(chart).findByRole("application", { name: "Revenue vs. rainfall" });
    expect(within(chart).getByText("Rainfall (mm)")).toBeTruthy();
    expect(within(chart).getByText("Revenue (BRL)")).toBeTruthy();
    const point = await waitFor(() => {
      const mark = plot.querySelector(".recharts-scatter-symbol");
      if (!mark) throw new Error("Chart point has not rendered");
      return mark;
    });
    fireEvent.mouseEnter(point, { clientX: 200, clientY: 100 });
    expect(await within(chart).findByText("2026-04-25")).toBeTruthy();
    expect(within(chart).getByText("Rainfall (mm): 28")).toBeTruthy();
    expect(within(chart).getByText("Revenue (BRL): 125.5")).toBeTruthy();
  });

  it("restores multiple named lines and distinguishes a missing value from zero in the shared tooltip", async () => {
    measureCharts();
    const data = { chart_type: "multi_line", title: "Illustrative sales", value_label: "BRL",
      series: ["Guaranteed", "Promised"], points: [
        { label: "Mon", values: [125.5, 80] }, { label: "Tue", values: [0, null] },
        { label: "Wed", values: [200, 180] },
      ] };
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Compare both series." },
      { id: "assistant-1", role: "assistant", toolCalls: [
        { id: "plot", type: "function", function: { name: "ui--render_chart", arguments: "{}" } },
      ] },
      { id: "result-1", role: "tool", toolCallId: "plot", content: JSON.stringify(data) },
    ])} />);
    const chart = await screen.findByRole("figure", { name: "Illustrative sales (BRL)" });
    const plot = await within(chart).findByRole("application", { name: "Illustrative sales" });
    expect(within(chart).getByRole("list").textContent).toBe("GuaranteedPromised");
    const user = userEvent.setup();
    await user.tab();
    expect(document.activeElement).toBe(plot);
    expect(await within(chart).findByText("Guaranteed: 125.5 BRL")).toBeTruthy();
    expect(within(chart).getByText("Promised: 80 BRL")).toBeTruthy();
    await user.keyboard("{ArrowRight}");
    expect(await within(chart).findByText("Guaranteed: 0 BRL")).toBeTruthy();
    expect(within(chart).getByText("Promised: —")).toBeTruthy();
  });

  it("renders an AG-UI picker result and submits its button as one validated user message", async () => {
    const first = stream();
    const second = stream();
    const fetch = vi.fn().mockResolvedValueOnce(first.response).mockResolvedValueOnce(second.response);
    vi.stubGlobal("fetch", fetch);
    render(<Chat csrfToken="csrf" config={config()} />);
    await submit("Choose a language");
    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const userMessage = JSON.parse(fetch.mock.calls[0]![1].body).messages[0];
    const [, result] = choiceHistory();
    await act(async () => {
      first.send(started(), ...textEvents("Which language?"),
        { type: "TOOL_CALL_START", toolCallId: "choice-call", toolCallName: "ui--suggest_choices", parentMessageId: "message-2" },
        { type: "TOOL_CALL_ARGS", toolCallId: "choice-call", delta: result!.content },
        { type: "TOOL_CALL_END", toolCallId: "choice-call" },
        { type: "TOOL_CALL_RESULT", toolCallId: "choice-call", messageId: "choice-result", role: "tool",
          content: result!.content },
        finished());
      first.close();
    });

    const choice = await screen.findByRole("button", { name: "Ruby" });
    expect(screen.getByRole("group", { name: labels.choices })).toBeTruthy();
    await waitFor(() => expect(choice.matches(":disabled")).toBe(false));
    await userEvent.click(choice);
    await waitFor(() => expect(fetch).toHaveBeenCalledTimes(2));
    const actionRun = JSON.parse(fetch.mock.calls[1]![1].body);
    const selection = actionRun.messages.at(-1);
    expect(selection).toMatchObject({ role: "user", content: "Ruby" });
    expect(actionRun.forwardedProps.runConfig).toEqual({ choiceToolCallId: "choice-call" });

    await act(async () => {
      second.send(started("run-2"), { type: "MESSAGES_SNAPSHOT", messages: [
        userMessage, ...choiceHistory("Ruby", false, "Which language?", false), selection,
      ] }, ...textEvents("Ruby it is.", "message-4"), finished("run-2"));
      second.close();
    });
    expect(await screen.findByText("Ruby it is.")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Ruby" })).toBeNull();
    const log = screen.getByRole("log");
    expect(within(log).getAllByText("Ruby")).toHaveLength(1);
  });

  it("restores an unanswered picker from persisted tool history", async () => {
    vi.stubGlobal("fetch", vi.fn());
    render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Choose" },
      ...choiceHistory(),
    ])} />);
    expect(await screen.findByRole("button", { name: "Ruby" })).toBeTruthy();
    expect(screen.queryByRole("textbox", { name: labels.choicePlaceholder })).toBeNull();
    expect(screen.getByRole("textbox", { name: labels.placeholder })).toBeTruthy();
  });

  it("sends the opt-in inline field as one normal reply and takes the answered picker out of the chat", async () => {
    const events = stream();
    const fetch = vi.fn().mockResolvedValue(events.response);
    vi.stubGlobal("fetch", fetch);
    const history = [
      { id: "user-1", role: "user" as const, content: "What days work?" },
    ];
    render(<Chat csrfToken="csrf" config={config([...history, ...choiceHistory("Tomorrow", true, "Which day?")])} />);
    const group = await screen.findByRole("group", { name: labels.choices });
    const field = within(group).getByRole("textbox", { name: labels.choicePlaceholder });
    const send = within(group).getByRole("button", { name: labels.choiceSend });
    const user = userEvent.setup();
    await user.click(send);
    expect(fetch).not.toHaveBeenCalled();
    expect(within(group).getByRole("button", { name: "Tomorrow" })).toBeTruthy();
    expect((screen.getByRole("textbox", { name: labels.placeholder }) as HTMLTextAreaElement).disabled).toBe(false);
    await user.type(field, "  Saturday morning  {Enter}");

    await waitFor(() => expect(fetch).toHaveBeenCalledOnce());
    const input = JSON.parse(fetch.mock.calls[0]![1].body);
    const message = input.messages.at(-1);
    expect(message).toMatchObject({ role: "user", content: "Saturday morning" });
    expect(input.forwardedProps).not.toHaveProperty("runConfig");
    await act(async () => {
      events.send(started(input.runId), { type: "MESSAGES_SNAPSHOT", messages: [
        ...history, ...choiceHistory("Tomorrow", true, "Which day?", false), message,
      ] },
        ...textEvents("I can check Saturday.", "message-3"), finished(input.runId));
      events.close();
    });
    expect(await screen.findByText("I can check Saturday.")).toBeTruthy();
    expect(screen.queryByRole("group", { name: labels.choices })).toBeNull();
    expect(within(screen.getByRole("log")).getAllByText("Saturday morning")).toHaveLength(1);
  });

  it("ends tool progress on a completion signal without adding a chat message", async () => {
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
        { type: "TOOL_CALL_RESULT", toolCallId: "call-1", messageId: "tool-1", role: "tool", content: '{"status":"completed"}' },
        ...textEvents("Here is what I found."), finished());
      events.close();
    });
    expect(await screen.findByText("Here is what I found.")).toBeTruthy();
    expect(screen.queryByText(labels.toolRunning)).toBeNull();
    expect(screen.queryByText("Completed")).toBeNull();
    expect(screen.queryByText(/"status":/)).toBeNull();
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

  it("keeps Markdown HTML, unsafe links, and picker button text inert", async () => {
    const malicious = '<img src=x onerror="alert(1)">';
    const { container } = render(<Chat csrfToken="csrf" config={config([
      { id: "user-1", role: "user", content: "Show a choice" },
      ...choiceHistory(malicious, false, `<script>alert(1)</script>\n\n${malicious}\n\n[unsafe](javascript:alert(1))`),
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
      ...choiceHistory(),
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

    // The full reload reads Rails' canonical history, discarding the stale picker.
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
