require "rails_helper"

RSpec.describe Weather::ChartDataTool do
  subject(:tool) { described_class.new(datasets: datasets) }

  let(:datasets) { Ui::ChartDatasets.new }
  let(:args) { { metric: "temperature", start_date: "2026-04-24", end_date: "2026-04-27" } }

  it "returns a ref for available weather dates without inventing missing observations" do
    expect(tool.parameters_schema.fetch("properties").fetch("metric").fetch("enum")).to include("temperature", "precipitation")
    result = tool.execute(**args)
    expect(datasets[result.fetch(:data_ref)]).to eq(title: "Daily temperature (mock data)", value_label: "°C", points: [
      { label: "2026-04-25", value: 17 }, { label: "2026-04-27", value: 26 }
    ])
  end

  it "does not publish a ref when the metric, dates, or data are unavailable" do
    expect(tool.execute(**args.merge(metric: "humidity"))).to eq(error: "Choose temperature or precipitation.")
    expect(tool.execute(**args.merge(start_date: "2026-02-30"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
    expect(tool.execute(**args.merge(start_date: "2026-04-26", end_date: "2026-04-26"))).to eq(error: "No mock weather data for those dates.")
  end
end
