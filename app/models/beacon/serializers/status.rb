module Beacon
  module Serializers
    # `status.json` - the handshake every follower app makes before it asks for
    # anything (SPEC §4.6).
    #
    # The alarm flags are all false on purpose: **alarms belong to the
    # follower's app**. Diaberry serves the numbers and raises nothing, which is
    # the same promise the invite page makes to the person receiving it.
    module Status
      PLUGINS = %w[bgnow delta direction timeago devicestatus upbat basal profile iob cob pump].freeze

      class << self
        def document(user, version: Diaberry::VERSION, now: Time.current)
          {
            "status" => "ok",
            "name" => "Diaberry",
            "version" => version,
            "serverTime" => Serializers.iso(now),
            "serverTimeEpoch" => Serializers.ms(now),
            "apiEnabled" => true,
            "careportalEnabled" => false,
            "boluscalcEnabled" => false,
            "settings" => settings(user),
            "extendedSettings" => { "devicestatus" => { "advanced" => true, "days" => 1 } },
            "authorized" => nil,
            "runtimeState" => "loaded"
          }
        end

        private

        def settings(user)
          {
            # Nightscout's own spellings, not ours.
            "units" => user.mgdl? ? "mg/dl" : "mmol",
            "thresholds" => {
              "bgHigh" => Glucose::Buckets::VERY_HIGH_MGDL,
              "bgTargetTop" => user.high_mgdl.round,
              "bgTargetBottom" => user.low_mgdl.round,
              "bgLow" => Glucose::Buckets::VERY_LOW_MGDL
            },
            "timeFormat" => 24,
            "customTitle" => "Diaberry",
            "theme" => "default",
            "alarmUrgentHigh" => false,
            "alarmHigh" => false,
            "alarmLow" => false,
            "alarmUrgentLow" => false,
            "alarmTimeagoWarn" => false,
            "alarmTimeagoUrgent" => false,
            # The plugins whose data we actually serve, so a follower app that
            # gates a widget on this list shows the ones we can fill.
            "enable" => PLUGINS,
            "showPlugins" => "iob cob basal pump upbat"
          }
        end
      end
    end
  end
end
