# Everything that talks to a Nightscout instance. The errors live here rather
# than inside client.rb so that autoloading resolves them on their own —
# nothing has to have touched Nightscout::Client first.
module Nightscout
  Error = Class.new(StandardError)

  # The URL and secret do not agree with each other.
  Unauthorized = Class.new(Error)

  # The address did not answer: DNS, refused, timed out, TLS.
  Unreachable = Class.new(Error)

  # It answered, but not with something Diaberry can read.
  BadResponse = Class.new(Error)
end
