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

## Leave an answer in the room

**Room** opens a mixed immersive space. Allow World Sensing on Vision Pro. Your notes appear while Room is open. **Exit Room** hides them and keeps their positions.

1. Open **Room** and peel yesterday’s **Location budget** card. Look around for a teal wall or tabletop. Pinch the spot for the center of the note, or pinch and drag over a highlighted surface to preview it. Release to place. Leave space for a 36 × 26 cm note. **Cancel** keeps the Desktop copy.
2. Use **Peel day** to place a stack on the table. A wall note faces you. A table note lies flat with the bottom edge toward you. Select a note to reopen its original message or a stack to browse that day.
3. Quit Dotmail, return to the same place, and open **Room**. Look around while the headset finds the saved spots. The counter shows how many notes it has located. A wall or table note stays at a fixed location, even if you move the furniture.
4. For a movable target, select **Image target** while placing. Choose the exact artwork from Files, name it and enter the print’s width in centimeters. **Use image** associates the note with the print. Look at the real print to reveal the note. It follows the image when recognized and hides when tracking is lost. Use a flat, detailed print in good light. Identical copies can’t be distinguished. Dotmail accepts up to eight different targets, one note or stack per image.
5. Select **Move** to choose a new spot, or **Take down** to keep the Desktop copy and forget its placement. Both actions are available from Desktop even if a location or image can’t be found. Removing a Desktop item also removes its placement. Your source messages stay intact.

Room uses [ARKit world anchors](https://developer.apple.com/documentation/visionos/tracking-points-in-world-space) for fixed locations and [image tracking](https://developer.apple.com/documentation/visionos/tracking-images-in-3d-space) for prints. Dotmail saves anchor IDs and reduced copies of chosen images in the local workspace. It does not save a room scan, upload target images, or put placements into history snapshots. Switching workspaces clears these associations. If recognition fails after the room changes or tracking data is reset, place the note again from Desktop.

## Follow a conversation across the room

Place yesterday’s stack on a table and today’s **Location budget** answer on a wall. A colored line joins those two items. Its arrow points toward the later part of the conversation. A stack can be part of several conversations. Dotmail uses the original thread and message IDs, so unrelated conversations with the same subject stay separate.

- Select **Thread** on a note, or select a line’s arrow. A reader opens above the paper at the next exchange, or the preceding one if the note is already the latest. The other conversations’ lines disappear while you follow this one.
- Use the arrows to read earlier and later exchanges, including ones you haven’t peeled. Select the text to jump to the source in the inbox. **Peel** lets you place another exchange. Browsing leaves the original note in place.
- Select **Threads** on a day stack and use the conversation name in the reader to switch topics. **All threads** closes the reader. **Hide threads** clears the lines without taking anything down.

Lines follow tracked notes and images. If a note disappears from tracking, the remaining visible notes connect in message order. Dotmail rebuilds the connections on relaunch. To keep a crowded room readable, the overview draws up to 32 connections, with up to three between the same two items. Selecting a conversation shows its complete visible chain.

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

The simulator labels Room as **Preview** and provides a virtual board and table. In a Debug build, add the launch argument `-RoomPreview` with the sample mailbox to open Room automatically. If there are no placements, the preview connects today’s budget answer to yesterday’s day stack. Add `-ThreadPreview` as a second argument to open the reader at the preceding exchange. Move a note, quit, and relaunch to check restoration. Remove the arguments to stop automatic setup.

On a headset, repeat the steps above and check that reopening Room in a different location hides unresolved notes. Move a printed target, cover it, uncover it, then restart the app and look for the print again. Check denied World Sensing access and confirm Desktop windows remain available. Simulator fixtures cannot verify tracking, physical alignment or permission handling.

The Swift package tests dates, overlapping Gmail pages, original answers, snapshots, old workspace compatibility, surface orientation, lost or replaced tracking, placement persistence and removal, thread navigation, and connections through day stacks. The [Gmail checks](Live/README.md#offline-service-checks) use fictional mail and in-memory responses. Neither test suite connects to a real mailbox.
