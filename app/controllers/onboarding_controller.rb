class OnboardingController < ApplicationController
  layout "plain"

  allow_without_account
  before_action :refuse_once_an_account_exists

  def show
  end

  private

  # Onboarding is unreachable the moment an account exists (PLAN §6.1).
  def refuse_once_an_account_exists
    raise ActionController::RoutingError, "Not Found" if User.exists?
  end
end
