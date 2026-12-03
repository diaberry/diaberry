module Onboarding
  # What the setup screen says while the account fills up, and when it lets
  # you in (SPEC §8.1).
  #
  # The point of this screen is that **it never lies about progress**. A screen
  # that looks busy while nothing is arriving would be the easiest thing to
  # build and the worst thing to see, so every state here is derived from
  # something real - what the backfill has actually covered, whether an upload
  # has actually landed - and the stalled ones say so and offer a way past.
  #
  # **A title, at most one sentence under it, then buttons.** There is no third
  # text block, and no figure that claims how far along anything is: the days
  # filling in (`SetupGrid`) are the progress.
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
    # diary with the second week still blank was the complaint (user report,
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

    # Steady for the whole of a load, with three dots after it: people do not
    # know yet what a diary is, so the title names the product, and the steps
    # live in the sentence under it.
    TITLE = "Setting up your Diaberry".freeze

    # What the browser swaps in once every day has appeared (`setup_controller.js`).
    READY = "Your Diaberry is ready.".freeze

    # `stalled`: nothing is moving, so nothing on the screen may look as though
    # it is. `pulse`: the days still to come breathe. `loading`: the title is
    # the steady one and carries its dots. `ending`: nil, or the `title` and
    # `sub` the browser fades in at the end; computed only when the door is open.
    Outcome = Struct.new(:outcome, :title, :sub, :actions, :stalled, :pulse, :loading, :ending, :enter,
                         keyword_init: true) do
      def enter? = !!enter
      def stalled? = !!stalled
      def pulse? = !!pulse
      def loading? = !!loading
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
        restored = restore.present? && restore[:state] == "done"
        started_at = [ started_at, Time.zone.at(restore[:at]) ].max if restored

        backfill = Nightscout::Backfill.progress
        importing = import_wanted?(user, backfill)
        heard = heard_something?(user, backfill)
        elapsed = now - started_at

        return nightscout_failed if backfill && backfill[:state] == "failed"
        return import_paused if backfill && backfill[:state] == "waiting"
        return refused(user) if user.default_mode? && !heard && refused_since?(started_at)
        return running(user, backfill, heard, now, restored) if importing && backfill && backfill[:state] == "running"
        # Queued and not yet heard from is the first second of every import,
        # not the end of one. Reading it as "done" opened the door 130ms after
        # the account existed and dropped the person onto an empty diary while
        # the walk ran behind them (a user report).
        return starting(user, heard) if importing && backfill.nil? && elapsed < STARTING_FOR
        return import_quiet(user) if importing && backfill.nil?
        return done(user, backfill, restored) if importing
        return done(user, backfill, restored) if heard

        elapsed < QUIET_FOR ? waiting(user) : no_source(user)
      end

      # Sidecar always imports. Default only did if they had a Nightscout to
      # copy from. Public because the grid draws a different calendar for an
      # account with nothing coming (`SetupGrid`), and two copies of this rule
      # would be two places to forget.
      def import_wanted?(user, backfill)
        return true unless user.default_mode?

        user.nightscout_connection.present? || backfill.present?
      end

      private

      def build(name, title:, sub:, actions: [], stalled: false, pulse: false, loading: false, ending: nil, enter: false)
        Outcome.new(outcome: name, title: title, sub: sub, actions: actions, stalled: stalled,
                    pulse: pulse, loading: loading, ending: ending, enter: enter)
      end

      # A restore that is actually moving, in the words of its own phase. The
      # days fill in at the end, when they are added up; when nothing has been
      # heard for a minute the breathing stops rather than going on over a
      # restore that has stopped.
      def restoring(restore, now)
        return restore_slow if Berry::Beats.quiet?(restore, now)

        build("restoring", title: TITLE, sub: Berry::Beats.sentence(restore), pulse: true, loading: true)
      end

      # The restore carries on behind whoever goes in, and the days appear as
      # they land, so this is the same offer `import-slow` makes.
      def restore_slow
        build("restore-slow", title: "Your history is taking a while.", stalled: true,
              sub: "Years of readings take a few minutes to put back. Go in now and it carries on behind you.",
              actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                    method: :post, primary: true) ])
      end

      # What went wrong is in the restore's own words (no value from the file,
      # ever), and those words already say it is safe to try again. Running it
      # again is safe because what it wrote is replaced and what it added is
      # skipped where it is there.
      def restore_failed(restore, can_retry)
        actions = []
        actions << Action.new(label: "Try again", path: "/onboarding/restore_again", method: :post, primary: true) if can_retry
        actions << Action.new(label: "Go in without history", path: "/onboarding/enter", method: :post)

        build("restore-failed", title: "Your history did not come across.", stalled: true,
              sub: restore[:message].presence || I18n.t("berry.restore.failed"), actions: actions)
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

      def nightscout_failed
        build("nightscout-failed", title: "We could not reach your Nightscout.", stalled: true,
              sub: "Check the address and password, or go in now and add your history later.",
              actions: [
                Action.new(label: "Check the address", path: "/onboarding?step=import",
                           method: :get, primary: true),
                Action.new(label: "Go in without history", path: "/onboarding/enter", method: :post)
              ])
      end

      # The walk could not get an answer and has a try queued, so nothing has
      # given up and nothing may say it could not reach Nightscout. Not a
      # refusal and not a failure, and nothing is moving, so nothing breathes
      # and the door is offered rather than opened. Tries follow for three days
      # (`BackfillJob::RESUME_AFTER`); this is what the screen says until they
      # are used up, and then it is `nightscout-failed`.
      def import_paused
        build("import-paused", title: "Your Nightscout is not answering.", stalled: true,
              sub: "Diaberry will try again on its own. Go in now and your history will appear as it lands.",
              actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                    method: :post, primary: true),
                         Action.new(label: "Try now", path: "/nightscout_connection/try_now",
                                    method: :post) ])
      end

      def waiting(user)
        build("waiting", title: "Still waiting on #{user.aid_name}.", pulse: true,
              sub: "The first reading usually lands within ten minutes. Nothing is lost by going in.",
              actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                    method: :post, primary: true) ])
      end

      # Not "nothing has arrived": something is arriving and being turned
      # down, and the two have opposite fixes. The new password ends the setup
      # and is shown on the profile, the one place it can be (§8.8.4); the
      # other button restarts the ten minutes, the way "I turned it on" does.
      def refused(user)
        build("refused", title: "The password in #{user.aid_name} is not this account's.", stalled: true,
              sub: "#{user.aid_name} is sending, but every upload is turned down. Paste the password " \
                   "again exactly as Diaberry showed it, or take a new one.",
              actions: [
                Action.new(label: "Give me a new password", path: "/onboarding/new_password",
                           method: :post, primary: true),
                Action.new(label: "I fixed it", path: "/onboarding/recheck", method: :post)
              ])
      end

      def no_source(user)
        build("no-source", title: "#{user.aid_name} has not sent us anything yet.", stalled: true,
              sub: Onboarding.where_and_what(user.aid_app),
              actions: [
                Action.new(label: "I turned it on", path: "/onboarding/recheck",
                           method: :post, primary: true),
                Action.new(label: "Set this up later", path: "/onboarding/enter", method: :post)
              ])
      end

      # The job is queued and has not written its first line, so nothing is
      # claimed that has not happened.
      def starting(user, heard)
        build("ok", title: TITLE, pulse: true, loading: true,
              sub: heard ? "Your first reading is in." : "Saying hello to #{import_source(user)}.")
      end

      # A minute on and still nothing: the import is not running. Not a
      # refusal — the address was probed and answered — so the way past keeps
      # the connection, and the regular sync picks the history up from inside.
      def import_quiet(user)
        build("import-quiet", title: "Your history has not started arriving.", stalled: true,
              sub: "We asked #{import_source(user)} for it and nothing has come back yet. " \
                   "Go in now: Diaberry keeps asking.",
              actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                    method: :post, primary: true) ])
      end

      def import_source(user) = user.default_mode? ? user.aid_name : "your Nightscout"

      def running(user, backfill, heard, now, restored)
        days = backfill[:days].to_i
        return import_slow(user, days) if slow?(backfill, now) && days < ENOUGH_DAYS

        enter = days >= ENOUGH_DAYS
        build("ok", title: TITLE, sub: beat(user, backfill, heard), loading: true, pulse: !enter, enter: enter,
              ending: (ending(user, backfill, restored) if enter))
      end

      # Published, so the record carries a time; an older progress line without
      # one is taken as fresh rather than as stalled.
      def slow?(backfill, now)
        at = backfill[:updated_at]
        at.present? && now - at > SLOW_FOR
      end

      # Running, and nothing new for a minute. Not a refusal and not a failure —
      # the walk is still the job's to finish — so the breathing stops (it would
      # be describing something that is not moving) and the door is offered
      # rather than opened. The sentence has to be true of a slow Nightscout as
      # well as a stuck one, because from here they look the same.
      def import_slow(user, days)
        sub = if days.positive?
          "The first days are in. Go in now and the rest will appear as it lands."
        else
          "#{import_source(user).upcase_first} has not answered yet. Go in now and your history will appear as it lands."
        end

        build("import-slow", title: "Your history is taking a while.", stalled: true, sub: sub,
              actions: [ Action.new(label: "Enter Diaberry", path: "/onboarding/enter",
                                    method: :post, primary: true) ])
      end

      def done(user, backfill, restored)
        build("ok", title: TITLE, sub: "Settling everything into place.", loading: true, enter: true,
              ending: ending(user, backfill, restored))
      end

      def beat(user, backfill, heard)
        # Each beat is a claim about something that happened, so it waits until
        # that thing has.
        return "Saying hello to #{import_source(user)}." unless heard

        target = [ backfill[:target].to_i, 1 ].max
        share = [ backfill[:days].to_f / target, 1.0 ].min
        return "Your first reading is in." if 34 * share < 12
        return "Bringing #{history(backfill)} across." if share < 1

        "Settling everything into place."
      end

      def history(backfill)
        case backfill[:target].to_i
        when ..14 then "your last two weeks"
        when 15..90 then "your last three months"
        else "your history, most recent first"
        end
      end

      def everything?(backfill) = backfill[:target].to_i >= Nightscout::Backfill::EVERYTHING

      # What the browser fades in when every day has appeared. Whatever is
      # still to come is said here and nowhere else: the beat above would have
      # had to claim it before the door opened.
      def ending(user, backfill, restored)
        { title: READY, sub: ending_sub(user, backfill, restored) }
      end

      def ending_sub(user, backfill, restored)
        unless import_wanted?(user, backfill)
          # The days fill from the app as they are lived. A backup that has just
          # been put back is already a diary, and needs no promise.
          return restored ? nil : "It fills from #{user.aid_name} as the day goes."
        end

        if backfill[:state] == "done"
          return DayStat.with_readings.exists? ? nil : "Nothing to bring across yet. It fills as readings arrive."
        end

        if everything?(backfill)
          "Your older years keep arriving behind you."
        elsif backfill[:target].to_i > ENOUGH_DAYS
          "Your older months keep arriving behind you."
        end
      end
    end
  end
end
