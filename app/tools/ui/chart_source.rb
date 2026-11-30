# Opt in only query tools whose results are a hash or an array of records.
#
module Ui::ChartSource
  attr_writer :chart_results

  def call(...)
    result = super
    return result unless @chart_results

    dataset = result.is_a?(Array) ? { rows: result } : result
    return result if dataset.key?(:error) || dataset.key?("error")

    dataset.merge(data_ref: @chart_results.add(dataset))
  end
end
