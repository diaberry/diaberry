namespace :diaberry do
  desc "Rewrite every source_uid onto the identity rules (SPEC §5.6)"
  task rekey: :environment do
    counts = Diaberry::Rekey.run!(log: ->(line) { puts line })
    puts "rekeyed #{counts[:readings]} readings and #{counts[:treatments]} treatments"
  end
end
