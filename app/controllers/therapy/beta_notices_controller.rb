module Therapy
  # The Close on the beta notice (SPEC §8.11.9). One action: it marks the notice
  # closed on this sheet and sends the reader back to where they were, open
  # section and all. Closing it twice, or on a sheet that never had one, does
  # nothing.
  class BetaNoticesController < ApplicationController
    include TherapySheet

    def destroy
      BetaNotice.new(@sheet).close!
      redirect_back_or_to therapy_path(@window.to_params), status: :see_other
    end
  end
end
