class Ui::RenderChartTool < ApplicationTool
  publish_browser_result

  TYPES = %w[bar line].freeze
  METRICS = {
    "revenue" => { field: :total_brl, title: "Daily revenue", unit: "BRL", peak: "Highest revenue day" },
    "payment_count" => { field: :count, title: "Daily confirmed payments", unit: "payments", peak: "Most payments in a day" }
  }.freeze
  MAX_DAYS = 365

  description "Charts daily revenue in BRL or the number of confirmed payments for a date range, with average, maximum and peak-day annotations."

  parameters do
    string :chart_type, enum: TYPES
    string :start_date, description: "First day (YYYY-MM-DD), inclusive."
    string :end_date, description: "Last day (YYYY-MM-DD), inclusive. Up to #{MAX_DAYS} calendar days total."
    string :metric, enum: METRICS.keys, required: false, description: "Revenue in BRL (default), or payment_count for the number of confirmed payments, not items sold."
  end

  def execute(chart_type:, start_date:, end_date:, metric: "revenue")
    return { error: "Choose a bar or line chart." } unless TYPES.include?(chart_type)
    series = METRICS[metric]
    return { error: "Choose revenue or payment_count." } unless series

    first_day = Date.iso8601(start_date.to_s)
    last_day = Date.iso8601(end_date.to_s)
    day_count = (last_day - first_day).to_i + 1
    return { error: "Choose a range of 1 to #{MAX_DAYS} calendar days." } unless day_count.between?(1, MAX_DAYS)

    result = CashFlow::SalesDaysTool.new.execute(start_date: first_day.iso8601, end_date: last_day.iso8601, limit: day_count)
    totals = result.fetch(:days).to_h { |row| row.values_at(:date, series.fetch(:field)) }
    points = (first_day..last_day).map do |day|
      date = day.iso8601
      { label: date, value: totals.fetch(date, 0) }
    end
    {
      chart_type: chart_type, title: series.fetch(:title), value_label: series.fetch(:unit), points: points,
      **annotations(points, series.fetch(:peak))
    }
  rescue Date::Error
    { error: "Invalid date. Use YYYY-MM-DD." }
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
