import { useAui, useAuiState, type ToolCallMessagePartProps } from "@assistant-ui/react";
import { createContext, useContext, useId, useState } from "react";
import { z } from "zod";
import { useLabels } from "./chat_labels";

const pickerResult = z.object({
  options: z.array(z.string().min(1)).min(2).max(5),
  allow_free_text: z.boolean(),
});

export const ChoicePickerDisabled = createContext(false);

export function ChoicePicker({ result, toolCallId }: ToolCallMessagePartProps) {
  const aui = useAui();
  const labels = useLabels();
  const disabled = useContext(ChoicePickerDisabled);
  const busy = useAuiState((s) => s.thread.isRunning || s.thread.isLoading);
  const inputId = useId();
  const [draft, setDraft] = useState("");
  const picker = pickerResult.safeParse(result);
  if (!picker.success) return null;

  const reply = draft.trim();
  return (
    <fieldset className="chat-choices" disabled={disabled || busy}>
      <legend className="visually-hidden">{labels.choices}</legend>
      <div className="chat-choices__options">
        {picker.data.options.map((option) => (
          <button key={option} type="button" onClick={() => aui.thread().append({
            content: [{ type: "text", text: option }], runConfig: { custom: { choiceToolCallId: toolCallId } },
          })}>{option}</button>
        ))}
      </div>
      {picker.data.allow_free_text && (
        <form className="chat-choices__custom" onSubmit={(event) => {
          event.preventDefault();
          if (reply && !disabled && !busy) aui.thread().append(reply);
        }}>
          <label htmlFor={inputId}>{labels.choicePlaceholder}</label>
          <div>
            <input id={inputId} className="chat-input" value={draft} onChange={(event) => setDraft(event.currentTarget.value)} />
            <button type="submit" disabled={!reply}>{labels.choiceSend}</button>
          </div>
        </form>
      )}
    </fieldset>
  );
}
