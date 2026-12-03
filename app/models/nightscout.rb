# Everything that talks to a Nightscout instance. The errors live here rather
# than inside client.rb so that autoloading resolves them on their own —
# nothing has to have touched Nightscout::Client first.
module Nightscout
  Error = Class.new(StandardError)

  # What is worth asking again. Marks the errors that say nothing about the
  # request itself: it may well be answered a moment later, or an hour. The
  # history import asks again for these and for nothing else (SPEC §5.4); a
  # wrong secret, a missing path or a body that cannot be read stay what they
  # are however often they are asked.
  Transient = Module.new

  # The URL and secret do not agree with each other.
  Unauthorized = Class.new(Error)

  # The address did not answer: DNS, refused, timed out, TLS.
  Unreachable = Class.new(Error) { include Transient }

  # It answered, but not with something Diaberry can read.
  BadResponse = Class.new(Error)

  # It answered, but could not give an answer just then: a 5xx, a 429, or a
  # 200 whose body is not JSON — a gateway's page, a truncated reply. Still a
  # BadResponse, so every caller that only asks "did it work" is unchanged.
  Unavailable = Class.new(BadResponse) { include Transient }

  # It answered 404: there is nothing at that path. A BadResponse still, so
  # every caller that treats "no" as "no" is unchanged, but a distinct one,
  # because for a collection an instance has switched off that *is* the answer —
  # unlike a timeout or a 500, which say nothing about what the collection holds
  # (SPEC §5.5, on-board samples).
  NotFound = Class.new(BadResponse)
end
