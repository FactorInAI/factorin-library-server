# frozen_string_literal: true

module FactorinLibrary
  # How markdown written into the library is expected to be formatted.
  #
  # One rule, and it is about the reader rather than about taste: every surface
  # that displays a note, prompt or SKILL.md word-wraps prose to the width it
  # has. A paragraph that arrives already broken at column 80 therefore wraps
  # twice, and — worse — the next person to edit a sentence in it has to unpick
  # the breaks before they can change a word. Agents left to their own habits
  # hard-wrap by default, so the expectation has to be stated everywhere one of
  # them can write.
  #
  # Stated ONCE here and referenced from every place it is said: the MCP write
  # tools' schemas and the instructions an MCP endpoint sends at initialize
  # (Mcp::Serving). A host that copies it somewhere Ruby cannot read holds
  # its copy to this one with a test of its own.
  #
  # Worded as a fact about the library rather than an order, because it sits in
  # tool schemas that AI app directories scan for instructions to the model.
  module MarkdownStyle
    PROSE_HINT =
      "Markdown prose here is one line per paragraph: it is word-wrapped when " \
      "displayed, and a hard-wrapped line stays broken and is painful to edit " \
      "later. Line breaks belong only where they are content: code fences, " \
      "tables, and list items."
  end
end
