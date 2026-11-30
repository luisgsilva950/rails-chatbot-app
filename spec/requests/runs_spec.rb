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
    ag_ui_events(response.body).find { |event| event["type"] == "TOOL_CALL_RESULT" }
  end

  def choice_input(call_id, **attributes)
    ag_ui_input(chat, **attributes).merge(forwardedProps: { runConfig: { choiceToolCallId: call_id } })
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

  it "stores the full result in the database and gives only the model a preview" do
    catalog_name = "Backend-only catalog data #{'x' * 12_000} stored but not inline: revisão"
    create(:service_type, name: catalog_name)
    stub_gemini(gemini_response(calls: [ [ Scheduling::ListServiceTypesTool.new.name, {} ] ]), stream: true)
    model_followup = stub_gemini(gemini_response(text: "I found the service catalog."), stream: true)
      .with do |request|
        request.body.include?("Backend-only catalog data") && request.body.include?("results/scheduling--list_service_types-") &&
          !request.body.include?("stored but not inline")
      end

    expect { post_run }.not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Backend-only catalog data")
    events = ag_ui_events(response.body)
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(JSON.parse(result.fetch("content"))).to eq("status" => "completed")
    snapshot = events.find { |event| event["type"] == "MESSAGES_SNAPSHOT" && event.fetch("messages").any? { |msg| msg["role"] == "tool" } }
    expect(snapshot.fetch("messages")).to include(
      a_hash_including("id" => result.fetch("messageId"), "toolCallId" => result.fetch("toolCallId"), "content" => result.fetch("content"))
    )
    saved = chat.messages.find_by!(role: "tool")
    file = chat.ruby_llm_chat_files.find_by!(path: saved.spilled_path)
    expect(JSON.parse(file.text).first.fetch("name")).to eq(catalog_name)
    expect(file.file).not_to be_attached
    expect(model_followup).to have_been_requested.once

    get chat_path(chat)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Backend-only catalog data")
    config = JSON.parse(Nokogiri::HTML(response.body).at_css("#chat-config").text)
    expect(config.fetch("messages")).to include(a_hash_including("role" => "tool", "content" => result.fetch("content")))
  end

  it "streams a chart built from confirmed payments and reloads the saved series" do
    payment = create(:payment, paid_at: Time.zone.local(2026, 5, 5, 12), amount_cents: 12_550)
    args = { start_date: "2026-05-04", end_date: "2026-05-05", limit: 365 }
    chart_args = { chart_type: "line", title: "Daily revenue", value_label: "BRL", annotate: true,
      sources: [ { source_tool: "cash_flow--sales_days", label_key: "date",
        value_key: "total_brl", fill_dates: true } ] }
    provider = stub_gemini(
      gemini_response(calls: [ [ "cash_flow--sales_days", args ] ]),
      render_chart_response(chart_args),
      gemini_response(text: "Revenue rose on Tuesday."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "How much did we make on Monday and Tuesday?"))

    expect(response).to have_http_status(:ok)
    events = ag_ui_events(response.body)
    source = events.find { |event| event["toolCallName"] == "cash_flow--sales_days" }
    source_result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" && event["toolCallId"] == source.fetch("toolCallId") }
    expect(source_result.fetch("content")).to eq(Chat::AgUiHistory::TOOL_COMPLETION)
    start = events.find { |event| event["toolCallName"] == "ui--render_chart" }
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" && event["toolCallId"] == start.fetch("toolCallId") }
    render_args = events.find { |event| event["type"] == "TOOL_CALL_ARGS" && event["toolCallId"] == start.fetch("toolCallId") }
    expect(JSON.parse(render_args.fetch("delta"))).to eq(chart_args.deep_stringify_keys)
    expect(chat.messages.find(source_result.fetch("messageId").delete_prefix("message-")).spilled_path).to be_nil
    expect(chat.ruby_llm_chat_files).to be_empty
    expect(JSON.parse(result.fetch("content"))).to eq(
      "chart_type" => "line", "title" => "Daily revenue", "value_label" => "BRL",
      "points" => [ { "label" => "2026-05-04", "value" => 0 }, { "label" => "2026-05-05", "value" => 125.5 } ],
      "total" => 125.5,
      "thresholds" => [ { "label" => "Average", "value" => 62.75 }, { "label" => "Maximum", "value" => 125.5 } ],
      "markers" => [ { "label" => "Peak", "point_index" => 1 } ]
    )
    expect(events.any? { |event| event["delta"] == "Revenue rose on Tuesday." }).to be(true)

    payment.update!(amount_cents: 99_999)
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("role" => "tool", "toolCallId" => start.fetch("toolCallId"), "content" => result.fetch("content"))
    )
    expect(provider).to have_been_requested.times(3)
  end

  it "streams a weather chart through the same renderer without model-supplied points" do
    stub_gemini(
      gemini_response(calls: [ [ "weather--forecast", { start_date: "2026-04-24", end_date: "2026-04-27" } ] ]),
      render_chart_response(chart_type: "bar", title: "Daily precipitation (mock data)", value_label: "mm",
        sources: [ { source_tool: "weather--forecast", rows_key: "days", label_key: "date", value_key: "precipitation_mm" } ]),
      gemini_response(text: "These are mock observations."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Chart rainfall from April 24 to 27."))

    events = ag_ui_events(response.body)
    start = events.find { |event| event["toolCallName"] == "ui--render_chart" }
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" && event["toolCallId"] == start.fetch("toolCallId") }
    expect(JSON.parse(result.fetch("content"))).to eq(
      "chart_type" => "bar", "title" => "Daily precipitation (mock data)", "value_label" => "mm",
      "points" => [ { "label" => "2026-04-25", "value" => 28 }, { "label" => "2026-04-27", "value" => 0 } ]
    )
  end

  it "joins rainfall with confirmed revenue by date and keeps both source results private" do
    create(:payment, paid_at: Time.zone.local(2026, 4, 25, 12), amount_cents: 12_550)
    create(:payment, paid_at: Time.zone.local(2026, 4, 26, 12), amount_cents: 99_999)
    create(:payment, paid_at: Time.zone.local(2026, 4, 27, 12), amount_cents: 90_000, status: "pending")
    dates = { start_date: "2026-04-24", end_date: "2026-04-27" }
    stub_gemini(
      gemini_response(calls: [ [ "weather--forecast", dates ] ]),
      gemini_response(calls: [ [ "cash_flow--sales_days", dates.merge(limit: 365) ] ]),
      render_chart_response(chart_type: "scatter", title: "Revenue vs. rainfall (mock weather)", x_value_label: "Rainfall (mm)",
        value_label: "Revenue (BRL)", annotate: true, sources: [
          { source_tool: "weather--forecast", rows_key: "days", label_key: "date", value_key: "precipitation_mm" },
          { source_tool: "cash_flow--sales_days", rows_key: "days", label_key: "date", value_key: "total_brl",
            fill_dates: true }
        ]),
      gemini_response(text: "The plot compares observed dates, not causation."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "How did rainfall relate to sales from April 24 to 27?"))

    results = ag_ui_events(response.body).select { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(results.first(2).pluck("content")).to eq([ Chat::AgUiHistory::TOOL_COMPLETION ] * 2)
    expect(JSON.parse(results.fetch(2).fetch("content"))).to include(
      "chart_type" => "scatter", "x_value_label" => "Rainfall (mm)", "value_label" => "Revenue (BRL)",
      "points" => [
        { "label" => "2026-04-25", "x" => 28, "value" => 125.5 },
        { "label" => "2026-04-27", "x" => 0, "value" => 0 }
      ],
      "total" => 125.5, "markers" => [ { "label" => "Peak", "point_index" => 0 } ]
    )
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("toolCallId" => results.last.fetch("toolCallId"), "content" => results.last.fetch("content"))
    )
  end

  it "streams two named lines from a query without copying source rows into the browser" do
    create(:service_type, name: "Exterior wash", category: "wash", price_cents: 2_000)
    create(:service_type, name: "Interior wash", category: "wash", price_cents: 4_000)
    create(:service_type, name: "Sealant", category: "protection", price_cents: 9_500)
    catalog = { source_tool: "scheduling--list_service_types", label_key: "category", value_key: "price_brl" }
    stub_gemini(
      gemini_response(calls: [ [ catalog.fetch(:source_tool), {} ] ]),
      render_chart_response(chart_type: "line", title: "Catalog prices", value_label: "BRL", sources: [
        catalog.merge(series_label: "Average price", aggregation: "mean"),
        catalog.merge(series_label: "Sum of prices", aggregation: "sum")
      ]),
      gemini_response(text: "Both lines compare BRL on the same axis."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Plot average and total listed prices by category."))

    results = ag_ui_events(response.body).select { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(results.first.fetch("content")).to eq(Chat::AgUiHistory::TOOL_COMPLETION)
    expect(JSON.parse(results.last.fetch("content"))).to eq(
      "chart_type" => "multi_line", "title" => "Catalog prices", "value_label" => "BRL",
      "series" => [ "Average price", "Sum of prices" ],
      "points" => [ { "label" => "protection", "values" => [ 95, 95 ] }, { "label" => "wash", "values" => [ 30, 60 ] } ]
    )
    expect(response.body).not_to include("Exterior wash", "Interior wash", "Sealant")
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("toolCallId" => results.last.fetch("toolCallId"), "content" => results.last.fetch("content"))
    )
  end

  it "charts completed and booked appointment values for the same period without exposing booking details" do
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 1, 0), status: "completed", total_cents: 12_550)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 1, 10), status: "scheduled", total_cents: 8_000)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 1, 11), status: "in_progress", total_cents: 13_250)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 2, 10), status: "canceled", total_cents: 18_000)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 2, 11), status: "no_show", total_cents: 20_000)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 3, 23, 59), status: "scheduled", total_cents: 5_000)
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 4, 0), status: "completed", total_cents: 6_000)
    query = "scheduling--appointments"
    source = { source_tool: query, label_key: "date", fill_dates: true }
    stub_gemini(
      gemini_response(calls: [ [ query, { mode: "daily_summary", start_date: "2026-05-01", end_date: "2026-05-03" } ] ]),
      render_chart_response(chart_type: "line", title: "Completed vs. booked services", value_label: "BRL", sources: [
        source.merge(series_label: "Completed", value_key: "completed_brl"),
        source.merge(series_label: "Booked", value_key: "booked_brl")
      ]),
      gemini_response(text: "These are appointment totals, not receipts."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Plot completed and booked service values for May 1 to 3."))

    results = ag_ui_events(response.body).select { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(results.first.fetch("content")).to eq(Chat::AgUiHistory::TOOL_COMPLETION)
    expect(JSON.parse(results.last.fetch("content"))).to include(
      "chart_type" => "multi_line", "series" => [ "Completed", "Booked" ],
      "points" => [
        { "label" => "2026-05-01", "values" => [ 125.5, 212.5 ] },
        { "label" => "2026-05-02", "values" => [ 0, 0 ] },
        { "label" => "2026-05-03", "values" => [ 0, 50 ] }
      ]
    )
  end

  it "charts structured results from the appointment list without sending the raw lists to the browser" do
    customer = create(:customer, name: "Private chart customer")
    create(:appointment, customer: customer, scheduled_at: Time.zone.local(2026, 5, 1, 10), status: "scheduled")
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 2, 10), status: "scheduled")
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 2, 11), status: "scheduled")
    create(:appointment, scheduled_at: Time.zone.local(2026, 5, 2, 12), status: "canceled")
    query = "scheduling--appointments"
    source = { source_tool: query, label_key: "status", aggregation: "count" }
    stub_gemini(
      gemini_response(calls: [ [ query, { start_date: "2026-05-01", end_date: "2026-05-01" } ],
        [ query, { start_date: "2026-05-02", end_date: "2026-05-02" } ] ]),
      render_chart_response(chart_type: "line", title: "Appointments by status", value_label: "appointments", sources: [
        source.merge(series_label: "May 1", source_index: 1),
        source.merge(series_label: "May 2", source_index: 2)
      ]),
      gemini_response(text: "Here is the comparison by status."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Chart appointment status counts for May 1 and May 2."))

    results = ag_ui_events(response.body).select { |event| event["type"] == "TOOL_CALL_RESULT" }
    expect(results.first(2).pluck("content")).to eq([ Chat::AgUiHistory::TOOL_COMPLETION ] * 2)
    expect(JSON.parse(results.last.fetch("content"))).to include(
      "chart_type" => "multi_line", "series" => [ "May 1", "May 2" ],
      "points" => [
        { "label" => "canceled", "values" => [ nil, 1 ] },
        { "label" => "scheduled", "values" => [ 1, 2 ] }
      ]
    )
    expect(response.body).not_to include(customer.name)
    expect(Chat::AgUiHistory.new.call(chat).to_json).not_to include(customer.name)
  end

  it "charts the full spilled catalog by category without leaking unselected fields" do
    create(:service_type, name: "A long private name #{'x' * 12_000}", category: "wash")
    create(:service_type, name: "Wash two", category: "wash")
    create(:service_type, name: "Protection one", category: "protection")
    source_tool = "scheduling--list_service_types"
    chart_args = { chart_type: "bar", title: "Services by category", value_label: "services", order: "value_desc",
      sources: [ { source_tool: source_tool, label_key: "category", aggregation: "count" } ] }
    stub_gemini(
      gemini_response(calls: [ [ source_tool, {} ] ]),
      render_chart_response(chart_args),
      gemini_response(text: "Wash has the most services."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Chart service counts by category."))

    events = ag_ui_events(response.body)
    start = events.find { |event| event["toolCallName"] == "ui--render_chart" }
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" && event["toolCallId"] == start.fetch("toolCallId") }
    expect(JSON.parse(result.fetch("content")).fetch("points")).to eq(
      [ { "label" => "wash", "value" => 2 }, { "label" => "protection", "value" => 1 } ]
    )
    source = chat.messages.where(role: "tool").order(:id).first
    expect(source.spilled_path).to start_with("results/scheduling--list_service_types-")
    expect(response.body).not_to include("A long private name", "Wash two", "Protection one")

    chat.with_file_store(tools: :read).file_store.delete(source.spilled_path)
    turn_id = chat.messages.where(role: "user").pick(:id)
    tool = Ui::RenderChartTool.new(chat: chat, turn_id: turn_id)
    expect(tool.execute(**chart_args)).to eq(error: "Chart data file not found. Run the query again.")
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("toolCallId" => start.fetch("toolCallId"), "content" => result.fetch("content"))
    )
  end

  it "keeps a full-size chart inline even when the query result is small" do
    args = { start_date: "2026-01-01", end_date: "2026-12-31", limit: 365 }
    chart_args = { chart_type: "line", title: "Daily revenue", value_label: "BRL",
      sources: [ { source_tool: "cash_flow--sales_days", rows_key: "days", label_key: "date",
        value_key: "total_brl", fill_dates: true } ] }
    stub_gemini(
      gemini_response(calls: [ [ "cash_flow--sales_days", args ] ]),
      render_chart_response(chart_args),
      gemini_response(text: "No confirmed payments."),
      stream: true
    )

    post_run(ag_ui_input(chat, content: "Chart revenue for 2026."))

    events = ag_ui_events(response.body)
    start = events.find { |event| event["toolCallName"] == "ui--render_chart" }
    result = events.find { |event| event["type"] == "TOOL_CALL_RESULT" && event["toolCallId"] == start.fetch("toolCallId") }
    expect(JSON.parse(result.fetch("content")).fetch("points")).to eq(
      (Date.new(2026, 1, 1)..Date.new(2026, 12, 31)).map { |day| { "label" => day.iso8601, "value" => 0 } }
    )
    expect(chat.ruby_llm_chat_files).to be_empty
    expect(Chat::AgUiHistory.new.call(chat)).to include(
      a_hash_including("toolCallId" => start.fetch("toolCallId"), "content" => result.fetch("content"))
    )
  end

  def render_chart_response(chart_args)
    gemini_response(calls: [ [ "ui--render_chart", chart_args ] ])
  end

  it "streams the normalized picker in a standard tool result and restores it from history" do
    present_choices
    events = ag_ui_events(response.body)
    expect(events.map { |event| event.fetch("type") }).to eq(%w[
      RUN_STARTED MESSAGES_SNAPSHOT TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END
      TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_END TOOL_CALL_RESULT MESSAGES_SNAPSHOT RUN_FINISHED
    ])
    start, args, finish, result = events[5..8]
    expect(start.fetch("toolCallName")).to eq(Chat::ReplyStream::CHOICES_TOOL)
    expect([ args, finish, result ].map { |event| event.fetch("toolCallId") }).to all(eq(start.fetch("toolCallId")))
    expect(JSON.parse(args.fetch("delta"))).to eq("options" => [ " Wash ", "Polish", "Wash" ])
    expect(JSON.parse(result.fetch("content"))).to eq("options" => [ "Wash", "Polish" ], "allow_free_text" => false)
    expect(Chat::AgUiHistory.new.call(chat).last).to include(
      "id" => result.fetch("messageId"), "role" => "tool", "content" => result.fetch("content")
    )
    expect(chat.messages.last.role).to eq("tool")
    expect(a_request(:post, %r{generativelanguage.googleapis.com})).to have_been_made.once
  end

  it "streams and restores an opt-in text field, then clears it after a normal user reply" do
    result = present_choices(allow_free_text: true)
    expect(JSON.parse(result.fetch("content"))).to eq("options" => [ "Wash", "Polish" ], "allow_free_text" => true)
    expect(Chat::AgUiHistory.new.call(chat).last).to include("role" => "tool", "content" => result.fetch("content"))

    stub_gemini(gemini_response(text: "I can check Saturday."), stream: true)
    post_run(ag_ui_input(chat, id: "free-text-client", content: "Saturday morning", run_id: "free-text-run"))

    expect(response).to have_http_status(:ok)
    expect(chat.messages.where(role: "user").order(:id).pluck(:client_message_id, :content).last)
      .to eq([ "free-text-client", "Saturday morning" ])
    saved = Chat::AgUiHistory.new.call(chat).find { |message| message["id"] == result.fetch("messageId") }
    expect(saved.fetch("content")).not_to eq(result.fetch("content"))
  end

  it "persists a button selection as a normal user message and closes the picker" do
    result = present_choices
    stub_gemini(gemini_response(text: "Wash selected."), stream: true)
    payload = choice_input(result.fetch("toolCallId"), content: "Wash", id: "clicked-reply", run_id: "selection-1")

    post_run(payload)

    expect(response).to have_http_status(:ok)
    expect(chat.messages.where(role: "user").pluck(:content)).to eq([ "Hi", "Wash" ])
    snapshot = ag_ui_events(response.body)[1].fetch("messages")
    expect(snapshot.last).to include("role" => "user", "content" => "Wash", "id" => "clicked-reply")
    expect(snapshot.find { |message| message["id"] == result.fetch("messageId") }.fetch("content")).not_to eq(result.fetch("content"))
    expect(chat.messages.last.content).to eq("Wash selected.")
    post_run(payload.merge(runId: "selection-2"))
    expect(response).to have_http_status(:conflict)
    expect(chat.messages.where(role: "user").pluck(:content)).to eq([ "Hi", "Wash" ])
  end

  it "rejects an earlier picker ID or altered button text without executing a provider" do
    result = present_choices
    [
      choice_input("another-call", content: "Wash"),
      choice_input(result.fetch("toolCallId"), content: "Injected choice")
    ].each do |payload|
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

  it "rejects reserved server IDs and malformed picker metadata" do
    post_run(ag_ui_input(chat, id: "message-1"))
    expect(response).to have_http_status(:conflict)
    post_run(ag_ui_input(chat).merge(forwardedProps: { runConfig: [] }))
    expect(response).to have_http_status(:bad_request)
    payload = choice_input(nil, content: "Wash")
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

  it "rejects a button reply whose client message ID already exists" do
    chat.messages.create!(role: "user", content: "Earlier", client_message_id: "clicked-reply")
    result = present_choices
    payload = choice_input(result.fetch("toolCallId"), content: "Wash", id: "clicked-reply")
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
