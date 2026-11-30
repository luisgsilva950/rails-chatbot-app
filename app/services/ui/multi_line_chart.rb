require "set"

class Ui::MultiLineChart
  MAX_SERIES = 6
  LABEL_ORDERS = %w[label_asc label_desc].freeze

  def self.call(values, labels:, order:, annotate:)
    raise Ui::ChartSeries::Invalid, "One chart statistic would combine separate series. Omit annotations for multiple lines." if annotate
    raise Ui::ChartSeries::Invalid, "Sort a multi-series chart by label." unless LABEL_ORDERS.include?(order)

    names = labels.map { |label| label.to_s.strip }
    unless names.none?(&:empty?) && names.uniq.size == names.size
      raise Ui::ChartSeries::Invalid, "Give each line a distinct series label."
    end

    keys = values.each_with_object(Set.new) { |series, union| union.merge(series.each_key) }.sort
    limit = Ui::ChartSeries::MAX_POINTS
    raise Ui::ChartSeries::Invalid, "A chart needs 1 to #{limit} points." unless keys.size.between?(1, limit)

    keys.reverse! if order == "label_desc"
    { chart_type: "multi_line", series: names, points: keys.map { |label| { label: label, values: values.map { |series| series[label] } } } }
  end
end
