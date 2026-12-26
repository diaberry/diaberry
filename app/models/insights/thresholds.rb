module Insights
  # Every number a pattern, a card or a verdict is decided by, in one place
  # (SPEC §9). A rule that hides a constant in its own body is a rule nobody
  # can tune, and a threshold nobody can find is a threshold nobody trusts.
  module Thresholds
    # ---- The TLDR card (SPEC §8.4.1) -----------------------------------
    TLDR_TIR = 3.0            # points of time in range
    TLDR_LOW = 2.0            # points of time low (very low + low)
    CANT_SAY_SENSOR = 70.0    # sensor wear under this: the card says so instead
    CANT_SAY_DAYS   = 7       # days with data under this: the same
    BAR_DELTA_SHOWN = 1.0     # a bar delta under this shows a dash
    # The usual clinic goals for time spent low, in whole percent. The grey line
    # speaks when a share, rounded the way the sentence prints it, is over them,
    # and the sentence quotes these same numbers, so the rule and the words
    # cannot drift.
    TLDR_LOW_GOAL  = 4        # time low (under the person's low limit)
    TLDR_VLOW_GOAL = 1        # time very low (under 3.0 mmol/L, 54 mg/dL)
    # The longest "This period includes ..." sentence that takes two lines on
    # the narrowest card, measured at 300px. Past it the notes line gives up
    # its names, then its dates (`Insights::PeriodNotes`).
    NOTES_MAX_CHARS = 76

    # ---- Experiments (SPEC §8.4.3) -------------------------------------
    VERDICT_POINTS    = 3.0   # points of time in range worth calling a change
    VERDICT_LEVEL     = 0.90  # the bootstrap interval's confidence
    VERDICT_RESAMPLES = 2_000
    VALID_DAY_COVERAGE = 70.0 # a day counts when the window's coverage is at least this…
    VALID_DAY_SHARE    = 0.6  # …and at least this share of the run's days must count
    COLLISION_DAYS     = 7    # two changes this close cannot be told apart
    RUNNING_SOFT_LIMIT = 3
    RUN_LENGTHS = [ 7, 14, 30, 90 ].freeze

    # ---- Ignore (SPEC §8.4.2) ------------------------------------------
    MUTE_DAYS       = 90
    MUTE_AGAIN_DAYS = 365

    # ---- Sources (SPEC §8.4.2) -----------------------------------------
    HIGH_WINDOW_SHARE = 0.25  # a day runs high when this share of the window is above range
    SPARK_POINTS      = 40
    SOURCES_SHOWN     = 3

    # ---- The hardest weekday (SPEC §9 rule 4) --------------------------
    # The lowest of seven averages is always somebody. Over a fortnight a week
    # of identical days still had a "hardest" one 87 times in a hundred.
    WEEKDAY_PERIOD_DAYS = 84   # twelve weeks, or nothing is said about a weekday
    WEEKDAY_MIN_DAYS    = 9    # that weekday, with readings, this many times
    WEEKDAY_GAP         = 10.0 # points under the average of the other weekdays
    WEEKDAY_SHARE       = 0.75 # of its days that were under that average themselves

    # ---- Bedtime and night lows (SPEC §9 rule 22) ----------------------
    BEDTIME_MINUTE   = 23 * 60
    BEDTIME_NEAR     = 30     # minutes either side a reading can speak for it
    BEDTIME_NIGHTS   = 5      # nights on each side of the line
    BEDTIME_LOWS     = 3      # of the lower ones that went low
    BEDTIME_TIMES    = 2.0    # times as often as the higher ones…
    BEDTIME_GAP      = 0.25   # …and this much more of them
    BEDTIME_COVERAGE = 70.0   # of the hours to six, or the night is not judged

    # ---- Highs that will not come down (SPEC §9 rule 23) ----------------
    LONG_HIGH_MGDL   = 180.0  # 10.0 mmol/L, or the person's own high limit if higher
    LONG_HIGH_HOURS  = 4      # above it for longer than this, without a break
    LONG_HIGH_TIMES  = 3

    # ---- High nights after a late bolus (SPEC §9 rule 24) --------------
    LATE_BOLUS_MINUTE      = 20 * 60
    LATE_BOLUS_UNITS       = 3.0  # over this: a meal, and not a loop's own dose
    LATE_BOLUS_A_DAY       = 6    # more big ones a day than this are not one person's
    LATE_BOLUS_READING_MIN = 15   # how old a reading can speak for the moment of a bolus
    LATE_BOLUS_COVERAGE    = 70.0 # of the hours to six, or the night is not judged
    # Over nights drawn by chance these speak at most one time in twenty.
    LATE_BOLUS_HIGH_NIGHTS = 4
    LATE_BOLUS_FINE_NIGHTS = 5
    LATE_BOLUS_HITS        = 3
    LATE_BOLUS_SHARE       = 0.5  # of the high nights…
    LATE_BOLUS_TIMES       = 2.0  # …this many times as often as before the others…
    LATE_BOLUS_GAP         = 0.4  # …and this much more of them

    # ---- Levers (SPEC §9) ----------------------------------------------
    EPISODE_GAP_MIN   = 30    # low readings this far apart are two episodes
    # A low worth a pattern lasted this long, or went under 3.0 mmol/L however
    # briefly. One reading of 3.8 is a dip, not a low day.
    LOW_MIN_MINUTES   = 15
    LOW_READING_CAP   = 10    # minutes one reading can speak for, across a gap
    LOWS_EXPLAINED    = 0.5   # of the low days, before a cause goes ahead of them
    # Three is enough to happen by chance once there are sixty of something, so
    # it takes this share of them too: three big boluses in sixty that ended low
    # are fifty-seven that did not.
    FOLLOWED_SHARE    = 0.2
    RECOVERY_WINDOW   = 3.hours
    REBOUND_WINDOW    = 2.hours
    BOLUS_MIN_UNITS   = 0.5
    MEAL_MIN_GRAMS    = 20
    PREBOLUS_FROM_MIN = -60   # a bolus this long before the carbs…
    PREBOLUS_TO_MIN   = 15    # …to this long after is the meal's bolus
    PAIR_MINUTES      = 30    # carbs within plus or minus this of a bolus belong to it
    CLEAN_DAWN_FROM   = 3 * 60
    CLEAN_DAWN_TO     = 8 * 60
    DAWN_EARLY_MGDL   = 18.0  # 1.0 mmol/L up by six: the climb was not breakfast
    FIRST_MEAL_GRAMS  = 10    # a day's first food counts from here, meal-sized or not
    MEAL_SHIFT_MINUTES = 20   # two first-meal times this far apart are worth saying
    IOB_LEVER_UNITS   = 1.0   # insulin still working that is worth naming…
    IOB_LEVER_BIG_UNITS = 2.0 # …and what counts as a lot of it, after a large dose
    IOB_MATCH_MINUTES = 15    # how near a sample has to be to speak for a moment
    # Some insulin is nearly always on board, so an amount alone says nothing:
    # it has to be clearly more than this person's usual at that hour.
    IOB_USUAL_TIMES   = 1.5
    IOB_USUAL_GAP     = 0.5   # units
    IOB_USUAL_DAYS    = 14    # other days asked, spread over the period
    IOB_USUAL_MIN     = 3     # of them that have to answer
    LOOP_LEVER_MOMENTS = 3    # below this the loop's own numbers are anecdote
    PRESET_LEAD_MINUTES = 30  # a preset cannot be blamed for a low already on its way
    ZERO_TEMP_WINDOW  = 2.hours # the stretch in front of a low the loop is asked about
    ZERO_TEMP_MINUTES = 60    # of that stretch the basal has to have been at zero
  end
end
