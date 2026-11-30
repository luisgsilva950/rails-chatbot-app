import { createContext, useContext } from "react";

export type ChatLabels = {
  placeholder: string;
  send: string;
  sending: string;
  typing: string;
  choices: string;
  choicePlaceholder: string;
  choiceSend: string;
  error: string;
  invalidRequest: string;
  stale: string;
  reload: string;
  empty: string;
  toolRunning: string;
  toolError: string;
  chartPoints: string;
  user: string;
  assistant: string;
};

export type ChatFailure = "error" | "invalidRequest" | "stale" | null;

export const LabelsContext = createContext<ChatLabels | null>(null);

export function useLabels() {
  return useContext(LabelsContext)!;
}
