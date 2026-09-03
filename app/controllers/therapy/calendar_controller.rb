module Therapy
  # The month grid behind "It was earlier" (SPEC §8.11.3).
  #
  # Its own request, inside a lazy turbo frame, for one reason: stepping months
  # must not disturb the change sheet around it. The value the user has typed
  # and the line of why live in that form, and a navigation would take both
  # with it — so the frame navigates and the form does not.
  class CalendarController < ApplicationController
    include TherapySheet

    def show
      @picker = Therapy::DatePicker.new(params: params, today: Current.today)
      render partial: "therapy/calendar", locals: { picker: @picker }
    end
  end
end
