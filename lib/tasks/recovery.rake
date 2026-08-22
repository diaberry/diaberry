namespace :diaberry do
  desc "Print a single-use link that opens the add-a-passkey ceremony (run this over SSH)"
  task recovery: :environment do
    user = User.sole_user
    abort "There is no account yet — open the app and set one up." if user.nil?

    token = Recovery.mint(user)
    origin = ENV.fetch("APP_ORIGIN") { "http://localhost:3000" }

    puts ""
    puts "Open this within 15 minutes, on the device you want to add:"
    puts ""
    puts "  #{origin}/recovery/#{token}"
    puts ""
    puts "It works once. Opening it signs you in on that device, so add a"
    puts "passkey straight away — and running this again cancels this link."
    puts ""
  end
end
