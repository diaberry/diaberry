class ProfileController < ApplicationController
  include ProfilePage

  before_action :load_profile_page

  def show
  end
end
