require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new }

  let(:args) { { chart_type: "line", start_date: "2026-05-01", end_date: "2026-05-03" } }

  it "exposes a chart type and date range, not model-supplied plot data" do
    expect(tool.parameters_schema.fetch("properties").keys).to contain_exactly("chart_type", "start_date", "end_date", "metric")
  end

  it "plots confirmed revenue and annotates the peak and average, including zero days" do
    create(:payment, paid_at: Time.zone.local(2026, 5, 3, 18), amount_cents: 8_075)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 9), amount_cents: 4_500)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 16), amount_cents: 5_550)
    create(:payment, paid_at: Time.zone.local(2026, 5, 2, 10), amount_cents: 9_999, status: "pending")
    create(:payment, paid_at: Time.zone.local(2026, 5, 4), amount_cents: 9_999)

    expect(tool.execute(**args)).to eq(chart_type: "line", title: "Daily revenue", value_label: "BRL", points: [
      { label: "2026-05-01", value: 100.5 }, { label: "2026-05-02", value: 0 }, { label: "2026-05-03", value: 80.75 }
    ], total: 181.25, thresholds: [
      { label: "Daily average", value: 60.42 }, { label: "Daily maximum", value: 100.5 }
    ], markers: [ { label: "Highest revenue day", point_index: 0 } ])
  end

  it "plots a one-day bar chart with zero when no payments were confirmed" do
    expect(tool.execute(**args.merge(chart_type: "bar", end_date: args.fetch(:start_date)))).to include(
      chart_type: "bar", points: [ { label: "2026-05-01", value: 0 } ], markers: [],
      thresholds: [ { label: "Daily average", value: 0 }, { label: "Daily maximum", value: 0 } ]
    )
  end

  it "counts confirmed payments instead of revenue over a month and reports tied peaks" do
    [ 1, 1, 3, 3, 4 ].each_with_index do |day, index|
      create(:payment, paid_at: Time.zone.local(2026, 5, day, 12), amount_cents: (index + 1) * 1_000)
    end
    chart = tool.execute(**args.merge(metric: "payment_count", end_date: "2026-05-31"))

    expect(chart).to include(title: "Daily confirmed payments", value_label: "payments", total: 5,
      thresholds: [ { label: "Daily average", value: 0.16 }, { label: "Daily maximum", value: 2 } ],
      markers: [ { label: "Most payments in a day (2 tied)", point_index: 0 } ])
    expect(chart.fetch(:points).first(4).pluck(:value)).to eq([ 2, 0, 2, 1 ])
    expect(chart.fetch(:points).last).to eq(label: "2026-05-31", value: 0)
  end

  it "rejects invalid types and dates instead of inventing data" do
    expect(tool.execute(**args.merge(chart_type: "pie"))).to eq(error: "Choose a bar or line chart.")
    expect(tool.execute(**args.merge(metric: "profit"))).to eq(error: "Choose revenue or payment_count.")
    expect(tool.execute(**args.merge(start_date: "2026-02-30"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
  end

  it "rejects reversed and oversized ranges instead of silently truncating the data" do
    %w[2026-04-30 2027-05-01].each do |end_date|
      expect(tool.execute(**args.merge(end_date: end_date))).to eq(error: "Choose a range of 1 to 365 calendar days.")
    end
  end
end
