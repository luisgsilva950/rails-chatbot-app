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

  it "does not restore choices that have no persisted result" do
    stored_choices(options: [ "Wash", "Polish" ], completed: false)
    expect(described_class.new.call(chat).none? { |message| message["role"] == "activity" }).to be(true)
  end

  it "does not restore choices with invalid persisted options" do
    stored_choices(options: [ "Wash", " " ])
    expect(described_class.new.call(chat).none? { |message| message["role"] == "activity" }).to be(true)
  end

  it "rejects a non-object input without persisting anything" do
    expect { Chat::RunInput.new.call(chat, nil) }.to raise_error(ActionController::BadRequest)
    expect(chat.messages).to be_empty
  end
end
