# frozen_string_literal: true

# A scroll region INSIDE a page — a form body under a sticky path bar, the file
# viewer under its toolbar.
#
# It takes the height its parent has left over and scrolls what does not fit,
# which is why it takes no arguments: what sits above it on screen is not
# knowable from here. Every ancestor from the page's scroll container down must
# be `flex flex-col` with `min-h-0`, or a flex child refuses to shrink below its
# content and the pane pushes the page past the viewport instead of scrolling.
#
# Not for the page itself: the file browser's preview frame already scrolls,
# so a whole-page wrapper here is a second scroll container doing the frame's
# job.
class Ui::ScrollPaneComponent < FactorinLibrary::Component
  renders_one :pane_content
end
