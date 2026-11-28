module AgUiResponses
  def ag_ui_events(body)
    body.split("\n\n").map { |frame| JSON.parse(frame.delete_prefix("data: ")) }
  end

  def ag_ui_input(chat, content: "Hi", id: SecureRandom.uuid, run_id: SecureRandom.uuid)
    { threadId: chat.id.to_s, runId: run_id, protocolVersion: "1.0", state: {},
      messages: [ { id: id, role: "user", content: content } ], tools: [], context: [], forwardedProps: {} }
  end
end

RSpec.configure { |config| config.include AgUiResponses }
