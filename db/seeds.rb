# The default tag library (SPEC §3.8). Idempotent: safe to re-run.
Tag.seed_library!
puts "Tags: #{Tag.ordered.pluck(:name).join(', ')}"
