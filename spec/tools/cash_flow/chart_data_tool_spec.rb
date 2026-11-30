require "rails_helper"

RSpec.describe CashFlow::ChartDataTool do
  subject(:tool) { described_class.new(datasets: datasets) }

  let(:datasets) { Ui::ChartDatasets.new }
  let(:args) { { start_date: "2026-05-01", end_date: "2026-05-03" } }

  it "exposes dates, not model-supplied values" do
    expect(tool.parameters_schema.fetch("properties").keys).to contain_exactly("start_date", "end_date")
  end

  it "prepares confirmed payments in calendar order and includes days with zero receipts" do
    create(:payment, paid_at: Time.zone.local(2026, 5, 3, 18), amount_cents: 8_075)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 9), amount_cents: 4_500)
    create(:payment, paid_at: Time.zone.local(2026, 5, 1, 16), amount_cents: 5_550)
    create(:payment, paid_at: Time.zone.local(2026, 5, 2, 10), amount_cents: 9_999, status: "pending")
    create(:payment, paid_at: Time.zone.local(2026, 5, 4, 18), amount_cents: 9_999)

    result = tool.execute(**args)
    expect(datasets[result.fetch(:data_ref)]).to eq(title: "Daily revenue", value_label: "BRL", points: [
      { label: "2026-05-01", value: 100.5 }, { label: "2026-05-02", value: 0 }, { label: "2026-05-03", value: 80.75 }
    ])
  end

  it "rejects invalid, reversed, and oversized ranges instead of inventing or dropping data" do
    expect(tool.execute(**args.merge(start_date: "2026-02-30"))).to eq(error: "Invalid date. Use YYYY-MM-DD.")
    %w[2026-04-30 2026-05-25].each do |end_date|
      expect(tool.execute(**args.merge(end_date: end_date))).to eq(error: "Choose a range of 1 to 24 calendar days.")
    end
  end
end
