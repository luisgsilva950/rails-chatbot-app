class Ui::RenderChartTool < ApplicationTool
  publish_browser_result

  TYPES = %w[bar line].freeze
  MAX_POINTS = 365

  description "Renders a chart from a data_ref returned by a chart data tool in the current user turn. Does not query a data source or accept point values."

  parameters do
    string :chart_type, enum: TYPES
    string :data_ref, description: "The data_ref returned by the chart data tool."
  end

  def initialize(datasets:)
    @datasets = datasets
  end

  def execute(chart_type:, data_ref:)
    return { error: "Choose a bar or line chart." } unless TYPES.include?(chart_type)

    series = @datasets[data_ref]
    return { error: "Chart data not found. Prepare it again in this turn." } unless series
    return { error: "A chart needs 1 to #{MAX_POINTS} points." } unless series.fetch(:points).size.between?(1, MAX_POINTS)

    series.merge(chart_type: chart_type)
  end
end
