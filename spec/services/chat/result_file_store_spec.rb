require "rails_helper"

RSpec.describe Chat::ResultFileStore do
  it "reads previously spilled results alongside new database-backed results" do
    chat = Chat.create!
    legacy = RubyLLM::ActiveRecord::FileStore.new(chat).write("results/legacy.json", '["legacy"]')
    store = chat.with_file_store(tools: :read).file_store
    text = "Full tool result: revisão concluída."
    current = store.write("results/current.txt", text)

    expect(store.list("results").map(&:path)).to eq([ current.path, legacy.path ])
    expect(store.read(legacy.path)).to eq('["legacy"]')
    expect(store.text(current.path)).to eq(text)
    expect(chat.ruby_llm_chat_files.find_by!(path: current.path).file).not_to be_attached
  end

  it "replaces a previously spilled result while still storing other files as attachments" do
    chat = Chat.create!
    path = "results/legacy.json"
    RubyLLM::ActiveRecord::FileStore.new(chat).write(path, '["legacy"]')
    store = chat.with_file_store(tools: :read).file_store

    store.write(path, '["replacement"]')
    store.write("reports/sample.json", '["attachment"]')

    expect(store.read(path)).to eq('["replacement"]')
    expect(chat.ruby_llm_chat_files.find_by!(path: path).file).not_to be_attached
    expect(store.read("reports/sample.json")).to eq('["attachment"]')
    expect(chat.ruby_llm_chat_files.find_by!(path: "reports/sample.json").file).to be_attached
  end
end
