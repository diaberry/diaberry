module Insights
  # One day behind a claim (SPEC §8.4.2). `focus_minute` is the moment the
  # sparkline's dot marks — the peak, or the low — and nil when the claim is
  # about the whole day rather than a moment in it.
  #
  # Its own file rather than a second constant inside `evidence.rb`: the
  # autoloader finds a constant by its path, so a struct that shares a file
  # with another cannot be referenced by name until its housemate has loaded.
  SourceRow = Struct.new(:day, :label, :note, :meta, :focus_minute, :focus_value,
                         keyword_init: true)
end
