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
end
