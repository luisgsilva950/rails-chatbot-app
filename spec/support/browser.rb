require "capybara/rspec"
require "selenium/webdriver"

# Capybara 3.40 uses an origin wildcard rejected by Chrome 158 during reset.
# A new temporary browser profile preserves complete isolation without that CDP
# command: https://github.com/teamcapybara/capybara/issues/2865.
module FreshBrowserSession
  def reset!
    quit
  end
end

Capybara.register_driver :chat_chrome do |app|
  options = Selenium::WebDriver::Chrome::Options.new
  options.binary = ENV["CHROME_BIN"] if ENV["CHROME_BIN"].present?
  %w[--headless=new --no-sandbox --disable-dev-shm-usage --window-size=1280,900].each do |argument|
    options.add_argument(argument)
  end
  service = Selenium::WebDriver::Chrome::Service.new(path: ENV["CHROMEDRIVER_PATH"])
  Capybara::Selenium::Driver.new(app, browser: :chrome, options: options, service: service).tap do |driver|
    driver.singleton_class.prepend(FreshBrowserSession)
  end
end

Capybara.default_max_wait_time = 10

RSpec.configure do |config|
  config.before(:each, type: :system) { driven_by :chat_chrome }
end
