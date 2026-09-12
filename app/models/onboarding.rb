module Onboarding
  # The AID apps nobody has walked a real phone through yet (BEACON-DATA).
  # Greyed rather than hidden: the door exists and is tested, and nobody is
  # invited through an unverified one — they are offered Nightscout on the
  # side instead, and told when their app is supported. Taking an app off this
  # list is what "we have testers now" looks like in code. Loop came off it on
  # 2026-09-12: its whole upload path was re-read against NightscoutKit and
  # NightscoutService at source (BEACON-DATA, "Loop, re-read 2026-09-12") and
  # the first Loop users are onboarded one-to-one, in person, which is the
  # phone test.
  UNVERIFIED_APPS = %w[androidaps].freeze

  # What has to be switched on in each app before anything arrives, named the
  # way the app names it. Trio has two switches, and "turn Upload on" covered
  # one: with Allow Uploads on and Upload Glucose off it sends its loop status
  # and treatments and never a reading, and the diary stays empty. Loop has no
  # upload switch at all: its screen is "Nightscout Login" with a Site URL, an
  # API Secret and a Login button, and it uploads from the moment Login
  # succeeds (`NightscoutServiceKitUI/Views/CredentialsView.swift`). "Turn
  # Upload on" would have sent people looking for a setting that is not there.
  UPLOAD_SWITCHES = {
    "trio" => "turn on Allow Uploads and Upload Glucose",
    "loop" => "press Login (the password goes in the API Secret field)"
  }.freeze

  def self.upload_switch(app) = UPLOAD_SWITCHES.fetch(app, "turn uploading on")

  # Every line of copy the wizard shows, kept in one place (SPEC §8.1).
  #
  # No step count anywhere: "6 quick questions" was never true, because how
  # many you see depends on the path you take.
  COPY = {
    "treatment" => {
      title: "How do you take your insulin?",
      blurb: "This decides whether Diaberry can be any use to you."
    },
    "mdi" => {
      title: "Diaberry cannot help you yet.",
      blurb: "Diaberry reads from Automated Insulin Delivery apps (Trio, Loop, AndroidAPS) today only. Pens might come in the future. Leave your email and we will tell you the day it happens."
    },
    "aid" => {
      title: "Which AID app you use right now?",
      blurb: ""
    },
    "nsq" => {
      title: "Have you used Nightscout before?",
      blurb: "Your AID app only sends from today onwards. Anything older would be sitting in Nightscout."
    },
    "import" => {
      title: "How much of your history should we bring over?",
      blurb: "Nightscout is holding everything you have uploaded so far."
    },
    "name" => {
      title: "What is your name?",
      blurb: "So your reports have your name on them."
    },
    "photo" => {
      title: "Make Diaberry yours.",
      blurb: "Add a photo if you like. It only shows on your own screen."
    },
    "dob" => {
      title: "When were you born?",
      blurb: "We will put it on your clinic reports, so you do not have to remember it next time."
    },
    "diagnosed" => {
      title: "When were you diagnosed?",
      blurb: "We will put it on your clinic reports too. A rough date is fine."
    },
    "units" => {
      title: "How do you read your sugar?",
      blurb: "Pick the one your meter shows."
    },
    "target" => {
      title: "What is your range?",
      blurb: "The numbers your nurse told you to stay between. You can change them later."
    },
    "account" => {
      title: "One last thing: a way back in.",
      blurb: "A passkey is how you open Diaberry again, on this device and on the next one."
    },
    "setup" => { title: "", blurb: "" }
  }.freeze

  # Where each app hides the Nightscout settings. AndroidAPS never reaches this
  # step, because it cannot upload to us yet (§9.1 item 5).
  CONNECT_BLURBS = {
    "trio" => "In Trio: Settings → Services → Nightscout.",
    "loop" => "In Loop: Settings → Services → Add Service → Nightscout."
  }.freeze
  CONNECT_FALLBACK = "Wherever your app asks to connect Nightscout.".freeze

  SIDECAR_CONNECT = {
    title: "Where is your Nightscout?",
    blurb: "We will not touch a thing in there. Diaberry will just read your Nightscout as follower. And you can directly connect your AID app later."
  }.freeze

  # The connect step is the one whose words depend on the path taken.
  def self.copy_for(step, state)
    return COPY.fetch(step, { title: "", blurb: "" }) unless step == "connect"
    return SIDECAR_CONNECT unless state.default_mode?

    { title: "Connect #{state.aid_name}.",
      blurb: "#{CONNECT_BLURBS.fetch(state.connectable_aid_app, CONNECT_FALLBACK)} " \
             "Paste the address and the password, then #{upload_switch(state.connectable_aid_app)}." }
  end
end
