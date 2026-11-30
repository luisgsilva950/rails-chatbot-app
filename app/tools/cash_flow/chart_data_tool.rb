class CashFlow::ChartDataTool < ApplicationTool
  MAX_DAYS = 24

  description "Prepares confirmed daily revenue in BRL for a chart. Returns a data_ref; pass it to ui--render_chart in the same turn."

  parameters do
    string :start_date, description: "First day (YYYY-MM-DD), inclusive."
    string :end_date, description: "Last day (YYYY-MM-DD), inclusive. Up to #{MAX_DAYS} calendar days total."
  end

  def initialize(datasets:)
    @datasets = datasets
  end

  def execute(start_date:, end_date:)
    first_day = Date.iso8601(start_date.to_s)
    last_day = Date.iso8601(end_date.to_s)
    day_count = (last_day - first_day).to_i + 1
    return { error: "Choose a range of 1 to #{MAX_DAYS} calendar days." } unless day_count.between?(1, MAX_DAYS)

    result = CashFlow::SalesDaysTool.new.execute(start_date: first_day.iso8601, end_date: last_day.iso8601, limit: day_count)
    totals = result.fetch(:days).to_h { |row| row.values_at(:date, :total_brl) }
    points = (first_day..last_day).map do |day|
      date = day.iso8601
      { label: date, value: totals.fetch(date, 0) }
    end
    { data_ref: @datasets.add(title: "Daily revenue", value_label: "BRL", points: points) }
  rescue Date::Error
    { error: "Invalid date. Use YYYY-MM-DD." }
  end
end
