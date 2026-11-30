class Ui::RenderChartTool < ApplicationTool
  publish_browser_result
  inline_limit false # AG-UI needs the full, replayable chart payload.

  SOURCE_COUNTS = { "bar" => 1..1, "line" => 1..Ui::MultiLineChart::MAX_SERIES, "scatter" => 2..2 }.freeze
  SELECTION_KEYS = %i[rows_key label_key value_key aggregation fill_dates].freeze

  description "Charts completed queries in this turn. A line chart can compare named series on one axis. A scatter chart matches two sources by label (X first, then Y). Pass selectors, not the data."

  parameters do
    string :chart_type, enum: SOURCE_COUNTS.keys
    array :sources, min_items: 1, max_items: Ui::MultiLineChart::MAX_SERIES, description: "Queries to plot. Name each source for multiple lines; for scatter the first supplies X and the second supplies Y." do
      object do
        string :source_tool, description: "Query tool name. Run it before this tool."
        integer :source_index, required: false, description: "1-based completed result in this turn. Defaults to the last."
        string :series_label, required: false, description: "Distinct legend label; required when comparing multiple lines."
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
    string :value_label, description: "Unit or label for Y values. All lines in a multi-series chart must use the same unit."
    string :x_value_label, required: false, description: "For a scatter plot, label for the X values, including their unit."
    string :order, enum: Ui::ChartSeries::ORDERS, required: false, description: "Sort by label or value. Multiple lines support only label order. Default: label_asc."
    boolean :annotate, required: false, description: "Include average, maximum, peak, and total for a single series or scatter Y values. Omit for multiple lines."
  end

  def initialize(chat:, turn_id:, source_tools:)
    @chat = chat
    @turn_id = turn_id
    @source_tools = source_tools
  end

  def execute(chart_type:, sources:, title:, value_label:, x_value_label: nil, order: "label_asc", annotate: false)
    count = SOURCE_COUNTS[chart_type]
    return { error: "Choose a bar, line, or scatter chart." } unless count
    unless sources.is_a?(Array) && count.cover?(sources.size) && sources.all?(Hash)
      return { error: "Use one source for bars, up to six for lines, or two for scatter." }
    end
    return { error: "Choose a chart title and unit." } if title.blank? || value_label.blank?
    return { error: "Choose an X-axis label for the scatter chart." } if chart_type == "scatter" && x_value_label.blank?

    sources = sources.map(&:symbolize_keys)
    queries = {}
    values = sources.map { |source| source_values(source, queries) }
    chart = { chart_type: chart_type, title: title, value_label: value_label }
    if chart_type == "scatter"
      chart.merge(x_value_label: x_value_label, **Ui::ChartSeries.scatter(*values, annotate: annotate))
    elsif values.size > 1
      chart.merge(Ui::MultiLineChart.call(values, labels: sources.pluck(:series_label), order: order, annotate: annotate))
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

  def source_values(source, queries)
    name = source[:source_tool]
    index = source[:source_index]
    raise Ui::ChartSeries::Invalid, "Choose a supported chart source tool." unless @source_tools.include?(name)
    if !index.nil? && (!index.is_a?(Integer) || index < 1)
      raise Ui::ChartSeries::Invalid, "Choose a positive source index or omit it for the last result."
    end

    series = queries.fetch([ name, index ]) { queries[[ name, index ]] = read_source(name, index) }
    series.values(**source.slice(*SELECTION_KEYS))
  end

  def read_source(name, index)
    result = source_result(name, index)
    raise Ui::ChartSeries::Invalid, "No matching query result in this turn. Run the query first." unless result

    path = result.spilled_path
    data = JSON.parse(path ? @chat.file_store.read(path) : result.content)
    Ui::ChartSeries.new(data.is_a?(Array) ? { "rows" => data } : data)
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
