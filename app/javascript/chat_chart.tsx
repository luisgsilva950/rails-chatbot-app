import type { ToolCallMessagePartProps } from "@assistant-ui/react";
import { useId } from "react";
import {
  Bar, BarChart, CartesianGrid, Line, LineChart, ReferenceDot, ReferenceLine,
  ResponsiveContainer, Scatter, ScatterChart, Tooltip, XAxis, YAxis,
} from "recharts";
import { z } from "zod";
import { useLabels } from "./chat_labels";
import { MultiLineChart, multiLineResult } from "./chat_multi_line_chart";

const chartBase = z.object({
  title: z.string().min(1),
  value_label: z.string().min(1),
  thresholds: z.array(z.object({ label: z.string().min(1), value: z.number() })).default([]),
  markers: z.array(z.object({ label: z.string().min(1), point_index: z.int().nonnegative() })).default([]),
});
const chartPoint = z.object({ label: z.string().min(1), value: z.number() });
const chartResult = z.discriminatedUnion("chart_type", [
  chartBase.extend({ chart_type: z.enum(["bar", "line"]), points: z.array(chartPoint).min(1).max(365) }),
  chartBase.extend({
    chart_type: z.literal("scatter"),
    x_value_label: z.string().min(1),
    points: z.array(chartPoint.extend({ x: z.number() })).min(1).max(365),
  }),
  multiLineResult,
]).refine((data) => data.chart_type === "multi_line" ||
  data.markers.every(({ point_index }) => point_index < data.points.length));
type ChartData = z.infer<typeof chartResult>;
type SinglePlotData = Exclude<ChartData, { chart_type: "multi_line" }>;

export function ChartToolResult({ result, isError }: ToolCallMessagePartProps) {
  const labels = useLabels();
  if (!isError && result === undefined) return null;

  const chart = chartResult.safeParse(result);
  if (isError || !chart.success) return <p className="tool-status">{labels.toolError}</p>;

  if (chart.data.chart_type === "multi_line") return <MultiLineChart data={chart.data} />;
  return chart.data.chart_type === "scatter" ? <ComparisonChart data={chart.data} /> : <Chart data={chart.data} />;
}

function Chart({ data }: { data: Exclude<SinglePlotData, { chart_type: "scatter" }> }) {
  const caption = useId();
  const labels = useLabels();
  const { chart_type: type, title, value_label: unit, points, thresholds, markers } = data;
  const indexedPoints = points.map((point, index) => ({ ...point, index }));
  const ChartComponent = type === "bar" ? BarChart : LineChart;
  const thresholdValues = [...new Set(thresholds.map(({ value }) => value))];
  const markerLabels = new Map<number, string[]>();
  for (const marker of markers) {
    const names = markerLabels.get(marker.point_index);
    if (names) names.push(marker.label);
    else markerLabels.set(marker.point_index, [marker.label]);
  }

  function valueDomain([min, max]: readonly [number, number]): [number, number] {
    const low = Math.min(0, min, ...thresholdValues);
    const high = Math.max(0, max, ...thresholdValues);
    if (low === high) return [0, 1];
    const space = (high - low) * 0.08;
    return [low < 0 ? low - space : 0, high > 0 ? high + space : 0];
  }

  return (
    <figure className="chat-chart" aria-labelledby={caption}>
      <figcaption id={caption}><strong>{title}</strong> <span>({unit})</span></figcaption>
      <div className="chat-chart__plot">
        <ResponsiveContainer width="100%" height="100%">
          <ChartComponent data={indexedPoints} title={title} desc={labels.chartPoints}
            margin={{ top: 10, right: 20, bottom: 2, left: 0 }}>
            <CartesianGrid vertical={false} stroke="var(--border)" />
            <XAxis dataKey="index" interval="preserveStartEnd" minTickGap={16}
              tickFormatter={(index: number) => points[index]!.label}
              tick={{ fill: "var(--muted)", fontSize: 11 }} tickLine={false} axisLine={false}
              padding={type === "line" ? { left: 12, right: 12 } : undefined} />
            <YAxis width="auto" domain={valueDomain} allowDataOverflow
              tick={{ fill: "var(--muted)", fontSize: 11 }} tickLine={false} axisLine={false} />
            <Tooltip isAnimationActive={false} cursor={{ stroke: "var(--muted)", fill: "transparent" }}
              content={({ active, activeIndex, accessibilityLayer }) => {
                if (!active || activeIndex === undefined) return null;
                const index = Number(activeIndex);
                const point = points[index];
                if (!point) return null;
                return (
                  <div className="chat-chart__tooltip" role={accessibilityLayer ? "status" : undefined}>
                    <strong>{point.label}: {point.value} {unit}</strong>
                    {markerLabels.get(index)?.map((label, i) => <div key={i}>{label}</div>)}
                  </div>
                );
              }} />
            {type === "bar"
              ? <Bar dataKey="value" fill="var(--primary)" maxBarSize={56} isAnimationActive={false} />
              : <Line dataKey="value" stroke="var(--primary)" strokeWidth={2}
                  dot={points.length <= 24 ? { r: 3 } : false} isAnimationActive={false} />}
            {thresholdValues.map((value, index) => (
              <ReferenceLine key={value} y={value} stroke="var(--muted)" strokeWidth={1.5}
                strokeDasharray={index % 2 === 0 ? "6 3" : "2 3"} zIndex={500} />
            ))}
            {[...markerLabels.keys()].map((index) => (
              <ReferenceDot key={index} x={index} y={points[index]!.value} r={5}
                fill="var(--fg)" stroke="var(--surface)" strokeWidth={2} zIndex={600} />
            ))}
          </ChartComponent>
        </ResponsiveContainer>
      </div>
      <ChartAnnotations data={data} thresholdValues={thresholdValues} />
    </figure>
  );
}

function ComparisonChart({ data }: { data: Extract<ChartData, { chart_type: "scatter" }> }) {
  const caption = useId();
  const labels = useLabels();
  const { title, points, x_value_label: xLabel, value_label: yLabel, thresholds, markers } = data;
  const thresholdValues = [...new Set(thresholds.map(({ value }) => value))];
  const axisText = { fill: "var(--muted)", fontSize: 11 };

  return (
    <figure className="chat-chart" aria-labelledby={caption}>
      <figcaption id={caption}><strong>{title}</strong></figcaption>
      <div className="chat-chart__plot">
        <ResponsiveContainer width="100%" height="100%">
          <ScatterChart title={title} desc={labels.chartPoints} margin={{ top: 12, right: 16, bottom: 4, left: 0 }}>
            <CartesianGrid stroke="var(--border)" />
            <XAxis type="number" dataKey="x" height={40} tick={axisText} tickLine={false} minTickGap={16}
              domain={["auto", "auto"]} padding={{ left: 8, right: 8 }}
              label={{ ...axisText, value: xLabel, position: "insideBottom", offset: 0 }} />
            <YAxis type="number" dataKey="value" width={76} tick={axisText} tickLine={false}
              domain={["auto", "auto"]} padding={{ top: 8, bottom: 8 }}
              label={{ ...axisText, value: yLabel, position: "insideLeft", angle: -90 }} />
            <Tooltip isAnimationActive={false} content={({ active, activeIndex, accessibilityLayer }) => {
              if (!active || activeIndex === undefined) return null;
              const index = Number(activeIndex);
              const point = points[index];
              if (!point) return null;
              return (
                <div className="chat-chart__tooltip" role={accessibilityLayer ? "status" : undefined}>
                  <strong>{point.label}</strong>
                  <div>{xLabel}: {point.x}</div>
                  <div>{yLabel}: {point.value}</div>
                  {markers.filter(({ point_index }) => point_index === index).map(({ label }, i) => <div key={i}>{label}</div>)}
                </div>
              );
            }} />
            <Scatter data={points} fill="var(--primary)" isAnimationActive={false} />
            {thresholdValues.map((value, index) => (
              <ReferenceLine key={value} y={value} stroke="var(--muted)" strokeWidth={1.5}
                strokeDasharray={index % 2 === 0 ? "6 3" : "2 3"} pointerEvents="none" zIndex={500} />
            ))}
            {markers.map(({ point_index }, index) => (
              <ReferenceDot key={index} x={points[point_index]!.x} y={points[point_index]!.value} r={5}
                fill="var(--fg)" stroke="var(--surface)" strokeWidth={2} pointerEvents="none" zIndex={600} />
            ))}
          </ScatterChart>
        </ResponsiveContainer>
      </div>
      <ChartAnnotations data={data} thresholdValues={thresholdValues} />
    </figure>
  );
}

function ChartAnnotations({ data, thresholdValues }: { data: SinglePlotData; thresholdValues: number[] }) {
  const { thresholds, markers, points } = data;
  if (thresholds.length === 0 && markers.length === 0) return null;
  return (
    <ul className="chat-chart__annotations">
      {thresholds.map(({ label, value }, index) => (
        <li key={index}>
          <span className="chat-chart__threshold" data-dotted={thresholdValues.indexOf(value) % 2 === 1 || undefined} aria-hidden="true" />
          {label}: <strong>{data.chart_type === "scatter" ? `${data.value_label}: ${value}` : `${value} ${data.value_label}`}</strong>
        </li>
      ))}
      {markers.map(({ point_index: index, label }, i) => (
        <li key={i}>
          <span className="chat-chart__marker" aria-hidden="true" />
          {label}: <strong>{points[index]!.label}</strong>
        </li>
      ))}
    </ul>
  );
}
