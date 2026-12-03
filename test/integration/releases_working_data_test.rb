require "test_helper"

# The concern on its own: what it clears, what it leaves, and that it does not
# care how the action ended. PatternsWorkingDataTest has the real screen.
class ReleasesWorkingDataTest < ActiveSupport::TestCase
  class Probe < ActionController::Base
    include ReleasesWorkingData
  end

  def release(controller, &action) = controller.send(:release_working_data, &action)

  test "what the action built is put away" do
    controller = Probe.new
    release(controller) do
      controller.instance_variable_set(:@readings, Array.new(1000) { it })
      controller.instance_variable_set(:@context, Object.new)
    end

    assert controller.instance_variable_defined?(:@readings), "the name is still there"
    assert_nil controller.instance_variable_get(:@readings)
    assert_nil controller.instance_variable_get(:@context)
  end

  # `view_assigns` is Rails' own list of what an action handed its view, and it
  # leaves out the controller's plumbing: the request, the response and its
  # body, the params, the helper proxy. Those are not ours to empty (the
  # response body is the page that is about to be sent).
  PLUMBING = %i[@_request @_response @_response_body @_params @_action_name @_helper_proxy].freeze

  test "the controller's own plumbing is left alone" do
    controller = Probe.new

    release(controller) do
      PLUMBING.each { controller.instance_variable_set(it, "kept #{it}") }
      controller.instance_variable_set(:@context, Object.new)
    end

    PLUMBING.each { assert_equal "kept #{it}", controller.instance_variable_get(it) }
    assert_nil controller.instance_variable_get(:@context)
  end

  test "a variable the controller had before the action began is put away too" do
    controller = Probe.new
    controller.instance_variable_set(:@window, Object.new) # a before_action's

    release(controller) { }

    assert_nil controller.instance_variable_get(:@window)
  end

  test "it is put away when the action raised, and the error still gets out" do
    controller = Probe.new

    error = assert_raises(RuntimeError) do
      release(controller) do
        controller.instance_variable_set(:@context, Object.new)
        raise "the action failed"
      end
    end

    assert_equal "the action failed", error.message
    assert_nil controller.instance_variable_get(:@context)
  end

  test "an action that built nothing, as a 304 does, is not a problem" do
    controller = Probe.new

    assert_nothing_raised { release(controller) { } }
    assert_empty controller.view_assigns
  end

  test "what the action returned is what comes back" do
    assert_equal :rendered, release(Probe.new) { :rendered }
  end

  test "it wraps the action as an around callback" do
    chain = Probe._process_action_callbacks.select { it.filter == :release_working_data }

    assert_equal [ :around ], chain.map(&:kind)
  end
end
