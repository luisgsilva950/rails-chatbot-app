class Ui::ChoicePicker
  # Only the latest unanswered, executed choice call can accept a button reply.
  def self.current(chat)
    message = chat.messages.where(role: "assistant").order(:id).last
    return unless message
    return if chat.messages.where(role: "user").where("id > ?", message.id).exists?

    call = message.ruby_llm_tool_calls.find_by(name: Chat::ReplyStream::CHOICES_TOOL)
    call if call&.result
  end

  def self.payload(call)
    args = call.arguments.with_indifferent_access
    options = Ui::SuggestChoicesTool.normalize(args[:options])
    return if options.empty?

    { options: options, allow_free_text: args[:allow_free_text] == true }
  end
end
