# frozen_string_literal: true

class Files::UnpreviewableComponent < FactorinLibrary::Component
  def initialize(download_url: nil)
    @download_url = download_url
  end

  attr_reader :download_url
end
