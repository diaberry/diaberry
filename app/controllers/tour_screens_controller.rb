# The saved screens the tour plays on, handed over like files (SPEC §8.13). The
# tour's iframe asks for one; it reads nothing of the person's, writes nothing,
# and is the same bytes for everyone who shows readings the same way.
#
# It is the one page in the app that may be framed, and the one that can do
# least: it answers with a policy that forbids every form and every request,
# so a button the tour forgot to fake cannot reach the server, whatever it
# does. Everything else about the policy is the app's own.
class TourScreensController < ApplicationController
  layout "tour_stage"

  content_security_policy do |policy|
    policy.form_action :none
    policy.connect_src :none
    policy.frame_ancestors :self
  end

  def show
    return head :not_found unless Tour::Screens::NAMES.include?(params[:name])

    render template: Tour::Screens.template(params[:name], user: Current.user)
  end
end
