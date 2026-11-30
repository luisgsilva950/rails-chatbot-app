class Weather::ChartDataTool < ApplicationTool
  METRICS = {
    "temperature" => { field: :temperature_c, title: "Daily temperature (mock data)", unit: "°C" },
    "precipitation" => { field: :precipitation_mm, title: "Daily precipitation (mock data)", unit: "mm" }
  }.freeze

  description "Prepares a chart of the available mock weather data. Returns a data_ref; pass it to ui--render_chart in the same turn."

  parameters do
    string :metric, enum: METRICS.keys
    string :start_date, description: "First day (YYYY-MM-DD), inclusive."
    string :end_date, description: "Last day (YYYY-MM-DD), inclusive."
  end

  def initialize(datasets:)
    @datasets = datasets
  end

  def execute(metric:, start_date:, end_date:)
    series = METRICS[metric]
    return { error: "Choose temperature or precipitation." } unless series

    result = Weather::ForecastTool.new.execute(start_date: start_date, end_date: end_date)
    return result if result.key?(:error)
    return { error: "No mock weather data for those dates." } if result.fetch(:days).empty?

    points = result.fetch(:days).reverse_each.map { |day| { label: day.fetch(:date), value: day.fetch(series.fetch(:field)) } }
    { data_ref: @datasets.add(title: series.fetch(:title), value_label: series.fetch(:unit), points: points) }
  end
end
