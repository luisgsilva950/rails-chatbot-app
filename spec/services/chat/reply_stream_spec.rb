require "rails_helper"

RSpec.describe Chat::ReplyStream do
  let(:chat) { Chat.create! }
  let(:io) { StringIO.new }

  before { chat.messages.create!(role: "user", content: "Hi") }

  it "finishes an empty provider reply without inventing a text message" do
    stub_gemini(gemini_response, stream: true)
    described_class.new.call(chat, io)
    expect(ag_ui_events(io.string).map { |event| event.fetch("type") }).to eq(%w[RUN_STARTED MESSAGES_SNAPSHOT MESSAGES_SNAPSHOT RUN_FINISHED])
    expect(io).to be_closed
  end

  it "continues ordinary tools until the provider answers and skips invalid choices" do
    stub_gemini(
      gemini_response(calls: [ [ CashFlow::DailyRevenueTool.new.name, {} ] ]),
      gemini_response(calls: [ [ described_class::CHOICES_TOOL, { options: [ "Wash", " " ] } ] ]),
      gemini_response(text: "No revenue today."), stream: true
    )
    described_class.new.call(chat, io)
    events = ag_ui_events(io.string)
    results = events.select { |event| event["type"] == "TOOL_CALL_RESULT" }.map { |event| JSON.parse(event.fetch("content")) }
    expect(results.first).to eq("status" => "completed")
    expect(results.last).to include("error" => a_string_including("2 distinct"))
    expect(results.none? { |result| result.key?("options") }).to be(true)
    expect(events.find { |event| event["type"] == "TEXT_MESSAGE_CONTENT" }.fetch("delta")).to eq("No revenue today.")
    expect(chat.messages.last.content).to eq("No revenue today.")
  end

  it "keeps one message identity across multiple provider chunks" do
    body = [ "Hello ", "there" ].map { |text| "data: #{gemini_response(text: text).to_json}\n\n" }.join
    stub_request(:post, %r{generativelanguage.googleapis.com}).to_return(
      status: 200, headers: { "Content-Type" => "text/event-stream" }, body: body
    )
    described_class.new.call(chat, io)
    messages = ag_ui_events(io.string).select { |event| event["type"].start_with?("TEXT_MESSAGE_") }
    expect(messages.map { |event| event["type"] }).to eq(%w[TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END])
    expect(messages.map { |event| event["messageId"] }.uniq).to eq([ "message-#{chat.messages.last.id}" ])
    expect(messages.filter_map { |event| event["delta"] }.join).to eq("Hello there")
    expect(chat.messages.last.content).to eq("Hello there")
  end

  it "stops and closes the stream when the browser disconnects" do
    sink = Class.new(StringIO) do
      def write(value)
        raise IOError, "disconnected" if value.include?("TEXT_MESSAGE_CONTENT")
        super
      end
    end.new
    stub_gemini(gemini_response(text: "Hello"), stream: true)
    expect { described_class.new.call(chat, sink) }.not_to raise_error
    expect(sink).to be_closed
    expect(sink.string).not_to include("RUN_FINISHED", "RUN_ERROR")
  end
end
