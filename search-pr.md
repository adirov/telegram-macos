<!-- claude-projects-attribution: {"github_login":"adirov"} -->
_Requested by **Emil** · [project thread](https://claude.ai/code/project/chan_015BEEsV8deYfTy3WB3dZN9b?thread=cmsg_015BEEsV8deYfTy3WB3dZN9bA8zduprfJVX8C93iDL1PJ8)_

Part of #1244.

## Key change

**Search inside a chat in the portable client** (`tools/portable-client`)
- The magnifier in the chat header, or Ctrl+F (Cmd+F on macOS), opens the app's search row. It shows the position and the total, steps to older and newer results and jumps to a day.
- Results load in pages, and the next page loads before the last result is reached. In a forum the search stays inside the open topic.

**Where each visible element comes from.** The PR adds no design of its own.

| Element | Source in the app |
|---|---|
| Search row: arrows, counter, calendar and close button, with their sizes and spacing | `HeaderSearchRow` and `searchRowPlan` of `chat.header.part.search.loom` |
| Which button is enabled, which result comes next | `chat.header.search-policy.loom` |
| Text field | prelude `SearchInput`, already used above the chat list |
| Search and menu buttons in the header | `HeaderCluster` of `chat.header.part.bar.loom` in the prelude `ChatHeaderGlass`, as in `chat.header.stack.loom` |
| Calendar | `calendar.picker` |
| Icons, their tints and their disabled look | the same files and palette entries as `chat_search_*` and `chat_header_*` in `Appearance.swift` |

## Reason

Until now a message in a chat could only be found through the search of all chats.
