# Re-encodes stored originals without identifying metadata. Idempotent: clean blobs are skipped.
module ImageMetadataBackfill
  ATTACHMENTS = {
    "ProjectUpdate" => "photos",
    "Project" => "cover_photo",
    "Brand" => "logo",
    "Paint" => "image"
  }.freeze

  module_function

  def blobs
    attachments = ATTACHMENTS
      .map { |record_type, name| ActiveStorage::Attachment.where(record_type: record_type, name: name) }
      .reduce(:or)
    ActiveStorage::Blob
      .where(content_type: ImageMetadataStripper::FORMATS.keys)
      .where(id: attachments.select(:blob_id))
  end

  # Returns :clean, :stripped, :would_strip or :failed
  def process(blob, dry_run: false)
    data = blob.download
    return :clean unless identifying_metadata?(data)
    return :would_strip if dry_run

    stripped = ImageMetadataStripper.call(StringIO.new(data), blob.content_type)
    blob.upload(stripped, identify: false) # same key; recomputes checksum + byte_size
    blob.save!
    :stripped
  rescue ImageMetadataStripper::Error, Vips::Error, ActiveStorage::FileNotFoundError => e
    warn "blob #{blob.id}: #{e.class}: #{e.message}"
    :failed
  ensure
    stripped&.close!
  end

  def identifying_metadata?(data)
    ImageMetadataStripper.identifying_fields(Vips::Image.new_from_buffer(data, "")).any?
  end
end
