require "rails_helper"

RSpec.describe Chat::AgUiHistory do
  let(:chat) { Chat.create! }

  def stored_choices(options:, completed: true)
    message = chat.messages.create!(role: "assistant", content: "Which service?")
    call = message.ruby_llm_tool_calls.create!(name: Chat::ReplyStream::CHOICES_TOOL,
      arguments: { options: options }, tool_call_id: SecureRandom.uuid)
    call.update!(result: chat.messages.create!(role: "tool", content: "Presented choices")) if completed
    call
  end

  it "omits system instructions, empty placeholders and unlinked tool messages" do
    user = chat.messages.create!(role: "user", content: "Hello")
    chat.messages.create!(role: "system", content: "Private instructions")
    chat.messages.create!(role: "assistant", content: "")
    chat.messages.create!(role: "tool", content: "Unlinked result")
    expect(described_class.new.call(chat)).to eq([ { "id" => "message-#{user.id}", "role" => "user", "content" => "Hello" } ])
  end

  it "restores pending legacy choices from saved arguments without running the tool" do
    call = stored_choices(options: [ " Wash ", "Polish", "Wash" ])
    result = described_class.new.call(chat).last
    expect(result).to include("role" => "tool", "toolCallId" => call.tool_call_id)
    expect(JSON.parse(result.fetch("content"))).to eq("options" => [ "Wash", "Polish" ], "allow_free_text" => false)
  end

  it "does not restore choices that have no persisted result" do
    stored_choices(options: [ "Wash", "Polish" ], completed: false)
    expect(described_class.new.call(chat).map { |message| message.fetch("role") }).to eq([ "assistant" ])
  end

  it "does not expose a picker or accept a button reply for invalid persisted options" do
    call = stored_choices(options: [ "Wash", " " ])
    expect(described_class.new.call(chat).last).to include("role" => "tool", "content" => "Presented choices")

    input = ag_ui_input(chat, content: "Wash")
    input[:forwardedProps] = { runConfig: { choiceToolCallId: call.tool_call_id } }
    expect { Chat::RunInput.new.call(chat, input.deep_stringify_keys) }.to raise_error(Chat::RunInput::Conflict)
    expect(chat.messages.where(role: "user")).to be_empty
  end

  it "rejects a non-object input without persisting anything" do
    expect { Chat::RunInput.new.call(chat, nil) }.to raise_error(ActionController::BadRequest)
    expect(chat.messages).to be_empty
  end
end
