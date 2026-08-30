require "test_helper"

# What a follower app is allowed to ask for, and what it gets when it asks for
# something we do not answer (SPEC §5.11).
class Beacon::QueryTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 21, 12, 0)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to NOW
  end

  teardown { travel_back }

  test "count defaults per collection and caps at 1000" do
    assert_equal 10, parse({}, collection: :entries).count
    assert_equal 100, parse({}, collection: :treatments).count
    assert_equal 10, parse({}, collection: :devicestatus).count
    assert_equal 10, parse({}, collection: :profile).count

    assert_equal 250, parse({ "count" => "250" }, collection: :entries).count
    assert_equal 1000, parse({ "count" => "99999" }, collection: :entries).count
  end

  test "count=0 falls back to the default" do
    assert_equal 10, parse({ "count" => "0" }, collection: :entries).count
    assert_equal 10, parse({ "count" => "-4" }, collection: :entries).count
    assert_equal 10, parse({ "count" => "nonsense" }, collection: :entries).count
  end

  test "treatments answer a thousand once any find is present" do
    assert_equal 100, parse({}, collection: :treatments).count
    assert_equal 1000,
                 parse({ "find" => { "carbs" => { "$exists" => "true" } } },
                       collection: :treatments).count
    # An explicit count still wins.
    assert_equal 25,
                 parse({ "count" => "25", "find" => { "carbs" => { "$exists" => "true" } } },
                       collection: :treatments).count
  end

  test "find[date][$gte] in epoch ms bounds readings" do
    seed_readings
    at = NOW - 2.hours

    query = parse({ "find" => { "date" => { "$gte" => (at.to_f * 1000).round.to_s } } },
                  collection: :entries)

    assert_equal at, query.since
    assert_equal [ NOW - 1.hour, NOW - 2.hours ], query.readings.pluck(:measured_at)
  end

  test "find[dateString][$gte] in ISO bounds readings" do
    seed_readings

    query = parse({ "find" => { "dateString" => { "$gte" => (NOW - 90.minutes).iso8601 } } },
                  collection: :entries)

    assert_equal [ NOW - 1.hour ], query.readings.pluck(:measured_at)
  end

  test "find[created_at][$gt] with a plus-as-space offset parses" do
    seed_treatments
    # A client sent +02:00 and the query string ate the plus.
    bound = (NOW - 2.hours).in_time_zone("Europe/Oslo").iso8601.sub("+", " ")

    query = parse({ "find" => { "created_at" => { "$gt" => bound } } }, collection: :treatments)

    assert_equal NOW - 2.hours, query.since
    assert_equal [ NOW - 1.hour ], query.treatments.pluck(:occurred_at)
  end

  test "a bound older than seven days is clamped" do
    query = parse({ "find" => { "date" => { "$gte" => ((NOW - 40.days).to_f * 1000).round.to_s } } },
                  collection: :entries)

    assert_equal NOW - Beacon::Query::DEPTH, query.since
  end

  test "an unparseable bound is ignored rather than an error" do
    query = parse({ "find" => { "date" => { "$gte" => "yesterday-ish" } } }, collection: :entries)

    assert_equal NOW - Beacon::Query::DEPTH, query.since
    assert_nil query.until
  end

  test "unknown find keys and $and/$ne are ignored" do
    query = parse({ "find" => { "enteredBy" => { "$ne" => "Trio" },
                                "$and" => [ { "enteredBy" => { "$ne" => "Trio" } } ],
                                "somethingElse" => "42" } },
                  collection: :treatments)

    assert_nil query.event_type
    assert_empty query.exists
    assert_equal NOW - Beacon::Query::DEPTH, query.since
  end

  test "find[type]=sgv and find[eventType]=Temporary Target" do
    assert_equal "sgv", parse({ "find" => { "type" => "sgv" } }, collection: :entries).type
    assert_equal "Temporary Target",
                 parse({ "find" => { "eventType" => "Temporary Target" } },
                       collection: :treatments).event_type
  end

  test "find[carbs][$exists]=true keeps rows with carbs" do
    seed_treatments

    query = parse({ "find" => { "carbs" => { "$exists" => "true" } } }, collection: :treatments)

    assert_equal [ :carbs ], query.exists
    assert_equal [ NOW - 1.hour ], query.treatments.pluck(:occurred_at)

    # $exists=false is not a thing we answer.
    assert_empty parse({ "find" => { "carbs" => { "$exists" => "false" } } },
                       collection: :treatments).exists
  end

  test "Trio's $or delete shape yields eq_date_string" do
    query = parse({ "find" => { "$or" => {
      "0" => { "id" => { "$eq" => "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44" } },
      "1" => { "dateString" => { "$eq" => "2026-08-21T09:15:00.000Z" } }
    } } }, collection: :entries)

    assert_equal Time.utc(2026, 8, 21, 9, 15), query.eq_date_string
    assert_equal "6E1F0F04-6C0F-4E9B-9A6E-1B1F0D2C3A44", query.eq_client_id
  end

  test "a top-level created_at $eq is found too" do
    query = parse({ "find" => { "created_at" => { "$eq" => "2026-08-21T09:15:00.000Z" } } },
                  collection: :treatments)

    assert_equal Time.utc(2026, 8, 21, 9, 15), query.eq_created_at
  end

  test "newest first" do
    seed_readings

    assert_equal [ NOW - 1.hour, NOW - 2.hours, NOW - 3.hours ],
                 parse({}, collection: :entries).readings.pluck(:measured_at)
  end

  test "the depth cap bounds a query that asks for nothing" do
    GlucoseReading.import([ { measured_at: NOW - 30.days, value_mgdl: 120,
                              day: (NOW - 30.days).to_date, source_uid: "old" } ])
    seed_readings

    assert_equal 3, parse({}, collection: :entries).readings.count,
                 "nothing older than seven days is ever served"
  end

  private

  def parse(params, collection:) = Beacon::Query.parse(params, collection: collection)

  def seed_readings
    GlucoseReading.import((1..3).map do |hours|
      at = NOW - hours.hours
      { measured_at: at, value_mgdl: 120 + hours, day: at.to_date, source_uid: "r#{hours}" }
    end)
  end

  def seed_treatments
    Treatment.import([
      { occurred_at: NOW - 1.hour, day: NOW.to_date, kind: "carbs", carbs: 42.0,
        label: "Carb Correction", source_uid: "t1" },
      { occurred_at: NOW - 3.hours, day: NOW.to_date, kind: "bolus", insulin: 4.0,
        label: "Meal Bolus", source_uid: "t2" }
    ])
  end
end
