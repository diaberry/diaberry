# The one line above the card (SPEC §7.2).
#
# One, deliberately. Two banners fighting for the top of a health app is how a
# person learns to stop reading either, so this answers with a single line or
# with nothing, in a strict order: a loop that has gone quiet first, because a
# number nobody is updating is worse than a bad number; a glucose that is low
# right now second, because it is the only thing more urgent than that; an
# experiment's answer nobody has read third; and nothing at all the rest of the
# time, which is most of the time.
#
# The third case is the whole of what this release does about telling anyone
# anything (SPEC §8.4.3). Nothing notifies — no push, no mail, no badge, no
# unread state — but nothing hides either, and a verdict that landed while you
# were on the diary is worth one line there.
#
# The briefing's third case - a sharing failure - is not here and nothing
# computes it: the server cannot see its own unreachability honestly, and there
# is no support destination to send anyone to.
module Beacon
  module StatusLine
    # How recent a reading has to be for "right now" to be a true word about it.
    RIGHT_NOW = 10.minutes

    Line = Struct.new(:text, :cta_label, :cta_path, :tone, keyword_init: true)

    class << self
      def for(user:, light:, latest_reading: nil, on_profile: false, unseen_answers: [])
        return gone_quiet(user, light, on_profile) if light.red?
        return answer_waiting(unseen_answers) unless light.green?

        low_right_now(user, latest_reading, on_profile) || answer_waiting(unseen_answers)
      end

      private

      def gone_quiet(user, light, on_profile)
        # The line names the source. In Default mode that is the app; in Sidecar
        # it is Nightscout, and the ban on that word covers Default-mode copy
        # only - here it is the plain truth about what stopped.
        #
        # One sentence. A second used to follow it where a share existed -
        # "Anyone following you sees the same gap." - which the maintainer cut: it is a
        # consequence anyone can work out from the first, and it made the one
        # line on the screen long enough to wrap on a phone.
        source = user.default_mode? ? user.aid_name : "Nightscout"
        text = "#{source} hasn't sent any readings to Diaberry since #{light.clock}."

        # On Profile the panel the CTA would open is already on the page.
        Line.new(text: text, tone: :coral,
                 cta_label: ("Check the connection" unless on_profile),
                 cta_path: (Rails.application.routes.url_helpers.profile_path(manage: 1) unless on_profile))
      end

      # An answer nobody has read. `unseen_answers` is the texts of the
      # experiments waiting, and it is empty on Patterns itself — a line
      # pointing at the page you are already on is noise.
      def answer_waiting(texts)
        return nil if texts.empty?

        text = if texts.one?
          t("answer_one", text: texts.first.to_s.sub(/\A./) { it.downcase })
        else
          t("answer_many", n: Insights::Words.cap(Insights::Words.number(texts.length)))
        end

        Line.new(text: text, tone: :mint,
                 cta_label: t(texts.one? ? "answer_cta_one" : "answer_cta_many"),
                 cta_path: Rails.application.routes.url_helpers
                                .patterns_path(anchor: "experiments"))
      end

      def t(key, **vars) = I18n.t("patterns.experiments.#{key}", **vars)

      # Only ever said on a green light: "right now" is a claim about the
      # present, and an amber or red loop is exactly the case where we do not
      # know what the present is.
      def low_right_now(user, reading, on_profile)
        return nil if on_profile || reading.nil?
        return nil if reading.measured_at < RIGHT_NOW.ago
        return nil if reading.value_mgdl >= user.low_mgdl

        text = if reading.value_mgdl < Glucose::Buckets::VERY_LOW_MGDL
          "You are very low right now. Treat it now."
        else
          "You are below your range right now."
        end
        Line.new(text: text, tone: :coral)
      end
    end
  end
end
