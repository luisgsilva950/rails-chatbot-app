import {
  ComposerPrimitive,
  MessagePrimitive,
  ThreadPrimitive,
  useAuiState,
  type TextMessagePartProps,
  type ToolCallMessagePartProps,
} from "@assistant-ui/react";
import { useEffect } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { ChartToolResult } from "./chat_chart";
import { ChoicePicker, ChoicePickerDisabled } from "./chat_choice_picker";
import { useLabels, type ChatFailure } from "./chat_labels";

export function ChatThread({ failure, clearError, chatUrl }: {
  failure: ChatFailure;
  clearError: () => void;
  chatUrl: string;
}) {
  const labels = useLabels();
  const isRunning = useAuiState((s) => s.thread.isRunning);
  const isLoading = useAuiState((s) => s.thread.isLoading);
  const isEmpty = useAuiState((s) => s.thread.messages.length === 0);
  const needsReload = failure === "stale" || failure === "invalidRequest";

  useEffect(() => {
    if (isRunning) clearError();
  }, [isRunning, clearError]);

  return (
    <ThreadPrimitive.Root className="chat-thread">
      <ThreadPrimitive.Viewport className="chat-log" role="log" aria-live="polite">
        {isEmpty && !isLoading && <p className="chat-empty">{labels.empty}</p>}
        <ChoicePickerDisabled.Provider value={needsReload}>
          <ThreadPrimitive.Messages>
            {({ message }) => message.role === "system" ? null : <ChatMessage />}
          </ThreadPrimitive.Messages>
        </ChoicePickerDisabled.Provider>
        {isRunning && (
          <div className="chat-typing" role="status" aria-label={labels.typing}>
            <span className="typing" aria-hidden="true"><span /><span /><span /></span>
            <span className="visually-hidden">{labels.typing}</span>
          </div>
        )}
        {failure && (
          <p className="chat-error" role="alert">
            {labels[failure]}
            {needsReload && <> <a href={chatUrl} data-turbo="false">{labels.reload}</a></>}
          </p>
        )}
      </ThreadPrimitive.Viewport>
      <ComposerPrimitive.Root className="chat-form">
        <label htmlFor="message_content" className="visually-hidden">{labels.placeholder}</label>
        <ComposerPrimitive.Input
          id="message_content"
          className="chat-input"
          placeholder={labels.placeholder}
          autoComplete="off"
          disabled={isRunning || isLoading || needsReload}
          maxRows={6}
          addAttachmentOnPaste={false}
        />
        <ComposerPrimitive.Send className="btn btn-primary" disabled={isRunning || isLoading || needsReload}>
          {isRunning ? labels.sending : labels.send}
        </ComposerPrimitive.Send>
      </ComposerPrimitive.Root>
    </ThreadPrimitive.Root>
  );
}

function ChatMessage() {
  const labels = useLabels();
  const role = useAuiState((s) => s.message.role);
  const label = role === "user" ? labels.user : labels.assistant;
  return (
    <MessagePrimitive.Root className={`message message--${role}`}>
      <span className="message__avatar" aria-hidden="true">
        <svg viewBox="0 0 24 24" fill="currentColor">
          <path d={role === "user"
            ? "M12 12a5 5 0 1 0-5-5 5 5 0 0 0 5 5zm0 2c-3.866 0-9 1.943-9 5.5V21h18v-1.5C21 15.943 15.866 14 12 14z"
            : "M12 2a2 2 0 0 1 2 2v1h3a3 3 0 0 1 3 3v3a1 1 0 0 1-1 1h-1v3a4 4 0 0 1-4 4H10a4 4 0 0 1-4-4v-3H5a1 1 0 0 1-1-1V8a3 3 0 0 1 3-3h3V4a2 2 0 0 1 2-2zm-3 9a1.5 1.5 0 1 0 0 3 1.5 1.5 0 0 0 0-3zm6 0a1.5 1.5 0 1 0 0 3 1.5 1.5 0 0 0 0-3z"} />
        </svg>
      </span>
      <span className="message__role">{label}</span>
      <div className="message__bubble" data-markdown={role === "assistant" ? "" : undefined}>
        <MessagePrimitive.Parts components={{
          Text: role === "user" ? PlainText : MarkdownText,
          tools: { by_name: { "ui--render_chart": ChartToolResult, "ui--suggest_choices": ChoicePicker }, Fallback: ToolStatus },
        }} />
      </div>
    </MessagePrimitive.Root>
  );
}

function PlainText({ text }: TextMessagePartProps) {
  return <p>{text}</p>;
}

function MarkdownText({ text }: TextMessagePartProps) {
  // ReactMarkdown escapes model HTML and rejects unsafe link protocols.
  return <ReactMarkdown remarkPlugins={[remarkGfm]}>{text}</ReactMarkdown>;
}

function ToolStatus({ status, isError }: ToolCallMessagePartProps) {
  const labels = useLabels();
  if (!isError && status.type !== "running") return null;

  return <p className="tool-status">{isError ? labels.toolError : labels.toolRunning}</p>;
}
