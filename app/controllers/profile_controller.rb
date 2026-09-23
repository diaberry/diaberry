class ProfileController < ApplicationController
  include ProfilePage

  before_action :load_profile_page

  def show
  end

  # Every section of the profile submits here; each one sends only its own
  # fields (SPEC §8.8).
  def update
    return remove_avatar if params.dig(:user, :remove_avatar).present?

    attributes = profile_params
    return refuse if @profile_error.present?

    # Captured before the write: the Therapy sheet's log needs to say which app
    # was left behind, and `previous_changes` is not read until after.
    was_running = Current.user.aid_app

    if Current.user.update(attributes)
      # Switching app keeps the old sheet and its log, and writes one line in
      # the new one (SPEC §8.11.8). Nothing is migrated between them.
      Therapy::Sheet.switch!(from: was_running, to: Current.user.aid_app)
      # Buckets are mg/dL-canonical, so a unit change costs nothing. A range
      # change makes every aggregate stale.
      RecomputeDayStatsJob.perform_later if range_changed?
      redirect_to profile_path(manage: params[:manage].presence), **said
    else
      @profile_error = Current.user.errors.full_messages.first
      Current.user.reload
      refuse
    end
  end

  private

  # Taking the photo off is not an attribute to write but a thing to delete, so
  # it never reaches `update`. The initials circle is what the page falls back
  # to, which is what it drew before a photo was ever chosen.
  def remove_avatar
    Current.user.avatar.purge
    redirect_to profile_path, notice: "Your photo is removed."
  end

  def refuse
    load_profile_page
    render :show, status: :unprocessable_entity
  end

  def profile_params
    permitted = params.expect(user: [ :name, :units, :clock,
                                      :avatar, :low_display, :high_display,
                                      :dob_day, :dob_month, :dob_year,
                                      :dx_day, :dx_month, :dx_year, :reset_range,
                                      :count_carbs, :aid_app, :remove_avatar ])
    attributes = permitted.slice(:name, :units, :clock, :avatar, :aid_app).to_h.compact_blank
    if attributes[:avatar].respond_to?(:open)
      attributes[:avatar] = downscaled(attributes[:avatar])
    end
    # "0" is the whole point of this one, and compact_blank would keep it while
    # slice(:count_carbs) on an absent key would write a nil and un-pin the
    # choice. Only ever set it when the toggle actually sent something.
    attributes[:count_carbs] = permitted[:count_carbs] if permitted.key?(:count_carbs)
    attributes.merge(date_of_birth_attribute(permitted))
              .merge(diagnosed_on_attribute(permitted))
              .merge(range_attributes(permitted))
  end

  # What gets stored is the small square, not the twelve megapixels a phone
  # sends. A machine without libvips keeps the original and the size validation
  # is what answers for it.
  def downscaled(file)
    small = Avatar.downscale(file.open)
    return file if small.nil?

    { io: small, filename: "avatar.jpg", content_type: "image/jpeg" }
  end

  def date_of_birth_attribute(permitted)
    return {} unless permitted.key?(:dob_day)

    parts = [ permitted[:dob_year], permitted[:dob_month], permitted[:dob_day] ].map(&:presence)
    return { date_of_birth: nil } if parts.any?(&:nil?)

    { date_of_birth: Date.new(*parts.map(&:to_i)) }
  rescue Date::Error
    @profile_error = "That is not a date. Check the day, month and year."
    {}
  end

  # The same shape as the date of birth: three fields, all or nothing, and a
  # date that will not parse is a message rather than a crash.
  def diagnosed_on_attribute(permitted)
    return {} unless permitted.key?(:dx_day)

    parts = [ permitted[:dx_year], permitted[:dx_month], permitted[:dx_day] ].map(&:presence)
    return { diagnosed_on: nil } if parts.any?(&:nil?)

    { diagnosed_on: Date.new(*parts.map(&:to_i)) }
  rescue Date::Error
    @profile_error = "That is not a date. Check the day, month and year."
    {}
  end

  # The range is typed in the user's own unit and stored as mg/dL.
  def range_attributes(permitted)
    return { low_mgdl: 70.0, high_mgdl: 180.0 } if permitted[:reset_range].present?

    units = permitted[:units].presence || Current.user.units
    out = {}
    if permitted[:low_display].present?
      out[:low_mgdl] = Glucose::Units.range_to_mgdl(permitted[:low_display], units: units)
    end
    if permitted[:high_display].present?
      out[:high_mgdl] = Glucose::Units.range_to_mgdl(permitted[:high_display], units: units)
    end
    out
  end

  def range_changed?
    Current.user.previous_changes.key?("low_mgdl") || Current.user.previous_changes.key?("high_mgdl")
  end

  # Where the sentence goes. A section that answers inside its own frame — the
  # AID chips, in "Where my data comes from" — cannot show a page-level flash,
  # because a frame render discards everything outside its frame; so that one
  # speaks in the panel it was pressed in (§8.8.4).
  def said
    return { flash: { source_note: notice_for } } if params[:manage].present?

    { notice: notice_for }
  end

  def notice_for
    changed = Current.user.previous_changes.keys
    return "Your range is saved. Your numbers are being worked out again." if range_changed?
    return "Now showing #{Glucose::Units.label(Current.user.units)}." if changed.include?("units")
    return "Now showing #{Current.user.clock == Clock::H24 ? 24 : 12}-hour times." if changed.include?("clock")
    if changed.include?("count_carbs")
      return Current.user.counts_carbs? ? "Now counting carbohydrates." : "Carbohydrates are hidden."
    end
    # Its own sentence, because switching app is the one change here that opens
    # a whole page the user has not seen (SPEC §8.11.8).
    if changed.include?("aid_app")
      return "Now set up for #{Current.user.aid_label}. Your old Therapy sheet is kept."
    end
    "Saved."
  end
end
