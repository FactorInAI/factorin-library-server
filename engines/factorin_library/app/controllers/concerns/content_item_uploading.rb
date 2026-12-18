# frozen_string_literal: true

# Shared "upload many" body for every kind whose interstitial has a drop zone.
# One file becomes one record, as a synced drive's would: markdown becomes
# whatever the form makes, and everything else becomes an attachment, because
# the extension is what the bytes are.
#
# The caller supplies only what differs — its service call (via the block), the
# label used in flash copy, and where to send the user afterwards. Which kind
# markdown becomes is the block's answer, which is why the same drop makes a
# note on the note form and a prompt on the prompt form.
module ContentItemUploading
  extend ActiveSupport::Concern

  # The picker offers everything: whatever is dropped in has somewhere to land.
  # NewContent::PageComponent reads this for its drop zone's accept attribute.
  ACCEPT = "*/*"

  # Markdown extensions the name derivation strips before ContentItem puts back
  # the canonical .md. Wider than ContentItem::MARKDOWN_EXTENSIONS on purpose:
  # .mdown and .txt are not *kinds* of markdown to the drive, but a file named
  # either is being uploaded as one here, and normalizing the name is all this
  # does. Which kind it becomes is decided by ContentItem.markdown_name?.
  EXTENSIONS = /\.(md|markdown|mdown|txt)\z/i

  private

  # kind:        singular label for flash copy ("note")
  # retry_path:  where to send the user when the batch is rejected outright
  # index_path:  destination when the batch created nothing
  # destination: ->(record) { path } for the last markdown record created; an
  #              attachment's is its own page, whichever form it came through
  #
  # Yields (name:, body:, frontmatter:) for each markdown file and expects the
  # created record back; everything else is stored as an attachment without
  # being yielded, and handed to the host's after_attachment_uploaded
  # (ContentItemControl). Only a file with no usable name is skipped.
  def import_uploaded_files(kind:, retry_path:, index_path:, destination:)
    files = Array(params[:files]).compact_blank

    if files.empty?
      navigate_or_redirect(retry_path, alert: t("factorin_library.uploads.none_selected"))
      return
    end

    # A note's body has to fit in a version payload; an attachment's ceiling is
    # its own, and much larger, so each file is measured against the limit that
    # will actually apply to it.
    oversized = files.select do |f|
      f.size > (ContentItem.markdown_name?(f.original_filename) ? ContentVersion.max_size : AttachmentManager.max_size)
    end
    if oversized.any?
      names = oversized.map { |f| "\"#{f.original_filename}\"" }.join(", ")
      render json: {error: t("factorin_library.flash.content_item_uploading.too_large", names: names)},
        status: :unprocessable_content
      return
    end

    created = 0
    attached = 0
    last_record = nil

    files.each do |file|
      if ContentItem.markdown_name?(file.original_filename)
        name = name_from_upload(file.original_filename)
        next if name.blank?

        parsed = ContentItem::Frontmatter.parse(file.read.to_s.force_encoding("UTF-8"))
        last_record = yield(name: name, body: parsed[:body], frontmatter: parsed[:user_frontmatter])
        created += 1
      else
        # Anything else is an attachment, under the name it arrived with: the
        # extension is what the bytes are.
        last_record = AttachmentManager.create!(
          library: current_library,
          name: File.basename(file.original_filename.to_s.tr("\\", "/")),
          user: current_user,
          io: file.tempfile,
          byte_size: file.size,
          content_type: file.content_type,
          folder: destination_folder(params[:folder_id]),
          source: "upload"
        )
        after_attachment_uploaded(last_record)
        attached += 1
      end
    end

    notice = t("factorin_library.flash.content_item_uploading.uploaded.#{kind}", count: created)
    if attached.positive?
      notice += " #{t("factorin_library.flash.content_item_uploading.stored", count: attached)}"
    end

    navigate_or_redirect(upload_landing_path(last_record, destination) || index_path, notice: notice)
  rescue => e
    Rails.logger.error("#{kind.capitalize} upload failed: #{e.message}")
    navigate_or_redirect(retry_path, alert: e.message)
  end

  # The page of the last file the batch made, so a person lands on what they
  # just added: the block's record by the caller's path, an attachment by its
  # own. nil when nothing was made.
  def upload_landing_path(record, destination)
    return nil unless record

    record.is_a?(Attachment) ? attachment_path(record) : destination.call(record)
  end

  # Derive a name from an uploaded file's name: drop any directory components
  # and a trailing markdown/text extension, preserving the readable name
  # (e.g. "Meeting Notes.md" → "Meeting Notes"). Returns nil when nothing usable
  # remains so the caller can skip the file.
  def name_from_upload(original)
    File.basename(original.to_s.tr("\\", "/")).sub(EXTENSIONS, "").strip.presence
  end
end
