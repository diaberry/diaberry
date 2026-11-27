# Turns away a browser too old for the app, with a page that can draw itself
# (SPEC §7.8).
#
# `allow_browser`'s own answer is a static file rendered from inside the
# controller, which puts it behind the CSP middleware: its inline `<style>` has
# no nonce and the policy allows none, so every browser that honours the policy
# drew it unstyled. This renders a view in the `plain` layout instead, so the
# app's own stylesheet does the drawing and the CSP stays exactly as strict as
# it was. Shared by the app and by the pages a link opens (§8.10), which are
# the two places an old phone can arrive.
module ModernBrowsersOnly
  extend ActiveSupport::Concern

  included do
    allow_browser versions: :modern,
                  block: -> { render "errors/unsupported_browser", layout: "plain", status: :not_acceptable }
  end
end
