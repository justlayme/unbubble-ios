# Unbubble for iPhone: privacy policy

Last updated: December 1, 2026

Unbubble exports a conversation from Messages, or your notes from Notes, on your iPhone into files you control.

**What Unbubble reads.** You run the Unbubble Export 5 Shortcut, which you add to Apple's Shortcuts app. Apple shows you each permission. The Shortcut reads messages on your iPhone and passes them to the Unbubble app over the iPhone's own internal loopback address. To find the conversation you picked, it reads through your messages in date order, and Unbubble keeps only that conversation. Everything else is dropped as it arrives and is never written anywhere.

**What Unbubble reads from Notes.** Only if you choose Notes and run the Unbubble Notes Export 2 Shortcut. Apple shows you each permission. The Shortcut reads each note's title, text, folder name and the dates it was made and last changed, and passes them to the Unbubble app over the same internal loopback address (127.0.0.1). It does not read photos, drawings or files inside notes, and locked notes keep their text to themselves. Run from Unbubble, the Shortcut sends notes to nothing but this address on your iPhone. (The same Shortcut, started from the unbubble.my Notes web page instead, sends to that web service; that is a separate choice, made on that page, and covered by its own policy.)

**Where your messages and notes go.** Nowhere. Unbubble has no server and no account. It does not collect, send or sell anything, and it contains no analytics, advertising or tracking code. Each export stays in the app's private storage on your iPhone and is left out of iCloud and computer backups.

**Sharing a file.** A PDF, CSV, zip or Markdown zip leaves the app only when you choose where to send it, using Apple's share sheet. What happens to it after that is up to you and wherever you send it.

**Deleting.** "Delete this export and start over" and "Delete this notes export and start over" remove that export from the app. Deleting the app removes everything it stored.

**Links.** The finished screen has a link to The Grey Mirror on the App Store, a separate product from the same developer. Unbubble passes it nothing. Tapping it only opens the App Store.

**Children.** Unbubble is not directed at children and collects nothing from anyone.

**Changes and questions.** Changes to this policy are published here, and its history is in this repository. Open an issue at https://github.com/justlayme/unbubble/issues with any questions.
