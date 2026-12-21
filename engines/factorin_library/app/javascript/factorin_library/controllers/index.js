// Registers the engine's Stimulus controllers, pinned as
// "factorin_library/controllers" and imported by the engine's entry.
//
//   <div data-controller="popover">…</div>
//
// Each controller is imported statically and registered synchronously, so it
// is in the application before a host's eager loader runs. That loader skips
// an identifier already registered, so where a host keeps a file of the same
// name (theme, clipboard, tooltip), the engine's is the one that runs, every
// time, whatever order the imports settle in.
import { application } from "factorin_library/controllers/application"

import ClipboardController from "factorin_library/controllers/clipboard_controller"
import CodemirrorEditorController from "factorin_library/controllers/codemirror_editor_controller"
import CollapsibleController from "factorin_library/controllers/collapsible_controller"
import ContentItemOptionsController from "factorin_library/controllers/content_item_options_controller"
import ContentItemSearchController from "factorin_library/controllers/content_item_search_controller"
import ContentTabsController from "factorin_library/controllers/content_tabs_controller"
import ContextMenuController from "factorin_library/controllers/context_menu_controller"
import DialogController from "factorin_library/controllers/dialog_controller"
import DialogOpenerController from "factorin_library/controllers/dialog_opener_controller"
import DictationController from "factorin_library/controllers/dictation_controller"
import DirectorySelectorController from "factorin_library/controllers/directory_selector_controller"
import DroppableController from "factorin_library/controllers/droppable_controller"
import FileBrowserController from "factorin_library/controllers/file_browser_controller"
import FileDropController from "factorin_library/controllers/file_drop_controller"
import FilenameValidatorController from "factorin_library/controllers/filename_validator_controller"
import FolderGrantsController from "factorin_library/controllers/folder_grants_controller"
import JsonSchemaEditorController from "factorin_library/controllers/json_schema_editor_controller"
import LibraryPlateController from "factorin_library/controllers/library_plate_controller"
import LicenseSelectorController from "factorin_library/controllers/license_selector_controller"
import ListboxController from "factorin_library/controllers/listbox_controller"
import NavigateToController from "factorin_library/controllers/navigate_to_controller"
import SearchFieldController from "factorin_library/controllers/search_field_controller"
import PopoverController from "factorin_library/controllers/popover_controller"
import PrintController from "factorin_library/controllers/print_controller"
import PrintFrameController from "factorin_library/controllers/print_frame_controller"
import RequirementIssueController from "factorin_library/controllers/requirement_issue_controller"
import ResourceListController from "factorin_library/controllers/resource_list_controller"
import ResourceViewerController from "factorin_library/controllers/resource_viewer_controller"
import SidebarNavController from "factorin_library/controllers/sidebar_nav_controller"
import SidebarToggleController from "factorin_library/controllers/sidebar_toggle_controller"
import TabVisibilityController from "factorin_library/controllers/tab_visibility_controller"
import ThemeController from "factorin_library/controllers/theme_controller"
import TitleValidatorController from "factorin_library/controllers/title_validator_controller"
import ToastController from "factorin_library/controllers/toast_controller"
import ToastsController from "factorin_library/controllers/toasts_controller"
import TooltipController from "factorin_library/controllers/tooltip_controller"
import TreeUploadController from "factorin_library/controllers/tree_upload_controller"
import UnsavedTextController from "factorin_library/controllers/unsaved_text_controller"
import UploadProgressController from "factorin_library/controllers/upload_progress_controller"

application.register("clipboard", ClipboardController)
application.register("codemirror-editor", CodemirrorEditorController)
application.register("collapsible", CollapsibleController)
application.register("content-item-options", ContentItemOptionsController)
application.register("content-item-search", ContentItemSearchController)
application.register("content-tabs", ContentTabsController)
application.register("context-menu", ContextMenuController)
application.register("dialog", DialogController)
application.register("dialog-opener", DialogOpenerController)
application.register("dictation", DictationController)
application.register("directory-selector", DirectorySelectorController)
application.register("droppable", DroppableController)
application.register("file-browser", FileBrowserController)
application.register("file-drop", FileDropController)
application.register("filename-validator", FilenameValidatorController)
application.register("folder-grants", FolderGrantsController)
application.register("json-schema-editor", JsonSchemaEditorController)
application.register("library-plate", LibraryPlateController)
application.register("license-selector", LicenseSelectorController)
application.register("listbox", ListboxController)
application.register("navigate-to", NavigateToController)
application.register("search-field", SearchFieldController)
application.register("popover", PopoverController)
application.register("print", PrintController)
application.register("print-frame", PrintFrameController)
application.register("requirement-issue", RequirementIssueController)
application.register("resource-list", ResourceListController)
application.register("resource-viewer", ResourceViewerController)
application.register("sidebar-nav", SidebarNavController)
application.register("sidebar-toggle", SidebarToggleController)
application.register("tab-visibility", TabVisibilityController)
application.register("theme", ThemeController)
application.register("title-validator", TitleValidatorController)
application.register("toast", ToastController)
application.register("toasts", ToastsController)
application.register("tooltip", TooltipController)
application.register("tree-upload", TreeUploadController)
application.register("unsaved-text", UnsavedTextController)
application.register("upload-progress", UploadProgressController)
