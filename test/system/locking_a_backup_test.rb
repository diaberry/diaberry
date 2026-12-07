require "application_system_test_case"

# Downloading a full backup, in a browser (SPEC §8.8 item 6, §8.12.7): the card
# that opens from the button, the password in its first box and the second box
# that proves it was read, the mistakes said before the device is asked, and the
# file that is only asked for once both agree.
#
# What the browser saves is the browser's business, so what is read here is what
# the server answered: the one request that carried a passkey and a password.
class LockingABackupTest < ApplicationSystemTestCase
  setup do
    skip AgeArchives::LOCK_SKIP unless Berry::Lock.available?

    @user = create_user(name: "Locked Larsen", timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    register_a_passkey
    sign_in_through_recovery
    @answers = []
    @subscription = ActiveSupport::Notifications.subscribe("process_action.action_controller") do |*, payload|
      @answers << payload.slice(:action, :status) if payload[:controller] == "ExportController"
    end
  end

  teardown { ActiveSupport::Notifications.unsubscribe(@subscription) if @subscription }

  # The recovery link signs in without registering anything, so the passkey list
  # needs one of its own.
  def register_a_passkey
    client = WebAuthn::FakeClient.new(WebAuthn.configuration.allowed_origins.first)
    raw = client.create(challenge: WebAuthn::Credential.options_for_create(
      user: { id: @user.webauthn_id, name: @user.name }
    ).challenge)
    credential = WebAuthn::Credential.from_create(raw)
    @user.passkeys.create!(external_id: credential.id, public_key: credential.public_key,
                           sign_count: 0, nickname: "Mac")
  end

  PASSWORD_BOX = "#lock-export input[name='lock[password]']".freeze
  CONFIRM_BOX = "#lock-export input[name='lock[password_confirmation]']".freeze

  def open_the_card
    scroll_to find("#export")
    settle_motion
    click_on "Download a full backup"
    assert_selector "#lock-export", visible: :visible
  end

  def press_lock_and_download = click_on "Lock and download"

  def backups_served = @answers.count { it[:action] == "berry" && it[:status] == 200 }

  test "the button opens a card that suggests a password, and nothing downloads yet" do
    with_virtual_authenticator do
      visit profile_path
      assert_no_selector "#lock-export", visible: :visible
      assert_text "Only full backups are encrypted."

      open_the_card

      within "#lock-export" do
        assert_text "Lock this backup with a password"
        assert_text "If you forget it, nobody can open the file, not even Diaberry."
        suggestion = find(:css, "input[name='lock[password]']").value
        assert_match(/\A\w{4}(-\w{4}){4}\z/, suggestion, "twenty characters in groups of four, readable aloud")
        assert_equal "", find(:css, "input[name='lock[password_confirmation]']").value
        assert_button "Copy"
        assert_button "Lock and download"
        assert_button "Cancel"
      end

      # The line under the buttons goes while the card is open, and the card says
      # what it is about; it comes back with the card shut.
      assert_no_text "Only full backups are encrypted."
      assert_equal 0, backups_served

      click_on "Cancel"
      assert_no_selector "#lock-export", visible: :visible
      assert_text "Only full backups are encrypted."
    end
  end

  test "a second box that does not agree is said before the device is asked, and nothing is sent" do
    with_virtual_authenticator do
      visit profile_path
      open_the_card

      press_lock_and_download
      assert_selector "#lock-export .field-error", text: "The two passwords are not the same."
      assert_no_text "Waiting for your device"

      find(CONFIRM_BOX).set("something else altogether, then")
      press_lock_and_download
      assert_selector "#lock-export .field-error", text: "The two passwords are not the same."
      assert_equal 0, @answers.size, "the server heard nothing"
    end
  end

  test "a password of your own must be long enough and varied enough, and is said so in place" do
    with_virtual_authenticator do
      visit profile_path
      open_the_card

      find(PASSWORD_BOX).set("too short")
      find(CONFIRM_BOX).set("too short")
      press_lock_and_download
      assert_selector "#lock-export .field-error", text: "Use at least 16 characters, or keep the suggested password."

      find(PASSWORD_BOX).set("a" * 20)
      find(CONFIRM_BOX).set("a" * 20)
      press_lock_and_download
      assert_selector "#lock-export .field-error", text: "That is too easy to guess. Use more different characters."
      assert_equal 0, @answers.size
    end
  end

  test "agreeing passwords ask the device and the file is served locked, then the card is wiped" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      open_the_card

      suggestion = find(PASSWORD_BOX).value
      find(CONFIRM_BOX).set(suggestion)
      press_lock_and_download

      page.document.synchronize(10) do
        raise Capybara::ExpectationNotMet, "the file was not asked for yet" unless backups_served == 1
      end
      assert_selector "#lock-export", visible: :hidden, wait: 5
      assert_no_selector ".field-error", visible: :visible

      # Opened again, nothing of what was typed is still in the page: the second
      # box is empty and the first is back to what the page was drawn with.
      click_on "Download a full backup"
      assert_selector "#lock-export", visible: :visible
      assert_equal "", find(CONFIRM_BOX).value
    end
  end

  test "a password typed over the suggestion is the one that is used" do
    with_virtual_authenticator do
      visit profile_path
      click_on "Add a passkey"
      assert_selector ".passkey-row", count: 2
      open_the_card

      own = "my own long enough password 1"
      find(PASSWORD_BOX).set(own)
      find(CONFIRM_BOX).set(own)
      press_lock_and_download

      page.document.synchronize(10) do
        raise Capybara::ExpectationNotMet, "the file was not asked for yet" unless backups_served == 1
      end
    end
  end

  test "cancelling shuts the card and leaves what was typed behind" do
    with_virtual_authenticator do
      visit profile_path
      open_the_card

      find(CONFIRM_BOX).set("half of a password")
      click_on "Cancel"
      assert_no_selector "#lock-export", visible: :visible

      click_on "Download a full backup"
      assert_equal "", find(CONFIRM_BOX).value
      assert_equal 0, @answers.size
    end
  end

  test "on a phone the card fits and its buttons are reachable" do
    resize_to PHONE
    visit profile_path
    open_the_card

    assert_button "Lock and download"
    assert_button "Cancel"
    assert_not page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth"), "the page scrolls sideways"
    assert_not clipped?(PASSWORD_BOX), "the whole password has to be there to be read"
  end

  # The first box carries its Copy, and the two boxes are one shape (the setup
  # link's white box, a field tall): one width, one height, and the two buttons
  # are one pair of one size, not a pill beside an underlined link.
  test "the two boxes are one width and one height, and the two buttons are a pair" do
    visit profile_path
    open_the_card

    boxes = rects("#lock-export .lock__field")
    assert_equal 2, boxes.size
    assert_in_delta boxes[0]["width"], boxes[1]["width"], 1
    assert_in_delta boxes[0]["height"], boxes[1]["height"], 1

    copy = rects("#lock-export .lock__field--suggestion .pill").first
    assert_operator copy["right"], :<=, boxes[0]["right"], "the Copy is inside the box, not beside it"
    assert_not clipped?(PASSWORD_BOX), "the whole password has to be there to be read"

    buttons = rects("#lock-export .row .pill")
    assert_equal [ "Lock and download", "Cancel" ], all("#lock-export .row .pill").map(&:text)
    assert_in_delta buttons[0]["height"], buttons[1]["height"], 1
  end

  def rects(selector)
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll(#{selector.to_json})].map((el) => {
        const box = el.getBoundingClientRect()
        return { left: box.left, right: box.right, width: box.width, height: box.height }
      })
    JS
  end

  # Whether a field is showing less of its text than it holds.
  def clipped?(selector)
    page.evaluate_script("(() => { const el = document.querySelector(#{selector.to_json}); return el.scrollWidth > el.clientWidth })()")
  end
end
