import { defaultGenerativeUILibrary, renderGenerativeUI } from "@assistant-ui/generative-ui/react";
import type { ToolCallMessagePartProps } from "@assistant-ui/react";
import { useId } from "react";
import { z } from "zod";
import { useLabels } from "./chat_labels";

const chartResult = z.object({
  chart_type: z.enum(["bar", "line"]),
  title: z.string().min(1),
  value_label: z.string().min(1),
  points: z.array(z.object({ label: z.string().min(1), value: z.number() })).min(1).max(24),
});
type ChartData = z.infer<typeof chartResult>;

export function ChartToolResult({ result, isError }: ToolCallMessagePartProps) {
  const labels = useLabels();
  if (!isError && result === undefined) return null;

  const chart = chartResult.safeParse(result);
  if (isError || !chart.success) return <p className="tool-status">{labels.toolError}</p>;

  return <Chart data={chart.data} />;
}

function Chart({ data }: { data: ChartData }) {
  const caption = useId();
  const labels = useLabels();
  const { chart_type: type, title, value_label: unit, points } = data;

  return (
    <figure className="chat-chart" aria-labelledby={caption}>
      <figcaption id={caption}><strong>{title}</strong> <span>({unit})</span></figcaption>
      {renderGenerativeUI(
        { $type: "Chart", variant: type, data: points, showAxis: true },
        defaultGenerativeUILibrary,
        { status: "done" },
      )}
      <details>
        <summary>{labels.chartData}</summary>
        <table aria-label={unit}><tbody>
          {points.map(({ label, value }, index) => (
            <tr key={index}><th scope="row">{label}</th><td>{value}</td></tr>
          ))}
        </tbody></table>
      </details>
    </figure>
  );
}
