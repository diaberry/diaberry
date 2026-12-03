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

  # It answered 404: there is nothing at that path. A BadResponse still, so
  # every caller that treats "no" as "no" is unchanged, but a distinct one,
  # because for a collection an instance has switched off that *is* the answer —
  # unlike a timeout or a 500, which say nothing about what the collection holds
  # (SPEC §5.5, on-board samples).
  NotFound = Class.new(BadResponse)
end
