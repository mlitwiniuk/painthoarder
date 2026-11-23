require "test_helper"

class ImageMetadataStripperTest < ActiveSupport::TestCase
  IDENTIFYING_STRINGS = ["Jane Painter", "iPhone 17 Pro", "SN123456", "dc:creator", "Apple"].freeze

  setup do
    @fixture = file_fixture("exif_gps.jpg")
  end

  def strip(content_type = "image/jpeg")
    File.open(@fixture, "rb") { |io| ImageMetadataStripper.call(io, content_type) }
  end

  def fields_of(io)
    io.rewind
    Vips::Image.new_from_buffer(io.read, "").then { |image| [image, image.get_fields] }
  end

  test "fixture really carries identifying metadata" do
    image = Vips::Image.new_from_file(@fixture.to_s)
    assert_includes image.get_fields, "exif-ifd3-GPSLatitude"
    assert_includes image.get_fields, "xmp-data"
    assert ImageMetadataStripper.identifying_fields(image).any?
  end

  test "removes GPS, camera, owner, timestamps and XMP" do
    stripped = strip
    image, fields = fields_of(stripped)

    assert_empty ImageMetadataStripper.identifying_fields(image)
    refute fields.any? { |f| f.start_with?("exif-ifd3-") }, "GPS IFD survived"
    %w[exif-ifd0-Make exif-ifd0-Model exif-ifd0-Artist exif-ifd0-Copyright
      exif-ifd2-BodySerialNumber exif-ifd2-DateTimeOriginal xmp-data].each do |field|
      refute_includes fields, field
    end

    stripped.rewind
    bytes = stripped.read
    IDENTIFYING_STRINGS.each { |s| refute_includes bytes, s, "#{s.inspect} found in raw bytes" }
  end

  test "keeps orientation without rotating pixels" do
    image, _fields = fields_of(strip)

    assert_equal 6, image.get("orientation")
    assert_equal [40, 20], [image.width, image.height]
  end

  test "keeps the ICC colour profile" do
    _image, fields = fields_of(strip)
    assert_includes fields, "icc-profile-data"
  end

  test "round-trips PNG and WebP in their own format" do
    source = Vips::Image.new_from_file(@fixture.to_s)
    {"image/png" => ".png", "image/webp" => ".webp"}.each do |content_type, suffix|
      input = StringIO.new(source.write_to_buffer(suffix, keep: :all))
      output = ImageMetadataStripper.call(input, content_type)
      output.rewind

      assert_equal content_type, Marcel::MimeType.for(output)
      image, _fields = fields_of(output)
      assert_empty ImageMetadataStripper.identifying_fields(image), "#{content_type} kept metadata"
      assert_equal 6, image.get("orientation")
    end
  end

  test "also strips on libvips older than 8.15 (no keep option)" do
    Vips.stubs(:at_least_libvips?).returns(true) # ruby-vips probes other versions internally
    Vips.stubs(:at_least_libvips?).with(8, 15).returns(false)
    image, fields = fields_of(strip)

    assert_empty ImageMetadataStripper.identifying_fields(image)
    assert_equal 6, image.get("orientation")
    assert_includes fields, "icc-profile-data"
  end

  test "raises on undecodable data" do
    assert_raises(ImageMetadataStripper::Error) do
      ImageMetadataStripper.call(StringIO.new("not really a jpeg"), "image/jpeg")
    end
  end

  test "sanitize_attachable cleans uploaded files and keeps the filename" do
    upload = Rack::Test::UploadedFile.new(@fixture, "image/jpeg")
    result = ImageMetadataStripper.sanitize_attachable(upload)

    assert_equal "exif_gps.jpg", result[:filename]
    assert_equal "image/jpeg", result[:content_type]
    image, _fields = fields_of(result[:io])
    assert_empty ImageMetadataStripper.identifying_fields(image)
  end

  test "sanitize_attachable sniffs content type instead of trusting the client" do
    upload = Rack::Test::UploadedFile.new(@fixture, "image/png", original_filename: "photo.png")
    result = ImageMetadataStripper.sanitize_attachable(upload)

    assert_equal "image/jpeg", result[:content_type]
  end

  test "sanitize_attachable passes through blobs, signed ids, nil and non-images" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "a.txt")
    text = {io: StringIO.new("plain text"), filename: "notes.txt"}

    assert_same blob, ImageMetadataStripper.sanitize_attachable(blob)
    assert_equal blob.signed_id, ImageMetadataStripper.sanitize_attachable(blob.signed_id)
    assert_nil ImageMetadataStripper.sanitize_attachable(nil)
    assert_same text, ImageMetadataStripper.sanitize_attachable(text)
  end
end
