require "test_helper"

class StripsImageMetadataTest < ActiveSupport::TestCase
  def upload(name = "exif_gps.jpg", content_type = "image/jpeg")
    Rack::Test::UploadedFile.new(file_fixture(name), content_type)
  end

  def stored_identifying_fields(attachment)
    ImageMetadataStripper.identifying_fields(Vips::Image.new_from_buffer(attachment.download, ""))
  end

  test "photos attached to a project update are stored without identifying metadata" do
    project_update = create(:project_update, project: create(:project))
    project_update.photos.attach(upload)

    photo = project_update.reload.photos.first
    assert_empty stored_identifying_fields(photo)
    assert_equal "exif_gps.jpg", photo.filename.to_s
    refute_includes photo.download, "SN123456"
  end

  test "covers assignment as well as attach" do
    project = create(:project)
    project.update!(cover_photo: upload)

    assert_empty stored_identifying_fields(project.reload.cover_photo)
  end

  test "existing photos are kept when new ones are attached" do
    project_update = create(:project_update, project: create(:project))
    project_update.photos.attach(upload)
    project_update.photos.attach(upload)

    assert_equal 2, project_update.reload.photos.count
  end

  test "corrupt image fails validation instead of being stored" do
    project_update = create(:project_update, project: create(:project))
    corrupt = Rack::Test::UploadedFile.new(StringIO.new("\xFF\xD8\xFFnot a real jpeg".b), "image/jpeg",
      original_filename: "broken.jpg")

    refute project_update.photos.attach(corrupt)
    assert_includes project_update.errors[:photos], "could not be processed as an image"
    assert_equal 0, project_update.reload.photos.count
  end

  test "a failed single upload does not detach the current file" do
    project = create(:project)
    project.update!(cover_photo: upload)
    corrupt = Rack::Test::UploadedFile.new(StringIO.new("\xFF\xD8\xFFnope".b), "image/jpeg",
      original_filename: "broken.jpg")

    refute project.update(cover_photo: corrupt)
    assert project.reload.cover_photo.attached?
  end
end
