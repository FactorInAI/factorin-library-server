# A pane-filling spinner, with what is being waited on beside it when there
# is something to say.
class Ui::PageLoadingComponent < FactorinLibrary::Component
  def initialize(label: nil)
    @label = label
  end

  attr_reader :label
end
