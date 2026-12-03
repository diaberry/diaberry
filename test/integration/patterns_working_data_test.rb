require "test_helper"

# Patterns builds a lot to draw one page: the window's readings, twenty-one
# rules' worth of candidates, the tag explanations. Once the page is in the
# response none of it is wanted, but a controller that is still pointed at
# keeps all of it alive, and on a real server something does keep pointing at
# it, for as long as the worker thread sits idle (the audit's F8: about 40 MB
# per thread, once). These tests hold the screen to putting its working data
# away before it hands the page over. They cannot prove the stale pointer
# itself, which needs Puma's own threads; `docs/audit-f8-tools` does that, and
# the commit that added this says what it measured.
class PatternsWorkingDataTest < ActionDispatch::IntegrationTest
  TODAY = Date.new(2026, 8, 21)

  # What `show` and its filters build, by name, so that a test fails when a name
  # goes missing as well as when one is left holding something.
  BUILT_BY_THE_PAGE = %i[
    @window @period @library @hidden_tags @hidden_days @dates @stats @context
    @insights @tldr @asked @experiment_rows @experiment_form @spare_experiment_form
    @experiment_history @day_parts @week_bars @tag_rows @chart @weekdays @rail
    @unfiltered_stats @previous_stats @previous_aggregate @open_experiments
  ].freeze

  BUILT_BY_THE_FRAME = %i[@window @period @library @hidden_tags @hidden_days @weekdays @chart].freeze

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def seed(dates, value: 120, every: 60)
    dates.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import((0...1440).step(every).map { |minute|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      DayStat.recompute(date, user: @user)
    end
  end

  def days_back(count) = (0...count).map { TODAY - it }

  # The controller that answered, also when the request raised: the integration
  # session only hands `@controller` back when it did not.
  def answering_controller
    seen = nil
    subscription = ActiveSupport::Notifications.subscribe("process_action.action_controller") do |event|
      seen = event.payload[:request].controller_instance
    end
    yield
    seen
  ensure
    ActiveSupport::Notifications.unsubscribe(subscription)
  end

  def holding(controller) = controller.view_assigns.reject { |_, value| value.nil? }.keys

  # `helpers` keeps the view it builds, for good, and that view keeps a copy of
  # every variable the controller held when it was first asked for. Asked for
  # while the day summaries were loaded, it pinned the lot (5 threads x 180
  # DayStats were the 20,000 objects that stayed after the first fix), and
  # clearing the controller's variables does not reach into a copy.
  def views_kept_by(controller)
    controller.instance_variables.map { controller.instance_variable_get(it) }.grep(ActionView::Base)
  end

  def assert_working_data_put_away(controller, built)
    assert_empty views_kept_by(controller), "points at a view, which holds its own copy of the page's data"
    assert_empty holding(controller), "left holding what built the page"
    built.each do |name|
      assert controller.instance_variable_defined?(name),
             "#{name} was never built, so this test no longer proves it is put away"
      assert_nil controller.instance_variable_get(name), "#{name} was left holding something"
    end
  end

  [ 14, 30, 90 ].each do |length|
    test "a #{length}-day page is drawn, and then its working data is put away" do
      seed(days_back(length))

      get patterns_path(length: length)

      assert_response :success
      assert_select ".section-rule span", text: "Your day, in four parts"
      assert_select ".part-tile", 4
      assert_select ".week .week__track", 7
      assert_select ".hour-chart .chart"
      assert_working_data_put_away(@controller, BUILT_BY_THE_PAGE)
    end
  end

  # The page is in the response before the variables go; what is put away is
  # what built it, not what carries it.
  test "the page is still in the controller's response afterwards" do
    seed(days_back(14))

    get patterns_path

    assert_includes @controller.response_body.join, "Your day, in four parts"
    assert_equal 200, @controller.response.status
    assert_equal "show", @controller.action_name
  end

  test "a page that fails part-way puts its working data away, and the error still gets out" do
    seed(days_back(14))
    Patterns::WeekBars.define_singleton_method(:new) { |*| raise "week bars failed" }
    controller = nil

    begin
      controller = answering_controller do
        error = assert_raises(RuntimeError) { get patterns_path }
        assert_equal "week bars failed", error.message
      end
    ensure
      Patterns::WeekBars.singleton_class.send(:remove_method, :new)
    end

    assert_predicate controller, :present?, "the request reached the controller"
    assert_working_data_put_away(controller, %i[@window @context @insights @tldr @day_parts])
  end

  test "an unchanged revisit is still a 304, and holds nothing" do
    seed(days_back(14))
    get patterns_path
    get patterns_path
    etag = response.headers["ETag"]

    get patterns_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :not_modified
    assert_empty response.body
    assert_working_data_put_away(@controller, %i[@window @period @library @unfiltered_stats])
    assert_not @controller.instance_variable_defined?(:@context), "the 304 built no page"
  end

  test "the hour-by-hour request is drawn, and then puts its working data away" do
    seed(days_back(14), every: 5)

    get patterns_path(dows: [ 0 ]), headers: { "Turbo-Frame" => "hour-by-hour" }

    assert_response :success
    assert_select "turbo-frame#hour-by-hour .hour-chart"
    assert_select ".chip--day[aria-pressed=true]", 1
    assert_working_data_put_away(@controller, BUILT_BY_THE_FRAME)
  end
end
