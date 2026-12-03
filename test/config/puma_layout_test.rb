require "test_helper"
require "puma"
require "puma/configuration"

# The process layout config/puma.rb asks Puma for (SPEC §12, §13.1).
#
# What the installer ships is Puma's master and one worker, with Solid Queue
# forked beside them: six Ruby processes. DIABERRY_LOW_MEMORY=1 is the opt-in
# for a small machine: Puma in single mode and Solid Queue's supervisor inside
# the same process, one process in all. The rule it was built under is that
# nobody who does not ask for it is touched, so most of this file pins the
# *unset* case, including the values that look like "off" and must not turn it
# on (Puma's own PUMA_FIBER_PER_REQUEST turns on for any non-empty string,
# "0" and "false" included, which is the trap).
#
# The file reads ENV itself, not the environment hash Puma is handed, so each
# test sets the real one and puts it back. What this cannot show is memory, or
# that Puma really starts in single mode behind Thruster: that was read from
# the Puma log in the production image (SPEC §12).
class PumaLayoutTest < ActiveSupport::TestCase
  CONFIG = Rails.root.join("config/puma.rb").to_s

  # The installer's own env file, as script/install writes it.
  SHIPPED = { "SOLID_QUEUE_IN_PUMA" => "true", "WEB_CONCURRENCY" => "1", "RAILS_MAX_THREADS" => "5" }.freeze

  # What a person might type to mean "no". None of them may switch it on.
  NOT_ON = [ nil, "", " ", "0", "false", "False", "no", "off", "nope", "2" ].freeze

  # What a person might type to mean "yes".
  ON = [ "1", "true", "TRUE", "yes", "on", " 1 ", "True\n" ].freeze

  def layout(env)
    with_env({ "DIABERRY_LOW_MEMORY" => nil, "SOLID_QUEUE_IN_PUMA" => nil, "WEB_CONCURRENCY" => nil,
               "RAILS_MAX_THREADS" => nil, "PIDFILE" => nil }.merge(env)) do
      conf = Puma::Configuration.new({ config_files: [ CONFIG ] }, {}, ENV.to_h)
      conf.load
      conf.clamp
      conf.options
    end
  end

  test "unset, the installer's env gives Puma one worker and Solid Queue forked, as it always did" do
    options = layout(SHIPPED)

    assert_equal 1, options[:workers]
    assert_equal 5, options[:max_threads]
    assert_equal 5, options[:min_threads]
    assert_nil options[:solid_queue_mode], "an unset mode is the plugin's default, fork"
  end

  test "unset and with nothing else set, it is Puma's own single mode and three threads" do
    options = layout({})

    assert_equal 0, options[:workers]
    assert_equal 3, options[:max_threads]
    assert_nil options[:solid_queue_mode]
  end

  test "unset, WEB_CONCURRENCY still decides the number of workers" do
    assert_equal 2, layout(SHIPPED.merge("WEB_CONCURRENCY" => "2"))[:workers]
    assert_equal 0, layout(SHIPPED.merge("WEB_CONCURRENCY" => "0"))[:workers]
  end

  NOT_ON.each do |value|
    test "#{value.inspect} does not switch it on" do
      options = layout(SHIPPED.merge("DIABERRY_LOW_MEMORY" => value))

      assert_equal 1, options[:workers], "still the shipped worker"
      assert_nil options[:solid_queue_mode], "still forked"
    end
  end

  ON.each do |value|
    test "#{value.inspect} switches it on: one process, and Solid Queue inside it" do
      options = layout(SHIPPED.merge("DIABERRY_LOW_MEMORY" => value))

      assert_equal 0, options[:workers], "workers 0 is Puma's single mode, and it beats WEB_CONCURRENCY=1"
      assert_equal :async, options[:solid_queue_mode]
    end
  end

  test "on, only the worker count and the Solid Queue mode move; threads and the rest stay" do
    off = layout(SHIPPED)
    on = layout(SHIPPED.merge("DIABERRY_LOW_MEMORY" => "1"))

    assert_equal [ :solid_queue_mode, :workers ], differing(off, on)
    assert_equal 5, on[:max_threads]
    assert_equal off[:binds], on[:binds]
  end

  # `solid_queue_mode` is defined by the Solid Queue plugin when the plugin is
  # loaded, and the file only loads it when SOLID_QUEUE_IN_PUMA is set. Asking
  # for the mode without it would be a NoMethodError at boot.
  test "on without Solid Queue in Puma: single mode, and no Solid Queue mode to set" do
    options = layout("DIABERRY_LOW_MEMORY" => "1", "WEB_CONCURRENCY" => "1", "RAILS_MAX_THREADS" => "5")

    assert_equal 0, options[:workers]
    assert_nil options[:solid_queue_mode]
  end

  test "on keeps RAILS_MAX_THREADS" do
    assert_equal 3, layout(SHIPPED.merge("DIABERRY_LOW_MEMORY" => "1", "RAILS_MAX_THREADS" => "3"))[:max_threads]
  end

  private

  # The keys whose values differ between two option sets, as symbols, sorted.
  # `events` is a fresh object per configuration, never equal to another, and
  # holds no setting.
  def differing(one, other)
    ((one.final_options.keys | other.final_options.keys) - [ :events ])
      .reject { |key| one.final_options[key] == other.final_options[key] }
      .sort
  end
end
