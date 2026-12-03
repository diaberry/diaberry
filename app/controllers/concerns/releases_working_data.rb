# Puts a screen's working data away once the screen has been drawn.
#
# Patterns reads ninety days of readings, runs twenty-one rules over them and
# draws a page; the page is a string in the response and the readings are no use
# to anyone afterwards. A controller that has finished is still pointed at,
# though. On a real server each Puma thread goes on pointing at the last request
# it served for as long as it sits idle (what holds on, and why, was not found;
# it takes a connection kept open or gzip, and Thruster and every browser bring
# both), and with the request go the controller and everything its instance
# variables hold: about 40 MB per thread, once each (the audit's F8, SPEC §12).
# The app cannot reach that pointer. What it can do is make the controller hold
# nothing: the page is already in the response body when the action returns, so
# setting the variables the action built to nil costs nothing and leaves a stale
# pointer pinning an empty shell.
#
# What is cleared is `view_assigns`, Rails' own list of the variables an action
# handed its view: everything the controller set, and none of the plumbing
# (`@_request`, `@_response`, `@_response_body`, `@_params`, ...), so the
# response goes out untouched. The screen's before_actions are inside the
# wrapper only if this is included above them, which it is meant to be.
#
# The `ensure` is deliberate: an action that raised has built just as much, and
# is as likely to be pointed at by the thread that ran it.
#
# One thing it does not reach: a view the controller keeps. `helpers` is one, and
# holds its own copy of the variables from the day it was first asked for, so a
# controller that wants a helper for a moment asks `view_context`, which it
# can drop (see `ApplicationController#install_banner_state`).
module ReleasesWorkingData
  extend ActiveSupport::Concern

  included do
    around_action :release_working_data
  end

  private

  def release_working_data
    yield
  ensure
    view_assigns.each_key { instance_variable_set(:"@#{it}", nil) }
  end
end
