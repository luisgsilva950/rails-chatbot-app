class Chat < ApplicationRecord
  acts_as_chat

  def with_file_store(store = ResultFileStore.new(self), **)
    super(store, **)
  end
end
