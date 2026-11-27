# The error pages under public/ are written from one source (SPEC §7.8), so
# the look cannot drift between five hand-kept copies. Run this after editing
# `ErrorPages`, `errors/_page.html.erb` or `error_pages.css` — a test fails if
# the files and their sources disagree.
namespace :errors do
  desc "Write public/{400,404,422,500,offline}.html from ErrorPages"
  task bundle: :environment do
    ErrorPages.write!
    ErrorPages.files.each { |page| puts "wrote public/#{page.file}" }
  end
end
