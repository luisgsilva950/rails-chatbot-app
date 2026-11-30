# Browser transport policy only; RubyLLM still receives and persists every result.
module BrowserToolResult
  extend ActiveSupport::Concern

  included do
    class_attribute :browser_result_payload, instance_accessor: false, default: false
  end

  class_methods do
    def publish_browser_result
      self.browser_result_payload = true
    end
  end
end
