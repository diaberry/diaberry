require "test_helper"

# The one irreversible thing that can be done to the account (SPEC §6.5). What
# it promises on screen is that Diaberry is empty again, so what is asked here
# is whether it is.
class AccountTest < ActiveSupport::TestCase
  def every_model
    Rails.application.eager_load!
    ApplicationRecord.descendants.reject(&:abstract_class?)
  end

  # The list this replaced held eighteen models, and the seven it missed were
  # some of the most personal rows there are: the Therapy sheet, every
  # experiment, every ignored pattern and every home and trip.
  test "erasing leaves nothing behind" do
    seed_one_of_everything

    # The seed has to cover every model, or a model added later would pass
    # this test by being empty to begin with.
    assert_empty every_model.select { it.count.zero? }.map(&:name),
                 "seed_one_of_everything holds no row of these"

    Account.erase!

    assert_empty every_model.reject { it.count.zero? }.map(&:name),
                 "these still hold rows after the erase"
  end

  test "the list is reachable, and dev:reset reads the same one" do
    assert_same Account::ERASED_IN_ORDER, Diaberry::DevReset::MODELS
  end

  # A fresh install starts counting from one; ids that carried on from the old
  # account would say how much was in it (SPEC §6.5).
  test "ids start from one again for every table that was erased" do
    seed_one_of_everything
    assert_operator Tag.create!(name: "Late").id, :>, 1

    Account.erase!

    assert_equal 1, Tag.create!(name: "First").id
    assert_equal 1, User.create!(name: "Someone new", timezone: "UTC").id
  end
end
