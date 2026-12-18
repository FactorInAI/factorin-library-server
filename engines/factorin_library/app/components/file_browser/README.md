# The file browser

The library's split pane: a tree of the library in a sidebar, and the page of whatever is picked in a frame beside it. Every library page sits in it.

| Component | What it is |
|---|---|
| `FileBrowser::ShellComponent` | The two panes: the sidebar holding the tree, and the page frame (`main_content`) its links navigate. Slots: `page`, `tree` (a host's own tree in place of the library's), `placeholder` (what the pane shows with nothing picked). |
| `FileBrowser::SidebarComponent` | The column itself: collapsed to a strip and resized on a desk, a drawer on a phone. Its body is drawn once; the drawer borrows it (`sidebar_toggle_controller`). |
| `FileBrowser::LibraryTreeComponent` | The library's tree, built by `LibraryFolderTreeBuilder` for the viewer, each node decorated with its links, what it can start and what it takes on a drop. Loaded lazily by `FileBrowserController#tree`. |
| `FileBrowser::NodeComponent` | One row and the rows under it. It never asks what kind it is: its tree hands it a resolver. |
| `FileBrowser::LibraryNodeResolver` | The library's resolver: picks a row's `NodePaths`, `NodeLinks` and `NodeMenu` by its kind. |

## Usage

```erb
<%= render FileBrowser::ShellComponent.new(library: current_library) do |shell| %>
  <% shell.with_page { yield } %>
<% end %>
```

A tree of another kind of file draws the same rows with a resolver of its own, answering `paths_for(node)`, `links_for(node, label:)` and `menu_for(node, **options)`, and sets the root node's `root: true`:

```erb
<%= render FileBrowser::NodeComponent.new(node: tree, resolver: my_resolver) %>
```

## The node

| Key | Type | Description |
|-----|------|-------------|
| `:type` | Symbol | `:folder` or `:file` |
| `:name` | String | The stored name, and the folder's key in the browser's open/closed memory |
| `:display_name` | String | What the row says, when it differs from `name` |
| `:path` | String | Where the row's name links, if anywhere |
| `:item_path` | String | A folder's page, which the sidebar marks as "you are here" |
| `:root` | Boolean | The tree's own root: never collapses |
| `:open_by_default` | Boolean | Folder open on first draw (default: true) |
| `:children` | Array | Child nodes (folders) |
| `:object` | Object | The index row of a content item (its DOM id, its icon) |
| `:ref` | Hash | What the row stands for: `kind`, and the ids and paths its resolver needs |
| `:full_path` | String | The path within a skill, for its files and folders |
| `:read_only`, `:read_only_reason`, `:accepts_children`, `:moves`, `:role_deletes`, `:mirror_root`, `:passage` | | What the viewer may do with a folder's row, as the builder worked it out |
| `:file_refusals` | Hash | What the viewer may not do to the files directly in a folder, `{write:, delete:}`, each a reason. A file's row says nothing about who is looking; the menu applies its folder's refusal to an item that `requires` one |
| `:add_action`, `:new_item_actions` | Hash, Array | What a folder can start, `{label:, path:}` each |
| `:droppable_config` | Hash | What a folder takes on a drop |
| `:badges` | Array | A host's badges after the kind's own, `{label:, tone:}` each (`Ui::KindBadgeComponent`) |
| `:trailing` | Component or HTML | What a host's tree draws after the name and badges |
| `:row_classes` | String | Classes a host's tree puts on the row's element |

### Ref kinds in the library's tree

| `ref[:kind]` | Description |
|-------------|-------------|
| `"library"` | The library's root node |
| `"folder"` | A folder |
| `"prompt"`, `"note"`, `"attachment"` | A content item |
| `"skill"` | A skill folder |
| `"skill_file"` | A file within a skill |
| `"skill_folder"` | A subfolder within a skill |

## What a row shows

**Its icon** is `ContentItems::IconComponent`, the same one the path bar draws, so a file looks the same in the tree as on its own page. A note, a prompt and a skill's `SKILL.md` wear the blue page; a file waiting on somebody to accept it wears the page with a badge. A host adds marks of its own through the `:content_items_icon_component` hook.

**What tells the kinds apart is a word, not a picture**: `Ui::KindBadgeComponent` trails a filename with **Prompt**, and a skill folder's name with **Skill**. A note gets none: markdown is a note unless it says otherwise. A mirror's own folder says **Read-only**. A host's badges follow.

**Its menu** offers, for a folder, what it can start (Folder, Note, Prompt, Skill, Attachment, and at the library root whatever its host adds through `LibraryTreeComponent#root_actions`), then Delete. A file offers Download (an attachment), the two copy-link forms, and Delete. Inside a mirror the writing entries are disabled and say why.

**No Convert lives here.** Every Convert is in the item's options menu, so there is one place to look, and the tree never asks whether a folder could become a skill, so it makes no per-folder queries while drawing.

## Live

`LibraryTreeBroadcaster` redraws a tree on the library's stream as the shared write paths announce changes (`LibraryChanges`): a row replaced, a row removed, or the whole tree's frame reloaded. A file's row is the same for every viewer (`:file_refusals` is its folder's), so one drawing of it goes to every tree drawn whole, and a drag is allowed by the list holding the row: a row is lifted only by its own folder's, and only a folder the viewer writes in is a drop zone. A tree narrowed to a custom member's grants does not listen, and is redrawn on navigation.

## Where the menu's URLs and clipboard text come from

The component decides *what* a row offers; three companions, picked by the resolver and built from the node hash alone, decide the rest:

- `FileBrowser::NodePaths`: every URL an action posts to (`move_path`, `delete_path`, `new_file_path`, `directory_delete_path`, `download_path`, `delete_navigate_to`). A family with no answer returns nil.
- `FileBrowser::NodeLinks`: everything a row copies to the clipboard, `link_items` (markdown link and wikilink) and `path_items` (the bare path). A family with no answer returns `[]`.
- `FileBrowser::NodeMenu`: the items themselves, one class per family.

The row itself calls no route helper and builds no link text.
