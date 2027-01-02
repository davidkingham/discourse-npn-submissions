# frozen_string_literal: true

module DiscourseNpnSubmissions
  class SubmissionSerializer < ::ApplicationSerializer
    attributes :id,
               :submission_type,
               :critique_style,
               :status,
               :title,
               :data,
               :images,
               :alternates,
               :pdf,
               :representative_image,
               :metadata_screenshot,
               :raw_file,
               :missing_files,
               :topic_id,
               :topic_url,
               :error_message,
               :client_timezone,
               :created_at,
               :updated_at,
               :submitted_at

    def topic_url
      "/t/#{object.topic_id}"
    end

    def include_topic_url?
      object.topic_id.present?
    end

    def include_missing_files?
      DraftStore::RESUMABLE_STATUSES.include?(object.status)
    end

    def missing_files
      object.missing_files(scope.user)
    end

    # Hydrated uploads so a draft can be reloaded into the form with its
    # thumbnails intact — the raw `data.images` only stores upload ids/notes.
    def images
      usable_entries(object.image_entries).map do |entry|
        upload = entry[:upload]
        {
          id: upload.id,
          url: upload.url,
          original_filename: upload.original_filename,
          width: upload.width,
          height: upload.height,
          note: entry[:note],
        }
      end
    end

    def metadata_screenshot
      upload = usable(object.metadata_screenshot_upload)
      return nil unless upload

      { id: upload.id, url: upload.url, original_filename: upload.original_filename }
    end

    def raw_file
      upload = usable(object.raw_file_upload)
      return nil unless upload

      {
        id: upload.id,
        url: upload.url,
        original_filename: upload.original_filename,
        width: upload.width,
        height: upload.height,
      }
    end

    # Hydrated project alternates and PDF, so a project draft can be reloaded
    # into the form. Empty / nil for non-project submissions.
    def alternates
      usable_entries(object.alternate_entries).map do |entry|
        upload = entry[:upload]
        {
          id: upload.id,
          url: upload.url,
          original_filename: upload.original_filename,
          width: upload.width,
          height: upload.height,
          note: entry[:note],
        }
      end
    end

    def pdf
      upload = usable(object.pdf_upload)
      return nil unless upload

      {
        id: upload.id,
        url: upload.url,
        original_filename: upload.original_filename,
        human_filesize: ActiveSupport::NumberHelper.number_to_human_size(upload.filesize),
      }
    end

    def representative_image
      upload = usable(object.representative_image_upload)
      return nil unless upload

      { id: upload.id, url: upload.url, original_filename: upload.original_filename }
    end

    private

    # A draft comes with the files that the form can post, by the same rule as
    # Submitter.validate_upload_ownership!. A post was checked when it was saved,
    # and can hold a photograph that a moderator put in.
    def usable_entries(entries)
      return entries if object.status == "submitted"

      uploads = entries.map { |entry| entry[:upload] }
      usable = Submitter.accessible_uploads(scope.user, uploads).to_set
      entries.select { |entry| usable.include?(entry[:upload]) }
    end

    def usable(upload)
      usable_entries([{ upload: upload }]).dig(0, :upload) if upload
    end
  end
end
