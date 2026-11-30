# Browser history omits system instructions, thinking, provider metadata and private tool results.
# The SDK models serialize the same canonical messages for bootstrapping and SSE.
class Chat::AgUiHistory
  Types = AgUiProtocol::Core::Types
  TOOL_COMPLETION = '{"status":"completed"}'.freeze
  PUBLISHED_TOOL_NAMES = ChatAgent::DEFAULT_TOOLS.filter_map do |tool_class|
    tool_class.tool_name if tool_class.try(:browser_result_payload?)
  end.freeze

  def call(chat, serialized: true)
    pending_picker_id = Ui::ChoicePicker.current(chat)&.id
    messages = chat.messages.order(:id).filter_map { |message| convert(message, pending_picker_id) }
    serialized ? messages.map(&:as_json) : messages
  end

  def self.id(message)
    message.client_message_id || "message-#{message.id}"
  end

  def self.tool_content(message, call, picker:)
    return TOOL_COMPLETION unless PUBLISHED_TOOL_NAMES.include?(call.name)

    payload = Ui::ChoicePicker.payload(call) if picker
    payload ? payload.to_json : message.content.to_s
  end

  private

  def convert(message, pending_picker_id)
    case message.role
    when "user" then Types::UserMessage.new(id: self.class.id(message), content: message.content)
    when "assistant" then assistant(message)
    when "tool" then tool_result(message, pending_picker_id)
    end
  end

  def assistant(message)
    calls = message.tool_calls.values.map { |call| tool_call(call) }
    return if message.content.blank? && calls.empty?

    Types::AssistantMessage.new(id: self.class.id(message), content: message.content, tool_calls: calls)
  end

  def tool_call(call)
    function = Types::FunctionCall.new(name: call.name, arguments: call.arguments.to_json)
    Types::ToolCall.new(id: call.id, function: function)
  end

  def tool_result(message, pending_picker_id)
    call = message.ruby_llm_parent_tool_call
    return unless call

    content = self.class.tool_content(message, call, picker: call.id == pending_picker_id)
    Types::ToolMessage.new(id: self.class.id(message), content: content, tool_call_id: call.tool_call_id)
  end
end
