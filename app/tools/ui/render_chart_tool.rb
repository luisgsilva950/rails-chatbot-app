class Ui::RenderChartTool < RubyLLM::Tool
  TYPES = %w[bar line].freeze
  MAX_POINTS = 24

  description "Renders a chart inline in the chat. Use bar for category comparisons or line for ordered trends. Pass only values supplied by the user or a data tool."

  parameters do
    string :chart_type, enum: TYPES
    string :title, description: "Short title describing what is plotted."
    string :value_label, description: "Unit or measure, such as BRL or Appointments."
    array :points, min_items: 1, max_items: MAX_POINTS,
          description: "Data points in display order; use chronological order for time series." do
      object do
        string :label, description: "Category, date, or time label."
        number :value, description: "Numeric value in the stated unit."
      end
    end
  end

  def execute(chart_type:, title:, value_label:, points:)
    unless TYPES.include?(chart_type) && text?(title) && text?(value_label)
      return { error: "Provide a bar or line chart with a title and a unit or measure." }
    end
    unless points.is_a?(Array) && points.size.between?(1, MAX_POINTS)
      return { error: "Provide between 1 and #{MAX_POINTS} chart points." }
    end

    data = points.map { |point| chart_point(point) }
    return { error: "Each chart point needs a label and a finite numeric value." } if data.any?(&:nil?)

    { chart_type: chart_type, title: title.strip, value_label: value_label.strip, points: data }
  end

  private

  def text?(value) = value.is_a?(String) && value.present?

  def chart_point(point)
    return unless point.is_a?(Hash)

    label, value = point.symbolize_keys.values_at(:label, :value)
    return unless text?(label) && (value.is_a?(Integer) || value.is_a?(Float)) && value.to_f.finite?

    { label: label.strip, value: value }
  end
end
