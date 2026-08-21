namespace :diaberry do
  desc "Print a single-use link that opens the add-a-passkey ceremony (run this over SSH)"
  task recovery: :environment do
    user = User.sole_user
    abort "There is no account yet — open the app and set one up." if user.nil?

    token = Rails.application.message_verifier(:passkey_recovery)
                 .generate({ user_id: user.id }, expires_in: 15.minutes)
    origin = ENV.fetch("APP_ORIGIN") { "http://localhost:3000" }

    puts ""
    puts "Open this within 15 minutes, on the device you want to add:"
    puts ""
    puts "  #{origin}/recovery/#{token}"
    puts ""
    puts "It signs you in long enough to register a passkey, and nothing else."
    puts ""
  end
end
