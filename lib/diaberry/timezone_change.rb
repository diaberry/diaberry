module Diaberry
  # "It was wrong from the start": the home zone was never right, so every day
  # under it is filed again in the new one (SPEC §3.4, §3.23, D18). Rare,
  # deliberate, console-only; `bin/rails 'diaberry:timezone[Europe/Oslo]'`
  # is the way in. Trips and moves are what the Profile window is for.
  #
  # A home edit: the current home changes zone (`users.timezone` and the
  # latest home row, one fact written twice), and `Zones::Refile` files the
  # stretch that home covers — back to the very first reading for someone who
  # never moved. Earlier homes, and trips, stay as they were. Only `day` and
  # `day_stats` change; no reading's time is touched.
  class TimezoneChange
    def initialize(timezone, user: User.sole_user, out: $stdout)
      @zone = ActiveSupport::TimeZone[timezone.to_s]
      @timezone = timezone.to_s
      @user = user
      @out = out
    end

    def run
      raise ArgumentError, "#{@timezone.inspect} is not an IANA timezone name." if @zone.nil?
      raise ArgumentError, "There is no account yet." if @user.nil?
      return say("Already on #{@timezone}; nothing to do.") if @user.timezone == @timezone

      home = ZonePeriod.homes.to_a.max_by { it.starts_at || Time.at(0) }
      @user.update!(timezone: @timezone)

      first, last = stretch(home&.starts_at)
      if first
        refile = Zones::Refile.new(first, last, user: @user)
        days = refile.run
        Zones::Refile::TABLES.each_key do |model|
          say "#{model.table_name}: #{refile.moved[model.table_name]} rows moved to a different day."
        end
        say "day_stats: #{days.length} days rebuilt."
      end
      say "Done. The diary now lives in #{@timezone}."
      true
    end

    private

    def say(line) = @out.puts(line)

    # From the home's own start — nil for someone who never moved, so from
    # the first thing stored — to the last thing stored, or now.
    def stretch(from)
      times = Zones::Refile::TABLES.flat_map { |model, column| [ model.minimum(column), model.maximum(column) ] }.compact
      return [ nil, nil ] if times.empty?

      [ from || times.min, [ times.max, Time.current ].max ]
    end
  end
end
