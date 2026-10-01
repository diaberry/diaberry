module Onboarding
  # The AID apps nobody has walked a real phone through yet (BEACON-DATA).
  # Greyed rather than hidden: the door exists and is tested, and nobody is
  # invited through an unverified one — they are offered Nightscout on the
  # side instead, and told when their app is supported. Taking an app off this
  # list is what "we have testers now" looks like in code. Loop came off it on
  # 2026-09-12: its whole upload path was re-read against NightscoutKit and
  # NightscoutService at source (BEACON-DATA, "Loop, re-read 2026-09-12") and
  # the first Loop users are onboarded one-to-one, in person, which is the
  # phone test. AndroidAPS followed the same day, for the same reason, after its
  # master and dev trees were re-read against the v3 door and the one bug that
  # turned up was fixed (BEACON-DATA, "AndroidAPS, re-read 2026-09-12"). The
  # list is empty and stays: it is the mechanism for the next app, not a relic.
  UNVERIFIED_APPS = %w[].freeze

  # What has to be switched on in each app before anything arrives, named the
  # way the app names it. Trio has two switches, and "turn Upload on" covered
  # one: with Allow Uploads on and Upload Glucose off it sends its loop status
  # and treatments and never a reading, and the diary stays empty. Loop has no
  # upload switch at all: its screen is "Nightscout Login" with a Site URL, an
  # API Secret and a Login button, and it uploads from the moment Login
  # succeeds (`NightscoutServiceKitUI/Views/CredentialsView.swift`). "Turn
  # Upload on" would have sent people looking for a setting that is not there.
  # AndroidAPS has three things to get right and no upload switch to find:
  # `NsClientUrl` is taken with `https://` stripped and re-added, the password
  # is the field it calls the Nightscout access token, and *Connect to
  # websockets* defaults on and must be off, because Diaberry has none
  # (SPEC §14). With it on, AndroidAPS waits for a socket that never opens.
  UPLOAD_SWITCHES = {
    "trio" => "turn on Allow Uploads and Upload Glucose",
    "loop" => "press Login (the password goes in the API Secret field)",
    "androidaps" => "leave https:// off the address, put the password in Nightscout access token, " \
                    "and turn Connect to websockets off"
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
      title: "Which AID app do you use right now?",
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
    "berry" => {
      title: "Choose your backup file.",
      blurb: "It is the file you saved with Download a full backup. Everything you wrote in Diaberry comes back with it."
    },
    "account" => {
      title: "One last thing: a way back in.",
      blurb: "A passkey is how you open Diaberry again, on this device and on the next one."
    },
    "setup" => { title: "", blurb: "" }
  }.freeze

  # Where each app hides the Nightscout settings. The setup screen's
  # `no-source` note reads the same table, so the two never disagree.
  CONNECT_BLURBS = {
    "trio" => "In Trio: Settings → Services → Nightscout.",
    "loop" => "In Loop: Settings → Services → Add Service → Nightscout.",
    "androidaps" => "In AndroidAPS: Config Builder → Synchronization → NSClientV3."
  }.freeze
  CONNECT_FALLBACK = "Wherever your app asks to connect Nightscout.".freeze

  def self.connect_blurb(app) = CONNECT_BLURBS.fetch(app, CONNECT_FALLBACK)

  # One sentence for the setup screen: where, then what. "In Trio: Settings →
  # Services → Nightscout, then turn on Allow Uploads and Upload Glucose."
  def self.where_and_what(app)
    "#{connect_blurb(app).delete_suffix('.')}, then #{upload_switch(app)}."
  end

  SIDECAR_CONNECT = {
    title: "Where is your Nightscout?",
    blurb: "We will not touch a thing in there. Diaberry will just read your Nightscout as follower. And you can directly connect your AID app later."
  }.freeze

  # With a backup chosen the step is no longer a question but a receipt, and
  # says what is still to be answered: the app and the connection belong to this
  # Diaberry and not to the file (SPEC §8.12.4).
  BACKUP_CHOSEN = {
    title: "Your backup is ready.",
    blurb: "This is what is in it. You will still choose your app and connect it, because that belongs to this Diaberry and not to the file."
  }.freeze

  # The connect step is the one whose words depend on the path taken, and the
  # backup step the other.
  def self.copy_for(step, state)
    return (state.berry_staged? ? BACKUP_CHOSEN : COPY.fetch("berry")) if step == "berry"
    return COPY.fetch(step, { title: "", blurb: "" }) unless step == "connect"
    return SIDECAR_CONNECT unless state.default_mode?

    { title: "Connect #{state.aid_name}.",
      blurb: "#{connect_blurb(state.connectable_aid_app)} " \
             "Paste the address and the password, then #{upload_switch(state.connectable_aid_app)}." }
  end
end
