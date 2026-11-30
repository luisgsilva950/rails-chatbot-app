class Ui::ChartStatistics
  def self.call(points)
    total = points.sum { |point| point.fetch(:value) }
    maximum = points.max_by { |point| point.fetch(:value) }.fetch(:value)
    {
      total: total.round(2),
      thresholds: [ { label: "Average", value: total.fdiv(points.size).round(2) }, { label: "Maximum", value: maximum } ],
      markers: peak_markers(points, maximum)
    }
  end

  def self.peak_markers(points, maximum)
    return [] if points.all? { |point| point.fetch(:value).zero? }

    peaks = points.each_index.select { |index| points[index].fetch(:value) == maximum }
    first = peaks.min_by { |index| points[index].fetch(:label) }
    label = peaks.size > 1 ? "Peak (#{peaks.size} tied)" : "Peak"
    [ { label: label, point_index: first } ]
  end
  private_class_method :peak_markers
end
