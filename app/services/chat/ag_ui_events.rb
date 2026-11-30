# Maps RubyLLM callbacks to the SDK's typed events. This IO adapter deliberately
# exposes the three callback methods plus event writing; state is request-local.
class Chat::AgUiEvents
  Events = AgUiProtocol::Core::Events
  class Disconnected < StandardError; end

  # Published SDK 0.2.0 predates this required AG-UI 1.0 wire field. Retain its
  # event/encoder validation and add the field until the SDK publishes support.
  class RunStarted < Events::RunStartedEvent
    def to_h
      super.merge(protocol_version: "1.0")
    end
  end

  def initialize(chat, io)
    @chat, @io = chat, io
    @encoder = AgUiProtocol::EventEncoder.new
  end

  def call(event)
    @io.write(@encoder.encode(event))
  rescue IOError, Errno::EPIPE, ActionController::Live::ClientDisconnected
    # A distinct exception prevents the provider's HTTP adapter from wrapping
    # an output disconnect as an upstream connection failure and retrying it.
    raise Disconnected
  end

  def text(chunk)
    return if chunk.content.blank?

    start_text unless @message_id
    call(Events::TextMessageContentEvent.new(message_id: @message_id, delta: chunk.content))
  end

  # Tool arguments are complete at RubyLLM's before_tool_call boundary. END
  # closes argument streaming; RESULT, emitted after persistence, ends execution.
  def tool(tool_call)
    parent = @chat.messages.where(role: "assistant").order(:id).last
    call(Events::ToolCallStartEvent.new(tool_call_id: tool_call.id, tool_call_name: tool_call.name,
      parent_message_id: Chat::AgUiHistory.id(parent)))
    call(Events::ToolCallArgsEvent.new(tool_call_id: tool_call.id, delta: tool_call.arguments.to_json))
    call(Events::ToolCallEndEvent.new(tool_call_id: tool_call.id))
  end

  def message(message)
    end_text if message.role == :assistant
    return unless message.role == :tool

    record = @chat.messages.order(:id).last
    parent_call = record.ruby_llm_parent_tool_call
    picker = parent_call if parent_call.name == Chat::ReplyStream::CHOICES_TOOL
    content = Chat::AgUiHistory.tool_content(record, picker: picker)
    call(Events::ToolCallResultEvent.new(message_id: Chat::AgUiHistory.id(record),
      tool_call_id: message.tool_call_id, content: content))
  end

  def end_text
    return unless @message_id

    call(Events::TextMessageEndEvent.new(message_id: @message_id))
    @message_id = nil
  end

  def snapshot
    call(Events::MessagesSnapshotEvent.new(messages: Chat::AgUiHistory.new.call(@chat, serialized: false)))
  end

  private

  def start_text
    @message_id = Chat::AgUiHistory.id(@chat.messages.order(:id).last)
    call(Events::TextMessageStartEvent.new(message_id: @message_id))
  end
end
