# Dotmail

**Are your Dot messages a giant mess? Organize them with Dotmail.**

You ask Dot five things at once. By the time you get back to the first one, the answer is somewhere up there. So you scroll. Or ask again.

Give each topic its own thread. When you don't remember what to search for, browse the questions you asked that day and the answers you got. Peel off an exchange or a whole day to keep it close.

Dotmail is an independent, open-source app for macOS and [Apple Vision Pro](Vision/README.md). It organizes email with your [Dot email address](https://help.openai.com/en/articles/20001732). Start a thread here and continue in Gmail. ChatGPT history is separate.

![Three days of fictional exchanges in Dotmail, with the budget and lighthouse conversations side by side](docs/days.png)

**[Try Days](https://yosun.github.io/dotmail/#days)** · Peel yesterday’s answer about permits. Open Desktop, then select the yellow note to see the original answer with today’s reply below it. The demo uses fictional messages, cannot send mail, and resets when you reload.

Prefer to try it offline? [Download the ZIP](https://github.com/yosun/dotmail/archive/refs/heads/main.zip), unzip it and open **index.html** directly in a browser.

## Browse your history

- **Days** includes archived conversations. It groups messages by local date, even if a draft changes the thread's sort order. Switch between Day, Week, Month and Year. Select a period to zoom in. The arrows skip empty periods. Weeks begin on Monday.
- **Peel** saves a link to the original exchange. **Peel day** saves all exchanges loaded for that date in the selected space, including cards beyond the first ten. New messages leave a saved stack intact. Removing a note leaves the original mail intact.
- **AI recaps** in the Mac inbox summarizes visible threads one at a time. Select **AI recap** inside a conversation or a week, month or year to check the source messages. Recaps use up to 6,000 characters of recent excerpts. They can miss context or contain errors. Drafts stay out of the recap.
- **Local processing** uses Apple Intelligence on a supported Mac with macOS 26 or newer and Swift tools 26 or newer. If the model isn't available, original excerpts remain readable. The public demo and file preview always use excerpts. Generated summaries stay in memory until reload.
- **Load older messages** brings in earlier pages. Both history and search cover loaded mail. When search matches a message, the preview and highlight take you to the best matching message, even after a later reply.

## Apple Vision Pro

![Dotmail Room preview in the visionOS simulator with a colored thread connecting yesterday’s stack and today’s budget answer, and the previous exchange above the note](docs/vision.png)

Open **Room** on Vision Pro and peel an exchange or a day onto a wall, tabletop or printed image. Open Room again in the same place to see your notes as the headset recognizes their locations. Colored lines connect notes and day stacks from the same conversation in message order. Select **Thread** to browse earlier and later exchanges right above a note, then peel another reply or return to the original message. You can also keep notes in movable windows.

Run [Dotmail.xcodeproj](Vision/Dotmail.xcodeproj) with the sample, a private snapshot or an independent Gmail connection. The screenshot shows the simulator’s preview board and table. Real surfaces and image recognition require a headset. See the [visionOS guide](Vision/README.md) for placement, signing and tests.

For a snapshot, choose **Settings → Export for Vision Pro** on Mac. The plain-text JSON contains all loaded conversations, including archived mail, and your Desktop links. Drafts and credentials are excluded. Keep the file private. In the headset app, open the gear menu and choose **Import history**. Snapshots are offline copies up to 32 MB. The two Desktops are independent.

## One inbox, or just the topic you’re working on

![Fourteen illustrated shortcuts including a camera, film slate, airplane and calendar](docs/desktop.png)

- **Keep related conversations together.** Start a thread in Travel and Dotmail adds `[Travel]` to the subject. Switch to Global Dotmail to see every topic together.
- **No opaque sorting.** A bracketed tag wins. Otherwise subject keywords can put a conversation in several views. Edit the `spaces` array in index.html to make it yours.
- **Mail when you need structure, bubbles when you need speed.** Pin, label, archive or mark for action. In Dot and Bubbles, Enter sends and Shift+Enter inserts a line break. Classic uses the Send button.
- **Find the line you remember.** Search local subjects, labels, drafts and message bodies. All search words must match. Select All for archived mail and load older conversations before searching further back.
- **Stay in flow.** A browser queue lets you keep writing during a send. Check Failed before retrying uncertain deliveries. Optional receipts ask Dot to acknowledge long tasks by email. They are not live presence or proof of completion.

## Connect your own Dot

**Early preview.** Live mode requires macOS, Python 3.10+, a modern browser with Web Locks and local storage, and your own Gmail or Google Workspace primary address recognized by Dot as its owner. A connected Gmail inbox alone does not make it an owner address. Test by emailing your Dot normally first. Aliases, group mail, managed domains other than @dotmail.com for Dot, attachments and ChatGPT history import are outside this edition.

1. In [Google Cloud](https://console.cloud.google.com/), create a dedicated project, enable the [Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com), configure the OAuth consent screen and add your own account as a test user if needed. Create a [Desktop app OAuth client](https://console.cloud.google.com/auth/clients) and download its JSON **outside the checkout**. See [Google's Python quickstart](https://developers.google.com/workspace/gmail/api/quickstart/python) for the console steps only. No Python packages are needed here.
2. In Terminal:

   ```sh
   git clone https://github.com/yosun/dotmail.git
   cd dotmail
   python3 settings.py
   python3 serve.py
   ```

3. Enter your own address first, then your Dot's. Open the private loopback URL printed by the server. Keep Terminal running. Click **Global Dotmail → Settings → Import desktop client**. Select the downloaded JSON. Choose **Connect Gmail → Continue to Google**. Review both permissions, finish sign-in and refresh the original inbox.
4. Compose a harmless first message, check Gmail Sent, and verify the reply appears. The inbox checks mail while visible. Relaunch with `python3 serve.py`; stop with Ctrl+C. A Google project in testing may require periodic reauthorization.

## What lives where

| Location | Contents |
|---|---|
| Gmail and Dot | Real mail, subject tags and any optional receipt instructions. Provider policies still apply. |
| macOS login Keychain | Imported OAuth client and refresh token. Protect the original downloaded JSON separately. |
| ~/Library/Application Support/Dotmail Community | Single profile, private server path, connection state and **plain-text** synced mail and saved drafts. |
| Browser profile | Local drafts, Desktop links, pending sends and preferences. A queued message needs the app open to run. Clearing site data can lose unsent work and saved links. |

Google grants **mailbox-wide read and send** permissions, not a per-contact grant. The client filters for your configured pair, checks the signed-in profile and restricts outgoing mail to your Dot. Incoming mail needs a matching Gmail authentication result. The inbox skips oversized messages, CC/BCC and some forwarded mail. Check Gmail if something is missing. Local labels and archive status do not reorganize Gmail.

Use only on a trusted personal Mac. Never publish the local server, share its URL, or commit personal settings, browser storage, mail, OAuth files or logs. Disconnect in Settings to remove the Keychain entry and request revocation. Check [Google connections](https://myaccount.google.com/connections) to verify. Disconnect does not erase mail or browser drafts. Before changing accounts, resolve pending sends, stop the server, clear that origin's site data and move the local profile somewhere private.

## Development

```sh
python3 -m unittest -v
node --test test_history.cjs
swift test --package-path Vision
```

Tests simulate Gmail with a disposable profile. They cover reply headers, duplicate attempts, uncertain sends, wrong destinations and draft persistence. The frontend is plain HTML, CSS and JavaScript. The Python server binds to loopback only. Please use fictional data for contributions and screenshots. The repository uses an allowlist in .gitignore; explicitly add new source files to it.

MIT licensed. Unofficial community project, not affiliated with or endorsed by OpenAI, Google or Apple.

### Sharing the history view

The history view lives in the marked block in `index.html`. After changing it, use `python3 sync_history.py ../demo/index.html` with the path to an integrated Pages checkout. The copier leaves the surrounding app, private server hooks and demo sandbox separate. Test both builds before publishing.

### Markdown
Use **Preview** in the composer (+ → Preview in compact themes). Headings, lists, tables, links and fenced code render locally. The message stays plain Markdown for copying and sending. Raw HTML and inline images are disabled. The bundled markdown-it renderer includes its MIT license.

For maintainers: edit the marked formatter in main's index.html, then run `python3 sync_markdown.py ../demo/index.html ../desktop/dist/index.html` with the paths to your staged builds. This copies only the shared renderer, never mail or configuration. Test each build before publishing separately.
