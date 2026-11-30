class Ui::RenderChartTool < ApplicationTool
  publish_browser_result
  inline_limit false # AG-UI needs the full, replayable chart payload.

  SOURCE_COUNTS = { "bar" => 1, "line" => 1, "scatter" => 2 }.freeze
  SELECTION_KEYS = %i[rows_key label_key value_key aggregation fill_dates].freeze

  description "Builds a chart from completed queries in this turn. Bars and lines use one source. Scatter plots join two sources by label (X first, then Y). Pass selectors and transformations, not data."

  parameters do
    string :chart_type, enum: SOURCE_COUNTS.keys
    array :sources, min_items: 1, max_items: 2, description: "Completed queries. Scatter plots match their labels; the first source supplies X, and the second supplies Y." do
      object do
        string :source_tool, description: "Query tool name. Run it before this tool."
        integer :source_index, required: false, description: "1-based completed result in this turn. Defaults to the last."
        string :rows_key, required: false, description: "Top-level array in the query result. Defaults to rows."
        string :label_key, description: "Text column used to label, group, or match points across sources."
        string :value_key, required: false, description: "Numeric column to plot; omit for aggregation=count."
        string :aggregation, enum: Ui::ChartSeries::AGGREGATIONS, required: false, description: "Combine records with the same label. Default: none."
        object :fill_dates, required: false, description: "Fill missing calendar days with zero only if the source defines them as zero." do
          string :start_key, description: "Result field for the inclusive start date."
          string :end_key, description: "Result field for the inclusive end date."
        end
      end
    end
    string :title
    string :value_label, description: "Unit or label for Y values."
    string :x_value_label, required: false, description: "For a scatter plot, label for the X values, including their unit."
    string :order, enum: Ui::ChartSeries::ORDERS, required: false, description: "For bars or lines, sort by label or value. Default: label_asc."
    boolean :annotate, required: false, description: "Include average, maximum, peak, and the total of the plotted values."
  end

  def initialize(chat:, turn_id:, source_tools:)
    @chat = chat
    @turn_id = turn_id
    @source_tools = source_tools
  end

  def execute(chart_type:, sources:, title:, value_label:, x_value_label: nil, order: "label_asc", annotate: false)
    count = SOURCE_COUNTS[chart_type]
    return { error: "Choose a bar, line, or scatter chart." } unless count
    unless sources.is_a?(Array) && sources.size == count && sources.all?(Hash)
      return { error: "Use one source for a bar or line chart, or two for a scatter chart." }
    end
    return { error: "Choose a chart title and unit." } if title.blank? || value_label.blank?
    return { error: "Choose an X-axis label for the scatter chart." } if chart_type == "scatter" && x_value_label.blank?

    values = sources.map { |source| source_values(source.symbolize_keys) }
    chart = { chart_type: chart_type, title: title, value_label: value_label }
    if chart_type == "scatter"
      chart.merge(x_value_label: x_value_label, **Ui::ChartSeries.scatter(*values, annotate: annotate))
    else
      chart.merge(Ui::ChartSeries.cartesian(values.first, order: order, annotate: annotate))
    end
  rescue RubyLLM::FileNotFoundError, ActiveStorage::FileNotFoundError
    { error: "Chart data file not found. Run the query again." }
  rescue JSON::ParserError
    { error: "The query result is not valid JSON." }
  rescue Ui::ChartSeries::Invalid => error
    { error: error.message }
  end

  private

  def source_values(source)
    name = source[:source_tool]
    index = source[:source_index]
    raise Ui::ChartSeries::Invalid, "Choose a supported chart source tool." unless @source_tools.include?(name)
    if !index.nil? && (!index.is_a?(Integer) || index < 1)
      raise Ui::ChartSeries::Invalid, "Choose a positive source index or omit it for the last result."
    end

    result = source_result(name, index)
    raise Ui::ChartSeries::Invalid, "No matching query result in this turn. Run the query first." unless result

    path = result.spilled_path
    data = JSON.parse(path ? @chat.file_store.read(path) : result.content)
    Ui::ChartSeries.new(data.is_a?(Array) ? { "rows" => data } : data).values(**source.slice(*SELECTION_KEYS))
  end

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
