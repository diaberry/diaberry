# Resolves `length` and `start` into a Window value object.
module WindowParams
  extend ActiveSupport::Concern

  private

  def load_window
    @window = Window.from_params(params, today: Current.today)
  end

  # Every screen that shows the period control can open its dialog, so every one
  # of them needs the picker behind it.
  def load_period
    @period = Diary::PeriodPicker.new(@window, params: params, today: Current.today)
  end

  def window_query(**overrides)
    @window.to_params.merge(overrides)
  end
end
