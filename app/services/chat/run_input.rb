# Converts untrusted RunAgentInput at the HTTP boundary. Only the final new user
# message or a validated A2UI choice is accepted; server history/tools stay authoritative.
# Methods exceed five lines where splitting validation would obscure its boundary.
class Chat::RunInput
  class Conflict < StandardError; end

  def call(chat, payload)
    @chat, @payload = chat, payload
    validate_envelope
    raise Conflict if chat.messages.exists?(ag_ui_run_id: @payload.fetch("runId"))

    attributes = action? ? choice_attributes : message_attributes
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

  def action?
    @payload.fetch("forwardedProps", {}).key?("a2uiAction")
  end

  def message_attributes
    message = @payload.fetch("messages").last
    raise ArgumentError unless message.is_a?(Hash) && message.fetch("role") == "user"
    id = message.fetch("id")
    raise ArgumentError unless text?(id)
    raise Conflict if id.start_with?("message-") || @chat.messages.exists?(client_message_id: id)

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

  def choice_attributes
    action = @payload.fetch("forwardedProps").fetch("a2uiAction").fetch("userAction")
    content = Ui::A2uiChoices.content(action)
    current = Ui::A2uiChoices.current(@chat)
    raise Conflict unless current && Ui::A2uiChoices.matches?(current, action)

    { content: content, client_message_id: "choice:#{@payload.fetch('runId')}" }
  end

  def text?(value)
    value.is_a?(String) && value.present?
  end
end
