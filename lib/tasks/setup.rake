namespace :diaberry do
  desc "Print a link that opens the setup wizard on a gated deployment (run this over SSH)"
  task setup_link: :environment do
    if Passkey.exists?
      abort "This Diaberry is already set up. To add a device, run bin/rails diaberry:recovery."
    end

    puts ""
    puts "Open this on the device you want to set up:"
    puts ""
    puts "  #{SetupLink.url}"
    puts ""
    puts "It opens the wizard for half an hour, and the link itself stays"
    puts "good until the account is claimed — it is also printed in the"
    puts "server log on every boot. Until someone walks the wizard, this"
    puts "Diaberry shows strangers nothing but a closed door."
    puts ""
  end
end
