# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc, :a2ui,
  # AG-UI carries conversation content and button actions in these fields.
  :messages, :forwardedProps, :state, :context, :tools
]

# Tool results stored in ruby_llm_chat_files.text must not appear in SQL logs.
ActiveSupport.on_load(:active_record) do
  self.filter_attributes += [ /\Atext\z/ ]
end
