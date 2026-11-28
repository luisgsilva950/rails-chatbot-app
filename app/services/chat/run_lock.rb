# A session lock avoids holding a transaction open while tokens stream. The same
# checked-out connection owns acquisition and release, including on disconnect.
class Chat::RunLock
  # The ensure belongs inside the checkout so pooled connections never leak locks.
  def call(chat)
    Chat.connection_pool.with_connection do |connection|
      key = connection.quote(chat.id)
      locked = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
      raise Chat::RunInput::Conflict unless locked

      yield
    ensure
      connection.select_value("SELECT pg_advisory_unlock(#{key})") if locked
    end
  end
end
