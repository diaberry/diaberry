# The X on the "add Diaberry to your phone" banner (SPEC §7.5). One action, and
# all it does is move the cookie on a step and send you back where you were.
class InstallBannerController < ApplicationController
  def destroy
    banner = Install::Banner.from_cookie(cookies.signed[:install_banner]).dismissed

    cookies.signed.permanent[:install_banner] = {
      value: banner.to_cookie, httponly: true, same_site: :lax,
      secure: request.ssl?
    }

    redirect_back fallback_location: root_path
  end
end
