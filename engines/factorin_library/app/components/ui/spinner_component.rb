class Ui::SpinnerComponent < FactorinLibrary::Component
  # Variants should be discoverable. They are data, not control flow. So:
  COLORS = {
    default: "",
    info: "text-info",
    success: "text-success"
  }
  # The small two sit in a line of text, so the spinner takes the icon size
  # (Ui::IconComponent's --icon-size) in ems of their text; the large two are
  # a box of their own.
  SIZES = {
    xs: {
      container: "gap-1 text-body-sm",
      spinner: nil
    },
    sm: {
      container: "gap-2 text-body-md",
      spinner: nil
    },
    md: {
      container: "gap-3 text-body-lg",
      spinner: "size-8"
    },
    lg: {
      container: "gap-4 text-body-lg",
      spinner: "size-14"
    }
  }.freeze

  def initialize(color: nil, size: :md, text: nil)
    @color = normalize_input(color)
    @size = normalize_input(size)
    @text = text
  end

  def container_classes
    class_names(
      "inline-flex items-center",
      SIZES.fetch(@size, SIZES[:md])[:container],
      COLORS.fetch(@color, COLORS[:default])
    )
  end

  def spinner_size_class
    SIZES.fetch(@size, SIZES[:md])[:spinner]
  end

  def show_text?
    @text.present?
  end

  private

  def normalize_input(input)
    input.to_s.downcase.to_sym
  end
end
