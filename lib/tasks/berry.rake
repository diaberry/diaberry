namespace :berry do
  desc "Read a .berry file and say what is in it, or why it cannot be taken in. Writes nothing: bin/rails berry:check FILE=path"
  task check: :environment do
    path = ENV["FILE"].presence or abort "Give the file: bin/rails berry:check FILE=diaberry-2026-09-30.berry"
    abort "No such file: #{path}" unless File.file?(path)

    begin
      summary = Berry::Check.call(path)
    rescue Berry::Refused => refused
      abort "Refused (#{refused.where}): #{refused.message}"
    end

    puts "A Diaberry backup, format #{summary.format}#{", made by #{summary.app}" if summary.app}" \
         "#{", on #{summary.made_at.to_date}" if summary.made_at}."
    puts "Readings: #{summary.span ? "#{summary.span.first} to #{summary.span.last}" : "none"}"
    summary.counts.each { |type, count| puts format("  %-18s %s", type, count.to_s.reverse.scan(/\d{1,3}/).join(",").reverse) }
    puts "  #{summary.skipped} record#{"s" unless summary.skipped == 1} of a kind this Diaberry does not know, skipped." if summary.skipped.positive?
  end

  desc "Take a .berry into the account that exists: what you wrote is replaced, no reading is deleted. bin/rails berry:restore FILE=path (CONFIRM=1 in production)"
  task restore: :environment do
    path = ENV["FILE"].presence or abort "Give the file: bin/rails berry:restore FILE=diaberry-2026-09-30.berry"
    abort "No such file: #{path}" unless File.file?(path)
    abort "Production: this replaces everything the account has written. Say so with CONFIRM=1." if Rails.env.production? && ENV["CONFIRM"] != "1"

    user = User.sole_user or abort "There is no account to restore into. Finish the setup first, then restore."
    last = nil
    observer = lambda do |progress|
      next if progress[:phase].nil? || progress[:phase] == last

      puts "#{last = progress[:phase]}..."
    end

    begin
      result = Berry::Restore.new(path, user: user, observer: observer).run
    rescue Berry::Refused => refused
      abort "Refused (#{refused.where}): #{refused.message}"
    rescue Berry::Restore::Failed => failed
      abort "Stopped (#{failed.message}). It is safe to run it again."
    end

    puts "Done."
    result.inserted.each { |type, count| puts format("  %-18s %s added, %s already there", type, count, result.skipped[type]) }
  end
end
