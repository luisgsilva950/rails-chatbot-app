require "rails_helper"

RSpec.describe CashFlow::ChartDataTool do
  subject(:tool) { described_class.new(datasets: datasets) }

  let(:datasets) { Ui::ChartDatasets.new }
  let(:args) { { start_date: "2026-05-01", end_date: "2026-05-03" } }

  it "exposes dates, not model-supplied values" do
    expect(tool.parameters_schema.fetch("properties").keys).to contain_exactly("start_date", "end_date", "metric")
  end

  it "prepares confirmed payments in calendar order and includes days with zero receipts" do
    create(:payment, paid_at: Time.zone.local(2026, 5, 3, 18), amount_cents: 8_075)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 9), amount_cents: 4_500)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 16), amount_cents: 5_550)
    create(:payment, paid_at: Time.zone.local(2026, 5, 2, 10), amount_cents: 9_999, status: "pending")
    create(:payment, paid_at: Time.zone.local(2026, 5, 4, 18), amount_cents: 9_999)

    result = tool.execute(**args)
    expect(result).to include(total: 181.25, value_label: "BRL")
    expect(datasets[result.fetch(:data_ref)]).to eq(title: "Daily revenue", value_label: "BRL", points: [
      { label: "2026-05-01", value: 100.5 }, { label: "2026-05-02", value: 0 }, { label: "2026-05-03", value: 80.75 }
    ], total: 181.25, thresholds: [
      { label: "Daily average", value: 60.42 }, { label: "Daily maximum", value: 100.5 }
    ], markers: [ { label: "Highest revenue day", point_index: 0 } ])
  end

  it "prepares a zero-only series without inventing a peak" do
    result = tool.execute(**args.merge(end_date: args.fetch(:start_date)))
    expect(datasets[result.fetch(:data_ref)]).to include(total: 0, markers: [],
      points: [ { label: "2026-05-01", value: 0 } ],
      thresholds: [ { label: "Daily average", value: 0 }, { label: "Daily maximum", value: 0 } ])
  end

  it "counts confirmed payments instead of revenue over a month and reports tied peaks" do
    [ 1, 1, 3, 3, 4 ].each_with_index do |day, index|
      create(:payment, paid_at: Time.zone.local(2026, 5, day, 12), amount_cents: (index + 1) * 1_000)
    end
    result = tool.execute(**args.merge(metric: "payment_count", end_date: "2026-05-31"))
    series = datasets[result.fetch(:data_ref)]

    expect(series).to include(title: "Daily confirmed payments", value_label: "payments", total: 5,
      thresholds: [ { label: "Daily average", value: 0.16 }, { label: "Daily maximum", value: 2 } ],
      markers: [ { label: "Most payments in a day (2 tied)", point_index: 0 } ])
    expect(series.fetch(:points).first(4).pluck(:value)).to eq([ 2, 0, 2, 1 ])
    expect(series.fetch(:points).last).to eq(label: "2026-05-31", value: 0)
  end

  it "rejects invalid, reversed, and oversized ranges instead of inventing or dropping data" do
    expect(tool.execute(**args.merge(metric: "profit"))).to eq(error: "Choose revenue or payment_count.")
    expect(tool.execute(**args.merge(start_date: "2026-02-30"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
    %w[2026-04-30 2027-05-01].each do |end_date|
      expect(tool.execute(**args.merge(end_date: end_date))).to eq(error: "Choose a range of 1 to 365 calendar days.")
    end
  end
end
