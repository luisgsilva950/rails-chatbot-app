class AddAgUiIdentityToMessages < ActiveRecord::Migration[8.1]
  def change
    add_column :messages, :client_message_id, :string
    add_column :messages, :ag_ui_run_id, :string
    add_index :messages, [ :chat_id, :client_message_id ], unique: true
    add_index :messages, [ :chat_id, :ag_ui_run_id ], unique: true
  end
end
