class RunsController < ApplicationController
  include ActionController::Live

  rescue_from Chat::RunInput::Conflict do
    render json: { error: I18n.t("chats.stale") }, status: :conflict
  end
  rescue_from ActionController::BadRequest do
    render json: { error: I18n.t("chats.invalid_request") }, status: :bad_request
  end

  # Keep lock, input acceptance and streaming in one explicit request boundary.
  def create
    chat = Chat.find(params[:chat_id])
    Chat::RunLock.new.call(chat) do
      run_id = Chat::RunInput.new.call(chat, request.request_parameters)
      prepare_sse_headers
      Chat::ReplyStream.new.call(chat, response.stream, run_id: run_id)
    end
  end

  private

  def prepare_sse_headers
    response.headers["Content-Type"] = "text/event-stream"
    response.headers["Cache-Control"] = "no-cache"
    response.headers["X-Accel-Buffering"] = "no"
  end
end
