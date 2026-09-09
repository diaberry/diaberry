# Adding and removing the people and devices that can read your glucose
# (SPEC §8.9).
class SharesController < ApplicationController
  include ProfilePage

  def create
    attributes = share_params
    share, = Share.mint!(name: attributes[:name], kind: attributes[:kind],
                         icon: attributes[:icon].presence)
    share.photo.attach(attributes[:photo]) if attributes[:photo].present?

    redirect_to profile_path(panel: share.id)
  rescue ActiveRecord::RecordInvalid
    # In place, beside the field, the way the tag library answers (§8.8.3): the
    # composer submits inside the sharing frame, and a flash line at the top of
    # the page is both dropped by the frame render and not where the person is
    # looking. The submit button is disabled until the name has text, so this is
    # the no-JavaScript path.
    @share_error = "Give this link a name so you can tell it apart later."
    @composing = share_params[:kind].presence_in(Share::KINDS)
    load_profile_page
    render "profile/show", status: :unprocessable_entity
  end

  # "Make a new invite": the same row back to waiting with a fresh link, rather
  # than a second row. The person is the same person.
  def invite
    share = Share.find(params[:id])
    share.reinvite!

    redirect_to profile_path(panel: share.id)
  end

  # One live setup link per share: opening the view again reuses the one nobody
  # has opened yet, and mints a fresh one once the old has been spent.
  def setup_link
    share = Share.find(params[:id])
    existing = share.reveal_links.find_by(kind: "share_setup")
    if existing.nil? || existing.revealed? || existing.expired?
      existing&.destroy
      RevealLink.mint!(kind: "share_setup", share: share)
    end

    redirect_to profile_path(panel: share.id, setup: "qr")
  end

  # No notice: the row is gone, which is the whole answer, and the section
  # answers inside its own frame — so a line at the top of a long page about
  # something that happened at the bottom of it was both unreadable and
  # discarded by the frame render (the tag library's ruling, §8.8.3).
  def destroy
    Share.find(params[:id]).destroy

    redirect_to profile_path
  end

  private

  def share_params
    params.expect(share: [ :name, :kind, :icon, :photo ])
  end
end
