# Minting and checking the credentials of Default mode (SPEC §6.6).
#
# Two shapes come out of here. A **token** is 16 characters, 80 bits, and is
# the whole of a share address: `/b/<token>` is both where the data is and the
# permission to read it. A **password** is three groups of four, 60 bits, and
# is what an AID puts in its Nightscout secret field — shorter because a person
# types it on a phone, and still well above the twelve characters Nightscout
# itself insists on.
#
# What a client actually sends is never the password: both Trio and Loop send
# `SHA1_hex(password)` in the `api-secret` header, and Nightscout also accepts
# `SHA512_hex(password)`. Those two forms are the passwords as far as this
# server is concerned, so each is hashed again with SHA-256 before it is
# stored — a stolen database cannot then be replayed as a header.
module Beacon
  module Secret
    class << self
      def token(length = 16)
        Array.new(length) { ALPHABET[SecureRandom.random_number(ALPHABET.length)] }.join
      end

      def password = Array.new(3) { token(4) }.join("-")

      def digest(value) = Digest::SHA256.hexdigest(value)

      # The two forms a client may put in the header, for the password we just
      # minted. Only their digests are kept.
      def wire_forms(password) = [ Digest::SHA1.hexdigest(password), Digest::SHA512.hexdigest(password) ]

      # Nightscout compares the SHA-1 form case-insensitively, so we do too.
      # Constant-time on both digests, and both are always compared, so the
      # answer takes the same time whichever form arrived and whichever failed.
      def matches?(header_value, sha1_form_digest:, sha512_form_digest:)
        return false if header_value.blank?

        sent = digest(header_value.strip.downcase)
        sha1 = ActiveSupport::SecurityUtils.secure_compare(sent, sha1_form_digest.to_s)
        sha512 = ActiveSupport::SecurityUtils.secure_compare(sent, sha512_form_digest.to_s)
        sha1 || sha512
      end
    end
  end
end
