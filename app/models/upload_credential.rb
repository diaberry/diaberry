# The one password an AID uploads with (SPEC §3.13, §6.6).
#
# One row, like `users`: Default mode has a single upload door and a single key
# to it, and a second row would mean a second key nobody could see or revoke.
# The plaintext exists for exactly as long as it takes to show it — `mint!` and
# `rotate!` return it, the page prints it once, and after that the only way back
# is a new one.
class UploadCredential < ApplicationRecord
  encrypts :sha1_form_digest
  encrypts :sha512_form_digest

  # An upload a minute is a normal loop cycle, and a write per upload would be
  # a write per cycle for a column nothing reads in real time (Device#seen!).
  SEEN_EVERY = 1.minute

  before_create :refuse_a_second_credential

  class << self
    # `claimed:` is what tells a wizard's credential from an account's. The
    # wizard mints before the account exists, so the AID can be pointed at
    # Diaberry and be uploading by the time the last question is answered
    # (SPEC §8.1); the row is pending until onboarding claims it.
    def mint!(claimed: User.exists?)
      where(claimed_at: nil).destroy_all
      retire_setup_links
      plaintext = Beacon::Secret.password
      [ create!(password: plaintext, claimed_at: (Time.current if claimed)), plaintext ]
    end

    # The sole row when the header is one of its two accepted forms, else nil.
    def authenticate(header_value)
      credential = first
      return nil if credential.nil?

      credential if Beacon::Secret.matches?(header_value,
                                            sha1_form_digest: credential.sha1_form_digest,
                                            sha512_form_digest: credential.sha512_form_digest)
    end

    # The v2 handshake carries its credential in the URL, where a person types
    # the password itself rather than the SHA-1 of it a client puts in the
    # header (SPEC §5.13). Both are accepted: anyone holding the plaintext can
    # compute the hashed form in a line, so taking it directly gives away
    # nothing that was not already given.
    def authenticate_token(offered)
      return nil if offered.blank?

      authenticate(offered) || authenticate(Digest::SHA1.hexdigest(offered.strip))
    end

    # Where an AID is told to upload: this instance's own origin, because in
    # Default mode Diaberry *is* the Nightscout the app is configured with.
    def address = Diaberry.origin

    # A setup link is the password in another form (SPEC §3.16): one minted
    # for the password that is going carries a key that no longer opens the
    # door, and the page it opens would hand a phone a dead password.
    def retire_setup_links = RevealLink.where(kind: "upload_setup").destroy_all
  end

  # The only way a password gets onto the row, and it does not get onto the row:
  # what is written is the SHA-256 of each form a client can send.
  def password=(plaintext)
    sha1, sha512 = Beacon::Secret.wire_forms(plaintext)
    self.sha1_form_digest = Beacon::Secret.digest(sha1)
    self.sha512_form_digest = Beacon::Secret.digest(sha512)
  end

  # The old password stops working the moment this returns, which is the point:
  # revoking is one tap and takes effect before the new one is on screen.
  #
  # Rotating is the account's act, so a row the wizard left pending is claimed
  # by it: a password minted for a signed-in person is theirs, and a pending
  # one would be refused at the door however fresh it was (§5.10).
  def rotate!
    plaintext = Beacon::Secret.password
    transaction do
      self.class.retire_setup_links
      update!(password: plaintext, rotated_at: Time.current, claimed_at: claimed_at || Time.current)
    end
    plaintext
  end

  def pending? = claimed_at.nil?

  def claim! = pending? && update!(claimed_at: Time.current)

  # The door turned a password down while this row existed. Stamped no more
  # than once a minute, like `saw_upload!`: a phone with the wrong password
  # knocks four times a cycle for as long as it is left to.
  def saw_refusal!
    return if last_refused_at.present? && last_refused_at > SEEN_EVERY.ago

    update_columns(last_refused_at: Time.current)
  end

  # Whether the door has turned a password down since `since` - which is what
  # the setup screen asks, with the moment the account was made (§8.1).
  def refused_since?(since) = last_refused_at.present? && last_refused_at > since

  # `device` is whatever the newest document called itself ("Trio",
  # "loop://Mia's iPhone"). A document that names no device does not erase the
  # last one that did.
  def saw_upload!(device: nil)
    # Learning the device is not the same as stamping the clock. A Trio cycle
    # posts entries first and devicestatus a second later, and only the second
    # names the device - so throttling that away meant never learning it at
    # all (seen against a real Trio, 2026-08-30).
    learned = device.present? && device != last_upload_device
    return if !learned && last_upload_at.present? && last_upload_at > SEEN_EVERY.ago

    update_columns(last_upload_at: Time.current,
                   last_upload_device: device.presence || last_upload_device)
  end

  private

  def refuse_a_second_credential
    raise ActiveRecord::RecordNotSaved, "Diaberry holds one upload password" if UploadCredential.exists?
  end
end
