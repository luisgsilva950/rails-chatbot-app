import "@hotwired/turbo-rails";
import { createRoot, type Root } from "react-dom/client";
import { Chat, type ChatConfig } from "./chat";

let chatRoot: Root | undefined;

document.addEventListener("turbo:load", () => {
  const container = document.getElementById("chat-assistant");
  const data = document.getElementById("chat-config");
  if (!container || !data || chatRoot) return;

  const config = JSON.parse(data.textContent!) as ChatConfig;
  const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? "";
  chatRoot = createRoot(container);
  chatRoot.render(<Chat config={config} csrfToken={csrfToken} />);
});

function unmountChat() {
  chatRoot?.unmount();
  chatRoot = undefined;
}

document.addEventListener("turbo:before-cache", unmountChat);
document.addEventListener("turbo:before-render", unmountChat);
