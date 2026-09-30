module Export
  # README.txt, the first file in the zip: what the others are, so they read on
  # their own with no Diaberry to explain them. The glucose unit is the
  # reader's, so it is passed in. A test checks that every column of every file
  # is named here, so a column added later cannot go undescribed.
  module Readme
    def self.text(unit:)
      smb_limit = "%g" % Nightscout::Mapper::MAX_AUTOMATED_BOLUS_UNITS
      <<~TEXT
        Your Diaberry export
        ====================

        This zip holds your data as four spreadsheets. They are plain CSV files
        (comma separated, UTF-8, a header row first, oldest first), so any
        spreadsheet program or other tool can open them. Diaberry is not needed.

          readings.csv     One row per glucose reading.
          treatments.csv   One row per treatment of any kind. This is the whole
                           log: nothing is left out of it.
          insulin.csv      Doses and temp basals only. A slice of treatments.csv.
          carbs.csv        Carb entries only. A slice of treatments.csv.

        A meal bolus is two facts, the units and the grams, so it appears in
        insulin.csv (the units) and in carbs.csv (the grams) and once in
        treatments.csv. Inside any one file nothing is repeated, so adding up a
        column is safe. Do not add insulin.csv and treatments.csv together.

        Times
        -----
        date and time are the wall clock at the moment it happened, on the clock
        you were living by then (24-hour, HH:MM), and timezone names that clock,
        for example Europe/Oslo. Travel and daylight saving are in there: 07:30
        in Tokyo and 07:30 in Oslo are not the same breakfast.

        utc is the exact moment, in UTC, on every row. When the clocks go back
        an hour happens twice, and a bolus and a microbolus can share a minute,
        so the wall clock alone cannot tell rows apart. utc can, and it sorts.

        Units
        -----
        Glucose is in #{unit}. That is the glucose column in readings.csv and
        target_low and target_high in treatments.csv; the unit column says so on
        every row. Insulin is in units (U), rates in units per hour (U/h), carbs
        in grams and durations in minutes.

        readings.csv
        ------------
        date, time     When the reading was taken (see Times).
        glucose        The reading.
        unit           The unit of glucose.
        timezone       The clock that date and time are written in.
        utc            The exact moment.

        treatments.csv
        --------------
        date, time     When it happened (see Times).
        kind           bolus, smb, carbs, temp_basal, profile_basal, note,
                       temp_target, override, profile_switch, site_change,
                       sensor_start or other.
        label          What the loop or a note called it. Free text.
        insulin        Units of insulin, on a bolus or an smb.
        carbs          Grams of carbohydrate.
        rate           A temp basal's rate, in U/h.
        duration_min   How long it ran, in minutes, when that is known.
        automatic      true when the loop did it, false when a person did.
        percentage     A percentage, on an override or a profile switch.
        target_low,
        target_high    A temporary target's range, in the glucose unit.
        unit           The unit of target_low and target_high.
        timeshift_min  A profile switch's time shift, in minutes.
        indefinite     true when it had no end time.
        timezone       The clock that date and time are written in.
        utc            The exact moment.

        insulin.csv
        -----------
        date, time     When it was given (see Times).
        type           bolus, smb or temp_basal.
        units          The dose, in U. Empty on a temp basal.
        rate_u_per_h   A temp basal's rate, in U/h. Empty on a dose.
        duration_min   How long it ran, in minutes, when that is known.
        automatic      true when the loop did it, false when a person did.
        label          What the loop or a note called it. Free text.
        timezone       The clock that date and time are written in.
        utc            The exact moment.
        This is events, not daily totals. Daily basal is worked out from your
        basal schedule and the temp basals, and is in Diaberry's Diary.

        How smb and automatic are decided: where an app says so itself, Diaberry
        believes it. Some apps, Trio among them, do not say which boluses the
        loop gave on its own, so Diaberry works it out: a bolus with no carbs,
        of #{smb_limit} units or less, sent by a loop app counts as an smb and as
        automatic. A small correction you gave yourself through the loop can
        therefore show up as an smb. A bolus that came with carbs is never
        guessed to be one. Every temp basal from a loop app counts as automatic.

        carbs.csv
        ---------
        date, time     When it was eaten or entered (see Times).
        grams          Grams of carbohydrate.
        kind           carbs for a carb entry on its own, bolus for a meal bolus.
        timezone       The clock that date and time are written in.
        utc            The exact moment.

        Text and spreadsheets
        ---------------------
        Labels are plain text. Any picture in a name is left out, so a preset
        that the phone shows with a moon in front of Sleep reads Sleep here.
        Accents and other alphabets are kept. The files are UTF-8 with no byte
        order mark. If accents look wrong in Excel on Windows, import the file
        instead of double-clicking it (Data, From Text/CSV) and choose UTF-8.

        A label that starts with = + - @ or a tab has an apostrophe put in front
        of it, so that a spreadsheet shows it as text and never runs it as a
        formula. Numbers, including negative ones, are left alone.

        Not in these files
        ------------------
        Tags, questions, visits, reports and your therapy sheet are not here,
        and neither is anything secret. Your passkeys and Nightscout secret are
        never exported.
      TEXT
    end
  end
end
