import { defaultGenerativeUILibrary, renderGenerativeUI } from "@assistant-ui/generative-ui/react";
import type { ToolCallMessagePartProps } from "@assistant-ui/react";
import { useId, useMemo, useState, type KeyboardEvent } from "react";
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
  const [tabStop, setTabStop] = useState(0);
  const [focused, setFocused] = useState(false);
  const [hovered, setHovered] = useState<number | null>(null);
  const active = hovered ?? (focused ? tabStop : null);
  const detail = active === null ? undefined : points[active];
  const chart = useMemo(() => renderGenerativeUI(
    { $type: "Chart", variant: type, data: points, showAxis: true },
    defaultGenerativeUILibrary,
    { status: "done" },
  ), [type, points]);

  function movePoint(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    let next: number;
    switch (event.key) {
      case "ArrowLeft": next = Math.max(index - 1, 0); break;
      case "ArrowRight": next = Math.min(index + 1, points.length - 1); break;
      case "Home": next = 0; break;
      case "End": next = points.length - 1; break;
      default: return;
    }
    event.preventDefault();
    setHovered(null);
    const target = event.currentTarget.parentElement?.children.item(next);
    if (target instanceof HTMLButtonElement) target.focus();
  }

  return (
    <figure className={`chat-chart chat-chart--${type}`} aria-labelledby={caption}>
      <figcaption id={caption}><strong>{title}</strong> <span>({unit})</span></figcaption>
      <div className="chat-chart__readout" aria-hidden="true">
        {detail && <span>{detail.label}: {detail.value} {unit}</span>}
      </div>
      <div className="chat-chart__plot">
        {chart}
        <div className="chat-chart__points" role="group" aria-label={labels.chartPoints}
          onPointerLeave={() => setHovered(null)}>
          {points.map((point, index) => (
            <button
              key={index}
              className="chat-chart__point"
              type="button"
              tabIndex={index === Math.min(tabStop, points.length - 1) ? 0 : -1}
              aria-label={`${point.label}: ${point.value} ${unit}`}
              data-active={active === index ? "" : undefined}
              onPointerEnter={() => setHovered(index)}
              onFocus={() => { setTabStop(index); setFocused(true); }}
              onBlur={() => setFocused(false)}
              onClick={(event) => event.currentTarget.focus()}
              onKeyDown={(event) => movePoint(event, index)}
            />
          ))}
        </div>
      </div>
    </figure>
  );
}
