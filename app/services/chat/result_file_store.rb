class Chat::ResultFileStore < RubyLLM::ActiveRecord::FileStore
  def write(path, content, content_type: nil)
    path = RubyLLM::FileStore.path(path)
    return super(path, content, content_type:) unless content.is_a?(String) && path.match?(%r{\Aresults/[^/]+\.(?:json|txt)\z})

    type = content_type || RubyLLM::FileStore.content_type_for(path, content)
    save(path, content.bytesize, type, RubyLLM::FileStore.digest(content)) do |record|
      record.file = nil if record.file.attached?
      record.text = content
    end
  end

  def read(path)
    record = row(path) || raise(RubyLLM::FileNotFoundError, "No file at #{RubyLLM::FileStore.path(path)}")

    # Active Storage remains the source for attachments and previously saved results.
    return record.text.b if record.text && !record.file.attached?

    record.file.download.b
  end
end
