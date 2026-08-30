module Beacon
  # What a setup QR actually carries (SPEC §8.10).
  #
  # **The link, not the credentials.** A QR holding the address and the password
  # directly would be a working key to someone's glucose sitting on a screen,
  # readable by anyone who walks past or any camera pointed that way, and it
  # would stay one for as long as the share lived.
  #
  # A `/d/` link is spent the moment it is opened and bound to the browser that
  # opened it (§3.16), so a photograph of this code is worth nothing a few
  # minutes later. It is also shorter, which keeps the symbol small enough to
  # read at 150 px from across a kitchen.
  module QrPayload
    def self.for_share(link_url) = link_url

    # The same answer for the wizard's own QR: it opens the `/s/` page, which
    # shows the address and the password through the same reveal-once flow the
    # link does. One page to get right instead of two encodings.
    def self.for_upload(link_url) = link_url
  end
end
