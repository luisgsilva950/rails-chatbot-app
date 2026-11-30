require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new(chat: chat, turn_id: turn.id) }

  let(:chat) { Chat.create!.with_file_store(tools: :read) }
  let(:turn) { chat.messages.create!(role: "user", content: "Draw a chart.") }
  let(:source_tool) { "scheduling--list_service_types" }
  let(:options) do
    { chart_type: "bar", title: "Catalog prices", value_label: "BRL", sources: [ selection ] }
  end
  let(:selection) { { source_tool: source_tool, label_key: "group", value_key: "price" } }

  def query_call(conversation: chat, name: source_tool)
    message = conversation.messages.create!(role: "assistant")
    message.ruby_llm_tool_calls.create!(name: name, tool_call_id: SecureRandom.uuid)
  end

  def persist_result(content, conversation: chat, call: query_call(conversation: conversation))
    call.update!(result: conversation.messages.create!(role: "tool", content: content))
  end

  def render_rows(data, **changes)
    turn
    persist_result(data.to_json)
    tool.execute(**options.merge(sources: [ selection.merge(changes.except(:order, :annotate)) ], **changes.slice(:order, :annotate)))
  end

  it "exposes a reference and transform, not model-supplied points" do
    properties = tool.parameters_schema.fetch("properties")
    fields = properties.dig("sources", "items", "properties")
    expect(fields.keys).to include("source_tool", "source_index", "label_key", "aggregation", "fill_dates")
    expect(properties.keys + fields.keys).not_to include("points", "file_path")
    expect(fields.dig("fill_dates", "type")).to eq("boolean")
  end

  it "groups and orders arbitrary query rows without knowing their source" do
    rows = [ { group: "Wash", price: 20 }, { group: "Detail", price: 35 }, { group: "Wash", price: 30 } ]
    expect(render_rows(rows, aggregation: "sum", order: "value_desc")).to eq(
      chart_type: "bar", title: "Catalog prices", value_label: "BRL",
      points: [ { label: "Wash", value: 50 }, { label: "Detail", value: 35 } ]
    )
    expect(render_rows(rows, aggregation: "mean", order: "label_desc").fetch(:points)).to eq(
      [ { label: "Wash", value: 25 }, { label: "Detail", value: 35 } ]
    )
    expect(render_rows(rows, aggregation: "count", value_key: nil, order: "value_asc").fetch(:points)).to eq(
      [ { label: "Detail", value: 1 }, { label: "Wash", value: 2 } ]
    )
  end

  it "uses the conventional rows array, but does not guess between other candidate arrays" do
    actual = [ { group: "Wash", price: 20 } ]
    planned = [ { group: "Wash", price: 70 } ]
    expect(render_rows({ rows: actual, planned: planned }).fetch(:points)).to eq([ { label: "Wash", value: 20 } ])
    data = { actual: actual, planned: planned }
    expect(render_rows(data)).to eq(error: "Select an array of records from the query result.")
    expect(render_rows(data, rows_key: "planned").fetch(:points)).to eq([ { label: "Wash", value: 70 } ])
    expect(render_rows("no records")).to eq(error: "Select an array of records from the query result.")
  end

  it "selects the last invocation by default and can chart an earlier invocation" do
    turn
    first_call = query_call
    last_call = query_call
    persist_result([ { group: "Detail", price: 50 } ].to_json, call: last_call)
    persist_result([ { group: "Wash", price: 10 } ].to_json, call: first_call)

    expect(tool.execute(**options).fetch(:points)).to eq([ { label: "Detail", value: 50 } ])
    expect(tool.execute(**options.merge(sources: [ selection.merge(source_index: 1) ])).fetch(:points)).to eq([ { label: "Wash", value: 10 } ])
    expect(tool.execute(**options.merge(sources: [ selection.merge(source_index: 3) ]))).to eq(error: "No matching query result in this turn. Run the query first.")
  end

  it "does not use a result from an earlier turn or another chat" do
    persist_result([ { group: "Previous turn", price: 10 } ].to_json)
    turn
    other_chat = Chat.create!
    persist_result([ { group: "Other chat", price: 20 } ].to_json, conversation: other_chat)
    expect(tool.execute(**options)).to eq(error: "No matching query result in this turn. Run the query first.")
  end

  it "rejects invalid indexes and invalid chart presentation" do
    [ 0, "1" ].each do |index|
      expect(tool.execute(**options.merge(sources: [ selection.merge(source_index: index) ]))).to eq(error: "Choose a positive source index or omit it for the last result.")
    end
    expect(tool.execute(**options.merge(chart_type: "pie"))).to eq(error: "Choose a bar, line, or scatter chart.")
    expect(tool.execute(**options.merge(title: ""))).to eq(error: "Choose a chart title and unit.")
  end

  it "reports invalid JSON without rendering misleading data" do
    turn
    persist_result("not JSON")
    expect(tool.execute(**options)).to eq(error: "The query result is not valid JSON.")
  end

  it "rejects invalid source counts and labels that cannot be matched for a scatter plot" do
    turn
    scatter = options.merge(chart_type: "scatter", x_value_label: "Hours")
    expect(tool.execute(**scatter)).to eq(error: "Use one source for bars, up to six for lines, or two for scatter.")
    sources = [ selection.merge(source_index: 1), selection.merge(source_index: 2) ]
    expect(tool.execute(**scatter.merge(sources: sources, x_value_label: nil))).to eq(error: "Choose an X-axis label for the scatter chart.")
    persist_result([ { group: "Wash", price: 10 } ].to_json)
    expect(tool.execute(**scatter.merge(sources: sources))).to eq(error: "No matching query result in this turn. Run the query first.")
    persist_result([ { group: "Detail", price: 20 } ].to_json)
    expect(tool.execute(**scatter.merge(sources: sources))).to eq(error: "No matching labels between the two chart sources.")
  end

  it "does not silently trim matched scatter points past the chart limit" do
    turn
    rows = Array.new(Ui::ChartSeries::MAX_POINTS + 1) { |i| { group: "Day #{i}", price: i } }
    persist_result(rows.to_json)
    expect(tool.execute(**options.merge(chart_type: "scatter", sources: [ selection, selection ], x_value_label: "Hours")))
      .to eq(error: "A chart needs 1 to #{Ui::ChartSeries::MAX_POINTS} points.")
  end

  it "aligns more than two lines by label without losing zeros, inventing values, or depending on row order" do
    turn
    persist_result([ { group: "2026-05-03", price: 120 }, { group: "2026-05-01", price: 0 } ].to_json)
    persist_result([ { group: "2026-05-02", price: 90 }, { group: "2026-05-01", price: 75 } ].to_json)
    persist_result([ { group: "2026-05-03", price: 60 } ].to_json)
    sources = %w[First Second Third].each_with_index.map { |label, i| selection.merge(series_label: label, source_index: i + 1) }
    expect(tool.execute(**options.merge(chart_type: "line", sources: sources, order: "label_desc"))).to include(
      chart_type: "multi_line", series: %w[First Second Third], points: [
        { label: "2026-05-03", values: [ 120, nil, 60 ] },
        { label: "2026-05-02", values: [ nil, 90, nil ] },
        { label: "2026-05-01", values: [ 0, 75, nil ] }
      ]
    )
  end

  it "rejects ambiguous or empty multi-line comparisons" do
    turn
    persist_result([].to_json)
    named = selection.merge(series_label: "First")
    args = options.merge(chart_type: "line", sources: [ named, selection.merge(series_label: "Second") ])
    expect(tool.execute(**args.merge(sources: [ named, selection ]))).to eq(error: "Give each line a distinct series label.")
    expect(tool.execute(**args.merge(sources: [ named, named ]))).to eq(error: "Give each line a distinct series label.")
    expect(tool.execute(**args.merge(order: "value_asc"))).to eq(error: "Sort a multi-series chart by label.")
    expect(tool.execute(**args.merge(annotate: true))).to eq(error: "One chart statistic would combine separate series. Omit annotations for multiple lines.")
    expect(tool.execute(**args)).to eq(error: "A chart needs 1 to #{Ui::ChartSeries::MAX_POINTS} points.")
    expect(tool.execute(**args.merge(sources: Array.new(Ui::MultiLineChart::MAX_SERIES + 1, named)))).to eq(error: "Use one source for bars, up to six for lines, or two for scatter.")
  end

  it "rejects invalid records and plans instead of making up or dropping points" do
    row = { group: "Wash", price: 10 }
    expect(render_rows([ row ], aggregation: "invent")).to eq(error: "Choose a supported aggregation and order.")
    expect(render_rows([ row ], order: "invent")).to eq(error: "Choose a supported aggregation and order.")
    expect(render_rows([ row ], value_key: nil)).to eq(error: "Choose a label field and a numeric value field.")
    expect(render_rows([ row ], rows_key: "items")).to eq(error: "Select an array of records from the query result.")
    expect(render_rows([ row ], label_key: "missing")).to eq(error: "Each record needs a non-empty text label.")
    expect(render_rows([ row ], value_key: "group")).to eq(error: "Each record needs a finite numeric value.")
    expect(render_rows([ 1 ])).to eq(error: "Each record needs a non-empty text label.")
    expect(render_rows([ row.merge(price: Float::INFINITY) ])).to eq(error: "Each record needs a finite numeric value.")
    expect(render_rows([ row, row ])).to eq(error: "Duplicate labels require an aggregation.")
    [ [], Array.new(Ui::ChartSeries::MAX_POINTS + 1) { |i| { group: "Group #{i}", price: 1 } } ].each do |rows|
      expect(render_rows(rows)).to eq(error: "A chart needs 1 to #{Ui::ChartSeries::MAX_POINTS} points.")
    end
  end

  it "only fills an explicit complete date range and annotates the sorted series" do
    query = { start_date: "2026-05-01", end_date: "2026-05-03", days: [
      { group: "2026-05-03", price: 2.0 }, { group: "2026-05-01", price: 2 }
    ] }
    transform = { rows_key: "days", fill_dates: true, annotate: true, order: "label_desc" }
    expect(render_rows(query, **transform)).to include(
      points: [ { label: "2026-05-03", value: 2 }, { label: "2026-05-02", value: 0 }, { label: "2026-05-01", value: 2 } ],
      total: 4, thresholds: [ { label: "Average", value: 1.33 }, { label: "Maximum", value: 2 } ],
      markers: [ { label: "Peak (2 tied)", point_index: 2 } ]
    )
    expect(render_rows(query.merge(days: []), **transform)).to include(total: 0, markers: [])
    expect(render_rows(query.merge(truncated: true), **transform)).to eq(
      error: "The query was truncated; fetch the complete range before filling dates."
    )
    %w[2026-5-2 20260502].each do |date|
      expect(render_rows(query.merge(start_date: date), **transform)).to eq(
        error: "Zero filling requires YYYY-MM-DD labels and date fields."
      )
    end
    expect(render_rows(query.merge(start_date: "2026-05-02"), **transform)).to eq(
      error: "Choose a range of 1 to #{Ui::ChartSeries::MAX_POINTS} days covering all chart labels."
    )
  end
end
