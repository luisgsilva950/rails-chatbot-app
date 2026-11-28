# Public browser history omits system instructions, thinking and provider metadata.
# The SDK models serialize the same canonical messages for bootstrapping and SSE.
class Chat::AgUiHistory
  Types = AgUiProtocol::Core::Types

  def call(chat, serialized: true)
    messages = chat.messages.order(:id).filter_map { |message| convert(message) }
    choices = Ui::A2uiChoices.current(chat)
    messages << Types::ActivityMessage.new(**Ui::A2uiChoices.activity(choices)) if choices
    serialized ? messages.map(&:as_json) : messages
  end

  def self.id(message)
    message.client_message_id || "message-#{message.id}"
  end

  private

  def convert(message)
    case message.role
    when "user" then Types::UserMessage.new(id: self.class.id(message), content: message.content)
    when "assistant" then assistant(message)
    when "tool" then tool_result(message)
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

  def tool_result(message)
    call = message.ruby_llm_parent_tool_call
    return unless call

    Types::ToolMessage.new(id: self.class.id(message), content: message.content.to_s, tool_call_id: call.tool_call_id)
  end
end
