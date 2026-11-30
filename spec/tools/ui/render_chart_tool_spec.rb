require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new(chat: chat, turn_id: turn.id, source_tools: [ source_tool ]) }

  let(:chat) { Chat.create!.with_file_store(tools: :read) }
  let(:turn) { chat.messages.create!(role: "user", content: "Draw a chart.") }
  let(:source_tool) { "scheduling--list_service_types" }
  let(:options) do
    { chart_type: "bar", source_tool: source_tool, title: "Catalog prices", value_label: "BRL", label_key: "group", value_key: "price" }
  end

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
    tool.execute(**options.merge(changes))
  end

  it "exposes a reference and transform, not model-supplied points" do
    properties = tool.parameters_schema.fetch("properties")
    expect(properties.keys).to include("source_tool", "source_index", "label_key", "aggregation", "order", "fill_dates")
    expect(properties.keys).not_to include("points", "file_path")
    expect(properties.dig("fill_dates", "properties").keys).to contain_exactly("start_key", "end_key")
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

  it "selects the last invocation by default and can chart an earlier invocation" do
    turn
    first_call = query_call
    last_call = query_call
    persist_result([ { group: "Detail", price: 50 } ].to_json, call: last_call)
    persist_result([ { group: "Wash", price: 10 } ].to_json, call: first_call)

    expect(tool.execute(**options).fetch(:points)).to eq([ { label: "Detail", value: 50 } ])
    expect(tool.execute(**options, source_index: 1).fetch(:points)).to eq([ { label: "Wash", value: 10 } ])
    expect(tool.execute(**options, source_index: 3)).to eq(error: "No matching query result in this turn. Run the query first.")
  end

  it "does not use a result from an earlier turn or another chat" do
    persist_result([ { group: "Previous turn", price: 10 } ].to_json)
    turn
    other_chat = Chat.create!
    persist_result([ { group: "Other chat", price: 20 } ].to_json, conversation: other_chat)
    expect(tool.execute(**options)).to eq(error: "No matching query result in this turn. Run the query first.")
  end

  it "rejects unsupported sources, invalid indexes, and invalid chart presentation" do
    turn
    blocked_tool = "customer_lookup--find_customer_by_phone"
    persist_result([ { group: "Private data", price: 10 } ].to_json, call: query_call(name: blocked_tool))
    expect(tool.execute(**options.merge(source_tool: blocked_tool))).to eq(error: "Choose a supported chart source tool.")
    [ 0, "1" ].each do |index|
      expect(tool.execute(**options, source_index: index)).to eq(error: "Choose a positive source index or omit it for the last result.")
    end
    expect(tool.execute(**options.merge(chart_type: "pie"))).to eq(error: "Choose a bar or line chart.")
    expect(tool.execute(**options.merge(title: ""))).to eq(error: "Choose a chart title and unit.")
  end

  it "reports invalid JSON without rendering misleading data" do
    turn
    persist_result("not JSON")
    expect(tool.execute(**options)).to eq(error: "The query result is not valid JSON.")
  end

  it "rejects invalid records and plans instead of making up or dropping points" do
    row = { group: "Wash", price: 10 }
    expect(render_rows([ row ], aggregation: "invent")).to eq(error: "Choose a supported aggregation and order.")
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
    transform = { rows_key: "days", fill_dates: { "start_key" => "start_date", "end_key" => "end_date" },
      annotate: true, order: "label_desc" }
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
