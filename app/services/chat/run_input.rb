# Only the final new user message is accepted. Button replies additionally
# identify the pending tool call, so stale or altered selections are rejected.
# Methods exceed five lines where splitting validation would obscure its boundary.
class Chat::RunInput
  class Conflict < StandardError; end

  def call(chat, payload)
    @chat, @payload = chat, payload
    validate_envelope
    raise Conflict if chat.messages.exists?(ag_ui_run_id: @payload.fetch("runId"))

    attributes = message_attributes
    validate_choice(attributes.fetch(:content))
    chat.messages.create!(**attributes, role: "user", ag_ui_run_id: @payload.fetch("runId"))
    @payload.fetch("runId")
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    raise Conflict
  rescue KeyError, TypeError, NoMethodError, ArgumentError
    raise ActionController::BadRequest
  end

  private

  def validate_envelope
    raise ArgumentError unless @payload.is_a?(Hash)
    raise ArgumentError unless @payload.fetch("threadId") == @chat.id.to_s
    raise ArgumentError unless text?(@payload.fetch("runId"))
    raise ArgumentError unless @payload.fetch("messages").is_a?(Array)
    raise ArgumentError unless @payload.fetch("forwardedProps", {}).is_a?(Hash)
    raise ArgumentError unless @payload.fetch("protocolVersion", "1.0") == "1.0"
  end

  def message_attributes
    message = @payload.fetch("messages").last
    raise ArgumentError unless message.is_a?(Hash) && message.fetch("role") == "user"
    id = message.fetch("id")
    raise ArgumentError unless text?(id)
    raise Conflict if id.start_with?("message-")

    { client_message_id: id, content: text_content(message.fetch("content")) }
  end

  def text_content(content)
    if content.is_a?(Array)
      content = content.map { |part| text_part(part) }.join
    end
    raise ArgumentError unless text?(content)

    content
  end

  def text_part(part)
    raise ArgumentError unless part.fetch("type") == "text" && part.fetch("text").is_a?(String)

    part.fetch("text")
  end

  def validate_choice(content)
    settings = @payload.fetch("forwardedProps", {}).fetch("runConfig", {})
    raise ArgumentError unless settings.is_a?(Hash)
    return unless settings.key?("choiceToolCallId")

    call_id = settings.fetch("choiceToolCallId")
    raise ArgumentError unless text?(call_id)

    current = Ui::ChoicePicker.current(@chat)
    raise Conflict unless current&.tool_call_id == call_id &&
      Ui::ChoicePicker.payload(current)&.fetch(:options)&.include?(content)
  end

  def text?(value)
    value.is_a?(String) && value.present?
  end
end
