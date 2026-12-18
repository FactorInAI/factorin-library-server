# frozen_string_literal: true

# The words the engine's scripts write into the page, in this locale: the
# factorin_library.js subtree as JSON, which factorin_library/i18n reads from
# a script element. A plain object and not a helper, so any head that loads
# the engine's scripts draws it, whichever helpers its controller includes.
module ScriptStrings
  ELEMENT_ID = "factorin-library-i18n"

  # json_escape leaves nothing in the JSON that could close the element, so
  # the escaped string is safe to draw as it is.
  def self.json
    ERB::Util.json_escape(I18n.t("factorin_library.js").to_json).html_safe
  end
end
