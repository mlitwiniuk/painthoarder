# Strips identifying metadata from images before they're attached.
#
#   class ProjectUpdate < ApplicationRecord  # ApplicationRecord includes this concern
#     has_many_attached :photos
#     strip_image_metadata :photos
#   end
#
# Active Storage routes both `record.photos.attach(...)` and `record.photos = ...`
# through the generated `photos=` setter, so overriding it covers every path.
# Files that can't be processed are dropped and reported as a validation error.
module StripsImageMetadata
  extend ActiveSupport::Concern

  FAILED = Object.new.freeze

  class_methods do
    def strip_image_metadata(*names)
      validate :validate_image_metadata_stripping
      setters = Module.new do
        names.each do |name|
          define_method(:"#{name}=") do |attachable|
            sanitized = sanitize_image_attachable(name, attachable)
            # A failed single file must not fall through as nil (that would detach the current one)
            super(sanitized) unless sanitized.equal?(FAILED)
          end
        end
      end
      prepend setters
    end
  end

  private

  def sanitize_image_attachable(name, attachable)
    if attachable.is_a?(Array)
      attachable.map { |item| sanitize_image_attachable(name, item) }.reject { |item| item.equal?(FAILED) }
    else
      ImageMetadataStripper.sanitize_attachable(attachable)
    end
  rescue ImageMetadataStripper::Error => e
    Rails.logger.warn("[StripsImageMetadata] #{self.class.name}##{name}: #{e.message}")
    (@image_metadata_failures ||= Set.new) << name
    FAILED
  end

  def validate_image_metadata_stripping
    @image_metadata_failures&.each do |name|
      errors.add(name, "could not be processed as an image")
    end
  end
end
