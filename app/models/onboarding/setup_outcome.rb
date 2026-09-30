module Onboarding
  # What the setup screen says while the account fills up, and when it lets
  # you in (SPEC §8.1).
  #
  # The point of this screen is that **it never lies about progress**. A bar
  # that runs to a hundred while nothing is arriving would be the easiest thing
  # to build and the worst thing to see, so every state here is derived from
  # something real - what the backfill has actually covered, whether an upload
  # has actually landed - and the stalled ones say so and offer a way past.
  module SetupOutcome
    # Long enough that a phone finding its way through a settings screen is not
    # nagged, short enough that a wrong password is not left to sit (§9.1).
    QUIET_FOR = 10.minutes

    # The walk lands a week at a time, and the door opens when the second week
    # is in: the two weeks the diary opens on, complete. It has been both
    # numbers. Fourteen, until a screen that waited with nothing to show was
    # the complaint (user report: "I dont see data i need to wait on the screen with
    # nothing") — but that screen was reading a queued import as finished and
    # had no sentence for the wait, both fixed since. Seven, until landing on a
    # diary with the second week still blank was the complaint (the maintainer,
    # 2026-09-10: "it lets me in and i can see 3-5 days still not loaded"), and
    # the diary refreshes itself only once a minute, so the holes sat there.
    #
    # This counts days *asked for*, not days found: a thin or empty Nightscout
    # answers its two windows just as fast and opens just as soon. For a
    # two-week import this is the same moment as the walk finishing; a longer
    # one opens here and carries on behind you.
    ENOUGH_DAYS = Nightscout::Backfill::TARGET_DAYS

    # A walk that has answered nothing for this long is offered a way past. The
    # job publishes after every window, so a minute of silence is a Nightscout
    # taking its time over one, or one that has stopped answering — and either
    # way the person should not be the one waiting on it. Going in keeps the
    # walk running (`enter` posts nothing that stops it).
    SLOW_FOR = 1.minute

    # How long an import may go unheard-from before this screen stops calling
    # it "starting". The job writes its first progress line before it touches
    # the network, so a minute of silence means it is not running, not that
    # Nightscout is slow.
    STARTING_FOR = 1.minute

    # The design's beats, and the percentages they sit at.
    HELLO = 28
    FIRST_READING = 52
    HISTORY = 86

    # Bringing a backup across (SPEC §8.12.5): what each phase of the restore
    # says, and where on the bar it sits. The long one, the readings, carries
    # most of the bar and moves with the rows actually written; the rest are
    # short, and sit where they are until they are done.
    RESTORE_SAYS = {
      "checking" => "Reading your backup.",
      "writing" => "Putting back what you wrote.",
      "filing" => "Bringing your readings across.",
      "refiling" => "Sorting your days by your time zones.",
      "totals" => "Adding up your days.",
      "finishing" => "Nearly there."
    }.freeze
    RESTORE_FROM = { "checking" => 4, "writing" => 10, "filing" => 12, "refiling" => 84,
                     "totals" => 86, "finishing" => 98 }.freeze
    RESTORE_SPAN = { "filing" => 70, "totals" => 12 }.freeze

    Outcome = Struct.new(:outcome, :percent, :title, :sub, :note, :actions,
                         :bar_visible, :desaturate, :enter, keyword_init: true) do
      def enter? = enter
    end

    Action = Struct.new(:label, :path, :method, :primary, keyword_init: true)

    class << self
      # `can_retry` is whether the staged file is still there to try again with.
      def for(user, started_at: user.created_at, now: Time.current, can_retry: true)
        restore = Berry::Restore.progress
        return restoring(restore, now) if Berry::Restore.running?
        return restore_failed(restore, can_retry) if restore && restore[:state] == "failed"

        # The clocks below count from when the account was made. After a restore
        # that was minutes ago, and everything is quiet only because the
        # Nightscout walk it asked for has not written its first line: counting
        # from the moment the restore finished gives that line its fair minute.
        started_at = [ started_at, Time.zone.at(restore[:at]) ].max if restore && restore[:state] == "done"

        backfill = Nightscout::Backfill.progress
        importing = import_wanted?(user, backfill)
        heard = heard_something?(user, backfill)
        elapsed = now - started_at

        return nightscout_failed if backfill && backfill[:state] == "failed"
        return refused(user) if user.default_mode? && !heard && refused_since?(started_at)
        return running(user, backfill, heard, now) if importing && backfill && backfill[:state] == "running"
        # Queued and not yet heard from is the first second of every import,
        # not the end of one. Reading it as "done" opened the door 130ms after
        # the account existed and dropped the person onto an empty diary while
        # the walk ran behind them (a user report).
        return starting(user, heard) if importing && backfill.nil? && elapsed < STARTING_FOR
        return import_quiet(user) if importing && backfill.nil?
        return done(user) if importing
        return done(user) if heard

        elapsed < QUIET_FOR ? waiting(user) : no_source(user)
      end

      private

      # Real progress, from a restore that is actually moving. The bar is the
      # rows written while they are being written, and the days added up while
      # they are; when nothing has been heard for a minute it is taken away
      # rather than left running over a restore that has stopped.
      def restoring(restore, now)
        phase = restore[:phase].to_s
        return restore_slow if now.to_f - restore[:at] > SLOW_FOR

        share = restore[:total].to_i.positive? ? [ restore[:done].to_f / restore[:total], 1.0 ].min : 0.0
        percent = (RESTORE_FROM.fetch(phase, 4) + RESTORE_SPAN.fetch(phase, 0) * share).round

        Outcome.new(
          outcome: "restoring", percent: percent, bar_visible: true, desaturate: false,
          title: "Bringing your history across.",
          sub: RESTORE_SAYS.fetch(phase, RESTORE_SAYS["checking"]),
          note: nil, actions: [], enter: false
        )
      end

      # The restore carries on behind whoever goes in, and the days appear as
      # they land, so this is the same offer `import-slow` makes.
      def restore_slow
        Outcome.new(
          outcome: "restore-slow", percent: 34, bar_visible: false, desaturate: true,
          title: "Your history is taking a while.",
          sub: "Years of readings take a few minutes to put back.",
          note: "Nothing is lost by going in. It carries on behind you, and the days appear as they land.",
          actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                method: :post, primary: true) ]
        )
      end

      # What went wrong is in the restore's own words (no value from the file,
      # ever). Running it again is safe because what it wrote is replaced and
      # what it added is skipped where it is there.
      def restore_failed(restore, can_retry)
        actions = []
        actions << Action.new(label: "Try again", path: "/onboarding/restore_again", method: :post, primary: true) if can_retry
        actions << Action.new(label: "Go in without history", path: "/onboarding/enter", method: :post)

        Outcome.new(
          outcome: "restore-failed", percent: 34, bar_visible: false, desaturate: true,
          title: "Your history did not come across.",
          sub: restore[:message].presence || I18n.t("berry.restore.failed"),
          note: "Nothing you had is lost. Try again, or go in now.",
          actions: actions
        )
      end

      # "Something has actually arrived", which is a different event on each
      # path: in Default an upload landing, in Sidecar the walk finding a day.
      # The beats are about events, so they have to ask about one.
      def heard_something?(user, backfill)
        return UploadCredential.first&.last_upload_at.present? if user.default_mode?

        backfill.present? && backfill[:days].to_i.positive?
      end

      # The door has turned a password down since this screen started counting
      # - which is the one thing "nothing has arrived" must not be said over.
      # A Trio that had said *connected* was refused every five minutes while
      # this screen told the person to go and turn Upload on (2026-09-10).
      def refused_since?(started_at) = !!UploadCredential.first&.refused_since?(started_at)

      # Sidecar always imports. Default only did if they had a Nightscout to
      # copy from.
      def import_wanted?(user, backfill)
        return true unless user.default_mode?

        user.nightscout_connection.present? || backfill.present?
      end

      def nightscout_failed
        Outcome.new(
          outcome: "nightscout-failed", percent: 18, bar_visible: false, desaturate: true,
          title: "We could not reach your Nightscout.",
          sub: "The address did not answer, or the password was turned down.",
          note: "Retrying the same address will not help. Check it and the password, or go in now and add your history whenever you like.",
          actions: [
            Action.new(label: "Check the address", path: "/onboarding?step=import",
                       method: :get, primary: true),
            Action.new(label: "Go in without history", path: "/onboarding/enter", method: :post)
          ]
        )
      end

      def waiting(user)
        Outcome.new(
          outcome: "waiting", percent: 66, bar_visible: false, desaturate: false,
          title: "Still waiting on #{user.aid_name}.",
          sub: "Everything else is ready. The first reading usually lands within ten minutes.",
          note: "Nothing is lost by going in. The reading appears the moment it lands, whether you are watching or not.",
          actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                method: :post, primary: true) ]
        )
      end

      # Not "nothing has arrived": something is arriving and being turned
      # down, and the two have opposite fixes. The new password ends the setup
      # and is shown on the profile, the one place it can be (§8.8.4); the
      # other button restarts the ten minutes, the way "I turned it on" does.
      def refused(user)
        Outcome.new(
          outcome: "refused", percent: 34, bar_visible: false, desaturate: true,
          title: "The password in #{user.aid_name} is not this account's.",
          sub: "#{user.aid_name} is sending, and every upload is being turned down.",
          note: "Paste the password again exactly as Diaberry showed it, or take a new one here and put that in #{user.aid_name} instead. Your history keeps arriving either way.",
          actions: [
            Action.new(label: "Give me a new password", path: "/onboarding/new_password",
                       method: :post, primary: true),
            Action.new(label: "I fixed it", path: "/onboarding/recheck", method: :post)
          ]
        )
      end

      def no_source(user)
        Outcome.new(
          outcome: "no-source", percent: 34, bar_visible: false, desaturate: true,
          title: "#{user.aid_name} has not sent us anything yet.",
          sub: "We are listening, but nothing has arrived.",
          note: "#{Onboarding.where_and_what(user.aid_app)} We pick it up the second it starts sending.",
          actions: [
            Action.new(label: "I turned it on", path: "/onboarding/recheck",
                       method: :post, primary: true),
            Action.new(label: "Set this up later", path: "/onboarding/enter", method: :post)
          ]
        )
      end

      # The job is queued and has not written its first line. The bar sits
      # where the walk will pick it up, below the first beat, so nothing is
      # claimed that has not happened.
      def starting(user, heard)
        Outcome.new(
          outcome: "ok", percent: heard ? FIRST_READING : 8, bar_visible: true, desaturate: false,
          title: "Doing a little magic in the background.",
          sub: heard ? "Your first reading is in." : "Saying hello to #{import_source(user)}.",
          note: nil, actions: [], enter: false
        )
      end

      # A minute on and still nothing: the import is not running. Not a
      # refusal — the address was probed and answered — so the way past keeps
      # the connection, and the regular sync picks the history up from inside.
      def import_quiet(user)
        Outcome.new(
          outcome: "import-quiet", percent: 34, bar_visible: false, desaturate: true,
          title: "Your history has not started arriving.",
          sub: "We asked #{import_source(user)} for it, and nothing has come back yet.",
          note: "Nothing is lost by going in. Diaberry keeps asking, and the readings appear the moment they land.",
          actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                method: :post, primary: true) ]
        )
      end

      def import_source(user) = user.default_mode? ? user.aid_name : "your Nightscout"

      def running(user, backfill, heard, now)
        days = backfill[:days].to_i
        return import_slow(user, days) if slow?(backfill, now) && days < ENOUGH_DAYS

        target = [ backfill[:target].to_i, 1 ].max
        share = [ days.to_f / target, 1.0 ].min
        # Real progress, mapped onto the design's beats. Nothing having arrived
        # yet keeps it below the first boundary, so the screen cannot say a
        # reading is in before one is.
        percent = if heard
          (FIRST_READING + 34 * share).round
        else
          (HELLO * share).round.clamp(0, HELLO - 1)
        end

        Outcome.new(
          outcome: "ok", percent: percent, bar_visible: true, desaturate: false,
          title: "Doing a little magic in the background.",
          sub: beat(user, percent, backfill, heard),
          note: nil, actions: [],
          enter: days >= ENOUGH_DAYS
        )
      end

      # Published, so the record carries a time; an older progress line without
      # one is taken as fresh rather than as stalled.
      def slow?(backfill, now)
        at = backfill[:updated_at]
        at.present? && now - at > SLOW_FOR
      end

      # Running, and nothing new for a minute. Not a refusal and not a failure —
      # the walk is still the job's to finish — so the bar goes (it would be
      # describing something that is not moving) and the door is offered rather
      # than opened. The sentence has to be true of a slow Nightscout as well
      # as a stuck one, because from here they look the same.
      def import_slow(user, days)
        Outcome.new(
          outcome: "import-slow", percent: 34, bar_visible: false, desaturate: true,
          title: "Your history is taking a while.",
          sub: days.positive? ? "The first days are in. The next week has not landed yet." :
                                "We asked #{import_source(user)} for it, and nothing has come back yet.",
          note: "Nothing is lost by going in. The import carries on behind you, and the days appear as they land.",
          actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                method: :post, primary: true) ]
        )
      end

      def done(user)
        Outcome.new(outcome: "ok", percent: 100, bar_visible: true, desaturate: false,
                    title: "Doing a little magic in the background.",
                    sub: "Settling everything into place.", note: nil, actions: [],
                    enter: true)
      end

      def beat(user, percent, backfill, heard)
        # Each beat is a claim about something that happened, so it waits until
        # that thing has.
        return "Saying hello to #{import_source(user)}." unless heard
        return "Your first reading is in." if percent < FIRST_READING + 12
        return "Bringing #{history(backfill)} across." if percent < HISTORY

        everything?(backfill) ? "The older years will keep arriving after you are inside."
                              : "Settling everything into place."
      end

      def history(backfill)
        case backfill[:target].to_i
        when ..14 then "your last two weeks"
        when 15..90 then "your last three months"
        else "your history, most recent first"
        end
      end

      def everything?(backfill) = backfill[:target].to_i >= Nightscout::Backfill::EVERYTHING
    end
  end
end
