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

const left = 52, right = 440, top = 12, bottom = 132;
const axisNumber = new Intl.NumberFormat("en", { notation: "compact", maximumFractionDigits: 2 });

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
  const values = points.map(({ value }) => value);
  const min = Math.min(0, ...values), max = Math.max(0, ...values);
  // Normalize before subtracting so even extreme finite values do not overflow.
  const scale = Math.max(-min, max) || 1;
  const span = max / scale - min / scale || 1;
  const y = (value: number) => bottom - (value / scale - min / scale) / span * (bottom - top);
  const zero = y(0);
  const step = (right - left) / points.length;
  const barWidth = Math.min(32, step * 0.72);
  const plotted = points.map((point, index) => ({ ...point, x: left + step * (index + 0.5), y: y(point.value) }));
  const ticks = [...new Set([max, 0, min])];
  const every = Math.ceil(points.length / 5);
  const last = points.length - 1;

  return (
    <figure className="chat-chart">
      <figcaption id={caption}><strong>{title}</strong> <span>({unit})</span></figcaption>
      <svg role="img" aria-labelledby={caption} viewBox="0 0 452 160" width="452" height="160">
        {ticks.map((tick) => (
          <g key={tick}>
            <line className="chat-chart__axis" x1={left} x2={right} y1={y(tick)} y2={y(tick)} />
            <text x={left - 6} y={y(tick)} dy=".32em" textAnchor="end">{axisNumber.format(tick)}</text>
          </g>
        ))}
        {type === "line" && (
          <polyline className="chat-chart__line" points={plotted.map(({ x, y }) => `${x},${y}`).join(" ")} />
        )}
        {plotted.map((point, index) => (
          <g key={index}>
            {type === "bar" ? (
              <rect x={point.x - barWidth / 2} y={Math.min(point.y, zero)} width={barWidth} height={Math.abs(point.y - zero)}>
                <title>{`${point.label}: ${point.value}`}</title>
              </rect>
            ) : (
              <circle cx={point.x} cy={point.y} r={3.5}><title>{`${point.label}: ${point.value}`}</title></circle>
            )}
            {(index === 0 || index === last || (index % every === 0 && index + every <= last)) && (
              <text x={point.x} y={bottom + 17} textAnchor={last === 0 ? "middle" : index === 0 ? "start" : index === last ? "end" : "middle"}>
                {point.label.length > 12 ? `${point.label.slice(0, 11)}…` : point.label}
              </text>
            )}
          </g>
        ))}
      </svg>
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
