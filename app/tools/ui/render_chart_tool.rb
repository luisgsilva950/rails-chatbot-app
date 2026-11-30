class Ui::RenderChartTool < ApplicationTool
  publish_browser_result

  TYPES = %w[bar line].freeze

  description "Builds and renders a chart from the data_ref of an existing query result in this turn. Select fields and transformations; never pass raw data points."

  parameters do
    string :chart_type, enum: TYPES
    string :data_ref, description: "The data_ref returned by the query tool."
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

  def initialize(datasets:)
    @datasets = datasets
  end

  def execute(chart_type:, data_ref:, title:, value_label:, label_key:, rows_key: "rows", value_key: nil,
    aggregation: "none", order: "label_asc", fill_dates: nil, annotate: false)
    return { error: "Choose a bar or line chart." } unless TYPES.include?(chart_type)

    return { error: "Choose a chart title and unit." } if title.blank? || value_label.blank?

    data = @datasets[data_ref]
    return { error: "Chart data not found. Query it again in this turn." } unless data

    series = Ui::ChartSeries.new(data).call(label_key: label_key, value_key: value_key, rows_key: rows_key,
      aggregation: aggregation, order: order, fill_dates: fill_dates, annotate: annotate)
    { chart_type: chart_type, title: title, value_label: value_label, **series }
  rescue Ui::ChartSeries::Invalid => error
    { error: error.message }
  end
end
