class Ui::ChartSeries
  AGGREGATIONS = %w[none sum mean count].freeze
  ORDERS = %w[label_asc label_desc value_asc value_desc].freeze
  MAX_POINTS = 365

  class Invalid < StandardError; end

  def initialize(data)
    @data = data
  end

  def call(label_key:, value_key: nil, rows_key: "rows", aggregation: "none", order: "label_asc", fill_dates: nil, annotate: false)
    raise Invalid, "Choose a supported aggregation and order." unless AGGREGATIONS.include?(aggregation) && ORDERS.include?(order)
    raise Invalid, "Choose a label field and a numeric value field." if label_key.blank? || (aggregation != "count" && value_key.blank?)

    rows = field(@data, rows_key)
    raise Invalid, "Select an array of records from the query result." unless rows.is_a?(Array)

    values = project(rows, label_key, value_key, aggregation)
    fill_missing_dates(values, fill_dates) if fill_dates
    raise Invalid, "A chart needs 1 to #{MAX_POINTS} points." unless values.size.between?(1, MAX_POINTS)

    ordered = order.start_with?("value") ? values.sort_by { |label, value| [ value, label ] } : values.sort_by(&:first)
    ordered.reverse! if order.end_with?("desc")
    points = ordered.map { |label, value| { label: label, value: value } }
    annotate ? { points: points, **statistics(ordered) } : { points: points }
  end

  private

  def field(record, key)
    return unless record.is_a?(Hash)

    record.fetch(key) { record[key.to_s.to_sym] }
  end

  def project(rows, label_key, value_key, aggregation)
    values = {}
    counts = Hash.new(0) if aggregation == "mean"
    rows.each do |row|
      label = field(row, label_key)
      raise Invalid, "Each record needs a non-empty text label." unless label.is_a?(String) && label.present?

      value = aggregation == "count" ? 1 : field(row, value_key)
      raise Invalid, "Each record needs a finite numeric value." unless value.is_a?(Integer) || (value.is_a?(Float) && value.finite?)
      raise Invalid, "Duplicate labels require an aggregation." if aggregation == "none" && values.key?(label)

      values[label] = values.fetch(label, 0) + value
      counts[label] += 1 if counts
    end
    if counts
      values.each { |label, value| values[label] = value.fdiv(counts.fetch(label)).round(2) }
    end
    values
  end

  def fill_missing_dates(values, options)
    raise Invalid, "The query was truncated; fetch the complete range before filling dates." if field(@data, "truncated")

    start_date = date(field(@data, field(options, "start_key")))
    end_date = date(field(@data, field(options, "end_key")))
    range = start_date..end_date
    unless (end_date - start_date + 1).between?(1, MAX_POINTS) && values.keys.all? { |label| range.cover?(date(label)) }
      raise Invalid, "Choose a range of 1 to #{MAX_POINTS} days covering all chart labels."
    end

    range.each { |day| values[day.iso8601] ||= 0 }
  end

  def date(value)
    parsed = Date.iso8601(value.to_s)
    return parsed if parsed.iso8601 == value

    raise Date::Error
  rescue Date::Error
    raise Invalid, "Zero filling requires YYYY-MM-DD labels and date fields."
  end

  def statistics(ordered)
    total = ordered.sum(&:last)
    _, maximum = ordered.max_by(&:last)
    markers = []
    unless ordered.all? { |_, value| value.zero? }
      peaks = ordered.each_index.select { |index| ordered[index].last == maximum }
      first = peaks.min_by { |index| ordered[index].first }
      label = peaks.size > 1 ? "Peak (#{peaks.size} tied)" : "Peak"
      markers << { label: label, point_index: first }
    end
    {
      total: total.round(2),
      thresholds: [ { label: "Average", value: total.fdiv(ordered.size).round(2) }, { label: "Maximum", value: maximum } ],
      markers: markers
    }
  end
end
