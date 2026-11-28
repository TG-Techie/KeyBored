<!-- Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com> -->
<!-- Licensed under the MIT License. See LICENSE at the repository root. -->
<!-- This file is permitted to be edited by AI models and agents. -->
<!-- -->
<!-- Nothing goes in this file that a reader cannot check. Every sentence about behaviour -->
<!-- is either verifiable against this repository's own source, or is a measurement -->
<!-- recorded in SPEC.md with the conditions it was taken under. If a sentence is neither, -->
<!-- it does not belong here however true it seems. AGENTS.md has the rule and where it -->
<!-- came from; SPEC.md Appendix A.47 has the command that re-checks each claim, which is -->
<!-- what an audit re-runs and is deliberately not printed here. -->

# What BoreKey does with what you type

BoreKey is the name on the keyboard you installed. KeyBored is the name of the project it
is built from, which is why the paths below say KeyBored: they are the source this document
describes.

A keyboard sees everything: passwords, messages, card numbers. So this document is not a
promise. Every claim in it is a claim about code you can read — the repository is public and
the files are named — and nothing here asks you to take our word for something you cannot go
and look at.

Nothing else is in here. Statements about what iOS guarantees are not, however reassuring
they would be, because this document cannot show you one.

## The short version

Your taps are held in memory for the length of one word, used to pick a word, and dropped
at the next space. Nothing you type is sent anywhere or logged.

**One setting optionally remembers words you correct, and it is off until you turn it on.**
With it on, tapping the left suggestion to keep your own spelling over a correction saves
that one word and predicts it from then on, so the keyboard stops correcting the words you
correct. Nothing else you type is saved, and that list never leaves the phone. *Words you
kept*, below, is the whole of it. With the setting off, nothing you type survives the word
you are typing.

A second list of words is kept on this phone and none of it came from you: the words iOS
offers every keyboard, which include the names in your contacts. You can read it, empty it
and switch it off in the app under *Words*, and nothing you type ever joins it. *Words from
your phone*, below, is the whole of that one.

## What the keyboard declares

`RequestsOpenAccess` is the Info.plist key by which a keyboard requests Full Access.
`KeyBoredKeyboard/Info.plist` sets it to `true`, so iOS shows an Allow Full Access switch
in Settings, under General, then Keyboard, then Keyboards, then BoreKey, and it is off
until you turn it on.

**It was `false` until 0.0.27 and this paragraph said so.** It changed because two things
BoreKey already does stopped at the edge of the keyboard's own process: key presses did not
buzz and the paste button did not appear in any app other than this one, both of them working
inside the BoreKey app on the same build. Apple's guide names `UIPasteboard` among the
capabilities Full Access grants, so for the paste button the flag is the documented fix. It
names no haptic feedback anywhere, so for the buzz it is a test. `SPEC.md` A.53 records both,
and this paragraph changes again when the buzz is answered.

**Asking for the permission and using it are different things, and the second one is what
you can check.** Apple's guide lists what Full Access allows a keyboard: Location Services,
Contacts and the Camera Roll, a shared container it can write to, sending what you type over
the network for processing, `UIPasteboard`, playing audio, iCloud, Game Center and In-App
Purchase through the containing app, and mobile device management. Of those, BoreKey uses
two.

It writes a single boolean into its own shared container, saying whether it has Full Access,
so this app can show you. That key is `fullAccess.lastReported` in
`Shared/SharedSettings.swift`, which lists every key it can touch in one block near the top,
and `reportFullAccess` in `KeyBoredKeyboard/KeyboardViewController.swift` is the only thing
that writes it.

And it asks `UIPasteboard` whether there is any text on the clipboard at all, which is what
decides whether the Paste button is drawn, and how many times the clipboard has changed, so
it can notice you copying while it is on screen. Neither answer is your text. There is a
third line that does return your text, for one setting that is not the default, and the
section below names all three and gives you the command to find every other mention.

The rest of that list stays unused and the section below is how you check rather than how we
promise: there is no `URLSession` and no connection of any kind anywhere in the project, no
Contacts import, no Location import, and nothing that writes what you type. Turning Full
Access on does not add code; the code you can read is the same code either way.

BoreKey and the BoreKey app each declare one app group, `group.com.tg-techie.app.keybored`,
in `KeyBored/KeyBored.entitlements` and `KeyBoredKeyboard/KeyBoredKeyboard.entitlements`.
**It carries your settings**: the five numbers that decide how far the cursor travels when
you drag the space bar, whether the keyboard offers a Paste button at all, whether the word
list below is switched on, and whether the words you correct are remembered and suggested.
You set all of them in the app and the keyboard reads them.
`Shared/SharedSettings.swift` is the only file in the project that opens the settings, and
every key it can read or write is named in it, in one list, near the top. **No word you
typed goes through it** — the last of those keys is a true or false saying whether a word may
be saved, and the words themselves are a separate file described below.

**The same app group also holds three files rather than settings**, because none of them is
something you chose to write down: a list of the names in your contacts, the text of what you
copied, and the words you kept over a correction do not belong in a channel whose whole claim
is that it carries nothing off your phone. `Shared/DerivedWords.swift` is the only file that
opens the word list, and *Words from your phone*, below, says what is in it and how to empty
it. `Shared/PasteCache.swift` is the only file that opens the note of what you last copied,
and the Paste button section below says what is in it and when it is deleted.
`Shared/VerbatimSkips.swift` is the only file that opens the third, and *Words you kept*,
below, says what is in it, what turns it on, and how to empty it.

The keyboard reads one setting that is not yours to put there: iOS's own Haptic Feedback
switch, in Settings, under General, then Keyboard. It is the `KeyboardVisceral` key of the
`com.apple.keyboard.preferences` domain, `Shared/KeyPressHaptics.swift` is the only file that
opens it, and it is a read.

The keyboard also asks iOS for your Text Replacement shortcuts — the ones you set up in
Settings, under General, then Keyboard, then Text Replacement — so that typing `omw` gives
you
`On my way!` here as it does everywhere else. `loadTextReplacements` in
`KeyBoredKeyboard/KeyboardViewController.swift` is the one place that asks, once each time
the keyboard comes on screen, and `Shared/TextReplacements.swift` is the whole of what
happens to the answer: a lookup table, held in memory, rebuilt from scratch at the next
presentation. **It is never written to disk, never logged and never sent anywhere**, and
those are the same claims as the section below, checkable the same way, and they are claims
about your shortcuts only.

**iOS hands over other words in the same answer, and those are kept**: on the simulator
A.52 was measured on, 30 of the 31 entries were not shortcuts at all but words for a
keyboard to recognise, mostly names from contacts. They go to the *Words from iOS* list
below, which is switchable and clearable and which this document describes separately.
`SupplementaryLexicon` in `Shared/TextReplacements.swift` is the one place the two halves
part, and the rule is one line: an entry whose two sides differ is a shortcut, and every
other entry is a word.

## What the code does

**Nothing reaches the network.** There is no `URLSession`, no `URLRequest`, no socket and no
connection of any kind in the app, in the keyboard or in the code they share. The project
imports seven frameworks and no more: `CoreGraphics`, `CoreText`, `Foundation`,
`QuartzCore`, `SwiftUI`, `UIKit` and `os` — drawing, text layout, a clock, and the system
log.

**One word you typed is written down, when you have asked for that, and nothing else is.**
The project keeps no database and archives nothing:
`grep -rn "\.write(to:\|createFile\|FileHandle" Shared KeyBored KeyBoredKeyboard` finds
four lines in three files, and the three files are the word list below, the note of what you
last copied, and the list of words you kept over a correction. Two of the four are in the
last of those, one to save a word and one to take a word back out. The third is the only one that holds a keystroke,
it is off until you switch it on, and *Words you kept*, below, is its whole account. Every
place this project touches storage is in this list and there are seven of them.

- `Shared/EnglishLexicon.swift` reads the bundled word list, deliberately with
  `FileManager.contents(atPath:)` rather than `String(contentsOf:)`, because the latter
  accepts a remote URL and a path cannot be one.
- `Shared/SharedSettings.swift` reads and writes your settings, listed in the section above.
- `Shared/DerivedWords.swift` reads and writes the word list described below. What it writes
  came from iOS, never from the keys you pressed.
- `Shared/PasteCache.swift` reads and writes the note of what you last copied, described
  below. It is written only when the Paste button is set to show a preview, and it holds
  what was on your clipboard rather than anything you typed.
- `Shared/VerbatimSkips.swift` reads and writes the list of words you kept over a
  correction, described below. It is written only when you have switched that on, and it is
  the one file in this project that holds something you typed.
- `KeyBored/KeyboardInstallation.swift`, which is the BoreKey **app** and not the keyboard,
  reads the system's list of enabled keyboards so it can tell you whether you have added
  BoreKey yet.
- `Shared/KeyPressHaptics.swift` reads iOS's keyboard haptics switch.

Your Text Replacement shortcuts do not touch storage at all: they arrive from iOS and are
held in memory, which is why they are not in this list.

**The keyboard writes four things, and the fourth is the only one that is what you typed.**
`reportFullAccess` in `KeyBoredKeyboard/KeyboardViewController.swift` puts a single true or
false into the shared container each time the keyboard comes on screen, saying whether it has
Full Access, so that this app can tell you. And `storeSystemLexicon`, in the same file,
writes the words iOS handed it, so that you can see them in the app and empty them — and only
when that list is switched on and only when the words are not the ones already stored. The
third is the note of what you last copied, below, which exists only in the preview state of
the Paste button. The fourth is a word you kept over a correction, which exists only when you
have switched it on, and `commitBubble` in `Shared/KeyboardController.swift` is the one place
it can happen. Everything else the keyboard touches is a read, and every other write in the
project is a setting you set in the app.

**The keyboard writes one line to the system log, once per load, and it is about memory.**
`Shared/MemoryBudget.swift` holds the project's only `Logger`, and
`KeyBoredKeyboard/KeyboardViewController.swift` is its only caller. The line carries three
numbers — how much memory the keyboard is using, how much is left, and the limit iOS gives
an extension — and the words `keyboard loaded`. That is the whole of what it can ever say,
and nothing you type can reach it.

**Three lines of this project touch `UIPasteboard` and they are next to each other in
`Shared/Clipboard.swift`.** Two of them ask questions whose answers are not your text:
`UIPasteboard.general.hasStrings`, which answers whether there is any text on the clipboard
at all, and `UIPasteboard.general.changeCount`, a number iOS increases when the clipboard
changes. The first decides whether the Paste button is drawn; the second is how the keyboard
notices you copied something while it was already on screen, because iOS gives a keyboard no
notification for that. `UIPasteboard` is named in comments elsewhere and a search will find
them; none of those is code, and nothing else in the project calls it.

**The third line is `UIPasteboard.general.string`, and it does return what you copied.** It
exists for one setting: *Paste button* set to **On (with preview)**, which shows the text on
the button so you can see what you are about to paste. It is off unless you choose it — the
setting starts at **On**, without a preview, and `SharedSettings.pasteOffer` in
`Shared/SharedSettings.swift` is where that default is written. In the other two states that
line is not reached at all, and `BarRule.content(for:)` in `Shared/BarRule.swift` is the one
place that reaches it.

**When it is on, iOS tells you every time.** With your *Paste from Other Apps* setting at
Ask you get a modal alert; at Allow you get a banner across the top of the screen. That is
the system reporting on this keyboard, and it is the honest signal of what the setting costs.
The keyboard reads at most once per thing you have copied: the answer is remembered against
the clipboard's `changeCount` and re-read only when that number moves, so copying something
new updates the preview and typing a sentence does not re-read anything.

**That memory is a file, because otherwise it would not survive you switching apps.** iOS
builds the keyboard fresh every time it comes on screen, so anything held in the
keyboard's own memory is gone by the next app you open, and while that was the only memory
there was, iOS announced a read every time you switched apps. `Shared/PasteCache.swift`
writes one file, `PasteCache.json`, in the app group named above. It holds two things: the
clipboard's `changeCount`, and the text that was on the clipboard when that number was
current. Nothing you typed can reach it — the only value it is ever given is what
`UIPasteboard.general.string` returned.

**It is written only in the preview state, and leaving that state deletes it.** In the
other two states the text is never read, so there is nothing to write; and
`KeyBored/ContentView.swift` calls `SharedPasteCacheStore().clear()` the moment you move
the *Paste button* setting off **On (with preview)**, which removes the file rather than
leaving it to go stale. A read iOS withheld from us is not written down at all, so
declining the alert stores nothing.

**iOS encrypts it, and this project implements no encryption of its own.** The file is
written with `.completeFileProtectionUnlessOpen`, a protection class Apple documents as:
your app cannot open the file to read it or write to it when the device is locked, but
your app can create new files with this class. `SPEC.md` Appendix A.77 quotes Apple in
full and links the page it is quoted from. So the keyboard can note a fresh copy while
your phone is locked, and reading it back needs the phone unlocked. If the read fails, the
keyboard is where it was before this file existed: it asks the clipboard again.

**The change count is asked twice a second while the Paste button could still appear**,
which is `clipboardPollInterval` in `Shared/KeyboardView.swift` and the timer beside it.
That is a count, not a content, and it is worth saying plainly rather than leaving you to
find the timer. **Turning the Paste button off in the app stops every one of these
questions, and so does typing**, and both stop them rather than merely hiding the button:
`BarRule.watchesTheClipboard(for:)` is asked before every read, including inside the timer,
and `KeyBoredTests/PasteOfferTests.swift` asserts against a clipboard that counts its own
reads that nothing asks it anything in either case.

**The Paste button is iOS's own button, and that is the point of it.** It is a
`UIPasteControl`, which is a control the system draws and the system owns; when you tap
it, iOS hands the text over. This keyboard never asks for it. You can see the difference
in what iOS does about each: on an iPhone 17 Pro simulator running iOS 26.5, on
2026-09-07, with the app's *Paste from Other Apps* setting at its default, a build of this
keyboard reading the clipboard directly raised the system's own consent alert — naming
BoreKey, naming the app the text came from, with **Don't Allow Paste** as the default
button — and declining returned it nothing. The same build's Paste button, in the same
field, pasted with no alert. `SPEC.md` Appendix A.48 has both, and A.41 has the earlier
probe they came out of.

**What you paste is typed, and then forgotten like anything else.** It goes into the field
at the cursor. It is not scored, not offered as a suggestion, and not added to the bubbles
— `insertPastedText` in `Shared/KeyboardController.swift` is the whole of what happens to
it, and the word record it clears on the way is the same one every space clears.

**The button only appears when you have asked for it, when there is something to paste,
and when the bar has no prediction to show.** `BarRule` in `Shared/BarRule.swift` is the
one place that decides and its whole body is those conditions, in that order. So turning
the Paste button off in the app means the clipboard is not consulted at all — not by the
button, and not by the twice-a-second count either — and neither is it consulted while a
prediction is on the bar.

**With the offer set to show a preview, which is the only setting that reads the text at
all, the text is read once per copy and not once per time the button appears.**
`aPredictionSilencesThePollAndTheTextIsStillReadOnlyOnce` in
`KeyBoredTests/PasteOfferTests.swift` asserts that against a clipboard that counts its own
reads, and it counts the two questions separately: how often the keyboard asked which
clipboard this is, and how often it asked what was on it.

## What is held in memory, and for how long

`WordInProgress` in `Shared/TypingSession.swift` holds what you have typed since the last
word boundary. A letter you tapped is held as a `TapNeighborhood` — a short list of
candidate letters and distances for that one tap. A digit, a symbol or a quote is held as
the character itself, because there is nothing about it to score. It is a struct, and the
only one of it is `word` on `KeyboardController` in `Shared/KeyboardController.swift`.

Read `commitWord()` and `commitWordWithSpace()` there. Every path through them ends in
`discardWord()`, which is the only caller of `reset()` and empties the taps. The keyboard
holds no history in memory and no buffer of previous words: what you typed a word ago is
gone. The one thing that outlives the word you are typing is *Words you kept*, below, which
is a file rather than memory and is off until you turn it on.

## The keyboard does not learn, with one exception you turn on

Prediction is a function of your taps, the words the keyboard knows and the key geometry.
**How often you type a word never enters into it.** Type a word a thousand times and it is no
more likely to be offered on the thousand and first; the same taps against the same set of
words give the same three words, and `theSameTapsGiveTheSameAnswerEveryTime` in
`KeyBoredTests/MatcherTests.swift` asserts it. The keyboard keeps no count of what you type
and builds no model of how you write.

**The set of words the keyboard knows can change, and two things change it.** The first is
the *Words from your phone* list below, which moves when your contacts change — a different
list, not learning. The second is the exception, and it is the one you turn on: with *Remember
Words You Correct* switched on, a word you kept over a correction is added to that set, so the
keyboard stops correcting it. That is the keyboard learning the specific words you correct,
and only those. It is off until you turn it on; it learns no other words; and it still keeps
no count of how often you type anything.

`DerivedWords.entries()` in `Shared/DerivedWords.swift` and `entries()` in
`Shared/VerbatimSkips.swift` are the whole of what the keyboard adds to the bundled list —
the first the word sources, the second the words you corrected while that switch is on — and
`KeyboardController.rebuildLexicon` is where both are folded in. So a word the keyboard has
learned is a word you can read in the app, on the *Words You Kept* screen, and take back out.

Whether the keyboard should learn more than the words you correct — adapting to your typing
at large — is an open question in `SPEC.md` section 10.

## Words from your phone

**One list of words is kept on this phone**, and it exists for one reason: a keyboard that
has never heard of your friends corrects their names into ordinary words. iOS offers every
keyboard a short list of words to recognise, and on a phone with contacts that is mostly the
names in them. Only the keyboard is offered it: `loadSystemLexicon` in
`KeyBoredKeyboard/KeyboardViewController.swift` is the one place it arrives, and
`SupplementaryLexicon` in `Shared/TextReplacements.swift` is where the shortcuts are
separated from the words. The list starts switched on, and the app's *Words* section has a
screen with the words in it, when the list last changed, and buttons to rebuild it, empty it
and send it out.

**It is one file in the app group**, `DerivedWords/systemLexicon.json`, and
`Shared/DerivedWords.swift` is the only file in the project that opens it. It is also the
only one that creates a directory.

**The list is replaced, never added to.** A rebuild throws away what was stored and writes
what iOS says now, so a contact you delete leaves the keyboard the next time it comes up
instead of staying in it for good. There is no merge and no history: `replace(_:for:)` in
`Shared/DerivedWords.swift` takes the whole list every time.

**One thing is carried across a rebuild, and it is the words you swiped away.** You can
delete a single word from that screen, and because iOS hands the keyboard the whole lexicon
again at every appearance, a word simply dropped would be back within seconds. So the file
keeps two lists: what iOS offered, and which of them you took out. `DerivedList` in
`Shared/DerivedWords.swift` is both, and `words` on it — what the keyboard predicts from and
what the screen shows — is the first minus the second, worked out in that one place.

**A removal is dropped as soon as iOS stops offering that word.** Every rebuild keeps only
the removals the incoming list still contains, so the file can never hold a name after the
contact it came from is deleted, and what it records is which of the words on offer right
now you said no to. `replace(_:for:)` is where that happens and
`aRemovalGoesWhenTheSourceStopsOfferingTheWord` in `KeyBoredTests/WordSourceTests.swift`
asserts it. *Clear* removes both lists together, because they are one file.

**Nothing you type ever joins it.** The keyboard writes nothing to that list but the words
iOS handed it, and `KeyboardController` has no path from a keystroke to `DerivedWords` at
all. The words you swiped away came from that same list and not from anything you typed.
*The keyboard does not learn*, above, is the general form of this.

**Switching the list off stops it being written and stops it being used**, and it is not the
same button as emptying it. With it switched off, nothing refills it — which is what makes
*Clear* mean something, because a list emptied while the switch is off stays empty.
`storeSystemLexicon` in `KeyBoredKeyboard/KeyboardViewController.swift` and
`isEnabled(_:)` in `Shared/SharedSettings.swift` are the two halves of that.

**It never leaves the phone unless you send it.** There is no network in this project at
all, which the section above says and which a search for `URLSession` confirms. The one way
the list goes anywhere is the *Export* button on its screen, which hands the words to iOS's
own share sheet and lets you decide where they land.

**What is not covered by any of this: your Text Replacement shortcuts.** They arrive in the
same answer from iOS as the list above and they are deliberately not stored, not shown in
the app and not exportable. The paragraph above about `TextReplacements` is their whole
account.

## Words you kept

**This is the one thing in this project that writes down a word you typed, and it is off
until you turn it on.** The switch is in the app, under *Corrections*, on the *Words You Kept*
screen. With it off nothing is written and nothing is kept;
`SharedSettings.recordsVerbatimSkips` in `Shared/SharedSettings.swift` is where the default
is, and `record(_:)` in `Shared/VerbatimSkips.swift` asks it before it touches the disk.

**What gets saved is a word you kept over a correction, and only that.** The left bubble
above the keys is exactly what your taps spell. When the middle bubble is offering a
correction and you tap the left one instead, you have looked at what the keyboard suggested
and decided your own spelling stands — that word is saved. Tapping the correction saves
nothing, tapping the runner-up saves nothing, typing a space saves nothing, and tapping the
left bubble when there was no correction on offer saves nothing, because there was nothing to
keep it over. `commitBubble` in `Shared/KeyboardController.swift` is the one place any of
this happens and the condition is two lines of it;
`KeyBoredTests/VerbatimSkipTests.swift` asserts each of those cases separately.

**It is a list of words with no times and no counts.** It holds the distinct words and the
date the list last changed, and nothing about when you typed one or how often. A word you
keep skipping is stored once. `WordList` in `Shared/DerivedWords.swift` is the shape, the
same one the word list above uses, and `VerbatimSkips.json` in the app group is the file.

**It stops at 1,000 words rather than forgetting the oldest**, because forgetting the oldest
would mean keeping the order you typed them in, which is more about you than the list needs
to be. When it is full the screen says so and nothing more is saved until you clear it.

**Turned on, the keyboard predicts from it**, which is the section above: a word you kept is
added to the words the keyboard knows, so typing it again wins instead of being corrected.
`entries()` in `Shared/VerbatimSkips.swift` is the path, gated by the same switch, and
`KeyboardController.rebuildLexicon` is where it is folded in. Turned off, there is no such
path and the keyboard predicts as though the word had never been kept.

**This project implements no encryption of its own, and asks iOS for the strictest
protection class it offers.** The file is written with `.completeFileProtection`, which is
one word of `Shared/VerbatimSkips.swift` you can go and read; Apple's page for that option is
linked at the top of the same file and says what iOS does about it. It is a stricter class
than the one on the note of what you copied, because nothing writes here except a tap on this
keyboard. If a write fails, the word is not saved and nothing else changes.

**Clear empties it, and it is a separate button from the switch.** Switching the saving off
leaves what is already there; *Clear* on the same screen deletes the file. *Export* hands the
words to iOS's own share sheet, and that is the only way any of them leaves the phone: there
is no network in this project, which a search for `URLSession` confirms.

**A single word can be swiped away, and here that is a plain deletion.** Nothing regenerates
this list — a word is on it because you pressed the keys — so the word comes out of the file
and no note is kept that it was ever there. Keep the same word over a correction again and it
is saved again. `remove(_:)` in `Shared/VerbatimSkips.swift` is the whole of it, and taking
the last word out deletes the file, so emptying the list one word at a time and pressing
*Clear* leave the same nothing behind.

## The word list

75,646 English words, in `Shared/Resources/12dicts-2of12inf-lowercase.txt`, bundled in the
app and in the keyboard. It is a fixed file: not personalised, not downloaded, not updated.

It is the `2of12inf` list from 12dicts 6.0.2, compiled by Alan Beale, and it is **not**
public domain: it derives from Kevin Atkinson's AGID, whose terms are permissive and require
acknowledgment. That acknowledgment, and the full provenance, are in
`Shared/Resources/README.md`.

## If you find something this document gets wrong

It is a bug, and a more serious one than anything in the matcher. Open an issue.

**It has been wrong before, and here is the list**, because a privacy document that claims to
be checkable should show that somebody is checking it rather than only asserting that they
do.

- **2026-09-06.** Seven claims in this file were false and were removed or rewritten. The two
  worst said that iOS forbids a keyboard without Full Access from reaching the network and
  from using `UIPasteboard`. The second was measured false the same day, on a simulator, in
  `SPEC.md` Appendix A.41. They were the strongest sentences in the file and they were the
  ones nobody could check, which is not a coincidence.
- **2026-09-08.** Two more, both found by reading this file against the code rather than by
  anybody reporting them. It said the keyboard never reads your clipboard and that two lines
  touch `UIPasteboard`; a third line was added on 2026-09-08 for the preview setting and this
  file was not updated with it, so it was false for the two builds that shipped between. And
  it said that after your first keystroke the clipboard is not consulted again until the
  keyboard is next put on screen; that stopped being true on 2026-09-07 when the rule changed
  to give the offer back after every word, and it was false for six builds before the rule
  changed back.

<!-- The section below is not a claim about what the software does, so the rule at the -->
<!-- top of this file does not reach it: it is the project owner's own statement, in the first -->
<!-- person, about what happens to correspondence people send him. There is no command in -->
<!-- A.47 that checks it and there will not be one. That is not the rule failing; it is a -->
<!-- different kind of sentence. Do not weaken the header to accommodate it, and do not remove -->
<!-- the section for failing an audit it was never in scope for: it is the project owner's, -->
<!-- and only the project owner can change a word of it. -->

## AI and your data

When you send a crash report, feedback, or any other correspondence, those materials may be
reviewed and processed by AI.

I routinely opt out of having any such data used to train models. Submitted data may still
be retained by the providers of those models. At the time of writing that includes
Anthropic, OpenAI, and local models run by me.

This software is designed and ideated by a human, for humans, but it is largely written by
AI. I will always do my best to send responses myself, schedule permitting. Any message not
from me will be clearly labelled and signed as such.

I hope you enjoy the software, and that it inspires you to create and to critique.
