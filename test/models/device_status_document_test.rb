require "test_helper"

class DeviceStatusDocumentTest < ActiveSupport::TestCase
  test "the document round-trips through encryption as a Hash" do
    stored = { "_id" => "ds-1", "device" => "Trio",
               "openaps" => { "iob" => { "iob" => 3.421, "basaliob" => -0.412 } },
               "pump" => { "reservoir" => 132.5 } }

    row = DeviceStatusDocument.create!(recorded_at: Time.current, source_uid: "ds-1",
                                       device: "Trio", document: stored)

    assert_equal stored, row.reload.document
    assert_in_delta(-0.412, row.document.dig("openaps", "iob", "basaliob"), 0.0001)

    raw = DeviceStatusDocument.connection.select_value(
      "SELECT document FROM device_status_documents WHERE id = #{row.id}"
    )
    # The loop's own numbers are health data like any other.
    assert_no_match(/basaliob/, raw.to_s)
  end
end
