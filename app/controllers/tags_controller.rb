# The tag library itself (PLAN §8.8.3). Removing a tag takes it off every day
# it was ever on, which the confirmation says out loud.
class TagsController < ApplicationController
  include ProfilePage

  def create
    tag = Tag.new(name: params.expect(tag: [ :name ])[:name])

    if tag.save
      redirect_to profile_path, notice: "\"#{tag.name}\" is in your list."
    else
      @tag_error = tag.errors.full_messages.first
      load_profile_page
      render "profile/show", status: :unprocessable_entity
    end
  end

  def destroy
    tag = Tag.find(params[:id])
    days = tag.day_tags.count
    tag.destroy!

    redirect_to profile_path,
                notice: "\"#{tag.name}\" is gone#{days.positive? ? ", and off #{helpers.pluralize(days, 'day')}" : ''}."
  end
end
