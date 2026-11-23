namespace :images do
  desc "Strip identifying metadata (GPS, camera, owner, XMP...) from stored images. DRY_RUN=1 to only report."
  task strip_metadata: :environment do
    dry_run = ENV["DRY_RUN"].present?
    stats = Hash.new(0)

    ImageMetadataBackfill.blobs.find_each do |blob|
      result = ImageMetadataBackfill.process(blob, dry_run: dry_run)
      stats[result] += 1
      puts "#{result}: blob #{blob.id} (#{blob.filename})" if result.in?(%i[stripped would_strip failed])
    end

    puts "#{"[DRY RUN] " if dry_run}#{stats.map { |k, v| "#{k}=#{v}" }.join(" ")}"
  end
end
