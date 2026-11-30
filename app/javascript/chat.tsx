import { HttpAgent, type Message } from "@ag-ui/client";
import { AssistantRuntimeProvider, ExportedMessageRepository, type ThreadHistoryAdapter } from "@assistant-ui/react";
import { fromAgUiMessages, useAgUiRuntime } from "@assistant-ui/react-ag-ui";
import { useCallback, useMemo, useState } from "react";
import { LabelsContext, type ChatFailure, type ChatLabels } from "./chat_labels";
import { ChatThread } from "./chat_thread";

export type ChatConfig = {
  runUrl: string;
  chatUrl: string;
  threadId: string;
  messages: Message[];
  labels: ChatLabels;
};

export function Chat({ config, csrfToken }: { config: ChatConfig; csrfToken: string }) {
  const [failure, setFailure] = useState<ChatFailure>(null);
  const clearError = useCallback(() => setFailure(null), []);
  const agent = useMemo(
    () => new HttpAgent({
      url: config.runUrl,
      threadId: config.threadId,
      headers: { "X-CSRF-Token": csrfToken },
    }),
    [config.runUrl, config.threadId, csrfToken],
  );
  const history = useMemo<ThreadHistoryAdapter>(() => ({
    async load() {
      return ExportedMessageRepository.fromArray(fromAgUiMessages(config.messages));
    },
    // Rails persists each run and returns its canonical MESSAGES_SNAPSHOT.
    async append() {},
  }), [config.messages]);
  const runtime = useAgUiRuntime({
    agent,
    adapters: { history },
    showThinking: false,
    onError: (error) => {
      const status = "status" in error ? error.status : undefined;
      setFailure(status === 409 ? "stale" : status === 400 ? "invalidRequest" : "error");
    },
  });

  return (
    <LabelsContext.Provider value={config.labels}>
      <AssistantRuntimeProvider runtime={runtime}>
        <ChatThread failure={failure} clearError={clearError} chatUrl={config.chatUrl} />
      </AssistantRuntimeProvider>
    </LabelsContext.Provider>
  );
}
