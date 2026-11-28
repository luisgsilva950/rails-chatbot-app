require "rails_helper"

RSpec.describe "Chat", type: :system do
  it "streams choices, restores pending buttons, submits one selection, and reloads the conversation" do
    chat = Chat.create!
    provider = stub_gemini(
      gemini_response(text: "Which service?", calls: [
        [ Chat::ReplyStream::CHOICES_TOOL, { options: [ "Wash", "Polish" ] } ]
      ]),
      gemini_response(text: "Wash selected. What day works for you?"),
      stream: true
    )

    visit chat_path(chat)
    fill_in I18n.t("chats.placeholder"), with: "Book a service"
    click_button I18n.t("chats.send")

    expect(page).to have_css(".message--assistant", text: "Which service?")
    expect(page).to have_button("Wash")
    expect(page).to have_button("Polish")
    page.refresh
    expect(page).to have_button("Wash")
    click_button "Wash"

    expect(page).to have_css(".message--assistant", text: "Wash selected. What day works for you?")
    expect(page).to have_css(".message--user", text: "Wash", count: 1)
    expect(page).not_to have_button("Wash")
    expect(chat.messages.where(role: "user").order(:id).pluck(:content)).to eq([ "Book a service", "Wash" ])

    page.refresh
    expect(page).to have_css(".message--user", text: "Book a service", count: 1)
    expect(page).to have_css(".message--user", text: "Wash", count: 1)
    expect(page).to have_text("Wash selected. What day works for you?")
    expect(page).not_to have_button("Wash")
    find(".chat-back").click
    expect(page).to have_css(".chat-list__item")
    find("a[href='#{chat_path(chat)}']").click
    expect(page).to have_css(".message--user", text: "Wash", count: 1)
    expect(page).to have_text("Wash selected. What day works for you?")
    expect(page).not_to have_button("Wash")
    expect(provider).to have_been_requested.twice
    page.save_screenshot(Rails.root.join("tmp/screenshots/chat.png")) if ENV["CAPTURE_CHAT_SCREENSHOT"]
  end

  it "shows a safe provider error and allows a new message" do
    chat = Chat.create!
    stub_request(:post, %r{https://generativelanguage.googleapis.com/.*models/gemini-3-flash-preview:})
      .to_return(status: 401, headers: { "Content-Type" => "application/json" },
        body: { error: { code: 401, message: "private-provider-details", status: "UNAUTHENTICATED" } }.to_json)

    visit chat_path(chat)
    fill_in I18n.t("chats.placeholder"), with: "Hello"
    click_button I18n.t("chats.send")

    expect(page).to have_css("[role=alert]", text: I18n.t("chats.error"))
    expect(page).not_to have_text("private-provider-details")
    stub_gemini(gemini_response(text: "The connection recovered."), stream: true)
    fill_in I18n.t("chats.placeholder"), with: "Try again"
    click_button I18n.t("chats.send")

    expect(page).to have_text("The connection recovered.")
    expect(chat.messages.where(role: "user").order(:id).pluck(:content)).to eq([ "Hello", "Try again" ])
  end

  it "isolates cookies and browser storage between sessions on current Chrome" do
    chat = Chat.create!
    visit chat_path(chat)
    expect(page).to have_field(I18n.t("chats.placeholder"))
    page.execute_script(<<~JS)
      localStorage.setItem("chat-isolation", "present");
      sessionStorage.setItem("chat-isolation", "present");
      document.cookie = "chat-isolation=present; path=/";
    JS

    page.reset!
    visit chat_path(chat)

    expect(page.evaluate_script(<<~JS)).to eq([ nil, nil, false ])
      [localStorage.getItem("chat-isolation"), sessionStorage.getItem("chat-isolation"),
       document.cookie.includes("chat-isolation=")]
    JS
  end
end
