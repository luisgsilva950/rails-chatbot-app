import { HttpAgent, type Message } from "@ag-ui/client";
import {
  AssistantRuntimeProvider,
  AuiConfig,
  AuiProvider,
  ExportedMessageRepository,
  Tools,
  useAui,
  useAuiState,
  type ThreadHistoryAdapter,
  type ToolCallMessagePartProps,
} from "@assistant-ui/react";
import {
  fromAgUiMessages,
  useAgUiRuntime,
  useAgUiSendA2uiAction,
} from "@assistant-ui/react-ag-ui";
import {
  createActionRegistry,
  defaultGenerativeUILibrary,
  JSONGenerativeUI,
} from "@assistant-ui/generative-ui/react";
import { useCallback, useMemo, useState } from "react";
import { LabelsContext, useLabels, type ChatFailure, type ChatLabels } from "./chat_labels";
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
        <ChatTools disabled={failure === "stale" || failure === "invalidRequest"}>
          <ChatThread failure={failure} clearError={clearError} chatUrl={config.chatUrl} />
        </ChatTools>
      </AssistantRuntimeProvider>
    </LabelsContext.Provider>
  );
}

function ChatTools({ children, disabled }: { children: React.ReactNode; disabled: boolean }) {
  const aui = useAui();
  const sendAction = useAgUiSendA2uiAction();
  const toolkit = useMemo(() => {
    const ui = new JSONGenerativeUI({
      library: defaultGenerativeUILibrary,
      actions: createActionRegistry({
        "a2ui:action": ({ payload }) => sendAction(payload),
      }),
    });
    const present = ui.present({ display: "standalone" });
    const Present = present.render!;
    return {
      present: {
        ...present,
        render: (props: ToolCallMessagePartProps<Record<string, unknown>, Record<string, never>>) => (
          <ChoiceSurface disabled={disabled}><Present {...props} /></ChoiceSurface>
        ),
      },
    };
  }, [sendAction, disabled]);

  return (
    <AuiProvider extends={aui} config={AuiConfig({ tools: Tools({ toolkit }) })}>
      {children}
    </AuiProvider>
  );
}

function ChoiceSurface({ children, disabled }: { children: React.ReactNode; disabled: boolean }) {
  const labels = useLabels();
  const isRunning = useAuiState((s) => s.thread.isRunning);
  return (
    <fieldset className="chat-choices" aria-label={labels.choices} disabled={isRunning || disabled}>
      <legend className="visually-hidden">{labels.choices}</legend>
      {children}
    </fieldset>
  );
}
