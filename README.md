# Unbubble for iPhone

Export a conversation from Messages on an iPhone, with no computer, as a PDF or a CSV, with its photos and files if you want them. Or export every note in Notes as Markdown files in their folders, a PDF or a CSV. Free and open source.

## How it works

Apple doesn't let apps read Messages, but it does let a Shortcut you approve. So Unbubble has two parts:

- **The app** (`Sources/`) listens on the iPhone's loopback address, `127.0.0.1:47821`, for the current export only, using a random token it hands the Shortcut.
- **The Shortcut** (`Shortcut/published/unbubble-export-5.build.plist`, built by `Shortcut/build-export-5.py`, or [add it from iCloud](https://www.icloud.com/shortcuts/79bb3aad7c0d4dcc9445ef6b76145375)) is a plain loop. It asks the app which stretch of time to read, runs Find Messages over it and hands back what it found.

Find Messages can't filter by conversation and stops at about 500 results, so the app steers: it sizes each stretch from how busy the last one was, narrows and rereads one that comes back near the limit, and keeps only the chosen conversation. Everything else is dropped on arrival. A Shortcut run's memory only grows, so the app also tells it when to restart itself and carry on from the same place.

Nothing leaves the phone. See [PRIVACY.md](PRIVACY.md).

### Who sent what

Apple's messages don't say which ones are yours. What they carry is a sender's name and a conversation's name, both made from your contacts, so the app works it out (`Sides.swift`):

- The person the conversation is named after is them. Your own name is whoever else writes in your other one-to-one chats (`OtherChats.swift`).
- A name left over, such as an email address missing from a card, is placed by whose messages it sits between. When nothing tells two names apart, the app asks which one is you.
- A person who writes from a number or email that isn't on their card lands in a conversation of their own, while your side stays under their name. The app notices the missing half. It adds it by itself only when iPhone signs it with the contact's own name, and asks otherwise.
- What can't be told is written down as Unknown, never guessed. Reactions quote the message they answer, so the app also checks that the quoted messages are there, and on the right side.

Every message in an export knows how its side is known: a contact match, picked in the app, inferred, or unknown (`Sides.Basis`).

### How a file is made

A finished read becomes one `ExportDocument`: the messages with their numbers, who sent each and how that is known, the people, what is missing, and how the file is wanted (`ExportOptions`). Every exporter reads that and nothing else. While the export screen is open the messages are read from disk once and measured once for each layout (`ExportEngine.Sitting`, `Measurements`): a case name or a label redraws the pages in sight, a long chat shows its first pages while the rest is measured, and the file that is made goes on from there. `TranscriptPDF` measures, breaks into pages and draws in three separate steps, in two layouts, with the cover, volume and last pages in `RecordPages`. `TextFiles` writes the text, web page, JSON and Copy. What a file says about itself (counts, gaps, people, what a SHA-256 can and can't show) is written once, in `RecordFacts`.

`FileMaker` makes one file at a time, each in a folder of its own that only its own job deletes. Every kind can be cancelled at any moment, and a file is written down as made only once it is there to be handed over. Which photos a chat still has to be asked for is worked out from its messages (`photosOwed`), so whatever is read or skipped later can always be fetched.

An untouched `ExportOptions` gives the same files the app has always made. The Grey Mirror knows Unbubble's CSV by its exact eight columns, and the PDF by the wording of its cover and message lines, so anything new is off until someone picks it. The one exception is the paper: until one is picked, a PDF is Letter where that is what printers hold, and A4 elsewhere (`ExportOptions.first`). "Open in The Grey Mirror" always makes the usual CSV.

Every PDF also has an outline by month, and its web and email addresses can be tapped. iOS writes Arabic, Persian, Urdu, Hindi, Thai and similar scripts into a PDF as parts of letters, which can't be searched; `PDFText` draws those as shapes, each stored once, with the real letters over them, transparent. An emoji with a skin tone, or one made of several, is found by its first part only.

`ExportLog` writes down how an export was made, beside it and on the phone only: versions, each stretch read, what was asked for again or passed over, names joined, and files made with their SHA-256. It has names in it and no message text. An export begun before 1.4 says that its log starts later.

### Many chats

`ChatLibrary` keeps every chat that was read in a folder of its own under Application Support/chats, with the same files the one export of 1.4 and earlier had. That one is moved in with a single rename when the app starts: stopped at any moment, it is whole in the old place or the new one, and when it can't be moved it is used where it is. What the reader says about a chat (a name, a note, a folder, pinned, archived) is in `about.json` beside it. `summary.json` is only a copy of the counts, so that a list of 200 opens at once. `ExportEngine` is always about one of them; opening another pauses the read and keeps its place. A deleted chat is renamed out of sight, so it can be brought back until the app starts again.

**Read newer messages** (`ExportProgress.beginUpdate`) asks for what has come since the last read, and for the two days before it, since messages reach a phone late. It only ever adds. One that is stopped leaves a stretch that is said on every file and can be gone back for. A scheduled message whose time has passed counts as sent only once it has been seen sent.

`SearchIndex` holds the words of all chats in one SQLite file with iOS's own text search, and no whole message: results are read from the chats themselves. `TextFold` makes words alike across capitals, accents, width, Arabic vowel signs and spellings of alef, and gives Chinese, Japanese and Thai one word for each character, so they are found without spaces. The index follows each chat's file as it grows, and is made again when it is missing, damaged or from another version.

### Bookmarks, names and redactions

`Marks` (`marks.json` in the chat's folder) holds bookmarks, labels and redactions, each on a message known by its date, sender and text. None of them changes a stored message.

A redaction is a decision, applied each time a file is made. `Redactor` goes over the `ExportRecord` before an `ExportDocument` is made of it, so no exporter, preview or copy ever has what was taken out: the words, a photo or file with its name and size, a reaction's quote of a redacted message, and the same words in names, case details and the log. A mark stands in each place, the counts are printed with the other facts, and the file's name says redacted. The SHA-256 of files made with other redactions is left out of the log that goes with this one, as it could be used to test a guess. When `marks.json` can't be read, no file is made. Words inside photos and files are not looked at, and the app says so.

Names the reader gives are used in files only when they ask for it. Such a file says what Messages calls each of them, and the spreadsheet keeps to Messages' names always.

Before a file is made that leaves something out, the app shows once, after each change, how those messages will read in it (`RedactionReview`). It is taken from the same document as the file, and the words that were to go are looked for once more in its text, its names and its file names.

### Excerpts, and several chats at once

A file can hold only the bookmarked messages, or only what a search found, with up to ten messages around each (`Excerpt`). It says so on its first page, in every other format, in its name and in the log, with how many messages the whole chat has, and each message keeps its number in the whole chat. An excerpt is never carried over to the next file. A message that is redacted is not among those a search finds in a file, since being there would say what is under the mark.

`SeveralChats` puts several saved chats into one zip: a file for each, `Index.pdf` and `Index.csv` with the dates, counts and what is missing, and `manifest.sha256`, which Check an export reads. A chat that isn't open is made from its folder by `SavedChat`, which gives the same file as opening it and changes nothing there but its log. One that can't be made, because it is half read or its redactions can't be read, is named in the index with the reason.

### The lock

`AppLock` is off until it is turned on. It asks for Face ID, Touch ID or the passcode when the app comes back, after a time that can be chosen, and covers the app in the app switcher. The cover is a window of its own over every sheet (`LockWindow`). It never shuts while a chat is being read, as Shortcuts brings the app back again and again by itself, and a phone whose passcode was taken away opens it, so nobody is kept from their own chats. It is a door and not encryption: the files have iOS's own protection either way.

### Siri and Shortcuts

`ChatIntents` has two actions: **Open Chat**, and **Export Last Chat**, which hands the file to the next action, without what was redacted. With the lock on, Shortcuts is told no names, and exporting opens the app and asks first. They have nothing to do with the Shortcut that reads Messages.

### The evidence package and its check

`Exporter.package` writes one zip: the PDF, the CSV, JSON, a column guide, the attachments, the export log, a page on what is there and how to check it, `manifest.json` (what each file is) and, last, `manifest.sha256`, which lists every other file as `sha256sum -c` and `shasum -a 256 -c` read it. `ZipFile` writes and reads zips a piece at a time, with sizes past 4 GB, and works out each SHA-256 from the bytes as they go in, so a package takes no more memory than its largest page. The app shows the SHA-256 of `manifest.sha256` itself, to be written down apart from the package: whoever changes a file can make a new list to go with it, but not one with the old number. The result also says how many photos and files went in, and how many the messages show that did not. A PDF zipped with its CSV and `Manifest.txt` gives the SHA-256 of that list the same way.

**Check an export** (`PackageCheck`) reads a zip, its folder, or single files, offline, and says which match, changed, are missing, were renamed, or were added. A list speaks only for what is under it; a name that is there twice, a zip that contradicts itself, bytes no list speaks for (between the files, in a folder's entry, in a remark or an unknown field), a folder that can't be opened, a file only named like one a Mac leaves behind, and links are all reported and never pass as a match. It can only compare files with the list they came with. It says so, and asks for the number that was written down.

`Declaration` drafts a statement about an export, for the person who made it or, in the United States, for a qualified person under Rules 902(13) and 902(14), with blanks for what only they know. It is switched off (`Declaration.isReviewed`) until a lawyer has read the words, and the app shows no sign of it.

`ExhibitList` keeps a list of the files made for one matter, from one chat or several, and writes it as a PDF or a CSV. Any file made from the chat that is open can go on it, not only the last one. It is kept apart from the exports and outlives them. It holds no messages.

### The screens

The short way is one tap: a row on the finished screen makes the usual file and opens the share sheet. Those rows never pick up what was chosen elsewhere, except the paper and the dates.

**See it first, and choose more** (`ExportView`) has every choice there is, kept for the next time, and four sets to start from: Simple, For court, For a spreadsheet, Everything (`ExportOptions.Preset`). Its preview (`ExportPreview`) comes out of the same code as the file: a PDF's first and last pages and its page count, a spreadsheet's first rows, the top of a text file or web page. It is made off the main thread and starts over when a choice changes. A PDF can go straight to a printer, and the messages can be copied as text.

**People** says who is who and how that is known, lets the reader say which one they are, and takes a number or email, typed or from Apple's own contact picker, which needs no access to Contacts. Each keeps where it came from (`PersonEntry`). **Storage** (`StorageUse`) shows what each kind of thing, and each chat, takes up and deletes it. **Saved chats** (`ChatList`) is the first screen once there is a chat: it searches all of them, a swipe pins, archives or deletes, and several can be picked to be exported, filed or deleted together. In a wide iPad window it stands beside the open chat, which can be read there or made into files; the two are plain views side by side, with no navigation stack to swap. **Read and search this chat** (`ReaderView`) shows the messages as bubbles, with bookmarks and what files leave out. A zip opened from Files goes to **Check an export**.

`ChatReader` is what the reader's screen knows: rows, made a hundred at a time where the chat is being looked at and let go of again; the days (`ChatDays`), for the headers and a calendar whose busy days are brighter; and a search, gone through one result after another. The rows stand in Apple's own table (`ReaderTable`), which has the same few cells for a chat of any length. A tap on a message says when it was sent, which side it is on and how that is known, the sender as iOS gave it, and its number.

**Photos, files and links** (`Gallery`) sorts what came with the messages by kind and writes any of it as a zip, each file named by its date and sender, with a list and the SHA-256 of each. **Statistics** (`ChatStatistics`) counts messages, shares, months, weekdays, hours, the longest silence, the first message of each day, answers, words and emoji, in the phone's own calendar and time zone. `SquareChart` lays each chart out once, for the screen, the picture and the PDF page (`StatisticsPage`). Nobody is named on a picture or page unless the person making it says so. A silence that is only a part that could not be read is not counted as one. `PeopleFiles` writes the people a reader added as contact cards (vCard 3.0) or a spreadsheet. All of these files are made from the same redacted record as every other file, and the zip, the picture and the page are in the log.

`Pages` holds the one sheet all of these share, since two that come up at once cancel each other.

### Scheduled messages and stickers

iOS gives each message a type, one of Unspecified, Reaction, Sticker or Scheduled, in English whatever the phone's language, and Unbubble Export 5 already passes it on. A scheduled message whose time had not come when the chat was read is kept, left out of files and counts, and mentioned on the cover; it can be put in, marked as not sent yet. One whose time had passed is a message like any other, as iOS doesn't say whether it went. The type is what Apple's Shortcuts action declares; it has not yet been seen on a real phone for these two.

What needs a new Shortcut, because Export 5 doesn't send it: whether a scheduled message was sent or cancelled, and whatever else iOS may offer about one, such as which message a sticker was put on.

### When a run stops

Shortcuts ends a run whose action takes too long, and can't catch an error. The app then asks for the same stretch in smaller pieces, down to the one it can't get past, and says in the export which stretch that was. Photos and files work the same way: one that iPhone can't hand over costs only itself.

### How far back, pausing and skipping

A read goes back over everything unless the reader picks a month, three months, a year or a day. It then stops there, the first page says so, and the finished screen can read further back. Pause ends the run at its next request and keeps the place. When one stretch keeps ending runs, the reader can skip it. The first page of a PDF, a text file or a web page says what was left out and by whose choice, and so do the JSON and the column guide in a zip; a plain CSV has only its eight columns and no room for it. "Try the skipped parts again" goes back for those stretches and nothing else (`ReadPlan.swift`). Numbers counted through the whole chat are true as far as the chat has been read: a part that is filled in later gives the messages after it new ones, and the app says so before it goes back.

### Notes

Notes works the same way, simpler: the app listens on `127.0.0.1:47822` and runs **Unbubble Notes Export 2** (built by `unbubble-publish/notes-shortcut/build-notes-export-2.py`), which can also send to the unbubble.my Notes page when it is started from there. It finds every note, newest change first, and posts each one (title, text, folder, created and modified dates, and how many there are in all) to the app. The app's run link gives it a second input line, which points it at the loopback address instead of the web. The app keeps each note once, however often a run sends it, and its reply can tell the Shortcut to stop, which is how "Stop and use what arrived" ends a run. iPhone stops any Shortcut that reads more than a few notes until **Settings > Apps > Shortcuts > Advanced > Allow Sharing Large Amounts of Data** is on.

**Needs iOS 26 or later**, where Apple added the Messages actions. On iOS 26 Shortcuts stops with "There was a problem running" when it reads a conversation's recipients, so there the Shortcut skips them, and the app tells a group chat apart by its senders instead: three or more named people.

## Output

- **PDF:** a printable record with a cover page, dates, times, senders, numbered messages and pages, and photos. The cover also says what is not in it, and prints the SHA-256 of the CSV of the same messages, so anyone with that file can check it. `ExportOptions` also has a bubbles layout; Letter, A4 and Legal; black and white; four text sizes; a table of the people; who prepared it, the case and the exhibit; Bates labels; a short document ID on each page and a last page on how to check the file; photos at the end, tied to their message numbers; and long records in volumes, zipped with their CSV and a `Manifest.txt` of SHA-256 sums that `shasum -a 256 -c` reads.
- **Text, web page, JSON:** the same facts and messages. The web page is one file with its photos inside, and is told to fetch nothing; with more than 300 photos it is a zip with a folder of them. JSON is `unbubble.messages`, version 1. **Copy as text** puts the messages on this iPhone's own clipboard.
- **CSV:** timestamp with zone, date, time, sender, direction (Sent, Received or Unknown), type, text and attachment paths. Cells a spreadsheet would run as formulas are escaped. `ExportOptions.moreColumns` adds, after those: message number, sender as given, side basis, contact detail and where it came from, type as given, and attachment names, with stricter escaping, and a column guide in the zip.
- **CSV with attachments:** a zip of the CSV and a folder of the conversation's files.
- **Evidence package:** all of these in one zip, with a list of SHA-256 sums to check it by.
- **Notes:** a zip of Markdown files, one per note in a folder per Notes folder, with title and dates in front matter; a PDF with a cover page and the SHA-256 of the CSV; or a CSV with one row per note. Photos, drawings and files inside notes stay in Notes.

## Building

Needs Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app needs iOS 26 or later.

```bash
xcodegen generate
open Unbubble.xcodeproj
```

`dev/unit-tests-on-mac.sh` runs the unit tests on the Mac itself, with no project and no Simulator.

The UI tests in `UITests/` need a Simulator: every screen goes through XCUITest's accessibility audit at the usual and the largest text size.

Debug builds accept `-ub-token <token>` (Messages) and `-ub-notes-token <token>` (Notes; `dev/notes-e2e.sh` plays a run), which drives the receiver with scripted requests and no Shortcut behind it. The Simulator shares the Mac's loopback address, so a script on the Mac can play the part of the Shortcut. `dev/shortcut-e2e.py <simulator>` plays whole phones that way: chats split over two names, a message that ends every run, repeated deliveries, years of silence, photos iPhone can't hand over.
