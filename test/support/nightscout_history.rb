# A Nightscout whose history is one reading at the start of every seven-day
# window, for the tests of the history walk (`Nightscout::Backfill`, SPEC §5.4).
#
# Which window a request is for is read off its `$lt` bound, counted back from
# `anchor` (where the walk's first window ends), so a test can say "this
# instance does not answer for the fifth window" and then read, afterwards,
# exactly which windows were asked for. A reading at the very start of its
# window is one the walk finds in a single request and without the half-second
# pause a second page would cost.
module NightscoutHistory
  WEEK = 7 * 86_400

  # `down`: window numbers (0 is the newest) the instance fails for, with
  # `failure`, whatever it is asked. `empty_from`: the first window number from
  # which the instance holds nothing, the way an instance with a short history
  # does. `empty`: window numbers that hold nothing and have history on both
  # sides, the way a sensor gap does.
  def serve_history(url:, anchor:, down: [], failure: { status: 500 }, empty_from: nil, empty: [])
    @windows_asked = []
    stub_request(:get, %r{#{url}/api/v1/entries}).to_return do |request|
      query = URI.decode_www_form(request.uri.query).to_h
      from = Time.at(query.fetch("find[date][$gte]").to_i / 1000.0).utc
      to = Time.at(query.fetch("find[date][$lt]").to_i / 1000.0).utc
      number = ((anchor - to) / WEEK).round
      @windows_asked << [ from, to ]

      next failure if down.include?(number)

      held = (empty_from && number >= empty_from) || empty.include?(number) ? [] : [ history_entry(from) ]
      { body: held.to_json, headers: { "Content-Type" => "application/json" } }
    end
    stub_request(:get, %r{#{url}/api/v1/treatments.json})
      .to_return(body: "[]", headers: { "Content-Type" => "application/json" })
  end

  # Every window the walk asked entries for, as [from, to], in order.
  def windows_asked = @windows_asked

  def history_entry(at)
    { "_id" => "e#{at.to_i}", "date" => (at.to_f * 1000).round, "sgv" => 120, "direction" => "Flat" }
  end

  # The union of the windows reaches from `from` to `to` with no hole in it.
  def assert_windows_cover(windows, from, to)
    reach = from
    windows.sort_by(&:first).each { |start, finish| reach = [ reach, finish ].max if start <= reach }

    assert_operator reach, :>=, to, "no window was asked for between #{reach.utc.iso8601} and #{to.utc.iso8601}"
  end
end
