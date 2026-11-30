# Offers quick replies, optionally alongside free text. Rails persists either
# kind of reply as an ordinary user message.
class Ui::SuggestChoicesTool < ApplicationTool
  publish_browser_result

  description "Offers two to five clickable replies in the chat. Ask the question in your message without repeating the buttons. Enable allow_free_text when the buttons are suggestions, not the full set of valid answers."

  MIN_OPTIONS = 2
  MAX_OPTIONS = 5

  parameters do
    array :options, of: :string,
          description: "Between 2 and 5 short options in English (up to ~40 characters each), in the order they should be shown. A label may carry a distinguishing detail the user needs in order to choose, e.g. a service name with its price, or \"Friday (Aug 8)\". Names that come from stored data keep their original spelling."
    boolean :allow_free_text, required: false,
            description: "Show a field for another answer when valid replies can fall outside the listed options, such as suggested dates. Leave off for closed choices, such as yes/no."
  end

  # `before_tool_call` fires before #execute, so Chat::ReplyStream normalizes the
  # raw provider arguments through here before writing them to the stream.
  def self.normalize(options)
    list = Array(options).map { |option| option.to_s.strip }.reject(&:blank?).uniq
    list.size < MIN_OPTIONS ? [] : list.first(MAX_OPTIONS)
  end

  # Returns a regular tool result; ChatAgent pauses after executing valid
  # choices, so the next move is the user's.
  def execute(options:, allow_free_text: false)
    list = self.class.normalize(options)
    return { error: "Provide at least #{MIN_OPTIONS} distinct, non-empty options." } if list.empty?

    if allow_free_text == true
      "Presented #{list.size} options and a free-text field to the user. Awaiting their reply."
    else
      "Presented #{list.size} options to the user. Awaiting their pick."
    end
  end
end
