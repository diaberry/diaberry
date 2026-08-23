# Plain words for a user agent: what the device is, and what it is being read
# with. Two guesses, both editable nowhere and wrong sometimes — they exist so a
# row in "Devices signed in" is recognisable, not to identify a browser build
# (SPEC §6.1).
module DeviceName
  class << self
    def device(user_agent)
      case user_agent.to_s
      when /iPhone/             then "iPhone"
      when /iPad/               then "iPad"
      when /Android/            then "Android phone"
      when /Macintosh|Mac OS X/ then "Mac"
      when /Windows/            then "Windows PC"
      when /Linux/              then "Linux PC"
      else "This device"
      end
    end

    # Order matters, because every one of these lies about the others: Edge and
    # Chrome-on-iOS both claim Chrome, Chrome claims Safari, and Safari claims
    # nothing at all.
    def browser(user_agent)
      ua = user_agent.to_s
      case ua
      when /Edg\//                    then "Edge"
      when /OPR\/|Opera/              then "Opera"
      when /CriOS/                    then "Chrome"
      when /FxiOS/                    then "Firefox"
      when /Firefox/                  then "Firefox"
      when /Chromium/                 then "Chromium"
      when /Chrome/                   then "Chrome"
      # An iOS web app added to the home screen sends the Safari engine with no
      # Safari and no Version token — which is exactly how the phone's app and
      # the phone's browser tell themselves apart in this list.
      when /Mobile/                   then ua.include?("Safari") ? "Safari" : "Home screen app"
      when /Safari/                   then "Safari"
      else nil
      end
    end
  end
end
