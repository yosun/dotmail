# Dotmail for Apple Vision Pro

Open **Dotmail.xcodeproj** in Xcode, select the **Dotmail** scheme and choose an Apple Vision Pro simulator. Run to explore fictional mail without signing in. The SwiftUI app targets visionOS 2.0 and later. For a headset, select a signing team and a unique bundle identifier.

## Find an answer

1. In **Days**, look at yesterday’s **Location budget** card. The permit left $320. Open the card to see the original message highlighted, followed by today’s question about a second night.
2. Select **Peel** to keep the exchange in a separate window. Select **Peel day** to save all the cards currently shown for that date in a stack. Move or resize the windows with visionOS controls. **View in thread** returns to the exact message.
3. **Desktop** keeps both kinds of notes after you close their windows. Removing a note or stack leaves the source thread intact. Later mail keeps its own date. Peeling that date again after new arrivals makes a fresh stack.
4. Switch **Day** to **Week**, **Month**, or **Year** to scan the most recent card from each conversation in the period. Choose **Browse days** to return to that period’s newest active day. Dates use the local calendar and weeks start on Monday.
5. **Inbox** searches loaded messages, including archived conversations. Tap a result to jump to its matching message. A thread’s options include pinning, flagging and archiving on this device.

A card pairs an incoming message with the preceding outgoing message when adjacent. For an overnight reply, the question stays on its original date and the answer carries the question forward. Pairing is a reading aid and can be imperfect when several questions overlap. Open the thread to see the original sequence.

**AI recap** is optional. It uses Apple’s on-device Foundation Models framework when available on visionOS 26 or later with Apple Intelligence ready. It summarizes recent excerpts from the selected conversation or period. Mail stays readable without the model. Check generated details against the original messages.

## Bring your own mail

- **Offline copy**. In Dotmail on your Mac, load the history you need. Choose **Settings → Export for Vision Pro**. The JSON contains loaded mail, including archived messages, and saved Desktop links. Keep this plain-text file private. Transfer it to Files on Vision Pro. In Dotmail, tap the gear next to **Sample** or **Snapshot**, select **Import history**, choose the file and confirm replacement. The import limit is 32 MB. Imported mail is offline and cannot send or synchronize.
- **Live Gmail**. Follow the [personal Google client setup](Live/README.md). Connect from the gear menu to read and send mail to your Dot. Refresh manually and use **Load older messages** for earlier pages. Review the destination before confirming each send. If delivery is uncertain, check Gmail Sent before retrying.

Only one workspace is active at a time. Switching workspaces replaces this app’s local mail and Desktop. A live account must be disconnected before importing a file. Mail and local flags reside in the app’s Application Support directory with complete file protection and exclusion from backup. Gmail credentials use a separate Keychain entry. No Mac server or public relay is needed.

## Development

The Xcode project and shared scheme are checked in. If you change the source list, regenerate with XcodeGen from this directory. Keep signing overrides and Google settings in the untracked Local.xcconfig file.

```sh
swift test
xcodebuild -project Dotmail.xcodeproj -scheme Dotmail \
  -destination 'generic/platform=visionOS Simulator' -configuration Debug build
```

The Swift package tests the history model on macOS. It covers dates, overlapping Gmail pages, selection of earlier answers, snapshots, and invalid input. The [Gmail checks](Live/README.md#offline-service-checks) use fictional mail and in-memory responses. Neither test suite connects to a real mailbox.
