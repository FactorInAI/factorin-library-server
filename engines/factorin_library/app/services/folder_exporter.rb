# frozen_string_literal: true

# A folder and a skill download the same tree: current files, byte for byte,
# under one top-level directory. Empty folders stay in the archive too.
class FolderExporter
  def initialize(folder:)
    @folder = folder
  end

  def call
    require "zip"

    Zip::OutputStream.write_buffer do |zip|
      export_folder(zip, @folder, @folder.name)
    end.string
  end

  private

  def export_folder(zip, folder, path)
    zip.put_next_entry("#{path}/")
    folder.content_items.active.order(:name).each do |item|
      bytes = ContentBytes.render(kind: item.kind, payload: item.current_payload)
      zip.put_next_entry("#{path}/#{item.name}")
      zip.write(bytes)
    end
    folder.children.active.order(:name).each do |child|
      export_folder(zip, child, "#{path}/#{child.name}")
    end
  end
end
