class SessionsController < ApplicationController
  layout "plain"

  allow_without_session

  def new
    redirect_to onboarding_path and return if User.none?
  end
end
