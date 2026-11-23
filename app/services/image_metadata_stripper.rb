# Removes identifying metadata (GPS, camera make/model/serial, artist, copyright,
# timestamps, software, maker notes, embedded thumbnails, XMP, IPTC, PNG text)
# from uploaded images before they are stored.
#
# Kept on purpose:
# - EXIF Orientation, so photos still display the right way up
# - the ICC colour profile, so colours (paint swatches!) render correctly
#
# libvips rebuilds a minimal EXIF block on save; the result is verified against
# ALLOWED_EXIF_TAGS and rejected if anything else survives.
class ImageMetadataStripper
  class Error < StandardError; end

  FORMATS = {
    "image/jpeg" => {suffix: ".jpg", options: {Q: 90}},
    "image/png" => {suffix: ".png", options: {}},
    "image/webp" => {suffix: ".webp", options: {Q: 90}}
  }.freeze

  METADATA_FIELDS = /\A(exif-|xmp-data|iptc-data|ipct-data|photoshop-data|png-comment-|gif-comment|jpeg-thumbnail)/

  # Technical, non-identifying tags libvips writes when regenerating EXIF.
  ALLOWED_EXIF_TAGS = %w[
    Orientation XResolution YResolution ResolutionUnit YCbCrPositioning
    ExifVersion ComponentsConfiguration FlashpixVersion ColorSpace
    PixelXDimension PixelYDimension
  ].freeze

  def self.supports?(content_type)
    FORMATS.key?(content_type)
  end

  # Metadata fields on a Vips::Image that aren't on the keep list.
  def self.identifying_fields(image)
    image.get_fields.grep(METADATA_FIELDS).reject do |field|
      field == "exif-data" || ALLOWED_EXIF_TAGS.include?(field.sub(/\Aexif-ifd\d-/, ""))
    end
  end

  # Returns a cleaned Tempfile in the same format as the input.
  def self.call(io, content_type)
    new(io, content_type).call
  end

  # Wraps any Active Storage attachable (or array of them) so new image uploads
  # are cleaned before Active Storage computes the checksum and uploads them.
  # Already-stored blobs and signed ids pass through untouched.
  def self.sanitize_attachable(attachable)
    return attachable.map { |item| sanitize_attachable(item) } if attachable.is_a?(Array)

    io, filename = extract_io(attachable)
    return attachable unless io

    content_type = Marcel::MimeType.for(io, name: filename)
    io.rewind
    return attachable unless supports?(content_type)

    {io: call(io, content_type), filename: filename, content_type: content_type}
  end

  def self.extract_io(attachable)
    case attachable
    when ActionDispatch::Http::UploadedFile, Rack::Test::UploadedFile
      [attachable.tempfile, attachable.original_filename]
    when Hash
      attachable[:io] ? [attachable[:io], attachable[:filename].to_s] : nil
    when File
      [attachable, File.basename(attachable.path)]
    when Pathname
      [attachable.open("rb"), attachable.basename.to_s]
    end
  end
  private_class_method :extract_io

  def initialize(io, content_type)
    @io = io
    @format = FORMATS.fetch(content_type) { raise Error, "Unsupported image type: #{content_type}" }
    @content_type = content_type
  end

  def call
    image = load_image
    orientation = image.get("orientation") if image.get_typeof("orientation").nonzero?

    clean = image.mutate do |m|
      image.get_fields.grep(METADATA_FIELDS).each { |field| m.remove!(field) }
      m.set_type!(GObject::GINT_TYPE, "orientation", orientation) if orientation
    end

    buffer = clean.write_to_buffer(@format[:suffix], **@format[:options], **keep_option)
    verify!(buffer)
    to_tempfile(buffer)
  rescue Vips::Error => e
    raise Error, "Could not process image: #{e.message}"
  end

  private

  # libvips < 8.15 has no `keep`; it writes whatever metadata is left on the
  # image, which after the removal above is the same set. verify! guards both.
  def keep_option
    Vips.at_least_libvips?(8, 15) ? {keep: %i[exif icc]} : {}
  end

  def load_image
    data = @io.read
    @io.rewind if @io.respond_to?(:rewind)
    # n: -1 keeps every frame of animated WebP
    options = (@content_type == "image/webp") ? {n: -1} : {}
    Vips::Image.new_from_buffer(data, "", **options)
  end

  def verify!(buffer)
    leftovers = self.class.identifying_fields(Vips::Image.new_from_buffer(buffer, ""))
    raise Error, "Metadata survived stripping: #{leftovers.join(", ")}" if leftovers.any?
  end

  def to_tempfile(buffer)
    tempfile = Tempfile.new(["stripped", @format[:suffix]], binmode: true)
    tempfile.write(buffer)
    tempfile.rewind
    tempfile
  end
end
