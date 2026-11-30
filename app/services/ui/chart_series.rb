class Ui::ChartSeries
  AGGREGATIONS = %w[none sum mean count].freeze
  ORDERS = %w[label_asc label_desc value_asc value_desc].freeze
  MAX_POINTS = 365

  class Invalid < StandardError; end

  def initialize(data)
    @data = data
  end

  def values(label_key: nil, value_key: nil, rows_key: nil, aggregation: "none", fill_dates: false)
    raise Invalid, "Choose a supported aggregation and order." unless AGGREGATIONS.include?(aggregation)
    raise Invalid, "Choose a label field and a numeric value field." if label_key.blank? || (aggregation != "count" && value_key.blank?)

    rows = rows_key.nil? ? default_rows : field(@data, rows_key)
    raise Invalid, "Select an array of records from the query result." unless rows.is_a?(Array)

    values = project(rows, label_key, value_key, aggregation)
    fill_missing_dates(values) if fill_dates
    values
  end

  def self.cartesian(values, order:, annotate:)
    raise Invalid, "Choose a supported aggregation and order." unless ORDERS.include?(order)
    raise Invalid, "A chart needs 1 to #{MAX_POINTS} points." unless values.size.between?(1, MAX_POINTS)

    ordered = order.start_with?("value") ? values.sort_by { |label, value| [ value, label ] } : values.sort_by(&:first)
    ordered.reverse! if order.end_with?("desc")
    points = ordered.map { |label, value| { label: label, value: value } }
    result(points, annotate)
  end

  def self.scatter(x, y, annotate:)
    labels = x.each_key.select { |label| y.key?(label) }.sort!
    raise Invalid, "No matching labels between the two chart sources." if labels.empty?
    raise Invalid, "A chart needs 1 to #{MAX_POINTS} points." if labels.size > MAX_POINTS

    points = labels.map { |label| { label: label, x: x.fetch(label), value: y.fetch(label) } }
    result(points, annotate)
  end

  private

  def default_rows
    return unless @data.is_a?(Hash)

    @data.fetch("rows") do
      arrays = @data.values.grep(Array)
      arrays.first if arrays.one?
    end
  end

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

  def fill_missing_dates(values)
    raise Invalid, "The query was truncated; fetch the complete range before filling dates." if field(@data, "truncated")

    start_date = date(field(@data, "start_date"))
    end_date = date(field(@data, "end_date"))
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

  def self.result(points, annotate)
    annotate ? { points: points, **Ui::ChartStatistics.call(points) } : { points: points }
  end
  private_class_method :result
end
