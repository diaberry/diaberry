# Ignore, on a pattern row (SPEC §8.4.2). Nothing is deleted: the rule keeps
# running and says so again in three months if it is still true.
class PatternMutesController < ApplicationController
  def create
    PatternMute.ignore!(params[:rule], params[:subject].to_s)
    redirect_to patterns_path(back_params)
  end

  private

  # The row is gone, so nothing is left to keep open — everything else about
  # the view survives the press.
  def back_params
    params.permit(:length, :start, :mode, :more, hide: [], dows: []).to_h.compact_blank
  end
end
