require "test_helper"

class OnBoardSampleTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 25)

  def sample(uid, at, **overrides)
    { sampled_at: at, day: at.to_date, iob: 1.0, source_uid: uid }.merge(overrides)
  end

  test "importing twice leaves one row per document" do
    rows = [
      sample("ds-1", Time.utc(2026, 8, 25, 8, 0)),
      sample("ds-2", Time.utc(2026, 8, 25, 8, 5))
    ]
    OnBoardSample.import(rows)
    OnBoardSample.import(rows)

    assert_equal 2, OnBoardSample.count
  end

  # The loop uploads in bursts, and two documents seconds apart — sometimes
  # sharing a timestamp exactly — are two samples, not one
  # (lib/reference/NIGHTSCOUT-DATA.md §4).
  test "documents sharing a timestamp are both kept" do
    at = Time.utc(2026, 8, 25, 8, 0)
    OnBoardSample.import([ sample("ds-1", at, iob: 1.2), sample("ds-2", at, iob: 1.3) ])

    assert_equal 2, OnBoardSample.count
  end

  test "a re-sync writes the newer numbers onto the same row" do
    at = Time.utc(2026, 8, 25, 8, 0)
    OnBoardSample.import([ sample("ds-1", at, iob: 1.0, cob: 12.0) ])
    OnBoardSample.import([ sample("ds-1", at, iob: 1.4, cob: 8.0) ])

    row = OnBoardSample.sole
    assert_in_delta 1.4, row.iob, 0.0001
    assert_in_delta 8.0, row.cob, 0.0001
  end

  # The whole reason for the table: the loop's net IOB goes below zero
  # whenever it has been holding delivery back, and that has to survive the
  # round trip intact rather than being clamped anywhere on the way in.
  test "a negative net insulin on board round-trips" do
    OnBoardSample.import([
      sample("ds-neg", Time.utc(2026, 8, 25, 3, 0),
             iob: -0.412, basal_iob: -0.688, bolus_iob: 0.276)
    ])

    row = OnBoardSample.sole
    assert_in_delta(-0.412, row.iob, 0.0001)
    assert_in_delta(-0.688, row.basal_iob, 0.0001)
    assert_in_delta 0.276, row.bolus_iob, 0.0001
  end

  test "the nullable columns stay nil when a document did not carry them" do
    OnBoardSample.import([ sample("ds-thin", Time.utc(2026, 8, 25, 3, 0)) ])

    row = OnBoardSample.sole
    assert_nil row.cob
    assert_nil row.basal_iob
    assert_nil row.device
  end

  test "on and between select by the denormalized day" do
    OnBoardSample.import([
      sample("ds-a", Time.utc(2026, 8, 24, 8, 0)),
      sample("ds-b", Time.utc(2026, 8, 25, 8, 0)),
      sample("ds-c", Time.utc(2026, 8, 26, 8, 0))
    ])

    assert_equal [ "ds-b" ], OnBoardSample.on(DAY).pluck(:source_uid)
    assert_equal %w[ds-a ds-b], OnBoardSample.between(DAY - 1, DAY).chronological.pluck(:source_uid)
  end

  test "chronological orders by the sample time, not the import order" do
    OnBoardSample.import([
      sample("ds-late", Time.utc(2026, 8, 25, 9, 0)),
      sample("ds-early", Time.utc(2026, 8, 25, 7, 0))
    ])

    assert_equal %w[ds-early ds-late], OnBoardSample.chronological.pluck(:source_uid)
  end

  test "importing nothing touches nothing" do
    assert_equal 0, OnBoardSample.import([])
  end
end
