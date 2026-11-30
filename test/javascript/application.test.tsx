import { act, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";

// Turbo's navigation is exercised by Rails system specs; these events exercise
// this bundle's lifecycle with the real React/assistant-ui tree.
vi.mock("@hotwired/turbo-rails", () => ({}));
await import("../../app/javascript/application");

afterEach(async () => {
  await act(async () => document.dispatchEvent(new Event("turbo:before-render")));
  document.body.replaceChildren();
});

it("unmounts the current page and mounts the next conversation without duplicate roots", async () => {
  function page(threadId: string, content: string) {
    document.body.innerHTML = '<div id="chat-assistant"></div><script id="chat-config" type="application/json"></script>';
    document.getElementById("chat-config")!.textContent = JSON.stringify({
      runUrl: `/chats/${threadId}/runs`, chatUrl: `/chats/${threadId}`, threadId,
      messages: [{ id: `message-${threadId}`, role: "user", content }],
      labels: { placeholder: "Message", send: "Send", user: "You", assistant: "Assistant" },
    });
  }

  page("7", "First conversation");
  await act(async () => document.dispatchEvent(new Event("turbo:load")));
  expect(await screen.findByText("First conversation")).toBeTruthy();
  await act(async () => document.dispatchEvent(new Event("turbo:load")));
  expect(screen.getAllByRole("textbox")).toHaveLength(1);

  await act(async () => document.dispatchEvent(new Event("turbo:before-render")));
  expect(document.getElementById("chat-assistant")!.childElementCount).toBe(0);
  page("8", "Second conversation");
  await act(async () => document.dispatchEvent(new Event("turbo:load")));
  expect(await screen.findByText("Second conversation")).toBeTruthy();
  expect(screen.queryByText("First conversation")).toBeNull();

  await act(async () => document.dispatchEvent(new Event("turbo:before-render")));
  expect(document.getElementById("chat-assistant")!.childElementCount).toBe(0);
});
