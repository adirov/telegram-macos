# Portable client work in progress

## adirov/chat-search
Search inside a chat, one commit on the current `loom`. It does not need the polls code. Not built or tested on this base yet.
Older state on top of the polls branch: 290 client tests, only the two search tests failed, because Enter and Shift+Enter did not step through results.
The fix is in the branch and untested: `Desktop.taken` in `client.patch` gets the modifiers, `ClientApp` sends Enter to `ClientChatSearch.enter(older:)`.
Text has no width in headless tests, so the tests read the counter from the `seek` value.
Left: build, run all client tests and lints, take final Day and Night screenshots, open the pull request. Draft: `search-pr.md`.

## adirov/stickers-wip
Emoji, sticker and GIF panel (#2846), on top of an older search and pins state. Shows the app's `entertainment.*` documents.
An earlier build compiled and its sticker tests passed. After that the emoji and bot keyboard buttons moved to the app's `ChatInputFieldButtonsPart`; this is not built.
Left: rebase onto chat-search without the pinned message bar, stage `client.window` like `client.profile` in `stage.py`, build, test, screenshots.

## Voice messages (#2835)
Claimed, no code yet. Stage `chat.input.recording`, `.panel`, `.overlay` and `.trim.view` unchanged, use the Opus settings of `packages/MediaRecorder`, build on the capture protocol of #2832.

## Others
`adirov/polls-keyboards-topic`: reply keyboard only in its own topic, for the next client pull request after the polls reach `loom`.
`adirov/new-chats-wip`: groups and channels, paused, #2780 covers groups. `adirov/detach-tests-wip`: tests without AppKit and CoreImage.
