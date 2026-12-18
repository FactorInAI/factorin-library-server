class NoteSerializer
  def initialize(note)
    @note = note
  end

  def as_json(*)
    {
      id: note.id,
      name: note.name,
      path: note.path,
      body: note.body,
      created_at: note.created_at,
      updated_at: note.updated_at
    }
  end

  private

  attr_reader :note
end
