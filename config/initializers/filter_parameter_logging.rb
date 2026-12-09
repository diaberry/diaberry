# Nothing that identifies the person, and nothing that would let someone else
# reach their data, is ever written to a log (SPEC §6.5).
Rails.application.config.filter_parameters += [
  # the framework's own list
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,

  # Diaberry's own: the Nightscout credential, the WebAuthn payloads, and every
  # 🔒 column from SPEC §3
  :api_secret, :credential, :proof, :public_key, :challenge,

  # the credentials of Default mode: the upload password and the forms a client
  # sends it in, and the tokens that are themselves an address (SPEC §6.6)
  :password, :api_secret_header, :share_token, :link_token,

  # The setup code pasted on the closed door (SPEC §6.1) opens the setup for as
  # long as no account exists. Matched as the whole name, so nothing else that
  # merely contains "code" is touched.
  /\Acode\z/,

  :name, :date_of_birth, :dob_day, :dob_month, :dob_year,
  :text, :agreed_text, :questions_text, :questions_snapshot, :confirm,

  # An experiment's own words: what someone is trying, and the line saying why
  # (SPEC §3.21). `text` is already above; `note` is this one.
  :note,

  # The Therapy sheet (SPEC §3.17-§3.20): a basal rate says as much about a
  # person as a glucose reading does, and the line of why they changed it says
  # more. `value` covers the setting and both halves of a logged change.
  :value, :reason, :why, :steps, :lo, :hi,

  # Where someone was, and when they moved (SPEC §3.23).
  :city, :zone,

  # Two more 🔒 columns that arrive as form fields: the Nightscout address
  # (`url`, `nightscout_url`) and the diagnosis date, which comes in three boxes
  # (`dx_day`, `dx_month`, `dx_year`). Encrypted at rest is no use if the request
  # log has them in the clear.
  :url, :dx_, :diagnosed_on,

  # A picture or a backup is logged by its file name, and a file name is what
  # people put their own name in. `berry` also covers the whole `berry_import`
  # hash, whose only field is the file.
  :photo, :avatar, :berry
]
