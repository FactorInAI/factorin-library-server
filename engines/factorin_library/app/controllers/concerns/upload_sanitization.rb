# frozen_string_literal: true

# Shared filename sanitization for file upload actions.
# Handles Windows-style backslash paths and strips characters that are unsafe
# in the places a file lands (a skill's tree, a checkout on disk).
module UploadSanitization
  # Returns a safe, single-component filename from an uploaded file's reported name.
  # Returns "" when nothing usable remains (caller should skip the file).
  def sanitize_upload_filename(original)
    # Normalize Windows backslash paths (e.g. "C:\Users\ada\photo.jpg" → "photo.jpg")
    base = File.basename(original.to_s.gsub("\\", "/"))
    base = base.gsub(/[^a-zA-Z0-9._-]/, "_")
    base.sub(/\A[._-]+/, "")
  end
end
