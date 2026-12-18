# frozen_string_literal: true

# A disk's upload and download URLs (FactorinLibrary::Storage::Transfer): what
# a bucket serves for its presigned URLs, served by the host for a store that
# is a directory. A host that sets FactorinLibrary.config.disk_transfer_url routes
# both under it:
#
#   put "/storage/:token", to: "storage_transfers#update"
#   get "/storage/:token", to: "storage_transfers#show"
#
# The token is the whole credential, as a presigned URL's signature is: it
# names one key and one direction, and expires. So there is no session, no
# bearer and no CSRF token to ask for, and a refused token answers 403 as a
# bucket does.
class StorageTransfersController < ActionController::API
  # Rails would parse a JSON or form body into params before the action runs,
  # for its log line if nothing else: before the token is verified or the size
  # asked, and with a 400 of its own for a body that does not parse. An upload
  # is raw bytes of any type, read by the action once the token allows it, so
  # the request's body parameters are settled as none before Rails asks.
  def dispatch(name, request, response)
    request.set_header("action_dispatch.request.request_parameters", {})
    super
  end

  # PUT {disk_transfer_url}/:token — the bytes, as the request's body, at the
  # token's key. Nothing larger than the library's attachment limit is kept,
  # and a body refused part way leaves nothing behind.
  def update
    claims = FactorinLibrary::Storage::Transfer.read(:upload, request.path_parameters[:token])
    return head(:forbidden) unless claims

    limit = AttachmentManager.max_size
    return head(:content_too_large) if request.content_length.to_i > limit

    FactorinLibrary.storage.put(key: claims["key"], io: request.body,
      content_type: request.content_type.presence || "application/octet-stream", max_bytes: limit)
    head :ok
  rescue FactorinLibrary::Storage::BodyTooLarge
    head :content_too_large
  rescue FactorinLibrary::Storage::UploadError
    head :internal_server_error
  end

  # GET {disk_transfer_url}/:token — the bytes at the token's key, as the type
  # the token names (the attachment's recorded one), else the key's
  # extension's. They are served from this host's own origin, not a bucket's,
  # so the response can neither be sniffed into another type nor run script in
  # a browser.
  def show
    claims = FactorinLibrary::Storage::Transfer.read(:download, request.path_parameters[:token])
    return head(:forbidden) unless claims

    storage = FactorinLibrary.storage
    path = storage.path_for(claims["key"]) if storage.respond_to?(:path_for)
    return head(:not_found) unless path && File.file?(path)

    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
    response.headers["Cache-Control"] = "private"
    response.headers["Content-Disposition"] = claims["disposition"].presence || "inline"
    type = claims["content_type"].presence || Marcel::MimeType.for(name: File.basename(path)) || "application/octet-stream"
    send_file path, type: type, disposition: nil
  end
end
