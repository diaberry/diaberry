# Adding and removing the people and devices that can read your glucose
# (SPEC §8.9).
class SharesController < ApplicationController
  def create
    attributes = share_params
    share, = Share.mint!(name: attributes[:name], kind: attributes[:kind],
                         icon: attributes[:icon].presence)
    share.photo.attach(attributes[:photo]) if attributes[:photo].present?

    redirect_to profile_path(panel: share.id)
  rescue ActiveRecord::RecordInvalid
    redirect_to profile_path(add: share_params[:kind]),
                alert: "Give this link a name so you can tell it apart later."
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

  def destroy
    share = Share.find(params[:id])
    name = share.name
    share.destroy

    redirect_to profile_path, notice: "#{name} is turned off."
  end

  private

  def share_params
    params.expect(share: [ :name, :kind, :icon, :photo ])
  end
end
