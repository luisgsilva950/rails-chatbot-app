require "rails_helper"

RSpec.describe Ui::RenderChartTool do
  subject(:tool) { described_class.new }

  let(:args) do
    { chart_type: "bar", title: " Revenue ", value_label: " BRL ",
      points: [ { "label" => " Mon ", "value" => 0 }, { label: "Tue", value: -12.5 } ] }
  end

  it "returns clean chart points without dropping or reordering zero and negative values" do
    expect(tool.execute(**args)).to eq(chart_type: "bar", title: "Revenue", value_label: "BRL",
      points: [ { label: "Mon", value: 0 }, { label: "Tue", value: -12.5 } ])
  end

  it "rejects an unsupported type, blank title, or missing measure" do
    [ { chart_type: "pie" }, { title: " " }, { value_label: nil } ].each do |invalid|
      expect(tool.execute(**args.merge(invalid))).to include(:error)
    end
  end

  it "rejects a missing, empty, or oversized series" do
    [ nil, [], Array.new(25, args.fetch(:points).first) ].each do |points|
      expect(tool.execute(**args.merge(points: points))).to include(:error)
    end
  end

  it "rejects malformed points instead of silently dropping them" do
    [ nil, { label: "", value: 1 }, { label: "Mon", value: "3" }, { label: "Mon", value: Float::INFINITY } ].each do |point|
      expect(tool.execute(**args.merge(points: [ args.fetch(:points).first, point ]))).to include(:error)
    end
  end
end
