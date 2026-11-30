require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new(datasets: datasets) }

  let(:datasets) { Ui::ChartDatasets.new }
  let(:series) { { title: "Bookings", value_label: "appointments", points: [ { label: "Monday", value: 3 } ] } }

  it "exposes only a type and a data reference" do
    expect(tool.parameters_schema.fetch("properties").keys).to contain_exactly("chart_type", "data_ref")
  end

  it "renders the registered series without knowing its data source" do
    ref = datasets.add(**series)
    expect(tool.execute(chart_type: "bar", data_ref: ref)).to eq(series.merge(chart_type: "bar"))
  end

  it "rejects references from another turn and unsupported chart types" do
    ref = Ui::ChartDatasets.new.add(**series)
    expect(tool.execute(chart_type: "line", data_ref: ref)).to eq(error: "Chart data not found. Prepare it again in this turn.")
    expect(tool.execute(chart_type: "pie", data_ref: ref)).to eq(error: "Choose a bar or line chart.")
  end

  it "rejects empty and oversized series instead of drawing incomplete data" do
    [ [], Array.new(described_class::MAX_POINTS + 1, series.fetch(:points).first) ].each do |points|
      ref = datasets.add(**series.merge(points: points))
      expect(tool.execute(chart_type: "line", data_ref: ref)).to eq(error: "A chart needs 1 to #{described_class::MAX_POINTS} points.")
    end
  end
end
