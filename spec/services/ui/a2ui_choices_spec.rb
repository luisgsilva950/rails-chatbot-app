require "rails_helper"

RSpec.describe Ui::A2uiChoices do
  let(:action) do
    { "name" => "select_choice", "surfaceId" => "surface-1", "sourceComponentId" => "choice-0",
      "timestamp" => "2026-11-28T12:00:00Z", "context" => { "content" => "Wash" } }
  end

  it "rejects unsupported actions, missing fields and invalid selection data" do
    invalid = [ nil, [], "not-json", {}, action.merge("name" => "delete_booking"), action.except("context"), action.merge("timestamp" => "yesterday") ]
    %w[surfaceId sourceComponentId timestamp].each do |key|
      [ nil, "" ].each { |value| invalid << action.merge(key => value) }
    end
    [ 42, " " ].each { |content| invalid << action.merge("context" => { "content" => content }) }
    invalid.each { |payload| expect { described_class.content(payload) }.to raise_error(ActionController::BadRequest) }
  end
end
