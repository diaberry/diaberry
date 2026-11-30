# Nothing external is ever loaded: fonts, JavaScript and images are all
# vendored, so the policy can stay at 'self' with no escape hatches
# (SPEC §6.2). Inline geometry lives in SVG attributes, not in CSS, which is
# what lets style-src stay free of 'unsafe-inline'.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :none
    policy.base_uri    :self
    policy.font_src    :self
    policy.img_src     :self, :data
    policy.object_src  :none
    policy.script_src  :self
    policy.style_src   :self
    policy.connect_src :self
    policy.manifest_src :self
    policy.worker_src  :self
    policy.form_action :self
    policy.frame_ancestors :none
    # The tour's stage is a page of our own in a frame (SPEC §8.13). It is the
    # only page that says it may be framed, and by us alone.
    policy.frame_src :self
    policy.report_uri "/csp-violation-report" if false
  end

  # The importmap and Turbo's module shim are the only inline scripts, and
  # Turbo's progress bar is the only inline style — a <style> element it injects
  # on the first slow visit. They carry this nonce. A nonce is not
  # 'unsafe-inline': nothing else inline is allowed, and the value changes with
  # the session.
  #
  # Tied to the session because the app's pages are answered with an ETag and a
  # 304: a nonce that changed on every request would leave the browser holding
  # a cached body whose nonce no longer matches the header, and every inline
  # script would be blocked.
  #
  # The fallback is what the pages a link opens need (SPEC §8.10). Nobody is
  # signed in there and nothing writes to the session, so `session.id` is nil —
  # and an **empty** nonce is not "no nonce", it is a `script-src 'nonce-'` the
  # browser refuses to match anything against, which silently kills every
  # script on the page. Those pages are `no-store`, so a per-request value
  # costs them nothing.
  config.content_security_policy_nonce_generator = lambda { |request|
    request.session.id.to_s.presence || request.env["action_dispatch.request_id"].to_s.presence ||
      SecureRandom.base64(16)
  }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
