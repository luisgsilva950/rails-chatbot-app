class Message < ApplicationRecord
  acts_as_message

  validates :client_message_id, :ag_ui_run_id, uniqueness: { scope: :chat_id }, allow_nil: true
end
