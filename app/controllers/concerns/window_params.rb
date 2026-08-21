# Resolves `length` and `start` into a Window value object.
module WindowParams
  extend ActiveSupport::Concern

  private

  def load_window
    @window = Window.from_params(params, today: Current.today)
  end

  def window_query(**overrides)
    @window.to_params.merge(overrides)
  end
end
