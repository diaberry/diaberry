# The two doors of Default mode: the one an AID uploads through, and the one a
# follower reads through (SPEC §5.10, §5.11). The name is internal and stays
# internal — it never appears in a view, a flash, a log line or the README.
module Beacon
  # The alphabet every token and password is drawn from. Thirty-two symbols
  # with `l`, `o`, `0` and `1` left out, so a share link read aloud or copied
  # off a screen cannot become a different link (SPEC §6.6).
  ALPHABET = "abcdefghijkmnpqrstuvwxyz23456789"
end
