namespace :patterns do
  desc "Print what the Patterns tab would say, as text (LENGTH=90 START=YYYY-MM-DD)"
  task preview: :environment do
    abort "patterns:preview never runs in production." if Rails.env.production?

    user = User.sole_user
    abort "There is no account yet." if user.nil?
    Current.user = user

    window = Patterns::Preview.window_for(length: ENV["LENGTH"], start: ENV["START"])
    puts Patterns::Preview.new(window, user: user)
  end
end
