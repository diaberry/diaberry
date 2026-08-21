require "test_helper"

class Glucose::BucketsTest < ActiveSupport::TestCase
  LOW  = 70.0
  HIGH = 180.0

  def bucket(value) = Glucose::Buckets.classify(value, low: LOW, high: HIGH)

  test "the very-low boundary is 54, exclusive at the top" do
    assert_equal :vlow, bucket(53)
    assert_equal :vlow, bucket(53.9)
    assert_equal :low,  bucket(54)
  end

  test "the low band runs up to but not including the range floor" do
    assert_equal :low,    bucket(69)
    assert_equal :low,    bucket(69.9)
    assert_equal :target, bucket(70)
  end

  test "the range ceiling is inclusive" do
    assert_equal :target, bucket(180)
    assert_equal :high,   bucket(180.1)
    assert_equal :high,   bucket(181)
  end

  test "the very-high boundary is 250, inclusive at the bottom" do
    assert_equal :high,  bucket(250)
    assert_equal :vhigh, bucket(250.1)
    assert_equal :vhigh, bucket(400)
  end

  test "a custom range moves the target band, not the extremes" do
    assert_equal :low,    Glucose::Buckets.classify(80, low: 90.0, high: 160.0)
    assert_equal :target, Glucose::Buckets.classify(90, low: 90.0, high: 160.0)
    assert_equal :high,   Glucose::Buckets.classify(161, low: 90.0, high: 160.0)
    assert_equal :vlow,   Glucose::Buckets.classify(50, low: 90.0, high: 160.0)
    assert_equal :vhigh,  Glucose::Buckets.classify(300, low: 90.0, high: 160.0)
  end

  test "every bucket has a fill, a text colour and a label" do
    Glucose::Buckets::KEYS.each do |key|
      assert Glucose::Buckets.fill(key).present?
      assert Glucose::Buckets.text(key).present?
      assert Glucose::Buckets.label(key).present?
    end
  end

  test "range labels are written in the reader's own unit" do
    assert_equal "< 3.0", Glucose::Buckets.range_label(:vlow, low: LOW, high: HIGH, units: "mmol")
    assert_equal "3.9–10.0", Glucose::Buckets.range_label(:target, low: LOW, high: HIGH, units: "mmol")
    assert_equal "> 250", Glucose::Buckets.range_label(:vhigh, low: LOW, high: HIGH, units: "mgdl")
  end
end
