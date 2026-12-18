# frozen_string_literal: true

# Whether a file's bytes are text, asked in one place for every file: an
# attachment (Attachment#text), the inline-storage decision
# (AttachmentManager), and any file a host keeps of its own.
# Text is bytes that decode as UTF-8 — the only honest test, since an
# extension cannot tell a .zip from a .txt and a declared type is only a
# claim. Text is what opens in the code editor; anything else is replaced
# whole.
module TextBytes
  # The bytes as a UTF-8 string, or nil when they do not decode. Never raises:
  # bytes that are not text are a file to replace, not a failed request.
  def self.decode(bytes)
    return nil if bytes.nil?

    candidate = bytes.to_s.dup.force_encoding(Encoding::UTF_8)
    candidate.valid_encoding? ? candidate : nil
  end
end
