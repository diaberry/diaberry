class ApplicationController < ActionController::Base
  include Authentication
  include WindowParams

  allow_browser versions: :modern

  private

  # Diary, Patterns and the report builder all share one window (PLAN §8.0).
  def default_url_options
    return {} unless @window
    @window.to_params.symbolize_keys
  end
end
