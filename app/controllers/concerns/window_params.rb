# Resolves `length` and `start` into a Window value object.
module WindowParams
  extend ActiveSupport::Concern

  private

  def load_window
    @window = Window.from_params(params, today: Current.today, default_length: default_length)
  end

  # A screen that wants a different fallback than the fortnight overrides this.
  def default_length = Window::DEFAULT_LENGTH

  # Every screen that shows the period control can open its dialog, so every one
  # of them needs the picker behind it.
  def load_period
    @period = Diary::PeriodPicker.new(@window, params: params, today: Current.today)
  end
end
