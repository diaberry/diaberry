# The sheet every Therapy surface works on, and the one gate they all share:
# without an AID app there is no app to keep a sheet for, and no tab either
# (SPEC §8.11).
module TherapySheet
  extend ActiveSupport::Concern

  included do
    before_action :load_window
    before_action :require_an_aid_app
    before_action :load_sheet
  end

  private

  def require_an_aid_app
    redirect_to diary_path(@window.to_params) if Current.user&.aid_app.blank?
  end

  def load_sheet
    @sheet = Therapy::Sheet.current
  end
end
