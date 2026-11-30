class Ui::RenderChartTool < ApplicationTool
  publish_browser_result
  inline_limit false # AG-UI needs the full, replayable chart payload.

  TYPES = %w[bar line].freeze

  description "Builds a chart from a JSON query result saved in this chat's FileStore. Pass the file path and a transform, not the point values."

  parameters do
    string :chart_type, enum: TYPES
    string :file_path, description: "The results/...json path RubyLLM reported for the existing query result."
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

  def initialize(file_store:)
    @file_store = file_store
  end

  def execute(chart_type:, file_path:, title:, value_label:, label_key:, rows_key: "rows", value_key: nil,
    aggregation: "none", order: "label_asc", fill_dates: nil, annotate: false)
    return { error: "Choose a bar or line chart." } unless TYPES.include?(chart_type)

    return { error: "Choose a chart title and unit." } if title.blank? || value_label.blank?

    unless %r{\Aresults/[a-zA-Z0-9_-]+\.json\z}.match?(file_path)
      return { error: "Choose a JSON query result from the chat's files." }
    end

    data = JSON.parse(@file_store.read(file_path))
    data = { "rows" => data } if data.is_a?(Array)

    series = Ui::ChartSeries.new(data).call(label_key: label_key, value_key: value_key, rows_key: rows_key,
      aggregation: aggregation, order: order, fill_dates: fill_dates, annotate: annotate)
    { chart_type: chart_type, title: title, value_label: value_label, **series }
  rescue RubyLLM::FileNotFoundError, ActiveStorage::FileNotFoundError
    { error: "Chart data file not found. Run the query again." }
  rescue JSON::ParserError
    { error: "The chart data file is not valid JSON." }
  rescue Ui::ChartSeries::Invalid => error
    { error: error.message }
  end
end
