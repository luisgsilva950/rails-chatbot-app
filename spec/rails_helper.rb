require "spec_helper"

ENV["RAILS_ENV"] = "test"
# ruby_llm resolves the provider on Chat creation; we never make real calls
# in tests (boundaries are stubbed), but the gem requires a non-empty key
# at AR creation time. WebMock blocks any actual outbound HTTP.
ENV["OPENAI_API_KEY"] ||= "test-key"
ENV["GEMINI_API_KEY"] ||= "test-key"

require_relative "../config/environment"
abort("The Rails environment is running in production mode!") if Rails.env.production?

require "rspec/rails"
require "webmock/rspec"
require "vcr"

WebMock.disable_net_connect!(allow_localhost: true)

VCR.configure do |c|
  c.ignore_localhost = true # Capybara and ChromeDriver communicate with the local Rails server.
  c.cassette_library_dir = "spec/vcr"
  c.hook_into :webmock
  c.configure_rspec_metadata!
  c.filter_sensitive_data("<OPENAI_API_KEY>") { ENV.fetch("OPENAI_API_KEY", "test-key") }
  c.default_cassette_options = { record: :new_episodes }
end

Rails.root.glob("spec/support/**/*.rb").sort_by(&:to_s).each { |f| require f }

begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  abort e.to_s.strip
end

RSpec.configure do |config|
  config.fixture_paths = [ Rails.root.join("spec/fixtures") ]
  config.use_transactional_fixtures = false
  config.infer_spec_type_from_file_location!
  config.filter_rails_from_backtrace!

  config.include FactoryBot::Syntax::Methods

  config.before(:each) do
    Payment.delete_all
    StockMovement.delete_all
    AppointmentPhoto.delete_all
    Appointment.delete_all
    Vehicle.delete_all
    Customer.delete_all
    Product.delete_all
    ServiceType.delete_all
    Employee.delete_all
    Message.delete_all
    Chat.delete_all
  end
end
