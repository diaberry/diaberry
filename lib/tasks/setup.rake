namespace :diaberry do
  desc "Print a link that opens the setup wizard on a gated deployment (run this over SSH)"
  task setup_link: :environment do
    if Passkey.exists?
      abort "This Diaberry is already set up. To add a device, run bin/rails diaberry:recovery."
    end

    token = Rails.application.message_verifier(SetupAuthorization::TOKEN_PURPOSE)
                 .generate({ minted_at: Time.current.iso8601 },
                           expires_in: SetupAuthorization::TOKEN_MAX_AGE)
    origin = ENV.fetch("APP_ORIGIN") { "http://localhost:3000" }

    puts ""
    puts "Open this within 15 minutes, on the device you want to set up:"
    puts ""
    puts "  #{origin}/setup/#{token}"
    puts ""
    puts "It opens the wizard for half an hour. Until someone walks it, this"
    puts "Diaberry shows strangers nothing but a closed door."
    puts ""
  end
end
