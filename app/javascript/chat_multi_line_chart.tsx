import { useId } from "react";
import { CartesianGrid, Line, LineChart, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { z } from "zod";
import { useLabels } from "./chat_labels";

export const multiLineResult = z.object({
  chart_type: z.literal("multi_line"),
  title: z.string().min(1),
  value_label: z.string().min(1),
  series: z.array(z.string().min(1)).min(2).max(6),
  points: z.array(z.object({ label: z.string().min(1), values: z.array(z.number().nullable()) })).min(1).max(365),
}).refine(({ series, points }) => points.every(({ values }) => values.length === series.length));

type MultiLineData = z.infer<typeof multiLineResult>;
type MultiLinePoint = MultiLineData["points"][number];

const lineStyles = [
  { stroke: "var(--primary)", dash: undefined },
  { stroke: "#b45309", dash: "6 3" },
  { stroke: "#09753e", dash: "2 3" },
  { stroke: "#7e42a6", dash: "8 3 2 3" },
  { stroke: "#06778b", dash: "10 4" },
  { stroke: "#b02a57", dash: "3 3 1 3" },
] as const;

const tickStyle = { fill: "var(--muted)", fontSize: 11 };

export function MultiLineChart({ data }: { data: MultiLineData }) {
  const caption = useId();
  const labels = useLabels();
  const { title, series, points, value_label: unit } = data;
  const lines = series.map((name, index) => ({ name, ...lineStyles[index]!,
    key: (point: MultiLinePoint) => point.values[index] ?? null,
    showDots: points.length <= 24 || points.some(({ values }) => values[index] === null),
  }));

  return (
    <figure className="chat-chart" aria-labelledby={caption}>
      <figcaption id={caption}><strong>{title}</strong> <span>({unit})</span></figcaption>
      <div className="chat-chart__plot">
        <ResponsiveContainer width="100%" height="100%">
          <LineChart data={points} title={title} desc={labels.chartPoints} margin={{ top: 10, right: 28, bottom: 2, left: 8 }}>
            <CartesianGrid vertical={false} stroke="var(--border)" />
            <XAxis dataKey="label" interval="preserveStartEnd" minTickGap={16} padding={{ left: 12, right: 12 }}
              tick={tickStyle} tickLine={false} axisLine={false} />
            <YAxis width="auto" domain={["auto", "auto"]} tick={tickStyle} tickLine={false} axisLine={false} />
            <Tooltip isAnimationActive={false} cursor={{ stroke: "var(--muted)" }}
              content={({ active, activeIndex, accessibilityLayer }) => {
                if (!active || activeIndex === undefined) return null;
                const point = points[Number(activeIndex)];
                if (!point) return null;
                return (
                  <div className="chat-chart__tooltip" role={accessibilityLayer ? "status" : undefined}>
                    <strong>{point.label}</strong>
                    {lines.map(({ name, stroke, dash }, index) => (
                      <div key={name}>
                        <span className="chat-chart__series-swatch" style={{ color: stroke }} data-dashed={!!dash || undefined} aria-hidden="true" />
                        {name}: {point.values[index] === null ? "—" : `${point.values[index]} ${unit}`}
                      </div>
                    ))}
                  </div>
                );
              }} />
            {lines.map(({ name, key, stroke, dash, showDots }) => (
              <Line key={name} name={name} dataKey={key} stroke={stroke} strokeDasharray={dash}
                strokeWidth={2} dot={showDots ? { r: 3 } : false} connectNulls={false} isAnimationActive={false} />
            ))}
          </LineChart>
        </ResponsiveContainer>
      </div>
      <ul className="chat-chart__annotations">
        {lines.map(({ name, stroke, dash }) => (
          <li key={name}>
            <span className="chat-chart__series-swatch" style={{ color: stroke }} data-dashed={!!dash || undefined} aria-hidden="true" />
            {name}
          </li>
        ))}
      </ul>
    </figure>
  );
}
