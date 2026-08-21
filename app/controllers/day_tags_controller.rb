# Putting tags on days. One day at a time from a cell's popover, or many at
# once from paint mode (PLAN §8.2.3, §8.2.4).
class DayTagsController < ApplicationController
  before_action :load_window
  before_action :load_days
  before_action :load_tags

  def create
    DayTag.transaction do
      @days.each do |day|
        @tags.each { |tag| DayTag.find_or_create_by!(tag: tag, day: day) }
      end
    end
    respond_with_updates
  end

  def destroy
    DayTag.where(tag: @tags, day: @days).destroy_all
    respond_with_updates
  end

  private

  def load_days
    given = Array(params[:days].presence || params[:day]).map { Window.parse_date(it) }.compact
    @days = given.uniq.select { it <= Current.today }
    head :bad_request if @days.empty?
  end

  def load_tags
    ids = Array(params[:tag_ids].presence || params[:tag_id]).compact_blank
    names = Array(params[:names].presence || params[:name]).compact_blank

    @tags = Tag.where(id: ids).to_a
    @tags += Tag.where(name: names).to_a
    @tags.uniq!
    head :bad_request if @tags.empty?
  end

  # Every surface that shows a day's tags gets refreshed; Turbo drops the
  # updates whose target is not on the page.
  def respond_with_updates
    @calendar = Diary::Calendar.for(@window)
    @cells = @days.index_with { |day| @calendar.day_cells.find { it.date == day } }
    @library = Tag.ordered.to_a
    @selected_date = Window.parse_date(params[:selected])

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_back fallback_location: diary_path(@window.to_params) }
    end
  end
end
