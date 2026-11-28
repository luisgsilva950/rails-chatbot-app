# The complete chat wire contract is AG-UI, encoded by ag-ui-protocol over SSE.
class Chat::ReplyStream
  CHOICES_TOOL = "ui--suggest_choices".freeze
  Events = AgUiProtocol::Core::Events

  def initialize(replier: Chat::Replier.new)
    @replier = replier
  end

  # Keep lifecycle, failure and closure together; evaluations re-raise after
  # capturing the same stream so their provider-error diagnostics remain intact.
  def call(chat, io, run_id: SecureRandom.uuid, raise_errors: false)
    events = Chat::AgUiEvents.new(chat, io)
    events.call(Chat::AgUiEvents::RunStarted.new(thread_id: chat.id.to_s, run_id: run_id))
    events.snapshot
    chat.after_message { |message| events.message(message) }
    @replier.call(chat, on_tool_call: events.method(:tool)) { |chunk| events.text(chunk) }
    events.end_text
    events.snapshot
    events.call(Events::RunFinishedEvent.new(thread_id: chat.id.to_s, run_id: run_id,
      outcome: Events::RunFinishedSuccessOutcome.new))
  rescue Chat::AgUiEvents::Disconnected
    # The browser went away. Stop generation; a disconnected stream cannot carry
    # a terminal event, and must not be reported as a successful run.
    nil
  rescue StandardError => error
    Rails.logger.error("Chat run failed conversation_id=#{chat.id} error_class=#{error.class.name}")
    events.end_text
    events.call(Events::RunErrorEvent.new(message: I18n.t("chats.error"), code: "REPLY_FAILED"))
    raise if raise_errors
  ensure
    io.close
  end
end
