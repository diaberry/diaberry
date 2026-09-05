module Insights
  module Rules
    # 20. The day of a pump site that goes worst.
    #
    # Sites are changed on a schedule nobody chose — every third day because
    # the box says so — and whether that schedule suits this person is exactly
    # the kind of question a diary holds the answer to and never asks. Needs
    # the site changes to be their own kind (SPEC §5.6).
    class SiteAgeOutcome < Base
      SITES = 6
      PER_BUCKET = 3
      GAP = 8.0
      LAST_BUCKET = 4
      HELD_UP = 3.0

      def call
        return nil if changes.length < SITES
        return nil if buckets[1].nil? || buckets[2].nil? || buckets[3].nil?
        return nil unless buckets[1] >= buckets[2] && buckets[2] >= buckets[3]
        return nil if gap < GAP

        candidate(
          rank: (30 + gap).round,
          dot: :note,
          title: say(:title, d: day_word, x: pct(buckets[worst]), y: pct(buckets[1]),
                             n: Words.number(changes.length)),
          body: -> { counterweight_line },
          ask: say(:ask, d: day_word, x: pct(buckets[worst]), y: pct(buckets[1]))
        )
      end

      # Every day of that age in the period, newest first, each saying which
      # site it belonged to.
      def evidence
        return nil if worst_days.empty?
        sources(:site_age_outcome, worst_days.reverse.map { row_for(it) },
                counter: counterweight_line, d: day_word)
      end

      private

      # One site a day: two changes on one day are one site.
      def changes = @changes ||= context.kit_events.select { it[:kind] == "site_change" }
                                        .map { it[:day] }.uniq.sort

      # How many days a day is into its site. Days before the first change in
      # the period belong to a site whose start we cannot see, so they are
      # skipped rather than guessed at.
      def age_of(day)
        started = changes.reverse.find { it <= day }
        started && (day - started).to_i + 1
      end

      def bucket_of(age) = age >= LAST_BUCKET ? LAST_BUCKET : age

      def days_by_bucket
        @days_by_bucket ||= context.day_stats.select(&:any_readings?)
                                   .group_by { age_of(it.day)&.then { bucket_of(it) } }
                                   .except(nil)
      end

      # Mean time in range per bucket; a bucket too thin to mean anything is
      # nil rather than a number nobody should read.
      def buckets
        @buckets ||= days_by_bucket.transform_values { |rows|
          rows.length < PER_BUCKET ? nil : Stats.mean(rows.map(&:tir))
        }.compact
      end

      def worst = @worst ||= (2..LAST_BUCKET).select { buckets[it] }.min_by { buckets[it] }

      def gap = @gap ||= buckets[1] - buckets[worst]

      def day_word
        worst == LAST_BUCKET ? say(:day_four_or_later) : Words.number(worst)
      end

      def worst_days = @worst_days ||= days_by_bucket.fetch(worst, []).sort_by(&:day)

      # The sites that did not follow the pattern, counted as **sites**: the
      # last bucket holds two days of each one, so counting days would say
      # "fourteen sites" over nine. A site with no day of that age in the
      # period is not counted either way.
      def counterweight_line
        held = worst_days.group_by { site_of(it.day) }
                         .count { |_, rows| Stats.mean(rows.map(&:tir)) >= buckets[1] - HELD_UP }
        counterweight(held, d: day_word)
      end

      def site_of(day) = changes.reverse.find { it <= day }

      def row_for(stat)
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)),
                   meta: meta(:site_changed, date: site_of(stat.day).strftime("%-d %b")))
      end
    end
  end
end
