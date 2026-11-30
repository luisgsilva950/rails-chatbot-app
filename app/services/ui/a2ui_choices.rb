# A2UI v0.9.1 choices using the basic catalog.
# Methods exceed five lines to keep each protocol boundary in one place.
class Ui::A2uiChoices
  VERSION = "v0.9.1".freeze
  CATALOG = "https://a2ui.org/specification/v0_9/catalogs/basic/catalog.json".freeze

  def self.messages(options, surface_id:, allow_free_text: false)
    buttons = options.each_index.map { |index| "choice-#{index}" }
    row = { id: allow_free_text ? "options" : "root", component: "Row", children: buttons }
    components = allow_free_text ? free_text_components << row : [ row ]
    options.each_with_index do |option, index|
      components << { id: buttons[index], component: "Button", child: "label-#{index}",
                      action: { event: { name: "select_choice", context: { content: option } } } }
      components << { id: "label-#{index}", component: "Text", text: option }
    end
    [
      { version: VERSION, createSurface: { surfaceId: surface_id, catalogId: CATALOG } },
      { version: VERSION, updateComponents: { surfaceId: surface_id, components: components } }
    ]
  end

  # assistant-ui forwards the flat native userAction, not a second JSON envelope.
  # It remains untrusted user text, never permission to execute a tool.
  def self.content(action)
    raise ArgumentError unless action.is_a?(Hash) && action.fetch("name") == "select_choice"
    %w[surfaceId sourceComponentId timestamp].each { |key| raise ArgumentError unless action.fetch(key).is_a?(String) && action.fetch(key).present? }
    Time.iso8601(action.fetch("timestamp"))
    content = action.fetch("context").fetch("content")
    raise ArgumentError unless content.is_a?(String) && content.present?

    content
  rescue KeyError, TypeError, NoMethodError, ArgumentError
    raise ActionController::BadRequest, "Invalid A2UI choice action"
  end

  def self.activity(tool_call)
    args = tool_call.arguments.with_indifferent_access
    operations = messages(Ui::SuggestChoicesTool.normalize(args[:options]), surface_id: "choices-#{tool_call.id}",
      allow_free_text: args[:allow_free_text] == true)
    { id: "a2ui-surface-#{tool_call.id}", activity_type: "a2ui-surface",
      content: { "a2ui_operations" => operations.map(&:deep_stringify_keys) } }
  end

  # Only the latest unanswered, successfully executed choices can be selected.
  def self.current(chat)
    message = chat.messages.where(role: "assistant").order(:id).last
    return unless message
    return if chat.messages.where(role: "user").where("id > ?", message.id).exists?

    call = message.ruby_llm_tool_calls.find_by(name: Ui::SuggestChoicesTool.new.name)
    return unless call&.result
    return if Ui::SuggestChoicesTool.normalize(call.arguments.with_indifferent_access[:options]).empty?

    call.to_llm
  end

  def self.matches?(tool_call, action)
    return false unless action.fetch("surfaceId") == "choices-#{tool_call.id}"

    options = Ui::SuggestChoicesTool.normalize(tool_call.arguments.with_indifferent_access[:options])
    options.each_with_index.any? do |option, index|
      action.fetch("sourceComponentId") == "choice-#{index}" && action.fetch("context").fetch("content") == option
    end
  end

  def self.free_text_components
    label = I18n.t("chats.choices_free_text")
    value = { path: "/freeText" }
    [
      { id: "root", component: "Column", children: %w[options free-text-label free-text-row] },
      { id: "free-text-label", component: "Text", text: label, variant: "caption" },
      { id: "free-text-row", component: "Row", children: %w[free-text free-text-send] },
      { id: "free-text", component: "TextField", label: label, value: value },
      { id: "free-text-send", component: "Button", child: "free-text-send-label",
        action: { event: { name: "submit_free_text", context: { content: value } } } },
      { id: "free-text-send-label", component: "Text", text: I18n.t("chats.choices_send") }
    ]
  end
  private_class_method :free_text_components
end
