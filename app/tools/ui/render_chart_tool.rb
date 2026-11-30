class Ui::RenderChartTool < ApplicationTool
  publish_browser_result

  TYPES = %w[bar line].freeze
  MAX_POINTS = 24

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
    series = METRICS[metric]
    return { error: "Choose revenue or payment_count." } unless series

    series = @datasets[data_ref]
    return { error: "Chart data not found. Prepare it again in this turn." } unless series
    return { error: "A chart needs 1 to #{MAX_POINTS} points." } unless series.fetch(:points).size.between?(1, MAX_POINTS)

    series.merge(chart_type: chart_type)
  end

  private

  def annotations(points, peak_label)
    values = points.pluck(:value)
    total = values.sum.round(2)
    maximum = values.max
    thresholds = [
      { label: "Daily average", value: total.fdiv(values.size).round(2) },
      { label: "Daily maximum", value: maximum }
    ]
    # On a tie, mark the first date and show how many days share the peak.
    markers = if maximum.positive?
      ties = values.count(maximum)
      label = ties > 1 ? "#{peak_label} (#{ties} tied)" : peak_label
      [ { label: label, point_index: values.index(maximum) } ]
    else
      []
    end
    { total: total, thresholds: thresholds, markers: markers }
  end
end
