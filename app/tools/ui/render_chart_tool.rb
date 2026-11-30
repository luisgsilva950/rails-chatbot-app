class Ui::RenderChartTool < ApplicationTool
  publish_browser_result
  inline_limit false # AG-UI needs the full, replayable chart payload.

  TYPES = %w[bar line].freeze

  description "Builds a chart from an already completed query in this chat turn. Specify the source tool and transformations, not the data or a file path."

  parameters do
    string :chart_type, enum: TYPES
    string :source_tool, description: "Name of the query tool whose completed result to chart. Run the query before calling this tool."
    integer :source_index, required: false, description: "Which completed result of source_tool in this turn (1 = first). Omit to use the last."
    string :title
    string :value_label, description: "Unit for the plotted values (e.g. BRL, °C, bookings)."
    string :rows_key, required: false, description: "Top-level array field in the query result. Defaults to rows."
    string :label_key, description: "Text field for grouping or labeling points."
    string :value_key, required: false, description: "Numeric field to plot; omit for aggregation=count."
    string :aggregation, enum: Ui::ChartSeries::AGGREGATIONS, required: false, description: "Combine records with the same label. Default: none."
    string :order, enum: Ui::ChartSeries::ORDERS, required: false, description: "Sort by label or value. Default: label_asc."
    object :fill_dates, required: false, description: "Explicitly fill unobserved calendar days with zero. Omit if missing observations should stay missing." do
      string :start_key, description: "Result field for the inclusive start date."
      string :end_key, description: "Result field for the inclusive end date."
    end
    boolean :annotate, required: false, description: "Include average, maximum, peak, and the total of the plotted values."
  end

  def initialize(chat:, turn_id:, source_tools:)
    @chat = chat
    @turn_id = turn_id
    @source_tools = source_tools
  end

  def execute(chart_type:, source_tool:, title:, value_label:, label_key:, source_index: nil, rows_key: "rows", value_key: nil,
    aggregation: "none", order: "label_asc", fill_dates: nil, annotate: false)
    return { error: "Choose a bar or line chart." } unless TYPES.include?(chart_type)

    return { error: "Choose a chart title and unit." } if title.blank? || value_label.blank?

    return { error: "Choose a supported chart source tool." } unless @source_tools.include?(source_tool)
    if !source_index.nil? && (!source_index.is_a?(Integer) || source_index < 1)
      return { error: "Choose a positive source index or omit it for the last result." }
    end

    result = source_result(source_tool, source_index)
    return { error: "No matching query result in this turn. Run the query first." } unless result

    path = result.spilled_path
    data = JSON.parse(path ? @chat.file_store.read(path) : result.content)
    data = { "rows" => data } if data.is_a?(Array)

    series = Ui::ChartSeries.new(data).call(label_key: label_key, value_key: value_key, rows_key: rows_key,
      aggregation: aggregation, order: order, fill_dates: fill_dates, annotate: annotate)
    { chart_type: chart_type, title: title, value_label: value_label, **series }
  rescue RubyLLM::FileNotFoundError, ActiveStorage::FileNotFoundError
    { error: "Chart data file not found. Run the query again." }
  rescue JSON::ParserError
    { error: "The query result is not valid JSON." }
  rescue Ui::ChartSeries::Invalid => error
    { error: error.message }
  end

  private

  def source_result(name, index)
    turn_messages = @chat.messages.where("messages.id > ?", @turn_id)
    requests = turn_messages.where(role: "assistant").unscope(:order).select(:id)
    results = turn_messages.where(role: "tool").joins(:ruby_llm_parent_tool_call)
      .where(ruby_llm_tool_calls: { name: name, message_type: Message.polymorphic_name, message_id: requests })
    results = if index
      results.reorder(ruby_llm_tool_calls: { id: :asc }).offset(index - 1)
    else
      results.reorder(ruby_llm_tool_calls: { id: :desc })
    end
    results.first
  end
end
