require "test_helper"

class ImageMetadataBackfillTest < ActiveSupport::TestCase
  # Simulate a photo stored before stripping existed: bypass the setter override.
  def attach_raw_photo(project_update)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: File.open(file_fixture("exif_gps.jpg"), "rb"), filename: "old.jpg", content_type: "image/jpeg"
    )
    ActiveStorage::Attachment.create!(record: project_update, name: "photos", blob: blob)
    blob
  end

  test "strips existing blobs in place and is idempotent" do
    blob = attach_raw_photo(create(:project_update, project: create(:project)))
    old_checksum = blob.checksum

    assert_includes ImageMetadataBackfill.blobs, blob
    assert_equal :would_strip, ImageMetadataBackfill.process(blob, dry_run: true)
    assert_equal old_checksum, blob.reload.checksum

    assert_equal :stripped, ImageMetadataBackfill.process(blob)
    blob.reload
    refute_equal old_checksum, blob.checksum
    refute_includes blob.download, "SN123456"
    assert_equal 6, Vips::Image.new_from_buffer(blob.download, "").get("orientation")

    assert_equal :clean, ImageMetadataBackfill.process(blob)
  end

  test "only targets image blobs attached to known attachments" do
    unattached = ActiveStorage::Blob.create_and_upload!(
      io: File.open(file_fixture("exif_gps.jpg"), "rb"), filename: "stray.jpg", content_type: "image/jpeg"
    )

    refute_includes ImageMetadataBackfill.blobs, unattached
  end
end
