class ApplicationController < ActionController::Base
  # The bundled chat UI targets modern browsers.
  allow_browser versions: :modern
end
