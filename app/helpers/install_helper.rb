# Who sees the "add Diaberry to your phone" prompt, and where (SPEC §7.5).
module InstallHelper
  # The point of both surfaces is to get the app onto a phone, so a second
  # passkey ends them: enrolling one is what "I set it up on my other device"
  # actually looks like. Not the `devices` table — that is one row per sign-in,
  # and Safari plus the home-screen app on the same phone are already two
  # (SPEC §3.2b).
  def install_prompt_wanted?
    Current.user.present? && Current.user.passkeys.count < 2
  end

  # The permanent section on the profile page. No X, no cadence: it is a way
  # in, not a nudge.
  def show_install_section? = install_prompt_wanted?

  # The floating banner. Not on the profile page, which already carries the
  # section — one page, one prompt.
  def show_install_banner?
    return false if controller_name == "profile"
    return false unless install_prompt_wanted?

    Install::Banner.from_cookie(cookies.signed[:install_banner]).show?
  end

  def install_qr = Install::QrCode.for(request.base_url)
end
