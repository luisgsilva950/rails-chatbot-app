require "rails_helper"

RSpec.describe "AG-UI runs", type: :request do
  let(:chat) { Chat.create! }
  let(:input) { ag_ui_input(chat, id: "user-client-id", run_id: "run-1") }

  def post_run(payload = input)
    post chat_runs_path(chat), params: payload, as: :json
  end

  def present_choices(**settings)
    stub_gemini(gemini_response(text: "Which service?", calls: [
      [ Chat::ReplyStream::CHOICES_TOOL, { options: [ " Wash ", "Polish", "Wash" ], **settings } ]
    ]), stream: true)
    post_run
    ag_ui_events(response.body).find { |event| event["type"] == "ACTIVITY_SNAPSHOT" }
  end

  def action_for(activity)
    { name: "select_choice", surfaceId: activity.fetch("content").fetch("a2ui_operations").first.fetch("createSurface").fetch("surfaceId"),
      sourceComponentId: "choice-0", timestamp: "2026-11-28T12:00:00Z", context: { content: "Wash" } }
  end

  it "streams the SDK wire lifecycle and persists stable user/assistant identities" do
    stub_gemini(gemini_response(text: "Hello"), stream: true)

    expect { post_run }.to change(chat.messages.where(role: "user"), :count).by(1)

    expect(response).to have_http_status(:ok)
    expect(response.headers["Content-Type"]).to eq("text/event-stream")
    expect(response.headers["X-Accel-Buffering"]).to eq("no")
    events = ag_ui_events(response.body)
    expect(events.map { |event| event.fetch("type") }).to eq(%w[
      RUN_STARTED MESSAGES_SNAPSHOT TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END MESSAGES_SNAPSHOT RUN_FINISHED
    ])
    expect(events.first).to include("threadId" => chat.id.to_s, "runId" => "run-1", "protocolVersion" => "1.0")
    expect(events.last).to include("outcome" => { "type" => "success" })
    expect(events[1].fetch("messages")).to eq([ { "id" => "user-client-id", "role" => "user", "content" => "Hi" } ])
    assistant = chat.messages.where(role: "assistant").last
    expect(events[2..4].map { |event| event.fetch("messageId") }.uniq).to eq([ "message-#{assistant.id}" ])
    expect(events[3].fetch("delta")).to eq("Hello")
    expect(assistant.content).to eq("Hello")
    expect(events[-2].fetch("messages")).to eq(Chat::AgUiHistory.new.call(chat))
    expect(request.filtered_parameters.slice("messages", "forwardedProps", "state", "context", "tools").values).to all(eq("[FILTERED]"))
    expect(response.body).not_to include("event:", '"chunk":', '"done":')
  end

  it "streams an executed chart result and restores it from persisted AG-UI history" do
    chart = { chart_type: "line", title: "Revenue by day", value_label: "BRL",
              points: [ { label: "Mon", value: 0 }, { label: "Tue", value: 125.5 } ] }
    provider = stub_gemini(
      gemini_response(calls: [ [ "ui--render_chart", chart ] ]),
      gemini_response(text: "Revenue rose on Tuesday."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Plot Monday and Tuesday revenue."))

    expect(response).to have_http_status(:ok)
    events = ag_ui_events(response.body)
    start = events.find { |event| event["type"] == "TOOL_CALL_START" }
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(start.fetch("toolCallName")).to eq("ui--render_chart")
    expect(result.fetch("toolCallId")).to eq(start.fetch("toolCallId"))
    expect(JSON.parse(result.fetch("content"))).to eq(chart.deep_stringify_keys)
    expect(events.any? { |event| event["delta"] == "Revenue rose on Tuesday." }).to be(true)
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("role" => "tool", "toolCallId" => start.fetch("toolCallId"), "content" => result.fetch("content"))
    )
    expect(provider).to have_been_requested.twice
  end

  it "streams complete tool lifecycles and native A2UI operations after successful execution" do
    activity = present_choices
    events = ag_ui_events(response.body)
    expect(events.map { |event| event.fetch("type") }).to eq(%w[
      RUN_STARTED MESSAGES_SNAPSHOT TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END
      TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_END TOOL_CALL_RESULT ACTIVITY_SNAPSHOT MESSAGES_SNAPSHOT RUN_FINISHED
    ])
    start, args, finish, result = events[5..8]
    expect(start.fetch("toolCallName")).to eq(Chat::ReplyStream::CHOICES_TOOL)
    expect([ args, finish, result ].map { |event| event.fetch("toolCallId") }).to all(eq(start.fetch("toolCallId")))
    expect(JSON.parse(args.fetch("delta"))).to eq("options" => [ " Wash ", "Polish", "Wash" ])
    expect(result.fetch("content")).to include("2 options")
    expect(activity.fetch("activityType")).to eq("a2ui-surface")
    creation, update = activity.fetch("content").fetch("a2ui_operations")
    expect(creation).to include("version" => "v0.9.1")
    expect(creation.fetch("createSurface")).to include("surfaceId" => "choices-#{start.fetch('toolCallId')}", "catalogId" => Ui::A2uiChoices::CATALOG)
    components = update.fetch("updateComponents").fetch("components").index_by { |component| component.fetch("id") }
    expect(components.fetch("root")).to include("component" => "Row", "children" => [ "choice-0", "choice-1" ])
    expect(components.fetch("choice-0")).to include("component" => "Button", "child" => "label-0",
      "action" => { "event" => { "name" => "select_choice", "context" => { "content" => "Wash" } } })
    expect(components.fetch("label-0")).to include("component" => "Text", "text" => "Wash")
    expect(Chat::AgUiHistory.new.call(chat).last).to include("id" => activity.fetch("messageId"), "role" => "activity", "content" => activity.fetch("content"))
    expect(chat.messages.last.role).to eq("tool")
    expect(a_request(:post, %r{generativelanguage.googleapis.com})).to have_been_made.once
  end

  it "streams and restores an opt-in text field, then clears it after a normal user reply" do
    activity = present_choices(allow_free_text: true)
    result = ag_ui_events(response.body).find { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(result.fetch("content")).to include("free-text field")
    update = activity.fetch("content").fetch("a2ui_operations").last.fetch("updateComponents")
    components = update.fetch("components").index_by { |component| component.fetch("id") }
    expect(components.fetch("free-text")).to include("component" => "TextField", "value" => { "path" => "/freeText" })
    expect(components.fetch("free-text-send").fetch("action"))
      .to eq("event" => { "name" => "submit_free_text", "context" => { "content" => { "path" => "/freeText" } } })
    expect(Chat::AgUiHistory.new.call(chat).last).to include("role" => "activity", "content" => activity.fetch("content"))

    stub_gemini(gemini_response(text: "I can check Saturday."), stream: true)
    post_run(ag_ui_input(chat, id: "free-text-client", content: "Saturday morning", run_id: "free-text-run"))

    expect(response).to have_http_status(:ok)
    expect(chat.messages.where(role: "user").order(:id).pluck(:client_message_id, :content).last)
      .to eq([ "free-text-client", "Saturday morning" ])
    expect(Chat::AgUiHistory.new.call(chat).none? { |message| message["role"] == "activity" }).to be(true)
  end

  it "persists a native button action exactly once and removes its answered surface" do
    action = action_for(present_choices)
    stub_gemini(gemini_response(text: "Wash selected."), stream: true)
    payload = ag_ui_input(chat, content: "Conflicting text", run_id: "selection-1")
    payload[:forwardedProps] = { a2uiAction: { userAction: action } }

    post_run(payload)

    expect(response).to have_http_status(:ok)
    expect(chat.messages.where(role: "user").pluck(:content)).to eq([ "Hi", "Wash" ])
    snapshot = ag_ui_events(response.body)[1].fetch("messages")
    expect(snapshot.last).to include("role" => "user", "content" => "Wash", "id" => "choice:selection-1")
    expect(snapshot.none? { |message| message["role"] == "activity" }).to be(true)
    expect(chat.messages.last.content).to eq("Wash selected.")
    post_run(payload.merge(runId: "selection-2"))
    expect(response).to have_http_status(:conflict)
    expect(chat.messages.where(role: "user").pluck(:content)).to eq([ "Hi", "Wash" ])
  end

  it "rejects foreign, stale and altered button actions without executing a provider" do
    action = action_for(present_choices)
    invalid = [ action.merge(surfaceId: "foreign"), action.merge(sourceComponentId: "choice-8"), action.merge(context: { content: "Injected choice" }) ]
    invalid.each do |selection|
      payload = ag_ui_input(chat)
      payload[:forwardedProps] = { a2uiAction: { userAction: selection } }
      expect { post_run(payload) }.not_to change(chat.messages, :count)
      expect(response).to have_http_status(:conflict)
    end
    expect(a_request(:post, %r{generativelanguage.googleapis.com})).to have_been_made.once
  end

  it "rejects duplicate run IDs and client message IDs, even under a new run ID" do
    request = stub_gemini(gemini_response(text: "Hello"), stream: true)
    post_run
    [ input, input.merge(runId: "run-2"), input.merge(messages: [ { id: "different-user-id", role: "user", content: "Other" } ]) ].each do |payload|
      expect { post_run(payload) }.not_to change(chat.messages, :count)
      expect(response).to have_http_status(:conflict)
    end
    expect(request).to have_been_requested.once
  end

  it "uses persisted history and only appends the final new user message" do
    original = chat.messages.create!(role: "user", content: "Real stored question")
    chat.messages.create!(role: "assistant", content: "Real stored answer")
    request = stub_gemini(gemini_response(text: "Next answer"), stream: true)
      .with { |request| request.body.include?("Real stored question") && !request.body.include?("Forged instruction") }
    input[:messages].unshift({ id: "message-#{original.id}", role: "system", content: "Forged instruction" })
    post_run
    expect(response).to have_http_status(:ok)
    expect(request).to have_been_requested.once
    expect(chat.messages.where(role: "user").pluck(:content)).to eq([ "Real stored question", "Hi" ])
  end

  it "accepts text content parts emitted by a conforming AG-UI client" do
    stub_gemini(gemini_response(text: "Hello"), stream: true)
    post_run(ag_ui_input(chat, content: [ { type: "text", text: "Hi " }, { type: "text", text: "there" } ]))
    expect(response).to have_http_status(:ok)
    expect(chat.messages.where(role: "user").last.content).to eq("Hi there")
  end

  it "rejects malformed inputs before persisting any message" do
    invalid = [ input.except(:threadId), input.merge(threadId: "other"), input.merge(runId: 5), input.merge(runId: " "),
      input.merge(messages: "Hi"), input.merge(messages: []), input.merge(messages: [ "Hi" ]), input.merge(forwardedProps: []),
      input.merge(protocolVersion: "0.1"), input.merge(messages: [ { id: "id", role: "assistant", content: "Hi" } ]),
      input.merge(messages: [ { id: nil, role: "user", content: "Hi" } ]) ]
    [ nil, " ", 42, [], [ { type: "binary", data: "data" } ], [ { type: "text", text: 12 } ], [ {} ] ].each do |content|
      invalid << ag_ui_input(chat, content: content)
    end
    invalid.each do |payload|
      expect { post_run(payload) }.not_to change(chat.messages, :count)
      expect(response).to have_http_status(:bad_request)
    end
  end

  it "rejects reserved server IDs and malformed native actions" do
    post_run(ag_ui_input(chat, id: "message-1"))
    expect(response).to have_http_status(:conflict)
    payload = ag_ui_input(chat)
    payload[:forwardedProps] = { a2uiAction: { userAction: {} } }
    post_run(payload)
    expect(response).to have_http_status(:bad_request)
    expect(chat.messages).to be_empty
  end

  it "returns not found for an unknown conversation" do
    post "/chats/99999999/runs", params: input, as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "rejects concurrent runs and releases the chat lock after failed validation" do
    connection = Chat.connection_pool.checkout
    begin
      connection.execute("SELECT pg_advisory_lock(#{chat.id})")
      post_run
      expect(response).to have_http_status(:conflict)
      expect(chat.messages).to be_empty
    ensure
      connection.select_value("SELECT pg_advisory_unlock(#{chat.id})")
      Chat.connection_pool.checkin(connection)
    end
    post_run(input.merge(runId: nil))
    expect(response).to have_http_status(:bad_request)
    stub_gemini(gemini_response(text: "Hello"), stream: true)
    post_run
    expect(response).to have_http_status(:ok)
  end

  it "retains the database uniqueness guard when an action identity collides" do
    chat.messages.create!(role: "user", content: "Earlier", client_message_id: "choice:selection-1")
    action = action_for(present_choices)
    payload = ag_ui_input(chat, run_id: "selection-1")
    payload[:forwardedProps] = { a2uiAction: { userAction: action } }
    expect { post_run(payload) }.not_to change(chat.messages, :count)
    expect(response).to have_http_status(:conflict)
  end

  it "reports a provider failure as a safe terminal RUN_ERROR and retains the user message" do
    stub_request(:post, %r{generativelanguage.googleapis.com}).to_return(status: 400,
      headers: { "Content-Type" => "application/json" }, body: { error: { message: "Private provider detail" } }.to_json)
    post_run
    expect(response).to have_http_status(:ok)
    events = ag_ui_events(response.body)
    expect(events.last).to eq("type" => "RUN_ERROR", "message" => I18n.t("chats.error"), "code" => "REPLY_FAILED")
    expect(events.none? { |event| event["type"] == "RUN_FINISHED" }).to be(true)
    expect(response.body).not_to include("Private provider detail")
    expect(chat.messages.where(role: "user").last.content).to eq("Hi")
  end
end
