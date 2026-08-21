# The default tag library (PLAN §3.8). Idempotent: safe to re-run.
Tag.seed_library!
puts "Tags: #{Tag.ordered.pluck(:name).join(', ')}"
