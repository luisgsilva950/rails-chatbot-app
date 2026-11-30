require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new }

  let(:args) { { chart_type: "line", start_date: "2026-05-01", end_date: "2026-05-03" } }

  it "exposes a chart type and date range, not model-supplied plot data" do
    expect(tool.parameters_schema.fetch("properties").keys).to contain_exactly("chart_type", "start_date", "end_date")
  end

  it "plots confirmed payments in calendar order and fills days without payments with zero" do
    create(:payment, paid_at: Time.zone.local(2026, 5, 3, 18), amount_cents: 8_075)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 9), amount_cents: 4_500)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 16), amount_cents: 5_550)
    create(:payment, paid_at: Time.zone.local(2026, 5, 2, 10), amount_cents: 9_999, status: "pending")
    create(:payment, paid_at: Time.zone.local(2026, 5, 4), amount_cents: 9_999)

    expect(tool.execute(**args)).to eq(chart_type: "line", title: "Daily revenue", value_label: "BRL", points: [
      { label: "2026-05-01", value: 100.5 }, { label: "2026-05-02", value: 0 }, { label: "2026-05-03", value: 80.75 }
    ])
  end

  it "plots a one-day bar chart with zero when no payments were confirmed" do
    expect(tool.execute(**args.merge(chart_type: "bar", end_date: args.fetch(:start_date)))).to include(
      chart_type: "bar", points: [ { label: "2026-05-01", value: 0 } ]
    )
  end

  it "rejects invalid types and dates instead of inventing data" do
    expect(tool.execute(**args.merge(chart_type: "pie"))).to eq(error: "Choose a bar or line chart.")
    expect(tool.execute(**args.merge(start_date: "2026-02-30"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
  end

  it "rejects reversed and oversized ranges instead of silently truncating the data" do
    %w[2026-04-30 2026-05-25].each do |end_date|
      expect(tool.execute(**args.merge(end_date: end_date))).to eq(error: "Choose a range of 1 to 24 calendar days.")
    end
  end
end
