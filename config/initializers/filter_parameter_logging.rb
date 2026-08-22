# Nothing that identifies the person, and nothing that would let someone else
# reach their data, is ever written to a log (SPEC §6.5).
Rails.application.config.filter_parameters += [
  # the framework's own list
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,

  # Diaberry's own: the Nightscout credential, the WebAuthn payloads, and every
  # 🔒 column from SPEC §3
  :api_secret, :credential, :public_key, :challenge,
  :name, :date_of_birth, :dob_day, :dob_month, :dob_year,
  :text, :agreed_text, :questions_text, :questions_snapshot, :confirm
]
