# The tag library itself (SPEC §8.8.3). Removing a tag takes it off every day
# it was ever on, which the confirmation says out loud.
class TagsController < ApplicationController
  include ProfilePage

  # No flash on the way back from either of these: the chip arriving or leaving
  # is the whole answer, the page does not move for it (§8.8), and a line at the
  # top of a long page about something that happened at the bottom of it is a
  # notice nobody was going to read — a maintainer decision. Errors still speak, in
  # place, beside the field.
  def create
    tag = Tag.new(name: params.expect(tag: [ :name ])[:name])

    if tag.save
      redirect_to profile_path
    else
      @tag_error = tag.errors.full_messages.first
      load_profile_page
      render "profile/show", status: :unprocessable_entity
    end
  end

  def destroy
    Tag.find(params[:id]).destroy!

    redirect_to profile_path
  end
end
