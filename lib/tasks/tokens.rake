# The design tokens live in seven small files, which is how they come from the
# design system and how they are worth reading. The browser should not pay seven
# round trips for them, so they are concatenated into the single stylesheet the
# page links. Run this after editing any of them — a test fails if the bundle
# and its sources drift apart.
namespace :tokens do
  desc "Concatenate tokens/*.css into the single stylesheet the page links"
  task bundle: :environment do
    Tokens.write!
    puts "wrote #{Tokens::BUNDLE.relative_path_from(Rails.root)} (#{Tokens::BUNDLE.size} bytes)"
  end
end
