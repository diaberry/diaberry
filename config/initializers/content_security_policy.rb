# Nothing external is ever loaded: fonts, JavaScript and images are all
# vendored, so the policy can stay at 'self' with no escape hatches
# (PLAN §6.2). Inline geometry lives in SVG attributes, not in CSS, which is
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
    policy.report_uri "/csp-violation-report" if false
  end

  # The importmap and Turbo's module shim are the only inline scripts, and
  # Turbo's progress bar is the only inline style — a <style> element it injects
  # on the first slow visit. They carry this nonce. A nonce is not
  # 'unsafe-inline': nothing else inline is allowed, and the value changes with
  # the session.
  config.content_security_policy_nonce_generator = ->(request) { request.session.id.to_s }
  config.content_security_policy_nonce_directives = %w[script-src style-src]
end
