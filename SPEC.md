<!-- Copyright 2026 Jonah Y-M (@TG-Techie) <jonah@tg-techie.com> -->
<!-- Licensed under the MIT License. See LICENSE at the repository root. -->
<!-- This file is permitted to be edited by AI models and agents. -->

# KeyBored — specification

A domain model for a mechanistically predictable iOS keyboard: what the system is, what
states it can be in, which states are unreachable by construction, and what must always
hold.

This document is the specification. Where a number is a decision, the number is here and
the reasoning with it; where a rule is testable, it is stated so that a test can name it.
Section 8 lists the invariants by identifier, and the test suite refers to them.

---

## 1. The problem

A person typing quickly on glass lands *near* the key they meant and wants the word they
meant.

Every touchscreen keyboard solves some version of this. KeyBored's constraint is how: by
geometry alone, with no model and no learning of how you type. (You can optionally have it
remember the specific words you correct; that adds candidates without changing how any of
them are scored. Section 10 open question 1, and `PRIVACY.md`.) The method is the
constellation matching described by Ken Kocienda in *Creative Selection* — score each word
in the dictionary by how far the taps fell from where that word's letters actually are, and
take the best.

Two properties govern every decision below.

**Mechanistically predictable.** The same taps, against the same lexicon and the same
geometry, produce the same three words — every time, on every device, with no randomness,
no time dependence and no accumulated state. This is not a slogan; it is a property that
can be falsified by a test, and section 8 makes it one.

**Daily driver.** The keyboard has to be right, because a person cannot stop using their
keyboard in the middle of a sentence. A wrong correction costs more than a missing one.

## 2. Scope, as a property of the design

**In.** Stock-matching geometry and presentation; the per-tap letter bubble; constellation
matching under equal word weighting; the three-bubble candidate bar; a lexicon in which
ordinary words, contractions, common non-words and the user's own text replacements are
one kind of thing.

**Designed for, not yet built.** English word-frequency weighting. Section 5.4 defines it
as a single additive term whose coefficient is currently zero, so arriving at it is a data
change rather than a redesign.

**Deliberately absent.** No model of any kind. No learning of how you type — with one opt-in
exception, the words you correct, off by default (section 10 open question 1). No network
access. No retention of keystrokes beyond the word being typed. These are properties of the design rather than
promises about behaviour: section 3.3 states the construction that makes retention
impossible rather than merely absent, and `PRIVACY.md` gives the commands that check each
one.

**On by default, with a switch.** Swipe input (Appendix A.103). A stroke is read against the same keys
and the same trie as taps are, by distance and by a fixed table of how commonly each word is used.

---

## 3. The domain

The whole of the prediction problem is: a sequence of noisy points, a set of words, and an
ordering over them. The model below makes exactly that expressible.

### 3.1 Entities

Each is defined in terms of the others rather than in terms of the types that implement it.

**Plane** — which characters the keys currently produce: `letters`, `numbers`, `symbols`.
Shift is *not* a plane. Shifted and unshifted letters occupy identical geometry and must
share their constellations, so shift is a modifier on the letter plane and the plane is
unchanged by it.

**Key** — an identity, a role, and a rectangle. The identity is independent of what the key
currently produces. The role is either a letter or a command (shift, delete, space, return,
plane switch, next keyboard). Only letters take part in matching; commands are resolved
before the matcher is consulted and never reach it.

**Geometry** — for one width and one plane, the rectangle of every key, plus the
centre-to-centre column and row pitch. It is the single source of truth for both
hit-testing and for ideal key positions. Deriving those separately is how a keyboard ends
up predicting against a layout it is no longer drawing, so there is one derivation and both
uses read it.

**Tap** — a point in keyboard coordinates. Not a letter. The point is the entire signal the
matcher runs on; rounding a tap to its key at the moment of touch discards the thing being
measured, so a tap is never rounded.

**Tap neighbourhood** — for one tap, the letters that tap could plausibly have meant, each
with its cost. Ordered by cost, non-empty, and bounded in size. Defined in section 5.2.

**Word in progress** — the tap neighbourhoods since the last word boundary, plus whether
shift was down for the first of them. This is the only mutable state in the system and it
is destroyed at every boundary.

**Lexicon entry** — a pair of strings and a source:

    tapForm     the letters you actually press, letter plane only
    insertion   the text that appears when this entry is chosen
    source      builtin | contraction | idiom | textReplacement | userAdded

The separation of `tapForm` from `insertion` is the structural decision of this
specification, and it is what makes four different-looking features one mechanism:

- An ordinary word has them equal: `cat` → `cat`.
- A contraction has them differ by punctuation: `dont` → `don't`. The user never reaches
  the symbols plane, and the constellation is still computed over letters only.
- A common non-word — `lol` — is an ordinary entry with a different source.
- A user's iOS text replacement is the same shape: `omw` → `On my way!`.

Because they are one shape, they are one trie, one search and one ranking. There is no
special-case code path anywhere in the matcher, and adding a source cannot introduce one.

**Constellation** — the ideal tap point for each letter of an entry's `tapForm` under a
given geometry: the shape a perfect typist would produce. Derived from the geometry,
never stored with the lexicon, recomputed when the geometry changes.

**Candidate** — an entry together with its score against a tap sequence.

**Candidate bar** — exactly three slots. Section 6.

**Commit** — what a word boundary puts into the text: either the literal or a correction.
Section 6.3.

### 3.2 States and transitions

The system as a whole is a plane, a shift state, and a word in progress. Everything else is
derived. `A` below is the auto-capitalization of section 3.4 — a fact read out of the field,
not a remembered one — and `s` is one of `off`, `oneShot` and `locked`.

    (plane, s, word)  --letter tap on letters plane-->  (plane, s = oneShot ? off: s, word + tap)
    (plane, s, word)  --letter tap on other plane-->    (plane, s, ∅)         text inserted as struck
    (plane, s, word)  --space / return-->               (plane, A(s), ∅)      commit, then separator
    (plane, s, word)  --delete-->                       (plane, word−1 empty ? A(s) : s, word − last tap)
    (plane, s, word)  --shift, within 0.3s of the last shift-->  (plane, locked, word)
    (plane, s, word)  --shift, otherwise-->             (plane, s = off ? oneShot: off, word)
    (plane, s, word)  --plane switch to p-->            (p, s, ∅)
    (plane, s, word)  --bubble tap-->                   (plane, A(s), ∅)      chosen text and a space inserted (A.105)
    (plane, s, word)  --host changed the field-->       (plane, A(s), ∅ or word)  see 3.4

`A(s)` is `s` itself when `s` is `locked`, and the field's auto-capitalization otherwise: a
latch is the user's and no boundary clears it. A field asking for `.allCharacters` produces
`locked` directly, which is the same state under a different cause and is why nothing in the
letter path has to special-case that field any more.

Three of those are the load-bearing ones.

**A word ends at every boundary, and ending it destroys it.** There is no path from a
committed word back to the taps that produced it. That is what makes section 3.3's
retention claim structural.

**A tap on a non-letter plane ends the word.** A digit or a symbol is not a tap the matcher
can score, because the constellation is defined over letters. Rather than scoring it badly,
the model refuses to represent it: the word ends and the character is inserted as struck.

### 3.3 States that cannot be represented

The useful half of a domain model is what it makes impossible. Each of these is a
consequence of the construction, not a rule someone has to remember.

**An empty tap neighbourhood.** Every tap inside the keyboard has a nearest key, and the
neighbourhood is built from that key outwards, so it always contains at least one letter.
No caller handles an empty case because there is no empty case. *(Invariant I3.)*

**A prediction that depends on history.** The word in progress is a value, replaced at
each boundary, and the matcher is a pure function of `(taps, geometry, lexicon)`. There is
no accumulator to consult, so "the same taps give a different answer" has nowhere to come
from. *(Invariant I1.)*

**Retained keystrokes.** There is no buffer of past words, no log, and no store. The only
text that outlives a word boundary is the text that was inserted into the host app's field,
which was already the user's. This is why the privacy claim is checkable rather than
promised.

**A layout the matcher does not share with the view.** Both read one geometry. A key drawn
where the matcher does not think it is cannot be constructed.

**A ranking that depends on enumeration order.** The tie-break in section 5.4 is total, so
two runs cannot order equal-scoring candidates differently. *(Invariant I2.)*

**A correction that changes what a bubble said it would.** The bar is cased and rendered
from the same values the commit inserts. Section 6.

**A shift that is on but not one of the two ways of being on.** `ShiftState` has three
cases and no flag beside them. This was a `Bool` until 2026-09-05, and the state it could
not hold was caps lock: `off` and `oneShot` both mean "not latched", `oneShot` and `locked`
both mean "shifted", and neither pair collapses without losing the other distinction — so a
double tap on shift undid the first tap instead of latching, and the drawn key could not
tell the two shifted states apart either.

### 3.4 Auto-capitalization is read, never remembered

The shift flag is one bit, and there are two quite different things it can mean: *the user
pressed shift*, and *the cursor is at the start of a sentence*. Only the first is the
keyboard's own state. The second is a fact about the field, and the field can change without
the keyboard touching it.

So at every point where the shift state is the keyboard's to decide — a word boundary, a
delete back to nothing, a change the host made — it is recomputed by asking the document what
precedes the insertion point. `TextDocument.textBeforeInput` is that question;
`UITextDocumentProxy.documentContextBeforeInput` is the answer in the extension. Nothing
before the cursor, a newline, or a terminator followed by a space, all begin a sentence. A
terminator with no space after it does not, so `Dr.` mid-sentence stays mid-sentence.

Pressing shift is untouched by any of this. It is the user's, and it is one-shot: it applies
to the next letter and releases.

**Why it is written down as a rule rather than as a fix.** The flag was initialized `true`
once at construction and thereafter only ever toggled by the shift key. That is
indistinguishable from correct behaviour until something outside the keyboard edits the
field — and then it is silently wrong for the rest of the session. Found on 2026-09-05 by
clearing Safari's find field with the app's own clear button and typing: `hi there`, where
the stock keyboard gives `Hi there`.

The host reports its own edits and the keyboard's through the same callback. They are told
apart by looking rather than by remembering: if the text before the cursor still ends with
the letters this keyboard believes it typed, the change was its own and the word in progress
survives. Otherwise the word is discarded, because it no longer describes anything on screen.

---

## 4. Geometry

The keyboard matches the stock iOS keyboard's dimensions and presentation. A custom
keyboard extension does not inherit stock metrics — it declares its own height and draws
its own keys — so matching is something this project does deliberately and has to keep
doing across iOS releases.

Horizontal metrics are fractions of the keyboard's width, because stock columns scale with
the screen. Vertical metrics are in points, because stock rows do not: a taller phone gets
the same 45pt keys, not taller ones. Appendix A carries the measurements every constant
comes from.

Key width is derived from the remainder — width, less both margins, less the nine gaps,
divided by ten — rather than from its own fraction, so a row lands exactly on both margins
instead of a pixel short.

The suggestion strip is reserved above the first key row unconditionally, whether or not
it has anything in it. Rows that shift by 35pt mid-word because a prediction appeared would
be worse than no bar at all.

Required for a daily driver, and all present: the per-tap letter bubble above the key being
held, planes, shift, delete, return, and the next-keyboard globe (which Apple requires in
any case).

**Hit-testing** is by rectangle first, so that the gaps between keys behave the way stock's
do, falling back to nearest centre only for a point inside the keyboard that landed in no
key. A point above the first row — in the suggestion strip — is not a key press.

---

## 5. The matcher

### 5.1 The score

For an entry whose `tapForm` is c₁…cₙ and a tap sequence t₁…tₙ of the same length:

    S = Σᵢ  manhattan( tᵢ, centre(cᵢ) )

with distances in **normalized key units**: Δx divided by the column pitch, Δy divided by
the row pitch. Lower is better.

Normalization is what makes a score portable. A threshold tuned on one screen size means
the same thing on the next, because "half a key away" is the unit rather than "twenty-one
points away".

Manhattan rather than Euclidean: it is cheaper, and on keys that are wider than they are
tall it penalizes vertical error more than Euclidean would, which matches the fact that
hitting the wrong row is a worse mistake than drifting within one.

### 5.2 The neighbourhood

For each tap, the admissible letters are the **3×3 block of keys centred on the key that
was struck, clamped to the keys that exist.**

Clamped, not padded. There is no row above `q` and no column left of `a`, so a corner tap
legitimately has four neighbours and an edge tap six. Nine is the interior case, not a
guarantee, and code that assumes nine is wrong at the edges of every keyboard.

Within each row of the block, the column is the key nearest the tap **in x**, found by
position rather than by arithmetic on indices — the rows are offset by half a pitch, so the
key above `s` is not the key with the same index.

An entry is rejected outright if any of its letters falls outside the corresponding
neighbourhood. That rejection is what keeps the search cheap.

### 5.3 The search

The lexicon is a trie over `tapForm`. Matching walks it one tap at a time, extending each
live node only along edges whose letter is in that tap's neighbourhood, and accumulating
cost. Nodes are dropped when their partial cost exceeds a ceiling or when the live set
exceeds the beam width. At depth n, the terminal live nodes are the candidates.

Cost is O(n × beam × 9), with no data-dependent blowup: no backtracking, no probability
mass to normalize, nothing that behaves differently on a second run. The claim is owed a
measurement rather than a re-reading, and section 9 records it.

**Dropped and doubled taps are forgiven**, because that is what fast thumbs on glass
produce. They are not a second matcher; they are two more transitions in the same search:

- an **omission** follows a trie edge without consuming a tap — a letter the user missed;
- an **insertion** consumes a tap without following an edge — a tap that was a stray.

Both cost a penalty expressed in the same normalized key units as the distances, so a slip
competes against sloppiness on one scale rather than two.

### 5.4 Ranking

Sort ascending by score. Ties break in two steps, and neither is discovery order:

1. **The entry that changes nothing wins.** Where `well` and `we'll` fit a tap sequence
   equally, the plain word takes the middle bubble and the contraction takes the right-hand
   one. A keyboard whose stated virtue is predictability should not reach for an apostrophe
   on a coin toss.
2. **Then lexicographic order of `insertion`**, which makes the ordering total.

Never insertion order, never hash order. A ranking that depends on how a dictionary
happened to enumerate is not mechanistically predictable, however deterministic its
individual scores are.

**Frequency weighting, when it arrives**, is one additive term on the same score:

    S' = S + λ · penalty( frequency(entry) )

with λ = 0 giving exactly today's equal weighting. That is the whole of the change, and it
is why the interface is "tap sequence → ranked candidates" with the scorer behind it.

Taps still have λ = 0. Strokes have the term (Appendix A.103), because a stroke crosses keys it did
not mean and a tap does not.

**Where this sits relative to published work.** The literature on touchscreen keyboard
decoding is Bayesian: the probability of a word given a tap sequence is a spatial
likelihood — how well the touches fit the keys — times a language-model prior — how likely
that word was to begin with. KeyBored is that decoder with a **flat prior**. Every word is
equally likely a priori and only the geometry speaks. The restriction is deliberate rather
than unfinished, and frequency weighting is the prior returning rather than a feature
bolted on. *(This framing is second-hand — from a survey of search summaries, not of full
papers — and should be checked against primary sources before this document is cited for
it.)*

**Under a flat prior, the size of the word list is the weighting.** This is why the bundled
list is 19,217 words rather than the 41,000 or 82,000 available under the same licence, and
why it is not a placeholder awaiting a bigger one. With every word weighted equally, each
additional obscure entry is one more equal competitor for the same taps: a larger list does
not make the keyboard know more, it makes it less sure. Growing the list is something
frequency weighting earns.

### 5.5 Constants

These are the specification, not implementation detail. Each is a decision, and the ones
that are starting values rather than measurements say so.

    neighbourhood            3 rows × 3 columns, clamped to existing keys
    omission penalty         1.5 normalized key units       starting value
    insertion penalty        1.5 normalized key units       starting value
    maximum edits per word   1
    beam width               256
    correction slack per tap 0.5 normalized key units       starting value; per level, 6.3

**One edit per word**, not two: two multiplies the reachable words far faster than it adds
words anybody meant, and every word it adds is one the bar might offer.

**Correction slack of half a key per letter** is the threshold the commit rule needs and
the one number in this document with the least behind it. It is the first thing to tune
against real typing, and since 0.0.86 the person typing tunes it: it is one of the two numbers
an Auto-Correction level sets (6.3).

---

## 6. The candidate bar and the commit rule

### 6.1 The three slots

    left    the literal — the nearest letter per tap, in order, unchanged
    middle  the best candidate
    right   the second best candidate

**The literal** is computed per tap, independently, with no lexicon involved. It is always
available, always cheap, and always exactly what the fingers did — the ground truth against
which the other two slots are proposals. It is also the fallback for every case the matcher
declines: no candidates, too many taps, a plane the matcher does not run on.

**If the best candidate equals the literal**, it is not shown twice: the literal slides into
the middle slot, where the eye already is, and the runner-up takes the right.

**A slot with nothing to show is empty.** It never falls back to filler.

**One of the slots is the one a boundary takes, and the bar says which.** `CandidateBar`
carries `takes`, either the literal or the middle slot, filled in by the same `Predictor.resolve`
that fills the slots; a space commits that slot's text and nothing else (I12). When it is the
middle slot, that slot's word is set semibold at the primary label colour, and the other two
stay regular and dimmer; when it is the literal, all three are regular. Stock draws the same
fact as a pill behind the slot (A.86: seven cases, and in every one the pill was what the space
committed), and 0.0.44 shipped with one. The pill did not fit the strip, so the marker became a
change of text style instead. Italics, underline and bold were the candidates, and those three are
examples rather than a menu. Semibold was chosen because an underline is a third rule on a strip made
of two and reads as a link, SF's italic at 17pt on that grey is faint, and semibold is the weight
iOS sets the chosen segment of a segmented control in. The rules stay drawn, since they went
with the pill only because its edges did their job. So an edit-carrying reading like `Burls`
for `URLs` is still offered in the middle slot when the boundary keeps the literal, regular; and
when the boundary replaces the word, the replacement is what the middle slot holds, semibold,
however the rankings would have ordered the offers.

**Before the first tap of a word, all three slots are empty, and that is a decision.** All
three are functions of the taps — the left one *is* the taps, the other two are the
matcher's answer to them — so with no taps there is no question to answer. The bar could
instead be pre-filled with common words, but under the flat prior of section 5.4 there is
no such thing as a likelier word: every entry ties, so anything shown there would be an
arbitrary three chosen by the trie's iteration order and presented as a prediction.
Frequency weighting is exactly what would make a pre-tap bar meaningful. Until then, an
empty strip is the honest render.

**The left slot is drawn in typographic quotes and the other two are bare.** The quotes are
how the strip distinguishes "this is exactly what you typed" from "this is a word I know".
Without them the three slots read as three dictionary words, one of which happens to be
misspelled, and the left slot's purpose — a visible escape hatch — stops being legible.

The quotes are presentation and nothing else. The literal value holds bare characters,
tapping the bubble inserts bare characters, and both halves are tested. A decoration that
could reach the text field would be a defect.

**Tapping any bubble** commits that text and suppresses correction for that word.

**A selected word is an input too, and the strip is about it while it is selected.** The
controller holds a `TypingInput`: a run of taps, or the text the host reports as selected
(A.87). A selection of one word of letters is scored by placing each letter at its key's
centre, the word's own constellation, and searching the same trie the same way
(`Predictor.replacement(forSelection:)`). What comes back is an offer and not a resolution:
there is no boundary decision in it. Stock draws a selected word's replacement alone in the
strip, one wide slot with a rule 30pt from each edge, no literal and no pill, and a space
replaces the selection with a space rather than with the offer (A.86). So the strip draws
`BarContent.replacement` the same way, tapping it anywhere replaces the selection, and a space
or a delete ends the selection without taking it. No offer when the selection is not one word
of letters, when it is already a word the lexicon knows (A.16: what a person typed is not
second-guessed), or when nothing edit-free reads better; the offer takes the selection's own
casing. A.89 has the host readings.

### 6.2 Casing

The matcher works in lowercase: `Don't` and `don't` are one constellation, and splitting
them would double the lexicon to say nothing.

But a commit rewrites text that is already in the field, so casing has to be carried
alongside the taps or the first word of every sentence silently loses its capital. The word
in progress records whether shift was down for its first tap and re-applies that to whatever
is committed — correction or tapped bubble alike — and the bar is cased the same way, so
each bubble shows exactly the text that tapping it inserts.

**First letter only.** A correction can be a different length from the taps that produced
it (`dont` is four taps, `don't` is five characters), so **there is no honest per-tap
mapping** and none is invented.

### 6.3 What a word boundary commits

Neither "always correct" nor "only when tapped". A boundary chooses, and what it chooses on
is how far the typing sits from the word:

    literalCost = Σᵢ distance from tapᵢ to the key it actually struck
    slack       = literalCost + slackPerTap × tapCount
    weight(R)   = cost(R) + price × edits(R)
    commit the reading of least weight when its weight < slack, otherwise the literal

`literalCost` is the intrinsic sloppiness of the typing, and comparing against it rather
than against zero is what makes the rule fair in both directions. Someone typing carelessly
does not thereby lose their corrections; someone typing precisely does not have one forced
on them.

A word typed sloppily but unambiguously has a best match barely worse than its own literal,
and corrects. A name, an abbreviation or a password has a best match far worse than its
literal, and stands. That second case is the one a daily driver cannot get wrong.

**An edit is priced by length.** A reading that supposes a tap was dropped, doubled, swapped
or aimed outside its block is an edit (5.3), and the matcher's own penalty for it is a flat
1.5. An edit is one event, so it is priced once and not per tap (A.29); what it competes
against is the chance the typing was meant exactly as it stands, and that chance falls with
every tap. So `price` is set where an edit becomes affordable at dead centre:
`slackPerTap × (shortestEditedWord − 1) − omissionPenalty`, which makes one dropped tap
commit from `shortestEditedWord` taps up and not below. **A space nobody struck is never
bought**: two words run together is the commonest shape a real word missing from the list
takes, so a split carrying an edit is offered in the bar and never committed. A.98.

**The two numbers are a setting, `SharedSettings.autocorrection`, and off is one of its
states.** `Autocorrection` in `Shared/Autocorrection.swift`:

    level      slackPerTap   shortestEditedWord
    Off        —             —                    the boundary commits the literal
    Light      0.35          never
    Standard   0.5           9                    the default
    Strong     0.65          6

Off is not "no suggestions": the reading is still ranked and still shown in the bar, and a tap
on it still applies it. `Predictor.decide` reads the level on the single line where a boundary
decides to overwrite (`if let policy = autocorrection().policy, let replacement = correction(...)`),
so there is no second policy path and I12 still holds: the bar and the boundary are one
decision. The level is read live per keystroke, so the app's picker takes on the next word.
The switch it replaced let people choose between the suggestion and exactly what they typed,
with the present behaviour as the default; that choice is Off. The levels answer a request for an
adjustable aggression on autocorrect. The app calls it Auto-Correction, iOS's own word for the
same control. A.98 has what each level was measured to do and whose judgment the numbers are.

---

## 7. The lexicon

One trie, built at startup from five sources. There is no special-case path for any of
them; they differ only in `source`.

1. **Built-in dictionary.** The `2of12inf` list from 12dicts 6.0.2, unioned with the
   `3esl` list it replaced — 75,646 words after filtering to plain lowercase entries —
   bundled at `Shared/Resources/12dicts-2of12inf-lowercase.txt`. `2of12inf` is the core
   vocabulary **with its inflections**, which is the whole point: `3esl` had `edit` and not
   `editing`, `cat` and not `cats`. **Not public domain** — it derives from AGID, whose
   terms are permissive and require the acknowledgment the README beside the file carries,
   along with AGID's own sources' notices and what was filtered out. It was 19,217 words
   until 2026-09-06, for the reason in section 5.4; Appendix A.16 is why that changed and
   what had to change with it.

2. **Contractions.** `tapForm` without the apostrophe, `insertion` with it. A user who
   *does* type the apostrophe still gets the right result, because the apostrophe ends the
   word and the literal stands.

3. **Idioms.** `lol` and its neighbours: things people type often that are not words.

4. **Text replacements.** Built, and **not part of the trie**. From `UILexicon`, via
   `UIInputViewController.requestSupplementaryLexicon(completion:)`, which A.52 measured
   arriving with `hasFullAccess` false: the entitlement cost the guide implies is not one.
   `Shared/TextReplacements.swift` is an exact-string table that sits beside the matcher,
   consulted before any scoring happens and never reaching the lexicon, the search or the
   cost function. It keeps only the entries whose two sides differ, because 30 of the 31
   entries measured were words to recognise rather than shortcuts to expand. Whether the
   *words* should join the trie is open question 1 in section 10 and is deliberately
   untouched.

5. **User-added words.** Partly built in 0.0.53: the words you correct, off by default. A
   keyboard that learns is not mechanistically predictable unless what it learned is visible
   and editable, and that is exactly the shape here — the kept words are on the *Words You
   Kept* screen, removable one at a time or all at once, and the store is the one shared
   between the app and the extension (A.46 measured the shared container working with
   `hasFullAccess` false, on a simulator). The kept words reach the trie as `userAdded`
   entries; A.81's 0.0.53 section is the account. What is still not built is learning beyond
   the words you correct — adapting to your typing at large — which is the open half of
   question 1 in section 10 and a question about what kind of product this is.

A trie node holds a **list** of entries rather than one, because two entries can share a
tap form: `well` and `we'll`, `its` and `it's`. Storing one would make the other
untypeable, and which one survived would depend on load order.

---

## 8. Invariants

Stated so they can be tested, and named so a test can cite the rule it is checking.

- **I1 — Determinism.** The same tap sequence, lexicon and geometry produce a
  byte-identical bar, within one process and across processes.
- **I2 — Total ordering.** Candidate ranking never depends on enumeration, insertion or
  hash order.
- **I3 — Neighbourhood well-formedness.** Never empty; never larger than the configured
  block; always ordered by cost.
- **I4 — The perfect constellation.** For every entry, feeding its own ideal constellation
  as taps ranks that entry first at cost zero. This is the algorithm's definition, and it
  catches geometry and normalization errors immediately.
- **I5 — The literal.** For any tap sequence, the left slot equals the per-tap nearest
  letter. Checkable as a property over random points inside the keyboard.
- **I6 — Geometry parity.** Built key rectangles match the measured stock proportions in
  Appendix A.
- **I7 — Reserved strip.** The first key row's top edge is the suggestion strip's height,
  regardless of whether the bar has content.
- **I8 — Presentation is not insertion.** What a bubble displays and what tapping it
  inserts differ only by presentation, never by content.
- **I9 — Casing agreement.** The text the bar shows is cased identically to the text a
  commit would insert, on both branches of the commit rule.
- **I10 — Non-words survive.** A tap sequence with no plausible candidate commits as its
  literal.
- **I11 — Bounded latency.** One match against the full lexicon completes well inside a
  keystroke interval. This is the measurement section 5.3's claim is owed.
- **I12 — The bar and the boundary are one decision.** The word a space commits is a word
  the bar is showing, and the bar shows which one it is; both read one resolution computed in
  one place, so "the bar and the space disagree" is not a state the code can express. Held
  since `1a8fe2e`: `Predictor.resolve` is the one place, `CandidateBar.takes`
  names the slot a boundary applies, the controller commits `Resolution.commit` and the view
  emphasises `takes`; `theBoundaryTakesTheSlotTheBarLights` asserts it over thirteen runs at host
  tap points, and A.88 has the host readings. Before it, as of `7e0f3bc`, `Predictor.bar(for:)`
  and `Predictor.commit(for:)` decided separately, and on 2026-09-10 `URLs` showed `Burls |
  Curls` while a space committed `Irks` (A.85 section 3). The rule that came out of it is that
  the bubble bar and the space bar never disagree, and that the answer is computed in one place
  only. The reason is the part to design against: code for something this critical to predictable
  behaviour has to be well structured, easy to review, domain driven, and written to be read.
  Good code is often well segmented deep modules that hide abstraction behind well defined narrow
  interfaces, and is overall simple. So the invariant is met only if the bar and the boundary both
  read one resolution through one narrow, defined interface. A second place that derives its own
  answer from the same inputs is the duplication this rule forbids, whatever the diff looks like,
  and a wide interface is how one grows later.

### 8.1 A shared setup line is a shared blind spot

Recorded because it has already cost this project a bug, and because a count of tests will
not show it.

Every test of the commit rule opened by clearing the keyboard's initial auto-shift, because
lowercase assertions were easier to write. That one convenience line deleted the exact
condition under which the commit path was broken — a correction re-inserted the matcher's
lowercase output, so the first word of every sentence lost its capital. Eleven tests
covered the commit path and the real coverage of a capitalized commit was zero. A twelfth in
the same style would have widened nothing.

**A line repeated in the setup of every test in a group is not covered by any of them.**
When a convenience appears in every fixture, the state it removes is the state nothing is
checking, and the way to find out is to write one test *without* it rather than another
with it.

The test that caught it was not looking for it: it was proving that the left bubble's quotes
are drawn but never typed, and it typed the word the way a person starts a sentence — on a
fresh, shifted keyboard. Fixture realism is not decoration. It is what lets a test find
something nobody was looking for. Prefer fixtures that do what a person does over fixtures
that are convenient to assert against.

### 8.1a A differential is only as complete as the state space it samples

Every side-by-side taken on this project in its first week was taken with the keyboard in
**one shift state**, and every one of them read as exhaustive: two keyboards, the same field,
the same device, the same capture, measured to the pixel. A defect that exists only in the
other state was invisible to all of them.

That is what A.32 was. The letter cap was set at one point size, which happened to be exactly
stock's minuscule, so the unshifted keyboard measured perfect and the shifted one was 15%
oversized. A shifted screenshot is what found it; no method we were running could have.

It is the same shape as four earlier misses recorded elsewhere in this document — measuring
stock against stock (A.9), a rounding compared against itself, a hardware-keyboard setting
that silenced the software one, a two-second hold that measured iOS's own long-press gesture
rather than the pressed cap. In each of them the comparison was sound and the *set of states
it ran over* was not.

**So a differential carries the state space it sampled, and says so.** The rest of this
document's comparisons inherit the same hole and are marked where they sit: the pressed
state, the number and symbol planes, and the key preview were all measured unshifted, and
A.23 and A.25 should not be read as covering the shifted keyboard. Nothing about them is
known to be wrong; nothing about them has been looked at.

### 8.1b A correct measurement of the wrong thing survives every other check

Distinct from 8.1a and from the instrument faults, because nothing about the instrument or
the sampling was wrong. A.7 scanned two stock captures key by key, found `123` / space /
return at identical spans in both, and concluded that stock's bottom row does not change
with the field. Every pixel in it is right. **The column was labelled `.URL` and the capture
was Safari's address bar, which is `.webSearch`** — a field that does change the row, and
whose period key A.14 found the next day by measuring the same field again and A.39 found
in three more.

The reason it survived is that everything a check normally looks at was sound: two captures,
one reference, agreement to the pixel, a claim narrower than the evidence. What was wrong was
the name attached to the data, and no amount of re-measuring the same two captures would have
shown it. It took reading `keyboardType` off the field with a probe build — which is what
A.14 did, and what A.39 did again when a Contacts url field turned out to report `.URL` after
all while the keyboard was already on screen.

**So a field kind is read, not recognised.** A capture is labelled with what the field
answered, or with the app and the field a person can go and look at, and never with what the
keyboard looks like it is for. The same applies to any property of a host that a screenshot
appears to show: the screenshot is evidence about pixels and about nothing else.


### 8.1c A test that reads its environment lets the environment decide the result

`theLetterKeepsItsHeightAboveTheCapOnAClippedBulb` renders a key preview and finds the
letter by scanning for dark opaque pixels — sound, because the bulb's fill is the light cap
colour and the ground is clear, so the only dark pixels in the image are the letter. It
never said so. The appearance came from whatever the simulator happened to be set to, and
on 2026-09-06 a screenshot session left the iPhone 17 Pro in dark mode: the fill itself went
dark, the scan matched the first pixel of the image, and the test reported the ink at the
very top of every bulb. Five expectations failed at once with numbers that read exactly like
a geometry regression, in a run whose only other change was the space bar's trackpad.

**What makes this its own entry** is that no amount of reading the test or the code it tests
would find it. The code was right, the test was right, and the input the test never named
had changed. It cost the time to build a clean worktree at `HEAD` and run it there — and
that run was itself wrong, because it shared the simulator with the run it was being
compared against.

**Pinning the appearance was the obvious fix and it does not work.** Neither
`overrideUserInterfaceStyle` on a view that has no window nor
`UITraitCollection.performAsCurrent` around the render changed what came out of the
renderer — measured by running the whole suite in each appearance rather than by reading
the documentation: 116 passed with the device light and the same five failed with it dark,
with the pinning in place both times.

So the scan stopped assuming a palette instead. It samples the bulb's own fill from the
image, at a point inside the shape and above the letter, and calls ink anything opaque that
is far enough from it. That is right in either appearance and needs no trait collection at
all, which is the better property regardless of whether pinning could have been made to
work.

The second lesson stands on its own: **two test runs do not share a simulator.** The clean
worktree at `HEAD` built to compare against ran at the same time as the working tree's, both
installed the same bundle identifier on the same device, and the baseline came back
reporting 69 tests including one that only exists in the working tree. It was not a
baseline; it was two runs interleaved.

### 8.2 A label's frame is not where its ink is

Recorded because it has now put text in the wrong place twice in one morning, in two
unrelated views, and both times the code read as though it were correct.

A `UILabel` lays out a *line box*: ascender, descender and leading, sized to the font
rather than to the characters. The glyphs sit inside it, off-centre, at a position that
depends on which characters they are. So neither of the two things you naturally do with a
label puts its ink where you meant:

- **Centring the label does not centre the glyph.** The key preview's letter was centred in
  the bulb and drew 15px above where stock's does, because a lowercase `a` occupies the
  x-height band and the line box reserves room for an ascender and a descender it does not
  use. The fix is not an offset: the letter is centred in a box that was *measured*, and
  the box is a constant of its own with no relationship to any part of the shape.
- **Insetting the label from an edge does not inset the glyph.** The space bar's corner
  mark was placed with its frame's bottom at stock's 18px inset and drew 10px high — the
  descender, which "BoreKey 0.0.9" spends on its `y` and stock's single `A` does not spend
  at all. The fix is to anchor the *baseline*: the frame's top goes at
  `edge - inset - font.ascender`.

**The general rule: if a number was measured off ink, it has to be applied to ink.** A
measurement taken from a screenshot is a statement about glyphs, and handing it to a label's
frame silently reinterprets it as a statement about line boxes. The two differ by the
font's own metrics, which is why the error is a plausible-looking handful of pixels rather
than something obviously wrong.

The preview's letter is in Appendix A.19 and the space bar's mark in A.21, both with
the before-and-after positions. **The third time was the letter on a cap**, A.33, and it
carries the part the first two did not reach: a label whose font changes has to be laid out
again, because the frame that puts one font's ink in the right place puts another's
somewhere else.

---

## 9. What exists, and what it was measured to do

**Routing lives in `Shared/`, not in the extension.** What a space commits, what delete
undoes and when a word ends is where a keyboard's real behaviour is; behind
`UIInputViewController` all of it would be reachable only by installing a keyboard and
typing on it by hand. The controller takes a two-method text destination instead, so the
extension, the container app's try-it surface and the tests all drive the same code. The
container app is not a mock-up: it runs the same controller and the same view.

    Shared/KeyboardGeometry.swift       stock metrics, geometry, hit-testing
    Shared/Lexicon.swift                lexicon entries, the trie
    Shared/ConstellationMatcher.swift   tuning, neighbourhoods, the beam search
    Shared/TypingSession.swift          word in progress, candidate bar, the commit rule
    Shared/EnglishLexicon.swift         loads the bundled list and the hand-held entries
    Shared/Resources/                   12dicts 2of12inf, 75,646 words, plus provenance
    Shared/TextReplacements.swift       the user's own shortcuts, beside the matcher
    Shared/KeyboardController.swift     routing
    Shared/KeyboardView.swift           the keys, the preview bubble, the bar
    KeyBoredKeyboard/KeyboardViewController.swift  UIKit plumbing, and nothing else
    KeyBored/ContentView.swift          the container app's try-it surface
    KeyBored/AppIcon.icon               Icon Composer document, five flat layers
    KeyBoredTests/MatcherTests.swift    the matcher, by invariant
    KeyBoredTests/KeyboardControllerTests.swift  the routing, end to end
    KeyBoredTests/KeyboardViewTests.swift        what the keyboard draws, not just computes
    KeyBoredTests/StockLikenessTests.swift       geometry and colour against Appendix A
    KeyBoredTests/PasteOfferTests.swift          when the paste button is offered, and what
                                                 a point in the strip means while it is
    KeyBoredTests/TextReplacementTests.swift     the shortcut table, against a stub lexicon

Measured behaviour, from the tests rather than from reading the code:

- Geometry lands within 1.5px of every measured value in Appendix A at 430pt. *(I6)*
- A word's own perfect constellation ranks it first at cost zero. *(I4)*
- `hello` typed with every tap a third of a key right and a quarter low still ranks `hello`
  first.
- `helo` and `helllo` both reach `hello` through one edit.
- `dont` predicts and commits `don't`; `well` commits unchanged; `xkqjv` is left alone.
  *(I10)*
- On a fresh, shifted keyboard `dont` commits as `Don't`; after shift is cleared, as
  `don't`. *(I9)*
- After typing `dont` on a fresh keyboard the three bubbles read “Dont”, Don't and Font —
  asserted off the rendered buttons, and rendered to a PNG by the same test so it can be
  checked by eye. *(I8)*
- The same taps give the same answer across eight fresh matchers. *(I1)*
- Shift starts on and releases after one letter; delete walks the word back a tap at a
  time; switching to the digits plane ends the word and types literally.
- Two taps on shift inside 0.3s latch it, and the latch survives a space; two taps ten
  seconds apart do not latch; a tap on a latched shift releases it without relatching.
- Each of the three shift states draws a glyph, and all three glyphs resolve to an image
  on this SDK — the failure mode of a wrong symbol name is a blank key, not an error.
- Holding delete repeats it, waits before the first repeat, and stops on release.
- Holding the space bar turns it into a trackpad: after the hold every cap fades to 0.6 and
  loses its contents, a drag moves the caret by whole characters while keeping the leftover
  fraction, and the lift that ends it types no space. A finger that drifts before the hold
  elapses stays an ordinary space-bar press. Appendix A.40.
- The strip above the keys offers a paste when there is text on the clipboard and nothing
  has been typed since the keyboard came up, and offers words otherwise — one or the other
  and never both, because the two are arms of one value. The first keystroke ends the offer
  and deleting back to an empty field does not bring it back; a fresh presentation does.
  Pasted text commits the word in front of the caret and is not scored into the bar.
  Appendix A.48.
- A Text Replacement shortcut takes the middle bubble and empties the right one, and a
  space commits the expansion ahead of anything the matcher would have said. An entry whose
  two sides are the same expands nothing, and a word with no shortcut behaves exactly as it
  did before the table existed. Appendix A.52.
- Every command cap answers to a touch anywhere inside it, not only at its centre.
- Emptying the field from outside the keyboard re-arms the capital, and the keyboard's own
  insertions do not disturb the word in progress even though the host reports both the same
  way. Section 3.4.
- Every key cap and the candidate bar clear a 4.5:1 contrast ratio against the colour behind
  them, in both `UIUserInterfaceStyle`s.
- One match against the full 19,217-word lexicon runs in under 20ms on a simulator. *(I11)*

**Five defects were found by running rather than by reading**, all fixed. Three in the
scaffold: the test target had no `Info.plist` and could not code sign; neither the app nor
the extension generated the standard bundle keys, so the app built and could not install;
and the extension had no `CFBundleDisplayName`, which the installer refuses.

Two more got past all of that and reached TestFlight, because a green build and a passing
suite say nothing about either:

- **The letter keys rendered blank in dark appearance.** `KeyCap.label` inherited `.label`,
  which is white, on caps hard-coded white. The whole palette is now dynamic, with the dark
  values sampled from a screenshot of the stock keyboard rather than chosen.
- **Typing inserted nothing into a host app.** `KeyboardController` held its `TextDocument`
  weakly and both hosts construct their adapter inline, so it was deallocated the instant
  `init` returned. Forty tests passed because each held its fake document in a local for the
  length of the test — an ownership no real host has. `HostIntegrationTests` now builds its
  document the way a host does.

A build that succeeds is not an app that runs, and an app that runs is not a keyboard that
types. `RELEASING.md` makes typing with it on a simulator a required step before an upload.

---

## 10. Targets, entitlements, distribution

    KeyBored/            container app, com.tg-techie.app.keybored
    KeyBoredKeyboard/    extension,     com.tg-techie.app.keybored.keyboard
    Shared/              compiled into app, extension and tests
    KeyBoredTests/       swift-testing

Deployment target iOS 26.0; Swift 6 with `SWIFT_STRICT_CONCURRENCY: complete`. The project
tracks no `DEVELOPMENT_TEAM`: a signing identity belongs to whoever is building, not to the
repository. `RELEASING.md` carries the archive and distribution procedure.

**The project is KeyBored and the shipped app is BoreKey.** Everything above — targets,
directories, bundle identifiers, the App Store Connect SKU — is KeyBored, and none of it is
user-visible. BoreKey is the name a person reads: the app on the home screen, and the
keyboard in Settings and on the globe key. The two are separate namespaces and a bundle
identifier is permanent once a store record exists, so they are not kept in step. The brand
is written once, as `PRODUCT_DISPLAY_NAME` in `project.yml`, feeds
`INFOPLIST_KEY_CFBundleDisplayName` for all three targets, and is read back off the bundle
by `Branding` — the same arrangement `KeyBoredVersion` uses for `MARKETING_VERSION`, so that
neither `Info.plist` carries a literal copy.

**Full Access (`RequestsOpenAccess`) is off, and two of the three things it was said to
cost turn out not to be costs at all.** Apple's App Extension Programming Guide says a
keyboard without Full Access cannot share a container with its containing app, cannot use
`UIPasteboard`, and cannot play keyboard clicks via `playInputClick`, and that it can use
`UILexicon`. Two of those were measured on iOS 26.5 rather than taken, because the features
that turned on them came up:

- **The shared container works without it.** The app writes the cursor-gain curve into
  `group.com.tg-techie.app.keybored` and the extension reads it back, in two processes.
  A.46 has the probe and the boundary on it.
- **`UIPasteboard` works without it.** `hasStrings` answers silently; a read of `string`
  raises iOS's own consent alert with Don't Allow Paste as the default button; a
  `UIPasteControl` pastes with no alert and no banner. A.41 and A.48.
- **`playInputClick` has not been tested**, so the click sound is the one item of the four
  still standing on documentation alone.
- **`UILexicon` works without it**, measured 2026-09-07: 31 entries came back in a
  process reading `hasFullAccess` false. A.52. This is the one claim of the four that the
  guide got right, and the tally is worth keeping: two contradictions, one confirmation.

**This paragraph asserted the opposite until 2026-09-07**, and it was the third copy of a
claim `PRIVACY.md` had already corrected on 2026-09-06 — the same drift A.47 was written
about. Recorded rather than quietly fixed, because "a corrected claim is corrected
everywhere" is a rule this file keeps re-earning.

Full Access may still be requested, but **nothing core may sit behind it** and less needs to
than this section used to say. The matcher, the lexicon, the geometry, the bar, the shared
setting and the paste button all run without it.

**With the flag off there is no switch, and that is measured rather than assumed.** A.50:
BoreKey's row in Settings → General → Keyboard → Keyboards carries no disclosure chevron and
pushes nothing, so no **Allow Full Access** control exists for this keyboard anywhere. That
is why the container app carries a sentence saying it is not requested rather than a status
reporting whether it is on — the thing a status would report cannot vary. **Whether to
request it at all is open, and it is the project owner's decision**, and flipping the flag
changes what the keyboard asks of every person who installs it.

### Open

9. **Stock's caps are slightly translucent and these were painted. Both halves are now
   done, and neither needed the structural change this entry expected.** *Half true as of
   2026-09-10: the dark cap is stock's on four backdrops, and the light cap is a chrome
   material that reads about 15 units brighter than stock's; A.90 has the measurements and the
   material chosen for it.* The plate: an
   `UIInputViewController`'s `view` already *is* a `UIInputView` drawing the keyboard
   material, so the fix was to stop painting over it, and the plate is byte-identical to
   stock on every backdrop measured. The caps: a wash can be identified from two states
   without knowing which effect style draws it, and `a = 0.25` over `#AFAFAF` predicts all
   six measured channels. The dark cap is now exact over a black-backed host and one unit
   low over Safari, against three units before. A.11 has the numbers, the residual, and
   the reason light stays opaque white.
10. **Delete repeats but does not accelerate.** Stock waits about four tenths of a second,
    repeats about ten times a second, and after a few seconds starts taking whole words.
    This does the first two. The third has not been timed off a stock keyboard, and
    guessing when it kicks in would be guessing.
11. **The caps-lock window is 0.3s and it was not measured.** It is the conventional
    double-tap interval, not a number read off stock. `KeyboardController.capsLockWindow`.
12. **The globe's long press has never been seen working.** It is wired the way Apple
    documents — an invisible `UIControl` over the cap with
    `handleInputModeList(from:with:)` on it — and nothing has raised the keyboard list on
    a screen yet. Appendix A.8 says why a script cannot press it.
13. **Seven of the ten return-key types have never been put in front of a stock keyboard.**
    `.go` and `.search` draw measured glyphs; `.default` draws a measured `↵`. The other
    seven draw their words, because a symbol name that looks right in the source is not
    evidence. Appendix A.5.

    **The container app's Field kinds screen is the instrument for closing this**, and it
    was built on 2026-09-07: a field per return-key type, and a switch that hands the same
    field back to iOS so stock draws in it. Same field, same size, same place on the screen,
    one trait changed.

    **Three of its rows look redundant and are not, and the reading is now taken.**
    `DocumentTraits.ReturnKey` collapses `.google` and `.yahoo` into `.search`. That was an
    understanding rather than a measurement until 2026-09-07 to 22:37, when the three
    rows were focused in turn on the iPhone 17 Pro simulator, iOS 26.5, 402pt @3x, light
    appearance, with the stock English keyboard drawing in them. **Stock draws all three the
    same: a blue key with the magnifying glass glyph and no word.** The captures are
    `rk-stock-search.png`, `rk-stock-google.png` and `rk-stock-yahoo.png` in the
    alternates-card capture folder, and the 400x200px region of each at (880, 2230), which
    is the return key, is byte-identical across all three. **So the collapse is correct**,
    and `theThreeSearchReturnKeysCollapseIntoOne` in `KeyBoredTests/DocumentTraitsFieldTests.swift`
    asserts what stock actually does rather than what UIKit's names suggest.

    Read only in light appearance, and only for what the key is drawn as. Whether the three
    differ in anything else a field can observe was not measured.

    **The switch is named for what it does and not for what it shows.** With BoreKey selected
    as an input mode on the device, handing the field back to iOS gets BoreKey again, because
    BoreKey is then the system keyboard. Getting stock in front of you takes one more step:
    the globe key, once, to advance the input mode. That is a property of the device's
    keyboard list rather than of the screen, and the three rows above were read after it.

20. **Stock offers a selected misspelling more than one reading, and this keyboard offers
    one.** Measured 2026-09-10 in Messages on a simulator, iOS 26.5, light appearance, stock
    English (US) on screen by its space bar mark: `hrllo` double-tapped gave stock's strip
    `hello | hallo | hullo`, three readings with a rule between each, where `provife`
    selected the same way gave `Provide` alone with a rule 30pt in from each edge (A.86,
    A.89). This keyboard draws one reading for both (section 6.1, A.89). Not known: what
    rule stock has for the count, whether it is readings within some distance of the best or
    something else, and what it draws when there are two. **A decision for the project owner
    before it is work**: whether a selection with several plausible readings offers all of them
    the way stock does, or one reading is deliberate. It was found during A.89's host check and
    raised as a differential the same day. Nothing is built either way until it is decided.

21. **This keyboard's cap corners read differently across a row, and stock's do not.** By
    the corner-area measure of A.90, in every build measured on 2026-09-10, `q`, `w` and
    `e` on a simulator read 100.1, 95.9, 91.7 at 21px and 123.1, 118.8, 114.9 at 24px, a fall
    of about four units per key, while stock's three read 125.8, 126.4, 126.4. The boxes
    are clear of the glyphs and the key pitch is 127px on both keyboards. Not the radius,
    which is set from `q`; something about where this keyboard's caps land on the pixel
    grid across the row, or how their edges are composited, that stock does not share. A
    difference from stock in a property this keyboard has just claimed to match, so it is
    a bug by the standing definition, and the next measurement to take is the sub-pixel
    position of each cap's left edge along the row on both keyboards. Noticed on reading the
    A.90 numbers, after 0.0.44 shipped.

1. **Does the keyboard learn words you type?** Decided for one case and open for the rest.
   **Decided (0.0.53):** the words you correct are remembered and predicted from, off by
   default. A.81's 0.0.53 section is the account, and it is visible and editable
   on the *Words You Kept* screen, which is the condition this question always attached to
   learning. **Open:** whether it should adapt to your typing at large — frequency,
   phrases, anything beyond the words you explicitly correct. That half is still a question
   about what kind of product KeyBored is, and it is unresolved.

### Asked for and not yet built

Each item here is wanted and not yet built. Neither is designed here; they are written down so
that whoever picks one up does not have to ask whether they may.

14. **Clipboard integration, and share-link sanitization with it.** Stripping the tracking
    parameters a shared URL arrives
    with — `utm_*`, `fbclid`, `igshid` and their kin — as part of whatever clipboard
    handling gets built, rather than as a feature of its own.

15. **A real container app, and it now has to carry the build's provenance.** The in-app
    experience also has to contain settings display and input, the build number, and the
    commit number. **This is the same screen as the Full Access and settings item, and they
    are one item, not two.** The commit
    number is the part with a cost attached: the app has to carry its own git SHA, which is
    a build-settings change — a `GIT_COMMIT` written into the Info.plist at build time,
    which xcodegen can do but does not do today, and which has to work from an archive as
    well as from a debug build.

    **Built in 0.0.18, and what is left of it is named here rather than left implied.** The
    app is a settings list carrying version, build and commit; it says whether the keyboard
    is added and gives the path through Settings when it is not; and the try-it surface is
    an editable text view whose input view is the keyboard. Appendices A.35 and A.36.
    **Full Access status was wanted and there is nothing to show**, which A.50 measured
    on 2026-09-07: `RequestsOpenAccess` is `false`, and a keyboard that does not request it
    gets no detail page in Settings and so no switch. The app carries one sentence saying
    so instead of a status that could only ever read the same value. **Settings a person
    can change arrived in 0.0.22** — the five cursor-gain numbers, written by the app and
    read by the extension through the shared container — so item 16's gate has been met
    once rather than never.

16. **The settings surface is a gate on stateful features, not an item behind them.** The
    moment KeyBored has any stateful or customizable behaviour, the containing app must be
    able to display that state and change it — so a persisted setting, a user-adjustable
    threshold, a remembered mode or a toggle carries the settings surface inside its own
    definition of done, and does not ship ahead of it. The same requirement was first filed as
    item 15 above, and this item corrects that filing. Item 15 stays as the description of the
    screen; this is the rule about when it is required.

    What it does and does not block: **The bottom row
    by field kind and long-press alternates are behaviour derived from the field or the
    key** — nothing persisted, nothing for a person to configure — so the gate does not
    apply. **The space bar trackpad has to be checked as it is designed**: if it lands with
    a sensitivity, a delay threshold or an on/off, it is customizable and the gate applies.
    **The autocorrection threshold is the live case** — `autocorrection-policy.md` proposes
    a number for overwriting a real word, and the FUTO design it came from exposes two knobs
    to the user. The moment that number is one a person can move, the app has to show it
    before the change ships.

**The order these are taken in, set 2026-09-06.** The bottom row by field kind
first; then the containing app; then long-press alternates and the space bar trackpad.
The first step of the app is a settings screen with the app version, commit and build info,
plus a proper text edit view. The app is both the next feature and the precondition for
anything stateful after it, which
is why it sits in the middle rather than at the end. **Do the git SHA first**, not last: a
settings screen with a blank commit field is the artifact-shaped version of this item.

17. **The queue as it stands at 2026-09-06, and it has been reordered twice since the
    line above was written.** Every item here is wanted.

    1. **The bottom row by field kind** — built, Appendix A.39.
    2. **The hold cursor** — built, Appendix A.40. Moved ahead of everything else. It is the
       space bar trackpad: hold the space bar and drag to move the caret.
    3. **Clipboard integration.** Nothing else about it is specified yet.
    4. **The `123` plane's font**, measured against stock before it is changed.
    5. **A return key slightly narrower than stock's.** **This is a deliberate
       deviation and it is written here so that a later session does not read it as drift
       and restore `returnWidthFraction` to stock's 300/1290.** **Built on
       2026-09-06**; A.43 has the amount and how the code keeps the two apart.
    6. **Space on the numbers or symbols plane should return to the letters plane.** It is a
       behaviour stock has and this keyboard does not, which
       makes it a bug under AGENTS.md's rule rather than a feature. **Built on 2026-09-06**,
       and stock turned out to do it conditionally rather than always; A.44 has the
       measurement.
    7. **The emoji key** — **built on 2026-09-06**; A.45 has its measurement. Since 0.0.97 it opens
       this keyboard's own panel (A.107), because no public API opens iOS's.
    8. **Long-press alternates**, last.

    **Folded into whichever build next touches the container app, rather than queued**: a copy
    pass on every string a person reads in it. The bar has two halves, and both are
    load-bearing: the text is professional, and it stays personable rather than plebian.

18. **The space bar's name-and-version mark is a diagnostic affordance and is a release
    blocker, not a feature.** It exists so that a person reporting something can say which
    build they were holding. Stock has no name on its space bar and the standing target is
    a keyboard dimensionally and functionally identical to stock, so it cannot stay. **It
    is deliberately not gated on a build configuration today**: TestFlight builds come out
    of the same Release configuration an App Store build would, so a configuration gate
    would remove it from exactly the builds it exists for. The gate lands with the branch
    split this repository already authorizes — `main` for the App Store, its own branch for
    TestFlight — and this entry is here so it is not discovered at submission.

    It is also drawn only when it fits, which is separate and stands on its own. A field
    can halve the space bar — an email field's is 278px against 574 — and a cap does not
    clip, so a right-aligned mark at a fixed inset spilled onto the plate. A truncated
    version number is worse than none.

19. **The cursor-drag section and its try-it field move off the app's front page into a
    detail screen of their own, and the reset button is renamed.** Queued and not started.
    The change is to move the whole cursor drag section and its text box into a detail screen
    of their own. The reset button already exists, under the name "put the shipped curve back".

    **This reverses the placement 0.0.22 shipped, and it is a decision rather than a
    misunderstanding.** The front page was first chosen so the field and the sliders would be on
    one screen, so that a text field could be tried without swapping to and from a detail. Use
    since then has led to moving both. The field goes with the sliders; the front page loses both.

    **The rename is the more interesting half.** "Put the shipped curve back" is our
    vocabulary, not a phrase anybody outside this repository has heard. Reset is the word.
    The general form, which is why it is written down: **consumer-facing text never names a
    thing by the name only this project calls it by**, and what to put there instead is the
    project owner's decision, not an agent's judgement.

    **Undecided and deliberately not guessed:** whether the front page keeps anything in
    place of the section or goes back to what it was before 0.0.22. The question is to be
    asked when the work starts, rather than now.

### Decided, and reversible

Each of these was decided rather than deferred. Any can be overturned; the reasoning is
here so that overturning one is an argument rather than a guess.

2. **The word list is 12dicts `2of12inf`, 75,646 words, and it is not public domain.**
   It derives from AGID, and `agid.txt` does carry a grant of permission — two thirds of
   the way down, under a heading of its own. This entry said the opposite until
   2026-09-06, on a reading that stopped at the copyright line near the top, and it said
   the frequency-ordered `2+2+3frq` list was unusable for that reason. It is not unusable;
   it is available on the same terms as the list now bundled. The acknowledgments AGID and
   its sources require travel in `Shared/Resources/README.md`.
3. **`project.yml` and xcodegen stay.** Two targets and a test bundle share a source root,
   which is where a generated project earns its keep. Cheaper to drop later than to add
   later.
4. **No keystroke leaves the device, ever.** A floor, and it also keeps the App Store
   networked-keyboard guidelines out of the picture.
5. **Correction slack is 0.5 normalized key units per tap.** A starting value.
6. **One edit forgiven per word.**
7. **The bar is empty until the first tap of a word.**
8. **A tie prefers the entry that changes nothing.**

---

## 11. The system keyboard API, and what this keyboard does by hand

Read on 2026-09-05 out of the iOS 26.5 SDK headers on this machine, not out of the archived
Extensibility guide Appendix B cites and not out of anyone's recollection of UIKit:

    $(xcrun --sdk iphoneos --show-sdk-path)/System/Library/Frameworks/UIKit.framework/Headers/
      UIInputViewController.h   UIInputView.h   UITextInputTraits.h   UITextInput.h   UILexicon.h

Headers rather than the documentation website because they carry the exact declarations and
the availability annotations, and because they are the version this project actually links
against. Where a claim below is about behaviour rather than about a declaration, it says so.

The survey exists because everything in sections 4 and 9 was derived by measuring a
screenshot. Measuring is how the geometry got right; it is also why the keyboard drew a
plate colour it could have been handed and inferred a capital the field would have told it.

### 11.1 The inheritance nobody had looked up

`UITextDocumentProxy` inherits `UIKeyInput`, and `UIKeyInput` inherits `UITextInputTraits`:

    @protocol UITextDocumentProxy <UIKeyInput>
    @protocol UIKeyInput <UITextInputTraits>

So the field being typed into can be asked what it wants, through the proxy this keyboard
already holds. **Every member of `UITextInputTraits` is `@optional`**, which Swift imports as
an optional: `proxy.keyboardAppearance` has type `UIKeyboardAppearance?`, not
`UIKeyboardAppearance`. A `nil` is a real outcome and not an error, so each of these needs a
stated fallback rather than a `!`. Verified by type-checking against the iOS 26.0 target.

### 11.2 What the system offers, and what this keyboard was doing instead

| API | This keyboard, before the survey | Decision |
|---|---|---|
| `keyboardAppearance` | drew from `traitCollection.userInterfaceStyle` | **proposed, implemented, and rejected by measurement.** See 11.3. The trait collection keeps the decision. |
| `autocapitalizationType` | inferred `.sentences` by reading text back (§3.4) | the field's declared intent leads; the read-back is how `.sentences` is *implemented*, and `.none`, `.words` and `.allCharacters` are its own answers. |
| `returnKeyType` | the word "return", always | label from the type: Go, Search, Send, Done, Next, Join, Continue. |
| `keyboardType` | QWERTY, always | a field asking for `.numberPad` and getting letters is a correctness bug. At minimum open on the digits plane for the numeric types; a real number pad is out of scope and recorded as such. |
| `isSecureTextEntry` | ignored | **the candidate bar would print a password in 40pt type.** Nothing is stored — PRIVACY.md still holds — but it is on screen. The bar is suppressed for a secure field. |
| `enablesReturnKeyAutomatically` | ignored | return is disabled while the document is empty. |
| `selectedText` (iOS 11) | ignored | a selection means the next insert replaces it, so the word in progress no longer describes the field. |
| `documentIdentifier` (iOS 11) | ignored | changes when the host moves to a *different field*, which is the one thing §3.4's suffix comparison cannot detect at all — it compares text, and two fields can hold the same text. It complements that check rather than replacing it. Recorded, not yet used. |
| `documentInputMode` (iOS 10) | ignored | the field's own language. Recorded, not used: the lexicon is English-only. |
| `setMarkedText:selectedRange:` / `unmarkText` (iOS 13) | ignored | provisional text, underlined, replaced on commit — the mechanism a prediction could use instead of insert-then-delete. Out of scope for now, recorded because §6.3's delete-and-reinsert is the thing it would replace. |
| `hasText` (UIKeyInput) | ignored | cheaper than reading the context back. |
| `adjustTextPositionByCharacterOffset:` | ignored | no cursor keys, so nothing needs it. |
| `UIInputView(frame:inputViewStyle:)` with `.keyboard` | **adopted, by deletion** | "mimics the keyboard background", per the header's own comment — and `UIInputViewController.view` already is one, so the keyboard was painting over the material rather than lacking it. `view.backgroundColor = .clear` is the whole adoption; the sampled colours stay as what the container app draws. A.11. |
| `UIInputView.allowsSelfSizing` (iOS 9) | a height constraint activated in `viewDidAppear` | the supported way to let autolayout size the input view. The workaround in `KeyboardViewController` exists because nobody had read this. |
| `handleInputModeListFromView:withEvent:` (iOS 10) | `advanceToNextInputMode` only | that is a tap; this is the long press that shows the keyboard list. Both, as the stock globe key does. |
| `hasDictationKey` | ignored | whether the host wants a dictation key drawn. |
| `hasFullAccess` (iOS 11) | ignored | this keyboard requires none; asserting it is how PRIVACY.md's claim gets a runtime check rather than a promise. |
| `needsInputModeSwitchKey` | used, correctly | unchanged. |
| `primaryLanguage`, `dismissKeyboard` | ignored | recorded; neither is needed yet. |
| `requestSupplementaryLexiconWithCompletion:` / `UILexicon` | called once per presentation, in `loadTextReplacements` | the user's own text shortcuts. The completion is `@Sendable` on purpose: A.52 has the isolation contradiction and what happens without it. |

### 11.3 The proposal the measurement rejected

`keyboardAppearance` is the field's own statement of which appearance the keyboard should
draw, and reading it instead of the view's trait collection looked like a plain correction:
they are different questions, and a light app can legitimately want a dark keyboard.

It was implemented, and it turned the keyboard white inside a black app.

Measured on a simulator in dark mode, 2026-09-05, in Safari's address bar:

    textDocumentProxy.keyboardAppearance   = Optional(2)   // .light
    traitCollection.userInterfaceStyle     = 2             // .dark

and a screenshot of **the stock keyboard in that same field**, taken minutes later by
switching to it with the globe: dark. So the field says `.light`, and Apple's own keyboard
does not obey it.

The reading, and it is a derivation: `.light` predates dark mode by six years, apps set it
once and never revisited it, and the system stopped treating it as authoritative. The trait
collection therefore keeps the decision, and `overrideUserInterfaceStyle` stays
`.unspecified` — which is where the code started, but now because it was checked rather than
because nobody had asked.

**Not established:** whether a field asking for `.dark` inside a light app is honoured by
stock. That is the case where the trait would carry real information, and no field doing it
has been found to test against. If one is, this is the paragraph to replace.

This section exists because the survey's value is not only the things it changed. A change
that looks obviously right, is cheap to make, and is wrong is exactly what a survey read out
of headers rather than out of behaviour produces — and the only thing that caught it was
putting the two keyboards side by side in the same field.

### 11.4 The 40 points of dead space, and where they came from

`StockMetrics.bottomRowHeight` reserved 47 points for "the row below `return` carrying the
globe key". There is no such row on the stock keyboard: iOS draws its own globe and dictation
strip *below* a custom keyboard's input view, and stock puts its emoji key **inside** row 4,
between `123` and the space bar. When `needsInputModeSwitchKey` is false the reserved row is
simply empty, as a capture from 2026-09-05 shows.

Measured from that photograph against a stock keyboard in the same field, both at 3x:

    row 4 bottom to the keyboard's bottom     BoreKey 142px (47pt)    stock 22px (7.3pt)
    whole plate                               BoreKey 1110px (370pt)  stock 991px (330pt)
    cap height, row pitch, every cap x        identical within 1px
    plate top to row 1 top                    105px vs 106px

So the geometry was right and the total was 40 points too tall, all of it below the last row.
`bottomRowHeight` is replaced by a measured 22/3 points of bottom padding, and the globe key,
when the system asks for one, takes stock's emoji slot in row 4.

**The divergence this recorded is closed as of 0.0.20.** It read: with no globe key needed,
stock still shows an emoji key there and this keyboard shows a wider `123`, and the slot was
left unfilled because an input-mode change was thought to need `needsInputModeSwitchKey`.
That last clause was wrong — `handleInputModeList(from:with:)` works whatever the flag says,
and it is what the globe cap uses. The emoji cap opens this keyboard's own panel (A.107).

### 11.5 Also measured from the same pair of screenshots

    cap corner radius     stock 21px (7pt)      BoreKey 13px (4.3pt)   (re-read as 24px in A.90)
    space bar             stock blank, with a small dictation "A" at its right end
    return key            stock draws the glyph; this keyboard printed the word
    shift glyph           stock's is a heavier outlined arrow
    candidate bar         stock: dimmed text, hairline dividers, Siri and formatting
                          affordances at the ends; ours: three candidates at full glyph weight

The Siri and formatting affordances belong to the system and are not reproduced. The dimming,
the dividers and the slot alignment are what make the bar read as part of the keyboard, and
those are ours to match.

---

## Appendix A — measured stock geometry

Measured 2026-09-05 from a screenshot of the stock iOS keyboard on an iPhone 15 Pro Max, by
thresholding key caps at RGB > 246 and scanning for runs of light pixels. The screenshot is
not in this repository; the numbers below are the part of it that mattered.

**This was a screenshot, not a device measurement**, and it was the only one for a while.
Section A.3 is the pass that checked it against running stock keyboards on three simulator
sizes, and found the horizontal fractions right and one of the vertical numbers wrong. Where
the two disagree, A.3 wins and says why.

The tests assert the built geometry against the pixel figures below, so the relationship can
be re-derived without the image.

Device: iPhone 15 Pro Max, 1290 × 2796 px, @3x, so 430 × 932 pt.

Pixels, as measured:

    keyboard plate top edge          y = 1807 (hairline separator at 1805–1806)
    suggestion strip                 y = 1807 … 1910          height 104   (but see A.3:
                                     the strip is 156, and 52 of it is the band iOS draws
                                     above a custom keyboard's own input view)
    row 1  Q W E R T Y U I O P       y = 1911 … 2045          height 135
    row 2  A S D F G H J K L         y = 2079 … 2213          height 135
    row 3  ⇧ Z X C V B N M ⌫         y = 2247 … 2381          height 135
    row 4  123 space return          y = 2415 … 2549          height 135
    row pitch                        168          vertical gap 33
    key width, letter rows           108          column pitch 126, gap 18
    left margin 20, right margin 19
    row 2 is offset by half a column pitch: first key left edge x = 84
    shift 144 wide, delete 145 wide
    123 = 299 wide, space = 615 wide, return = 300 wide

Derived points (÷3), to be verified before use:

    key 36.0 × 45.0        column pitch 42.0      row pitch 56.0
    horizontal gap 6.0     vertical gap 11.0      side margin ≈ 6.5
    shift / delete 48.0    123 ≈ 99.7   space ≈ 205.0   return ≈ 100.0
    suggestion strip ≈ 34.7

The measurement script was scratch and is not kept. The numbers above are the record, and
the geometry tests check the code against them on every run, which is a stronger guarantee
than a retained script would be.

### A.2 — the number and symbol planes

Measured 2026-09-05 off the stock English keyboard in Safari's URL field on an iPhone 17 Pro
simulator, captured with `xcrun simctl io booted screenshot` at 1206 × 2622 px, @3x, so
402 pt wide. A different device from the measurements above, so the pixel figures are not
directly comparable with them — the proportions are, and they agree.

The characters, which are the part that was wrong:

    numbers  1 2 3 4 5 6 7 8 9 0
             - / : ; ( ) $ & @ "          ← the closing quote
             #+=  . , ? ! '  ⌫
             ABC  space  return

    symbols  [ ] { } # % ^ * + =
             _ \ | ~ < > € £ ¥ •          ← the bullet, U+2022
             123. , ? ! '  ⌫
             ABC  space  return

Both second rows are **ten** keys, and both land on the same grid as the row above them —
neither is inset by half a column pitch the way the letters plane's `asdfghjkl` is. KeyBored
0.0.3 shipped nine glyphs in each, and the missing tenth is what pushed the row into the
letters plane's offset.

Pixels, as measured, identical on both planes:

    row 0   10 caps   x 20-119, 138-238, … 1086-1186     width 100/101, pitch 118.5
    row 1   10 caps   x 20-119, 138-238, … 1086-1186     identical to row 0
    row 2    7 caps   #+= 20-155 (136), five of 148 running x 197-344 … 861-1008,
                      ⌫ 1050-1186 (137)
    row 3    3 caps   ABC 20-297 (278), space 316-889 (574), return 908-1186 (279)

The five punctuation caps are not on the letter grid. They occupy **exactly** the span the
letters plane's `z`…`m` occupy in the same capture — x 197 to 1008, 812 px — divided five
ways instead of seven, which is where the 148 px comes from against a letter's 101. That
span is `7 × keyWidth + 6 × gap`, and stating it that way is what the geometry does, so the
three planes cannot drift apart.

Row 3 carries no emoji key here because a custom keyboard is installed, so iOS draws its own
globe and dictation strip below the keyboard and stock drops the slot. That is the same
observation as section 11.4, arriving from the other side.

Thresholding under-reports a cap by a pixel or so at each edge, because the antialiased
rounded corner falls below the cut. The figures above are the raw scan; the tests assert the
computed geometry, which comes out about 1.5 px wider on each cap and is not a disagreement.

### A.3 — the vertical metrics, checked against three running simulators

Everything above came off one screenshot of one phone. On 2026-09-05 the stock keyboard was
put in a Contacts search field on three simulators and measured the same way, to find out
which of those numbers were properties of the keyboard and which were properties of that
phone.

    device              width    cap height    row pitch    strip    row 0 top
    iPhone 17e          390 pt      129 px       162 px     156 px     1683
    iPhone 17 Pro       402 pt      129 px       162 px     156 px     1773
    iPhone 17 Pro Max   440 pt      135 px       168 px     156 px     1989
    (Appendix A above)  430 pt      135 px       168 px       —          —

Three findings, and the third is the one that cost the afternoon.

**The horizontal fractions are right.** Every one of them lands within about a pixel and a
half at all three widths, which is the width of the antialiased cap edge the threshold does
not count. Side margin 20, column gap 18, shift 144, delete 145, `123` 299, return 300, all
over 1290 — they scale.

**The gap between rows and the strip above them are constants**, 33px and 156px, identical
on all three. So "vertical values are in points, not fractions" holds for those.

**The cap height is not one number.** It is 129px on the two smaller phones and 135px on the
larger one, and the 135 in Appendix A was measured on a 430pt phone and written down as
though it were universal. It is 6px per row too tall on anything narrower, which is 24px of
keyboard, and it is why this keyboard read as slightly oversized in every side-by-side taken
on a simulator. `StockMetrics.rowHeight(forWidth:)` now carries both values.

**The boundary between them is a guess.** Nothing was measured between 402pt and 430pt. The
code puts it at 414, which is the width of the older Plus and Max phones and so the same
class boundary Apple has drawn before. A device in that gap would settle it.

**The strip is 156px, not 104.** The 104 in Appendix A is the part of it a custom keyboard
draws inside its own input view. iOS draws the other 52 above that view, and measuring only
our half is what put the first key row too high.

**Thirteen pixels at the bottom are not available.** Stock's plate runs y 1617–2410 on the
402pt simulator. A custom keyboard's input view has its bottom pinned at 2397 whatever
height it asks for: 765 put its top at 1632, 793 put its top at 1604, and both ended at
2397. iOS keeps those 13px for its own globe and dictation strip; stock's plate simply draws
over them. So this keyboard asks for stock's height less 13, which puts all four key rows
exactly on stock's and gives up the bottom sliver of plate instead. `systemBottomInset` in
`KeyboardViewController` is that number, and it was measured on one device only.

### A.4 — the palette, measured in the same capture as the thing it is compared to

A colour read out of one screenshot and rendered back through another pipeline is not a
measurement of a difference: the two pipelines differ by a few units on their own. The stock
column below was sampled with `pick.swift` out of `xcrun simctl io screenshot` captures of a
stock keyboard, in Safari and in Contacts, on the iPhone 17 Pro simulator. Our own render
reads back byte-exact through the same capture path, so a difference against this column is
a real difference and not the pipeline. The 0.0.3 column is not a measurement at all — it is
the constant that shipped, read out of `git show 48d00d2:Shared/KeyboardView.swift` and
converted to hex, which is why it is exact.

    dark               stock       KeyBored 0.0.3 as shipped
    plate              #1B1B1D     #1F1F1F
    every cap          #404041     #434343
    action return      #007AFF     — no action fill at all
    bar rules          #323234     — 0.0.3 drew no rules at all

    light              stock       KeyBored 0.0.3 as shipped
    plate              #DFE0E6     #D1D6DB
    letter cap         #FFFFFF     #FFFFFF
    command cap        #FFFFFF     #ABB3BD
    action return      #007AFF     — no action fill at all

    light bar rule     #B8B8B8     — 0.0.3 drew no rules at all

The bar rules are 3px wide and 72px tall in both appearances, measured in an empty Contacts
search field: dark draws them at x 399–401, light at x 400–402, and in the light capture the
rule runs y 1659–1730, which is 72 rows exactly. The light grey `#B8B8B8` had been chosen
before it was measured and turned out to be the right value; it is now a reading.

The light capture also settles the cap question directly rather than by inference from the
dark one. In `lt-c2.png` the `Q` cap, the shift cap, the delete cap, the `123` cap and the
space bar all read `#FFFFFF`, and the return key reads `#007AFF`.

**There is one cap colour, and iOS 26 uses it for every key.** Not just in dark, where that
had already been noticed, but in light too — shift, delete, `123` and the space bar are the
same white as a letter. The `letterKeyColor` / `commandKeyColor` pair carried the older iOS
arrangement and has been collapsed into `capColor`, because two names for one colour is an
invitation to re-diverge them.

**The return key is the exception, and it is blue in both appearances.** `#007AFF` exactly,
which is `systemBlue`'s light value; stock does not switch to the dark one.

**Stock's caps are slightly translucent and ours are not.** The same stock cap read `#404041`
over Safari and `#3D3D3D` over the black Contacts list. This is recorded and not fixed: the
values above are the Safari ones, and matching the material properly means drawing on a
`UIInputView` with the `.keyboard` style rather than on a painted plate. Section 10 carries
it as an open question.

**And so is the plate, which makes every stock number in this table a reading rather than a
constant.** A.11 measures the light plate moving from `#E1E3E6` to `#E2E4E8` under one
keyboard in one field when only the content behind it changed. The `#DFE0E6` above is a true
reading of the backdrop it was taken over and is what ships; it is not a value stock holds
still at. Read A.11 before treating any row here as a target to hit exactly.

### A.5 — what stock draws on the return key

iOS 26 draws glyphs where earlier iOS drew words, and two of them were measured directly:

    field                          returnKeyType    stock draws
    Safari address bar             .go              a right arrow, white on #007AFF
    Contacts search field          .search          a magnifier, white on #007AFF
    an ordinary text field         .default         ↵, on the ordinary cap colour

The other seven cases of `UIReturnKeyType` were not put in front of a stock keyboard, so the
keyboard draws their words on the blue cap and `KeyboardView.returnKeySymbol` says plainly
that guessing a symbol name for them is the kind of thing that looks right in the source and
wrong on a phone.

**Stock does dim the action key, and neither of the two earlier notes had the rule.**
The first said it dims on an empty field; the second retracted that, because going back
deliberately read `#007AFF` on an empty Contacts field in both appearances, and Safari's
`.go` key read `#007AFF` with `https://example.com` in the bar and after clearing it. The
retraction attributed the grey to a frame of the presentation animation. Both notes were
fitting a rule to one variable while a second one moved unwatched: the state is a latch on
whether anything has been typed since the keyboard was presented, so an empty field reads
grey on a fresh presentation and blue once you have typed and deleted. The early capture
`c3.png` was correct, and its `#747474` is the exact value A.13 measures. **A.13 has the
four states, the four colours and what the keyboard now does with them.**


### A.6 — the cap itself, ours beside stock in one pipeline

The two earlier findings about the cap — that stock's corner is 22px against our 16 or 17,
and that stock's cap is translucent where ours is opaque — both came from comparing a stock
screenshot against a render measured with a different threshold. Redone properly, with the
same tool, the same cut, the same appearance and the same host app, they do not survive.

Stock is `dk-c3.png`: Contacts, dark, stock keyboard. Ours is `app-dk1.png`: the container
app drawing the same `KeyboardView`, dark, minutes later. Both `xcrun simctl io screenshot`
on the iPhone 17 Pro simulator. The `Q` cap, flooded from a point inside it at a luminance
cut of 45:

    measurement                     stock          KeyBored
    cap box                         101 x 127      101 x 127
    left-edge inset at dy 0..15     13 11 9 8 7 5 5 4 3 3 2 2 1 1 1 0   (identical)
    cap fill                        #404041        #404041
    plate                           #1B1B1D        #1B1B1D

Sixteen rows of corner profile, the same in both. `capCornerRadius` at 7pt is right, and the
"stock 22 vs ours 16" was two thresholds, not two corners. The cap colour is byte-equal in
the same host.

**The translucency is real but it is three units.** The same stock cap reads `#404041` over
the Contacts list and `#3D3D3D` over a Safari page; ours reads `#404041` over both, because
it is a painted opaque cap. That is a 3/255 difference on one channel, against a backdrop
change large enough to be the whole screen. It stays in section 10 as a known divergence
rather than as work: fixing it means drawing on a `UIInputView` with the `.keyboard` style
instead of on a plate we paint, which is a structural change, and the payoff is three units.

### A.7 — the bottom row does not change with the field

The note this appendix inherited said stock's URL keyboard lays out its bottom row as `123`
/ space 545 / `.` 100 / return 190 in a 1206px capture, against our 279 / 575 / 280 — a
period key we do not draw and three widths that are all wrong.

That is not what iOS 26 does. Scanned across the bottom row of two stock captures taken on
2026-09-05, one in Safari's address bar (`.URL`, `.go`) and one in a Contacts search field
(`.default`, `.search`):

    key        Safari .URL     Contacts .default    KeyBored
    123        x 19-297        x 19-297             x 19-297
    space      x 315-889       x 315-889            x 315-889
    return     x 907-1186      x 907-1186           x 907-1186

The same three keys at the same three spans in all three, and no period key in either stock
row. Whatever iOS the original note described, this one lays the bottom row out the same way
whatever the field asked for, and this keyboard already matches it to the pixel. Nothing to
implement; the open question is closed by measurement rather than by code.

**This section is wrong and is kept for what it shows about the method.** The note it
overturned was right and the measurement that overturned it was of the wrong thing. Safari's
address bar is `.webSearch` and not `.URL`, which A.14 established with a probe build the
next day; the period key is there and this appendix had scanned a capture that did not show
it. A.14 re-measured the same field key by key and A.39 measured the other three fields,
and between them the bottom row changes with the field in three of the four kinds. **Two
captures agreeing is not a measurement of the thing you named them after** — the label on
the first column of the table above was the error, not the pixels in it.

### A.8 — three things stock does that this keyboard now does too

Added 2026-09-05, after the geometry and the palette were settled and what was left was
behaviour.

**Caps lock.** A second strike on shift within 0.3s latches it; the latched key draws
`capslock.fill`, a barred arrow, where the one-shot draws `shift.fill`. Section 3.2 has the
transitions and section 3.3 says why `ShiftState` has three cases rather than a flag. The
0.3s is the conventional double-tap interval and was not timed off a stock keyboard;
section 10 carries it as a tunable.

**Delete repeats while it is held.** 0.4s to the first repeat, then one every 0.1s, on a
run-loop timer in the common modes so that a tracking run loop does not stop delivering it.
Stock also accelerates into whole words after a few seconds and this does not; section 10.

**The globe raises the keyboard list on a long press.** `handleInputModeList(from:with:)` is
the only route iOS gives to that list, and it wants a `UIControl` and the event UIKit hands
a control — neither of which a plate that hit-tests its own touches can supply. So the globe
cap carries an invisible `UIControl` on top of it and the extension puts that selector on
it, which also handles the short tap; `advanceToNextInputMode()` is no longer called by
hand. The container app never wires it, and its control stays inert.

**How each was checked, since none of them could be tapped from a script.** A System Events
click reaches the simulator through the accessibility layer: it lands only on elements the
app exposes, and it lands at their centre. Shift, delete, the globe and the space bar drew
images or nothing, exposed nothing, and swallowed every click aimed at them — which reads
exactly like a keyboard whose bottom two rows are dead, and cost most of an evening before
`123` was tried and worked because it draws text. Every cap now carries an
`accessibilityLabel` and the `.keyboardKey` trait, which is what stock does and what
VoiceOver needs, and which was missing entirely for half the keyboard.

So: caps lock's transitions are covered by four controller tests over the real clock path;
its appearance by a render of the latched keyboard written to the simulator's Documents
directory as `keyboard-capslock.png`, looked at rather than asserted; the delete repeat by a
test that holds the key with the repeat shortened forty-fold; and every command cap by a
test that hit-tests each of its four corners rather than its centre. The globe's long press
is the one thing here with no artifact behind it: it is wired the way Apple documents and
has not been seen working.

**All three have since been seen working on a running keyboard.** A.9 says how, and
supersedes the paragraph above about what could not be tapped: the accessibility layer was
never the only route, it was only the route that had been tried.

### A.9 — how to drive the real keyboard, and what that turned up

Written 2026-09-06. The section it most changes is A.8, whose account of what a script can
reach is superseded here rather than edited in place, so the reasoning that produced it
stays legible.

**A synthetic mouse event reaches every key; an accessibility click does not.** A.8's
finding — that a System Events `click at` lands only on exposed elements, and at their
centre — is correct about System Events and wrong as a claim about the simulator. `CGEvent`
posted to `.cghidEventTap` at a screen point is delivered as a real mouse event, and the
Simulator turns it into a touch wherever it is aimed: shift, delete, space, the globe, a
cap's corner, a long press. That is now `tools/tap.swift`, and `tools/keys.sh`
wraps it in the device-point coordinates the screenshots are measured in. **A gap named in
A.8 turned out to be a route that had not been tried, not a route that does not exist.**

**Selecting this keyboard from the globe's long-press list.** The list's rows move: when it
carries the three keyboard-size buttons along the bottom, every row above them sits higher,
and a tap computed from a capture taken without that row lands on the size buttons and does
nothing at all. Screenshot the list, measure the row, then tap. Hours went into the theory
that the extension was failing to present when the tap had simply missed.

**A retraction, and how it happened.** Between 23:45 and 00:10 on 2026-09-05/06 this
keyboard was reported here as failing to present, and stock was measured repeatedly as
though it were ours. Three discriminators were tried and all three were wrong: the
dictation mic and the globe strip below the plate are drawn by iOS for a custom keyboard
too, so their presence says nothing; the quoted left bubble is stock's own format, which is
where ours got it; and the bar's rules land within a pixel of each other. What settled it
was a red 24×24 square drawn in the input view's corner for one build — an artifact that
cannot be confused for stock — and the extension's own `os_log` on each key. **Neither
palette nor layout can tell these two keyboards apart any more, which is the point of the
work and is also why identifying which one is on screen now needs a marker build or a log
line rather than a look.**

The measurements below were taken through that route, both keyboards in the same Contacts
search field, same simulator, same `xcrun simctl io screenshot`, minutes apart.

**Caps lock, seen working.** Two strikes on shift, then `abc`, space, `def`: the field takes
`ABC DEF` and the shift cap draws the barred `capslock.fill`. The lock survives the space,
which is what section 3.2 says it should.

**Delete repeat, seen working.** A 1500ms hold on delete emitted 13 delete events and
emptied a ten-character field. 0.4s to the first repeat and 0.1s after it predicts 12 in
that window; 13 is that, with the run-loop timer's jitter.

**The number plane, ours against stock, light appearance.** Every cap in both of the ten-key
rows ends on exactly stock's pixel — 119, 238, 356, 475, 593, 712, 830, 949, 1067, 1186 of
1206. The leading edges differ by a pixel on some caps and not others, and *which* ones
alternates: on the digits row ours begins at 19, 138, 256, 375, 493, 612, 730 where stock
begins at 20, 138, 257, 375, 494, 612, 731. That is a third of a point — the two layouts
place the same edges at the same fractional coordinates and the rasteriser rounds a few of
them the other way. **Left alone deliberately.** The letters plane's cap is byte-equal to
stock's (A.6), and chasing a third of a point on one plane is the kind of change that
breaks the plane that already matches.

**The light plate is three units off, and this contradicts A.4.** Ours reads `#DFE0E6` and
stock `#E2E4E8` in this pair, where A.4 recorded stock's light plate as `#DFE0E6` — which
is the value ours is now set to. One of the two stock readings is wrong, or stock's plate is
not one colour in every context. **Resolved by A.11: the second half is the answer, and
neither reading is wrong.** Both stock numbers stand as readings of different backdrops.

**Whether stock dims the return key on an empty field is open, and the evidence is
contradictory. Resolved by A.13: it is not the field being empty, it is the field's
`enablesReturnKeyAutomatically` trait plus whether anything has been typed since this
presentation.** A.5 recorded that it does not, retracting an earlier note that said it
does. On 2026-09-06 an empty Contacts search field was captured twice, both on a settled
screen and minutes apart: once with the magnifier on grey and once with it on `#007AFF`.
So the grey is real and is not only a frame of the presentation animation, but it is not a
function of the field being empty either, and nothing here says what it *is* a function of.
**Do not implement `enablesReturnKeyAutomatically` on the strength of this.** What would
settle it is a capture of the same field in both states with the difference in the field
recorded, which is a small experiment nobody has run. It has now been run; A.13 is the
result, and the two captures above are the two sides of the latch rather than a
contradiction.

### A.10 — the quote keys, read off the pasteboard rather than off a screenshot

Measured 2026-09-06 on the iPhone 17 Pro simulator, iOS 26.5, dark appearance, in the
Contacts search field, typing with the **stock** keyboard driven by `tools/keys.sh`.

**The caps carry curly glyphs.** Stock's apostrophe cap is a single slanted wedge and its
double-quote cap a pair of them; this keyboard drew a straight `'` (U+0027) and `"`
(U+0022), which is two vertical bars. Plain in crops of the same cap position from each
keyboard, the second from a build carrying the red identification marker of A.9 so there is no doubt which keyboard it is.

**The character inserted is not the character on the cap.** Stock picks the opening or the
closing form from what is in front of the cursor. Every row below was produced by typing
into an empty field, selecting all, copying, and reading `xcrun simctl pbpaste booted |
xxd` — **the codepoint comes from the pasteboard, not from a glyph in a screenshot**,
because `‘` and `’` are a few pixels apart at 3x and I had already read one of them wrong
by eye that evening. That mistake is A.9's subject and this is the cheap instrument that
avoids it.

| what was already in the field | key struck | bytes | character |
| --- | --- | --- | --- |
| nothing | `'` | `e2 80 98` | U+2018 `‘` |
| `A` and a space | `'` | `41 20 e2 80 98` | U+2018 `‘` |
| `(` | `'` | `28 e2 80 98` | U+2018 `‘` |
| `A` | `'` | `41 e2 80 99` | U+2019 `’` |
| `5` | `'` | `35 e2 80 99` | U+2019 `’` |
| nothing, struck twice | `"` `"` | `e2 80 9c e2 80 9d` | U+201C then U+201D |

The last row is the one that decides the shape of the rule. A paired-quote state machine
would open again after its own `“`; stock closes. So the rule implemented in
`Shared/SmartPunctuation.swift` is positional and has no state: **opening after nothing,
after whitespace, or after an opening bracket; closing after everything else.**

**The apostrophe hands the keyboard back to the letters plane, and nothing else on that
plane does.** Tap the key, screenshot, look at which plane came back: after `'` the letters
are showing; after `"`, after `.`, and after a digit the numbers
plane is still there. A sensible asymmetry rather than an
oversight — an apostrophe is nearly always typed inside a word, so the tap after it is a
letter.

**Not observed, and left as a divergence rather than guessed at.** What stock does in a
field that sets `smartQuotesType = .no`: no field on this simulator asks for it, so there
was nothing to capture. This keyboard inserts the ASCII characters there and keeps the
curly glyph on the cap, on the reasoning that a field asking for a literal quote wants a
literal quote and that giving it a curly one would be this keyboard's own bug rather than a
match with stock. Whether stock also changes the cap is unknown.

**Also not chased:** smart dashes (`--` to an em dash) and smart insert/delete, which are
the other two halves of the same iOS setting. Neither was measured and neither is
implemented. *Dashes, the ellipsis and the system switch were measured and built on
2026-12-17: A.114. Smart insert/delete still is not.*

### A.11 — stock's plate is not a colour, and that is why two captures disagreed

Measured 2026-09-06 between 01:20 and 01:35, light appearance, Contacts search field, one
keyboard swapped for the other in the same field within a minute or two. **Which keyboard
was on screen was confirmed from the globe's long-press list before every reading** — the
highlighted row is the current keyboard — because the bar's quoted literal, which had been
serving as a tell, is stock's own format and identified nothing. A.9 is about that mistake;
this is what checking costs, which is one long press and one screenshot.

    backdrop behind the keyboard        stock            BoreKey
    the Contacts list                   #E1E3E6/#E1E3E7  not sampled
    "No Results", the list filtered out #E2E4E7/#E2E4E8  #DFE0E6

Nothing changed between the two stock rows but the content **underneath** the keyboard: the
same field, the same keyboard, the same appearance, seconds apart, three `z` keystrokes
filtering the list away. The plate moved by three units and BoreKey's did not move at all,
because BoreKey paints a constant and stock does not.

**Stock's plate is a blurred material over the host's content.** It reads uniform across the
width because the blur averages the whole backdrop, which is exactly why it looked like a
flat colour in every single capture and why two honest measurements of it disagreed. A.4's
`#DFE0E6` and A.9's `#E2E4E8` are both correct readings of different backdrops, and the
premise they contradict — that there is one value to measure — is the thing that was wrong.

This is the same mechanism A.4 already recorded for the caps, where one stock cap read
`#404041` over Safari and `#3D3D3D` over the black Contacts list. It is now measured on the
plate as well, deliberately rather than incidentally.

**And the fix was one line, because the material was already there.** Section 10 had this
down as "draw on a `UIInputView` with the `.keyboard` style rather than on a painted
plate", which sounded like a rewrite. `UIInputViewController`'s `view` **is** a
`UIInputView` drawing that material; this keyboard was painting `plateColor` over the top
of it. Removing the paint — `view.backgroundColor = .clear` — is the whole change, and the
result is byte-identical to stock on every backdrop and appearance measured:

    backdrop                              stock            BoreKey, plate painted   BoreKey, paint removed
    light, the Contacts list              #E1E3E6/#E1E3E7  #DFE0E6                  #E1E3E6/#E1E3E7
    light, "No Results"                   #E2E4E7/#E2E4E8  #DFE0E6                  #E2E4E7/#E2E4E8
    dark, "No Results"                    #171717          #1F1F1F                  #171717

Note what the middle column says about the old A.4 target as well: `#DFE0E6` was measured
off a real stock capture, and it still did not match stock in either of the two states
measured here, because there was never a value that would.

`KeyboardView.plateColor` is kept. The container app draws the same `KeyboardView` on an
ordinary view with no material behind it, and there a painted colour is the right thing.

**The caps are the same problem, and they turned out to be solvable by arithmetic rather
than by guessing.** There is no documented system view for a key cap the way `UIInputView`
is one for the background, and picking a `UIVisualEffectView` style by eye would have been a
guess. But a wash does not need a style to be identified — it needs two states. Dark
appearance, three hosts, stock and this keyboard in the same field minutes apart, identity
checked from the globe's list every time:

    host                       plate      stock cap   BoreKey cap, before
    Safari, the start page     #1B1B1D    #404041     #404041
    Contacts, the list         #171717    #3D3D3D     #404041
    Settings, the list         #171717    #3D3D3D     #404041

Solving `cap = a·C + (1 - a)·plate` on the red and green channels of the two distinct states
gives `a = 0.25` and `C = 175`, and that pair then **predicts both blue channels exactly** —
`0.25·175 + 0.75·29 = 65` and `0.25·175 + 0.75·23 = 61`, against the `#404041` and `#3D3D3D`
measured. Two parameters, six numbers, no residual. So stock's dark cap is a quarter of
`#AFAFAF` over whatever is underneath, and `KeyboardView.capMaterial` is now that.

Note what the third column says: the old constant was not wrong, it was *right for one
host*. It was sampled over Safari and it is exact there. Every host with a black backdrop is
where it drifted.

**Light stays opaque white and that is also a measurement.** Stock's light cap reads
`#FFFFFF` over both light plates measured; white is the ceiling, a saturated channel carries
no signal to fit a wash to, and ours is already byte-equal to stock there (A.6). A wash
fitted to no data could only move it off.

**What the built keyboard then rendered, which is not quite what the arithmetic said.**

    state                          stock cap   before      after
    Safari, start page             #404041     #404041     #3F3F40   (one unit low)
    Contacts, the list             #3D3D3D     #404041     #3D3D3D   (exact)
    Contacts, "No Results"         #3D3D3D     #404041     #3C3C3C   (one unit low)

Strictly better — never more than one unit out, against three — and left there. The single unit is smaller than the three-unit gap A.4 measures
between two capture pipelines rendering the same colour, and raising `C` to close it in
Safari pushes Contacts off by the same unit in the other direction, which is a trade and not
a fix. **The cause of the unit is not established.** The likeliest candidate is the cap's
own drop shadow darkening the material directly under it, so the wash is not compositing
over the plate colour sampled from the gap between rows; that was not tested.

**What was not tried:** whether the drift is larger over a backdrop that is not mostly
white or mostly black, and any host other than Contacts for the paint-removed build.

### A.12 — the pressed cap, which a screenshot turned out to be able to show

A.4 recorded one value as unmeasurable: "the dark pressed state: a static screenshot cannot
show a key being held". That was true of a screenshot taken by hand and untrue of one taken
by a script. `tools/tap.swift` posts the mouse-down, waits, and posts the mouse-up
separately, so the hold is an interval you control — post the down, sleep, `xcrun simctl io
screenshot`, then let the up fire.

Measured 2026-09-06 on the **stock** keyboard, in a Contacts search field, delete held for
two seconds and the capture taken at 0.7s. Sampled at four corners of the cap, flat across
all of them.

    appearance   plate      stock pressed   what this keyboard drew
    dark         #171717    #7D7D7D         #6B6B6B  (18 units too dark)
    light        #E2E4E8    #C5C5C9         #D9DEE3  (20 too light, and blue where
                                                      stock is very nearly neutral)

Both are now the measured values.

**The press has to actually take, or the cap does not change.** Three earlier attempts read
nothing: delete held on an empty field, the search return key, and a letter. The first two
produced no highlight at all, and whether that is because nothing happened or because stock
does not highlight those was not separated. The one that worked has text in the field, and
`press6.png` shows it plainly — the field mid-repeat at "He", the delete cap lit, stock's
own suggestions in the bar. **When a press-state capture reads the same as the resting one,
suspect the press before you believe the colour.**

**Stock's own pressed cap does not clear 4.5:1, and the test now says so.**
`everyCapIsLegibleInBothAppearances` held every cap to WCAG AA against the glyph on it, and
`#7D7D7D` under a white glyph is 4.17:1. The old constant passed that bar by being 18 units
darker than stock — which is to say the keyboard was diverging from what it is copying in
order to satisfy a threshold this project chose. The floor is kept and lowered to 3:1 for
the pressed state only, at the level stock actually reaches; the resting cap still has to
clear 4.5. The state lasts as long as a finger is down, and the finger is on the glyph.

**It is not the resting wash.** A.11 identifies the resting dark cap as `a = 0.25` over
`#AFAFAF`. Matching `#7D7D7D` over a `#171717` plate with that same `a` would need
`C = 431`, which is not a colour. Whether the pressed cap is a wash with some other `a`
could not be decided: it needs two backdrops, and in dark appearance every host tried
except Safari's start page reads `#171717`, while Safari's start page turns into its
suggestion list the moment a character is typed — and a character has to be typed for the
delete press to take at all. So the constants above are opaque, and the plate each was read
over is recorded so a wash can be fitted later without re-measuring the first point.

### A.13 — the dimmed return key, which is a latch and not a test of the field

A.9 left this open with two captures of the same empty Contacts search field disagreeing
with each other. Both were right. The state is not "the field is empty" — it is "nothing has
been typed since this keyboard was presented", which an empty field satisfies on a fresh
presentation and stops satisfying the moment you type, and keeps not satisfying after you
delete back to empty.

Measured 2026-09-06 on the **stock** keyboard, Contacts search field, keyboard identity
confirmed from the globe long-press list before each reading:

    what was done                     return key
    presented, field empty            grey
    one character typed               #007AFF
    that character deleted, empty     #007AFF   (stays; the latch does not reset)
    dismissed and presented again     grey

**It is field-gated, not universal.** Safari's URL bar, empty and freshly presented, is
`#007AFF`. So the rule is the field's `enablesReturnKeyAutomatically` trait and not a
property of emptiness, and a keyboard that dimmed on "the document is empty" would be wrong
in Safari — which is exactly what a reading of A.9 without this appendix would have built.

The four colours, each with the plate it was read over, because A.11's lesson is that a cap
colour is meaningless without its backdrop:

    appearance   plate      dimmed fill   dimmed glyph
    dark         #171717    #747474       #818181
    light        #E1E3E6    #C0C2C5       #ADAEB1

`KeyboardView.dimmedActionKeyColor` and `dimmedActionKeyTextColor` are those values,
**opaque**, for A.12's reason: one backdrop per appearance cannot separate a wash from a
solid, and inventing an `a` to fit a single point fits anything. The plates are recorded so
whoever finds a second backdrop can fit one without re-measuring the first.

**The glyph is deliberately illegible, and the test says so out loud.** Stock's dimmed glyph
against stock's dimmed cap is about 1.1:1 — the point of the state is that the key reads as
unavailable. `everyCapIsLegibleInBothAppearances` therefore asserts the opposite bound for
this pair, `< 1.5:1`, rather than exempting it silently. It also asserts the dimmed fill is
*not* `actionKeyColor`, as an inequality: a luminance contrast ratio is the wrong instrument
for telling grey from blue, and `1.16` between them proves nothing either way.

The keyboard reproduces the latch with `KeyboardController.inputSincePresentation`, set
by every insertion that goes through the `insert(_:)` funnel and cleared by `didPresent()`,
which `KeyboardViewController.viewDidAppear` calls. The rewrite in `commitWord` bypasses the
funnel on purpose: replacing what you already typed is not typing something new, and stock
does not un-latch either.

**Not tested: whether stock also dims a plain `↵`** — a return key whose trait is `.default`
rather than an action word — in a field that sets `enablesReturnKeyAutomatically`. No field
doing both was found on this device, so the keyboard dims only action return keys, which is
what was observed rather than what was generalised from it.

### A.14 — the period key an address field gets, and the row it rearranges

Safari's address field is the one host this keyboard has been compared against more than
any other, and its bottom row had never been measured key by key. It is not the same row.

Measured 2026-09-06, iPhone 17 Pro simulator, light, Safari's address field, 1206px wide at
3x. Stock and this keyboard were captured in the same field minutes apart, and which
keyboard was on screen was confirmed from the globe long-press list before each capture
rather than inferred from what the row looked like.

    key       stock            this keyboard
    123       20-297           19-297
    space     316-860  (545)   315-889  (575)
    .         879-978  (100)   absent
    return    997-1186 (190)   907-1186 (280)

Gaps are 18px throughout in both, and the period cap occupies rows 2259-2387, the same band
as the rest of row 3. Stock spends the difference the obvious way: the return key gives up
110px and the space bar 30, and 100 of that becomes a cap with a period on it.

The three widths this keyboard sets — the `123` key, the period cap and the return — land on
stock's to within a pixel. The space bar is the remainder and comes out four reference
pixels wide, 549 against stock's 545 at 402pt. The row now has three gaps where it had two,
and the gap fraction is a shade under the 18px stock draws, so the shortfall lands in the
one key that absorbs it. Closing it would mean moving the column gap, which every other row
is measured against, for 1.2pt on the bottom row.

**It is the letters plane only.** The number and symbol planes of the same field, captured
in the same sitting, have no period key and the full-width return — stock's space bar there
is 316-889, which is this keyboard's to within a pixel. So the period key is not a property
of the field alone; it is the letters plane of that field.

**The field is `.webSearch`, and that was read rather than assumed.** Safari's address bar
looks like the textbook `UIKeyboardType.URL` and is not. A probe build of this keyboard,
installed for the purpose, inserted `keyboardType`'s raw value into the field on
presentation and it came back `10`, which is `.webSearch`, with `returnKeyType` `1`, which
is `.go`. Both agree with what stock draws.

**Whether `.URL` and `.emailAddress` behave the same way is untested, and the keyboard does
nothing for them.** Reaching a field of either kind means an app that has one; the obvious
route, an email field in a Contacts card, needed the edit screen, and taps on that screen
would not land — three attempts on the Edit button did nothing, with the same script that
had just driven Safari and the globe list. `wantsPeriodKey` therefore answers true for
`.webSearch` and false for everything else, which is what was seen rather than what would
be reasonable.

The key is a new `KeyRole.punctuation`, not a `.letter`. The difference is the matcher's:
`letterKeys` is the constellation, and a period on the letters plane is a point no word has.
It ends the word in progress and inserts the character the way a tap on another plane does,
and then the field's capitalization rule gets its say, because a period is one of the things
`.sentences` capitalizes after.

**What else was measured in the same sitting, and matched.** The symbols plane, which was
the reason for going in: rows land at 1774/1936/2097/2259 on stock against 1773/1935/2097/
2259 here, every inter-key gap in rows 1 and 3 is the same to within a pixel, and the cap's
left edge tracks stock's to within one pixel from the top of the cap down. The one residue
is the corner: stock's cap stops narrowing about 20px below its top edge and this one stops
at about 16, on a radius drawn at 21. That is a sub-point difference at 3x measured through
a brightness threshold, and it is recorded rather than acted on.

### A.15 — the flickering suggestion was the keyboard's own key preview

Reported 2026-09-05 as the suggested word flickering or fading in and out, and still there
in the 0.0.3 build on 2026-09-06. It is not the bar being
recomputed and it is not an animation. It is one line in `touchesBegan`.

A top-row key's preview wants to be at a negative `y`, and a custom keyboard's input view is
clipped by its host, so the preview is clamped down into the candidate bar — the fix for the
other problem reported that evening, a preview being cut off. The clamped preview overlaps
one third of the bar, and `hideBarSlot(under:)` hid whichever suggestion it covered, on the
reasoning that a half-covered word looks broken. Restored on release. So every letter struck
in the top row blanked a third of the bar for as long as the finger was down.

The hiding is gone. The preview is opaque and drawn in front, so it covers the part of a
word it sits on and leaves the rest legible, which is what a key floating over a bar looks
like.

Verified on the simulator 2026-09-06, BoreKey confirmed current from the globe list, with
the press held by a script so the capture lands mid-press: with `hel` typed and the bar
reading `"hel" | gel`, a held `y` — whose preview sits squarely over the middle third —
leaves `hell` legible either side of the cap instead of blanking it (`fky.png`). The same
capture settles a second question raised from a phone screenshot: the preview draws the
lowercase glyph when the keyboard is unshifted.

### A.16 — two ways the keyboard replaced text the user had typed

Both reported on 2026-09-06, both reproduced, and both the same shape: the keyboard
rewriting characters that were already right.

**One — taps that land inside a word already in the field.** `WordInProgress` is the taps
since the last boundary, and everything downstream assumes the taps and the word are the
same thing: the bar calls the taps "what you typed", and a commit deletes exactly
`tapCount` characters back from the cursor and puts a correction there. Put the cursor
inside a word the keyboard did not compose and neither holds.

Reproduced in Safari's address field on a simulator, BoreKey confirmed current from the
globe list: type `cat`, space, delete, then `hte`. The field reads `cathte` — which is what
the user typed — and the bar reads `"hte" | he | hate`, which is about a fragment. The next
space took the field to `cathe`: three characters deleted and `he` put in their place
(`wb2.png`, `wb3.png`).

The word now records whether it began where a word begins, decided once, on the first tap,
from the character in front of the cursor at that moment. A word that did not is not one
this keyboard may describe or rewrite: no bar, no correction, no bubble commit. Deleting
back into a word and carrying on typing is the common way to reach this, and it is why the
keyboard cannot simply read the word out of the document instead — the letters are there but
the taps that produced them are not, and the taps are what the matcher scores.

**Two — a correctly typed word replaced by a different one.** The reported corrections
included `editinf` changed to `doting`, and a correctly typed word changed into a whole
different word.

The commit rule in section 6.3 asked one question — is the best candidate within
`literalCost + 0.5 per tap` — and a candidate that close can be a different real word.
Nothing in the cost separates a typo from a correctly typed word, because accurate fingers
put both in the same place. Dropping a trailing `s` is the sharpest case: both spellings are
real words and the taps barely distinguish them.

**A word the user actually typed is now never replaced.** The rule tests the insertion and
not the tap form, so the corrections that exist to turn a word into a different string keep
firing: `dont` is in the lexicon with `don't` as its insertion, so it is not "already a
word" by this test, while `editing` inserts itself and is.

What to suggest and when to overwrite are two decisions, and this changes only the second.
The candidate is still ranked, still shown in the bar, and still applied if it is tapped.
That separation is the one idea taken from a look at FUTO's Android keyboard, which exposes
it to its users as an autocorrect-confidence threshold distinct from its ranking weights;
nothing was copied, and their code is source-available rather than open source.

**What this does not do.** It does not make the ranking better, and a genuinely mistyped
non-word still gets whatever the constellation search offers. It also does not help a word
that is missing from the lexicon, which was reported alongside it and is not
diagnosed: a word absent from the list and a word present but never ranked into the top
three are different defects, and which of the two it was has not been established.

### A.17 — three vertical bands, and a diagnosis that was exactly backwards

The keyboard sits in three stacked distances and for a while the code had one number for
two of them.

    stockPlateToFirstRow      156 / 3    from the stock plate's top edge to the top of row 0
    systemBandAboveInputView  the difference, ~52px / 3 — what iOS draws above our input view
    suggestionBarHeight       104 / 3    the bar this keyboard draws itself

The 156 was measured from a stock screenshot and it is plate-relative: it is a distance
inside iOS's keyboard, starting above where a custom keyboard's own input view begins. Our
suggestion bar's height is view-relative and it is 104/3. Commit `3a9fde1` changed the
constant from 104 to 156 for both uses at once, which pushed the first row 51px lower than
stock's and left a 51px strip at the top of our own view that nothing drew.

**The earlier note in the source read this backwards.** It recorded the 51px as a defect
that `3a9fde1` had *fixed*. `3a9fde1` introduced it. That is recorded here rather than
quietly corrected, because the inverted reading survived a re-reading of the same commit:
re-reading is not a check, and the thing that settled it was `git show`.

Measured on the simulator after the split, stock beside ours in the same field within a
minute: **stock's plate to row 0 is 156px, ours is 154px.** It was 206px before.

**The 51px also had a second symptom, which was reported as a colour.** On 2026-09-06, on
0.0.5, the keyboard was reported as showing a superfluous colour mismatch in the background. Scanning that screenshot — Messages,
dark, numeric plane — down the centre
column: the keyboard panel's top edge is at y=269, a bright edge line at `#414141` fading
to `#1D1E1D` by y=291, and the colour changes to `#191A1C` at y=320. Two greys with a hard
boundary. **269 to 320 is 51 pixels.** The strip is the band, showing as a colour because
nothing of ours was drawn in it. The same scan on 0.0.7 in the same app and appearance:
edge at y=1618 `#3B3B3E`, plate colour `#171717` by y=1621 — three pixels of antialiasing
instead of fifty-one of a second grey.

A real device and a simulator are not comparable pipeline to pipeline, so the two colours
are not compared here. The 51 is, because it is a distance inside one image.

**Still open, and deliberately not folded into this story.** Below row 3 there is a 12px
residual in the other direction: stock measures 166px from the last row to the globe strip
and ours 154. It is opposite in sign to the 51 and it is not explained. A single cause
producing errors of both signs is possible and is not evidence of one, so it stays a
separate open question until something measures it.


### A.18 — the differential against stock, and the 6px only a big phone shows

Run on 2026-09-06 against the reference keyboard, which is installed on the same device as
ours. The method is the point: both keyboards in the same
Contacts search field, dark, switched with the globe key and told apart by the suggestion
bar's divider, which ours draws and stock does not; `rows` then extracts every cap band and
every cap's x extent from each screenshot, and the two are diffed.

**iPhone 17 Pro, 402pt wide.** Identical. Cap bands at y = 1773, 1935, 2097 and 2259 in
both, all 129px tall; caps 100-102px wide on both, matching to a pixel of thresholding;
plate top 1618 against 1617; iOS's globe glyph in the same place. Shift and delete are 2px
narrower in ours, 134/135 against 136/137, and nothing else differs.

**iPhone 17 Pro Max, 440pt wide.** Every one of our four rows sat exactly 6px below
stock's:

    stock   1989   2157   2325   2493
    ours    1995   2163   2331   2499

with identical cap heights of 135, an identical pitch of 168, an identical plate top and
the globe glyph in an identical place. Everything equal but a uniform shift is a height,
not a layout.

The height is `systemBottomInset`, the amount by which the keyboard asks for less than
stock's plate because iOS keeps a strip at the bottom that a custom keyboard is not given.
It was measured at 13px on a 402pt phone, shipped as a constant, and the source carried the
note "**Measured on one device.** Whether the 13 is the same on a phone of another size was
not checked." It is not: on a 440pt phone it is 7.

**The sign is the part worth recording, because the intuitive reading is backwards.** The
input view's bottom is pinned wherever iOS puts it and the rows are laid out from its top,
so asking for *less* height moves every row *down*. Our rows were already 6px low, so the
inset had to shrink. Trying 19px first — asking for 6px less, the reading that felt right —
put them 12px low, and that wrong build is how the direction is known rather than assumed.
At 7px the four bands read 1989, 2157, 2325 and 2493: stock's, exactly.

It looked shorter, as if some padding along the bottom were missing, which is what it
looks like from the front: height not given up is padding the
last row eats.

**What is measured and what is inherited.** The 6px is measured, on a 440pt simulator
against stock in the same field. The boundary at which it starts applying is not: it reuses
`largePhoneWidth`, the same 414 that `rowHeight(forWidth:)` guesses at, and carries the same
caveat — nothing has been measured between 402 and 430, and a 430pt phone is assumed to
behave as the 440 simulator does because both are above the line.

**A third width, the one the reports came from.** Repeated on a 430pt simulator, which matches
that phone:
with the 7px inset the four bands read 1917, 2085, 2253 and 2421 in both keyboards, all
135 tall. So the inset is 13 at 402, 7 at 430 and 7 at 440 — three points, and the step
function fits them. It is still a step function by assumption rather than by measurement,
because nothing has been measured between 402 and 430.

**The one thing the differential found that was not vertical.** Shift and delete were the
only keys on the board whose widths did not match stock: 144 and 145 against stock's 146
and 147, measured at 1290 itself so that no scaling is in the way — stock's shift runs
x 20-165 and its delete 1124-1270. The old numbers were confirmed wrong independently at
402pt, where stock reads 136 and 137 and the corrected fractions predict 136.5 and 137.4
against the old ones' 134.6 and 135.6. After the correction our shift reads 20-165, stock's
exactly.

**A 1px residual on the right edge, recorded and not chased.** Every rightmost key ends one
pixel short of stock's — our delete at 1123-1269 against stock's 1124-1270, our `p` at
1161-1269 against 1162-1270 — while every leftmost key starts on stock's 20 exactly. It is
a third of a point and it is rounding in `width - margin - keyWidth`; it would want pixel
snapping across every frame, which is a larger change than the error justifies.

**Not yet run, and named so it is not mistaken for done:** the light appearance, the numeric
and symbol planes, the pressed states, the key preview's geometry, and any host other than
Contacts. This entry covers the letter plane in dark on two widths.


### A.19 — the input view is a wall, and the key preview is drawn against it

Stock's key preview rises 207px above the top of the cap it belongs to, on a 430pt phone at
3x. The top row of caps starts 104px below the top of a custom keyboard's input view. The
difference is not a layout problem to be solved; it is outside the extension entirely.

**The clip is not UIKit's, so no UIKit property turns it off.** A `CAShapeLayer` given a
frame above the input view's top edge draws, and is sliced flat at that edge. Walking the
whole ancestor chain at runtime — `KeyboardView`, `UIInputView`, three plain `UIView`s,
`UIDropShadowView`, `UITransitionView`, `_UIHostedWindow` — every one of them reports
`clipsToBounds` false and `masksToBounds` false. Nothing in the process is clipping it. The
compositor is, because the input view is a remote surface and its bounds are the surface.

**The same boundary decides which touches exist.** A fully transparent region of the
surface is never offered to the extension at all: `hitTest(_:with:)` is not called, so no
hit-testing inside the extension can recover it. That is the other face of the same fact
and it is why `KeyboardView.touchableFill` exists — see A.18 and the gap dead zone.

**The escape was tried and reverted.** Asking for a taller input view does reserve the
room, and the rows stay where they were, because the input view's bottom is pinned and the
rows lay out from its top. But iOS extends the *visible plate* with it: the keyboard then
stands 34pt taller than stock with an empty band above the suggestion bar. Trading a
preview that is short on one row for a keyboard that is the wrong height on every row is a
worse defect, so it was measured, seen, and undone.

Two consequences the code carries:

- The preview is stock's shape at stock's size wherever it fits, and pushed down into the
  view's bounds where it does not, which is row 0 only. `previewFrame(above:)` does the
  clamp and nothing else does.
- The same wall stands in front of any long-press accent picker. Stock's `ò o ô` popover
  is drawn well above the input view's top edge; whatever this keyboard eventually does
  there cannot be a taller popover, and will have to be a shape that fits.

**The preview's proportions, measured against stock in one field.** A 430pt simulator
(iPhone 15 Pro Max) at 3x, dark appearance, stock and this keyboard holding the same `a` in
the same Contacts search field. Cap 109 wide and 135 tall, cap `a` at x 83-191, row 1 top
2085. All numbers are device pixels.

The rise was right on the first build: stock's bulb top reads 1879 and ours 1878, and the
bulb is 181 wide in both. Four things were wrong, and each was found by measuring rather
than by looking.

**The bulb's shoulders are 36px, not the cap's 21px doubled.** Each row of the bulb's top
32px was scanned for its run of bulb colour and the widths fitted to a rounded rectangle.
Stock fits 34px. This keyboard, *drawing a known 42px*, fits 40px — so the estimator reads
2px light, and stock draws 36. Fitting our own known value is what makes stock's fitted
value usable; without it, 34 would have been written down as stock's radius.

**The letter is 37.5pt, half again the 25pt on the cap.** Measured as a ratio of x-heights,
because a point size is not visible in a screenshot: stock's unpressed `e` cap measures 40px
tall, stock's preview `a` measures 60px, and this keyboard's own `e` measures the same 40px.
The keyboard had been drawing 0.56 of the cap height, 25.2pt — the cap's own size, in a
bulb built to hold a bigger one.

**The letter is not centred in anything the shape has.** A `UILabel` centres its line box,
and a line box is taller than the glyph and not symmetric about it, so no part of the
outline predicts where the glyph lands. Centring in a 201px box measured from the top of
the preview put ours at y 1960-2018 against stock's 1965-2024; 211px puts it on stock's.
The constant is that box and nothing else.

**There is no stem.** This is the one that had been wrong twice. An earlier reading measured
the shape at one row, found 149px, and drew a parallel-sided stem of that width; a second
reading fitted a rounded rectangle with a 48px bottom radius. Both are artefacts of reading
too few rows. Stock's silhouette narrows continuously from the bulb to the cap:

    y      2065 2070 2075 2080 2086 2090 2100 2115
    width   155  145  135  127  119  115  111  109

and the left edge, read column by column between the two rows of caps where nothing
overlaps it, gives (53, 2056) (56, 2060) (58, 2063) (60, 2065) (62, 2067) (65, 2070)
(70, 2075) (72, 2078) (74, 2080) (75, 2082) (77, 2084).

**Two columns were discarded rather than fitted, and that is the useful part.** At x 50 and
left of it the teardrop's bottom sits above the top row's caps, so the run of colour ends at
the cap's bottom edge, 2051, and reads as the teardrop. Including x 50 moved a fitted radius
by 16px. What caught it was a tangency check: the arc fitted to the clean columns came out
centred at (94, 2032) with radius 47.5, and 94 - 47.5 is 46.5, the bulb's own left edge — a
rounded rectangle's corner is tangent to its side, so a fit that lands on the side has found
the shape. The fit including x 50 did not.

**The curve is approximated, and it is drawn as one path.** Two arcs fit the silhouette, one
leaving the bulb and one arriving at the cap, but their fitted radii do not satisfy the
tangency they would need to meet — off by about 5% — so they were not trusted. What is drawn
is a cubic with vertical tangents at both ends, from the bulb's side 50px above the cap's top
edge to the cap's own width 25px below it, control points pulled 25px along each tangent.
Against stock it reads:

    y      1880 1890 1900 1910 2055 2060 2065 2070 2075 2080 2086 2090 2100 2120
    stock   131  163  175  181  171  163  155  145  135  127  119  115  111  109
    here    138  165  178  182  169  163  156  149  142  134  126  122  112  109

Within a pixel from the top of the bulb to y 2065, and out by 3 to 4px a side at its worst
around y 2075-2090, where the parallel stem had been out by 14. The residual is a fit that
could be improved; the shape it replaced could not be, because it was the wrong shape.

**Not verified.** The preview at 402pt, and the preview in light appearance.

### A.20 — the space bar was not a point in any constellation, and could not have been

The requirement was that a tap near the space bar should also count as potentially tapping
space, because the whole canvas is a tap zone and only keys that enter no character belong
outside the constellation matching. Read as: the partition is between keys that enter a character and keys that do not, and only the
second
kind are outside the matching. The space bar enters a character and was outside it.

**Two gaps, and they were asymmetric.** A tap on a letter could never be scored as a space,
because `neighborhood(for:)` drew its candidates from `letterKeys`. And a tap on the space
bar was not scored at all: the same function opened by requiring `hit.letter != nil` and
returned `nil`, so a finger that landed on the space bar had no constellation and the word
was committed on the strength of which cap was struck. A `b` struck slightly low ended the
word and could not be recovered.

**Adding space to the candidate set would have done nothing, and this is why.** The cost
function divided every horizontal distance by one `columnPitch`, the letter grid's
centre-to-centre spacing. The space bar at 430pt is 615px wide against a letter's 109, so
its centre is a long way from a tap near either end of it. A tap 13px inside the space
bar's own left edge — x 350, y 2488 — scored

    to space   |350 - 644| / 127  +  0            =  2.32
    to `x`     |350 - 391| / 127  +  168 / 168    =  1.32

**Space lost inside itself**, and it lost to a key one row up. Every tap on the outer
thirds of the space bar was nearer, by the only measure the matcher has, to a letter.

**The normalizer belongs to the key, not to the grid.** `normalizedManhattan` now divides
by `key.frame.width + columnGap` rather than by a single pitch. For a key of the standard
letter width that sum *is* the old `columnPitch`, so:

- every letter-to-letter score is unchanged, and every tuning constant in section 5 keeps
  the meaning it was fitted with;
- only keys that are not letter-width behave differently, and until the space bar joined
  the pool there were none in it.

The same tap now scores 0.465 to space against 1.32 to `x`, and the boundary between the
two lands where the caps do: a tap on the top edge of the space bar directly under `b`
scores 0.865 to space and 0.918 to `b`, and a tap on `b`'s bottom edge scores 0.396 to `b`
and 1.005 to space.

**The identity is one ULP, and the ULP is a finding rather than slack in the test.** The
bottom letter row is not built from `keyWidth`; it is built from
`(7 * keyWidth + 6 * gap - 6 * gap) / 7`, the same number by algebra and one unit in the
last place away from it in binary. So `z` through `m` move by about four parts in 10^16 and
the other nineteen letters do not move at all. `SpaceInTheConstellationTests` asserts both
the score identity and the width identity at that tolerance, and says why.

**The cap stopped deciding what a tap means.** `KeyboardController.handle(_:at:)` used to
switch on the key's role and treat `.space` as its own action. It now resolves any scored
key on the letters plane through one neighbourhood and acts on what the tap was nearest to:
a tap on the space bar nearer a letter types the letter, and a tap on a letter nearer the
space bar commits the word and inserts a space. The role is still consulted for the two
things it is the authority on — whether the matcher scores this key at all, and what a
command key does.

**A shared test helper had been asserting the wrong thing for as long as it existed.** Both
integration suites typed a space with `controller.handle(spaceKey, at: .zero)`, because the
point was ignored for a space and the origin was convenient. Once the point decides, that
helper strikes the top-left corner of the keyboard. Four tests failed and they were right
to; the helper now strikes the space bar's own centre. This is the second instance of the
pattern section 8.1 records — that one was eleven tests all clearing the auto-shift — and
they differ in a way worth keeping: there the convenience deleted a state the code already
cared about, here it supplied a value the code did not care about *yet*. A shared
convenience is not only a blind spot for today's behaviour; it is a bet that the thing it
holds constant will stay irrelevant.

**Two properties of stock checked while in this code, both already correct.** From US
8,232,973 B2 (Kocienda and others, priority 2008-01-09), which is the specification of the
thing this project reimplements:

- *Selection commits at lift-off, not at touch-down.* `KeyboardView.touchesEnded` resolves
  the target at the lift point and calls `onKey` there; `touchesBegan` draws the press and,
  for a key whose role says so, acts. So sliding a finger before lifting changes the
  character, as it does on stock, and the key preview is live feedback rather than a
  receipt. The one role that acts as the finger lands is the plane key, which has no
  selection to revise — A.26.
- *The space bar accepts the top suggestion and tapping the displayed candidate rejects
  it.* A space runs `commitWord()`, which applies the correction; the left bubble is the
  literal, and tapping it inserts what was actually typed. Getting this inverted is the
  likeliest single way a custom keyboard feels wrong, and it is not inverted here.

**What this does not do, and the fixture that names it.** A tap on a letter can now resolve
*to* a space, but a candidate *word* still cannot contain one: `Lexicon` is a trie over
single entries and no entry has a space in it. So `isnthere` cannot become `is there`.
That example is from a real transcript on a phone, 2026-09-06, not an invented test case.
It is the right fixture for the next stage because `isnthere` is not a word: the literal is
wrong and every single-word candidate is also wrong, so a keyboard that only ever offers
single-word candidates has no way to be right. That is the argument for putting the word
boundary inside the search rather than settling it before, and it is a real example rather
than a constructed one.

**One key deliberately left out.** `.punctuation` — stock's address-field period — enters a
character and by the rule above should be scored. It is not, for now, because its position
is not a point in any word's constellation and no lexicon entry contains a period, so
scoring it would only let a tap near it be read as one. A.14 has the original reasoning.
Recorded as a decision rather than an omission, and open to being overturned.

### A.21 — the faint mark in the corner of stock's space bar

Stock's space bar is blank except for a single small letter in its bottom-right corner.
Measured on a 430pt phone at 3x in dark appearance, in the same Contacts field as
everything else in this appendix, with the space bar at x 337-952 and y 2421-2555:

| | |
|---|---|
| glyph bounding box | x 920-934, y 2510-2537 |
| cap height | 28px, which is 13pt at SF's cap-height ratio |
| inset from the right edge | 18px |
| inset from the bottom edge, to the baseline | 18px |
| strongest pixel | `#787878` on a `#3D3D3D` cap |

The colour is not a grey that had to be sampled and stored: white at alpha 0.30 over
`#3D3D3D` is `#777777`, one value from the measurement, and white is what the caps already
letter with. So the mark is the key text colour at 0.30 and it follows the appearance for
free.

**What this keyboard puts there is not what stock puts there.** Stock's mark is a single
letter — the language initial. This draws `BoreKey 0.0.9`, the name and the version, which
follows the request to put the keyboard name and version on the space key, the way iOS shows
'English (US)'.

**And the feature named is probably a different one.** The string iOS renders as
`English (US)` is the *transient centred* label shown when the input mode changes, not the
persistent corner initial. So this matches the position and the permanence of one feature
while carrying the content of another. The reason is that a permanent label across the
middle of the space bar would be the first thing on this keyboard that does not look like
stock, and stock's space bar is blank in the middle — but that is a judgement against the
plain reading of the request, and it is recorded here as one. The transient label has not
been captured: three attempts lost the keyboard to a mis-aimed tap before the capture, so
nothing about its size, duration or fade is measured.

**The inset is to the baseline, and getting that wrong cost the second instance of section
8.2.** Placing the label's frame with its bottom at the 18px inset drew the text 10px high,
the descender that `BoreKey 0.0.9` spends on its `y` and stock's `A` does not spend at all.
Anchoring the frame's top at `bounds.maxY - inset - font.ascender` puts our `B` at
2511-2538 against stock's `A` at 2510-2537.


### A.22 — a tie is not a reason to overrule the typist

The commit rule asks whether the best candidate's cost sits inside a slack, and the slack is
`literalCost + 0.5 * tapCount`. The comparison used to be `<=`. It is now `<`, and the
change is one character with a measurable effect.

**Why a tie falls to the literal.** A tie means the arithmetic cannot separate what the user
typed from what the matcher proposes. The two outcomes are not equally cheap to undo: a
wrong autocorrection has to be noticed, selected and retyped, while a missed one costs a
backspace. Where the evidence is balanced and the consequences are not, the typing wins.
(The asymmetry is reported in the literature — Alharbi, Stuerzlinger and Putze, ISS 2020,
measured 5.5 seconds to repair a wrong autocorrection across 1,238 events — but that figure
reached this project secondhand through a survey and the paper has not been read. The rule
does not depend on the number.)

**Dead-centre taps are the case that exposed it.** A tap on a key's exact centre has
distance zero, so `literalCost` is exactly 0.0 and the slack is `0.5 * tapCount` and nothing
else. One edit costs 1.5. So `0.5 * n` reaches 1.5 at three taps, and past that a single
edit is *always* affordable no matter how precisely the user typed — and more affordable the
longer the word gets. Worse, 1.5 and multiples of it land on exact multiples of 0.5, so an
edit-carrying candidate arrives exactly on the boundary rather than near it.

Measured on 2026-09-06 at 430pt against the bundled 75,646-word lexicon, with every tap on
its key's centre. Thirty-one deliberate non-words; eleven were rewritten on space:

| typed | rewritten to | best cost | slack | after the change |
|---|---|---|---|---|
| `jonah` | `josh` | 2.5 | 2.5 | stands |
| `isnthere` | `anthers` | 4.0 | 4.0 | stands |
| `qwer` | `weer` | 2.0 | 2.0 | stands |
| `ios` | `bios` | 1.5 | 1.5 | stands |
| `hte` | `hate` | 1.5 | 1.5 | stands |
| `teh` | `eh` | 1.5 | 1.5 | stands |
| `np` | `no` | 0.9999999999999997 | 1.0 | still rewritten |
| `pw` | `ow` | 0.9999999999999997 | 1.0 | still rewritten |
| `sry` | `dry` | 1.0 | 1.5 | still rewritten |
| `iphone` | `phone` | 1.5 | 3.0 | still rewritten |
| `keybored` | `keynoted` | 2.0 | 4.0 | still rewritten |

`xkqjv`, `kocienda`, `asdf`, `zxcv`, `hjkl`, `xyz`, `aapl`, `wifi`, `tg`, `hj`, `gm`, `vx`,
`qk`, `zj`, `mn` stood before and after. `ok`, `brb`, `idk` and `tbh` are in the lexicon and
were never at risk.

**`borekey` survived by 0.5.** Its best candidate is `horsey` at 4.0 against a slack of 3.5.
The product's own name is half a normalized unit from being rewritten by its own keyboard.

**Two of the eleven are ties in arithmetic and not in IEEE.** `np` → `no` and `pw` → `ow`
accumulate 0.9999999999999997 against a slack of 1.0 — three parts in 10^16 below the
boundary, from summing distances each of which is 1.0 by construction. They still correct.
No tolerance is applied: a tolerance on this comparison would be a tuning constant with
nothing measured behind it, and the same one-ULP arithmetic is already recorded in A.20 as a
property of the geometry rather than something to paper over. **The first count of the ties
was seven and it was wrong** — the probe rounded costs to three decimals, which is the error of a
differential that compares two things nobody identified: the instrument decided the finding.

**The positive set was re-run before this landed**, because standing ties down removes wanted
corrections that happen to land on a tie as well as unwanted ones. Sixteen one-key slips —
`hrllo`, `helli`, `thr`, `thrre`, `keyboatd`, `mornibg`, `abiut`, `peopke`, `becahse`,
`woukd`, `thsnks`, `reslly`, `somethibg`, `olease`, `tomorrpw`, `frienf` — all still correct,
and not one of them is near the boundary: they win at a cost around 1.0 against slacks of 2.5
to 4.5. That gap is the argument. A wanted correction is not close to the line; a rewrite
that arrives exactly on it is the matcher reaching. `dont` → `don't` and `helllo` → `hello`
also still fire. The only tie in the positive set was `teh` → `eh`, which nobody wanted.

`teh` → `the` is not reachable at all, and not because of this rule: a transposition is an
insertion plus an omission, and `Tuning.maxEdits` is 1. That is a separate limit, recorded
here so the table above is not misread as evidence about it.

**The slack formula itself is the larger, open item and this does not touch it.** The
comment on `Predictor.commit(for:)` says a user typing precisely should not have corrections
forced on them, and the arithmetic does the reverse: precision drives `literalCost` to its
floor of zero, and the 0.5-per-tap floor still buys an edit from three taps up. The code
contradicts its own stated intent. Changing the formula moves the correction rate in both
directions and needs the negative-fixture work first, so it is recorded as an open decision
rather than acted on. The four non-tie rewrites in the table are its evidence.

**And the anchoring question this came from has a better answer than the one asked.**
Gunawardana, Paek and Meek (IUI 2010) show that unrestricted language-model key-target
resizing can capture a key's entire visual area, making an intended string literally
unenterable. That cannot happen here: there is no probability, frequency or n-gram term
anywhere in the scorer. `LexiconEntry` carries `tapForm`, `insertion` and `source` and no
weight; `Candidate.cost` accumulates only `normalizedManhattan` distances plus the two edit
penalties; and `literal(for:)` is the nearest key by distance with the lexicon never
consulted. **The key targets are anchored everywhere by construction, not just centrally.**
Their result is therefore a constraint on any future frequency term rather than a finding
about today's code. Nor is anything unenterable at the word level: the literal goes into the
field at strike time, only a boundary rewrites it, and the left bubble is exactly the literal
— the user always has a route to the string, it is just not the space bar.


### A.23 — the differential at 402pt, and the wall lying down

The 402pt simulator was recorded as broken — it "stopped presenting any keyboard, stock
included". **It was not broken.** `I/O > Keyboard > Connect Hardware Keyboard` was checked,
which suppresses the software keyboard entirely; a text field takes focus, shows a caret and
a clear button, and no keyboard appears. Unchecking it brought stock back at 1206x2622,
402x874pt. That is the third instrument fault of 2026-09-06, after the stock-against-stock
measurement and a probe that rounded its costs to three decimals.

The host is Safari's URL field rather than Contacts, so this run also covers the
"another host" half of the differential.

**Every plane matches stock within a pixel.** Measured with `rows.swift` on paired captures
in dark appearance, all four row bands identical on all three planes:

| row | stock | ours |
|---|---|---|
| 1 | y 1773-1901, h 129 | y 1773-1901, h 129 |
| 2 | y 1935-2063, h 129 | y 1935-2063, h 129 |
| 3 | y 2097-2225, h 129 | y 2097-2225, h 129 |
| 4 | y 2259-2387, h 129 | y 2259-2387, h 129 |

Cap x-extents differ by at most 1px everywhere, and cap widths by at most 1px. This is the
same measurement that on 2026-09-05 showed a 37px row-1 offset and a 6px pitch difference;
those are gone. The symbol plane's key content matches stock character for character,
including the bottom row's `ABC | space | return` with no period key — the period is already
in row 3 there, and stock does the same.

**One real geometry delta, on the letters plane only.** Stock's bottom row is
`123` 20-297, space 316-860 (545), period 879-978, return 997-1186. Ours is `123` 19-297,
space 315-863 (549), period 881-980, return 998-1186. Our space bar is about 3px too wide
and pushes the period key 2px right. The number and symbol planes' bottom rows agree to 1px,
so it is specific to the row that carries a period key.

**And one defect, which is A.19's wall lying down.** The bulb is `183/109` of a cap wide, so
a bulb centred over `q` at 402pt starts 16px to the left of the keyboard's own margin — and
an extension cannot draw there, so the input view sliced it flat. Pressed on `q`, ours drew
a bulb with a straight vertical left edge; stock's, pressed on the same key, sits fully
inside the keyboard with its left edge on the cap's own left edge and the whole shape leaning
right.

This is exactly the top row's defect turned ninety degrees, and it had the same wrong shape
of fix available: move the whole frame and take the foot off the key. What went in instead
holds the frame inside the span the keys occupy and lets the taper follow the key, because
the taper is drawn to the key rather than to the frame:

- `previewFrame(above:)` clamps `x` into `[margin, width - margin - bulbWidth]`.
- `KeyPreview` carries the key's **rectangle** in its own coordinates, not a width and a
  height. Those two numbers can only locate the key if the preview is centred over it, which
  is the assumption that was false. With the rectangle, an off-centre preview is expressible
  and a foot in the wrong place is not.

Exactly two letters lean: `q` and `p`, by 11.5px each at 402pt. `a` and `z` start half a key
and a key and a half in from the edge, so their bulbs fit centred and are untouched.
`onlyTheOutermostColumnLeans` asserts that list rather than the weaker "centred or resting on
a margin", which a keyboard that shoved every preview onto a margin would also satisfy.

**Not measured, and flagged rather than asserted.** Stock showed no candidate bar in this
field while ours always draws one, which puts Safari's own toolbar 80px higher above our
keyboard than above stock's. Whether that is a difference between the two keyboards or the
simulator's predictive-text setting cannot be told from a screenshot, and was not chased.


### A.24 — what stock does in each kind of field

`keyboardType` was read once, to decide the period key, and then thrown away. The comment on
`wantsPeriodKey` said so plainly: `.webSearch` is the only kind that was measured and
everything else is a guess returning false. Meanwhile the candidate bar is suppressed by one
condition and it does not mention the field's kind at all —
`traits.isSecure || !word.isAnchored`, `KeyboardController.swift:531`. **So this keyboard
draws a candidate bar in every non-secure field, and stock does not.**

Measured on an iPhone 17 Pro simulator at 402pt, dark appearance, 2026-09-06. Each field is
named by the app that provides it, because the kind cannot be read off stock — only off our
own probe build, which is how `.webSearch` was established for Safari's address bar.

| field | candidate bar | bottom row |
|---|---|---|
| Messages, the iMessage field (`.default`) | **yes** — `I \| The \| I'm` | `123 \| space \| return` |
| Safari, the address bar (`.webSearch`) | no | `123 \| space \| . \| →` |
| Contacts, `add url` (`.URL`) | no | `123 \| . \| / \| .com \| return` — **no space bar** |
| Contacts, `add email` (`.emailAddress`) | no | `123 \| space \| @ \| . \| return` |
| Contacts, `add phone` (`.phonePad`) | no | a 3x4 numeric pad, no letters and no globe key |

**The first row settles a question that was flagged as unanswerable from a screenshot.**
A.23 recorded that stock drew no bar in Safari's URL field and said it could not be told from
the simulator's predictive-text setting. Messages shows a bar on the same device in the same
session, so predictive text is on and **stock's silence in the URL field is a decision about
the field, not a setting.** The 80px of host toolbar our unconditional bar displaces is a
defect with a named cause.

**The bottom row is a bigger difference than the bar.** `.URL` has no space bar at all —
`123`, `.`, `/`, `.com`, return — and `.emailAddress` narrows the space bar to make room for
`@` and `.`. So "does this field get a period key" is not the shape of the question; the
shape is "what bottom row does this field get", and the period key is one answer among four.
Nothing here is implemented.

**The information was already in the process and we discarded it.** That is the fixable
part, and it says what the change is: the field's kind belongs in `DocumentTraits`, and both
the bar and the bottom row read it there. A second `keyboardType` read beside the first would
leave the two able to disagree about what field this is, which is the patch AGENTS.md
forbids.

**Also measured, and a gap rather than a defect.** A three-second hold on `g` opens stock's
accent picker — `g ğ ġ` on a raised row, with the held key highlighted in blue. Ours draws
the key preview for as long as the finger is down and never offers an alternate. No
long-press alternates exist in this keyboard at all.

**Not reached.** `.decimalPad` and `.twitter`; no field of either kind was found on the
device, and neither is guessed at here.

**Correction, 2026-09-06, and it is about the instrument rather than the table.** Every
bottom row above begins `123` and none of them has an emoji key, and that is a property of
the simulator these were captured on, not of iOS. Stock's emoji key is drawn when there is
an `emoji@sw=Emoji` entry in the `AppleKeyboards` preference, which every real device has by
default and this simulator did not — with no entry stock draws one wide undivided `123`, and
with one it draws `123 | 😀` in the same span. Reproduced by adding the entry to the 402pt
simulator and rebooting: the four rows became `123 | 😀 | space | return` and so on, with
every other cap in the row landing on exactly the same pixels. **The differential could not
have caught this**, because both sides of it were the same misconfigured simulator, and it
is the reason the emoji key was not built when the rest of A.39 was. The measurements the
table records are unaffected; what it says about the leading key is wrong for every device a
person holds.


### A.25 — pressed states, and the long presses this keyboard does not have

The last item of the differential. Measured on an iPhone 17 Pro simulator at 402pt in
Safari's address field, both appearances, sampling an off-glyph pixel inside each cap while
the finger was down.

**The pressed fill matches.** Stock lightens a held cap rather than darkening it, in both
appearances, and so does this keyboard:

| | resting | held |
|---|---|---|
| stock, dark | `#404041` | `#7F7F80` |
| ours, dark | `#3F3F40` | `#7D7D7D` |
| stock, light | `#FFFFFF` | `#C4C5C8` |
| ours, light | `#FFFFFF` | `#C5C5C9` |

One unit apart at rest and at most three held. The plate in light appearance is `#E2E4E8`
against ours at `#E1E3E7`, also one unit. The 2026-09-05 record had these three to five
units apart; they are not any more. Sampled on shift, delete and the space bar, which are
the keys that show a pressed cap at all — a letter draws its preview instead.

**Three behavioural differences, none of them a fill.**

1. **A long press on the space bar turns stock's keyboard into a trackpad.** Every glyph
   fades out, the return key disappears, and the caps become a blank surface for moving the
   caret. It fires at about half a second. This keyboard has nothing of the kind, and the
   space bar simply stays held.

2. **A long press on a letter opens stock's accent row** — held `g` for three seconds and
   got `g ğ ġ` on a raised strip with the held key filled blue. **There are no long-press
   alternates anywhere in this keyboard.** That is a missing feature rather than a defect,
   and it belongs beside the emoji key rather than beside the preview work: the preview is
   what stock shows *before* the threshold, and this is a different mechanism that replaces
   it after.

3. **Stock's plane key acts on touch-down; every key here acted on lift.** A capture 280ms
   into a press on `123` already read `ABC` — the plane had switched with the finger still
   down. `KeyboardView.touchesBegan` only recorded the target and drew the press; everything
   that acted was in `touchesEnded`. For a letter that is correct and deliberate — A.20
   records commit-at-lift-off as one of the two patent properties this keyboard already had
   — but the plane key is not a letter and nothing about the constellation requires it to
   wait. **This one is fixed; A.26 is the change and the verification.**

**Both long presses were found by measuring the wrong thing first.** A two-second hold on
the space bar produced a keyboard with no glyphs and no return key, which read as a screen
captured mid-animation; the whole plate had changed, so the first reading was that the
instrument had caught a transition. It had caught the trackpad. The fix to the method is in
`press402.sh`: hold for one second and capture at 280ms, because **iOS's own long-press
gestures fire at about half a second and a longer hold measures those instead of the cap.**


### A.26 — the plane key acts as the finger lands

A.25 item 3 measured it and this is the change. Stock's `123` resolves on touch-down: a
capture 280ms into a press on stock already read `ABC`, with the finger still down. Every
key here resolved on lift, so the plane arrived a whole press later than stock's.

**Why this is not an exception to commit-at-lift-off.** A.20 records lift-off commit as a
property this keyboard deliberately has, and the reason for it is that a letter's selection
must stay changeable while the finger is down — the preview shows the current winner and
sliding can still change it. **A plane key has no winner to revise.** There is nothing to
slide to, nothing in the constellation depends on it, and it enters no character. So acting
on touch-down here is not an exception to the rule; it is the rule applied to a key the
rule was never about.

**Where it is said, and why there.** `KeyRole.resolution` in `Shared/KeyboardGeometry.swift`
returns `.touchDown` for `.plane` and `.liftOff` for everything else, in one exhaustive
switch. It is a property of the role rather than a case the touch layer tests, so a key
cannot be made to act at both moments, and a role added later has to name its own moment
rather than inheriting one. Shift, delete, the globe and the return key are named in that
switch and stay on lift: each has its own argument and none of them was measured.

**A touch acts exactly once, and the guard is an absence rather than a flag.**
`KeyboardView.held` now holds only fingers that still owe an action. A finger on a
touch-down target acts as it lands and is never recorded, so `release` hands nothing back
at lift and the lift resolves nothing. That is not a spare check beside the first one — it
is the same fact stored once. It matters here more than anywhere: a plane switch rebuilds
every cap, so the key under a lifting finger is not the key it went down on, and a second
resolution would have typed whatever now occupies that position.

**Verified in the hand, not only in the test.** iPhone 17 Pro simulator at 402pt, light
appearance, Safari's address field, 2026-09-06, held one second and captured at
280ms with `press402.sh`:

| pressed | plane at 280ms, finger still down |
|---|---|
| `123` on letters | numbers — the cap under the finger reads `ABC` |
| `#+=` on numbers | symbols |
| `ABC` on symbols | letters |

After each lift the plane stayed where the press had put it, nothing bounced back, and the
field was unchanged — `z` before and `z` after all three. Then `h`, `w`, `h`, space typed
`zhwh ` on the letters plane, so lift-off commit is untouched.

`onlyThePlaneKeysActOnTouchDown` in `KeyBoredTests/KeyboardViewTests.swift` asserts the
whole touch-down set across the three planes rather than asserting the plane key alone. The
risk this change carried was never that the plane key would fail to move; it was that the
class around it would move with it, and only a test of the set can fail on that.


### A.27 — a word boundary that discarded the correction it was there to apply

A comma typed at the end of a word, followed by a space, often lost an easy correction
to that word. Reproduced on an iPhone 17 Pro at 402pt in two taps, BoreKey 0.0.10 build 1:

| typed | field after |
|---|---|
| `hrllo` then space | `hello ` |
| `hrllo` then `,` then space | `hrllo, ` |

**The comma was the report and the boundary was the defect.** `KeyboardController.handle`
ended a word in two different ways and chose between them by hand at each case.
`commitWord()` applies the correction and then clears the word; `endWord()` was
`word.reset()` and only cleared it. Space and return called the first. **The comma, every
digit and symbol on the numbers plane, the address-field period key and the plane key all
called the second**, so each of them silently deleted a pending correction, and the space
that followed found an empty word and had nothing left to do. Nothing was broken about the
space; the correction had already been thrown away one tap earlier.

**The fix is the naming, not the call sites.** A function called `endWord` reads like the
thing a word boundary wants, which is why it was picked five times. It is now
`discardWord()`, and it means something narrower: *the record is no longer valid*. Three
places mean that and no more — the host reporting a document change this keyboard did not
make, a bubble whose text has already gone in, and the apostrophe. Everywhere else a
boundary calls `commitWord()`, and a call to `discardWord()` at a boundary now reads as
obviously wrong rather than as a synonym.

**The apostrophe is the one character that is not a boundary**, and the code already knew
it: `continuesAWord(_:)` exists to say that `don'` followed by `t` is a continuation rather
than a new word. The boundary rule reads that function rather than keeping a second list,
so there is one place where "which characters end a word" is answered.

**The plane key commits too.** It inserts no character, so it is the one boundary with
nothing behind it, but the next tap cannot belong to this word either way — and the
existing test `switchingToDigitsEndsTheWordAndTypesLiterally`, which asserts the bar clears
on a plane switch, still holds because the word is still gone afterwards.

Verified on the device after the change: `hrllo` then `,` gives `hello,` at 402pt in
Contacts' search field. `everyBoundaryCommitsTheWordItEnds` covers space, return, the
comma, a digit and the plane key in one table, because a test of the comma alone would pass
with the other four still dropping their corrections — which is how this survived a full
suite. `theApostropheIsInsideAWordRatherThanAfterOne` covers the exception.

**One thing measured and not acted on.** Stock does not autocorrect in Contacts' search
field at all — `hrllo` then space stays `Hrllo` there — and this keyboard does, because
`DocumentTraits` carries no autocorrection field and never reads `autocorrectionType`. That
is a separate gap from this one, and it is recorded here rather than fixed.

### A.28 — the drop shadow under every cap, and how to tell one from an edge

The keys should not have a drop shadow.

**There was exactly one shadow declaration and it drew under every cap.** `KeyCap.init` set
`shadowColor` black, `shadowOpacity` 0.3, `shadowOffset` (0, 1) and `shadowRadius` 0.
Nothing else in the project sets a shadow property — not the key preview, not the candidate
bar, not the plate — so the plural in the report is every key's shadow from one line, and
there is no second one to find.

**Stock draws none, and the test that settles it is whether a pixel goes darker than the
plate.** A shadow is drawn *under* the plate colour; antialiasing a rounded corner can only
interpolate between the cap and the plate and never past it. Scanned down a single column
through the bottom edge of the `f` cap on an iPhone 17 Pro at 402pt:

| | cap | between | plate |
|---|---|---|---|
| stock, light | `#FFFFFF` | `#F0F1F4` ×1 | `#E2E3E7` |
| ours, light | `#FFFFFF` | `#D1D2D3`, `#9D9EA1` ×2, `#BDBEC1` | `#E1E3E6` |
| stock, dark | `#3D3D3D` | `#3C3C3C`, `#282828` | `#171717` |
| ours, dark | `#3C3C3C` | `#151515` ×3 | `#171717` |

Stock's intermediate values sit between its cap and its plate in both appearances. Ours sit
below the plate in both — `#9D9EA1` against a `#E1E3E6` plate, `#151515` against a
`#171717` plate. So this is not a case of ours being heavier than stock's; stock has none
and ours had one. Removed.

**Verified after removal, in the same host and appearance:** ours reads `#3D3D3D` to one
blend pixel `#2B2B2B` to plate `#171717`, which is stock's profile. The last full cap pixel
is row 2057 against stock's 2054 — 3 physical pixels, 1pt, inside the tolerance A.23
measured the row bands to. **A mid-scan reading that ours sat 9 pixels lower was the shadow
and not the geometry**, and it is recorded here because it was nearly written down as a
row-geometry delta: a hard shadow at radius 0 extends the cap's apparent bottom edge by
exactly its offset, so measuring a cap's extent while it has one measures the shadow.


### A.29 — the boundary stopped buying edits, and what that did and did not fix

A.22 fixed the tie and left the formula: `best.cost < literalCost + 0.5 * tapCount`. At
dead-centre taps `literalCost` is exactly zero, so the slack is `0.5 * tapCount` and nothing
else, and an edit costs a flat 1.5 — **so from three taps up an edit is always affordable
and gets more affordable the longer the word.** `iphone` → `phone` paid 1.5 against a slack
of 3.0. `borekey` → `horsey` paid 4.0 against 3.5 and survived by half a unit out of four.
The code's own comment says a precise typist should not have corrections forced on them and
the arithmetic did the reverse.

**The defect is dividing a per-event penalty by the word's length.** A distance cost is
per-tap and genuinely accumulates: seven taps can each be a little off. An edit is one
event — the matcher supposing a tap happened that did not, or did not happen that did — and
it does not become more plausible because the word is long. The two were being added into
one scalar and then measured against one per-tap budget.

**Measured over the whole probe set, the edit count separates the two classes exactly.**
Re-run at 430pt against the 75,646-word lexicon on 2026-09-06, printing at full precision:

| | edits | cost |
|---|---|---|
| all sixteen one-key-slip fixtures | 0 | 1.0, except `becahse` → `because` at 1.5 |
| `iphone` → `phone` | 1 | 1.5 |
| `jonah` → `josh` | 1 | 2.5 |
| `borekey` → `horsey` | 1 | 4.0 |
| `hte` → `hate`, `teh` → `eh`, `ios` → `bios` | 1 | 1.5 |
| `tg` → `g`, `gm` → `g`, `vx` → `v`, `qk` → `k`, `zj` → `j`, `mn` → `m` | 1 | 1.5 |
| `asdf` → `add`, `aapl` → `asp`, `wifi` → `wig`, `xyz` → `ditz` | 1 | 2.5–3.5 |

Every genuine correction reaches its word with no edit at all. `becahse` → `because` is the
one fixture at 1.5 and it is still edit-free: `h` to `c` is simply two keys of distance.
Every edit-carrying candidate in the set is junk.

**So the rule is that a correction may re-read a tap but may not invent one or throw one
away.** `Predictor.commit` returns the literal when `best.edits > 0`, before the slack
comparison. What to suggest and when to overwrite stay two decisions: the candidate is still
ranked, still shown in the bar, and a tap on it still applies it.

**What it fixed.** `iphone` now stands. `borekey` is safe by construction rather than by
half a unit — its only candidate carries an edit, so the product's name is no longer half a
normalized unit from being rewritten by its own keyboard. Five of the six exact ties A.22
was protecting (`jonah`, `isnthere`, `ios`, `hte`, `teh`) never reach the tie comparison any
more; they are stopped one line earlier and for a different reason. `qwer` → `weer` is the
one still standing on the tie rule, which is why that rule stays.

**It is a filter and not a veto, and getting that wrong shipped as far as the device.** The
rule was first written as "if the best candidate carries an edit, keep the literal". Every
test passed — at dead-centre taps the best candidate is edit-free for all sixteen fixtures —
and then `hrllo` did not correct in the hand at 402pt in Contacts' search field. Typing the
same word in the same field after the change corrected it, which is the before-and-after
that identifies the cause. Real taps miss each key by a different amount, and that lets an
edit-carrying candidate reach the head of the list while `hello` sits behind it; refusing
the whole word threw away a reading that was there. `commit` now takes the cheapest
candidate with no edits in it and puts *that* through the slack comparison.

**A uniform offset does not reproduce it and a varying one does.** Nudging every tap by the
same fraction of a key leaves `hello` leading at every offset tried, across a 5×5 grid from
−0.35 to +0.35 of a key in both axes. `aCorrectionSurvivesTapsThatMissEachKeyDifferently`
therefore cycles five different offsets by tap index. **The dead-centre convention in every
other fixture in `MatcherTests.swift` is the shared blind spot of section 8.1 all over
again**, in the same file that carries the note about it, and the thing that caught it was
typing on the device rather than any test.

**What it did not fix, and cannot.** `keybored` → `keynoted` (2.0), `sry` → `dry` (1.0),
`np` → `no` and `pw` → `ow` (1.0) are all edit-free substitutions. `sry` → `dry` costs
exactly what `thr` → `the` costs at exactly the same length, and `np` → `no` costs what any
two-letter one-key slip costs. **No function of the candidate's cost, the literal's cost and
the tap count can separate them**, because as far as this scorer can see they are the same
event. Separating them needs something the scorer does not have and deliberately does not
have — see A.22's answer on why there is no frequency term anywhere. They are a limit of the
rule and `theBoundaryNeverBuysAnEdit` (renamed `theDefaultBuysNoEditInAShortWord` in 0.0.86, A.98) asserts them as they behave, so that the day one of
them changes is a day a test fails and someone reads this.

**A constant cap was considered and rejected.** Capping the total distance at one slip's
worth would also fix `keybored`, but the cap has to sit above `becahse` at 1.5 and below
`keybored` at 2.0, and there is no measured quantity in that gap — every value in it is
fitted to this table rather than derived from anything. The named words are examples of the
problem domain, not a suite to be satisfied, and a constant chosen to make them behave is the
fit this note exists to refuse.


### A.30 — the letter in a clipped preview, and the fourth thing wrong with that geometry

On the rows where the popup bubble is shorter, the letter should be top-justified, because the
finger still covered it on the top row.

The top row's bulb cannot rise its full height — there is nothing above the keyboard to rise
into — so `previewFrame` clamps it, and the letter box was measured down from the bulb's
top. When the top dropped, the letter dropped with it and ended up sitting over the cap,
which is where the finger is. Measured at 402pt: 34.7pt of room above the cap on the top row
against 65.9pt on the rows below, and the letter landed 21.0pt below the bulb's top on every
row, which left it **15.3pt above the top row's cap against 44.9pt everywhere else**.

**The rule is one expression and the top row is not a case in it.** The letter keeps its
measured height above the cap; where the bulb is too short to hold it there, it is centred
in the room the bulb actually has. On a bulb with its full rise the second term never binds
and the placement is exactly what it was. Measured after: 11.7pt below the bulb's top and
23.0pt above the cap on the top row, unchanged at 21.0 and 44.9 below.

**This is the fourth defect in this one piece of geometry** — after the bulb being clipped by
the input view's top edge, the foot landing off the key, and the outermost columns being
sliced by the keyboard's own margin. It is the same lesson each time: every geometry decision
an extension makes has to be made inside the input view's box rather than discovered at it.

**And it is section 8.2 again, in the case 8.2 did not cover.** The label's frame was placed
correctly by its own description both before and after; only the glyph moved. So the
arithmetic here is on ink: where the ink lands inside the measured box is computed from the
font's line height, ascender and cap height, and the frame is then placed so the ink arrives
where it is wanted. `theLetterKeepsItsHeightAboveTheCapOnAClippedBulb` renders the preview
and finds the darkest pixels rather than asserting anything about the label.

**Amended 2026-09-06, and it was half-shipped until then.** The clamp centred `font.capHeight`
in the room above the cap and then drew whatever the key says, so it centred a capital and
left a minuscule low by the difference between the cap height and the letter's own ink —
7.5pt at this size. On the top row that put `e` 11px above the cap where `E` sat 14px above
it, which is the finger this appendix exists to get out from under. The ink box now comes
from the glyph the label is about to draw, through `CTFontGetBoundingRectsForGlyphs`, so
`E`, `e`, `d` and `y` are each centred as the shape they are. **The unclipped rows do not
move**: with all its room the layout reduces to `roomAboveCap - rise`, in which the ink box
cancels, and the row-1 letter still lands on stock's ink to the pixel. Measured after, on a
402pt simulator: the top row's `e` sits 22px below the bulb's top and 23px above the cap,
against 33 and 11 before.

**Still open, and it is a design question rather than a defect.** Centring is what "rises as
far as it can and no further" produced, and stock's own top-row letter sits 19.3pt above the
cap because its bulb is not clipped at all. Ours is now 7.7pt. Top-justifying against the
bulb's shoulder would recover some of the rest and is not attempted here, because the
shoulder is a curve and the letter's width decides how close it can get.


### A.31 — a stock capture from a 430pt phone, measured against ours

A capture, not kept in the repository, 1290x1041, which is a 430pt
phone at 3x. Scanned for white runs along a line through each row, so the numbers below are
the cap runs excluding their antialiased edges — about two pixels narrower than the caps.

| | stock capture | ours at 430pt |
|---|---|---|
| row 0 left edge | 7.0 | 6.7 |
| row 0 cap width | 35.7 (+aa ≈ 36.3) | 36.3 |
| row 0 right edge | 423.3 | 423.3 |
| bottom row, first key | 7.3 wide 45.3 (+aa ≈ 46) | 6.7 wide 46.7 |
| bottom row, second key | 60.0 wide 45.7 (+aa ≈ 46.3) | 59.3 wide 47.0 |
| space bar | 113.0 wide 204 (+aa ≈ 205) | 112.3 wide 205.0 |
| return | 324.3 wide 98.7 (+aa ≈ 100) | 323.3 wide 100.0 |

**Nothing in the geometry changes.** Every edge lands within a point of ours once the
antialiasing is accounted for, and the space bar and return key are exact. A.23's finding
holds against a capture from a phone rather than a simulator.

**What it does settle is the emoji key.** Stock's bottom row here is `123`, an emoji key, the
space bar and return, with the globe on the separate strip below. Ours in the same shape is a
double-width `123` spanning both of the first two slots — 99.7pt where stock has 46 and 46.3
either side of a 6pt gap. So **adding the emoji key is splitting that key back into two**,
and the widths that come out of the existing layout already match stock's. That removes the
guesswork from the bottom-row work rather than adding to it.

**Not measured:** the row bands vertically, the suggestion bar, and the two glyphs stock puts
at the ends of it. The capture is cropped to the keyboard with the plate's rounded corner
visible, so the vertical origin is not the screen's and comparing row tops would be comparing
against an unknown offset.


### A.32 — the letter on a cap is two sizes, not one

Two captures with no text, taken on a 430pt phone at 3x: one of stock and one of BoreKey
0.0.12. Both are light and both are **shifted**, which is the state in which the two differ and
the reason this survived every side-by-side before it.

**The sizes were fitted by matching ink in one renderer, not by dividing out a ratio.** A
point size is not visible in a screenshot, and a cap-height ratio applied to one carries a
renderer's rounding into the answer — an offline probe that reproduced this keyboard's own
25pt letters exactly still landed a pixel off stock in the simulator. So stock was captured
in the Contacts search field on a 402pt simulator, light, @3x, this keyboard was captured in
the same field on the same simulator, and the point size was stepped until the ink measured
the same. The cap figures were confirmed against the 430pt capture.

| drawn | stock ink | ours before | ours after |
|---|---|---|---|
| `E` on a cap | 46 px | 53 px at 25 pt | 46 px at 21.75 pt |
| `e` on a cap | 40 px | 40 px at 25 pt | 40 px at 25 pt |
| `E` in a preview | 76 px | 80 px at 37.5 pt | 76 px at 35.75 pt |
| `e` in a preview | 61 px | 59 px at 37.5 pt | 61 px at 38.25 pt |
| `123` on a cap | 82x40 px | 82x40 px at 18 pt | unchanged |

`W`, `A`, `O` and `M` were measured with `E` and match stock exactly at 21.75pt; `w` and `a`
were measured with `e` and match at 25pt.

**One size for both cases is the defect.** 25pt is exactly stock's minuscule and 15% over
its capital, so the unshifted keyboard was right and the shifted one was visibly oversized.
Nothing that measures one shift state can find that, and every side-by-side before this was
taken in one.

**Stock is not one font at one size with the case doing the rest.** SF's cap height is
0.714em and its x-height 0.545em, so a single size would put `E` and `e` in a fixed 1.31
ratio; stock's caps are 46 and 40, a ratio of 1.15, and its previews 76 and 61, a ratio of
1.25. Two independent sizes in each place, and the preview's pair is not the cap's pair
scaled.

**The size is a constant and not a fraction of the cap.** The same 46px and 40px are drawn
on a 402pt phone and a 430pt one, whose caps are 129px and 135px tall.

**Where the size comes from is the architectural half.** It is now derived from the string
being drawn — `StockMetrics.capTextPointSize(for:)` — and assigned through `KeyCap.text`,
which is the only way to set a cap's text. Two call sites write a letter onto a cap: building
the keyboard, and the shift key rewriting all of them at once. When the size was chosen once
at build time the second one silently kept the first one's, so a keyboard built unshifted and
then shifted drew capitals at the minuscule's size. A cap whose letter and whose size
disagree is no longer a state this can express.

**A.30's two recorded positions moved with the size**, because the preview's letter box is
fixed and the ink is centred in it: a minuscule now sits 20.3pt below the bulb's top and
45.6pt above its cap on an unclipped row, against 21.0 and 44.9 at the old single 37.5pt.
The rule A.30 states is unchanged and its test still asserts it; only the two numbers that
follow from the point size moved.

**Not measured:** what stock does with punctuation caps, which this draws at the title's 18pt;
and what it does with a script whose letters have no case, which this draws at the minuscule's
size because `Character.isUppercase` answers false for them.

### A.33 — the letter sits on stock's baseline, and a font change is a layout change

On 0.0.14 the letters sat slightly off the vertical position stock uses. The report did not
say which glyph, so both were measured, in all four states, on the 402pt
simulator in the same Contacts search field, stock and ours:

| | stock ink | ours at 0.0.14 |
|---|---|---|
| capital on a cap, rows 0/1/2 | 1811 / 1973 / 2135 | 1815 / 1977 / 2139 — 4px low |
| minuscule on a cap, rows 0/1/2 | 1818 / 1980 / 2143 | 1825 / 1987 / 2150 — 7px low |
| minuscule in a preview, row 1 | 1798 | 1798 — exact |
| capital in a preview, row 0 | clipped, not comparable | clipped |

**The preview was not the problem.** On an unclipped row its letter lands on stock's ink to
the pixel. Row 0's preview is clipped by the top of the input view and cannot match stock by
construction, which A.19 and A.30 already record.

**Stock puts one baseline in a cap and hangs both cases from it.** The flat-bottomed `x` and
`X` end on the same pixel — 2180 in row 2 — so a capital and a minuscule share a line. The
baseline sits half the minuscule's x-height below the cap's centre, 20px at 3x:

    device   cap height   cap centre   stock's baseline   centre + 20px
    402 pt      129          1837            1857             1857
    402 pt      129          2161            2181             2181
    430 pt      135           223             243              243

Neither a fraction of the cap nor an inset from an edge fits both, and the reason is A.32:
the cap is 129px on one phone and 135px on the other while the letter's point size is the
same on both, so the only invariant is the distance from the centre.

**Two causes, and the second is the one worth carrying forward.** The label filled the cap
and centred its line box, which is section 8.2's rule for the third time — the placement was
a consequence of the font's ascent rather than a statement about ink, and it moved when
A.32 gave the two cases their own sizes. That is now computed: the frame is one line tall,
placed at `baseline - font.ascender`, the same shape the space bar's mark uses.

But fixing that alone left the capital a further 1pt high, and the reason was not
arithmetic. **`KeyCap.text` changes the font, and nothing was asking for a new layout.** The
cap's bounds do not move when the shift key rewrites its letter, so `layoutSubviews` did not
run and the shifted cap kept the frame that had been computed for the unshifted font. The
setter now invalidates the layout, which is the whole fix: a label whose font is derived from
its text has a layout that is derived from its text too.

**Verified on the 402pt simulator against stock in the same field**, all three letter rows in
both states: every row lands within one pixel, and the two states are on the same baseline as
each other, which they were not before.

**The 1px is real and is left.** Ours ends a pixel below stock on every row in both states —
a third of a point, from where the rasterizer puts ink relative to a nominal baseline. It is
recorded rather than tuned away, because 19/3 would make the constant match our renderer
instead of matching the measurement, and the measurement is what the next reader needs.

### A.34 — the taps can say several words

`isnthere` is `is there` with the space struck as an `n`. Reading it that way is a *reading
of the taps* and not an edit bolted onto one — every tap is accounted for, none is invented
— so it costs 1.2 against a five-hundredth of nothing and commits on the boundary like any
other correction.

**A split is built out of two things that look at what happened, and never out of the
transition that does not.**

1. **The tap that becomes the space must have the space bar in its own neighbourhood**, and
   it is charged the distance to it exactly as any other letter would be. The space bar is
   row 3 and a neighbourhood is the 3x3 block around the key that was struck, so only rows 2
   and 3 carry a space candidate at all. Measured: every one of `zxcvbnm` can be read as a
   space, none of `asdfghjkl` can.
2. **Every other tap keeps the letter it landed on.** Each half has to be a word whose tap
   form is exactly what those taps literally say.

**The first rule is what makes `together` → `to get her` impossible rather than unlikely.**
It would have to split at `g` or `h`, which are row 1, and it would need two spaces against
eight taps besides.

**And it is a choice, not a law.** `candidates(for:)` already contains a transition shaped
exactly like a free space inserted anywhere at a fixed price: an omission follows a trie edge
without consuming a tap and without ever reading a neighbourhood. Building the split on that
would have been the shorter route and would have handed back `to get her` silently.
`aTapAwayFromTheSpaceBarCannotSplit` is what fails if someone takes it.

**The second rule came out of a real false split rather than out of caution.** With the
halves free to be any word the search could reach, `jonah` at dead centre committed as
`ho ah`: one tap moved from `j` to `h` at a cost of 1.0, plus the space at 1.2, against a
five-tap slack of 2.5. A split is already one supposition about the typing; a reading that
letters its way to two words as well is supposing twice, which is the same judgement A.29
makes about edits. Requiring the halves to be literal stops the class and not the word.

It also makes the search cheap: a split point is two lexicon lookups rather than two beam
searches, so splits are inside invariant I11 with everything else and
`readingAWordWithItsSplitsStaysFast` measures it.

**The shape of the model, and it stopped being a pair.** `Reading` was `.word(entry)` or
`.split(first, second)`, so two words was the most the type could say and a run of three
words typed without spaces had no reading at all — an absent one, not a rejected one. It is
now a first word and however many follow it, and the search over one cut point is a walk over
prefixes: the readings of the first `i` taps that end exactly on a word boundary, each
extended by charging one tap to the space bar and reading the taps after it as another word.
Every extension pays for its own space at the distance the finger actually was, so a reading
with three words has paid twice and competes on those terms. A ceiling is not what stops
`together` becoming `to get her`; the price is. `candidates(for:)` stays the single-word
search; `readings(for:)` is what the bar and the commit rule ask for.

**A piece of one tap may only be `a` or `i`, and the rule is a set rather than a minimum
length.** The generalisation introduced a class of junk the pair could not express: a stray
letter stranded in the middle, `government` reading as `govern e t` and `convince` as
`con in e`. It exists because the word list carries every letter of the alphabet as an entry
— `awk 'length($1)==1'` on `12dicts-2of12inf-lowercase.txt` prints all twenty-six — so the
rule cannot be derived from the lexicon and is written down in `Tuning.standaloneLetters`
instead. **A different word list would need a different set.**

**The obvious rule was a minimum length of two and it is the wrong one**, measured
2026-09-07 on the 430pt geometry at perfect taps, over fourteen constructed run-ons whose
missed space landed on a row-2 letter and thirty real words that must not come apart. A
minimum of two takes `ibam` → `i am`, `ivknow` → `i know` and `ibwillnbe` → `i will be`,
which are the case the feature exists for, and it still leaves `himself` reading as
`hi self`, whose shortest piece is two. The set keeps all fourteen run-ons and removes
exactly the four stranded-letter readings.

**Known limit, and it predates the walk over prefixes: a one-letter piece that is a real
word.** `into` still reads as `i to` and `about` as `a out`, both edit-free and both cheap.
Neither can be committed — the commit rule never replaces a word the user actually typed and
both are real words — but both can reach the bar's right-hand slot. In the same probe, over
all thirty intact words, the correct word was the top reading at cost 0.00 every time and the
false split sat second or third: `a out` second for `about` at 1.14, `hi self` second for
`himself` at 1.50, `govern e t` third for `government` at 2.82, and `i to` not in the top
three for `into` at all. **That is a statement about those thirty words typed dead centre and
not about anybody's typing.** If it turns out to matter, the measurement to take is which
one-letter pieces actually appear in real typing.

**Not done, and deliberately: the word list itself.** That it carries `b`, `e`, `k` and the
rest as entries is arguably where this comes from, and it is used for more than splits. It is
raised as a proposal rather than changed here.

### A.35 — the try-it screen that could not be typed into

**Reported as a try-it screen with no visible cursor, where the text could not be selected by
tapping or by the space bar.** Three symptoms. Two of them were the container app and the third is the space bar trackpad,
which this keyboard has never had.

**The surface was the container app, not the extension.** Measured in both directions
before anything was changed. With BoreKey 0.0.17 attached to Messages' compose field on a
402pt simulator, a caret is drawn — six frames 0.35s apart, the caret at x=420 in all six
with its colour cycling `#7FC3FF`, `#0088FF`, `#0088FF`, `#40A6FF`, `#0088FF`, `#BFE1FF`,
which is the blink caught mid-fade. Typing on to `)3@@9Hello world` and tapping once at
device point (110, 502) moved the caret from the end of the string to x=389, where it then
blinked in frames 1, 3 and 5 and was absent in 2, 4 and 6. **In the container app, on the
same simulator and the same build, none of that happened**: no caret at any point, and a
tap in the text did nothing at all.

**The cause was three lines and it was a decision that aged.** `TryItViewController` held a
`UITextView` with `isEditable = false`, and its `TextDocument` adapter appended to
`textView.text` and deleted with `removeLast()`. The comment above it said why —
"KeyBored is the only way to put text in it" — and that intent was right. A text view that
is not editable is never first responder, so it draws no caret, has no selection to place
and cannot be tapped into; and a document that appends puts text at the end whatever the
selection says, so even a caret would have been ignored.

**The fix keeps the intent and drops the mechanism.** The text view is editable and becomes
first responder, and `textView.inputView` is the `KeyboardView`. A text view with a custom
input view never shows the system keyboard, so KeyBored is still the only thing that can
type there — and the caret, the selection, the tap and a plate that runs to the bottom of
the screen all come back, because the field is now an ordinary first responder. The
document asks the text view to `insertText` and `deleteBackward`, which `UIKeyInput`
already implements at the insertion point, and reads `textBeforeInput` from the start of
the selection rather than from the whole string.

**Why the user was on that screen at all**, and it is the part worth keeping. The keyboard
had not been switched on in other apps, and the height still looked slightly off. The
extension had never been enabled, and the app gave no onboarding, note or deep link to Settings
for adding the keyboard. The app now
says whether the keyboard is added, from the `AppleKeyboards` preference, and gives the
path through Settings when it is not — and says it could not tell rather than guessing when
that preference is unreadable, because instructions presented as fact to somebody who has
already followed them read as the app being broken.

**Four confounded screenshots preceded the matched pair**, and the sequence is the lesson.
A composite of two halves at different zoom levels, on different planes, from different
moments, in possibly different apps; then a container-app screenshot against a stock Mail
compose. Each was offered in good faith and each would have supported a different diagnosis.
What settled it was reproducing both behaviours on a simulator, in the app and in the
extension separately. SPEC.md section 8.2's companion: an instrument that was not built for
the comparison you are making will still produce a number.

### A.36 — the build carries its own commit

**The app opens as a settings screen showing the version, commit and build info, with a
proper text edit view beside it.**

**A commit cannot be a build setting**, because nothing evaluated from `project.yml` can
run `git`, and it must not be a checked-in constant, because that is a number somebody has
to remember to change — the same failure as a version written in two places. So a build
phase writes it into the product's `Info.plist` under `GitCommit`, after the plist has been
processed and before the product is signed, and `BuildInfo` reads it back off the bundle
the way `Branding` reads the display name.

It writes to `$TARGET_BUILD_DIR/$INFOPLIST_PATH` rather than anywhere in the source tree,
**so that it works from an archive and not only from a debug build** — that path is the
product wherever the product is being assembled. Verified by reading `GitCommit` out of the
built `BoreKey.app`, which answered `711fa6f15b+`.

**A tree with uncommitted changes gets a `+`**, so a hash beside a build that contains
changes in no commit does not claim to describe it. **A build made outside a git checkout
gets `unknown` and still builds**, and `BuildInfo.commit` reports `nil` for it rather than
the word: the settings screen then says "not recorded" in its own words instead of showing
a placeholder in the shape of a hash.

### A.37 — the try-it keyboard sat 212px below where a real one does

**An input view runs to the bottom of the screen and a keyboard extension's does not.**
That is the whole of this, and it is why the container app's try-it surface was never
showing what a new user would get.

iOS draws its own globe and dictation strip *below* an extension's input view, over the
home indicator. The extension neither asks for that band nor draws in it, so it is not part
of `totalHeight` — section 11.4 has the account of the empty row that was reserved for it
and should not have been. In the container app there is no extension, so there is no strip,
and a `KeyboardView` handed to a text view as its `inputView` sits flush with the screen's
bottom edge with every key row that far low.

**Measured on an iPhone 17 Pro simulator at 402pt, key row bands in device pixels:**

    the extension, in Messages:   1773  1935  2097  2259
    try-it, keyboard as inputView: 1985  2147  2309  2471    (212px low)
    try-it, with the strip added:  1772  1934  2096  2258    (1px)

**Independently, and first**, from captures taken on an iPhone 17 and reported separately: the
container app's rows at 1883 / 2045 / 2207 / 2369 against stock in
Mail at 1794 / 1956 / 2118 / 2280 — 89px low, with the container's plate running to the
screen edge where stock's did not. That is the same defect measured from the other side,
on the version of the screen that pinned the keyboard to the safe area as a subview.

**The fix is a band, not an offset.** The input view is `totalHeight` plus
`StockMetrics.systemBottomStripHeight` tall and the keyboard sits at the top of it; the
band below is plate and stays empty, because there is no globe to draw there and no
dictation. Subtracting 212 anywhere would have been a constant that happened to work at one
width.

**Recorded as a defect, alongside the confusion around it:** the placement in the app is wrong,
though the confusion itself came from the keyboard not being switched on in other apps. It
matters more than tidiness because every new user opens the app before they enable anything,
so their first impression of the keyboard's height was formed on this screen rather than on the
keyboard.

### A.38 — the reference is iOS 26.5, and stock moved on a 27.0 beta

**Recorded because every geometry number in this appendix inherits it.** Stock has only ever
been measured here against one simulator runtime, `iOS 26.5 (23F77)`, which is the only iOS
runtime installed on the build machine. Two of the devices measured here are reported by App Store
Connect as iOS 27.0, which does not distinguish a release from a seed.

**Both of those devices are on betas, so there is no public-release measurement anywhere in this
appendix.** One is on the public beta and the other on the dev beta. The public beta build is
`24A5424a`, read off the phone.
An earlier line here said this device was on the public release; that was a misreading of its
channel, and it was wrong.
**Compare seeds, not channels**: a dev seed usually leads a public one, but a device that has
not updated in weeks is behind whatever channel it is on, so "the newer beta moved stock" is
not available as an explanation until the device's build string is known. **It is not known, and
nobody is chasing it.** Reading the build string was called off, and it is not being repeated;
if it is volunteered, it goes in the table. So the row below stays as it is, and **the sign flip
between the two phones is a recorded open question with its conditions attached rather than work
anybody is doing.**

**What is measured, on 26.5, at 402pt, letters plane, light appearance:** stock's four key
row bands are 1773 / 1935 / 2097 / 2259 in Messages compose, Contacts search and Safari's
address field alike. Three hosts, three field kinds, identical to the pixel — so **stock
does not move between hosts on this runtime**, and ours lands on those same bands.

**What is not measured**, and the gap is the point: stock on any 27.0. A matched pair from a
27.0 beta device puts stock 21px below those bands in Mail compose on the 27.0 beta while our keyboard is
still on them, which is either a change in stock between 26.5 and 27.0, a change in the beta
only, or something about that host on that build. **Our keyboard is the only thing in that
comparison that has not moved**, across two devices, two OS versions and four hosts.

**Measure from the bottom edge, not the top.** The bottom edge is the measurement reference,
not the top of the captures. A phone screenshot cropped by hand varies at the top and always
ends at the screen's bottom, so a top-anchored row position carries the crop's origin and a
bottom-anchored one does not. A "one pixel" agreement between two captures was two crop origins,
not two keyboards, and it was recorded here as a finding for about ten minutes.

**The table, bottom-anchored, row tops only, distance upward from the screen's bottom edge:**

| | stock | ours |
|---|---|---|
| 430pt, 26.5 simulator | 879 711 543 375 | 879 711 543 375 |
| 430pt, phone, 27.0 public beta `24A5424a` | 885 717 549 381 | 879 711 543 375 |
| 402pt, 26.5 simulator | 849 687 525 363 | 849 687 525 363 |
| 402pt, phone, 27.0 dev beta, seed unknown | 828 665 504 342 | 849 687 525 363 |

The 26.5 rows were measured here on 2026-09-06 in Messages' compose field, light appearance,
against the build at `4c6d6c6`; the phone rows were measured from captures of two phones taken the same afternoon.

**Ours has one value per width and stock has three.** 879 at 430 on a 26.5 simulator and on
a 27.0 phone; 849 at 402 on a 26.5 simulator and on a 27.0 phone. A view that declares its
own metrics does not move with the OS, and this one does not.

**Stock moved twice and in opposite directions**: up 6px at 430 between 26.5 and 27.0, down
21px at 402 between 26.5 and 27.0. So they are not one defect scaled by width — a
decomposition into "ours is 2pt short everywhere, plus the beta on top" was proposed and
dies on the sign, because at 402 on 26.5 ours is exactly on stock. **The opposite signs are
the thing that wants explaining and nothing here explains them.** One beta against one
release made it look like one defect scaled; two seeds does not, and until the seed is
known it is not even settled which of the two phones is on newer stock.

**Three cells are missing and all three are named rather than glossed.** The first is **any
public release of 27.0, at any width**: both devices are on seeds, so nothing in this table
is a release measurement. The second is **the dev-beta phone's build string**, without which the
two phones cannot be ordered. The third is **26.6.x at 430pt**, which is an iPhone 14 Pro Max on
26.6.1, and it matters because nothing says whether the 6px arrived in 26.6 or in 27.0. If it
arrived in 26.6 that phone is already seeing stock at 885 and matching it would help; if it
arrived in 27.0 matching it would put us 6px wrong for that phone in the other direction. One
capture from that phone separates those.

**The advice this paragraph gave was not to fit a plate height to either phone's numbers**,
because both are beta seeds and matching one moves a keyboard that is correct on the only
non-beta reference this project has. It still holds as advice. **It was overruled on
2026-09-07, by the change in the next paragraph**, and the paragraph is rewritten rather than
deleted so that the constant and the reasoning do not sit next to each other contradicting
one another.

The bottom padding was then made a few pixels taller. Six pixels is what closes the gap the
430pt phone shows, and `StockMetrics.requestedBottomPadding(forWidth:)` is where it lives,
deliberately beside
`bottomPadding` rather than folded into it: 22px is stock's and is a measurement, 6px is a
requested value and not a measurement.

**What it cost, named rather than glossed.** It is applied at `largePhoneWidth` and above and
nowhere else, so 402pt does not move — at that width ours is exactly on stock on 26.5, and an
unconditional pad would have spent that match and widened the gap to the 27.0 dev-beta phone at 402pt from 21px to
27px. At 430pt it does move: ours now reads 6px high against the 26.5 simulator, where before
it read exactly on stock, in exchange for reading exactly on stock as that phone draws it.
There is no value that satisfies both, because those two references disagree by 6px at the
same width.

**It does not close the open question above.** Half of a two-phone disagreement closed is not
the disagreement closed: the dev-beta phone at 402pt is 21px the other way and untouched. The
measurement that would settle which of the three references is stock's current answer is still
the one named three paragraphs up — **one capture at 430pt from a phone on 26.6.x, which is an
iPhone 14 Pro Max on 26.6.1**. It separates "the 6px arrived in 26.6" from "the 6px arrived in
27.0", and no such capture has been requested.

**And the standing caution is still worth reading.** Six instrument faults were found on
2026-09-06 alone, so two seeds disagreeing in opposite directions remains more likely a
seventh than a defect in a view that has measured the same on every device it has been put
on. What changed is not the evidence; the padding was requested anyway, and that was not the
measurement's call.

**Measured before and after, on 26.5, light, real extension in Settings' search field**, our
four row tops in the capture, and the same instrument at both widths:

| | before | after |
|---|---|---|
| 402pt, 1206×2622 capture | 1773 1935 2097 2259 | 1773 1935 2097 2259 |
| 430pt, 1290×2796 capture | 1917 2085 2253 2421 | 1911 2079 2247 2415 |

The before rows reproduce the table above exactly, which is what says the instrument and the
2026-09-06 measurement agree. Bottom-anchored, the 430pt after is 885 717 549 381: the phone's stock,
as A.38's second row records it.

**Nothing between 0.0.12 and 0.0.18 moved a row band**, which was worth checking rather than
assuming — 0.0.14 changed the letter point sizes and 0.0.15 moved the cap baseline. Our rows
at 430 on the current build measure 879, the same number the 0.0.12 capture from the phone gives.

**Stock's pitch, recorded because it is a property of stock and independent of all of the
above:** 168 at 430pt and 162 at 402pt on 26.5, and 162 at 402pt on the 27.0 dev-beta phone. So the
beta moved the plate and not the row spacing, and stock's vertical metrics grow more slowly
than its width — 3.7% more pitch for a 7.0% wider device.

### A.39 — the bottom row is the field's, and one of them has no space bar

**What A.24 measured and nothing implemented.** `keyboardType` reached `DocumentTraits` as
one boolean, `wantsPeriodKey`, set for `.webSearch` and false for everything else because
everything else was a guess. On 2026-09-06 the other three fields were put in front of stock
and measured, and the boolean turned out to be the wrong shape rather than merely
incomplete: **a URL field's bottom row has no space bar at all**, so no arrangement of "the
standard row, and also a period" describes it.

**How it was measured.** iPhone 17 Pro simulator, 402pt, 1206px at 3x, iOS 26.5, stock,
light appearance, `emoji@sw=Emoji` present in `AppleKeyboards` so that the row matches a
real device. Each capture was scanned for runs of `#FFFFFF` across one scanline of the
bottom row, taken at that capture's own band top plus 28px so that the crop origin cannot
enter the numbers. Where a run came up short it was checked against the image: a translucent
plate over a green page tints a white cap enough to fail an exact-white test, and that is a
property of the scan and not of the key. The fields: Messages compose (`.default`), Safari's
address bar (`.webSearch`), and a Contacts card's `add url` and `add email` rows (`.URL` and
`.emailAddress`), the last two being the same fields A.24 used.

| field | leading | middle | trailing |
|---|---|---|---|
| `.default` | `123` 20-149, emoji 168-297 | space 316-889 | return 908-1186 |
| `.webSearch` | the same | space 316-860 | `.` 879-978, return 998-1186 |
| `.URL` | the same | `.` 316-494, `/` 513-692, `.com` 711-889 | return 908-1186 |
| `.emailAddress` | the same | space 316-593, `@` 612-741, `.` 760-889 | return 908-1186 |

**The leading pair never moves and the trailing edge never moves.** `123` and the emoji key
occupy 20-297 in all four, and every row ends at 1186. So the field owns exactly the span
between them, and the four rows are four divisions of one span — which is the shape the code
now has.

**Only the search field narrows the return key.** Its `.` is 100px against the email field's
130 and its return is 189 against the other three's 279. Carried to the 1290px reference
those are 107 and 203, which are the two fractions A.14 already recorded, and 140 and 300,
which are `addressKeyWidthFraction` and `returnWidthFraction`. The email field's `@` and `.`
are the same 140 as `splitPlaneKeyWidthFraction`; they are recorded as a separate constant
because they are a separate measurement of a different key, and if one of them moves in a
later iOS the other is not evidence about it.

**The URL field's three keys are an equal division of the space bar's own span.** 179, 180
and 179 measured, where dividing 316-889 into three with two gaps predicts 179.3. So they
are not a fourth set of fractions; they are three flexible cells sharing what the fixed ones
leave, which is the same arithmetic that has always given the space bar its width.

**Every one of these is the letters plane's, and all three were measured rather than two
inferred from the first.** Tapping `123` in the email field and in the url field each gave
back `ABC`, the emoji key, a full space bar and a full return — the plain row — matching what
A.14 recorded for the search field's number and symbol planes. The url field is the one that
mattered: without the plane keeping its own row there would be no way to type a space in a
URL field at all once the plane was switched.

**What the code is now.** `KeyRole.punctuation(Character)` became `KeyRole.literal(String)`,
because `.com` is not a character and every cap a field adds is the same kind of thing: it
inserts what it says, it ends the word in progress, and the matcher never sees where it was
struck. `DocumentTraits.wantsPeriodKey` became `DocumentTraits.bottomRow`, a `BottomRow` with
one case per measured row. `KeyboardGeometry` builds row 3 from a list of cells, each with a
role and either a measured fraction or a share of the remainder, and the same arithmetic lays
out all four. **A row that draws a key nobody measured a width for is not a state this can
reach**, which is the test AGENTS.md sets rather than tidiness.

**Not measured, and named rather than guessed.** The cap font on the new keys. Stock's `.com`
ink is 118 by 30px where `123` is 82 by 40, and the lone `.` sits on a different baseline in
the url row (ink y 2344-2352) from the one it sits on in the email and search rows
(2331-2338) — so stock is not setting all of these the same way, and this keyboard draws them
all at `keyTitlePointSize` on the one cap baseline. That is a known difference and it belongs
with the queued work on the `123` plane's font rather than here. Also not measured: any of
these rows at 430pt, and any of them in dark appearance.


### A.40 — the space bar is also a trackpad

Holding the space bar and dragging the insertion point is a feature stock has and this keyboard
lacked. Hold the space bar and it stops being a space bar; the finger then drags the insertion point.
Stock has had this since iOS 12 and this keyboard did not have it at all.

All of the following was measured against stock on the iPhone 17 Pro simulator at 402pt, iOS
26.5, in Messages compose, on 2026-09-06.

**The delay is bracketed, not pinned.** Pressing the space bar and screenshotting at a series
of delays: at 0.25s and 0.40s the caps still carry their letters, at 0.55s they are part way
through the fade, at 0.75s it is complete. **The screenshot's own latency is additive and was
not measured**, so the threshold is somewhere at or below 0.55s and above 0.40s minus that
latency. `StockMetrics.cursorHoldDelay` is 0.5 because that is also UIKit's default
`UILongPressGestureRecognizer.minimumPressDuration`, which is what makes it the value to take
rather than 0.45 or 0.55.

**The caps are faded, not recoloured, and one number covers both appearances.** In light a cap
goes `#FFFFFF` to `#F1F3F6` over an `#E2E4E8` plate; in dark it goes `#3D3D3D` to `#2E2E2E`
over `#171717`. Compositing each cap over its own plate at alpha 0.6 predicts `#F1F2F5` and
`#2E2E2E` — within two values of 255 on every channel of both. Two appearances agreeing on one
alpha is what says the effect is the plate showing through rather than a second palette, and
it is why `StockMetrics.cursorTrackingCapAlpha` is an alpha and not a pair of colours. The
caps keep their shapes and lose their contents; the suggestion bar above them stays live and
unfaded.

**Stock's mapping is positional, and the gain figures below are what that looks like when
it is measured as though it were a rate.** Against a field of digits whose advance is 9.67pt:
a 100pt drag over 0.9s moved the caret 138pt through the text (gain 1.38), a 50pt drag over
0.9s moved it 49.5pt (0.99), and a 100pt drag over 1.8s moved it 109pt (1.09). They were read
at the time as a speed-dependent gain worth reproducing. **They are not a curve.** Stock puts
the caret at the text position under the finger — the sentence two paragraphs down already
said so — and three scattered numbers are what a position looks like through the wrong
instrument. It was settled on 2026-09-06 that stock moves the caret like a trackpad moves a pointer, and
that this may not be possible to reproduce. Do not go and measure more of them.

**A pointer is not reachable, and this is the second of the three gaps A.45 lists.** Putting
the caret under the finger means knowing where every character sits on screen. An extension
has only `UITextDocumentProxy.adjustTextPosition(byCharacterOffset:)`, which counts characters
and is told nothing about the field's width, font or line breaks. That is not a thing left
undone; it is information the API does not hand out.

**Vertical is out by decision as well as by that limit, and the decision is the part that
matters here.** Moving the caret a line means inferring where the lines break, from the same
information the API withholds. The decision is not to infer line breaks and to move by
character counts alone. A future session should read that as settled rather than as a clever
thing to attempt.

**So the constants are feel constants, and they are ours.** With no rate to match, the only
questions left are how far a drag travels and how that changes with speed. Both came from hands
on a device on 2026-09-06: the caret moved too little for the distance a drag covered, and there
was no momentum, so a fast flick could not cover distance while a slow placement stayed precise.

The first was answered by making the flat constant smaller, 9 to 4. **The second replaced the
flat constant altogether**, and it is the better answer to both: a gain that varies with the
finger's speed gives distance when it is flicked and precision when it is placed, which is
what the second sentence asks for and what the first was reaching at.

**Speed-dependent gain needs nothing the API withholds**, which is what separates it from the
positional mapping two paragraphs up. Points per second is computable from the touch stream
this view already receives. It was briefly treated as unreachable in the same breath as the
pointer, and it is not; the withdrawal that was right about the pointer was too broad.

`CursorTrackpad` holds it, out of `StockMetrics`, because none of it is a measurement of
stock and keeping it beside numbers that are was the thing making the provenance misleading:

    slowPointsPerCharacter   9    at or below   slowSpeed   100 pt/s
    fastPointsPerCharacter   2    at or above   fastSpeed   900 pt/s
    speedSmoothing           0.3

Straight-line interpolation between the two speeds, flat outside them. **Only the 9 has a
measurement behind it** — the digit advance above — and it is the slow end on purpose, so a
deliberate drag still moves the caret through the text at about the speed the finger crosses
the glass, which is the half of stock's behaviour that is still reachable. The other four are
judgments and mine: at 2 points a flick across the keyboard covers about 200 characters where
the slow value covers about 44, and the smoothing exists because touch events arrive 60 to
120 times a second and a gain computed from one pair of them alone is felt as stuttering.

**What it costs, stated rather than hidden:** the caret does not track the finger except at
the slow end, and the same drag now moves the caret different distances depending on how fast
it was made. That second one is the feature, and it is also the thing that will feel wrong if
the numbers are wrong.

**Where the remainder goes.** The anchor advances by the characters that were emitted rather
than to where the finger is, so a fraction of a character left over on one move is still there
on the next. Rounding to the finger each time discards it, and a slow drag is a long series of
those — the caret would crawl. `draggingOnTheTrackpadMovesTheCaretByWholeCharacters` drags in
thirds of a character for exactly this reason.

**What ends a hold.** Lifting the finger off a live trackpad swallows the space that lift
would otherwise have typed; lifting off a hold that never armed types it. A finger that drifts
more than `StockMetrics.cursorHoldSlop` before the delay elapses goes back to being an ordinary
space-bar press. **That slop is 10pt and is a guess, not a measurement** — it is UIKit's own
default allowable movement for a long press, and stock's has not been measured.

**The five numbers are settable from the container app as of 0.0.22, and that is why.** The
fast end has never been exercised anywhere but on a phone: the figures below stop at about
360 pt/s because that is where the Simulator's event delivery stops, not where the curve
does. So only someone holding the device can reach that region, and
`CursorGain` is the curve as a value, `SharedSettings` carries it across the app group, and
the app's front page has the field and the sliders on one screen, so the values can be changed
without swapping to and from a detail screen. That is the reason there is no detail screen.

**The curve cannot be set into a shape that misbehaves**, which matters more once a slider
can reach it than it did when the numbers were constants. `CursorGain.init` caps the fast
end at the slow one rather than swapping them, keeps `fastSpeed` at least a point per second
above `slowSpeed` so the interpolation cannot divide by zero, and clamps every number to the
range the sliders offer; the stored properties are `let` and `with` is the only way to change
one, so an edit that looks local is still revalidated whole. Five tests in
`KeyBoredTests/CursorGainTests.swift` assert exactly that, including that a partially written
container reads as no setting at all rather than as four numbers plus a default.

**The curve was exercised in the product before 0.0.21 shipped, and the fast end was not
reachable there.** iPhone 17 Pro simulator, iOS 26.5, 2026-09-06, dragging on the space bar
of the real extension in Contacts' search field with synthetic mouse events, counting the
characters the caret crossed:

    posted drag        caret moved    points per character
    63pt over 1.2s     7 characters   9.0
    60pt over 40ms     9 characters   6.7

**The slow figure is the constant, exactly.** `slowPointsPerCharacter` is 9 and a slow drag
measured 9.0, so the arithmetic reaches the caret intact and the anchor is not losing the
leftover fraction.

**The fast figure is the instrument, not the curve.** 6.7 points per character solves to about
360 pt/s, and no amount of posting events faster moved it: the Simulator delivers dragged
mouse events at its own rate rather than at the rate they are posted, so a synthetic flick
cannot ask for the 2pt end. **What this does and does not establish:** the curve engages and
the gain varies with speed, measured over roughly 100 to 360 pt/s. Everything above that,
which is where a real flick lives, is untested and is what a person holding a phone is being
asked to judge.

**Not measured.** Whether stock's caret keeps moving while the finger is held still at an
extreme; whether a second finger does anything; the behaviour at 430pt; and whether the
trackpad appears at all in a field with no space bar in its bottom row, which A.39 says is a
real case.

### A.41 — a keyboard without full access can read the clipboard, with the user's consent

**`PRIVACY.md` said it could not, and that was the strongest claim in the document.** The
sentence was that a custom keyboard with `RequestsOpenAccess` false "cannot reach the
network, cannot share a container with its host app, cannot use `UIPasteboard`, and cannot
see the file system outside its own container", offered as an OS guarantee worth more than
anything the source could promise. The pasteboard clause is false on iOS 26.5.

**Measured, because clipboard integration is next in the queue and it turns entirely on
this.** A probe build of this keyboard, `RequestsOpenAccess` still `false`, read the general
pasteboard in `viewDidAppear` and typed the answer into the field. iPhone 17 Pro simulator,
iOS 26.5, Contacts' new-contact email field, 2026-09-06, with the pasteboard set from the
host by `xcrun simctl pbcopy` to `CLIPTEST42`:

- `UIPasteboard.general.hasStrings` answered `true`, **with no alert of any kind**.
- `UIPasteboard.general.string` raised the system's own consent alert — *"BoreKey" would
  like to paste from "CoreSimulatorBridge" / Do you want to allow this?* with **Don't Allow
  Paste** as the default button — and on Allow returned `CLIPTEST42`. The field ended up
  reading `[PB has=true s=CLIPTEST42]`.

The alert appeared once per extension launch and appeared again on the next launch, so
consent did not persist across launches here. **Not measured:** what `string` returns after
Don't Allow, whether consent persists within a launch across several reads, and any of this
on a device rather than a simulator.

**What it means for the feature.** Paste does not need Full Access, and asking for Full
Access would not remove the alert — the alert is iOS mediating a pasteboard read, not a
capability gate. The shape that follows from the measurement is: `hasStrings` is free, so a
paste affordance can appear only when there is something to paste without asking anybody
anything; the read happens on the tap, and the tap is what the alert is attached to.
`UIPasteControl` is the unexplored alternative: the tap on it *is* the user intent, so there
is no alert. **It is not a fixed system appearance** — its configuration carries
`baseBackgroundColor`, `baseForegroundColor`, `cornerStyle` and a `displayMode` of icon,
label or both — so whether it can be made to sit in a key row is a screenshot rather than an
argument, and that capture is the first thing to take if it is ever chosen. An earlier
version of this paragraph said the system draws it and that this settled the question; that
was wrong, and it was wrong in the direction of closing off an option. It has not been tried.

**Apple's documented reason for the alert**, which matches what was measured: `UIPasteboard`
states that since iOS 14 "the system notifies the user when an app gets general pasteboard
content that originates in a different app without user intent", and that it "determines
user intent based on user interactions, such as tapping a system-provided control or
pressing Command-V". A cap this keyboard draws is not a system-provided control, which is
exactly why the probe alerted. `UIPasteControl`'s own documentation is explicit: "Use this
class to paste without a user prompt."

**A later reading returned nothing and did not ask.** In two extension launches after the
granted one, in the same session on the same device, `hasStrings` was still `true` and
`string` returned `nil` with no alert shown — the field read `[PB has=true s=nil]` twice.
Recorded because a paste key has to survive getting nothing back, and because it is the
opposite of what "the alert appears once per launch" would predict. **Why is not established**
— it could be a denial remembered, a rate limit, or the read happening before the alert
could be presented — and it is not the same claim as the Don't Allow path, which is still
untested.

**The per-app "Paste from Other Apps" setting reaches a keyboard extension, and Allow
silences the alert.** This is the option chosen on 2026-09-06, and it was measured on 2026-09-06 evening rather than
argued from documentation, because
Apple documents the setting nowhere.

Where it is: **Settings ▸ Apps ▸ BoreKey ▸ Paste from Other Apps**, a row on the *container
app's* page offering Ask, Deny and Allow, with **Ask** selected. There is no separate row for
the extension; the extension is covered by the app's.

With it set to **Allow**, a throwaway probe in the extension's `viewDidAppear` — the same
shape as the one above, reverted immediately after and never committed — read
`UIPasteboard.general` and inserted what it got:

    when                                        alert     result
    first read after setting Allow              none      got=CLIPBOARDPROBE1
    after terminating and relaunching the host  none      got=CLIPBOARDPROBE1
    after a full simulator reboot               none      got=CLIPBOARDPROBE2

So **Allow survives a host relaunch and a device reboot**, and the read returns the real
contents with no modal prompt.

**It is not silent, though, and that is the part a design has to account for.** Every
allowed read raised a transient banner across the top of the screen reading *"BoreKey pasted
from CoreSimulatorBridge"*. That is the `UIPasteboard` documentation's "the system notifies
the user", and it is a notification rather than a prompt: nothing to dismiss, nothing to
answer, but the user sees the app's name every time it reads. It was captured on the first
read and again on the read after the reboot; it was already gone from a screenshot taken 3.5
seconds after the relaunch read, so it is transient rather than absent there.

**The gap this does not close, named rather than glossed.** Whether the row appears for a
keyboard that has *never* read the pasteboard was not established: this simulator had already
run the earlier probe, so the row's presence here is not evidence either way. Answering it
needs a device that has never seen a read.

**What it means for the feature.** Allow is a route and it is not a foundation. **The default
for every new user is Ask**, so nothing may be built that works only once the setting has
been changed, and asking a user to change it is asking them to weaken a privacy control for
our convenience. The banner also means an unprompted read is visible to the user every time,
which rules out reading the clipboard speculatively to decide whether to offer a paste
affordance — `hasStrings` is the thing to use for that, and it stays free and silent.

**What it means for the document.** `PRIVACY.md` now says the clipboard is guarded by the
user's per-paste decision rather than by the OS refusing, states that nothing in this
keyboard reads it today, and gives the `grep` that proves it. `AGENTS.md` says a change that
would make a line of `PRIVACY.md` untrue is the change to think hardest about; this is the
first time a line of it was already untrue, and it had been true when it was written only in
the sense that nobody had checked.

### A.42 — the numbers plane is set at the letter size, not the title size

**Built, and this is the measurement it was built from.** The `123` plane's font was looked at
on 2026-09-06. It was measured against stock,
parked while the hold cursor was cut and shipped as 0.0.19, and built immediately after.

Method as A.32's: both keyboards captured in the same field on the same simulator — iPhone 17
Pro at 402pt, iOS 26.5, light, Contacts' new-contact Last name field — and the ink measured
with `gdark`, which boxes pixels below a luminance cut. Ink heights in device pixels at 3x:

    glyph      stock    ours    ours/stock
    1           46       38       0.826
    2           47       39       0.830
    5           47       39       0.830
    0           48       40       0.833
    $           56       46       0.821
    (           59       49       0.831
    @           53       44       0.830
    ?           48       39       0.813
    !           47       39       0.830
    ABC         40       40       1.000

**0.83 is 18 / 21.75.** This keyboard draws every non-letter at `keyTitlePointSize`, 18pt,
because `capTextPointSize(for:)` asks whether the character is a letter. Stock draws them at
21.75pt — the capital letter's size from A.32, which is independently confirmed by the digits:
SF's figures are cap height, stock's `1` measures 46px, and stock's `E` on a letter cap
measures the same 46px. `ABC` matching at 1.000 is the control: the titles are already right,
so this is not a global scale error.

**The same rule fixes A.39's open question.** Stock's email-row `@` on the *letters* plane
measures 53px, the same as its numbers-plane `@`, and its `.` measures 8px. Those are the caps
a field adds to the bottom row, which A.39 recorded as "not measured". One rule covers the
numbers plane, the symbols plane and the field-dependent literals, which is why it is one
change and not three.

**`#+=` is the exception and it goes the other way.** Stock's is 71px wide against ours 94px
at 18pt; by advance width, which scales exactly with point size and does not depend on a
luminance cut, that is 13.6pt. The same width method recovers 17.6pt for `ABC` where the truth
is 18, so it is good to about 2%. **The per-glyph heights do not agree with a single smaller
size** — stock's `#` measures 21px where its `+` measures 23px, and `#` is the taller glyph in
SF at any size — so either the thin strokes of a small `#` fall above the luminance cut, or
something other than the point size differs. Not resolved.

**Resolved as far as ruling the point size out, on 2026-09-08 in A.70.** Stock's `#` is upright
where SF's slants, and square at 21x21; it is not the same glyph, so no size of any face was ever
going to reproduce it. Every face in the runtime's font directories was swept for an upright `#`
and the only three answers are Bodoni Ornaments, Diwan Mishafi and Last Resort. The question is
now where the glyphs come from rather than what size they are set at, and `#+=` keeps the title
size until somebody answers it.

**Not measured:** any of this at 430pt, any of it in dark appearance, and the symbols plane's
own glyphs.

**What was built, and why it is one sentence rather than a case for digits.** The rule is now
that a cap showing *one character* is set at a character's size and a cap showing a *title* of
several is set at `keyTitlePointSize`; within the single-character case, 25pt is for glyphs
drawn at x-height and 21.75pt for everything else. Only a lowercase letter is drawn at x-height,
so `capTextPointSize(for:)` asks `isLowercase` where it used to ask `isLetter`, and the digits,
`$`, `(`, `@`, `?`, `!` and the field-added `@` and `.` of A.39 all follow from the same sentence
rather than from three additions to it. `123`, `ABC`, `#+=` and the return word are several
characters and keep 18pt, which is what the `ABC` control at 1.000 said they should.

**A letter from a script with no case now takes 21.75 and used to take 25.** `isUppercase`
answers false for such a letter, so the old code gave it the minuscule's size; the new rule gives
it the cap-height size because it is not drawn at x-height. Neither has been measured against
stock. The change is recorded here rather than left as a silent consequence of the rewrite.

**`#+=` stays at the title size and its question stays open**, deliberately. A rule invented to
cover a glyph whose `#` measures 21px against its own `+` at 23px would be worse than the gap.

**Tests:** `theNumbersPlaneIsSetAtTheCapitalsSize` builds the numbers plane and asks the built
caps rather than the function, because the size reaches a cap through `KeyCap.text` and a cap
drawing the right character at the wrong size is the failure; it asserts the two plane-switch
titles are still 18pt, which is the control. `aFieldsOwnKeysAreSetAtTheCapitalsSize` covers the
half of the rule that lives on the letters plane.

**Verified against stock on the simulator, not only in the suite.** Both keyboards captured on
the 402pt iPhone 17 Pro, iOS 26.5, light, in Contacts' search field, cropped to the same region
and measured with the same `gdark` boxes. Ink heights in device pixels at 3x:

    glyph    stock    before    after
    1         46        38       46
    2         47        39       47
    5         47        39       47
    0         48        40       48
    $         56        46       55
    (         59        49       59
    )         59         —       59
    @         53        44       53
    &         47         —       48
    ?         48        39       47
    !         47        39       47
    "         16         —       17
    '         16         —       17
    ABC       40        40       40

**The baselines agree too**, which says the change moved the size and not the placement: the
glyphs that sit on the baseline put it at 127, 289 and 451 in crop coordinates on stock, and at
127, 290 and 452 on ours, one row each.

**Five caps still disagree with stock and none of them is a size this rule can name.** They are
recorded rather than fitted, the same way `#+=` is:

    glyph    stock    ours     how it differs
    /         52       59      ours taller; 52 would be about 19.2pt
    :         37       33      ours shorter; 37 would be about 24pt
    ;         41       43
    .          9        7      and stock's sits 9px below the shared baseline
    ,         19       17      and stock's begins at the baseline where ours begins above it
    #+=       23       38      the width says 13.6pt and the per-glyph heights say otherwise

`/` wants a smaller size and `:` a larger one, so no single number covers them, which is the
same signature `#+=` has. **A hypothesis, labelled as one and not built on:** SF has optical
sizes whose glyph proportions differ, and one variant would explain a set of glyphs each missing
by its own amount while the cap-height glyphs all land. Testing it means naming the variant and
stepping it, not reasoning about it.

**Also seen and not chased:** `w` on the letters plane measures 38px here where A.32 records the
minuscule at 40. Nothing in this change touches it — `capTextPointSize` returns 25 for `w` before
and after — so it is either A.32's "also w, a" being approximate or a difference in the field the
two captures were taken in.

### A.43 — the return key is narrower than stock's, on purpose

**The only width on this keyboard that is deliberately not stock's.** The return key is made
slightly narrower than stock's, and that is recorded here as a decision.
Everything else in Appendix A is a measurement and this is a decision, so the code writes them
as two things rather than one: `stockReturnWidthFraction` stays 300/1290 and
`stockReturnWidthWithPeriodFraction` stays 203/1290, both still what stock measures, and
`returnNarrowing` is applied to each by name.

**The amount is 6%, and it is a judgement rather than a measurement.** The decision says
"slight" and names no number. 6% is enough to read as intended beside a stock keyboard and
small enough that the row still looks like the row; it is a constant with a name so that
changing it is one edit. A multiplier rather than a subtraction, because a fixed subtraction would take 6% off the
full-width return and 9% off the search field's already-narrower one, and "slightly narrower"
should mean the same thing on both.

**The space bar takes what it hands back**, on every row, because the space bar and the url
row's three keys were already the flexible cells. At the 1290px reference the full-width return
goes from 300 to 282 and the search field's from 203 to 191.

**A test holds the deviation open rather than a pixel count.**
`theReturnKeyIsNarrowerThanStocksOnPurpose` asserts the direction and that every bottom row
draws the narrowed key, so changing the 6% leaves it passing and removing the deviation fails
it. Without it the next differential against stock finds a key that does not match and the
obvious fix is the wrong one. The rows' own assertions in `StockLikenessTests` are written as
stock's measured number with `returnNarrowing` applied, so stock's measurement stays visible in
the test rather than being replaced by a new constant.

**Measured on the simulator, not only in the suite.** Messages' compose field on the 402pt
iPhone 17 Pro, iOS 26.5, light, scanning the bottom row's cap edges at mid-row height: `123`
runs x 19-297 for 279px, the space bar 316-906, and the return key 924-1186 for **263px**.
A.14 records stock's return in the same rows at **279px** on the same width. So ours is 16px
narrower, which is 5.3pt on the phone, and the `123` key at 279 is the control that says the
rest of the row did not move. The space bar took the difference, which is what it is for.

### A.44 — a space ends the run a plane was entered for

**Stock does this conditionally and the condition is the whole finding.** A space on the
numbers plane was reported as not handing the keyboard back to letters, as stock does. Ours
was wrong, but what stock does is measured rather than reported, and stock does not do it
always.

**Measured 2026-09-06**, Messages' compose field on the 402pt iPhone 17 Pro, iOS 26.5,
light, with the stock keyboard active. Each result read by measuring the top-left cap's ink
out of the screenshot rather than by trusting that the tap landed — `1` boxes 17x46 and `q`
boxes about 35x52 with a descender, so the two are not confusable:

    tapped                              plane afterwards
    123, space                          numbers      (twice, on separate attempts)
    123, 1, space                       letters
    123, . , space                      letters
    123, #+=, [ , space                 letters, not numbers

**So the rule is not "a space returns to letters". It is "a space ends the run of
characters the plane was entered for", and a space struck before anything else on that
plane ends nothing.** The two readings differ only on the first line of the table, which is
why that line was taken twice.

**The symbols plane returns to letters and not to numbers**, which is the line that rules
out a "go back where you came from" reading.

**Modelled as one fact rather than two.** `KeyboardController.PlaneVisit` holds the plane
and whether anything has been struck on it; `plane` is read off it. A `Bool` sitting beside
`plane` would be a second thing to keep in step, and the state it would drift into — a
space ending a run that never started — is exactly the case stock distinguishes.

**Not measured, and left doing nothing:** whether delete arms the run, what the return key
does on a non-letters plane, and whether a space struck as the very first key after `#+=`
leaves the symbols plane alone the way it leaves the numbers plane alone. The third follows
from the rule as written but was not checked against stock.

**Verified on this keyboard the same way, minutes later, in the same field.** After `123`
then space the top-left cap boxes 18x46 — still `1`, still the numbers plane. After `1` then
space it boxes 35x52 with a descender — `q`, the letters plane. Both are what stock did in
the same two taps.

**It does not disturb the apostrophe.** A.7's rule — the apostrophe alone among the
punctuation hands the keyboard back immediately — is a different question, asked mid-run
rather than at its end, and both now go through the same `visit` rather than assigning
`plane` in two places.

### A.45 — the slot beside `123` is stock's emoji key, and the globe is the exception

**Superseded in part by A.107 (0.0.97).** The smiley opens this keyboard's own emoji panel, so it no
longer needs an installed emoji keyboard, and the slot has two states rather than three. What is measured
below still holds, and so does the reason: iOS gives an extension no way to name a keyboard.

The bottom row has one slot between `123` and the space bar. Until 0.0.19 this keyboard put
the globe in it when iOS asked for a switch key and left it empty otherwise, which on every
current phone means empty — so a person comparing the two rows saw a hole where stock has a
key. That is the bug under AGENTS.md's rule, and what closes it is filling the slot rather
than adding to the row.

**Stock's row, measured 2026-09-06** on an iPhone 17 Pro simulator, iOS 26.5, light, in
Messages' search field at 1206px, scanned at y 2275 and y 2370 to stay clear of the glyphs:

    stock   `123` 22-148   emoji 170-296                 space 318-888   return 910-1185
    ours    `123` 19-297                                 space 316-906   return 924-1186

**And the globe is not in stock's row at all.** It is in the strip iOS draws below the plate,
beside the microphone — the same strip section 11.4 records under a custom keyboard's input
view. So on this OS the row's four caps are `123`, the emoji key, the space bar and return,
for stock and for us alike.

**What the system reports, from inside the extension**, logged with three
keyboards installed and read back with `log show`:

    needsInputModeSwitchKey   false
    activeInputModes          en-US | emoji | en-US

The third is this keyboard, which reports the host language rather than a name of its own.
`defaults read -g AppleKeyboards` on the same device lists `en_US@sw=QWERTY;hw=Automatic`,
`emoji@sw=Emoji` and `com.tg-techie.app.keybored`, which is where the emoji mode comes from.

**So the slot is one value with three states, and `InputModeKey?` is that value.** `.globe`
when `needsInputModeSwitchKey` is true, because iOS is asking this keyboard to carry the
switch key itself. `.emoji` when it is false and an input mode reports `primaryLanguage`
`"emoji"`. Nothing when it is false and no emoji keyboard is installed, which is also what
stock draws for that person — A.39's correction records stock collapsing to one undivided
`123` on a simulator with no `emoji@sw=Emoji` entry. Writing it as one optional rather than a
flag beside a glyph is what stops the cell existing and the cap drawn in it from disagreeing.

The widths were already measured and already in the code: 140 + 18 + 141 = 299, exactly the
undivided `123`, so the row is the same row and the space bar does not move. The globe and
the emoji key take the same cell to the pixel, and a test asserts that rather than trusting
it.

**The glyph is the SF Symbol `smiley` and it is stock's, exactly.** `face.smiling` was the
first guess and it is a different face: same circle, same eyes, a thin arc where stock has a
filled open grin. Boxed on the same simulator at the same cap, ink darker than the cap:

    face.smiling   x 202-261  w 60  y 2294-2353  h 60  ink 1015
    smiley         x 205-261  w 57  y 2293-2349  h 57  ink 1192
    stock          x 205-261  w 57  y 2293-2349  h 57  ink 1192

`smiley` and stock agree on every number including the ink count, which is what says it is
the same glyph at the same size rather than a near one. The wrong guess was three pixels
bigger and fifteen percent lighter, and it read as visibly thinner beside stock.

**A short tap opens the emoji keyboard.** Measured on the same device, 2026-09-06: tapping
the new cap in Messages' search field replaced this keyboard with the system emoji keyboard.
That is `handleInputModeList(from:with:)` advancing to the next input mode and the next one
happening to be emoji — it is not this keyboard opening an emoji plane, and on a device with
more keyboards installed the same tap lands somewhere else. So the behaviour is stock's here
and only here, which is exactly why the label and the release note describe the mechanism.

**The unclosable part, and it is why this is not simply stock's key.** There is no public API
for a keyboard extension to open the emoji plane. `UIInputViewController` offers
`advanceToNextInputMode()` and `handleInputModeList(from:with:)` and nothing that names a mode
to switch to, so the emoji cap does what the globe cap does: a short tap advances to the next
input mode, a long press opens the keyboard list. Where a short tap lands depends on what the
person has installed, and this keyboard cannot promise it is emoji. The VoiceOver label is
therefore "next keyboard" for both caps — naming the action rather than the drawing — and
What to Test has to say the same thing.

This is the third gap of that kind, recorded together so the next session does not spend a
pass rediscovering one: the emoji plane here, the caret's vertical movement in A.40, and
putting the caret under the finger in A.40. All three want information the extension API does
not hand out.

### A.46 — a keyboard without full access shared a container with its host app, on a simulator

**`PRIVACY.md` says it cannot, in the same sentence whose pasteboard clause A.41 measured
false.** The sentence: a custom keyboard without open access "cannot reach the network, cannot
share a container with its host app, and cannot see the file system outside its own
container". A.41 removed the pasteboard from it. This is the next clause in the same list,
from the same source, and it was never checked either.

**Why it was measured now.** A slider in the container app was wanted to set the caret
trackpad's travel, with a text field on the front page rather than a detail screen. A setting
the app writes and the keyboard reads needs a shared container, so whether that costs Full
Access decides whether the feature is buildable at all. Registering an app group before knowing
would have been asking the wrong question.

**The probe.** Both targets given a `com.apple.security.application-groups` entitlement for
`group.com.tg-techie.app.keybored`, `RequestsOpenAccess` left `false`, built for the iPhone 17
Pro simulator on iOS 26.5, 2026-09-06. The container app wrote `APPWROTE42` into
`UserDefaults(suiteName:)` at launch; the extension logged what it could see:

    app  container .../Containers/Shared/AppGroup/…  defaults ok  readback APPWROTE42
    ext  hasFullAccess false
         container .../Containers/Shared/AppGroup/…  defaults ok  read     APPWROTE42

Same container, same UUID, and the value crossed from the app to the keyboard with
`hasFullAccess` answering `false` at the moment of the read.

**This is not yet enough to change `PRIVACY.md`, and the boundary is the whole point.** A
simulator is where an entitlement restriction is most likely not to be enforced, and the
entitlement reached the product as a `-Simulated.xcent` rather than in a signature. So a
positive here says the mechanism works and does not say the device permits it. Settling it
needs a device build, which needs the app group registered on the developer account and
added to both App IDs — a change to that account, which needs the account holder's authorization.
`-allowProvisioningUpdates` would do it during an archive without asking, which is a reason to
keep it out of any command run before that approval is given.

**Used in earnest from 0.0.22, and the mechanism held.** The container app wrote a cursor
gain and the extension read it in another process: iPhone 17 Pro simulator, iOS 26.5,
2026-09-07, the app set to 18.6 points per character, a 63pt drag in Contacts' search field
moving the caret 3 characters where the shipped curve moves it 7. Read by deleting a
character rather than by looking at the caret, because a caret is mid-blink in about half of
all screenshots. **The build has to be one that carries the entitlement**, which is the trap
recorded in `RELEASING.md`: a `CODE_SIGNING_ALLOWED=NO` build has none, and
`UserDefaults(suiteName:)` then answers from a per-process fallback that makes the app look
correct on its own while nothing crosses.

**The sentence is gone rather than corrected, and the app group is now shipped and
declared.** This paragraph used to read "Nothing in the tree has an app group: the probe was
reverted, `grep -rn application-groups` returns nothing" — written when the probe had been
backed out, and left standing after 0.0.22 put the group in for real. It returns two hits as
of 2026-09-07, `KeyBored/KeyBored.entitlements:5` and
`KeyBoredKeyboard/KeyBoredKeyboard.entitlements:5`, so the old text asserted something about
the tree that the tree contradicts. What settled the `PRIVACY.md` question was not this
measurement: that document no longer says what iOS forbids at all, on the rule in `AGENTS.md`
that nothing unverifiable goes in it, and it now declares the app group in its own section
along with the one thing the container carries.

**The boundary above still stands and is the part worth keeping.** A simulator is where an
entitlement restriction is least likely to be enforced, the entitlement reached the product
as a `-Simulated.xcent`, and no device build has tested it. So "a keyboard without Full
Access can share a container with its host app" is measured on a simulator and nowhere else,
and no sentence anywhere should be written as though it were measured on a phone.

### A.47 — the PRIVACY.md claim register, and where its commands went

`PRIVACY.md` used to print, beside each claim, the command that verifies it. **The commands
are gone from that document and they live here.** Readers do not need a grep handed to them in
the document. The source is public and a reader who wants to check
a claim can work out how; printing the command treats them as unable to.

**What did not change is the standard.** The rule in `AGENTS.md` governs what that document
may assert, not what it prints: every sentence in it is still either checkable against this
repository's source or a measurement recorded here with its conditions. The commands moved
so that the next audit is a re-run rather than a fresh act of invention — which is how the
word list came to be described as 19,217 words and public domain in a file nobody re-checked.

**Run these from the repository root. Every one was run at 2026-09-06 evening against the
commit that removed them from `PRIVACY.md`, and the results below are what it printed.**

    grep -A1 RequestsOpenAccess KeyBoredKeyboard/Info.plist
    → <key>RequestsOpenAccess</key> / <false/>

    grep -h -A2 application-groups KeyBored/KeyBored.entitlements \
      KeyBoredKeyboard/KeyBoredKeyboard.entitlements
    → group.com.tg-techie.app.keybored, twice

    grep -rn --include='*.swift' -E 'containerURL|suiteName|group\.com' \
      KeyBored KeyBoredKeyboard Shared
    → two lines, both in `Shared/SharedSettings.swift`: the group identifier and the
      `UserDefaults(suiteName:)` that opens it. That file is the only thing in the
      project that touches the container, which is the claim `PRIVACY.md` makes about
      it. **Before 0.0.22 this returned nothing**, and the document said so; the register
      is updated with the code rather than after somebody notices.

    grep -rn --include='*.swift' -E 'URLSession|URLRequest|NWConnection|CFSocket|dataTask' \
      KeyBored KeyBoredKeyboard Shared
    → nothing

    grep -rh '^import ' --include='*.swift' KeyBored KeyBoredKeyboard Shared | sort -u
    → CoreGraphics, CoreText, Foundation, QuartzCore, SwiftUI, UIKit, os. Seven.

    grep -rn --include='*.swift' \
      -E 'UserDefaults|FileManager|\.write\(|createFile|NSKeyedArchiver|CoreData' \
      KeyBored KeyBoredKeyboard Shared
    → five lines, none a write. Two in `Shared/EnglishLexicon.swift` (the bundled word
      list read, and the comment above it); three in `KeyBored/KeyboardInstallation.swift`,
      which is the app rather than the keyboard — the enabled-keyboards preference and a
      directory listing of its own bundle.

    grep -rn --include='*.swift' -E 'print\(|NSLog|Logger|os_log|Analytics|MemoryBudget' \
      KeyBored KeyBoredKeyboard Shared
    → four lines in two files. `Shared/MemoryBudget.swift` declares the enum and holds the
      one `Logger`; `KeyBoredKeyboard/KeyboardViewController.swift` calls it once, at line
      69, as `MemoryBudget.log("keyboard loaded")`, with a comment above it.

    grep -rn --include='*.swift' UIPasteboard KeyBored KeyBoredKeyboard Shared
    → three lines, one of them code: `Shared/KeyboardView.swift:93`, which is
      `pasteboardHasText` and reads `UIPasteboard.general.hasStrings`. The other two are
      doc comments, at `Shared/KeyboardView.swift:99` and
      `KeyBoredKeyboard/KeyboardViewController.swift:210`. **This returned nothing before
      0.0.23**, and `PRIVACY.md` said so; A.48 is the change and the measurement behind it.

    grep -rn --include='*.swift' -E 'UIPasteControl|pasteConfiguration|paste\(itemProviders' \
      KeyBored KeyBoredKeyboard Shared
    → the button and its two hosts. `Shared/KeyboardView.swift` builds the
      `UIPasteControl`; `KeyBoredKeyboard/KeyboardViewController.swift` and
      `KeyBored/ContentView.swift` each set a `pasteConfiguration` and override
      `paste(itemProviders:)`. Nothing else, which is the claim that the clipboard reaches
      this keyboard only through iOS handing it over.

    grep -rn --include='*.swift' insertPastedText KeyBored KeyBoredKeyboard Shared
    → three lines: the declaration in `Shared/KeyboardController.swift` and the two hosts
      calling it. It commits the word in front of the caret and inserts; nothing in it
      scores, stores or offers the pasted text.

    wc -l Shared/Resources/12dicts-2of12inf-lowercase.txt
    → 75646

**A corrected claim is corrected everywhere, or it is not corrected.** The word list was
described as 19,217 words and public domain. Section 10 item 2 was fixed on 2026-09-06 from
AGID's own terms; `PRIVACY.md` still carried the old number and the old licence that evening,
and Appendix B of this document still called the provenance a "public-domain statement" after
both. One wrong fact had been copied into every place that needed it, and each fix reached
the copy that happened to be reported. So the pass on a corrected claim is to find every copy
of it, in every file, before calling it done — and if the claim is one `PRIVACY.md` makes,
this register is the list of places to look.

Three claims in that document have no command because they are read rather than counted, and
they are listed so an audit does not mistake their absence for an oversight: that
`WordInProgress` is a struct in `Shared/TypingSession.swift` and its only instance is `word`
on `KeyboardController`; that every commit path ends in `discardWord()`, the only caller of
`reset()`; and that `theSameTapsGiveTheSameAnswerEveryTime` in
`KeyBoredTests/MatcherTests.swift` asserts the determinism the "does not learn" section
claims. Two claims rest on a measurement rather than on source, A.41 and A.48 — the consent
alert a direct clipboard read raises, and the paste through iOS's own control that raises
none. Both are bounded in the document to the device, the OS version and the date they were
taken on.

### A.48 — the paste key is a `UIPasteControl`, and stock has no paste key at all

**Built 2026-09-07**: the paste button should only show when there is something to paste and
the user is not typing. That was the first statement of the heuristic, and it was incomplete:
the second half changed twice the same day. **The rule below is the
third one and the two before it are recorded with it**, under "The heuristic as built".

#### What stock does, which is nothing

Measured first, because a differential against stock is the only useful form of this. iPhone
17 Pro simulator, iOS 26.5, light, 2026-09-07, with `PASTEME42` on the pasteboard:

- **Contacts' search field shows no predictive bar at all under stock**, so there is nowhere
  in it for stock to put a paste affordance.
- **Reminders' new-reminder title field does show one, and it carries word predictions.**
  With `PASTEME42` on the pasteboard the three slots read `I | The | I'm`, on first focus
  and again after re-copying and re-focusing. No paste affordance appeared in the strip in
  any capture.
- **Stock's paste is in the system callout, not on the keyboard.** A long press in the same
  empty field raised `Paste | AutoFill`. With the pasteboard genuinely emptied — the host's
  own pasteboard cleared with `NSPasteboard.clearContents()` and pushed with `simctl pbsync
  host`, since `simctl pbcopy` of an empty string still leaves a string item and still
  offers Paste — the same gesture in the same field raised `AutoFill` alone.

So iOS itself gates a paste affordance on whether the pasteboard has anything, and it does
so without a banner in either capture, which is `hasStrings` and not a read. **And a paste
key is not a feature stock has that BoreKey lacks.** It is an addition, so "what counts as a
bug" does not settle its behaviour and there is no stock rule to copy for when it appears.

#### Why the button is not one this project draws

With the container app's **Paste from Other Apps at its default of Ask** — the default was
restored by reinstalling the app, which is worth knowing on its own: **reinstalling resets
that setting and removes the row from Settings ▸ Apps ▸ BoreKey entirely**, so A.41's
"whether the row appears for a keyboard that has never read the pasteboard" is still open but
now has a second reading, that the row exists only once there is a decision to remember.

One build, one field, Contacts' search field, 2026-09-07:

    UIPasteboard.general.hasStrings   true, silent
    UIPasteboard.general.string       modal alert, "BoreKey" would like to paste from
                                      "CoreSimulatorBridge", default button Don't Allow Paste
    → Don't Allow Paste               returns nil, and hasStrings stays true
    UIPasteControl, same build        pasted <PASTEPROBE7> with no alert and no banner

The last line is the whole reason the button is a `UIPasteControl`. iOS attributes the paste
to a tap on a control it supplied; a cap this project draws is not one, and no permission
setting changes that. **A.41's open question about Don't Allow is closed by the third line:
`string` returns `nil` and says nothing.**

#### What it took to make it work, both of which are silent when missing

1. **The target needs a `pasteConfiguration`.** Without
   `UIPasteConfiguration(forAccepting: NSString.self)` on the responder the control is
   pointed at, it renders permanently disabled — a pale capsule that takes touches and does
   nothing — with no error, no log line and no console warning. Two builds were spent on it.
2. **`UIPasteControl` reports no size until the system has drawn it.** Detached *and* inside
   a key window that has been laid out, `sizeThatFits(_:)` and `systemLayoutSizeFitting(_:)`
   both answer `.zero`; a frame computed from either leaves the button present, unhidden and
   impossible to touch, at `(201, 17, 0, 0)`. It is therefore the one thing in `KeyboardView`
   laid out by constraints rather than in `layoutSubviews`, so that the size can arrive late
   and the layout still be right. It also means **no synchronous test can assert where the
   button is**, which is why `PasteOfferTests` asserts what a point in the strip *means*
   through `target(at:)` instead.

#### Two limits of the control, found by a white pill on a dark plate

**Measured 2026-09-07** in the real extension, Settings' search field, iPhone 17 Pro
simulator at 402pt, both appearances. The defect: the capsule read `#FFFFFF` in dark where a
letter cap beside it read `#3D3D3D`, so the offer was a white lozenge on a dark plate. **It
was in every build that had a paste offer in it, 0.0.23 and 0.0.24**, and nothing caught it
because the appearance sweep that catches this class predates the button.

1. **`UIPasteControl.Configuration` is read once at `init` and there is no settable
   configuration afterwards.** A dynamic `UIColor` handed to it is resolved at construction
   against whatever traits were current and never re-resolved, so the control does not follow
   the appearance the way every other view in the strip does. The fix is
   `resolvedColor(with: traitCollection)` on the way in, plus rebuilding the whole control
   when `userInterfaceStyle` changes — `KeyboardView.refreshPasteControlForAppearance()`.
2. **It paints over a backdrop of its own, so a translucent colour composites against the
   wrong thing.** Handed `capMaterial` — the wash the caps use — explicitly resolved for dark,
   the capsule drew `#DCDCDC` rather than the `#3D3D3D` a cap draws. That is why the fix uses
   `capColor`, which this project already keeps for the places where there is nothing
   underneath to wash over.

**Verified in the product rather than in a test**, both appearances, same host: dark pill
`#404041` against caps at `#3D3D3D`, light pill `#FFFFFF` against caps at `#FFFFFF`.

**And the first fix for it carried a defect of its own, found the same afternoon in the same
host.** Rebuilding the control on a change of appearance leaves the question of what is on
screen before the first change, and the answer was a bare `UIPasteControl()` — iOS's own blue
rectangle rather than the grey capsule, with no icon and no label. Measured 2026-09-07 at
402pt and again at 430pt, on the first presentation after a fresh install: pale blue
`#A8CCEC` in light and `#113651` in dark, held for over a minute, and it tracked the system's
tint through an appearance change without ever becoming ours.

Two things were wrong and both are the same mistake, which is letting a state exist and then
arranging to leave it. **The control's initial value was unconfigured**, so a correct control
was something the code arrived at rather than something it started from; it is now built by
`makePasteControl()` from the first access, and that function records the appearance it
resolved for, so a control and the style its colours came from cannot be set apart and
disagree. **And the rebuild hung off `updateBar()`**, so an appearance change while the
strip's contents stood still reached nothing at all; it is now driven by
`registerForTraitChanges([UITraitUserInterfaceStyle.self])`, which is the event it was always
about.

**This is the `Reading` lesson from the other side, and that is why it is written down here
rather than left in a commit message.** A.34 made a reading of three words unrepresentable
rather than rejected, and the type has not had to be defended since. Here the wrong state was
left representable and merely unreachable in practice, and "in practice" turned out to mean
"on every path anybody exercised": the offer was looked at dozens of times that morning and
was correct every time, because every one of those looks had typing in front of it and typing
calls `updateBar()`. The one path with no typing on it is the first presentation, which is
the only path a new user takes. **A state that only the untested path can reach is not a
rare bug, it is a bug aimed at the person who has never used the thing before.**

**Verified after that, live rather than at launch**: light `#FFFFFF` against caps at
`#FFFFFF`, toggled to dark `#404041` against caps at `#3D3D3D`, toggled back, the capsule
correct at every step and on the first presentation.

#### The heuristic as built, and it is the third one

**The rule changed twice more the same day and this section records all three**, because a
rule that has moved three times in one morning will move again and the next reader needs to
know which one they are looking at and why the others went.

1. **Latch on the first keystroke**, shipped in 0.0.23 and 0.0.24. Offer while there is
   something to paste and nothing has been typed since the keyboard came up. It was found
   to be broken.
2. **Recency plus not typing**, which was chosen and never built: paste shows only when the
   clipboard was recently copied and the user is not typing. A.49 measured that iOS gives a
   keyboard no age for anything on the pasteboard, so the first half could not be written
   honestly. **It died on a measurement rather than on an argument**, which is why the third
   rule arrived within half an hour.
3. **Presence, yielding to the word in progress**, which is what is built. Presence alone
   replaced the on-presentation heuristic, which was found to be broken. The keyboard does
   step aside once the user starts typing, with the cost of not doing so named and accepted.
   Password fields lean towards secure, as a preference rather than an absolute.

`BarContent` still has two arms, `candidates(CandidateBar)` and `paste`, so the strip carries
one thing at a time and "a suggestion and an offer at once" is not a state anything has to
rule out. It moved out of `KeyboardView` into `BarRule.swift` with the rule that chooses
between them. What changed is where the choosing happens.

    a word is in progress   the strip is the word's
    a password field        no offer, a lean towards secure
    otherwise               offer if the clipboard has text, surface only

**"A word in progress" and not "the strip has candidates in it", and the difference is
measurable rather than a preference.** `KeyboardController.refresh()` empties the bar in two
states where somebody is very much typing: a run that continues a word already in the field,
which is unanchored and gets no bar because there is nothing honest to put in a left slot
that means "this is what you typed"; and a secure field, which gets none by section 11.2. A
rule keyed on an empty strip would have put the paste button under the finger for every
keystroke of an unanchored run — the exact complaint that killed the latch, wearing the other
hat. `anUnanchoredRunKeepsTheOfferAwayThoughItShowsNoCandidates` is where that is held.

**Superseded on 2026-09-08, and the paragraph above is exactly what was overruled.** Ruling 6
(A.73) keys the offer on the strip having no prediction in it, which is the rule this argued
against, and it does put the button up through an unanchored run — the case the paragraph
named as the reason not to. The rule chosen, knowing its shape, is to show paste only when
there is no prediction. The reasoning is kept rather than
deleted because it was the honest objection and it is now the known cost. The test named at
the end of the paragraph asserts the opposite today and is called
`anUnanchoredRunKeepsTheOfferAndShowsNoCandidates`.

**What it costs, stated rather than glossed.** The offer now returns in every gap between two
words, which is the behaviour the latch was chosen to avoid — a button appearing in the strip
a suggestion is about to appear in, several times a sentence. That was a judgement, and it was overruled. It also stands after a paste has been taken,
because nothing about the clipboard changed and nothing is being typed.

#### Where the rule lives, as a deep module

The rule is kept behind a narrow interface, so its logic can change later without changing the
wiring between the keys and the clipboard.

- **`BarRule`** holds the rule and nothing else. It takes a `TypingState` and answers which
  arm of `BarContent` to draw. That value carried four fields until 2026-09-08; rule 5 (A.73)
  left it two, the candidates and whether the field is secure, and ruling 6 kept both — it
  reads the prediction off the candidates it was already given.
- **`Clipboard`** is what the pasteboard looks like from inside this keyboard: `hasText` and
  `changeCount`, the two things A.41 and A.49 measured to be free and silent, and no way to
  read the contents at all. `SystemClipboard` is the only thing in the project that names
  `UIPasteboard`.
- **`KeyboardController.typingState`** is the whole of what the keyboard hands over. The
  controller says what is true and decides nothing.

**The test that the boundary is in the right place**, run before this was committed rather
than after: putting the 0.0.24 latch back is a one-line edit to `BarRule.content(for:)` and
no edit anywhere else, because `hasTypedSincePresentation` is already in the value it is
given. **That held twice and then stopped being true**, which A.73 records: the latch did go
back in one line on 2026-09-08, and when it came out again the same day the field went with
it, so restoring it now costs the field as well. Going back to the recency rule is also one file, but it would make `BarRule` stateful
— it needs to remember a change count between presentations — and the type is a `Sendable`
struct today. So the seam holds for the rules that turn on what the keyboard already knows,
and a rule that needs a memory of its own would change the module's shape. That is worth
knowing in advance rather than discovering it.

#### Still open for the project owner

The heuristic is the owner's to decide. What is not built, and is not guessed at: whether it should appear at
all over a field that already has text, and whether an image or a URL on the clipboard should
offer anything, since only `hasStrings` is asked. **What should happen when the clipboard
changes while the keyboard is up was struck off this list on the strength of a conclusion
that was too broad, and is back**: A.49 measured that no notification arrives, and this
sentence turned that into "nothing can be done". A re-read inside one presentation does see
the new clipboard, so `KeyboardView` polls for it. A.49's correction section has the
measurement and the sequence.

### A.49 — the pasteboard has a counter and no clock, and no notification arrives

**Measured 2026-09-07** to answer whether "the paste prompt should only show when recently
copied" can be built as written. It cannot: there is no age, and the counter that does exist
answers a different question from the one it looks like it answers.

Conditions for every line below: iPhone 17 Pro simulator, iOS 26.5, en-US, 402pt, BoreKey
0.0.24 with a temporary probe that logged into the app group container and was removed from
the tree afterwards. **The host was Settings' search field**, so the readings come from the
real extension in its own process, not from the container app's try-it field, whose keyboard
is a `KeyboardView` set as the text view's `inputView` and never launches the extension at
all. That distinction cost an hour: the first four attempts read a keyboard that looks
identical on screen and runs no extension code.

#### What the SDK has

`UIPasteboard.h`, iOS 26.5 SDK, read rather than recalled: `changeCount` exists with no
availability restriction; `UIPasteboardChangedNotification`,
`UIPasteboardChangedTypesAddedKey`, `UIPasteboardChangedTypesRemovedKey` and
`UIPasteboardRemovedNotification` exist; `detectPatterns` and `detectValues` exist from iOS
14 and 15. **There is no timestamp, age, or "set at" property of any kind.**
`UIPasteboardOptionExpirationDate` is an option on the writing side and is not readable back.
So the only comparison available to a keyboard is a number against a number it stored itself.

#### The readings

The probe wrote a line at `viewDidLoad` and at `viewDidAppear`, carrying the live
`changeCount`, the value last stored in the extension's own `UserDefaults`, how long ago that
value was stored, `hasStrings`, and a count of notifications received. Raw log kept outside
the repository. Seven presentations, in order:

    copy from the host while the keyboard was not resident, then present
                                  282 against no stored value, hasStrings true
    copy `probe-copy-bravo` while the keyboard was on screen, then re-present
                                  283 against a stored 282
    dismiss and re-present, no copy in between
                                  283 against a stored 283
    kill the extension, dismiss and re-present, no copy
                                  283 against a stored 283
    type `Qhq`, double-tap it, tap Copy in the iOS callout, wait five seconds,
    then dismiss and re-present
                                  284 against a stored 283
    shut the device down, boot it, present
                                  285 against a stored 284, contents still `Qhq`

`viewDidLoad` ran on every presentation, so **the extension is torn down between
presentations and the comparison has to be persisted** — an in-memory last-seen value is
always `none`.

#### Three things that follow, and one that does not

1. **`changeCount` survives the keyboard not being resident.** A copy made while the keyboard
   was away is visible at the next presentation, as 282 → 283 above.
2. **`UIPasteboard.changedNotification` never fired.** Notifications received: zero, in every
   line above. Not for a host-side copy with the keyboard on screen, and not for the genuine
   in-device copy — `Qhq` selected and copied through iOS's own callout with our keyboard
   resident, five seconds' wait, nothing. That the copy happened is not inferred: the next
   presentation read 284 against a stored 283. **No notification arrives, and that is all
   this line says.** It said "a keyboard learns of a copy at its next presentation or not at
   all" until 2026-09-07, and that was a claim about pushing restated as a claim about
   knowing; the correction is below.
3. **The counter advances without a copy.** A shutdown and boot with no copy took it from 284
   to 285 while the contents stayed `Qhq`. **This is measured; its cause is not.** The
   simulator's pasteboard syncs with the host Mac's, and on a phone Universal Clipboard is
   another writer, so what is established is that the number moves for reasons other than a
   person copying — not which reason moved it here.
4. **No consent alert appeared**, across all seven presentations. That covers `changeCount`
   and `hasStrings` only. It says nothing about reading the contents, which is A.41's
   measurement and was not repeated here.

#### What a paste offer can honestly say

**"The pasteboard has changed since the last time this keyboard was on screen."** Not
"recently copied": an hour-old copy and a five-second-old one are indistinguishable, and a
first presentation after a reinstall, or after a restart, has nothing to compare against and
so looks new.

#### The correction, 2026-09-07, and the sequence is the point

**The measurement above is right and what was concluded from it was too broad.** This
appendix's own title said "an extension is never told", and A.48 carried the same sentence as
"there is nothing to decide" about the clipboard changing while the keyboard is up. **What
was measured is that no notification arrives. What was never tested is a re-read.**

Measured 2026-09-07, iPhone 17 Pro simulator, iOS
26.5, BoreKey 0.0.26 build `4d4b792`, Reminders' search field with the real extension:

    image on the pasteboard, keyboard presented          no offer, correct
    text put on the pasteboard, keyboard untouched       no offer after four seconds
    one keystroke and a delete, same clipboard           offer appears immediately

**The third line is the control and it is what corrects the second sentence.** No
re-presentation happened; the keystroke made `BarRule` run again inside the same
presentation, and `hasStrings` came back true. So the pasteboard read is live and a poll on
`changeCount` works. The same sequence reproduces in the container app's try-it field, which
runs no extension, so this was never a Full Access or an extension question.

**The defect this was found through** was a paste prompt that did not reliably work when the
keyboard was used outside the container app. `BarRule` was
asked only from `KeyboardView.apply(_:)`, which runs on a controller change, so the strip
showed the clipboard as it stood at the last keystroke rather than as it stood.
`KeyboardView` now polls `changeCount` every 0.5s while it has a window. **A changed count
means ask again and never "somebody copied"**, which is item 3 above still holding.

#### `hasStrings` is true for an empty string, and this is not fixable silently

Measured 2026-09-07: `simctl pbcopy` with empty stdin, `simctl pbpaste` returning zero bytes,
and the offer still drawn. Tapping it inserts nothing, because `paste(itemProviders:)` drops
an empty string in silence.

**It stays.** Telling an empty string from a real one needs the contents, and A.41 measured a
read of the contents raising iOS's modal alert with Don't Allow Paste as the default button.
A wrong offer once is better than a consent alert on every presentation.

**And it is probably unreachable in the hand, which is reasoning and not a measurement.**
iOS's own Copy is disabled with nothing selected, so an empty string reaching the pasteboard
through the interface is not a route anybody has demonstrated; it got there here through
`simctl`. Nobody has tried to produce one on a device.

### A.50 — a keyboard that does not request Full Access has no switch to turn it on

**Measured 2026-09-07** to answer whether the container app could say if Full Access is on, the
way it already says whether the keyboard is added. It cannot usefully,
and the reason is upstream of the app: for this keyboard there is nothing for a person to
turn on, so there is nothing for the app to report.

Conditions: iPhone 17 Pro simulator, iOS 26.5, 402pt,
light appearance, BoreKey installed from the 0.0.25 build. Navigated with real taps into
Settings → General → Keyboard → Keyboards. Captures kept outside the repository.

#### What the list shows

Three keyboards, in order:

    English (US)      disclosure chevron
    Emoji             no chevron
    BoreKey / English no chevron

Tapping the BoreKey row did nothing: the screen did not change and no detail view was
pushed. So there is no per-keyboard page for BoreKey, and therefore no **Allow Full Access**
switch anywhere in Settings for it.

`KeyBoredKeyboard/Info.plist` sets `RequestsOpenAccess` to `false`, which is what this is
downstream of, and A.46 separately logged `hasFullAccess false` from inside the running
extension.

#### The boundary, which matters here

**What was measured is that BoreKey's row has no chevron and pushes nothing.** That a
chevron is what a keyboard requesting Full Access gets is a reading of the two rows beside
it and was not measured: no keyboard with `RequestsOpenAccess` true was installed on this
device for comparison. Nothing below depends on that reading — the absence of a detail page
for BoreKey is enough on its own.

#### What follows for the app

**Item 8 is answered by measurement rather than built.** A detector would write
`hasFullAccess` from the extension into the shared container for the app to read, and with
the flag `false` it would report the same answer forever, beside a switch that does not
exist. A status that can only ever read one value is an error state wearing the clothes of a
working one, which is the thing this project's own rules say never to ship.

What went in instead is one sentence in the container app, in `InstallationSection`'s added
footer: BoreKey does not request Full Access, so Settings shows no switch to turn it on. It
answers the person who has installed other third-party keyboards, has seen that switch every
time, and goes looking for it here.

**It says nothing about what Full Access would buy or cost**, because that is measured only
in fragments — A.41 and A.48 for the pasteboard, A.46 for the container on a simulator — and
`playInputClick` is still standing on Apple's archived guide alone. **Whether BoreKey should
request Full Access at all is an open question, and it is the project owner's decision.** Nothing
here proposes flipping the flag; flipping it changes what the keyboard asks of every person
who installs it.

### A.51 — stock's keyboard haptics are off by default, and the switch is readable

**Measured 2026-09-07.** Three questions had to be settled before any
haptic could be written: what stock does, whether a person's answer to that is legible to
this keyboard, and whether it stays legible while the keyboard is on screen.

Conditions for everything below: iPhone 17 Pro simulator,
iOS 26.5, 402pt. The readings come from the real
extension in Settings' search field, through a temporary probe that was removed from the
tree afterwards — the same shape as A.49, and for the same reason: the container app's
try-it field runs no extension code.

#### What stock does

Settings → General → Keyboard carries three switches, and they are three separate things:
Character Preview, **Haptic Feedback**, and Sound. On this device Haptic Feedback was off.

**Off is the default, not a setting somebody changed.** Before the switch was touched,
`com.apple.keyboard.preferences.plist` held no key for it at all. Flipping it on wrote
`KeyboardVisceral => 1`; flipping it back wrote `KeyboardVisceral => 0`. **The key is
written on first use, so absent means default, and the default is off.** The key name was
found by dumping every plist in the simulator's Preferences directory before and after the
flip and diffing; the only other difference was an unrelated `com.apple.xpc.activity2`
timestamp.

**Boundary.** This is a simulator created 2026-08-30. The default on a physical phone was
not checked.

#### The extension can read it

Two presentations with the switch in opposite states, logged from `viewDidAppear`:

    visceral suiteOpened=true suiteObject=Optional(0) suiteHasKeyInDict=true
             suiteKeyCount=38 standardObject=nil hasFullAccess=false
    visceral suiteOpened=true suiteObject=Optional(1) suiteHasKeyInDict=true
             suiteKeyCount=38 standardObject=nil hasFullAccess=false

Four things there, and the fourth is what makes it a finding rather than a coincidence:

1. `UserDefaults(suiteName: "com.apple.keyboard.preferences")` opens and answers, and the
   whole domain is visible — 38 keys, not one.
2. The value follows the switch. The plist on disk was checked to agree before each read.
3. It works with `hasFullAccess` false, logged in the same line rather than inferred.
4. **`UserDefaults.standard` answers `nil` for the same key.** So this is a genuine
   cross-domain read and not `AppleKeyboards` working by accident — that key is visible in
   the app's own domain and this one is not.

#### And it stays readable while the keyboard is up

A third run held one presentation open and logged every two seconds while the preference was
changed from outside the process:

     0 s  viewDidAppear  Optional(0)
    +2 s  tick           Optional(0)
    +4 s  tick           Optional(0)
    +6 s  tick           Optional(1)
    +8 s  tick           Optional(1)

Same process throughout, no re-presentation. **A read taken at the moment of a key
press is current**, so nothing has to observe a notification or cache a value at
presentation. That was worth measuring rather than reasoning: A.49 established the extension
is torn down between presentations, which makes it tempting to conclude that reading once at
presentation is equivalent. It is equivalent in effect and it is not the same claim.

#### What follows for the feature

**Superseded in 0.0.74: the system preference is now the whole answer.** The app was required
to run fully on the operating system's haptics settings, with the internal code paths for its
own setting stripped, as a holistic architectural change rather than a patch. So the app's own haptics switch, its stored key
(`haptics.keyPress`), its bindable property, its toggle and footer, and the two-input
combination below were all removed; `KeyPressHaptics.isEnabled` now reads only
`SystemKeyboardPreferences.keyboardHapticsEnabled`, off when it is absent or unreadable. The
measurement above stands unchanged — it is what makes reading the OS switch directly the
whole implementation. The reasoning that produced the app switch is kept below as the record
of why it existed, not as current behaviour.

**The system preference is the default and not the whole answer.** Every reading above is
from a simulator, and simulator sandboxing is not device sandboxing — a build that silently
does nothing on a phone because the read fails there is an error state that looks like
success. So BoreKey carries its own switch, and that switch defaults to the system
preference where the system preference is legible and to off where it is not.

**Off either way, and the reason is stock's.** A keyboard that buzzes on first launch when
the system switch says do not buzz is worse than a keyboard with no haptics at all.

**The style is a choice and not a measurement.** No simulator can produce a haptic, so what
stock actually feels like on a phone was not measured and is not knowable from here. The
choice is recorded in `KeyboardGeometry` beside the constant.

**What cannot be verified on this machine at all.** A simulator produces no haptics. That it
fires, that it feels right, and that it stays quiet when the switch is off need a phone.

**And what was not verified when the feature landed, which is a different thing.** The
switch reaching the extension was never exercised. The verification build is
`CODE_SIGNING_ALLOWED=NO`, so it carries no app-group entitlement, and the stored choice was
found at
`Containers/Data/Application/…/Library/Preferences/group.com.tg-techie.app.keybored.plist`
rather than under `Containers/Shared/AppGroup` — the app's own container, private to that
process. So the switch persisting across an app relaunch was real and proved persistence,
not crossing.

**This is the same failure as the 0.0.22 cursor gain and the third time it has bitten, which
makes it a process defect rather than an accident.** Every occurrence looks identical from
the app's side, because the app is not the half that fails: it writes, reads back, and
behaves exactly as though the group worked. **The check is the path of the plist**, and
`RELEASING.md` carries it as one `find` beside the recipe for a signed simulator build.

### A.52 — what `UILexicon` actually hands a keyboard, and what stock does with it

Measured on an iPhone 17 Pro simulator running iOS
26.5, on 2026-09-07, in the Settings search field. The device had exactly one text
replacement set up: iOS's own stock `omw` → `On my way!`.

**A temporary probe in the extension, counts only.** A person's shortcuts and their
contacts' names do not go into a log, so the only per-entry fact recorded was whether the
stock `omw` shortcut was present, which is Apple's data and not anybody's. The probe was
removed before the feature was committed. One line came back:

    lexicon count=31 needlePresent=true userInputEqualsDocumentText=30 hasFullAccess=false

**Full Access is not needed, and the probe settles that by arriving.** `hasFullAccess` was
read in the same process that received the entries, and the entries came back populated. A
keyboard with `RequestsOpenAccess` false gets a full `UILexicon`. Nobody needs to re-test
this with a separate probe.

**This is the third check against Apple's archived Extensibility guide, and the first one
that agrees with it.** The guide says `UILexicon` is available "independent of the value of
its RequestsOpenAccess key", and the measurement says the same. The running tally on that
document is now two contradictions (the shared container, A.46; `UIPasteboard`, A.41 and
A.48) and one confirmation, which is a usable prior for the next person deciding how far to
trust it and is why it is written down as a tally rather than as "the guide is fine".

**Most of what comes back is not a text replacement.** 30 of the 31 entries had `userInput`
equal to `documentText` — words for a keyboard to recognise rather than shortcuts to expand.
`Shared/TextReplacements.swift` filters on the two sides differing for exactly this reason:
a table that kept them would expand ordinary words into themselves, which is a defect that
looks like working software. What those 30 are was **not measured**; contact names is the
obvious guess and it is a guess, and nothing here will look.

**Derivation, and it stays labelled as one.** The single entry whose two sides differ is
almost certainly the stock `omw`, because the device's Text Replacement list holds exactly
that one entry. No entry's text was read, so this is inference from the device's
configuration rather than something observed. A later pass should not promote it.

**What stock does with a shortcut, measured with the stock keyboard in the same field.**

- Typing `omw` puts two bubbles on the bar and not three: `"Omw"` on the left, in quotes,
  and `On my way!` beside it, highlighted. The third slot is empty.
- The space bar accepts it. The field ends up holding `On my way! ` — the expansion, then
  the space.
- **The match is not case-sensitive.** The search field's auto-capitalization armed shift,
  so `Omw` is what went into the field, and stock still offered the shortcut stored as
  `omw`. A case-sensitive table would fail at the start of every sentence.

**Not measured: what caps lock does to an expansion.** Two attempts to engage it through the
UI both landed on the already-armed one-shot shift and produced the capitalized case again.
So this keyboard applies the word's own casing to an expansion exactly as it does to a
correction — which is a decision, not a measurement. It is invisible in the measured case,
because `On my way!` already begins with a capital; it shows only under caps lock, where
stock's behaviour is unknown.

**The SDK contradicts itself about which queue the answer arrives on, and the failure is
silent.** `UILexicon.entries` is declared main-actor isolated, and iOS 26.5 delivers
`requestSupplementaryLexicon`'s completion off the main queue. A completion left as the
`@MainActor` closure Swift infers inside a `UIInputViewController` traps in
`swift_task_checkIsolatedSwift`: EXC_BREAKPOINT in `_dispatch_assert_queue_fail`, six
crashes in a row, one per presentation. Marking the closure `@Sendable` fixes it and earns
the warning "main actor-isolated property 'entries' can not be referenced from a Sendable
closure", so the compiler objects whichever way it is resolved.
`KeyboardViewController.loadTextReplacements` reads the entries off the main actor and hops
back deliberately, and says so, because the tidying-up that removes the `@Sendable` is what
brings the crashes back.

**BoreKey's own behaviour, verified in the real extension in the same field, same device,
2026-09-07, build `0.0.25 d3ce7ad+`.** Typing `omw` put `"Omw"` in the left bubble
and `On my way!` in the middle with the right one empty, and the space bar left `On my way! `
in the field. `hrllo` in the same session still committed as `Hello`, so the table sits
beside the matcher rather than in front of it. Light appearance only; the dark pass belongs
to the build that ships it.

**A keyboard extension that crashes in `viewDidAppear` is indistinguishable from a globe key
that does not work.** Settings fell back to the stock keyboard silently, six times, with no
alert and nothing in the extension's own log beyond the `keyboard loaded` line it emits
before the crash. `~/Library/Logs/DiagnosticReports/BoreKey-*.ips` is the only thing that
tells the two apart. `RELEASING.md` carries this beside the typing recipe, which exists to
stop somebody losing an afternoon to the globe.


### A.53 — two capabilities fail in the extension on a device and work on the simulator

**The finding is the process, not the feature.** On 2026-09-07, with 0.0.26 installed from
TestFlight and `RequestsOpenAccess` `false`, two things were reported from a phone.
The paste offer never appears in any app other than BoreKey, including on a fresh
presentation with something already on the clipboard. And key presses do not buzz outside the
BoreKey app. Both work inside the container app, on the same build, on the same device.

**The reports are from a phone, and neither test was observed directly.** For the paste offer, the
answer to a question about a fresh presentation in Messages was that it did not appear there. For
haptics, the answer was that 0.0.26 did not buzz outside the app. A screenshot showing the empty
strip in Messages beside the button present in the app was also sent; it is two cards in what
appears to be the app switcher, so it cannot distinguish a live view from a snapshot, and it
is the two answers rather than the picture that carry this.

**Both work on the simulator with `hasFullAccess` false.** A.41 read the clipboard from the
extension and A.46 logged `ext hasFullAccess false` beside a successful shared-container read.
So this is the third capability the simulator has not enforced, after the app group and the
pasteboard, and A.46 already said in as many words that a simulator is where an entitlement
restriction is least likely to be enforced.

**Apple's documentation settles the pasteboard and says nothing about haptics.** There are
two capability lists in Apple's own text and only one of them is complete. Both read on
2026-09-07.

- **The incomplete one, and the one read first.** "Configuring open access for a custom
  keyboard" lists, without open access: all normal duties of a basic keyboard, the common
  words lexicon, the text shortcuts list, "No access to file system apart from keyboard's own
  sandbox container, and read-only access to containing app's shared containers", "No access
  to microphone and speaker", and no iCloud, Game Center or In-App Purchase. With open
  access: Location Services and Contacts, a shared container, sending keystrokes for
  server-side processing, iCloud, Game Center and In-App Purchase through the app, and MDM.
  **Neither column names the pasteboard, the clipboard, or haptics**, which is why this
  appendix said on its first writing that the documentation was silent.
- **The complete one.** The archived App Extension Programming Guide, "Custom Keyboard",
  under "Configuring the Info.plist file for a Custom Keyboard", in the prose describing
  `RequestsOpenAccess` rather than in any table. Its list of what open access grants runs:
  Location Services, the Address Book database and the Camera Roll; a shared container with
  the containing app; sending keystrokes and data over the network; **"Ability to use the
  `UIPasteboard` class"**; **"Ability to play audio, including keyboard clicks using the
  `playInputClick` method"**; iCloud; Game Center and In-App Purchase through the containing
  app; and working with managed apps under MDM. Both quotes are exact as read.
- **`UIPasteboard.general` says nothing about extensions or restrictions**,
  `UIImpactFeedbackGenerator` says nothing about keyboards or Full Access, and
  `UIPasteboard.h` carries no such note. **No Apple text found anywhere names haptic
  feedback as an open-access capability** — `playInputClick` is sound, and the other list's
  "No access to microphone and speaker" is the same claim about sound.

**Read the prose, not the table.** The table is the page a search returns and it is the one
missing the entry; the archived guide's paragraph is the one that answers. Recorded because
the next reader will read the table first, as this appendix's author did. **The two lists
disagree by omission, so a capability absent from the current page is not a capability Apple
has not documented.** The paragraph was found on 2026-09-07; the text above was read back out of
the saved page.

**So the flag is the documented fix for the paste offer and a test for the buzz.** For the
pasteboard, Apple's own text says open access is what grants it and the phone behaves as
that text says, so 0.0.27 is doing what the guide prescribes. For haptics nothing is
documented in either direction, and this appendix is written before that half is known so
that the answer cannot be read backwards into it. If the buzz appears with Full Access on,
the permission was the common factor. If it does not, the flag bought nothing for haptics and
that is a finding rather than a failure, and `PRIVACY.md` and the app's own Full Access text
change again.

**Note what this does to A.41 and A.48.** They measured `UIPasteboard` working from the
extension without Full Access, on the simulator. Apple's text says the class is an open-access
capability and the phone withholds the paste offer without it. Those are consistent with
each other and inconsistent only with the simulator, where the pasteboard is the second of
the three unenforced capabilities counted above.

**The tally on that guide stands at two contradictions and one confirmation**, so it is
evidence rather than an answer: A.46 contradicted it on the shared container and A.41 on the
pasteboard, both on the simulator only, and A.50 confirmed the absence of the switch.

**The decision.** On 2026-09-07 the full access wiring was judged necessary so that haptics can
function outside the app. The flag was put as a test rather than as a fix.


### A.54 — the letter face is narrower on stock, and it is not a weight or a size

**A visual report, and the first measurement of anything about the glyphs themselves.**
On 2026-09-07 the font and typeface were noticed to be slightly wrong against stock, by eye, on a
430pt phone. A.32 and A.42 measured the *size* of what is
drawn on a cap and never the shape of it, so this is a dimension that was never checked rather
than a regression.

**Method.** Both keyboards captured in Contacts' search field on the same iPhone 17 Pro
simulator at 402pt, iOS 26.5, light, @3x, in both shift states, on 2026-09-07. Stock
reached through the globe key's keyboard list, so the two captures differ in nothing but which
extension drew them. Every glyph on the letters plane measured with `tools/ink.swift`, which
boxes the pixels below the midpoint of a box's own luminance range and counts them. Widths and
heights are the ink bounding box in device pixels; `ink` is the count of pixels inside it.

**The heights all match, so this is not the size.** 24 of 26 capitals and 21 of 26 minuscules
land on the same ink height to the pixel, and the five exceptions are one pixel on an ascender
or a descender. A.32's 21.75pt and 25pt are still right at 402pt.

**The widths and the ink do not, and they go opposite ways in the two shift states.**

    capitals     stock     ours    ours/stock          minuscules   stock    ours   ours/stock
    I stem      7x46      5x46      w 0.714            l stem      6x53     6x53     w 1.000
    O           37x48     43x48     w 1.162            o           33x40    35x40    w 1.061
    C           35x48     39x48     w 1.114            c           30x40    34x40    w 1.133
    G           35x48     40x48     w 1.143            e           32x40    34x40    w 1.062
    Q           37x52     42x52     w 1.135            b           32x54    35x54    w 1.094
    L ink        447       385      ink 0.861          h ink        637      717     ink 1.126
    H ink        776       676      ink 0.871          u ink        543      611     ink 1.125
    V ink        568       502      ink 0.884          i ink        276      313     ink 1.134

**Capitals: ours carries less ink than stock in 22 of 26, median 0.94.** **Minuscules: ours
carries more, in 21 of 26, median 1.06.** The full 26-by-two table is in the session record;
the eight rows above are the extremes and the two stems.

**`I` and `l` are the two clean numbers, because both are solid rectangles.** Stock draws `I`
7px wide and `l` 6px wide. Ours draws them 5px and 6px. One font at one weight puts a stem in
proportion to its point size, so ours going 6px at 25pt and 5px at 21.75pt is what a single
face does and stock going 6px then **7px** at the smaller size is not.

**It is not a weight, and this is the part that rules out the obvious fix.** `tools/fontprobe.swift`
renders a glyph in each system weight and measures the same way. At 21.75pt the system font
draws `O` 43px wide in regular, 44 in medium, 44 in semibold and 42 in light. **Stock's is 37.**
No weight of the system font is narrower than 42, so stock's capital is not the system font
made lighter or heavier; it is a narrower face. Ours at 43 is the system font at regular, which
is what `KeyboardView` asks for.

**The face is SF Compact. Stock's keyboard is not set in the system font at all.**

Found by sweeping every face in every font file the iOS 26.5 runtime ships — 264 files, 332
faces — against two ratios a screenshot can measure without knowing a point size: the capital
`O`'s width over the capital `E`'s cap height, and the capital `I`'s stem over the same. Stock
measures 0.804 and 0.152. Nothing in the system font's family comes near: it sits at 0.935 and
0.109 and no weight or width axis setting moves it there. `.SFCompact-Regular` measures 0.802
and 0.148.

**Then confirmed by fitting all ten glyphs at once rather than the two that found it**, with
`tools/facematch.swift`, which steps a face's point size and scores the total pixel error in
width and height across a whole set:

    plane        face                    size      total error   exact
    capitals     .SFCompact-Regular      22.55pt   2px over 10   8 of 10
    capitals     .SFCompact-RegularG2    22.50pt   2px over 10   8 of 10
    capitals     .Keycaps-Keys           20.65pt   12px          5 of 10
    capitals     .PhoneKeyCaps           21.25pt   39px          0 of 10
    minuscules   .SFCompact-LightG2      24.90pt   3px over 10   7 of 10
    minuscules   .SFCompact-Regular      24.35pt   6px over 10   6 of 10

**The head to head, because a winner needs a runner-up.** Scoring every face in `SFUI.ttf`,
which is the system font's own file, the best it manages on the capitals is 11 pixels of error
and 4 of 10 exact. SF Compact's 2 pixels and 8 of 10 is not a close call.

At 22.50pt `.SFCompact-RegularG2` matches stock's `A`, `E`, `I`, `M`, `N`, `O`, `S`, `T` and `W`
to the pixel and misses `L` by one. **Two pixels of total error across ten glyphs, where the
face this keyboard uses is six pixels out on `O` alone.**

**The keycap fonts are a real thing and are not the answer, which is worth recording because
they look like it.** The runtime ships `Keycaps.ttc` (`.Keycaps-Keys`, `.KeycapsA-Keys`,
`.KeycapsB-Keys`, `.Keycaps-Popups`), `KeycapsPad.ttc` and `PhoneKeyCaps.ttf` under
`System/Library/Fonts/CoreUI`. A keyboard-specific face in the keyboard's own runtime is the
obvious candidate and every one of them scores worse than SF Compact by a factor of six.

**What is pinned and what is not.** The family is pinned: SF Compact rather than SF Pro, on
both planes, by a margin no other face in the runtime approaches. **The weight and the optical
grade are not** — `.SFCompact-Regular`, `-RegularG1`, `-RegularG2`, `-LightG2` and `-ThinG4` all
score within a pixel or two of each other, which is the resolution of an offline rasteriser and
not of the difference between them. **The point sizes are approximate for the same reason**:
about 22.5pt for capitals against the 21.75pt this keyboard uses, and about 24.7pt for
minuscules against 25pt. A.32 fitted those two numbers by matching ink in the simulator and
they are correct for the face A.32 assumed.

**This subsumes A.42's optical-size hypothesis rather than confirming it.** A.42 guessed that
`/`, `:`, `.`, `,` and `#+=` each missed by their own amount because of an optical size. The
answer is a different family, which is why no single size covered them: `/` wanting smaller and
`:` wanting larger is what fitting one face's numbers to another face's glyphs looks like.
**Re-measure those five against SF Compact before treating them as open.**

**That was done on 2026-09-08 and this paragraph was wrong.** A.70 has the measurement: against
SF Compact the four single characters still want four different sizes spanning 20pt to 25pt, so
the face does not explain the spread — and `#+=` is not a size question at all, because stock's
number sign is upright where SF's is slanted. The prediction is left standing here rather than
edited out, because a wrong prediction recorded beside the measurement that overturned it is
worth more than a tidy appendix.

**Nothing is changed on the strength of this, and the reason is now a question rather than
caution.** iOS offers an app no public route to SF Compact: `UIFont.systemFont` never returns
it, and `UIFontDescriptor.SystemDesign` has `.default`, `.rounded`, `.serif` and `.monospaced`
and no compact. The routes that exist are the private face name and bundling Apple's font file,
and the second is out under the same rule that governs FUTO — nothing from another
product goes into this one. **So "match stock's typeface" may not be a thing this keyboard is
allowed to do**, and that is the project owner's call and not an implementation detail.

**Not measured:** any of it at 430pt, which is where the report came from — **measured on
2026-09-08 in A.71, and it holds**; any of it in dark appearance; the preview letters, which A.32
sizes separately and A.70 has since fitted; the numbers and symbols planes, whose own open
questions are in A.42.

**Reproducing it.** `tools/ink.swift`, `tools/sxs.swift`, `tools/fontprobe.swift` and
`tools/facematch.swift` are in the repository for this reason. A.42 measured with a `gdark` that
lives nowhere, so its numbers cannot be re-taken by anyone who did not have that session's
shell. The captures these numbers came from did not survive a restart and were retaken from
scratch on the second pass; both passes produced the same figures to the pixel, which is the
only reason this appendix quotes them as one set.

**One trap in the instrument, because it wastes an hour.** `CTFontCreateWithName` refuses a
dot-prefixed system font name, substitutes Times New Roman, and says so only in a log line that
scrolls past. Every candidate then measures identically and the sweep looks like it ran.
`tools/facematch.swift` goes through `CTFontManagerCreateFontDescriptorsFromURL` and the file on
disk instead, which is the same shape of trap as the `-only-testing` filter and the `grep -a`
one in `AGENTS.md`: the tool answers, and the answer is not to the question asked.

### A.55 — the long-press alternates are Apple's own data, and reading them beats measuring them

**The open question is which letters offer alternates and what they are.** That was being
answered by long-pressing every key on a simulator and reading screenshots — 26 letters plus the
punctuation planes, and the `#+=` captures were never read before the session that took them
ended. **iOS ships the answer as a property list**, which is the same lesson as A.50's Settings
strings and A.54's font files: the thing being measured through the interface is usually on disk.

    RUNTIME=".../iOS 26.5.simruntime/Contents/Resources/RuntimeRoot"
    plutil -p "$RUNTIME/System/Library/TextInput/TextInput_en.bundle/Keyboard-en.plist"
    plutil -p "$RUNTIME/System/Library/TextInput/TextInput_en.bundle/Keyboard-en_US.plist"

**Eighteen of the twenty-six letters have alternates and eight have none.** The eight are
`b f j m p q v x`. Each entry carries `Keycaps`, `Strings` and a `Direction`; in en every
`Keycaps` equals its `Strings`, so what is drawn and what is inserted are the same string, which
is not something to assume for another language. The base letter is the first element of each
list and is omitted below.

    key   n   alternates                 opens
    a    11   à á â ä ǎ æ ã å ā ă ą      right
    c     4   ç ć č ċ                    right
    d     2   ď ð                        right
    e     9   è é ê ë ě ẽ ē ė ę          right
    g     2   ğ ġ                        right
    h     1   ħ                          right
    i     9   ì í î ï ǐ ĩ ī ı į          left
    k     1   ķ                          left
    l     3   ł ļ ľ                      left
    n     4   ñ ń ņ ň                    left
    o    10   ò ó ô ö ǒ œ ø õ ō ő        left
    r     1   ř                          right
    s     5   ß ş ș ś š                  right
    t     3   ț ť þ                      right
    u    10   ù ú û ü ǔ ũ ū ű ů ų        left
    w     1   ŵ                          right
    y     3   ý ŷ ÿ                      left
    z     3   ź ž ż                      right

**The capitals are a separate entry per letter and carry the same sets uppercased.** They are
listed in the file rather than derived, so a build that upper-cases the lowercase list would be
guessing at something the data states.

**`Direction` is per key and it is not decorative.** `a` opens right and `i` opens left, and the
letters that open left are exactly the ones far enough right on the row that a right-opening
strip would leave the screen: `i o u` on the top row, `k l` on the home row, `n` and `y`. **So
direction is a function of where the key sits, and a keyboard that hardcodes one direction is
wrong on half the alphabet.**

**en_US adds two keys that are not letters**, from `Keyboard-en_US.plist`: `$` offers `¢`, and
the top-level-domain key offers `.com .net .edu .org .us` opening left. The same file names
`€ £ ¥` as the alternate currency signs.

**Not found: the punctuation alternates**, which is the half this does not answer. `Keyboard-en.plist`
carries no entry for `-`, `"`, `'`, `?`, `!`, `%` or `.`, and neither `TextInputUI` nor `UIKit`
carries the strings. `TextInputUI.framework/KBLayouts_iPhone.dat` is the likely home — it is a
2.5MB container with one `bplist00` header at offset 269 — but carving from that offset and
parsing it fails as an invalid file, so the container is not a plain property list and was not
unpacked. **That is a gap and not a dead end**: the file has not been decoded, and the
screenshot route that measured the `123` plane once still works.

**A capture taken 2026-09-07 on the iPhone 17 Pro at 402pt, stock
keyboard, Contacts' search field, four keys.** Every count and every set matches the plist
exactly, and so does every direction. What does not match is the layout when a key runs out of
room, which is a thing the plist cannot say.

- **`a`, opening right, eleven alternates.** The strip reads `a à á â ä ǎ æ ã å ā ă ą` left to
  right, base first: the plist order, laid out in the stated direction, complete and in order.
- **`y`, opening left, three alternates.** The strip reads `ÿ ŷ ý y`, base at the right. Read
  outward from the base it is `ý ŷ ÿ`, the plist order running leftward. The mirror of `a`.
- **`o`, opening left, ten alternates, and the key is ninth of ten on its row.** Nine cells fit
  to the left and there are ten alternates, so one lands on the other side of the base. The
  strip reads `ő ō õ ø œ ǒ ö ó ò o ô`.
- **`i`, opening left, nine alternates, key eighth of ten.** Seven cells to the left, two
  alternates over. The strip reads `į ı ī ĩ ï í ì i î ǐ`.

**Which alternates spill to the other side is not a rule this has derived, and it is not the
tail.** Numbering the plist's alternates from one, `i` puts 1, 2, 4, 6, 7, 8 and 9 leftward from
the base and puts **3 and 5** on the right. `o` puts **3** on the right and the rest left. Two
observations, both spilling the third and one of them also the fifth, is a pattern and not a
rule, and it is written here as what was seen rather than as what it means. **The glyphs
involved — `î ǐ ï ĩ` on one key — are not distinguishable in a full-screen screenshot**; these
readings come from crops magnified four times, which is what it takes.

**What this still does not establish.** Anything about the other fourteen letters, the capitals,
or any key on the punctuation planes. The four above were chosen as one right-opening key, one
left-opening key with room, and two left-opening keys without it.

### A.56 — stock's alternates card, light appearance

**A.55 read the alternates out of Apple's own file; this measures the card they are drawn in.**
Conditions: iPhone 17 Pro simulator, iOS 26.5, 402pt at
3x so 1206px wide, **light appearance**, the stock English keyboard held in Contacts' search
field, 2026-09-07. The captures are kept rather than described, in
a captures folder outside the repository, as `light-a.png`, `light-o.png` and
`light-y.png`, so the next person checks rather than trusts.

**Every number below is off `light-a.png`, which is the `a` key held.** Two of the three
captures cannot be measured the same way and the reason is in the last paragraph.

    property                         device px at 3x        points
    card fill                        #FFFFFF
    plate behind it                  #E2E4E8
    left edge                        x 13.43                4.48 in from the screen edge
    right edge                       x 1198.50              2.50 in from the screen edge
    width                            1185.07                395.02
    top edge                         y 1716.36
    bottom edge                      y 1919.64
    height                           203.28                 67.76
    gap under the card to the keys   15                     5.00
    padding inside each end          29                     9.67
    cell pitch                       93.93                  31.31
    highlight                        x 44..136, y 1747..1889   31.00 x 47.67
    highlight inset, top and bottom  30.6                   10.20
    highlight colour                 #0088FF
    corner                           continuous, r = 32     10.67
    glyph face and size              SF Compact, 21.60pt
    glyph x-height                   35                     11.67

**Against the key column, which is the comparison that matters, since the card is drawn over
it.** Measured in the same capture, on the home row directly below: key cap 100 to 101px wide,
pitch 118.4px, cap glyph x-height 40px, and the `a` cap's ink 30 by 40px. So **the card's cell
is 0.79 of a key's pitch and its glyph is 0.875 of a key cap's x-height** — the card is denser
and smaller than the keyboard under it, in both axes, and neither ratio is a round number.

**The corner is continuous curvature and not a circular arc, and that was settled by rendering
candidates rather than by fitting a curve to the profile.** `tools/corner.swift` reads the
sub-pixel position at which the fill begins on each scanline, by interpolating the luminance
across the one step that crosses halfway — a flood fill answers in whole pixels and its
tolerance, not the image, decides where the edge is. `tools/cornercurve.swift` then draws a
`CALayer` with a chosen `cornerRadius` and `cornerCurve` on the same plate colour, and each
candidate is read by the same instrument and scored against stock's profile scanline by
scanline. Comparing two measurements rather than two fitted radii is what makes the
instrument's own bias cancel, and it has one: it misses the shallow tail where the curve
leaves the straight edge.

    candidate                    total error over 30 scanlines   worst line
    continuous  r = 32.00px      7.81px                          1.38px
    continuous  r = 31.75px      8.06px                          1.63px
    continuous  r = 32.25px      8.99px                          1.18px
    continuous  r = 31.50px      9.67px                          1.84px
    circular    r = 32.00px     12.34px                          2.89px

**Continuous beats circular at every radius tried, from 27px to 46px.** The instrument was
checked against a shape whose answer was known first — a `CGPath` circular corner of exactly
34px — and it picked circular 34px and 33px as its two best, ahead of every continuous
candidate. So it resolves the curve family, and it resolves the radius to about a pixel, which
is why the answer is 32px rather than 32.00px.

**There is no shadow.** A card floating over the keys would darken the plate beside it, and the
plate does not darken: at row 1800 the twelve pixels left of the card are `#E2E4E8`, at column
600 the thirteen pixels below it are `#E2E4E8`, and the plate 100px away in the same row is
`#E2E4E8`. Between the fill and the plate there are two pixels of ramp, `#E8EAEE` then
`#E5E7EB`, which is the anti-aliasing of the edge and is the same on all four sides. Measured
at 8 bits per channel: a shadow fainter than one unit would not show.

**The `y` card cannot be measured in this host, and that is a property of the host rather than
of the card.** Contacts' no-results view is white, the card is `#FFFFFF`, and where the card
rises above the keyboard plate the two touch, so a flood fill runs straight out of one into the
other and every boundary reading is the union of both shapes. The `a` card sits entirely over
the plate and is measurable. **A different host is what this needs**, not a different tool.

**Superseded in one number, and the number matters: A.72.** Every horizontal reading here is off
`a`, which is the one card on the row whose cells do not fit and are squeezed to make them. The
cell pitch above, and the "0.79 of a key's pitch" derived from it, are properties of that
squeeze. An unsqueezed cell is 113px at 402pt, or 0.955 of a key's pitch. Everything else in
this appendix was measured again in A.72 and held.

**What is not measured, stated rather than implied.** Dark appearance: **not started**, none of
it — **done in A.72**. The highlight's own corner radius — **also A.72**. The glyph face's
optical size, which the fit cannot separate — `.SFCompact-LightG3` at 21.60pt matched all ten
glyphs exactly, and `.SFCompact-LightG4` at 21.55pt and `.SFCompact-RegularG1` at 21.55pt were
each one pixel off over the whole set, so the size is 21.6pt and the variant is not decided by
this measurement. And **A.55's spill question is not resolved**: it wanted more keys in front of
it, and the only card this host lets us measure is `a`, whose eleven alternates all open one way
and none of which spills.

### A.57 — a `UIPasteControl` is drawn by another process: our clip reaches it, nothing else does

**One fact holds the whole appendix together and it is worth reading before the tables.**
The control's content is drawn by another process and composited by the render server. Our
clip is applied to it; our colours, our alpha and our blend modes are not. That is why
`baseBackgroundColor = .clear` draws an opaque rectangle, why two different colours at two
different alphas come out as the same grey, and why a compositing filter that should erase
the fill does nothing — three results that look like three separate limits on
`UIPasteControl` and are one fact about where the process boundary sits. Everything below
is the evidence for it.

Taken twice on 2026-09-07 on the iPhone 17 Pro simulator, iOS 26.5, 402pt @3x, with
`hello there` on the pasteboard so the paste offer is on screen. Read with `tools/scan` on
the row through the control above its glyph.

**First in the container app's *Moving the cursor* screen**, where the plate behind the
control is this project's own opaque `plateColor`, dark appearance. That is the wrong place
and the table is kept with its location rather than replaced, because the pair is the
finding: the same control measures the same in both, which is what makes the conclusion a
property of `UIPasteControl` rather than of where it was read.

The offer was asked to be drawn as text rather than as a key or a container: full colour
text, not grey.
The question that answers is whether the control can be told not to paint. It
cannot.

    baseBackgroundColor                    what the control drew
    UIColor.clear                          #000000, an opaque rounded rectangle
    UIColor(white: 1, alpha: 0)            #959595
    capMaterial dark, #AFAFAF at 25%       #959595
    capColor dark, #404041 opaque          #404041
    plateColor dark, #1B1B1D opaque        #1B1B1D

**Three things follow and only the last one is a choice.**

- **`.clear` is not "do not paint".** It is drawn as opaque black, with the glyph and the
  word on top of it, in both appearances. So there is no arrangement where a view behind
  the control supplies the paint and the control supplies only its glyph.
- **Alpha reaches nothing, and the fallback is not a function of the colour.** Two
  different colours at two different alphas — white at 0, `#AFAFAF` at 0.25 — came out as
  the same `#959595`, which is neither of them and is not the plate behind them either.
  An opaque colour is drawn exactly.
- **So the fill can only be given one opaque colour**, and the nearest thing to no
  container is the colour of what is behind it. That is `plateColor`, and it is what
  `makePasteControl` sets.

**Every number above was read in the container app, which is the wrong place, and the
whole table was taken again in a host.** That became a standing rule the same evening, stated in
AGENTS.md as "Verification happens in a host app, not in the container app", because the
container app paints its own opaque plate and is the one place a fill matched to
`plateColor` is guaranteed to look right. The retake was in Messages, on the iMessage field,
with the extension running, same device and same day:

    baseBackgroundColor                    light, host plate #E1E3E6   dark, host plate #171717
    UIColor.clear                          #000000                     not retaken
    capMaterial (#FFFFFF / 25% #AFAFAF)    #FFFFFF, opaque by design   #949493
    plateColor (#DFE0E6 / #1B1B1D)         #DFE0E6                     #1B1C1D

**The conclusion survives the move and is now a claim about a host.** `.clear` is an opaque
black rounded rectangle in Messages exactly as it is in the container app. The 25% wash
drew `#949493` over a `#171717` backdrop in Messages against `#959595` over a `#1B1B1D`
backdrop in the container app — two different backdrops, the same answer to within 1/255,
which is what "the alpha reaches nothing" means measured rather than inferred. It is a grey
lozenge in Messages, and it is the thing that was reported.

**What the move did change is the size of the gap, and it is visible.** In Messages the fill
sits 4/255 from the backdrop in dark and 2/255 in light, and in both crops the rectangle can
be made out. The extension paints its own plate `.clear`, so what is behind the control is
the host's backdrop: `#1B1B1D` under Safari, `#171717` under Contacts, Settings and now
Messages (A.11 and here). `plateColor`'s dark value is Safari's, which is the minority of
the four hosts measured.

**So there is a conflict rather than a setting to tune.** The control was wanted transparent,
on 2026-09-07, and nothing in
`UIPasteControl.Configuration` can be.

**The next question was whether it could be keyed out from outside, with a visual mask or
color keying. Both were tried in Messages the same night, and they answer
differently.**

*Colour keying does not reach it.* `compositingFilter` was set to `"multiplyBlendMode"`
over a white fill in light, and to `"screenBlendMode"` over a black fill in dark — each of
which is a no-op against its own colour, so the rectangle should have vanished. It did not.
The control drew a plain white rectangle in light and a plain black one in dark, and the
pixels were identical whether the filter was set on the control's own layer or on a wrapper
view whose only child was the control. Both captures are with the others.

*Masking does reach it.* A `CAShapeLayer` mask on that same wrapper, deliberately a circle
in the wrong place, clipped the control: the word `Paste` is cut off mid-glyph and the fill
is a disc. **So the render server applies our clip to the control's content and ignores our
blend**, which is one fact about where the boundary is rather than two unrelated results.

**What that leaves is a question for the project owner rather than an implementation.** A mask shaped to
the glyph and the word would key the fill out, and this project does not own the shape:
either it is derived by rendering the same symbol and string at the same metrics and hoping
they agree, or the control is masked away entirely and the glyph and word are drawn by this
keyboard over an invisible control that still takes the tap. The second is the one that
gives exactly what was asked for, and it means deliberately hiding a system control that iOS
supplies precisely so a person can see what they are tapping. **That is a decision about
what this keyboard is allowed to do and not a detail**, and nothing was built on it.

Matching the fill to a particular host's backdrop is the other route and it is the same kind
of decision: it would be choosing which host to look right in. Neither is decided here.

**What was tried before this and did not work**, recorded because the measurements above
came out of it: a cap-shaped view painted with `capMaterial` behind the control, with the
control's own background clear, so that the offer would wash over a host's backdrop the way
every other cap does. The first row of the table is why it cannot: the control paints over
the view rather than through it.

Nothing here changes what the control is for. A.48 is still the reason it exists: a tap on
a control iOS supplied is the user intent iOS is looking for, and a cap this project draws
is not.

### A.58 — Apple's own settings pages, counted rather than remembered

**The question was how a grouped settings page puts several related groups under one
heading, each with its own explanatory text.** Three versions of the container app's front
page had been designed from reasoning about what looks coherent, and all three were
corrected. The last correction pointed at the API docs for SwiftUI and the guides for settings
and form pages.
Two sources answered it, both on disk.

**`Section` takes one header and one footer, and no more.** Read out of the SwiftUI
interface in the iOS 26.5 SDK:

    SDK=$(xcrun --sdk iphoneos --show-sdk-path)
    grep -n 'extension SwiftUI.Section ' \
      "$SDK/System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/arm64e-apple-ios.swiftinterface"

Every initializer is one of `content:`, `content:header:`, `content:footer:` or
`content:header:footer:`. The documentation's own discussion says the same thing in a
sentence: "You can also provide headers and footers for each section." So several
explanations under one subject need several sections; there is no per-row footer and no
second footer.

**Apple never puts explanatory prose in a row.** Counted across the 72 preference plists
under `System/Library/PreferenceBundles` in the iOS 26.5 runtime:

    cell type            count
    PSGroupCell            270
    PSSwitchCell           168
    PSLinkListCell         123
    PSListItemCell          38
    PSButtonCell            31
    PSLinkCell              25
    PSSliderCell            13
    PSDefaultCell            7
    PSTitleValueCell         2
    PSEditTextCell           1
    PSTextViewTableCell      1
    PSStaticTextCell         0

**Zero static text cells, and more groups than switches.** Every sentence of explanation on
an Apple settings page is a group's `footerText`, including the ones that tell you to go
somewhere else in Settings. The ratio is the other half of it: 270 groups across 72 pages is
close to four per page, so a group is a cheap thing that exists to carry one explanation
rather than a heavy divider to be rationed.

**A heading over several groups is a labelled group followed by unlabelled ones.**
`HearingSettings.bundle/HearingAidSettings.plist` is the clearest: `AvailableAidsHeading`
with `HearingAidFooterText`, then three groups with no label and their own footers.
`VoiceControlSettings.bundle/CommandAndControlSettings.plist` runs three unlabelled groups
with three different footers in a row.

**What the container app does with it.** Setup is one `Section` carrying the header and the
installation row, then two more with no header: Full Access, and the way into Settings. The
globe sentence and both written Settings paths went back into footers, because they are
explanations and a step being actionable does not make it a row. That reverses a rule this
project wrote down on 2026-09-07 — "steps somebody has to follow are rows" — which was ours
and which produced a card with grey prose sandwiched between two status rows.

### A.59 — a `UIPasteControl` that is not seen does not paste silently

**A.48 measured that a paste through `UIPasteControl` raises no alert. That is paid for by
the control being visible, and this is the measurement that says so.** It matters because
The request to draw the offer as text with no container came up four times, and the way to
do that is to mask the control away and draw the glyph and the word ourselves over it. The
mask works. The paste stops being silent.

One build, one line changed between runs, tapping the offer in the iMessage field on an
iPhone 17 Pro simulator at 402pt, dark, iOS 26.5, with `ZEBRA` on the pasteboard:

    what was done to the control        what happened on the tap
    control.layer.mask = CAShapeLayer() iOS raised "Do you want to allow this?", with
                                        Allow Paste and Don't Allow Paste; nothing was
                                        pasted until a choice was made
    control.alpha = 0                   the same alert
    neither                             `ZEBRA` went into the field, no alert

Captures: `mask-dark.png` is the masked offer as it draws, which is exactly what was asked
for — no container, glyph and word at full label colour on the bare host backdrop.
`mask-tap.png` is the alert. `nomask-tap.png` is the silent paste. All three are outside the
history, under `build/captures/`, because `build/` is ignored.

**So transparency is not a configuration nobody had found. It is a trade the system does not
offer**, and the two ends of it are: invisible, at the cost of an allow-paste alert per
extension launch that only Paste from Other Apps set to Allow silences; or the plate-coloured
fill, and no alert ever. The choice was put to the project owner, who declined the mask. The mask came out and the
fill shipped in 0.0.30.

**The decision was reversed the same night, with the trade in front of the owner: the mask went
back in.** So the mask is in from 0.0.31 and the alert is
a deliberate cost rather than a defect. Both readings above still stand; what changed is
which end of the trade this project takes. **The measurement is what this appendix is for** —
it is not a case against the mask, and nobody needs to re-take it in either direction.

**What the alert costs a person, and where they are told.** One "Do you want to allow this?"
per extension launch in each host, silenced permanently by Settings, Apps, BoreKey, Paste
from Other Apps set to Allow, which A.41 measured. The container app's Setup section carries
that path in a footer, and with the mask in that row is the only place a person is told how
to stop the alert.

**One consequence beyond the look.** Nothing of ours may cover the control while it is
unmasked, so the preview state of `PasteOffer` was drawn beside it rather than on it. With
the mask in, our own label is what draws, and the preview goes in that label.

**What the alert actually does, measured on the masked build in Messages on 2026-09-08,
both appearances, iPhone 17 Pro simulator, iOS 26.5.** This is the path a person hits and it
had not been watched end to end before:

    Allow Paste            the clipboard text goes into the field. `ZEBRA` in light,
                           `PAPAYA` in dark. The offer stays on screen.
    tap again, same item   no alert at all; the text goes in again. Survives terminating
                           and relaunching the host, so the decision is not per launch.
    new item copied        the alert comes back. So iOS is asking per pasteboard item and
                           not per extension launch, which narrows what A.41 recorded.
    Don't Allow Paste      nothing is pasted and the field is untouched. The offer stays
                           on screen and the next tap raises the alert again.

**So there is no dead state**: refusing once does not leave an offer that silently fails
afterwards, which was the failure worth checking before users found it. What is still
unmeasured is what `UIPasteboard.general.string` returns after a refusal, which is A.41's
open question and is a different path from this one.

**Which of those four rows were watched, and which is a derivation.** All four taps were
made and all four outcomes read off the screen, so the *observations* are watched. The
sentence "iOS is asking per pasteboard item and not per extension launch" is a derivation
from two of them — the silent second tap surviving a terminate-and-relaunch of Messages, and
the alert returning when a new item was copied — and it is the only inference in this
appendix. What was not varied: the source app, which was `CoreSimulatorBridge` every time
because the pasteboard was set with `simctl pbcopy`; the host, which was Messages every
time; and the device, all of it being a simulator. Apple documents none of this behaviour,
which is why it is written down at this length rather than cited. **That unvaried list stays
here permanently**, including after somebody varies one of them: the record's job is to say
what the original measurement did and did not cover.

**This does not explain what the owner sees, and must not be read as though it does.** The
report of 2026-09-07 was that the prompt varies by app, time and count, and every
measurement in this appendix holds the app and the source app constant and was taken inside
one sitting. So the reported experience and this finding are not established to be the same
phenomenon; that question is still open.

### A.60 — a transposition is one edit, and the six commonest swaps now reach

**`Tuning.maxEdits` is 1, and a swap used to cost two.** Under a model with only omission
and insertion a transposition is one of each, so it sat exactly one edit outside what the
beam search could express, and `MisspellingTests` recorded that as a defect on 2026-09-06:
`recieve` gave `revive`, `freind` gave `frond`, `teh` gave `eh`.

**Real typing is the evidence for fixing it.** On 2026-09-08 a message typed on this keyboard
produced typos such as `keybaors`, `sxtion`, `ahousl`, `swodtuic`, `chekcing` and `feedbakc`,
which are transpositions or a transposition plus something else.

**It is its own transition rather than a raised budget.** `Tuning.maxEdits = 2` would admit
every two-edit candidate in a 75,646 word lexicon to pay for one shape of slip;
`transpositionPenalty` prices one specific operation at one edit. The two taps still pay
their own distance costs, so a swap of two keys far apart is still expensive and only the
reordering is discounted. The penalty is 1.5, the same as a dropped tap, and nothing has
measured a better number.

**Measured on 2026-09-08 at the reference width**, ranks of the wanted word:

    typed      wanted     before   after
    recieve    receive    absent   0
    beleive    believe    absent   0
    freind     friend     absent   0
    wierd      weird      absent   0
    teh        the        absent   2
    hte        the        absent   2

`teh` and `hte` land at 2 rather than 0 because three taps is short enough that words which
match with no edit at all win, which is the edit model working rather than failing.

**What it costs, against invariant I11.** One match against the full lexicon, `constellation`
at the reference width, mean of 50, on the iPhone 17 Pro simulator: **2.41 ms before, 2.74 ms
after**, against a bound of 20 ms. The transition adds a neighbourhood-squared inner loop at
each state, which is at most 81 pairs, and the beam bounds the states.

**It does not fix everything the misspelling suite records.** `seperate` still loses to
`desperate`, which is a precision failure rather than a reach failure, and no transposition
transition addresses it.

### A.61 — the paste control's fill, matched to the host rather than to our own plate

**A.59 established that the control has to be drawn. This is what it is drawn in.** Until
0.0.30 it was filled with `plateColor`, which is what this project paints when it paints
anything, and the two are not the same colour as what sits behind the control. Measured in
Messages on 2026-09-08, one `scan` across row 1720 in each appearance, `ZEBRA` on the
pasteboard so the offer was up:

| | host backdrop | `plateColor` | difference |
| --- | --- | --- | --- |
| light | `#E1E3E7` | `#DFE0E6` | 2, 3, 1 |
| dark | `#171717` | `#1B1B1D` | 4, 4, 6 |

So the control read as a faint rectangle in both appearances, and the dark one is the
larger error, and the one the report described.

`Shared/KeyboardView.swift` now carries `pasteControlFill` at `#E1E3E7` / `#171717` and
`configuration.baseBackgroundColor` reads it. **Its own constant rather than a change to
`plateColor`, because the container app paints `plateColor` and would move with it.**

Re-measured after the change, same row, same host, both appearances: the fill reads exactly
the backdrop across the control's whole width, 474..733, and nothing but the label and the
glyph is above the backdrop. Tapping it put `ZEBRA` in the field with no alert in either
appearance, so the silent paste A.59 measured is intact.

**This is a decision about which host it disappears in, not a fix.** A.11 records dark host
backdrops of `#171717` under Messages, Contacts and Settings and `#1B1B1D` under Safari, so
matching the first three means the control shows faintly in Safari. Three hosts against one,
and Messages is where it was reported. A visible rectangle in Safari is this choice rather
than a regression. The choice was made deliberately, with the light half measured here rather
than assumed to follow.

**Nothing draws this in 0.0.31 and the constant stays anyway.** The mask was restored, with the
alert named as its cost, so the control is clipped away again and its fill is set and never seen.
The constant and the two scans above are kept because they are the answer to the question the
next removal of that mask asks immediately, and re-taking them costs a build and two hosts.
0.0.30 build 1 is the one build that shipped with this fill visible.


### A.62 — the emoji key's two renderings are what stock does, measured against stock

**One `smiley` image draws as an outline in light and a filled disc in dark, and it was
recorded as a defect for a day.** It is not one. Stock's own emoji key does exactly the same
thing, which is what nobody had checked: queue item 31 asked why our image renders two ways
and never asked what iOS draws in that slot.

Measured on 2026-09-08 in Messages on an iPhone 17 Pro simulator at 402pt, iOS 26.5, both
keyboards in one sitting with the globe key switching between them so the host, the field
and the geometry are identical. Column 233 of the screenshot, which runs down the middle of
the emoji cap, reading the pixels between the top of the glyph and the bottom:

| | stock | BoreKey |
| --- | --- | --- |
| dark | filled white disc, `#FFFFFF` from y 2293 to 2349, features punched dark | filled white disc, y 2294 to 2353, same |
| light | thin black strokes on a white cap, four crossings | thin black strokes on a white cap, four crossings |

At the disc's widest scanned row, 2310, both are 51px across: stock 208..258, BoreKey
207..257. So the size agrees to a pixel and the placement is within one, and the appearance
flip is the system's rendering of that symbol rather than anything this project does.

Captures under `build/captures/`, outside the history because `build/` is ignored:
`emoji-stock-dark.png`, `emoji-borekey-dark.png`, `emoji-stock-light.png`,
`emoji-borekey-light.png`.

**The transferable part is the shape of the mistake, not the glyph.** The item asked why our
image renders two ways and never asked what iOS draws beside it, and the second question
dissolved the first. That is the same shape as A.54, where the typeface answer was a font
file nobody had thought to open, and as A.41, where it was a Settings row nobody had opened.
Three times now the expensive question has had a cheap one sitting next to it.

**The reason this took two attempts is worth keeping.** The first, on 2026-09-07, pressed the
globe while Messages was not frontmost and captured the home screen, and the finding sat
open overnight on that. The stock keyboard is one tap away in the host that was already open;
what it draws was always capturable, and a day was spent reasoning about a rendering that
could be photographed. Same shape as the rule in `AGENTS.md` about looking for the
file before measuring the interface: look for the thing that already answers it.


### A.63 — two readings that are worth the same never tied, so no tie-break ever ran

**Every tie-break rule in the ranker was unreachable, and it was found by asking why one
word lost to another.** Queue item 25 recorded that typing `seperate` offers `desperate`
before `separate`, and called it a precision failure of the cost model. It is not. The cost
model has them equal and the comparator disagreed.

Measured 2026-09-08 at 430pt against the bundled list, printing `%.17g` rather than the
`%.3f` the earlier table was read at:

    desperate   2.4999999999999996   1 edit
    separate    2.5                  0 edits
    serrate     2.5000000000000004   1 edit

Those are one number in the model. A cost is a sum of tap distances and penalties added in
whatever order the search reached the word, so mathematical equality survives as bit patterns
a few ulps apart, and `a.cost != b.cost` was true for all three. Everything below that line in
`ranked` — plain words before contractions, alphabetical order for determinism — had never
run on any pair of genuinely equal readings.

**Two changes, and the first is the one that matters.** `Tuning.costResolution` is 1e-6 and
`Tuning.rankedCost(_:)` puts a cost on that grid before it is compared, so equal readings tie.
Rounding to a grid rather than comparing within a tolerance, because a tolerance is not
transitive and a non-transitive comparator is something Swift's sort may trap on. Then the
first tie-break is the edit count: at equal cost the reading that supposed less about what
happened goes first, so a word that explains every tap beats one that has to suppose a letter
was dropped.

`seperate` now offers `separate` first. Nothing else moved: 192 tests pass, and the split
beam's own pruning sort was changed the same way because it compares costs for the same
reason and had the same defect.

**What this says about the earlier measurement.** The table in queue item 25 was taken at
three decimal places, which is where three distinct numbers became one and a comparator
defect became a cost-model defect. The instrument rounded and the reading looked like a
finding. Same family as the instruments in `AGENTS.md` that "report success while
measuring nothing", and worth adding to it: **an instrument that rounds can turn one
kind of defect into another and leave you optimising the wrong thing.**

**The general form, because this is not about one word or one comparator.** Anything that
ranks, sorts, prunes or dedupes on an accumulated float has this failure available to it.
Equality between floats that were summed in different orders is a coincidence rather than a
consequence, so **any branch that runs only on exact equality may never run at all**, and
nothing about it looks broken: the code is there, it reads correctly, a unit test that hands
it two literal equal values passes, and on real input it is dead. Three tie-breaks in this
file's `ranked` had been written, reviewed, documented and shipped without one of them ever
executing on a search result.

**The tell is a tie-break with no observed effect.** If a rule exists to decide between equal
things and nobody can point at a case where it decided something, the first hypothesis is not
that ties are rare — it is that ties are not being detected. Print the values at full width
before believing the rule ran. `%.3f` is what hid this for a day; `%.17g` is what showed it in
one line.

**Where else this project compares accumulated costs.** `ranked` and the split beam's pruning
sort, both fixed here. `relax` compares them too, with `existing <= cost`, and that one is
correct as it stands: it is choosing whether to keep a cheaper path to the same state, where
taking either of two equal paths is right and the cost recorded is the same number either
way. The distinction worth carrying: comparing floats to *choose a winner among equals* needs
the grid, comparing them to *keep the cheaper of two* does not.


### A.64 — the preview read the clipboard on every recompute, and iOS said so every time

**A system banner, "BoreKey pasted from Locally", kept sliding up and down from the top of the
screen while typing.** That banner is iOS reporting that an app read general pasteboard
*contents*, and nothing this project draws.

**One line in the tree reads contents and it is reached from one place.**
`UIPasteboard.general.string` in `SystemClipboard.text`, `Shared/Clipboard.swift`, added
2026-09-08 in `35310b6` and shipped in 0.0.30 and 0.0.31; reached only from the
`.preview` case of `BarRule.content(for:)`. Established by reading the shipped tree rather
than by reasoning: `git grep UIPasteboard 8ffdb9d` gives three lines of code and the rest
comments.

**The defect was frequency, not existence.** `recomputeBarContent()` runs on presentation, on
every keystroke, on every document change and on every tick of the half-second poll, and each
one went through `content(for:)` and read again.

**Reproduced at the shipped commit**, iPhone 17 Pro simulator, Messages, iOS 26.5,
2026-09-08. With the app group's setting forced to `preview` and `ZEBRA` on the pasteboard,
merely putting the keyboard up raised the allow-paste alert before anything was tapped, and
typing kept bringing it back. With the setting at its default the same session raised nothing
across three word boundaries.

**What is measured and what is inferred, kept apart.** The read is measured. That the banner
on a device is this read is an inference: the device has *Paste from Other Apps* at Allow, where iOS
shows a banner instead of the alert, and the simulator is at Ask. The banner itself was not
reproduced here — after answering Allow on the simulator, no banner appeared at all.

**The default was never the problem, which is worth stating because it was suspected.**
`SharedSettings.pasteOffer` returns `.conventional` when unset. Checked against the device as
well as the code: the app group preferences on the simulator are empty and the conventional
offer appears, so nothing had to be set for it. The preview setting had been switched on by the person, not left at its default.

**The fix is two things and both are in `BarRule`.** The contents are read at most once per
distinct clipboard, keyed on `changeCount`, so copying something new still updates the
preview and typing does not re-read. And the latch of A.65 means no read at all after the
first keystroke. `thePreviewReadsTheClipboardOncePerClipboard` and
`typingStopsEveryClipboardReadForTheRestOfThePresentation` assert both against a clipboard
that counts its own reads.

### A.65 — the latch, removed on 2026-09-07, restored on 2026-09-08, and split the same morning

**The same rule, sixteen hours apart, and the second time cost two lines.** The offer is
gone for the rest of a presentation once anything has been typed.

- **Decided**, 2026-09-07: show the offer while the keyboard is present, dropping the
  on-presentation heuristic, and step aside for a word in progress. Shipped that way in 0.0.25
  through 0.0.31.
- **Restored**, 2026-09-08: reading the clipboard on and after every word was found too grating,
  even with Allow enabled.

**Neither ruling was a mistake and the record
should not read as though one was.** The first concerned an offer that vanished when it was not wanted; the second concerns an offer
that comes back at every space, which only shows when typing sentences on a real phone in a real host with the preview on. What sits
between them is A.64: every return of the offer is another look at the clipboard.

**Two lines, because the input was kept.** `TypingState.hasTypedSincePresentation` was
carried unread from the removal to the restoration with a comment saying exactly that, and
the tests that asserted the old behaviour said in their own docstrings that it was a
decision. So the reversal was an edit in one file plus three test rewrites, and nothing in
the controller or the view moved.

**One consequence had been taken as a reading rather than as a requirement, and it was reversed
the same day.** A paste set the same flag, so the offer went after you used it; the argument
written down for that was that the alternative would fork one flag into typed-by-hand and
typed-by-pasting, which is two notions of one thing. The objection was to assuming how users and
their use cases behave, and to presuming those assumptions hold.

**The argument was wrong about the domain, not only about the outcome.** Typing and pasting
are two notions, and the flag read as one only because it had been written as one. There are
two questions asked of it and they want different answers: the dimmed return key wants "has
this field been given anything", where a paste counts (A.13 measured that latch against
stock), and the offer wants "has the user started typing", where it does not. So
`hasTypedSincePresentation` became `KeyboardController.inputSincePresentation`, a
`DocumentInput` option set with `.keys` and `.clipboard`, and `insert(_:from:)` records the
origin at every call with no default. The two readings can no longer disagree because there
is no longer a single verdict for them to disagree about, and a third question gets answered
from the same record rather than by adding a flag.

**What actually made this reachable was that nobody had asked.** The fold was justified by an
argument about code shape standing in for a fact about people, and the tell is in the original
note above: it says the case has not been decided, and then decides it.
`theOfferStandsAfterItHasBeenTaken` asserts the current behaviour and carries all three
directions in its docstring; `aPasteUndimsTheReturnKey` asserts the half that keeps the broad
meaning, so the next narrowing of the offer's latch cannot quietly take the return key with
it.

**`watchesTheClipboard` now takes the state**, so the half-second poll stops when the latch
closes. A rule that latched the offer away while a timer kept reading the pasteboard would be
answering this control's question with a no and behaving like a yes.


### A.66 — a substitution outside the neighbourhood, and what pricing it cost

**The search could not reach a misspelling whose wrong letter is nowhere near the right
one, and now it can.** `definately` for `definitely` is the case: `i`'s neighbourhood is
`i o u j k h`, `a` is not in it, and every other transition in the search models a finger
rather than a spelling. Before this the whole reading list for those ten taps was
`redundant` at cost 14.

`Tuning.substitutionPenalty` is a fourth edit kind: this tap meant a letter the
neighbourhood does not contain, at one edit and a flat price. Only letters outside the
neighbourhood, because the ones inside are already free — that is why `seperate` reaches
`separate` at zero edits — and admitting them here as well would price one reading twice.

**The price was swept rather than argued, at 430pt against the bundled list on 2026-09-08.**
Rank of the wanted word among `readings(limit: 8)`:

| typed → wanted | 1.5 | 2.0 | 2.5 | 3.0 |
| --- | --- | --- | --- | --- |
| `definately` → definitely | 0 | 0 | 0 | 0 |
| `seperate` → separate | 0 | 0 | 0 | 0 |
| `recieve` → receive | 0 | 0 | 0 | 0 |
| `wierd` → weird | 0 | 0 | 0 | 0 |
| `goverment` → government | 0 | 0 | 0 | 0 |
| `thge` → the | 0 | 0 | 0 | 0 |
| `teh` → the | **6** | 2 | 2 | 2 |
| `hte` → the | **6** | 2 | 2 | 2 |
| `goverent` → government | absent | absent | absent | absent |
| `acomodate` → accommodate | absent | absent | absent | absent |

**1.5 is the finding.** Priced level with an omission, a substitution puts `meh`, `tbh`,
`tea` and `tech` in front of `the` for `teh` — the commonest transposition in English losing
to four rare readings of the same three taps. That is what admitting a large claim at a small
price does, and it does not show up as a test failure anywhere: every assertion in the suite
still passed at 1.5.

**From 2.0 to 3.0 the table does not move at all**, so the band is flat and 2.5 is the middle
of it rather than an optimum. Nothing here distinguishes those three, and a later measurement
that does should just take the number.

**Latency, same probe as A.60**, 50 readings of `constellation` at 430pt, after a warm-up:
**2.81 ms before, 3.59 ms after, up 28%**, against invariant I11's ceiling of 50 ms. That is
the most expensive edit kind in the search and it should be: it relaxes over every child of
the current node that the neighbourhood does not already cover, where the neighbourhood
transition relaxes over at most nine.

**What is still out of reach, and it is unchanged by this.** `goverent` and `acomodate` are
two omissions each. A substitution spends the same single edit as everything else, so this
moves the wall rather than removing it; only `Tuning.maxEdits = 2` reaches them, and
`Tuning`'s own comment argues against that in advance. `twoDroppedLettersAreBeyondTheEditBudget`
asserts the wall is still where it was.


### A.67 — iOS answers the first read of a clipboard with nothing, so a cache of that answer is permanent

**Measured in Messages on 2026-09-08, on an iPhone 17 Pro simulator running iOS 26.5.** The
first time an extension asks `UIPasteboard.general.string` for an item, iOS returns `nil` and
puts its "would like to paste" alert on screen. The text is not delivered to that call when
the person allows it; it arrives on a **later** read.

**So a cache keyed on `changeCount` stores the refusal and never asks again.** The probe, read
off the running extension and five more times: `offer=preview typed=false
secure=false hasText=true`, with the strip drawing candidates throughout. Allowing the alert
changed nothing. Dismissing the keyboard and bringing it back changed nothing. Copying a new
item did bring the offer back, because that is the one thing that moves the count. The preview
was unreachable for the clipboard the person actually had.

**The rule that follows: cache successes, ask again after a miss.** `nil` from the pasteboard
is not a fact about the clipboard, it is the absence of an answer, and A.64's read-once cache
had no way to tell those apart. Every consent-gated read has this shape, so the general form
is that **a cache in front of a permission prompt must not remember the denial**, and the tell
is a feature that works only after the state it depends on changes for an unrelated reason.

**The half that is not obvious from the API**, and it was wrong in one build here before it
was right. Gating the preview on `hasText` first cannot work: before consent
`UIPasteboard.general.hasStrings` answers `false` as well, so the rule never reads, never
raises the alert, never gets allowed, and the offer cannot appear at all. **The read has to
come first and `hasText` is the fallback** — the read is what puts the question to the person,
and `hasText` is what keeps the button on screen while they answer it.

**What the strip does now, end to end, measured in Messages.** Copy something and switch to
this keyboard: the alert appears with a plain `Paste` button standing behind it. Allow it and
the label becomes `Paste "QUOKKA"`. Deny it and the button stays, because there is text on the
clipboard and a `UIPasteControl` pastes without this process ever seeing it.

**One instrument note, because it cost most of the delay.** Between 05:14 and 05:36 the device
had switched back to the stock keyboard, and readings taken then were of stock rather than of
this project. The two are alike enough at a glance in a screenshot; the tell is the space bar,
which carries `BoreKey 0.0.31` here and `EN ES` on stock. **Check the mark before believing a
reading**, the same way section 8 says to check the test count before believing a verdict.

### A.68 — a paste is a string in this process before it is text in a field

**Queue item 10 rested on a question nobody had answered: whether a `UIPasteControl` can hand
its payload to this code at all.** The worry, written into the item, was that the control
pastes into the responder without the extension ever seeing the text — which is what makes it
need no permission alert (A.48) — and that link cleaning might therefore only be possible in
the preview state, where the clipboard is read anyway. That would have made cleaning a feature
of one setting rather than of pasting, which is a different feature.

**It is not so, and the shipped path says why.** A `UIPasteControl` does not write into the
field itself. It calls `paste(itemProviders:)` on its target, and
`KeyBoredKeyboard/KeyboardViewController.swift:266` is ours: the providers arrive there, the
string is loaded off one of them, and `KeyboardController.insertPastedText(_:)` is what puts
it in the document. So there is a point in this process where a paste is a `String` and the
field has not been touched yet, and an edit there is an edit to every paste.

**Read from the code rather than reasoned about**, and it is the same path that put `PANGOLIN`
into Messages during the 0.0.32 verification an hour earlier, so it is exercised rather than
merely present. The container app has its own copy of the same handler at
`KeyBored/ContentView.swift:824`.

**What that buys, stated as the boundary it actually is.** Cleaning costs no pasteboard read
and raises no alert, because the text is handed over on the strength of the person tapping a
button iOS drew. It is therefore available with the offer on `conventional`, on `preview`, or
with the preview never allowed — the expensive half of A.67 has nothing to do with it. What it
does **not** reach is a paste the person makes with iOS's own paste gesture in the field,
which never comes near this keyboard.

**The cleaning itself lives in `Shared/LinkCleaner.swift` and the decision to do it lives in
`KeyboardController.insertPastedText(_:)`,** because there are two paste handlers and a rule
placed in both could disagree with itself. `LinkCleaner` is a string in and a string out with
no UIKit in it, which is what lets a table of real URLs be the test.

**Its governing rule is that a link with nothing to remove is never rebuilt**, so it comes back
byte for byte. `URLComponents` is allowed to normalise percent-encoding when it re-serialises,
and a cleaner that quietly renormalised every link it touched would be changing something
nobody asked about, invisibly, in exactly the cases where it was wrong.

**Off by default and no control for it yet.** Three questions decide what the control would
say and all three are open decisions for the project owner: which parameters count as tracking,
whether cleaning is on by default, and what a person sees when a link was changed underneath
them. The proposed list and the doubtful cases are kept apart in the open-questions record.


### A.69 — SF Compact is reachable, and the sizes it needs are not the ones the system font needed

**A.54 named the face and left it there, because iOS gives an app no documented route to SF
Compact and reaching for a private name was a decision rather than an implementation detail.**
The decision to try it was left to the implementer, and taken. This is what it took.

**The route, measured on iOS 26.5 on 2026-09-08.** Ask for the *family* and let the weight be
a trait:

    UIFontDescriptor(fontAttributes: [
      .family: ".AppleSystemUIFontCompact",
      .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.regular],
    ])

That returns `.SFCompact-Regular`. The family carries the whole weight range —
`.AppleSystemUIFontCompact-UltraLight` through `-Black`, with italics — and asking it for a
weight answers with the matching `.SFCompact-` face every time.

**Asking for the face by its own name does not work and fails in the worst available way.**
`UIFont(name: ".SFCompact-Regular", size:)` returns **Times New Roman**, and so do
`.SFCompact-RegularG2`, `.SFCompactDisplay-Regular`, `.SFCompactText-Regular` and `.SFUI-Regular`.
No error, no log line, no `nil`. This is the same substitution `AGENTS.md` records for
`CTFontCreateWithName` and it is why `KeyTypeface` checks the name of what came back rather than
trusting what it asked for: the failure mode of a keyboard built on the unchecked call is every
key drawn in a serif face, with nothing in the build saying why.

**The optical grades are not reachable and it does not matter.** The family answers with
weights, not with grades, so `-RegularG1` and `-RegularG2` cannot be asked for. A.54 measured
all of them within a pixel or two of each other, which is the resolution of the instrument
rather than of the difference.

**The sizes had to be re-fitted live, and A.54's offline numbers were close but not right.**
A.54 fitted 22.55pt for capitals and 24.35pt for minuscules with `tools/facematch.swift`, which
rasterises off-device. Measured against stock on the device, at those sizes every capital came
out exactly one pixel short in height. Stepping the size and re-measuring gives **23.0pt for
capitals and 25.0pt for minuscules**. The minuscule size is the number the system font already
used; the capital moves from 21.75.

**The differential, ours against stock, same device, same field, same appearance.** iPhone 17
Pro simulator at 402pt, Messages' search field, light appearance, ink measured with
`tools/ink.swift`. Capitals at 23.0pt:

    letter   ours     stock    delta
    Q        38x52    37x52    +1 x  0
    W        55x46    55x46     0 x  0
    E        28x46    28x46     0 x  0
    R        32x46    33x46    -1 x  0
    T        34x46    34x46     0 x  0
    Y        36x46    37x46    -1 x  0
    U        35x47    35x47     0 x  0
    I         6x46     7x46    -1 x  0
    O        37x48    37x48     0 x  0
    P        32x46    32x46     0 x  0

**Every height matches exactly and the total width error is four pixels across ten glyphs.**
Six of the ten are exact in both dimensions. Minuscules at 25.0pt:

    letter   ours     stock    delta
    q        33x52    33x52     0 x  0
    w        51x39    51x38     0 x +1
    e        32x40    32x40     0 x  0
    r        18x39    19x39    -1 x  0
    t        19x48    20x48    -1 x  0
    y        34x52    34x51     0 x +1
    u        32x39    31x39    +1 x  0
    i         8x52     8x52     0 x  0
    o        33x40    33x40     0 x  0
    p        33x52    32x52    +1 x  0

Four pixels of width error and two of height, six exact on both.

**What this replaced.** A.54 measured the system font at 21.75pt drawing stock's `O` six pixels
too wide by itself — 43px against stock's 37 — and our capitals carrying less ink than stock's
in 22 of 26 letters while our minuscules carried more in 21 of 26. The whole keyboard is now
within a pixel almost everywhere.

**The titles are deliberately not changed.** `123`, `ABC`, `#+=` and the word on the return key
stay in the system font at the title size, because that size was fitted against stock with that
face and the match was verified — stock's `123` measures 82px by 40px on both phone widths and
this keyboard's measured the same. Changing the face under a verified match would break it, and
nothing has measured what SF Compact's title size would have to be. `KeyTypeface.font(for:ofSize:)`
splits on the same question `KeyboardGeometry.capTextPointSize(for:)` already asks — one
character or several — so a title cannot end up with one face at the other's size.

**Two things were left unmeasured here and both were taken up the same morning in A.70.** The
key preview was still drawing its letter in the system font at sizes A.32 fitted for it, and
A.54 had asked for `/`, `:`, `.`, `,` and `#+=` to be re-measured against SF Compact before
A.42's open question was treated as open. A.70 has both.

**The fallback, and why it is silent.** `KeyTypeface.font(ofSize:)` returns the system font when
the private family stops resolving. A keyboard that refused to draw its letters because a name
changed in a future iOS would be useless; one that draws them in the system font is exactly what
shipped through 0.0.32. The sizes travel with the face — 23.0/25.0 for SF Compact, 21.75/25 for
the system font — so a fallback cannot leave one face drawn at the other's size.

**The instrument note that belongs with this one.** Two of the captures taken for this appendix
were of the stock keyboard rather than of ours, and both were caught by the space bar's mark
before a number came off them. The check is in `AGENTS.md`; this is the first appendix written
after it and it was needed twice in twenty minutes.

**Re-measured at 430pt on 2026-09-08 and it holds.** A.71 has the table: stock's own cap letters
are pixel-identical at the two widths, all twenty of them, and this fit scores the same to within
a pixel. The "not measured at 430pt" this appendix shipped with is closed.


### A.70 — the preview's own fit, and what the five glyphs A.42 left open turned out to be

**The typeface change left the keyboard half converted and the visible half was the wrong
half.** A.69 put SF Compact on the caps; the preview that rises above a pressed key kept
drawing in the system font, at the sizes A.32 fitted for the system font. A person sees the
two at once and the preview is the larger, so it is where a mismatch shows most. The keys had
moved to SF Compact while the preview above them still drew in the system font at sizes fitted for
the system font, and leaving that to a later item would have been a patch on a shape that no
longer fits.

**The structural half is worth more than the sizes and it is the reason this could happen.**
The face lived in `KeyTypeface` and the sizes in two functions, one in `KeyTypeface` and one in
`KeyboardGeometry`, and nobody thought to change the second. `KeyTypeface` now owns the whole
table: a `LetterPlace` of `.cap` or `.preview`, crossed with minuscule or not, crossed with
whether SF Compact resolved — eight numbers in one `switch`. `StockMetrics.capTextPointSize(for:)`
and `previewLetterPointSize(for:)` both delegate to it, so a face and a size that disagree is
not a state this keyboard can be in rather than a state it currently happens not to be in.

**A real bug found on the way, and it is independent of the typeface work.**
`previewLetterPointSize(for:)` asked `isUppercase` where `capTextPointSize(for:)` asks
`isLowercase`. Both answer false for a letter from a script with no case, so such a letter took
the cap-height size on its cap and the x-height size in the preview above it — two functions
asking opposite questions of the same character. Both ask `isLowercase` now. Neither size has
been measured against stock for a caseless letter and A.42 still records that gap; this is about
the two places agreeing, not about either being right.

**The instrument, which is the part worth reusing.** A key preview cannot be screenshotted
under a long press for most letters, because iOS swaps it for the long-press alternates strip
at about half a second and a capture aimed inside that window lands after the release as often
as inside it. **The eight letters A.55 found to have no alternates — `q p f j v b m x` — hold
their preview open indefinitely**, so the whole measurement moves off a race and onto a steady
frame. Reading the alternates data off disk paid for itself in a second appendix.

**Two more instrument notes.** The shift state is read off the `w` cap before each capture and
corrected rather than assumed: a shift tap toggles rather than sets, auto-shift arms itself, and
a scripted double strike does not reliably land inside this keyboard's 0.3s caps-lock window, so
a sweep that taps shift blindly comes back with some letters in the other case and nothing says
which. And the measuring window runs from above the bulb's top down to the cap's top, because the
letter's position moves with its size — a window fitted to one candidate size clips the next one
and reports it short, which cost the first pass.

**Stock's previews.** iPhone 17 Pro simulator at 402pt, iOS 26.5, light, Messages' search field,
ink measured with `tools/ink.swift` at 3x. The space bar read `EN ES`, so the reading was of
stock. Capitals, then minuscules:

    Q 61x86   P 52x76   F 45x76   J 45x78   V 65x76   B 54x76   M 70x76   X 61x76
    q 51x78   p 50x78   f 31x81   j 23x100  v 51x59   b 50x81   m 81x59   x 52x59

**The offline fit was again close and again wrong, in the same direction and by the same
amount.** Scoring `.SFCompact-Regular` against those targets off-device gives 37.75pt for the
capitals and 37.60pt for the minuscules. On the device at 37.75 every capital came back exactly
one pixel short in height — the same one-pixel deficit A.69 found for the caps. **This is now
twice, so it is a property of the instrument rather than an accident**: the offline rasteriser
reads about a pixel small at these sizes and an offline fit should be treated as a starting
point for a live step, never as an answer.

**Four sizes were measured live, both cases at each.** Total pixel error against stock across
the eight glyphs, and how many matched exactly in both dimensions:

    size      capitals                     minuscules
    37.60     -                            width 3, height 6, exact 1 of 8
    37.75     width 3, height 8, exact 0   -
    37.90     -                            width 4, height 4, exact 1 of 8
    38.00     width 2, height 0, exact 6   width 3, height 2, exact 4 of 8
    38.25     width 6, height 1, exact 3   width 4, height 4, exact 2 of 8

**38pt wins both, and the differential at it.** Ours against stock, same device, same field,
same appearance, space bar reading `BoreKey 0.0.32` on every one of ours:

    letter   ours     stock    delta          letter   ours     stock    delta
    Q        61x86    61x86     0 x  0        q        50x79    51x78    -1 x +1
    P        52x76    52x76     0 x  0        p        50x79    50x78     0 x +1
    F        45x76    45x76     0 x  0        f        31x81    31x81     0 x  0
    J        44x78    45x78    -1 x  0        j        23x100   23x100    0 x  0
    V        65x76    65x76     0 x  0        v        52x59    51x59    +1 x  0
    B        54x76    54x76     0 x  0        b        50x81    50x81     0 x  0
    M        70x76    70x76     0 x  0        m        80x59    81x59    -1 x  0
    X        62x76    61x76    +1 x  0        x        52x59    52x59     0 x  0

**Every capital height is exact and the whole width error is two pixels across eight glyphs.** The
minuscules give three of width and two of height with four exact in both.

**The two cases want the same size, and that is a fact about the face rather than a shortcut.**
The system font needed 35.75pt for a capital and 38.25pt for a minuscule — a 7% spread, because
A.32 was fitting one face's cap height and x-height to another face's ink. SF Compact fits both
at 38pt. The code still carries two branches that presently return the same number, because
writing it as one constant would say the two cases cannot differ, and in the fallback they do.

**What a person sees, stated plainly:** the letter in the bubble is now the same shape as the
letter on the key it rose from, and both are stock's shape.

---

**A.42's five glyphs, re-measured against SF Compact.** A.54 asked for this and predicted it
would subsume A.42's open question, on the reasoning that `/` wanting a smaller size and `:` a
larger one is what fitting one face's numbers to another face's glyphs looks like. **It does
not. The prediction was wrong and the question survives.** Same device, field and appearance;
the numbers plane; ours drawing the four single characters in SF Compact at the capital's 23pt
and `#+=` in the system font at the title's 18pt:

    glyph    stock    ours     implied SF Compact size for stock's ink
    /        22x52    21x58    19.95 pt
    :         9x37     8x32    25.00 pt
    .         9x9      8x8     22.95 pt
    ,        10x19     9x17    25.15 pt
    #+=      71x23    94x38    13.95 pt, and it does not fit at any size

**The four single characters still want four different sizes, spanning 20pt to 25pt.** Three of
them cluster near the letter sizes this keyboard already uses — `.` at the capital's 23 and `:`
and `,` at the minuscule's 25 — and `/` sits five points below all of them. A single face did
not explain the spread, so whatever A.42 is about, it is not the face and it is not one size.

**`#+=` is a different thing entirely, and this is the finding.** Stock's number sign is
**upright**; SF's is slanted, in every face and at every size. Measured on the pixels rather
than by eye: the leftmost ink on stock's `#` is at x = 55 on both its top scanline and its
bottom one, a slant of zero, and its ink box is 21x21 — square. Ours leans 7px over 38px of
height. Stock's `+` is also taller than its `#` at 23px against 21px, where SF's `#` is the
taller glyph. **So stock's `#+=` is not the same glyphs, which is why no point size ever
explained it**: the point size was never the variable.

**Where it is not.** Every `.ttf`, `.ttc` and `.otf` under the runtime's
`System/Library/Fonts` was swept for a face whose `#` is upright — slant under 0.06 of its
height — and roughly square. Three faces answer: Bodoni Ornaments, Diwan Mishafi and Last
Resort. None of them is a keyboard face. The keycap fonts that look like the obvious answer were
rendered and checked directly: `.Keycaps-Keys`, `.KeycapsA-Keys`, `.KeycapsB-Keys`,
`.Keycaps-Popups`, `.KeycapsPad-Keys` and `.PhoneKeyCaps` all draw SF's slanted `#`.

**So the next step for `#+=` is to stop looking for a font.** It is drawn from something that is
not a face in the runtime's font directories — an asset, a template image, or a face that lives
inside a framework bundle rather than in `System/Library/Fonts`. A.42's open question is
narrowed rather than closed, and it is narrowed to a different kind of question than the one it
was asked as. **Nothing is changed on the strength of this**: `#+=` keeps the title size, for
the same reason A.42 gave, that a rule invented to cover a glyph nobody can identify would be
worse than the gap.

**Not measured here, and the first one was taken up immediately after:** 430pt, which is the
width of the device the problem was first seen on — **A.71 has it, and 38pt holds at both
widths**. Still open: any of it in
dark appearance; the numbers plane at 430pt, so the five-glyph table above is a 402pt reading;
whether stock's `/`, `:`, `.` and `,` are the same glyphs as SF Compact's, which is the question
the `#` answer now makes worth asking of the other four; and a caseless letter in either place.

**Reproducing it.** `tools/ink.swift` for every measurement above. The offline fits and the
upright-`#` sweep were one-off instruments written for this appendix and left in the session's
scratchpad rather than in `tools/`, because each is a table of targets with a rasteriser around
it and `tools/facematch.swift` is that same rasteriser with A.54's targets in it; the targets are
in the tables above and the method is A.54's.


### A.71 — the sizes hold at 430pt, which is the width the report came from

**Everything fitted so far was fitted at 402pt, and the device that reported the problem is
430pt.** A.54 named the face on
a 402pt simulator, A.69 fitted the caps there and A.70 the previews, and each recorded "not
measured at 430pt" and moved on. That is three appendices claiming the keyboard
matches stock on the strength of a narrower screen than the one the problem was reported on. Every
size in the keyboard was fitted to a width the reporter did not have.

**Method as A.69's and A.70's, on a 430pt device.** An iPhone 15 Pro Max simulator at
430x932pt and 1290x2796 pixels, iOS 26.5, light, Messages' search field, ink measured with
`tools/ink.swift`. Only `en_US` and this keyboard are enabled on it, so the globe toggles between
exactly the two being compared. Every reading below says which keyboard it was of.

**Stock's letter caps are pixel-identical at the two widths. All twenty of them.**

    capitals     Q 37x52  W 55x46  E 28x46  R 33x46  T 34x46
                 Y 37x46  U 35x47  I 7x46   O 37x48  P 32x46
    minuscules   q 33x52  w 51x38  e 32x40  r 19x39  t 20x48
                 y 34x51  u 31x39  i 8x52   o 33x40  p 32x52

Those are stock's numbers at 430pt and they are also, glyph for glyph, stock's numbers at 402pt
in A.69. **So the claim `capBaselineBelowCenter` and `letterPointSize` rest on — that the letter
sizes are constants rather than fractions of a cap — is now measured at both widths rather than
inferred from one.** The cap is 129px on one phone and 135px on the other and the ink does not
move.

**Ours against stock at 430pt, on the caps, at A.69's 23pt and 25pt:**

    capitals     width error 4 px over 10 glyphs, height error 0, exact in both 6 of 10
    minuscules   width error 3 px over 10 glyphs, height error 4, exact in both 5 of 10

A.69 at 402pt scored 4 and 0 with 6 exact on the capitals and 4 and 2 with 6 exact on the
minuscules. **The same fit, to within a pixel, on a screen 28pt wider.** The four capitals that
miss are `W` by one over, `R`, `I` and `P` by one under, and every capital height is exact.

**Stock's previews are not pixel-identical across the two widths, and that is the one real
finding here.** Stock at 430 against stock at 402:

    capitals     Q 61x87 / 61x86   J 43x77 / 45x78   V 64x76 / 65x76   the other five identical
    minuscules   q 50x78 / 51x78   f 30x81 / 31x81   j 22x99 / 23x100
                 v 51x58 / 51x59   m 80x59 / 81x59   x 50x58 / 52x59   p and b identical

**This is not measurement noise and it was checked rather than assumed.** Three captures of the
same glyph on the same device returned byte-identical ink boxes — the same box, the same pixel
count — so the instrument has no spread at all and every difference above is real. **Nor is it a
different point size**, because it does not go one way: the minuscules are all equal or smaller at
430 while the capital `Q` is a pixel *taller*. What it reads as is rasterisation: the preview's
letter is centred in a box derived from the cap's height, which is 135px at 430 and 129px at 402,
so the same glyph at the same size lands on a different subpixel phase and its antialiased edge
crosses the luminance cut differently.

**Ours against stock at 430pt, on the previews, at A.70's 38pt:**

    capitals     width error 3 px over 8 glyphs, height error 2, exact in both 4 of 8
    minuscules   width error 8 px over 8 glyphs, height error 3, exact in both 2 of 8

**The capitals hold and the minuscules are about half a pixel per glyph worse than at 402.**
A.70's 402pt scores were 2 and 0 with 6 exact, and 3 and 2 with 4 exact.

**So the question a width-dependent size would answer was asked properly rather than waved
off.** 37.75pt was built, installed on the 430pt device and swept, both cases:

    size     capitals at 430pt              minuscules at 430pt
    37.75    width 0, height 8, exact 1     width 3, height 3, exact 3
    38.00    width 3, height 2, exact 4     width 8, height 3, exact 2

**The capitals want 38 at both widths and the minuscules would prefer 37.75 at 430 by about half
a pixel per glyph.** That half pixel is the same size as the difference between stock's own
minuscule ink at the two widths, which the paragraph above shows is rasterisation rather than
size. **Fitting a second constant to it would be fitting to the subpixel phase of one device**,
and it would cost the property that makes these numbers checkable — that a size is a property of
a face and a place, and of nothing else. So the sizes stay width-independent, and this paragraph
is here so that the next person knows it was measured and decided rather than not looked at.

**What this closes.** A.54, A.69 and A.70 each carry "not measured at 430pt" and each can now
point here instead. The keyboard is fitted to stock on both of the widths this project has ever
been able to put side by side with it, and 430 is the width of the reporting device.

**Not measured:** dark appearance at either width, still; any width between 402 and 430, which is
where `largePhoneWidth`'s 414pt boundary sits and remains a guess; and the numbers plane at 430,
so A.70's five-glyph table is still a 402pt reading.


### A.72 — the alternates card in dark, at both widths, and off a card that is not squeezed

**A.56 measured this card and took every horizontal number off the one key whose card does not
fit.** It read `a` at 402pt, because that was the only card its host let it measure, and `a` has
eleven alternates: twelve cells that want more room than the screen has. What it recorded as the
card's cell pitch, 93.93px, and the ratio it derived from it, "the card's cell is 0.79 of a
key's pitch", are properties of the squeeze rather than of the card. **The unsqueezed cell is
113px at 402pt, which is 0.955 of a key's pitch**, and a card drawn to A.56's ratio would have
been a fifth
too narrow in every cell on eighteen of the twenty-six letters. A.56 is left standing with this
beside it, the way A.54's wrong prediction was.

**Everything else in A.56 holds and is not re-derived here.** The card's height of 203px, its
padding of about 30px inside each end, the 15px gap under it to the keys, `#FFFFFF` on `#E2E4E8`,
`#0088FF` for the highlight, the absence of a shadow, the glyph at about 21.6pt, and the corner
being continuous rather than circular: all measured again in this pass and all the same. Where a
number below repeats one of A.56's it is a second reading and not a correction.

**Method.** Both widths and both appearances, which A.56 has as "dark appearance: not started".
An iPhone 15 Pro Max simulator (430x932pt, 1290x2796) and the iPhone 17 Pro (402x874pt, 1206x2622),
iOS 26.5, **Messages' search field**, stock's keyboard in every capture. The hold is `tap` for
2600ms with the screenshot fired 1.2s in, well past the half second at which iOS swaps the key
preview for the card. Keys `h` (two cells), `d` (three), `y` (four), `s` (six), `l` (four) and
`z` (four, row 3), plus `a` (twelve) for the squeezed case. Ink with `tools/ink.swift`, corners
with `tools/corner.swift` against `tools/cornercurve.swift`, point sizes with `gfit` against the
runtime's `SFCompact.ttf`. The captures and the instruments are in
a captures folder outside the repository.

**Five cards were measurable this time and A.56 could measure one, and the difference is which
row the key is in.** A.56 could not read `y` because Contacts' no-results view is white, the
card is white, and where a row-1 key's card rises above the keyboard plate the two touch.
Messages' search field has the same white above the plate and the same problem for a row-1 key —
`y`'s card here is measurable only because its cells are, not its edges. But a row-2 or row-3
key puts its whole card over the plate, and `h`, `d`, `s`, `l` and `z` all read cleanly.
**Whether Contacts would have done the same with a row-2 key was not tested**, so this is a row
that works rather than a host that was wrong.

**The instrument trap, because it cost two wrong card widths before it was noticed.** A card
overlaps the key caps of the row above it and it is the same white as they are, so a white-region
walk outward from a seed runs through the card's edge into the neighbouring cap and reports a card
one or two caps too wide: `s`'s card read 871px that way and is 787px. The rows above the cap
row are clean, so every horizontal reading here is taken there. The tell is a card that measures
*wider* near its middle than at its top, which no rounded rectangle is.

**The cell is the unit, and only its width changes with the phone.**

    width   cell        card width    card height   padding   key cap      key pitch
    402pt   113 x 143   n*113 + 60    203           30        100 x 129    118.35
    430pt   121 x 143   n*121 + 60    203           30        108 x 135    127.00

All in pixels at 3x. **The card is the cells with 10pt of padding on all four sides**, which is
where the 203px height comes from and what makes the width a function of the count. The height,
the padding and the cell's height are the same on both phones even though the key cap under them
is 129px on one and 135px on the other — the same shape of result as A.71's, where the letter
sizes turned out to be constants rather than fractions of a cap.

**Where it sits.** The card's bottom edge is 15px (5pt) above the top of the cap that was pressed,
so a row-2 key puts its card over row 1 and a row-3 key over row 2. The highlighted cell is
centred on the key cap's own centre: `d` at 430pt centred at 391px against a cap centred at 390,
`l` at 1152 against 1153, `h` at 402pt at 721 against 720, `z` in row 3 at 264 against 263.

**Colours, and the dark card is not a flat fill.**

    light   plate #E2E4E8   cap #FFFFFF   card #FFFFFF   highlight #0088FF   letter #000000
    dark    plate #171717   cap #3D3D3D   card gradient  highlight #0091FF   letter #FFFFFF

In dark the card runs `#454545` at its top edge, through a maximum near `#565656` around its
vertical middle, to `#535353` at its bottom, and moves two or three values across its width as
well. **So it is a material and not a colour, and a flat grey will not reproduce it.** It is also
plainly lighter than the key caps it covers, which are `#3D3D3D`. In light it measured `#FFFFFF`
everywhere, the same value as the caps, so an opaque white and a material over this host's plate
are indistinguishable there and this host cannot separate them. **The highlight is a different
blue in the two appearances** — the property that was predicted to differ, and the reason
dark was measured alongside light rather than after it.

**No shadow in dark either.** A.56 established it in light by showing the plate does not darken
beside the card; the same control in dark at both widths gives `#171717` right up to the edge with
the card up and with it down, and the two-pixel ramp goes toward the card's own colour rather than
darker than the plate first. Measured at 8 bits per channel, so a shadow fainter than one unit
would not show.

**The highlighted cell's corner is the card's corner, which A.56 left open.** Sub-pixel edge
profiles off `h`'s card and off its highlighted cell fit the same radius: continuous 30px and
circular 29px on the card, continuous 30px and circular 29px on the cell, all within 0.25px of
each other over fourteen depths. **At this size the two curve families are not separable and this
appendix does not claim one** — A.56 did separate them on the same card by sweeping 27px to 46px
and by validating the instrument against a shape whose answer was known, so its "continuous" is
the finding and this is a second radius reading beside it. The 402pt card scored the same radius
as the 430pt one, so the corner is a constant and not a fraction of anything.

**The letter is about 22pt and it does not change with the phone.** `ħ` in `h`'s card inks 32x46
at both widths; `h` on its cap inks 31x53 at both. Fitting the card's glyphs against
`.SFCompact-Regular` offline gives 21.55pt for `ħ`, 21.65pt for `ß` and 21.90pt for `ð`, which
brackets A.56's 21.60pt. **That fit is about 0.3pt low and the control says so**: the same tool
fits the cap's `h` at 24.70pt where the live-verified size is 25.0. So the expected live size is
near 22.0pt, this is an offline fit, and `AGENTS.md` says an offline fit is where a live step
starts and never where it ends. **It has not been confirmed on a device.**

**When the cells do not fit, stock shrinks them. It does not refuse and it does not truncate.**
`a`'s twelve cells at 121px plus the padding want 1512px on a 1290px screen. Stock drew the card
from x=13 to x=1283, kept the 30px padding, and made every cell 100.8px. The highlighted cell was
then no longer centred on the key: its centre landed at 93.5px against `a`'s cap centre of 137.
The same arithmetic explains A.56's 93.93px at 402pt, since (1206 − 27 − 60) / 12 is 93.25, so
both readings of `a` are the same behaviour on two screens. **`KeyAlternates`'s
`strip(_:cellsLeadingOfKey:cellsTrailingOfKey:)` refuses when there is not enough room**, which
was written as a deviation from stock in placement and never in what is offered. It is now a
deviation in what is offered, because stock offers all twelve, and that is the first thing the
drawing work has to change.

**Three rules fit the cell width and no phone separates them, which is a better answer than a
third measurement.** The cell is 113px at 402pt and 121px at 430pt, and each of these lands on
both: 3/32 of the screen width (113.06 and 120.94), 0.954 of the key pitch (112.91 and 121.16),
and the key cap's width plus 13px (113.00 and 121.00). The obvious move is to measure a third
width, and that move would not separate them — the rules agree at 402 and 430
because the key pitch is very nearly an affine function of the screen width, so a phone whose
margins are the same shape gives the same three survivors.

**Evaluated rather than argued.** Fitting each of the three through the two measured points and
extrapolating gives, in pixels at 3x:

     width    3/32 of W    0.954 of pitch    cap + 13px    spread
     390pt      109.69            109.37        109.57      0.32
     393pt      110.53            110.25        110.43      0.28
     402pt      113.06            112.91        113.00      0.16
     420pt      118.12            118.21        118.14      0.09
     430pt      120.94            121.16        121.00      0.22
     440pt      123.75            124.11        123.86      0.36

**390, 393, 402, 420, 430 and 440 are every portrait width in the iPhone device types this
runtime installs**, read from `mainScreenWidth` and `mainScreenScale` in each `.simdevicetype`'s
`profile.plist` rather than by booting anything. The largest disagreement anywhere in that range
is 0.36px, which is a third of the anti-aliasing this measurement reads through. **So across
every iPhone width iOS 26.5 ships, the three rules are one rule, and the question does not need
answering.** That is a derivation from two measured points and not a third measurement: it says
the rules cannot be told apart on these phones, not that any of them is the one Apple wrote.
`cap + 13px` reproduces both measurements exactly and is the most direct statement of what was
seen, so that is the form to implement; the other two are the same line written differently.

**Not measured:** any width other than 402 and 430; the live point size of the card's letter; the
cards on the numbers and symbols planes, which A.42 and A.55 both leave open because the
punctuation alternates are in no file anyone has read; how the card animates in, and whether the
cell under the finger changes as the finger slides; A.55's spill question, which still wants keys
this pass did not hold; and the card in any host but Messages' search field, whose plate is one of
the three values A.11 measured.

**The top-row card must stay inside our keyboard, because a keyboard extension cannot rise above the
plate the way stock does (0.0.80 bug, clamp fix).** A.56 and this appendix both record that stock's
row-1 card **rises above the keyboard plate** onto the app content above it (that is why `y`'s edges
could not be read against a white host). The system keyboard is allowed to draw outside its input
view; a third-party keyboard extension is not — a host clips everything above the input view's top
edge. BoreKey positioned the card the stock way, `cap.minY − gap − cardHeight`, with no clamp, so on
the top row (q w e r t y u i o p) the card's top ran above y=0 and the host cut it off: measured on
the view at 402pt, the `o` card ran from y −38.0 to +29.7 in a 247pt-tall keyboard, so 38pt (about
56% of the 67.7pt card) was clipped. On a device the `o` accents came back cut in two. The fix clamps the card's top to 0 (`max(0, cardBottom − cardHeight)` in
`KeyboardView.alternatesLayout`): a row with room above is unchanged, and the top row's card sits as
high as the view allows, over the row, rather than losing its upper half. This is the same "no room
above the keyboard to rise into" the key preview already clamps for. It is not a regression from the
dictation builds: the card positioning shipped 2026-09-13 (commit `76a2508`) and was unchanged
through 0.0.80. `aTopRowCardStaysInsideTheKeyboard` is the regression test; the geometry proves the
clip without a device, and a device screenshot of the clipped card is the host evidence. **Device-only:** how the clamped
card looks in a live host, and whether sitting over the top row reads well under the finger, is a
device reading not yet taken (the simulator's synthetic-tap tooling was down after the 2026-09-17
reboot).
### A.73 — the paste offer, the prediction bar, and which of them takes the strip

**This appendix is one morning and two rules.** Rule 5 was built and its cost was measured. That
measurement is the reason a replacement, ruling 6, could be stated in one line. Both are recorded,
in that order.

**Rule 5.** The offer is not hidden. If there is something on the pasteboard, the strip shows the
paste suggestion. Any later hiding needs a time delay rather than a trigger after typing. Start by
not hiding it, and elide the code that did.

**It is not a return to rule 3 and the difference is the whole reason rule 4 existed.** What was
objected to was the offer *coming back* at every word boundary, each return being a
fresh clipboard read. An offer that is never hidden never returns, so the cycle that was called
grating is not reachable from here. That distinction was made before the work started,
and it is written into `BarRule`'s own docstring because the file's history now reads as a
circle and the next person will otherwise take this for lap three.

**What went: `hasTypedSincePresentation` and `isTypingAWord`, out of `TypingState` and out of
`KeyboardController.typingState`.** They are removed rather than carried unread, as
`hasTypedSincePresentation` had been carried through the earlier reversal.
`inputSincePresentation` stays, because the dimmed return key of A.13 is the broad question and
was always kept apart from this narrow one. **`isSecure` stays too** and is now the only thing
that withholds the offer; it is a separate decision, and it errs towards secure.

**What it costs, measured rather than reasoned.** `BarContent` is one arm at a time by
construction — a suggestion and an offer at once is a state the type was written to make
unrepresentable — so an offer that never hides means the strip is the offer for as long as
anything is on the clipboard.

    BoreKey 0.0.33+, iPhone 15 Pro Max simulator at 430pt, light, Messages' search field, 2026-09-08.
    Clipboard: "hello from the clipboard". Typed: "The".
    Field reads "The", so a word is in progress and the bar would have had three candidates.
    Strip: the Paste offer, centred, alone. No literal, no prediction, no runner-up.

The capture is in a captures folder outside the repository, as
`paste-offer-never-hidden-430-light.png`. **There is no collision to fix**: the bubbles are not
drawn under the button, they are not drawn at all, and every point in the strip already means
nothing the view will act on while the offer is up. So this is a consequence of the rule and
not a defect in the view, and **the three bubbles this keyboard exists to draw are unreachable
whenever the clipboard is not empty**, which on a phone is most of the time.

#### Ruling 6 — the offer takes the strip only when there is no prediction

**The rule, after the measurement above and three options considered:** the paste offer shows only
when there is no prediction. That is a fourth option, and none of the three was it.

The three options considered, and why each is closed: **the offer keeps the strip** is rule 5 as
committed, which is what the measurement above says it costs; **a time delay** is the condition set on any future hiding, and it was not taken; **dividing the strip** would have undone `BarContent`'s single arm, which exists
so that a point in the strip cannot mean two things.

**It is a precedence between the two arms and not a latch.** The candidates win the strip when
they carry a prediction; the offer takes it when they do not. Nothing about typing enters into
it, and the only other thing that withholds the offer is a secure field.

**It is not rule 3 in new clothes, and one case separates them.** Rule 3, which was rejected,
stepped aside because a word was in progress — whether or not that word produced
anything to draw. Ruling 6 steps aside only when there is something to draw. A word in progress
that yields no candidates keeps the offer under ruling 6 and lost it under rule 3, and the
reachable instance of that is an unanchored run, which gets no bar at all by A.16.
`anUnanchoredRunKeepsTheOfferAndShowsNoCandidates` is that test and it is the only thing in the
suite that tells the two rules apart.

**"No prediction" is narrower than it sounds, and anyone reading ruling 6 as "show the
offer whenever there is nothing to predict" will overestimate how often that is.** No
anchored word ever lacks a prediction: `Predictor.bar(for:)` slides the literal into the
middle slot when the best candidate equals it, so any anchored run with any reading at all
carries one. The window where the offer is allowed is therefore an empty run, an unanchored
run, or a run with a symbol in it — not "a word the matcher had no opinion about", which
does not occur.

**What it costs, and it is the mirror of what rule 5 cost.** The offer now leaves the strip and
comes back once a word, which is the visible half of what was called grating. The
half that cost something was the *reading*, and that does not come back with it: the
contents are read once per distinct clipboard rather than once per appearance of the button, so
a paragraph of typing raises iOS's banner once. A prediction also silences the poll, on the same
argument the secure field already made — while the candidates hold the strip no clipboard can
change what is drawn, so there is nothing to ask `changeCount` for, and the bar emptying is a
controller change which runs the rule again anyway.
`aPredictionSilencesThePollAndTheTextIsStillReadOnlyOnce` asserts the two counts separately,
because only one of them is the loud one.

#### The suite found a vacuous check on its own

Taking the latch out broke `theViewDrawsTheThreeBubbles` and
`theLiteralIsDrawnQuotedAndCommittedBare` — two core-feature tests with nothing to do with the
clipboard. They had been passing on either clipboard only because the latch made the question
moot, and the moment it came out they read whatever `xcrun simctl pbcopy` had left on the
device. Neither test had ever stated the clipboard it wanted. Both now do, and `AGENTS.md`
carries the general form: a test that renders reads the device's state, and every piece of that
state a test depends on is stated in the test rather than inherited from whoever used the
simulator last. Six vacuous checks were found by reading this week; this one was found by the
suite failing, which is the instrument working.

### A.74 — a text replacement is a run of characters, not a constellation

**The report:** text replacements did not expand shortcuts that involve non-alphanumeric
characters.

**The table was innocent and the lookup was innocent.** `TextReplacements` is keyed on the
lowercased shortcut and a dictionary does not care what characters are in a key;
`expansion(for:)` is an exact match on a string. It was checked from two files and recorded as a lead
rather than a finding, which is what it turned out to be.

**The cause is one branch in `KeyboardController.handle`.** A tap goes through `strike(_:)`
— the only place a character joined the word — when `plane == .letters` and the key has a
`scoredCharacter`. Everything else fell to `case .letter`, which committed or discarded the
word and inserted the character raw, and the plane key itself committed on the way. So a
digit or a symbol could not be assembled into the thing the lookup was given, and
`expansion(for:)` was never once called with a shortcut containing one. **A test at the
`Predictor` level passes on the broken keyboard**, which is why the tests for this drive the
controller.

**The fix is that a word in progress is a run of characters and always was.** The matcher
scores taps on the letters plane; a run is whatever was typed. `WordInProgress` now holds
`Element` values — `.tap(TapNeighborhood)` or `.struck(Character)` — and everything derived
from it follows:

- **`literal`** is the run, in the field's own characters, which is what a shortcut is
  matched against and what the left bubble says.
- **`constellation`** is the whole run as taps, and **nil when any character was struck**.
  A constellation is defined over the letters and the space bar, so there is no partial one;
  a caller that wants to predict has to say what it does when there is nothing to predict
  from rather than quietly scoring the letters and dropping the rest.
- **`segments`** cuts the run into the pieces a commit treats separately, because a
  constellation cannot span a symbol. `hrllo, wprld` is two words with a comma and a space
  between them.
- **`characterCount`** replaced `tapCount` as how far back a commit deletes. It was the same
  number while every element was a tap.

**Three keys changed what they mean, and only one of them is new behaviour a person sees.**

- **The plane key is not a boundary.** It inserts no character, so it ends no word. Reaching
  `/` means tapping `123`, and a keyboard that committed the word there could never see the
  shortcut. What used to justify it — "the next tap cannot be part of this word either way"
  — is the assumption this defect disproves.
- **A digit or a symbol still ends the word in front of it, and the correction still lands
  at that keystroke.** `settleRun()` applies it and folds the result into the run as text
  that cannot be scored again, so `hrllo` then a comma still shows `hello,` on the comma.
  That is A.27's behaviour unchanged, and it was worth keeping over the tidier alternative
  of deferring every correction to the end of the run: a message that ends in a comma would
  never have got its correction at all.
- **The apostrophe stops being a special case in `handle` and becomes one in `segments`.**
  It used to throw the whole record away so that `don` was not corrected. Now the run keeps
  it and a stretch of taps the run continues *inside* is simply not a finished word.
  `WordInProgress.continuesAWord` is the one rule, in one place, read by three callers.

**What a person sees that is new**, stated rather than glossed:

- A shortcut with a digit, a symbol or an apostrophe in it expands. That is the report.
- A run with a symbol in it shows its literal on the bar with the two guess slots empty,
  where before the bar was empty. Nothing is scored around the symbol and nothing is
  dropped.
- Under ruling 6 (A.73) such a run has no prediction, so with something on the clipboard the
  paste offer takes the strip instead of that literal. That follows from ruling 6 (A.73) rather
  than from this change, and it is written here because the two landed in the same build.
- `hrllo` then `123` no longer corrects until the digit arrives. Before, the plane key
  corrected it.

**Not measured: what stock does with any of this.** The reporter is authoritative that
something is wrong and is not authoritative about what stock does, and this appendix has no
stock reading in it. Adding a punctuated text replacement to a simulator needs Settings
driven by hand; reading the store on disk was refused, correctly, because a person's
shortcuts are personal data and this project's own rule says they do not reach a scratchpad.
So **what is verified here is that BoreKey now expands the shortcuts it could not**, and not
that it expands exactly the set stock would. The open questions that leaves: whether stock
matches a shortcut that spans a character it also corrected, whether stock's run ends where
this one does, and whether a `.com` cap should be able to sit inside a shortcut — this
keyboard says no, because a cap that inserts several characters is not something a run of
single characters can walk back.


### A.75 — the version shortcut, and what a simulator cannot check about it

**The request was for a shortcut that returns the app's name, version and "(nnnnnn)" commit string.**
"Shortcut" here means a Siri Shortcuts action, not a text replacement.

**It is an `AppIntent` in the container app.** `GetVersionIntent` in
`KeyBored/VersionIntent.swift` returns `BuildInfo.summary` as both a value and a spoken
dialog, and `BoreKeyAppShortcuts` puts it in the Shortcuts gallery with two Siri phrases.
The app rather than the keyboard, because the commit is stamped into every product's
`Info.plist` and the app is the one of the two that Siri and Shortcuts can run.

**The string is `BuildInfo.summary` and is not assembled in the intent**, so what Siri says
back is what the app's own Build section shows. A version formatted in two places is a
version that eventually disagrees with itself.

**What was verified, on this machine, 2026-09-08.**

- It compiles into the app, and **the metadata extractor found it**, which is a stronger
  check than compiling. `BoreKey.app/Metadata.appintents/extract.actionsdata` in the
  simulator build carries `"identifier" => "GetVersionIntent"`, its `title`, its
  `shortTitle`, and an `actionIdentifier` for the app shortcut. An intent that failed to
  register is absent from that file rather than failing the build.
- `theVersionSummaryNamesTheAppAndSaysWhenThereIsNoCommit` holds the format.

**What was not verified, and it is the interesting half.** **No App Intent can be invoked on
this simulator at all.** Another project established that, which is
why that project's App Intents entry path is recorded as unverified rather than as passing.
So this has never been run: not from Siri, not from the Shortcuts app, and not by any other
route. **The metadata being present is evidence that iOS would find it, not evidence that
running it works.**

**And the one case a test is blind to.** A test bundle is built outside the phase that
stamps `GitCommit`, so `BuildInfo.commit` is `nil` in every test and the summary a test sees
is the no-repository one. The bracketed hash — the part of the requirement that is the whole
point — has never been asserted by anything. It is the same blind spot A.54's neighbour
records for the space bar mark, and the same answer: read it off a build.


## Appendix B — sources

- Ken Kocienda, *Creative Selection* — the origin of the constellation method.
- US 8,232,973 B2, "Method, device, and graphical user interface providing word
  recommendations for text input", Kocienda and others, priority 2008-01-09 — the
  specification of the keyboard this project reimplements. Cited in A.20 for two
  properties: selection commits at lift-off rather than touch-down, and the enlarged
  character is shown before lift-off. **Read secondhand**, through a survey rather than
  from the patent text, and marked as such in "What is not verified".
- Apple, App Extension Programming Guide, "Custom Keyboard":
  <https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html>
  — the Full Access facts in section 10 and the `UILexicon` fact in section 7.
- Apple, `requestSupplementaryLexicon(completion:)`:
  <https://developer.apple.com/documentation/uikit/uiinputviewcontroller/requestsupplementarylexicon(completion:)>
- 12dicts 6.0.2, Alan Beale, `http://downloads.sourceforge.net/wordlist/12dicts-6.0.2.zip`
  — the bundled word list. **Not public domain**, contrary to what this line said until
  2026-09-06: the `2of12inf` list derives from Kevin Atkinson's AGID, whose terms are
  permissive and require acknowledgment. Section 10 item 2 was corrected on 2026-09-06 and
  this line was not; `Shared/Resources/README.md` carries the acknowledgment and the full
  provenance.

## What is not verified

- **The Apple documentation cited is the archived Extensibility guide, and two of its Full
  Access claims have been measured false on the simulator running iOS 26.5.** The shared
  container works without Full Access (A.46) and so does `UIPasteboard` (A.41, A.48);
  section 10 carries what is left. **On a device the pasteboard half goes the other way**:
  the paste offer was withheld from every host app until Full Access was granted, which is
  what the guide says (A.53). So that contradiction is a simulator finding and not a claim
  about iOS. What has *not* been tested is `playInputClick`, which is the only Full
  Access cost in that guide still standing on the documentation alone. `UILexicon` was
  measured on 2026-09-07 and the guide was **right** about it (A.52), which makes the tally
  two contradictions and one confirmation. **Nothing in that guide should be taken as
  current without measuring it**, which is the general form of what those probes found —
  and the confirmation is recorded for the same reason the contradictions are.
- **The point values in Appendix A come from a screenshot**, not from a running keyboard.
- **The prior-art framing in section 5.4 is second-hand**, from a survey of search summaries
  rather than of full papers.
- **The patent cited in Appendix B was not read**, and neither was *Creative Selection*.
  Both reached this document through an agent's survey of third-party sources. The two
  properties A.20 takes from the patent were each checked against this keyboard's own code
  and found to hold, so nothing here depends on the citation being right — but the citation
  itself is unverified, and one search result in the same survey was found to have attached
  the same language to a different patent number.
- **Latency was measured on a simulator**, not on a device.

### A.76 — where the keyboard's words come from besides the bundled list

**Requirements.** The listed names (first and last) of contacts and of installed apps belong in
the derived known words list. Calling the system integration may fail, as any system integration
may, so using it must not be able to crash the app. The app can pull that data for the keyboard to
read, and it does not need to poll for it often. Because this introduces state in the app, each
source gets its own detail view and its own feature toggle, defaulting on when permissions allow,
with controls for clearing, refreshing and exporting its data. A disabled source does not refresh
automatically, and the time of last refresh is stored. When the app lacks permission, the toggle
shows the prompt to enable it, the way the haptics toggle does with Full Access. None of the
lexicon is discarded: the whole lexicon is used.

**Two sources, and the interesting thing about them is that neither process can read the
one it wants.** Only the keyboard extension is offered `UILexicon`; only the container app
can read the installed applications. So both answers cross the app group, in opposite
directions, and the store is not an optimisation — it is the only route either has.

#### The system lexicon carries contact names, and 30 of 31 entries were being dropped

A.52 measured what `requestSupplementaryLexicon` returns on the iPhone 17 Pro simulator
running iOS 26.5, with exactly one Text Replacement set up: 31 entries, of which 30 had
`userInput` equal to `documentText`. `TextReplacements.init` kept the one that was a
shortcut and dropped the other 30 on the floor.

**What those 30 were was established by needle probe on 2026-09-08**, in the container app
against that simulator's six Apple sample contacts. The probe asked, for each of a list of
given names and surnames from those samples, how many of the 30 recognition entries matched
it, and printed counts only. Four of the names probed came back with a count of one.
**The names themselves were not printed, logged or written anywhere**, under
the rule that a person's contacts do not enter a log or a scratchpad, and
the probe was written to report counts precisely so that it did not have to.

**So the contacts half needs no Contacts permission and no `Contacts` import.** iOS is
already handing the names over, to any keyboard, without being asked. That closed the
question that had been held open, and it is why nothing in this change asks
anybody for anything.

**The split is by role, not by content.** `SupplementaryLexicon` in
`Shared/TextReplacements.swift` is the one place it happens: an entry whose two sides differ
is an expansion and goes to the lookup table; every other entry is a word to recognise and
goes to the `systemLexicon` word source. Nothing is discarded. This is the sentence the
implementation was written from.

#### The app-names source was removed on 2026-09-08, and this is the record of it

**It read on the simulator and it did not read on a device.** The decision was to strip the
feature as if it had never been added. The code is gone as of that decision; everything in this subsection
and the next is kept because the measurement is worth more than the code was.

**This is A.53's boundary landing exactly where A.53 says it lands.** A simulator yes means
the API is not removed; it never meant the call works on a device. The container app read 136
proxies on the simulator and named 27 apps, matching `xcrun simctl listapps`, and the same
build on a real phone produced nothing a person could see. **What was not established is
which half failed** — whether `LSApplicationWorkspace` refused, whether it answered with
names that were then filtered away, or whether the write into the app group did not land. No
probe ran on the device; the feature was removed rather than diagnosed, by decision,
and anybody picking this up again starts by finding out which.

**Removing it removed the private symbol**, and with it the whole `ITMS-90338` exposure that
0.0.34 was uploaded carrying. There is nothing left to watch for and nothing to comment out.

#### `LSApplicationWorkspace` answers on iOS 26.5, in the container app

**Measured 2026-09-08**, iPhone 17 Pro simulator, iOS 26.5, from the container app:
`NSClassFromString("LSApplicationWorkspace")` resolved, `defaultWorkspace` answered, and
`allInstalledApplications` returned 160 proxies, each of which responded to
`applicationIdentifier` and to `localizedName`.

**`allInstalledApplications` is not the home screen, and the difference is five sixths of
the answer.** Of those 136 names, 115 carried the `hidden` tag in `appTags` and were bundles
like `AXUIViewService` and `AppSSOUIService` — the view services and agents iOS runs on an
app's behalf. Dropping the tagged ones leaves 27, which is exactly what
`xcrun simctl listapps` reports for the same device, and 27 is what the app's *App Names*
screen showed. This was found by building a throwaway version that stored
`name/applicationType/appTags` instead of the name, reading the file back, and counting;
`applicationType` does not separate them, because the view services are `System` like
Calendar is.

**The harm would not have been a bad prediction.** Nobody types `AXUIViewService`, and a tap
form of fifteen letters is unreachable. It is that the list a person reads and exports in the
app would have been five sixths noise, which is a defect in the thing that was asked for rather
than in the matcher.

**The boundary, and it is the A.53 shape.** That is the container app, on a simulator. It is
not the extension — the class is named only in `KeyBored/InstalledApps.swift`, which is not
in the keyboard target's sources — and it is not a device, and it is not App Store review.

**It is private API and the risk is an upload rejection.** `ITMS-90338` is the scan that
finds a private symbol by name. The names are written out plainly in
`InstalledApps.swift` and **must stay that way**: assembling them from fragments at runtime
to get past the scan turns a rejected build into a deliberate attempt to get around review,
which is much worse to be caught doing than shipping a private call. The fallback if
it bounces is to comment the app-name reading out: one commented call and one row that reports
nothing.

**Every call is guarded by `responds(to:)`** because `perform` on a selector an object does
not answer raises an Objective-C exception Swift cannot catch, and a private class can be
renamed by any iOS release. The failure mode is an empty list, which shows in the app as a
count of zero on a phone that plainly has apps on it.

#### The store is derived, and is replaced rather than merged

**The store is a derived table, not mutable and not updated in place.** Each rebuild throws the stored list
away and writes what the source says now. A union across presentations would be state
nothing could ever clean: a contact deleted from the phone would stay in the keyboard's
words for good, because no event ever arrives that would take it out.

**The honest limit on that.** What was established is that iOS supplies a recognition list
at presentation, not that it supplies a complete one every time. Replacing is right under
either reading, and if iOS ever returns a partial list it shows as the count dropping in the
detail view rather than as silent loss. That is the argument for showing the count as well
as the date.

**Clear and rebuild stay two verbs, and the reason is the disabled case.** With a source
switched on they do the same thing, which is an argument for one button until you look at
the source switched off: then clearing deletes data that nothing will refill, which is
exactly when somebody wants it. Refresh runs each time the keyboard comes up, and clear stays a separate action, because a
disabled feature may still hold data someone wants cleared.

**There is no polling to tune on the system lexicon.** iOS hands the list to the keyboard at
every presentation whether it is asked for or not, so the read costs nothing and only the
write is rationed: `DerivedWords.replace(_:for:)` writes only when the words differ from
what is stored. That is what makes the stored date mean last-changed rather than last-read,
and the detail view says so in as many words. The app names are the other way round — the
app is the only reader and coming to the front is the only regular event it gets, so that is
where the refresh happens, and never while the source is switched off.

#### Where the lists live, and why not in the settings

`Shared/SharedSettings.swift` says in its own docstring that it carries settings and nothing
else, and that adding a key to it is an edit to `PRIVACY.md`. A list of the names in
somebody's contacts is not a setting. So the switches are settings —
`words.enabled.systemLexicon` and `words.enabled.appNames`, one per source by construction —
and the lists themselves are two JSON files in the same app group, `DerivedWords/*.json`,
opened only by `Shared/DerivedWords.swift`, which is the only file in the project that
creates a file at all.

#### Two things the implementation found that the spec did not anticipate

**A source's word is not always one word.** "Google Maps" is two, and a constellation cannot
span a space, so a derived word is split on non-letters and each run of two or more letters
becomes its own entry: tap form lowercased, insertion as written, which is the same
arrangement that lets `dont` insert `don't`. A single-letter run is dropped, because a
middle initial as an entry competes with `a` and `I` on every one-tap bar there is.

**Half the apps on a phone are named with ordinary English words, and adding them again
would have been visible.** `Photos` and `photos` are different entries — the insertions
differ by a capital — so without a check, typing `photos` offers both, and the second bubble
is the same word with a capital letter. `KeyboardController.rebuildLexicon` skips a derived
entry whose tap form the bundled list already answers with the same word, and
`anAppNamedForAnOrdinaryWordDoesNotBecomeASecondCandidate` in
`KeyBoredTests/WordSourceTests.swift` asserts it. **That test had to be written with the
word typed second in a sentence**: typed first, the field's own auto-capitalization is
applied to every bubble, both spellings read the same, and the assertion passes on the
broken code.

#### What was not verified

- **No file has been written from the extension on a device.** A.46's boundary applies
  unchanged: a simulator is where an entitlement restriction is least likely to be enforced,
  and Apple's guide gives a keyboard without Full Access "read-only access to containing
  app's shared containers". A write that does not land answers `false` and changes nothing,
  and the keyboard still predicts with the words it was handed for that presentation, so the
  failure shows as a stale count in the app rather than as a broken keyboard.
- **The test bundle cannot exercise the store.** It has no app group entitlement, so
  `containerURL(forSecurityApplicationGroupIdentifier:)` has nothing to answer with. What is
  tested is everything above the file: the role split, what a word becomes, and what the
  controller does with a set of derived entries handed to it directly.
- **A device.** The host-app pass below was on a simulator; nothing has been typed against
  this on a phone.

#### The host-app pass, 2026-09-08

iPhone 17 Pro simulator, iOS 26.5, Contacts' search field, signed build so the app group is
real, identity confirmed from the space bar mark reading `BoreKey 0.0.33` before anything was
read.

- **The container app wrote 27 app names into the app group** and the *App Names* screen
  showed 27, the toggle on, the date, the three buttons and the words listed out.
- **The keyboard wrote 30 recognition words** into `DerivedWords/systemLexicon.json` on its
  first presentation, which is the extension half of the app group working. What those 30
  are was not read.
- **`borekey` typed into the field gave `"Borekey"`, `BoreKey`, `Horsey`** — the app name in
  the middle slot, from a source the bundled English list has never heard of — and a space
  committed `BoreKey` into the field.
- **`photos` typed after it gave `"photos"`, `photos`, `photo`.** No capitalised duplicate,
  which is the base-lexicon check holding on the real path rather than only in a test.

### A.77 — the paste offer's read is cached in a file, because the process it lived in dies

**The defect.** The paste read happened too often. It ran on any presentation, when one read per
copy would have been enough. On the build tested, it still pasted every time the app switched. On
where the text should live, the decision is a file in the app group with protection class
complete-unless-open and no keychain: the text should be encrypted at rest, and iOS's own mechanism
does that, so it is not reimplemented here.

**The cause was already measured, one appendix away.** A.49 recorded that `viewDidLoad` runs
on every presentation of the keyboard, which is the same statement as: the extension is a
process that iOS tears down and rebuilds. `BarRule.cachedPreview` was a `private var` in
that process. So the cache that made the read one per copy within a presentation was empty
at the start of every presentation, and switching apps builds a new host, a new extension
process and a new empty cache. What looked like pasting on every app switch is
iOS's own read alert or banner, once per process, exactly as designed.

**The clipboard's identity is `changeCount` and there is nothing else to key on.** A.49 read
the iOS 26.5 SDK for a timestamp, an age or a "set at" on `UIPasteboard` and there is none.
So a stored text is good exactly while that number has not moved, which is the same rule the
in-memory cache already used and is why the persisted one needs no expiry.

**The protection class, quoted rather than recalled.** Read from Apple's documentation on
2026-09-08 through the docc JSON rather than from memory.
`NSData.WritingOptions.completeFileProtectionUnlessOpen`, at
`https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotectionunlessopen`:
"your app cannot open the file to read it or write to it when the device is locked, but your
app can create new files with this class. If one of these files is open when the device is
locked, your app can read and write to the opened file." `FileProtectionType.completeUnlessOpen`,
at `https://developer.apple.com/documentation/foundation/fileprotectiontype/completeunlessopen`:
"Files with this type of protection can be created while the device is locked, but once
closed, cannot be opened again until the device is unlocked."

**That is the right class for this access pattern and the argument is short.** The keyboard
opens the file fresh on each presentation and closes it; it never holds it open across a
lock. A write while locked is allowed, so a copy made on the lock screen is still noted. A
read while locked fails, and a failed read is a cache miss, which degrades to exactly the
behaviour this appendix is fixing rather than to an error.

**A read that saw nothing is not written down, and persisting made that rule matter more.**
iOS answers the first read of an item with `nil` while its alert is up, and the answer
arrives on a later read once the person allows it. A cached `nil` in memory made the refusal
last one presentation; on disk it would last until the clipboard changed. `previewText()`
stores successes only.

**The file is deleted when the setting leaves the preview state.**
`KeyBored/ContentView.swift` calls `SharedPasteCacheStore().clear()` from the `Paste
button` setting's `onChange`, so the text of what you copied does not sit in the container
after you have said you do not want it shown. In the other two states nothing reads the
clipboard's contents, so nothing is written.

**What is in the repository as of this appendix.** `Shared/PasteCache.swift` holds the
`PasteCache` value, the `PasteCacheStore` protocol and `SharedPasteCacheStore`;
`Shared/BarRule.swift` takes a store and consults it in `previewText()` before the
pasteboard; four tests in `KeyBoredTests/PasteOfferTests.swift` assert that a warm store
answers a freshly built rule without touching the clipboard, that a store holding another
clipboard's answer is not used, that a withheld read is not stored, and that clearing
makes the next rule read again. The suite is green at 241 tests.

**What was observed on 0.0.36.** On a build carrying this, typing stopped repeating the read.
What that is evidence of is the symptom. Nobody observed
the file being written, read back, or protected while the device was locked, and the
symptom going away is consistent with the cache working and with other things, so the
mechanism below stays a derivation.

**What is not established.** None of the mechanism has been measured on a phone. Every test above runs
against a stub store, because the test bundle has no app group entitlement and
`SharedPasteCacheStore` is a no-op inside it — so what is verified is the rule's behaviour
given a store that works, not that the file is written, read back, or protected as documented
on a device. The claim that this ends the repeated alert is a derivation from A.49 plus the
tests, and what stands beside it is the observation above rather than a measurement of the
file.

### A.78 — which symbols break a word, measured against stock, and the rule that replaced ours

**The report.** Some symbols that should not break words for text correction were missing, with
`*` given as one example. The list was measured rather than taken from that one example.

#### How it was measured

Stock's English keyboard, in Messages, on the iPhone 17 Pro simulator running iOS 26.5, on
2026-09-08. Every key on the `123` and `#+=` planes: ten digits, `- / : ; ( ) $ & @ "`,
`. , ? ! '`, `[ ] { } # % ^ * + =` and `_ \ | ~ < > € £ ¥ •`. Two probes per symbol, each
typed by `tap` at the key centres in `tools/keys.sh`, each read off a screenshot of the
field and the suggestion bar.

- **In front of a word:** the symbol, then `teh`. What the bar offers says whether the word
  after the symbol is still a word stock will correct.
- **Inside a word:** `teh`, the symbol, then `x`. The left bubble says whether the symbol
  joined the token or started a new one, which is the question `continuesAWord` asks.

**Two instrument faults, both found by a control.** The first: a word at the start of a
message is auto-capitalized, and stock does not correct a capitalized word — so the first
medial pass measured capitalization and not punctuation. Typing `go ` first fixes it, and
the two passes disagree for `.` and `,` in opposite directions, which is how it was caught.
The second: `teh` is useless for measuring *this* keyboard, because a constellation typed
dead centre spells `teh` perfectly and the commit policy is right to leave it alone. Every
reading of ours uses `hrllo`.

#### What stock does with a symbol in front of a word

**Correction offered, and highlighted, so the space applies it:** `-` `:` `;` `)` `,` `{`
`€` `'`.

**Correction offered but not highlighted:** `(` `"` `}` `~` `£` `¥` `•`.

**No correction at all:** `/` `$` `@` `.` `?` `!` `[` `]` `#` `%` `^` `*` `+` `=` `_` `\`
`|` `<` `>`, and every digit.

**It is not a clean rule and that is the finding.** `{` corrects and `[` does not; `€`
corrects and `$` does not; `)` corrects and `(` only offers. Stock decides this with a
language model reading the whole context, so the split cannot be copied as a character
class, and the parts of it that look principled — closing marks correcting, symbols that
appear in filenames and URLs not — do not hold across the whole set.

#### What stock does with a symbol inside a word

**Joins the token**, so the letters in front of it are not a finished word: `'`, `&`, and
every digit. The left bubble reads `"teh&x"` and `"teh1x"` whole.

**Ends the token** — every other symbol measured. The left bubble reads `"x"`.

**We match on the apostrophe and differ on digits and `&`**, which this keyboard treats as
boundaries. Left as it is, deliberately: making a digit word-medial would *withhold* a
correction this keyboard gives today, which is the opposite of what was asked for, and
the boundary-drops-the-correction defect is recorded in A.27.

**This one is closed rather than queued**, so that the table above is not read as a list of
things to go and match: it was decided on the ground that matching
stock here would move against the thing that was asked for. The measurement is recorded so
that whoever wants stock's behaviour knows what it costs, not as an open item. The other
divergence the sweep found — the word after a leading symbol is capitalized here and not on
stock — went the other way and is tracked separately, because nothing is bought by it.

#### What this keyboard did, and what it does now

Measured the same day in the same field with BoreKey 0.0.35: `-hrllo` gave `"-hrllo"` and
two empty slots, where stock gave `the`. **The cause was not the symbol set.** A run reaches
across a symbol so that a text replacement can span one (A.74), and
`WordInProgress.constellation` is nil for any run with a struck character in it, so
`Predictor.bar(for:)` had no prediction
to make for the whole run — for *every* symbol, not for some list of them.

So the fix is not a set of characters. **The bar is now about the word the run ends in**,
which is `WordInProgress.tail`: the taps after the last character that does not continue a
word, with the characters in front of them carried along on each bubble so that what a
bubble shows is still exactly what tapping it types. `*hrllo` offers `*Hello` and `*Jello`.
A word with a character the matcher never scored inside it — `don't`, `hello2` — still
has a literal and no prediction, because there is still no constellation to read.

**Casing moved with it.** A run's casing is the casing of its first character, and that
character may be a symbol, which takes no case: correcting `*Hrllo` through the run's casing
put `*hello` in the field and took back a capital the person typed. `wordCasing` records the
casing of the word the run ends in, `Predictor` puts it on the bar and on the commit, and
the four places in `KeyboardController` that used to case the result no longer do — what is
shown and what is typed are now decided in one place.

**Verified on the device**, Messages, iPhone 17 Pro simulator, 2026-09-08, with the space
bar mark read first: `*Hrllo` gave `"*Hrllo" | *Hello | *Jello`, and the space committed
`*Hello`.

**This keyboard is now more permissive than stock, on purpose.** Stock offers nothing after
`*`, `#`, `%`, `_` and the rest of the third list above; we offer a prediction after every
symbol. That is what was asked for, it is the same rule for all of them rather than a list
nobody can derive, and it takes nothing away.

#### What was not established

- **Whether stock's correction after a symbol depends on the symbol at all**, or only on
  what its language model makes of the whole string. The two lists above are what was
  observed with one misspelling, `teh`, in one host.
- **The long-press alternates were not measured.** Each of the punctuation keys opens a
  strip, and those characters were not typed. A.55 has the letters' alternates from disk;
  the punctuation planes' alternates are in no file anyone has found.
- **`&` was measured twice and never with a third word.** Two observations, both showing it
  joining the token, is what stands behind that line.
- **Where stock's own rule lives.** `UIKeyboardWordMedialPunctuationCharacters` and
  `UIKeyboardNonstopPunctuationCharacters` are read by `TextInput.framework`, and Arabic
  overrides the first to the empty string in
  `TextInput_ar.bundle/InputMode_ar.plist` — so there is a default and it is compiled into
  `TextInputCore`, not written in any property list English reads. That is why this appendix
  is a screenshot pass and not a `plutil` call.

### A.79 — the stored word list is a set, and the index down the side is SwiftUI's own

**The ask.** Deduplicate the iOS lexicon, and give it the alphabet index down the side that iOS
supports, to make scrolling through it easier.

#### Which of the two bugs the duplication was

**The stored file was read before anything was changed**, on the iPhone 17 Pro simulator,
2026-09-08: `DerivedWords/systemLexicon.json` in the app group container held 30 words and
30 of them were distinct. Counts only were printed and no word was, on the standing rule
that a person's contacts do not enter a log or a scratchpad.

**So the repeat that was reported was not reproduced here**, and what follows is a
derivation rather than a measurement of a device. `SupplementaryLexicon` appended one word
per entry iOS handed over and nothing deduplicated anywhere: not on write, not on read, and
not in the screen, which renders the stored array with `ForEach(words, id: \.self)`.
Two entries carrying the same word therefore stored it twice and listed it twice, and
duplicate ids in a `ForEach` are their own defect besides.

**One thing this deliberately will not fix**, and it is worth raising if the repeat
survives: two spellings that differ only in case are two different words to this keyboard —
`Photos` and `photos` insert different text, which A.76 measured — so they are both kept.

#### Where the rule lives now

`WordList` holds its words sorted with no word twice, and both of its initializers put them
in that shape, decoding included: a file written before this reads back clean rather than
waiting for the keyboard's next presentation to rewrite it. `SupplementaryLexicon` now
reports what iOS said in the order iOS said it, because sorting in two places is two rules
that have to agree.

**The order ignores case, and that is what the index needs.** A plain `sorted()` puts every
capitalized word in front of every lowercase one, so `Adam`, `adam` and `Zoe` come out
`Adam, Zoe, adam` and the letter A gets two sections with Z between them.
`caseInsensitiveCompare` with a tie-break on the ordinary comparison keeps it a total order,
so a reshuffle still cannot read as a change, which is what `DerivedWords.replace` needs in
order to decide whether anything happened. The localized comparison was passed over on purpose: the
file is written by the keyboard and read by the app, and an order that moved with the locale
would rewrite the file for nothing.

#### The section index is first-class SwiftUI as of iOS 26

Read from Apple's documentation on 2026-09-08, and this project's deployment target is
26.0, so no availability check is involved and no UIKit is.

- `func sectionIndexLabel(_ label: Text?) -> some View`, iOS 26.0,
  `https://developer.apple.com/documentation/swiftui/view/sectionindexlabel(_:)`: "Sets the
  label that is used in a section index to point to this section, typically only a single
  character long."
- `func listSectionIndexVisibility(_ visibility: Visibility) -> some View`, iOS 26.0,
  `https://developer.apple.com/documentation/swiftui/view/listsectionindexvisibility(_:)`:
  "Changes the visibility of the list section index." Its discussion is what decided the
  code: "By default, the list section index is visible if the list contains any sections
  with an index label", and "The index only shows labels for sections with a modifier".

**So the modifier is not written.** Labelling the letter sections is the whole change: the
index appears by default, and the three sections above it — the switch, the counts, the
buttons — carry no label and so do not appear in it, which is the same sentence in the same
document rather than a thing to arrange.

**Verified in the app on the simulator**, 2026-09-08: the words are grouped under one header
per letter and iOS draws the index down the trailing edge. A word that does not begin with a
letter goes under `#`, which is where the Contacts app puts one; the test simulator's list
has none, so that branch is asserted in the suite and has not been seen on a screen.

### A.80 — a symbol clears the automatic capital, and three marks do not

**Where it came from.** Not a report: it fell out of the A.78 sweep, where stock typed
`*teh` and this keyboard typed `*Teh` in the same field. It was queued on the ground that identity
with stock is the standing goal and nothing was bought by the divergence.

#### What stock does

Measured in Messages on an iPhone 17 Pro simulator running iOS 26.5, 2026-09-08, from the
same 45 captures as A.78 plus three more taken for this.

- **At the start of a message, a symbol drops the capital.** `-teh`, `*teh`, `#teh`, `.teh`,
  `[teh`, `{teh`, `1teh` and the rest all come out lowercase.
- **Three keys leave it standing:** `(`, and the two quote keys, which insert `“` and `‘` at
  that position. `(Teh`, `“Teh`, `‘Teh`.
- **They carry a capital rather than creating one.** `Hi. (teh` gives `Hi. (Teh`, and
  `go (teh` gives `Go (teh` — the mark declines to end the sentence the terminator began,
  and invents nothing mid-sentence.

**A bracket is not an opening mark for this purpose**, which is the line that stops the rule
being guessed rather than measured: `[` and `{` both come out lowercase.

#### What this keyboard did

`updateAutoShift()` ran after a letter, a space, a return, a delete and a paste, and not
after a struck character. So the one-shot armed for the start of a message sat there through
the symbol and capitalized whatever came next. It was not a rule about symbols at all —
there was no rule, and the shift simply survived.

#### The rule now

`updateAutoShift()` is called on the symbol path like every other, and `beginsASentence`
looks through `KeyboardController.sentenceOpeners` — `(`, `"`, `'` and the two curly opening
quotes — rather than stopping at them. Both spellings of each quote are in the set because a
field with smart punctuation switched off inserts the straight one.

**Verified on the device**, Messages, BoreKey 0.0.38, space bar mark read first: `*teh`
lowercase, `(Teh`, and `Hi. (Teh`. Three tests hold it, and the three tests written for A.78
that asserted the old capital were changed — the one about a capital surviving a correction
now strikes shift, so that it is testing a capital the person asked for rather than one the
field armed.

#### What was not established

- **Fields other than a message field.** Everything here was measured in Messages, which
  asks for sentence capitalization. A field asking for `.words` was not measured, and the
  opening-mark rule is not applied to `beginsAWord`.
- **Whether stock's set is exactly these three.** They are the three of the 45 keys on the
  two symbol planes that left the capital standing. The long-press alternates were not
  typed, so a mark reachable only by holding a key — `‹`, `«` — is unmeasured.

### A.81 — the list of words kept over a correction, and the privacy line it moves

The request was for a recorded list of verbatim suggestion skips: each tap on the left-most
suggestion, which is shown exactly as typed.

#### What a skip is, and the half of the definition that is a reading

A tap on the left bubble while the middle bubble is offering a correction. Two halves:

- **The bubble** is the left-most suggestion, exactly as typed, as the request put it.
- **The prediction condition** is a reading, not part of the request. The request's phrase is
  "suggestion skips", and a tap on the left bubble with an empty middle slot skips nothing — the left bubble was the only thing
  offered. It is one condition in `KeyboardController.commitBubble` and one test
  (`tappingTheLeftBubbleWithNoPredictionRecordsNothing`), so it is cheap to widen if every
  left-bubble tap was meant.

Nothing else records: taking the correction, taking the runner-up, and committing on the
space bar all record nothing, each with its own test in `KeyBoredTests/VerbatimSkipTests.swift`.

#### What is stored

A `WordList` — the distinct words, sorted, plus the date the list last changed — in
`VerbatimSkips.json` in the app group. **No timestamps and no counts.** A per-skip time
would be a record of when somebody typed and a count a record of how often, and the list of
distinct words is what was asked for without either. The word stored is the bubble's own text,
casing included, because that is what "verbatim" means here and what a person reading the
list expects to see.

Capacity is 1,000 words and reaching it stops the recording. Dropping the oldest instead
would require keeping the order they were typed in, which is the recency information the
paragraph above says this file does not hold. The screen says when the list is full.

#### The protection class, and what is not established

`.completeFileProtection`, which is stricter than `PasteCache`'s
`.completeFileProtectionUnlessOpen` (A.77). The paste cache has to be writable while the
phone is locked because a copy can happen then; this file is only ever written by a tap on
this keyboard.

**Not established: whether a custom keyboard can be presented while the device is locked.**
Nothing here was measured on a locked device. The code does not depend on the answer — a
write that fails leaves the word unrecorded, which is the harmless direction — and the
docstring in `Shared/VerbatimSkips.swift` says so rather than claiming the case cannot arise.

One thing the class does force: a read that fails while locked is indistinguishable from
there being no file, and treating the two alike would replace the whole list with the one
word just typed. `record(_:)` asks `FileManager.fileExists` separately, which reads the
directory entry rather than the file, and does nothing when the file is there and did not
decode.

#### The change to PRIVACY.md, which is the part to read

`AGENTS.md`: "If a change would make any line of `PRIVACY.md` untrue, that is the change to
think hardest about." This is that change. The line was **"Nothing you type is written
down"**, one of the strongest in the file, and it is now false whenever somebody switches the
setting on. Four things follow, and all four are properties of the code rather than of the
document:

1. **The setting is off when nobody has said.** Every other default in `SharedSettings` is
   chosen for the feature; this one is chosen against it. An update to a build carrying this
   records nothing for anybody who does not go and ask for it.
2. **The list did not reach the prediction** — until 0.0.53 reversed exactly this; see the 0.0.53 section below. Through 0.0.52, `DerivedWords.entries()` was the
   whole of what the keyboard added to the bundled list and `VerbatimSkips` was not reachable
   from it, so *The keyboard does not learn* held by there being no path rather than a switch.
3. **The switch is a setting and the words are a file**, which is the same split the word
   sources have and the reason `SharedSettings` can still say no word you typed crosses it.
4. **The document was rewritten rather than annotated.** The short version, the storage list,
   the writer count, the memory section and the learning section all changed, and a new
   *Words you kept* section carries the whole account. The writer count went from two to
   three and the storage list from six places to seven; both are the numbers
   `grep -rn "\.write(to:\|createFile\|FileHandle" Shared KeyBored KeyBoredKeyboard` prints
   as of this commit.

One line already in the file was corrected on the way past: `DerivedWords` was described as
"the only file in the project that creates a file at all", which stopped being true when the
paste cache shipped on 2026-09-08. It creates the only directory, and now says so.

#### 0.0.53 — the kept words now reach the prediction, on the owner's ruling

The account above is the feature as it shipped through 0.0.52: recorded but inert, point 2.
The first device use found the gap: a word tapped to remember it was still corrected to the wrong
thing when typed again moments later. The behaviour was by design, so the privacy tradeoff was put
to the owner, who ruled that the feature should optionally remember the words the person corrects.

**What the fix is.** A kept word becomes a lexicon candidate tagged `EntrySource.userAdded`.
The matcher ranks purely by tap distance (`ConstellationMatcher.ranked`), so typing a kept
word's exact letters is a zero-distance candidate that wins, and wins its ties by being the
plain reading — the same way a contact name or a text-replacement expansion wins. No ranking
code changed: a word winning is a word being a candidate. `VerbatimSkips.entries()` is the
path, gated by the same `recordsVerbatimSkips` switch as recording, so one switch turns the
remembering and the predicting on and off together. `KeyboardController.rebuildLexicon` folds
it in, `init` folds persisted words before the first keystroke, and a freshly kept word is
folded in at the moment of the bubble tap so it wins moments later — the bug's own phrasing.

**One deliberate difference from the derived sources.** Those are inserted only where the
bundled list does not already answer the tap form with the same word (the capital-duplicate
guard `rebuildLexicon` applies to derived entries). The kept words are inserted without that
guard: a person chose the exact spelling, so a kept `iphone` should compete even where the
bundled list carries `iPhone`, and `Lexicon.insert` drops a truly identical entry so a word
already known is a no-op. The guard is for the bulk machine lists iOS hands over; a handful
of corrections is the opposite case.

**What did not change.** No frequency model and no count of how often you type a word: the
keyboard learns the specific words you corrected and nothing about how you write. The switch
is still off by default. Tests: `aKeptWordWinsWhenTypedAgain` and
`withTheFeatureOffAKeptWordIsStillCorrected` in `KeyBoredTests/VerbatimSkipTests.swift`.
`PRIVACY.md`'s learning section now carries the one exception and its *Words you kept*
section says the kept words are predicted from; open question 1 in section 10 is decided for
this case.

#### Verified on the device

iPhone 17 Pro simulator, iOS 26.5, Messages, BoreKey 0.0.38 signed, space bar mark read
first. Switch on, type `dont`, tap the left bubble: `VerbatimSkips.json` in the app group
reads `{"changed":810582100.180925,"words":["Dont"]}` — one word, cased as the bubble drew
it. Then `hrllo` with the middle bubble tapped, and `teh` committed on the space bar: the
file is unchanged after both. The app's screen reads 1 word with the date, lists it under
`D`, and *Clear* deletes the file.

#### The default is an assumption, not a stated instruction

The request did not say whether recording should start on or off. Off is the default here, on the
ground that turning it on is what makes the strongest sentence in `PRIVACY.md` stop being true of
a phone. It is one line in `SharedSettings` if the other default is wanted.

### A.82 — the paste offer is held to a little over half the strip

The request was to limit the paste preview to about one half to three fifths of the width of the
bar when the paste suggestion is showing, so there is room for larger text. Two spots in the
request are transcription noise, and the reading used here is "the width of the bar" and "larger".
The room was for the person, not for sharing: **nothing is going in the space**, which is why
this appendix has no second half about what fills it.

#### What changed

`KeyboardView.pasteOfferWidthFraction` is 0.55, the middle of the range requested, and it was
0.9. It holds the **control** and not the words inside it: the control is the label plus
`pasteOfferInsets` on each side, so the constraint takes the fraction and subtracts them.
The pill is the thing a person sees, so the pill is the thing the fraction is about.

#### The truncation had to change with it, and this is the part worth reading

The preview was cut at `previewCharacterLimit`, 32 characters, described in the code as "a
little under half the strip at the reference width". That worked only because the offer could
take nine tenths of the strip: our own cut always fell first, and the label's
`.byTruncatingTail` was a backstop nothing reached. **At 0.55 there is no character count that
is right at every width and for every string** — `MMMMMMMM` and `iiiiiiii` are the same eight
characters and not the same distance — so a count generous enough for narrow text would let
the label truncate wide text, and the label's truncation takes the closing quote off and
leaves an unbalanced one. That is the exact defect `previewLabel` was written to prevent.

So the cut is by width: `previewLabel(for:within:)` measures candidate strings in the label's
own font and halves down to the longest prefix that fits. The width it is given comes from
the same fraction the constraint is built from, less the insets and less what the glyph and
its thin space take, so the cut and the box it has to fit in cannot disagree. A non-positive
width means the view has no width yet, in which case nothing is cut and `layOutBar` asks
again once it has one.

`previewCharacterLimit` is gone rather than kept beside the new rule. Two rules that can
disagree about the same thing is the shape `AGENTS.md` forbids.

#### Verified on the device

iPhone 17 Pro simulator, iOS 26.5, Messages, BoreKey 0.0.39 signed, Full Access on, *Paste
button* at **On (with preview)**, space bar mark read first. Clipboard set to "The quick brown
fox jumps over the lazy dog and keeps on going". The strip drew
`Paste “The quick bro…”` with the closing quote on it. The label's ink measures 589px of a
1206px strip, so the control is 589 + 2×24 = 637px, or **0.53 of the strip** — inside the
requested range, and under the 0.55 allowance because a cut lands on a whole character rather than
exactly on the limit.

### A.83 — a word can be taken out of a list, and one of the two lists has to remember it

The request was for the ability to delete entries as well as to view them. The design has a rule
that the middle steps of that exchange explain.

#### The two screens are not the same problem

- **Words you kept.** Nothing regenerates the list — a word is on it because somebody pressed
  the keys — so a removal is a plain deletion and nothing is remembered. Keep the same word
  over a correction again and it is saved again, which
  `aRemovedWordIsSavedAgainIfYouKeepItAgain` asserts. Taking the last word out deletes the
  file, so emptying one at a time and pressing *Clear* leave the same state.
- **Words from iOS.** `requestSupplementaryLexicon` hands the whole lexicon over at every
  presentation, so a word merely dropped from the stored list is back within seconds. The
  delete would look like it worked and not have, which is the error state that looks like
  success.

#### What is stored, and the rule that keeps it bounded

`DerivedList` holds two lists: `all`, everything the source last yielded, and `removed`, the
ones you took out. `words` is the first minus the second and is what both the screen and
`entries()` read, so they cannot disagree about which words are in.

**A removal is pruned at every rebuild to what the source is still offering.** `replace(_:for:)`
keeps only the removals the incoming list still contains, so `removed` is always a subset of
`all`. The consequence is the one worth stating: **this file can never hold a name after the
contact it came from is deleted**, and what it records is only which of the words on offer
right now you said no to. Without the pruning a removed word would sit there forever, which
is a name outliving its contact and worse than the list it was removed from.

`PRIVACY.md` says both of those in the same terms, and
`aRemovalGoesWhenTheSourceStopsOfferingTheWord` is the test.

#### The file format did not break

`removed` is read with `decodeIfPresent` under the same top-level keys the old `WordList`
file used, so a list written by 0.0.38 or earlier decodes with nothing removed rather than
failing and leaving the screen empty until the next presentation.
`aStoredListFromBeforeRemovalsDecodesWithNone` holds it.

#### Two decisions that were reversed, recorded because they will otherwise be re-derived

- The iOS list was excluded from the feature: only the kept words are learned, and the list iOS
  provides is disabled for it.
- The removals design was then approved for implementation, and it is the design above.
- Dropping the file entirely was then proposed, since the OS provides the words at every
  presentation. **The keyboard indeed never needed the file**, because the extension is handed the
  lexicon at every presentation. But the file is what the *container app* reads, and the app cannot
  ask iOS for the lexicon, so dropping it would take the *Words from iOS* screen, its count, its date
  and its export with it. The decision was to keep the screen and the cache. The next person to
  notice the keyboard does not need that file has the answer here.

#### Verified on the device

iPhone 17 Pro simulator, iOS 26.5, BoreKey signed, 2026-09-08. The stored file was in the
old format — `{"changed", "words"}`, 30 words, no `removed` key — so the migration and the
feature were measured on the same run.

1. The *Words from iOS* screen opened with its section index intact, which is the old file
   decoding as a `DerivedList`.
2. Swiping a row and tapping Delete rewrote the file as `{"changed", "removed", "words"}`
   with `words` still 30 and `removed` 1: what was offered is kept and the refusal is beside
   it, rather than the word being cut out.
3. Presenting BoreKey in Messages — space bar mark read, `BoreKey 0.0.40` — left the file at
   30 and 1, so the removal survived a rebuild from the live lexicon rather than being
   refilled.
4. The app's row then read **29**, which is 30 less the one removed.

**No word from that list is quoted here or anywhere else in this repository**, and the checks
above are counts and key names for that reason: the list is mostly names out of somebody's
contacts.

### A.84 — a switch that came back off, and the five copies of the store behind it

The report was that the words-you-kept switch could not be enabled in 0.0.42, and that it turned
back off on exit and return. That reads as an architecture problem, state held in the wrong place
rather than behind a deep module. The diagnosis was right, and this is the measurement that says
how.

#### What was measured, and how

An iPhone 15 Pro Max simulator (iOS 26.5), the container app at `5dc5962`, unsigned.
Every reading is the control's own accessibility value, read through the Simulator's macOS
accessibility bridge — a `Toggle` is an `AXCheckBox` with subrole `AXSwitch` and a value of
`0` or `1`, a row is an `AXButton` whose description is its label and its trailing text —
and every press is `AXPress` on that element. The store was read off the suite's plist after
each step. Screenshots were not used for any reading below.

1. Enter *Words You Kept*; the switch reads 0. Press it: the switch reads 1 and the plist
   has `skips.record => true`. Pop: the front page row reads "Words You Kept, Off". Re-enter:
   the switch reads **0** while the plist still says true. That is the report.
2. Kill and relaunch: the row reads "Words You Kept, None" and the switch reads 1. The write
   had landed and survived; only what was drawn was wrong.
3. The distinguishing read. With the store true, press the switch off (plist false). Pop
   and re-enter touching nothing else: the switch reads **1**. Then flip *Key Press Haptics*
   on the front page, which re-evaluates the front page's body, and re-enter: the switch
   reads 0, correct.

#### What that means

`KeptWordsScreen` held `@State private var recording = SharedSettings.recordsVerbatimSkips`.
The seed is taken when the value is built, and the value is built when the front page's body
evaluates the `NavigationLink { KeptWordsScreen() }` closure — not when the screen appears.
So the switch showed whatever the store held the last time the front page happened to
re-render, and re-seeded only when some other state on the front page changed. The row was
the same defect on a different schedule: a `@State` summary refreshed in an `.onAppear`
attached to the `NavigationStack`, which stays on screen when a child is pushed and so
fires once per launch and never on pop. Every control on the settings surface — haptics,
the paste offer, both *Use These Words* switches, the kept-words switch, the five cursor
sliders — held its own copy on the same pattern, so the defect was expressible on all of
them; the two on the front page could not show it only because the front page persists.

Neither of the two candidates carried in beforehand was it. The row was stale, but not
because `onAppear` failed to fire on pop — it was never going to, being on the stack. And
the write was never dropped: the plist had every value asked for, before and after a
relaunch.

#### The fix

`KeyBored/AppSettings.swift`: one `@Observable` object owned by the front page and handed
down through the environment. Every setting on it is computed — read from `SharedSettings`
on each access, written through on each set, with the observation registrar told by hand —
so there is no value anywhere in the app to go stale. The word lists, which cost a file read,
are stored on it and reloaded by the one object that also performs every mutation, and
re-read whole when the app comes to the front. The views hold no settings state at all; the
`onChange` syncs, the `onAppear` refresh and the per-screen `init` seeds are gone.

#### Verified

Same device, the fixed build, the same accessibility readings. Switch on: row "None" after
pop, switch 1 on re-enter. Switch off: row "Off", switch 0 on re-enter. Switch on again:
row "None". Relaunch: row "None", switch 1. *Use These Words* off: row "Words from iOS,
Off" after pop; on again: "Words from iOS, None". *Key Press Haptics* on and off from the
front page, plist following. The suite: 274 tests, all passing.

#### An instrument fact, so nobody reads it as a device fact

An unsigned simulator build carries no entitlements, so on that simulator there is no shared group
container: the app's `UserDefaults(suiteName:)` writes into the app's own data container and
the keyboard extension's into its own. Settings do not cross between app and keyboard on
such an install. Whether the app group is reaching the signed product is a different
question, answered by `codesign -d --entitlements` on the archive and not by this device.

### A.85 — the literal keeps every shift, a tie is a tie, and the boundary that neither settles

The report was a screenshot of `URLs` typed with the middle bubble offering `Burls`, and it
described the caps as stripped from what was typed. A reproduction, run
before this work on the 402pt geometry at dead-centre taps, gave literal bubble `Urls` and a space
commit of `correction("Irks")`. So there were two defects under one report, and the description of
the stripped caps says which one was seen. This appendix fixes both, verifies them, and
records a third fact the host measurement produced, which is not fixed here.

#### 1. The casing collapse — what was seen

`WordInProgress` kept one `WordCasing` for the whole word, read from its first character:
`.lower`, `.capitalized` or `.upper`. Three separate one-shot shifts on `U`, `R` and `L`
became `.capitalized`, and the literal — the bubble whose entire contract is "exactly what
you typed" — was that summary applied to the lowercase letters: `Urls`. A space committed
the same string.

**The fix.** A shift is a fact about a tap, and it is carried with the tap: `Element.tap(_,
shifted:)`. The literal is those letters with those shifts, letter by letter, and a segment
of the word carries the text as typed. `WordCasing` stays, and it governs replacements
only — a lexicon word is lowercase and has to be dressed in the casing of the word it
replaces, and a summary is the right thing for that: `hrllo` under caps lock corrects to
`HELLO`, `Hrllo` at a sentence start to `Hello`. `displayLiteral` is gone, because there is
no longer a second way to spell the literal. `bar(for:)`, `commit(for:)` and
`documentDidChange` all read `word.literal`.

#### 2. The float tie — what the reproduction found underneath

`Predictor.correction(for:)` compared the best edit-free candidate's cost against the slack
as raw doubles. At dead-centre taps `urls` reaches `irks` at 1.9999999999999996 — `u`→`i`
and `l`→`k`, one key each, summed — against a slack of exactly 2.0, and `<` read three ulps
as a win. A.22 had recorded the two-letter form, `np`→`no` and `pw`→`ow` at
0.9999999999999997 against 1.0, and the comment above the comparison called it "a known
limit of the rule, not a defect in it". Which side of the boundary a four-letter acronym
landed on was the rounding direction of a float sum: `urls`, `ios`, `sdk`, `gps`, `pdf`
under, `faq`, `ceo`, `fbi` over.

**The fix.** The comparison is made on the grid ranking already compares on,
`Tuning.comparableCost` (renamed from `rankedCost`, because "ranked" named one caller of a
resolution that belongs to every comparison). A millionth of a key is far above summation
noise and far below anything a finger means, and it is stated once. Not a tolerance: a
tolerance is not transitive. `np`, `pw` and `urls` at dead centre are now ties and stand.
`anArithmeticTieIsATie` asserts the premise — that each is within 1e-9 of the slack and is
not an exact double tie — so the test cannot pass vacuously if the geometry or the lexicon
moves.

#### 3. The geometric boundary — what the host measurement found, and did not fix

Verification of the fixed build in a host, and the same taps scored offline through a
driver compiled against `Shared/` at 430pt (the driver is a scratch copy of the
reproduction's shape):

- iPhone 15 Pro Max simulator (430pt, iOS 26.5), Messages, an iMessage conversation, BoreKey as the
  active keyboard, taps posted as HID mouse events at the drawn key-cap centres measured
  from a screenshot and rounded to integer points — within 0.4pt of the centres the
  geometry holds. Field read through the Simulator's accessibility bridge. Typed `U`,
  shift, `R`, shift, `L`, `s`: field `URLs`, bar literal `URLs`. Space: field **`Irks `**.
  The unfixed build gave the same `Irks `.
- The driver at those points: `irks` 2.043511 against a slack of 2.046665. At exact
  centres: 1.9999999999999993 against 2.0, literal stands.

The reason is the metric. `normalizedManhattan` is a sum of `|dx|` and `|dy|`. For a rival
one key to the side, a tap that leans toward it by `d` lowers the rival's cost by `d` and
raises the literal's by `d`, so the gap closes by `2d`; a tap that leans away moves both
costs by the same amount and the gap stays exactly one key. Per position the rival can gain
up to a whole key and the literal can gain nothing. So a word whose best rival differs by
one adjacent key in half its positions — two of four, one of two — sits exactly on
`0.5 × taps` at dead centre and under it for any real touch that leans toward either rival
by any amount at all. The float fix settles the measure-zero case; the touch decides the
rest, and it can only decide one way.

At the same integer points, per the driver: `URLs`→`Irks`, `PDFs`→`Odds`, `SDKs`→`Asks`,
`NASA`→`Mass` are rewritten; `iOS`, `HTML`, `APIs`, `TVs`, `URL`, `NYC` stand. `urls` is not
in the bundled 2of12inf list, so A.16's "a word you actually typed is never replaced" does
not reach it; `irks`, `odds`, `asks` and `mass` are.

**Stock, measured on the same host at the same points.** Switched to the system keyboard
with the Next-keyboard button; its caps measure at the same centres within 0.3pt. `URLs`
then space: field `URLs `, the bar showing only the quoted literal “URLs” and no candidate.
`urls` then space: `urls `, bar “urls”. Stock offers nothing and rewrites nothing for these
taps, in both casings.

**Decided: no special case.** So no tolerance, no slack change and no lexicon patch aimed at
`urls`. The two causes are general: a word a person has kept is not available to win (Words You
Kept never reach prediction, by design, and changing that waits on the owner's `PRIVACY.md`
wording), and `urls` is not the plural of anything the bundled list knows because `url` is not in
it. Until one of those lands, `URLs`
+ space → `Irks` stands as a known defect, and the rework carries it as a fact rather than
as an open question. One more thing the host showed, which is a different defect and
reported separately: the bar offered `Burls` and `Curls` while the space committed `Irks`,
a word on neither bubble.

#### Verified

- `MatcherTests`: `theLiteralKeepsEveryShift` (`URLs` literal, bar and commit; `HRLLO`→
  `HELLO`; `Hrllo`→`Hello`), `anArithmeticTieIsATie` over `urls`, `np`, `pw`; the fixtures
  that expected `np`→`no` and `pw`→`ow` now expect the literal. 276 tests, all passing.
- The driver, old sources at `8108e08` against the fixed tree, same points:
  `URLs` bar literal `Urls`→`URLs`; `APIs` commit `Apis`→`APIs`; `TVs` `Tvs`→`TVs`; `HTML`
  `Html`→`HTML`.
- The host, fixed build, mid-sentence so the automatic capital was off, each letter under
  its own shift: `HTML` then space → `HTML `; `APIs` → `APIs `, bar literal “APIs”; `TVs` →
  `TVs `. The first word of the field came out `IOS` because the automatic capital took the
  `i`, which is A.80's rule and not this one.

### A.86 — what stock's bar draws when a space will take a candidate, and when it will not

The first of the two measurements the bar rework (I12) is gated on: what stock's suggestion
strip looks like when a space is about to replace the typed word, when it is not, and when
the input is a selection rather than a run of taps. A.52 had measured only the
text-replacement case. Measured 2026-09-10 on the 430pt
simulator (iPhone 15 Pro Max, 430pt, iOS 26.5), Messages' iMessage field, the system English
(US) keyboard chosen by name from the globe's long-press list, taps posted at the drawn cap
centres, screenshots at 1290×2796, both appearances. One host, one simulator; nothing below
is a claim about other hosts or a phone. The pixel runs were read with a scanner rather than by eye.

#### What was typed, what the strip showed, and what a space then did

Each word was the first in an empty field, so the automatic capital took the first letter.

| typed | strip before the space | field after the space |
|---|---|---|
| `hellp` | “Hellp” · **Hello** · Hello’s | `Hello ` |
| `teh` | “Teh” · **The** · (empty) | `The ` |
| `xqzt` | “Xqzt” · **Cast** · (empty) | `Cast ` |
| `omw` | “Omw” · **On my way!** · (empty) | `On my way! ` |
| `hello` | “Hello” · Hello’s · Hellos | `Hello ` |
| `URLs` (three shifts) | “URLs” · (empty) · (empty) | `URLs ` |
| `provife`, still typing | “Provife” · **Provide** · Provides | not taken |

Bold marks the capsule described below. **In these seven cases, in this host, every capsule
was what the space committed and every strip without one committed the literal.** That the
capsule is stock's rendering of the decision rather than a decoration on the best candidate
is a derivation from those seven, and it holds no wider than they do. `hello` is the
case that separates the two: a real word gets two suggestions and no capsule, and the space
keeps it. `URLs` gets no suggestion at all, and the space keeps it, which is what A.85
section 3 already recorded. A corrected word in the field carries a light blue underline
(`Hello`, `The`, `Cast`) and an accepted literal does not; that is the host's text view, not
the keyboard, and is noted rather than measured.

#### The capsule

- **Geometry, light**, from `st-hellp-1.png`: a rounded rectangle at x 430–859px, y
  1780–1891px, so 143.3pt wide and 37.3pt tall, its left edge at exactly one third of the
  430pt width. It is the middle slot's full width; it is not fitted to the text. The strip
  behind it runs y 1764–1921px at this column.
- **Colour, light**: strip `(226, 228, 231)`, capsule `(235, 237, 240)`. Text stems outside
  the capsule read `(54, 56, 59)`; inside it `(44, 46, 49)`.
- **Colour, dark**, from `st-dhellp-1.png`, same geometry: strip `(23, 23, 23)`, capsule
  `(115, 115, 115)`. Text stems outside `(172, 172, 172)`; inside `(255, 255, 255)`.
- So the capsule is a lighter fill on the strip in both appearances, and the text in it is
  the primary label colour while the other slots are dimmer. Whether the dimmer slots are a
  secondary label colour or an alpha on the primary was not separated here.
- **The dividers are not drawn when a capsule is.** `hello`, `URLs` and every next-word
  strip show the two hairlines at the slot boundaries; `hellp`, `teh`, `xqzt`, `omw` and
  `provife` show none. Read off the row scans, not the eye: at y 1830 the `hello` strip has
  a 3px run of `(208, 210, 214)` at each boundary and the `hellp` strip has none.
- A capsule with an empty third slot (`teh`, `xqzt`, `omw`) and a capsule with a filled one
  (`hellp`, `provife`) both occur, so the third slot is independent of the highlight.

#### A selection

- **A word selected while it is still the word being typed** (`provife`, double-tapped
  before any space): the strip did not change. “Provife” · **Provide** · Provides before
  the double-tap and after it, `st-sel-0.png` and `st-sel-1.png`.
- **A committed misspelling selected later** (`provife` accepted by tapping its literal
  bubble, then ` abc `, then double-tap on it, `st-sel2-1.png`): the strip drops the
  next-word predictions it was showing (`is · and · has`) and draws **one slot the full
  width of the strip, `Provide`, centred, with hairlines at both ends and no capsule and no
  quoted literal**. The selected word in the field carries the red dotted misspelling
  underline. Same shape in dark, `st-dsel-1.png`.
- **A space with that selection live** replaced the selection with a space: field ` abc`,
  caret before `abc`, no correction applied, and the strip went back to next-word
  predictions (`I · The · I’m`). So for a selection stock offers a replacement and does not
  make it the boundary's decision; the highlight's meaning, "this is what a space takes",
  is consistent with there being no highlight on a selection.

#### What this decides for I12, and what it does not

- The lit slot is the slot the boundary takes: measured, seven for seven. The rework's
  highlight is a full-slot capsule, `(235, 237, 240)` on `(226, 228, 231)` light and
  `(115, 115, 115)` on `(23, 23, 23)` dark, 37.3pt tall, text in the primary label colour,
  dividers withdrawn while it is up.
- A selection is a third strip shape, not a highlighted one: one wide slot, the candidate
  alone, and the boundary does not take it. Whether an extension is told about a selection
  at all is the second measurement and is not answered here.
- Not measured: a selection of a correctly spelled word; a selection spanning more than one
  word; any host other than Messages; whether the capsule's corner radius is the strip's
  own; the exact vertical placement of the capsule against the strip's height in section 2.

### A.87 — a host tells a keyboard extension about a selection, through `textDidChange`

The second measurement I12's rework is gated on: whether any host actually tells a keyboard
extension that text has been selected, and by which of the four `UITextInputDelegate`
callbacks `UIInputViewController` receives. Measured 2026-09-10
on the 430pt simulator (iOS 26.5), with an instrumented copy of the extension built from a
worktree at `fbaccd8` (stamp `fbaccd88bb+`) that overrode `textWillChange`, `textDidChange`,
`selectionWillChange` and `selectionDidChange`, and on each logged the event name with
`textDocumentProxy.selectedText`, `documentContextBeforeInput` and
`documentContextAfterInput`. Read through `simctl spawn … log stream`. The instrumentation is not in the tracked source.

#### What arrived

Three fields in two hosts. Counts over the whole session: `textDidChange` 56 times,
`selectionWillChange` and `selectionDidChange` **0 times**, `selectedText` non-nil 12 times.

- **Messages, the iMessage field** (a text view). Field `Provide abc `. A double-tap on the
  word opened the edit menu and moved the caret; `textDidChange` fired with
  `before="Provide" after=" abc "`, `selectedText` nil. Tapping **Select** in that menu:
  `textDidChange` with `selectedText="Provide"`, `before=nil`, `after=" abc "`. Dragging the
  right handle across ` abc `: nothing during the drag, then one `textWillChange` /
  `textDidChange` pair at its end with `selectedText="Provide abc "`, `before=nil`,
  `after=nil`.
- **Safari, a page `<textarea>`** holding `provife abc`. Double-tap on the word:
  `textDidChange` with `selectedText="provife"`, `before=nil`, `after=" abc"`; the second tap
  of the pair, half a second later, cleared it (`selectedText` nil, `after="provife abc"`).
- **Safari, the address field.** On focus it selects its whole contents, and that arrived
  as `textDidChange` with `selectedText="127.0.0.1:8765/probe.html"`, `before=nil`,
  `after=nil`; a preceding `textWillChange` carried `selectedText=""`, an empty string rather
  than nil.

So a selection reaches the extension, in every field tried, as a `textDidChange` whose
proxy has a non-nil `selectedText`, with the context strings split around the selection. It
never arrives through the two callbacks named for it. The proxy's `selectedText` is the
whole answer; `documentContextBeforeInput` being nil while `selectedText` is set is the
tell that the selection starts at the field's beginning, not that the field is empty.

#### What this decides for I12

- The selection half is buildable: the input the resolution is computed from can become a
  selection without any callback the project does not already override. What changes is
  that `TextDocument` grows `selectedText`, and `documentDidChange()` reads it before
  deciding whether the run it holds is still the text before the caret.
- With A.86: stock draws a selection as one wide slot with the replacement alone, and a
  space does not take it. The rework can offer a selected word's readings and leave the
  boundary out of it, and be consistent with both measurements.
- Not measured: Mail (not installed on this simulator), Notes, a `UITextField` outside
  Safari's chrome, a selection made with a hardware keyboard, and whether the empty-string
  `selectedText` on the address field's `textWillChange` is the field or the framework.
  Every reading is one simulator and one runtime.

### A.88 — the bar renders the decision

The I12 rework, built 2026-09-10 on the ruling in section 8 after A.86 and
A.87 had measured what it depends on. Not a build, not a branch: one commit on `main`.

**What changed.** `Predictor.bar(for:)` and `Predictor.commit(for:)` were two functions over
two rankings: the bar showed the best reading of the taps with edits allowed, the boundary
committed the best edit-free reading under the slack rule, and the two could name different
words. Both are now views of `Predictor.resolve(_:)`, which cuts the run into segments once,
decides each word-ending stretch of taps once (`decide(_:)`: one ranking, the commit policy
`correction(in:for:)` reading that ranking, and the offers filled from it), and returns a
`Resolution` holding the bar and the commit. `CandidateBar` gained `takes: TakenSlot`, a
two-case enum — the runner-up cannot be named — and `taken`, the text a boundary inserts for
the word the bar is about. The controller commits `resolve(word).commit`; the view lights the
middle slot when `takes == .primary` and hides the two rules while it does. The commit policy
itself did not change: every rule in `correction` is where it was, reading the ranking it is
handed instead of making its own.

**What it looked like in 0.0.44, and no longer does.** The pill was later removed in favour of a
semibold weight on the taken word, as section 6.1 records. The paragraph below is the pill as it shipped. A pill behind the middle slot, the slot's full width, 72px tall at
3x like the rules and centred like them, corners of radius half the height, white at 0.31
over the light backdrop and 0.40 over the dark one, the word in it at the primary label
colour. Stock's is 112px tall in the 156px band above its first row, which begins above this
extension's input view (`KeyboardGeometry.systemBandAboveInputView`), so stock's height
cannot be drawn here; the rules' height is the one vertical measure stock's strip gives this
one, and the pill takes it. The colours are a derivation from A.86's pixel readings on
Messages' backdrop; the overlay tracks other backdrops and the two numbers were fitted to
that one.

**Verified.** 281 tests on the 430pt simulator, including `theBoundaryTakesTheSlotTheBarLights` over
thirteen runs at host tap points, `theWordTheBoundaryTakesIsOnTheBarLit` (`URLs` → `Irks`
lit, then committed), `aWordThatStandsLightsNothing`, `aShortcutIsTakenAndLit`, and
`theViewLightsTheSlotTheBoundaryTakes`. In Messages on the 430pt simulator, the debug build of this
commit, BoreKey chosen by name and the mark read: light, `URLs` gave “URLs” · **Irks** ·
Burls with the pill on `Irks` and a space put `Irks ` in the field, which is A.85 section 3
made visible and not fixed, by decision; `hrllo` gave **hello** lit and a space committed
it; `hello` gave “hello” · hello · jello, no pill, both rules drawn, and a space kept it.
Dark: `hrllo` lit, the pill reading `(116, 116, 116)` over `(23, 23, 23)` against stock's
`(115, 115, 115)`, the word in it white, the mark `BoreKey 0.0.43`.

**Not in this.** A selection as an input: A.87 says it is reachable and A.86 says how stock
draws it, and it is the commit after this one, A.89. Kept words as suggestions and the `url`
plural, which are the two general causes named for `Irks` (A.85).

### A.89 — a selected word is an input, and the strip offers its reading

The second half of the I12 rework (A.88), built 2026-09-10 on A.86's reading of how stock
draws a selection and A.87's finding of how a host reports one. One commit on `main`, after
`1a8fe2e`.

**What changed.** `TextDocument` grew `selectedText`, which `ProxyDocument` reads off
`textDocumentProxy.selectedText` and `TextViewDocument` off the text view's selected range,
and the container app's text view forwards `textViewDidChangeSelection` to
`documentDidChange()` so it behaves as the host does. The controller's input became
`TypingInput`, `.run(WordInProgress)` or `.selection(String)`; `documentDidChange()` makes a
non-empty selection the input and drops a stale one otherwise, `refresh()` fills
`TypingState.replacement` from `Predictor.replacement(forSelection:)` while the input is a
selection and the field is not secure, `BarContent.replacement` takes the strip when it is
set, and `commitReplacement(_:)` inserts the offer over the selection. `insert(_:from:)` and
the delete handler end a live selection, which is what makes a space replace the selection
with a space rather than with the offer. The view draws a replacement as one label with a
rule 30pt in from each edge, and `target(at:)` answers `.replacement` for any point in the
strip while one is drawn.

**Verified.** 288 tests on the 430pt simulator, the seven in `KeyBoredTests/SelectionTests.swift` among
them: a selected misspelling is offered its reading, a known word or anything but letters
gets no offer, a selection the host reports becomes the input, taking the offer replaces the
selection, a space does not take it, an empty selection is not a selection, and the strip
draws a replacement alone and takes it anywhere. In Messages on the 430pt simulator, the debug build of
this commit, BoreKey chosen by name from the globe's list and the mark read `BoreKey 0.0.43`
before each reading: light, `hrllo` selected by double-tap gave the strip `hello` alone with
the rules 90px in from each edge, a tap on the strip put `hello` in the field with the caret
after it; `wrld` selected gave `weld` alone and a space put a space where the selection was,
so the field read `Provide  abc hello  `. Dark: `wrld` selected gave `weld` alone, the tap
put `weld` in the field.

**The reading that did not count, recorded because AGENTS.md says it will recur.** The first
three screenshots of this check, `s2.png`–`s4.png`, showed `Provife` selected with `Provide`
alone in the strip, a tap replacing it, and `hrllo` selected with `hello | hallo | hullo`.
The space bar in all three carried stock's single-letter mark: the host had switched back to
stock when the build was reinstalled, and stock's own selection strip is close enough to
this one's that the first two readings were taken as ours. The mark is what caught it. Only
the readings above, each with the mark read, are evidence about this keyboard. The third
stock reading is itself a measurement A.86 did not have: stock offered three readings for
`hrllo` selected, with rules between them, where for `provife` it offered one.

**Not measured.** Mail, Notes, a hardware-keyboard selection, and a selection of more than
one word; a selection with a space in it gets no offer by construction. Whether stock's
three-reading strip for `hrllo` is a rule about the number of readings within some distance,
or something else, is not known. Every reading is one simulator and one runtime.

### A.90 — the cap's corner is 8pt, and its light face is a material

Two adjustments were requested: make the keys slightly transparent, as stock is, and make the
corner radii slightly larger, by perhaps two points.
Both measured against stock before anything was set; one shipped and one was declined on
cost, and this appendix is both records.

#### The corner

Stock's cap corner is 24px at 3x, 8pt, on both phone widths measured; this keyboard drew
21px, 7pt, since A.1 read it by walking a cap's top edge until it reached full width.

**The instrument, and the one it replaced.** A profile fit was tried first: `tools/corner.swift`
reads the sub-pixel inset of the fill from the straight edge at every scanline across the
corner, and `tools/cornercurve.swift` renders a rounded rectangle through `CALayer` at each
candidate radius and curve for the same reading. It could not settle a two-pixel question,
because the radius and the edge's own sub-pixel position trade off: with the edge assumed
at the first fully covered pixel, stock fitted 23px at 430pt and 22px at 402pt; with the
assumed edge free to move by half a pixel either way, 20px to 23px all fitted stock's 430pt
profile within 0.03px rms. What settled it is the missing coverage in the corner: the plate
showing through, summed over a box at the corner, less the same sum over boxes of the same
size along the two straight edges, which cancels whatever margin the assumed edge position
leaves. That number does not depend on where the edge sits within a pixel. Calibrated over
the rendered candidates with a box 6px outside and 20px inside the edges:

    rendered           corner area
    circular 21px      100.9
    continuous 21px    104.4
    circular 22px      110.2
    circular 23px      119.4
    continuous 23px    122.0
    circular 24px      128.9
    continuous 24px    131.1

**Readings.** Stock English (US) in Messages on the 430pt simulator, iOS 26.5, light, the space bar's
single-letter mark read; this keyboard in the same field
in three builds, its mark read each time:

    cap                                q       w       e
    stock, 430pt                      125.8   126.4   126.4
    this keyboard, 21px, `ff46b76`    100.1    95.9    91.7
    this keyboard, 23px continuous    119.5   114.6   110.1
    this keyboard, 24px circular      123.1   118.8   114.9

The 21px build reads 100.1 on `q` against 100.9 rendered, so the instrument reads a known
radius back. Stock is 126 on all three keys, between circular 23 and 24 and nearer 24. The
2026-09-08 402pt stock capture (`stock-402.png`, dark, Safari's search field, uppercase)
read 129.9 with a 30px box against 131.0 rendered for circular 24 with the same box, so the
smaller phone reads the same radius, and the 22px the profile fit gave it is withdrawn.

**Set to 8pt, circular, one constant.** `StockMetrics.capCornerRadius` is 24/3 and `KeyCap`
states `layer.cornerCurve = .circular`, because on this runtime a fresh layer does not answer
`.circular` and the test that reads the curve back failed until it was stated. The earlier visual
estimate had been a point, maybe two; the measurement puts it at one.

**The residual is the offline render reading large, not the curve.** Stock's 126 sits 2.9
under the 128.9 rendered for circular 24, where the calibration case sat 0.8 under; but this
keyboard's own 24px build reads 123.1 on `q`, 5.8 under the same rendered number, so the
device draws less corner than `CALayer` renders offline at the same nominal radius, and more
so at 24 than at 21. Stock and this keyboard both sit under the rendered value, in the same
direction, and this keyboard sits 2.7 under stock, which is under half a pixel of radius at
the calibration's slope of about nine units per pixel. It is the same direction as the two
glyph fits AGENTS.md records: an offline fit reads small against the device. The continuous
curve is not what the residual is: rendered continuous 24 is 131.1, further from stock still,
and 25px would put this keyboard near 132 on the device by the slope, six over stock. So 24
is the pick, and the question of 23 against 24 against 25 is closed by this paragraph rather
than open.

**Unexplained and recorded, and section 10 item 21 carries it.** This keyboard's `w` and
`e` read about four units below its `q` in every build, while stock's three keys agree
within 0.6. The boxes are clear of the glyphs on both keyboards — the straight-edge sums
come out as exact multiples of the box width, which a glyph would spoil — and the key pitch
is 127px on both. Something about how this keyboard's caps land on the pixel grid differs
across the row and stock's does not; it is not the radius, and it is not chased here.

#### The light face

Stock's light cap is not opaque white, and the `#FFFFFF` A.11 read over two light plates was
a saturated channel hiding that. Measured in Safari on the 430pt simulator over pages served from this
machine with one flat background colour each, the keyboard raised in a text input on the
page, stock chosen by name and its mark read;
this keyboard read over the red page the same way:

    page          stock plate       stock cap         this keyboard, cap over plate
    white         (226, 228, 231)   (255, 255, 255)   (255, 255, 255) over the same plate
    red           (255, 146, 150)   (255, 224, 226)   (255, 255, 255) over (254, 145, 149)
    grey #808080  (192, 193, 196)   (246, 247, 249)
    blue          (152, 154, 255)   (230, 232, 255)
    black         (156, 158, 161)   (234, 235, 237)

**No colour with an alpha over the plate produces those numbers**, and the reason is in the
table rather than in a fit. Solving `cap = a·C + (1−a)·plate` on the green channel from the
black and grey pages gives `a = 0.66` and `C = 275`, brighter than white. The red and black
pages put the same green into the cap's backdrop, none, and the caps come out eleven apart:
the cap is reading the backdrop's luminance, not its channels. That is a material, the kind
`UIVisualEffectView` draws, and `capMaterial` is a colour.

**Dark is already stock's**, and the same pages say so. Stock's dark cap read (61, 61, 61)
over (23, 23, 23) on black, (78, 78, 79) over (44, 44, 45) on grey and (136, 49, 50) over
(122, 7, 8) on red; the wash A.11 fitted from two hosts, a quarter of `#AFAFAF` over the
plate, predicts 61, 76.75 and (135.25, 49, 49.75). Within a unit on every channel of a third
and fourth backdrop it was not fitted to.

**Declined, on cost, not deferred.** What would settle the light face is one instrumented
build drawing the cap as a `UIVisualEffectView`, trying the public material styles and iOS
26's glass effect over the five backdrops above, and shipping whichever reproduces stock's
numbers; the estimate was about two hours of the machine, and the decision was to ship without that
measurement. So the light cap stays opaque white,
the numbers are here, and a cheaper route to the same measurement would be a new decision
rather than a reversal of this one. The reasoning for not shipping a fitted alpha instead is
the paragraph above it: an alpha would have been a guess with a measurement's name on it.

**And then a new decision, which is what shipped.** The keys use the material effect with the
least amount of transparency that is not none. That is not the two-hour experiment declined above; it names the material by its place in the order
and skips the fit. UIKit's blur styles run ultra-thin, thin, regular, thick, chrome from
most to least transparent, so the pick is `.systemChromeMaterialLight`, and `KeyCap` in
light appearance now draws a `UIVisualEffectView` of it under the letter instead of a
colour; dark keeps the wash, since it already reads as stock's. Read the same way as the
table above, this keyboard chosen by name and its mark read, `mat-r1.png` and `mat-k1.png`:

    page     this keyboard, chrome   stock cap         plate under both
    red      (255, 245, 246)         (255, 224, 226)   (254, 145, 149)
    black    (247, 249, 249)         (234, 235, 237)   (155, 157, 160)

So the chrome cap sits about 15 units above stock's on both backdrops, and it does what a
colour could not: it moves with the backdrop, 8 apart on the two pages where the white cap
was 0 apart. A thinner style would come nearer stock's numbers, but that is the sweep that was
declined; what shipped is the material that was named. Dark read (61, 61, 61) over (23, 23, 23)
on the black page after the change, `mat-kd.png`, unchanged from the row above.

### A.91 — dictation: why the app captures, the handoff, the one state model, and what is device-only

This is the appendix the dictation code and every dictation release row cite. It was written
2026-09-13, after the feature had shipped from 0.0.51 onward citing a section
that did not yet exist; the sourced material it gathers was produced by research sweeps on
2026-09-12 and 2026-09-13, and what is below is the cleaned rendering of those sweeps. Where a claim is a
measurement it says the device and date; where it is read out of a source the source is named;
where it is inference or a choice it is labelled; and the open items are named rather than filled.

#### Why capture is the containing app's and not the keyboard's

A custom keyboard extension cannot record. Apple's own words, read 2026-09-12: the archived
Custom Keyboard guide is categorical — "Custom keyboards, like all app extensions in iOS 8.0,
have no access to the device microphone, so dictation input is not possible"
(`developer.apple.com/library/archive/.../CustomKeyboard.html`) — and the current open-access
article, listing what Full Access does grant, does not include the microphone and says a keyboard
without it has "No access to microphone and speaker"
(`developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard`). No
Apple document reached affirmatively grants a Full-Access keyboard the microphone, and a
developer-forum report (thread 709107) has `setActive(true)` throwing from inside a keyboard
extension even with Full Access. **This project does not rely on resolving that**: capture is in
the containing app, where the microphone is ordinary. That is also where both reference apps put
it — TypeWhisper's docs, read 2026-09-12: "iOS keyboard extensions cannot capture microphone
audio directly. The microphone button opens TypeWhisper, which records and transcribes."

Two consequences of capture living in the app, each grounded rather than assumed:

- **`NSMicrophoneUsageDescription` is in the app's `Info.plist`, not the keyboard's.** The key's
  page says only that it is required by "APIs that access the device's microphone" and does not
  name a target; that the capturing target is the app is the standard per-target rule, labelled
  here as inference.
- **No Speech Recognition permission is asked, and none is needed.** On-device transcription with
  `SpeechAnalyzer`/`SpeechTranscriber` neither sends audio to Apple's servers nor requires
  `NSSpeechRecognitionUsageDescription`: the permission article states the authorization "only
  applies to speech recognition using `SFSpeechRecognizer`. SpeechAnalyzer transcriber modules
  don't send audio data of the user's voice to Apple's servers"
  (`developer.apple.com/documentation/speech/asking-permission-to-use-speech-recognition`), and
  the usage-description key is defined by the server-send trigger, not by use of the framework.
  Corroborated in practice: 0.0.47 dictation ran on a device on iOS 26 without the key. Some
  third-party blogs claim otherwise; they contradict the primary docs and are not followed.

#### The handoff flow

One dictation is a round trip between the two processes:

1. **The keyboard starts the app, by URL when it is cold and over the container when it is armed.**
   From 0.0.71 there are two start paths (see "Keeping the app armed between dictations" below). When
   the app is not armed — not running — a hold walks the responder chain to `UIApplication.open` with
   `borekey://dictate?session=<UUID>` (`DictationHandoff.startURL`,
   `KeyboardViewController.openContainerApp`), the cold path, and the only one before the app is
   armed for the first time. When the app is armed — alive in the background with the microphone open,
   which the keyboard reads from the freshness of the armed heartbeat — the hold writes a `.start`
   request over the container instead and the app begins without coming to the front, so focus stays
   in the host (`DictationClient.begin`). The `borekey` scheme is registered in the app's
   `Info.plist`. There is no Apple-documented, supported way for a keyboard extension to open its
   app — `NSExtensionContext.open` documents only the Today and iMessage extension points, not
   custom keyboards — so both the responder-chain walk used here and the `extensionContext.open`
   that some projects use are community practice, and shipping open-source keyboards disagree on
   which is correct (dictus-ios uses `extensionContext.open` and calls the responder chain
   unreliable; DoNotType walks the responder chain and says keyboards do not support
   `NSExtensionContext.open`). This project's path does reach the app — the live screen appears —
   so which responder fires is not load-bearing and is not verified.

2. **The app captures.** It presents a full-screen live screen naming the microphone, engine,
   model and status, with live text and a swipe-back instruction, and records through
   `AVAudioEngine` (`AudioCapture`, `DictationRecorder`). The capture continues after the person
   swipes back to the host because `UIBackgroundModes` carries `audio` on the app target — the
   documented purpose of that mode, "to continue recording audio when your app transitions to the
   background."

3. **The transcript returns, and the keyboard inserts it.** Text crosses back through the shared
   App Group, not through `SharedSettings`: `DictationHandoff` owns one short-lived transcript
   file that the next dictation overwrites and `clear()` removes, and a stop request the keyboard
   writes (which, being a write to the shared container, needs Full Access; the transcript can be
   read without it). The keyboard follows the file and inserts via `textDocumentProxy`. The
   swipe back is a user action: no Apple API returns to the host automatically.

The swipe-back-to-host and continue-recording shape, and the app-not-keyboard capture, match both
reference keyboards (TypeWhisper and Wispr Flow marketing, read 2026-09-12) and the open-source
`getdictus/dictus-ios` (our exact pipeline), `stanlsv/sayboard` and `bojieli/DoNotType` (read
2026-09-13). What this project does not (yet) copy from them is named under open items below.

#### The one state model, and its blockers in order

Every dictation screen renders one computed value, `DictationRecorder.state` (a `DictationState`,
introduced 0.0.54), so that what a person sees is one coherent reading rather than four
independent ones. It folds the session lifecycle (`Status`: idle, preparing, listening,
finishing, failed) together with the trial switch, Full Access, the microphone and the model.

At rest — no dictation running — `state` returns the **first unmet prerequisite, in the order the
start path checks them**, so the screen at rest names the same thing a hold would stop on
(`restingState()`):

1. `off` — the trial switch is off; nothing beyond the switch is shown.
2. `blocked(.fullAccessOff)` — checked first because it is the one blocker the keyboard cannot get
   past silently: without Full Access the hold in the host does nothing and says nothing, so the
   app is where it is made visible. Read from `SharedSettings.keyboardReportedFullAccess`.
3. `blocked(.microphoneNotAsked)` / `blocked(.microphoneDenied)` — microphone authorization, asked
   for when the trial switch is turned on rather than at record time, because a keyboard extension cannot show a
   permission dialog and the switch is this project's nearest setup moment.
4. `blocked(.unavailable(...))` — no engine, or no model this device can run: a state the person
   cannot resolve here, so it reports rather than offering an action.
5. `blocked(.modelNotDownloaded(...))` / `blocked(.modelDownloading(...))` — a known model not yet
   on the device; the fix is a download.
6. `ready` — every prerequisite met; a hold starts straight into capture.

Each blocker names its own fix, so no state is a dead end a person cannot act on. The engine is
`AppleSpeechEngine` or `WhisperKitEngine`; FluidAudio (Parakeet) is deferred (its manifest hangs
the package graph load; see `project.yml`) and appended here
when it returns.

#### The microphone row reports access, never that the microphone is on

**The microphone row on the live screen reads the permission — "Allowed", "Denied", "Not
allowed" — and never "On".** Only a live capture is "on", and the Status row and iOS's own orange
recording indicator are what say that. This is the 0.0.56 correction: a row that read "On" from
authorization claimed capture that was not happening, and on a device that was false — iOS
showed no orange indicator because nothing was capturing. The orange dot is the OS's ground truth for the microphone being live
(`support.apple.com/en-us/108331`). It is also the instance under "Never assume your conclusions
are correct" in `AGENTS.md`: the state model was coherent with its own rules and not with the
phone, because the simulator ships no Speech models and cannot capture, so "coherent" had been
verified against the model and never against a capturing device.

#### The cold-open start deferral, and the `cannotInterruptOthers` window (0.0.57)

A hold opened the app and capture never started (a silent hold, reported in 0.0.50). The cause, fixed in
0.0.57: the `borekey://dictate` URL reaches `.onOpenURL` while the process is still `.inactive`,
and the start path called `AVAudioSession.setActive(true)` from there. iOS refuses that —
`AVAudioSession.ErrorCode.cannotInterruptOthers` is defined as "an attempt to make a nonmixable
audio session active while the app was in the background"
(`developer.apple.com/documentation/coreaudiotypes/avaudiosession/errorcode`), and `.record` is
nonmixable. So the activation from an inactive launch landed in exactly that window.

**This is grounded in how others do it, not a hypothesis** — the requirement was to find what
others have done rather than ship a guessed cause. `getdictus/dictus-ios`, our exact
architecture, starts its engine on `UIApplication.didBecomeActiveNotification` and explicitly not
in the URL handler, with a code comment naming the failure: "URL scheme launches fire
handleIncomingURL while app is still .inactive. AVAudioEngine.start() fails ... from non-active
state." Two Apple-staff accepted forum answers say the same categorically — "Your app needs to be
in the foreground before the user can start recording audio" (thread 756507) and "Audio recording
must begin when the app is in the foreground" (thread 751866).

The fix is architectural, not a delay: `DictationRecorder.handle(_:appIsActive:)` records the
requested session and presents the live screen, but starts capture only through `startPending`,
which runs from `becameActive` (scene phase `.active`, wired in `KeyBoredApp`); it starts
immediately only when the app is already active. `AudioCapture` sets the audio category once
rather than per start. Activating the session from an inactive app is no longer a path the code
can reach, so it cannot be reported as a failure while a real failure still is.

#### Keeping the app armed between dictations (keep-listening, 0.0.71)

**The defect this addresses.** Through 0.0.70 a stop ended capture and released the microphone, and
every next dictation reopened the app through the URL and moved focus to it, because the keyboard's
only way to start was the URL. The request was for the app to keep listening between dictations, so that the next one starts
without reopening the app or moving focus to it, and without turning the microphone off and
unloading everything.

**The design chosen (option B), and the decision.** The app holds the microphone open between
dictations so it stays background-alive; the keyboard then starts and stops capture over the app
group with no URL after the first start; and a setting turns it off, in which case behaviour is
0.0.70's. The decision was option B over staying with 0.0.70, with a toggle for those who want to turn it
off. Why the two dictation screens are separate was raised in the same exchange.

**The mechanism.**

- **Armed = the microphone tap is running.** `AudioCapture` installs the input tap once and keeps it
  running for the whole armed lifetime, feeding every buffer to an `AudioRouter` (a lock-guarded
  destination the audio thread reads and the main actor swaps). A dictation routes its session in;
  a stop routes `nil` and the buffers between dictations are discarded. That is what keeps the app
  actively using audio, which is what `UIBackgroundModes: audio` keeps alive — merely holding an
  idle active session is not a documented guarantee, so the tap runs rather than idling.
- **The armed heartbeat is how the keyboard tells alive from reclaimed.** While armed, the app
  rewrites `DictationHandoff.armed.json` every second (`ArmedHeartbeat`). The keyboard starts over
  the container only when that stamp is fresher than `DictationClient.armedLivenessWindow` (3 s);
  otherwise iOS has reclaimed the app and only the URL can bring it back. Same shape as the
  transcript liveness window.
- **The keyboard's two paths.** `DictationClient.begin` writes a `.start` request when the heartbeat
  is fresh and the write lands; otherwise, and on a failed write (no Full Access, unreachable), it
  opens the URL. The app's request watch runs for the whole armed lifetime and honours a `.start`
  while idle as well as a `.stop` while listening.
- **The setting.** `dictation.keepListening`, **on by default** (the toggle being for those who do not want
  the mic held open). It is app-local, in
  `UserDefaults.standard` like the layout selector, **not** in `SharedSettings`: the keyboard never
  reads it, because its effect reaches the keyboard through the heartbeat (an app that is not keeping
  listening writes no heartbeat), so it stays off the shared container and `PRIVACY.md`'s key list.
  `AppSettings.keepListening` is the bindable view; `DictationRecorder.keepsListening(stored:)` is the
  pure default, tested directly for the same cfprefsd reason as the layout default.

**When the microphone is released (disarm).** After a stop with the setting off; on a background with
the setting off, or a model only warmed and never armed (the jetsam-safe path); on a
failure; on an audio interruption (the tap the interruption broke is not trusted); and on an engine or
model change while idle (the tap's format is fixed for its life). Dictate by Holding Return is not among
them, and neither does it gate the app's microphone row, Keep Microphone On, or the Dictation screen's live
sections: the voice keyboard dictates with the switch off, so those follow `AppSettings.offersDictation`,
the switch or the voice keyboard added. Disarm stops every timer, tears the
tap down, unloads all engines, clears the armed heartbeat, and returns to rest.

**The dead `disarmOnBackground` guard, fixed here.** Through 0.0.70 `disarmOnBackground` guarded
`session == nil`, and `session` was never cleared after the first dictation, so it was a no-op that
never released the model — the jetsam protection it documented did not run. From 0.0.71 the armed
state decides: on background it stays armed only when the setting is on and the mic is open, and
otherwise releases; `session` is cleared on every stop.

**What is device-only here, and unverified on this machine.** All of the following need a device;
the simulator ships no Speech models and `AudioCapture` cannot capture on it (measured, under Open
items): whether an armed app actually stays alive in the background, and for how long before iOS
reclaims it; whether the no-URL `.start` begins capture without the app coming forward; the memory
cost of holding the model across sessions against the device jetsam limit (qualitatively, an
audio-active app is far less jetsam-prone than a suspended one holding a model). The pure logic — the
keep-listening default, and the keyboard's armed-vs-URL start decision by heartbeat freshness — is
unit-tested; the audio path is not, and cannot be here.

**`PRIVACY.md` is owed a sentence, in the owner's wording.** Dictation's container-crossing is
deliberately not yet in `PRIVACY.md` (the sentence that describes it is the owner's to write, per
`DictationHandoff`), and keep-listening adds that while armed the microphone is held open and its
indicator stays lit. That wording is the owner's; it is flagged, not written.

#### The transcription pipeline, and what it produces

**Apple's `SpeechTranscriber` is a true stream; WhisperKit and Parakeet decode a block.** So the
block engines run through `ChunkedDictationSession`, which buffers the captured samples and
re-transcribes on an interval (WhisperKit passes 2 s), yielding the whole reading as `volatile`
until `finish`, whose final decode is `settled`. On the keyboard side `TranscriptFollower.edit(for:)`
makes the host field exactly equal `transcript.shown` by longest-common-prefix: delete back to the
common prefix, insert the rest. So after each poll the field equals the engine's current whole-run
decode. **There is no windowing or overlap-stitching anywhere in the pipeline**; a duplication in
the field is a duplication in the model's output, not a seam of ours.

**Whisper writes non-speech into the transcript as words, and it is stripped at the engine boundary
from 0.0.62.** Trained on captioned audio, the model narrates silence and sound as `[BLANK_AUDIO]`,
`[ Silence ]`, `(music)`, `♪ … ♪`, each as its own segment, and WhisperKit passes them through — its
special-token handling covers only `<|…|>` (`Constants.specialTokenCharacters = "<|>"`) and its
`suppressTokens` default is empty with `nonSpeechTokens()` an unimplemented TODO. Device
output on 2026-09-13 carried `[BLANK_AUDIO]` and `[ Silence ]` into a message for exactly this
reason. `WhisperKitBox.transcribe` now filters at the segment level through `WhisperTranscript.speech`:
a segment whose whole text is wrapped in `[…]`, `(…)` or `♪…♪` is non-speech and dropped, so the
rule is the enclosure rather than a guessed list, catches the whole family, and never reaches inside
real speech. It is a pure function with its own tests because WhisperKit cannot load in the test
bundle or on the simulator. That an engine returns recognized speech only is a standing contract of
the boundary, so this stays even once the streaming rework (below) stops feeding silence to the
decoder.

**The whole-run re-decode was the structural defect, and it is windowed from 0.0.63.** Re-decoding
the entire growing buffer every 2 s made both cost and Whisper's own repetition compound with the
length of a dictation (observed as a word or phrase emitted twice, which is that repetition,
worse on the base model, the default). WhisperKit's own live path, `AudioStreamTranscriber`, shows the
shape and 0.0.63 replicates its confirmed-segment rule as a pure value, `SegmentConfirmation`: once a
segment has `requiredForConfirmation` (2) segments behind it, it is confirmed and the next decode
resumes at its end (`resumeAt`), passed to WhisperKit as `clipTimestamps`, so only the new,
unconfirmed audio is decoded. `AudioStreamTranscriber` owns the microphone itself, which this
architecture does not want (`AudioCapture` owns it and hands buffers to the session), so the logic is
replicated inside `ChunkedDictationSession` rather than the class adopted. The windowing is invisible
from outside — the session still emits everything as `volatile` until `finish`, so the transcript
contract, the follower, and the state model are untouched, and `SegmentConfirmation` is unit-tested
because the decode itself is device-only. VAD-gating (skip decoding unvoiced audio) is the further
optimisation named-not-built; the 0.0.62 annotation strip already removes the non-speech text VAD
would have prevented. Capitalisation across separate dictations is Whisper's own output and is
flagged, not built. The space between a dictation and the text before it is the keyboard's, because
an engine hears one utterance and never sees the field: `TranscriptFollower.separator` decides it at
the clip's first write.

#### Open items, each device-unconfirmed and named rather than filled

- **The capture happy path is device-only, and why the simulator cannot reach it is now measured
  (2026-09-13, iPhone 17 Pro, iOS 26.5, signed build, entitlements present).** Two separate walls,
  each measured:
  - `SpeechTranscriber.supportedLocales` returns **zero** on the simulator runtime. No locale is
    supported, so `selectedModel` is `nil` and the state rests at `blocked(.unavailable("No speech
    model is available on this device."))`. The asset installation flow is never reachable. The
    Speech models are a property of the runtime and the simulator ships none.
  - `AudioCapture.start` **crashes** on the simulator rather than failing. With the microphone
    granted and `AVAudioSession.setActive(true)` returning, the input node's format is `0 Hz /
    0 channels` (no input route), and `installTap(onBus:format:)` with it raises an uncaught
    `com.apple.coreaudio.avfaudio` exception — `required condition is false:
    IsFormatSampleRateAndChannelCountValid(format)` — that terminates the app rather than throwing.
  So every simulator check of dictation is of the state model and the screens, not of capture:
  measured, not assumed.
- **The 0-channel `installTap` crash is guarded from 0.0.60, and retried from 0.0.61.** On a device
  the same shape can occur if capture begins before the input route settles: the app opens on a hold
  and vanishes, with no error line and no orange dot, because a crash is not a `failed` state.
  `AudioCapture.start` validates the format from 0.0.60 rather than crashing. From 0.0.61 that invalid
  format is a distinct, retryable `CaptureError.inputNotReady`, and the recorder's `startCapture`
  retries `start` every 100 ms for up to 1.5 s while the route settles — the way dictus-ios defers to
  `didBecomeActive` and retries. Only if the route never comes up across the window does the person
  see `microphoneUnavailable` as a `failed` state. This is what addresses the 0.0.58 report that dictation only
  sometimes started: the route being a beat behind a URL-scheme launch is the timing
  candidate, and a single try meets it intermittently. **The retry's success is device-only** — the
  simulator has no input route to settle, so it exhausts the window every time; the mechanism is
  verified by the 326-test suite, and whether it starts on the device is a device reading.
- **The keyboard strip shows listening from 0.0.61, by colour and mark, not two grey words.** While a
  dictation runs, `KeyboardView` draws a live bar over the bubbles: "Starting…" in the ordinary bar
  colour, then "● Transcribing, tap to stop" (with the model name from 0.0.66) in red on a faint red
  ground. It is driven from
  `DictationRecorder.DictationState` through the app group (the same reading every screen renders), not
  a badge; the whole strip is the tap target while listening, so a thumb does not have to find a word,
  and a second return-hold remains a secondary stop. **Whether the live strip actually appears is
  device-only** for the same reason capture is: the simulator reaches neither `listening` nor
  capture, so the strip's states and its tap-to-stop are verified by tests
  (`theStripShowsListeningAndStartingApartAtAGlance`, `aTapAnywhereOnTheLiveStripStopsTheDictation`)
  and the both-appearances host check, and the appearance on a capturing device is a device reading.
- **The microphone indicator during this project's own listening is device-only.** That the orange
  dot lights while this app captures — the ground truth the microphone row defers to — has not
  been observed here; it is the one thing a screenshot from a device settles.
- **The one device-only observable for the silent hold**, so a single cropped screenshot decides
  which path a hold takes on the device: the live screen's Status row resolves to an OSStatus or
  `CaptureError` string (the inactive-launch throw or the invalid-format throw, if either fires — the
  latter is the 0-channel path, now thrown rather than crashed on), or a blocker headline (an earlier
  stand-down), or "Listening" with no words (capture started but the tap gets no audio). The 0.0.57
  differential predicts the fix removes the inactive-launch throw.
- **A copyable diagnostic is on the live screen from 0.0.60.** `DictationRecorder.diagnosticReport`,
  behind a "Copy Diagnostics" button under Setup, puts the build mark, the state and its error, the
  status, the trial switch, the app-group Full Access read, the microphone permission, and the
  engine, model and asset state onto the clipboard, so one paste from a device answers every branch
  of the start path at once. It is off-screen (clipboard), so it carries the developer vocabulary the
  drawn text may not.
- **Secondary hardening still not built**, noted so it is not lost: a scene-delegate launch-URL path
  (a cold launch can drop the first URL); a Darwin-notification wake with dedupe and a propagation
  retry on the handback, as dictus-ios has. The `installTap` guard that was listed here is built,
  above. None is a cause; each has its own blast radius.

#### The two-state stop, the session single-flight, and why the keyboard stays empty at rest (0.0.68)

**Stop ends capture; the model stays in memory.** A dictation has two independent facts, not one
lifecycle: whether the engine is loaded and ready (armed), and whether the microphone is capturing.
`stop()` ends only the second — it finalises the engine and tears the capture down, but leaves the
selected model in memory (`loadedModelID` is untouched), so the next dictation is capture-only and
pays no reload. This is the shape requested on 2026-09-14, in two axes: whether dictation is enabled, loaded and
ready to be used, and whether the person is dictating or not. The app
renders both already — `ModelReadiness.statusLine` is the engine axis ("On this device" cold,
"Ready in memory" armed), "Transcribing" is the capture axis — so no new app-facing state was added.

**Start and stop are single-flighted, and that is the `'!ses'` fix.** `AudioCapture` activates the
`AVAudioSession` on start and deactivates it on stop; a stop and a start racing across their awaits
— a `watchRequests` or interruption stop meeting a `becameActive` start — could leave the session
half torn down and hand back the OSStatus 561210739, written `'!ses'` (the name `ExpiredSession` is
not present in this SDK, so it is not asserted as fact). `runExclusively` chains every start and stop
through one task, so a stop's `setActive(false)` always completes before the next `setActive(true)`.
The same single-flight shape as the catalogue load. Verified on the primitive by
`startAndStopNeverOverlapTheirCriticalSections` (mutual exclusion under concurrent callers); the real
activate/deactivate is device-only, so whether the OSStatus is gone is a device reading — the What to
Test is a rapid stop-then-hold-again, several times.

**The model is dropped when the app backgrounds, per Apple.** `disarmOnBackground` unloads every
engine (`DictationEngine.unload`) and clears `loadedModelID` when the app enters the background with
no dictation running; a live dictation is background-running with audio, not suspended, and is left
alone. This follows Apple's guidance, quoted so the next reading finds the reasoning rather than an
omission: a backgrounded app is suspended and, under memory pressure, terminated by jetsam with no
notice, and "You can reduce the rate of terminations by shrinking your memory footprint to less than
50 megabytes when going to the background" (developer.apple.com, "Identifying high-memory use with
jetsam event reports"; WWDC20 session 10078, "Why is my app getting killed?", read 2026-09-14). A
speech model held in memory is exactly the large footprint jetsam takes first, so holding it warm
across a background works against the system rather than with it.

**So the keyboard's at-rest surface stays empty, deliberately.** It was asked whether the keyboard
should show, at rest, whether the app is armed (a hold starts instantly) or cold (a hold must open
the app first). It should not, and the reason is the paragraph above. When the keyboard is up in
another app the container app is backgrounded and, per the disarm, cold — so an armed/cold cue would
read "cold, open the app" on nearly every keyboard appearance, a persistent nag. Worse, a marker the
app wrote before backgrounding cannot be trusted at all, because jetsam may have killed the app
since: the keyboard would be asserting "armed" from a snapshot of a process that no longer exists.
That is the inverted form of the falsehood corrected on 2026-09-13, where the app showed the
microphone as on when nothing was capturing. The underlying complaint, having to reopen the app to
dictate again, is answered not by a cue but by the single-flight and the cold-open crash fix:
a hold after a stop brings the app forward and arms it again on its own, every time, and "Starting"
forever is the failure those remove. The warm speedup still happens on foreground
(`warmSelectedEngine`); it simply is not advertised on the keyboard at rest, because it cannot be,
honestly.

**A stop the app never confirms is now bounded.** The keyboard's strip shows "Stopping…" until the
app writes its terminal transcript; past `DictationClient.stopTimeout` with none, it surfaces a
dismissable failure rather than spinning forever, the same shape as the bounded start.

**Two code causes of a genuinely dropped stop are found and fixed, one per release.** They share a
shape: a stop asked for before capture is up, in a window where the code was not yet watching for
one.

- **The "Starting"-window request clear (0.0.68).** A stop the keyboard wrote while its strip still
  showed "Starting" was for the session then starting, and `performStart` cleared every leftover
  request, so that tap was dropped and the dictation ran on after the person had asked it to stop. It
  now keeps a request that names the starting session (`shouldClearLeftoverRequest`, tested), and
  `watchRequests` honours it the instant capture is up.
- **The cold-open pending stop (0.0.69).** On a cold open the URL arrives while the app is
  `.inactive`, so `handle` records a `pendingSession` and shows `.preparing` but capture waits on
  `becameActive`. The live screen shows its Stop and Done through that window, so a person can ask to
  stop there — and `performStop` guarded on `live`, which is nil before capture, so the stop fell
  through and `becameActive` then started capturing the dictation already stopped. `performStop` now
  cancels a `pendingSession` first (nothing is capturing and no container session exists yet, so
  there is nothing to finalise), tested by `aStopDuringTheColdOpenWindowCancelsTheStart`.

Both are code paths reasoned through and pinned by tests; a missed stop on a real capturing device,
as distinct from these two paths, stays device-unconfirmed like the rest of the capture happy path.

#### Binding a dictation to one text-input target (0.0.72)

**The defect.** Dictated text from one app lands in a field in another after a switch. Switching apps, tapping into a new field, and submitting a field all have to be
accounted for, and they were not. The 0.0.66/0.0.67 work bounded one path of this — `didPresent`
adopts only a live `.listening` transcript and clears a terminal one — but a dictation that is
*still live* in app A is adopted into whatever field is frontmost when a fresh keyboard presents,
so a switch to app B and a tap into its field replays app A's words there. That fix bounded a path;
this models the class.

**The boundary model as 0.0.72 built it, and why it broke dictation (corrected 0.0.75).** A dictation
was bound to exactly one text-input target: the field the hold began in, identified by
`UITextDocumentProxy.documentIdentifier` (Apple: "The unique identifier for the document ... Use the
identifier to distinguish between documents",
`developer.apple.com/documentation/uikit/uitextdocumentproxy/documentidentifier`, read 2026-09-15).
The one insertion rule was: **the keyboard applies a follow-edit only while the live proxy's
`documentIdentifier` equals the target the dictation is bound to.** To make that work for a *fresh*
keyboard instance (the app-switch case), the keyboard carried the target to the app in the start URL
and the `.start` request, the app echoed it into every transcript, and `didPresent` refused to adopt
a transcript whose target did not equal the current field.

**That required the field's identity to survive the cold-open round trip, and on a device it does
not.** The cold path opens the app to capture, which tears the keyboard down; when the person returns
to the same field, the re-presented keyboard's `documentIdentifier` is a *new* value, so the echoed
target never matched and `didPresent` refused every adoption. The result was total: **no dictated
text was inserted at all.** A report on 0.0.74 said the transcription state was broken and no text was being put in the box. This exact
outcome was named as a risk when 0.0.72 shipped — "whether the same field's `documentIdentifier`
survives the cold-open round trip ... is not verifiable on the simulator ... if it does not survive,
the binding takes the safe direction: the correct field's text is withheld" — and the "safe
direction" was the wrong call: withholding all text is not safe, it is the feature not working, which
the constraint ranks above the wrong-field guard: the guard may not cost the feature working at all.

**The corrected model: field identity is reliable only within a single presentation, and is used only
there.** `documentIdentifier` does distinguish fields reliably while the keyboard stays up; it does
not survive a teardown. So:

- **The binding is a within-presentation anchor**, `DictationClient.boundTarget`, set at `begin` and
  re-set on every `didPresent` to the field in front of the person then. It is never carried across
  processes and never compared across a teardown. The cross-process carrying (start-URL `&target`,
  `DictationRequest.target`, `DictationTranscript.target`, the app's echo) is removed.
- **Field switch** (tap another field in the same app, keyboard still up): `poll` sees the anchor's
  `documentIdentifier` change, stops the dictation and the app's capture, and shows a dismissable
  notice. This is the reliable half of 0.0.72 and it is kept.
- **Cold-open round trip** (the app opens, the keyboard is rebuilt, the person returns): `didPresent`
  adopts the live dictation into the field in front of the person and anchors to it, because the
  identity from before the trip is not comparable to the one after it. Text flows again.
- **A `documentIdentifier` the document cannot supply** (a test double, or a document with no field)
  reads `nil`; a `nil` anchor does not gate, so nothing without an identity is blocked.

**What this reopens, stated rather than hidden.** The app-A-words-into-app-B replay that 0.0.72 set
out to close
is no longer prevented by identity, because on a fresh keyboard the replay case and the legitimate
cold-open return are indistinguishable by `documentIdentifier` alone — both present a live transcript
and a field whose identity differs from where the dictation began. 0.0.66/0.0.67 still bound it to
the live-transcript window (a terminal or stale transcript is never adopted). A device-verified guard
would need a signal that survives the teardown and distinguishes "returned to my field" from "went to
another app" — a candidate is stopping the dictation when the keyboard is dismissed *unless the
keyboard itself just opened the app*, which the keyboard knows and `documentIdentifier` cannot tell —
and it is deferred rather than shipped on another device-unverified assumption.

**Tests** (all keyboard-side and device-independent): `aDictationEndsWhenTheFieldChangesUnderAKeyboardThatStaysUp`
(the reliable field-switch guard), `aFreshKeyboardAdoptsALiveDictationIntoTheFieldInFrontOfItNow` (the
regression fix: adoption no longer requires the identity to have survived), and
`aFreshKeyboardDoesNotAdoptAStaleOrTerminalDictationOnPresent` (the bounds that remain). The
end-to-end capture flow across the cold-open round trip is device-only: the simulator has no
multi-app capture, so a device is what confirms text now lands, which is why 0.0.75 is for the owner to
test.

**The dismiss guard that closes the replay 0.0.75 reopened, without ever withholding (0.0.77).** The
replay 0.0.72 aimed at and 0.0.75 reopened is: a dictation still live in app A is adopted by whatever
keyboard presents next, so leaving A for app B replays A's words into B.
0.0.72 tried to prevent it with a cross-teardown identity match and withheld all text instead. The
0.0.77 guard is built the other way round — so that its only failure direction is *inserting*, never
withholding, which is the constraint that the guard may not cost the feature working.

- **The trigger is a fact this process always knows reliably: whether this keyboard has already
  inserted this dictation's text.** On the keyboard being dismissed (`DictationClient.willDismiss`,
  called from the controller's `viewWillDisappear`), the dictation and the app's capture are ended
  **only if** `phase == .listening` and the follower has inserted at least one character. Then the
  transcript is consumed so no later presentation adopts it, and a keyboard presenting next in another
  app finds nothing live.

- **Why this cannot withhold.** The only dictation it ever stops is one whose text is already in the
  field in front of the person, so stopping it places nothing at risk. The two cases that must survive
  a dismissal are both pre-insertion and so are both left alone: the cold-open handoff (`.starting`,
  the keyboard opened the app and is being torn down having typed nothing), and an adoption before its
  first word (`.listening`, follower empty). There is no path on which a dictation with nothing yet
  inserted is stopped, so the 0.0.72 outcome — the whole dictation withheld — is unreachable by
  construction, not by a timing assumption a device could break.

- **What it closes**: the armed/adopted case, which is the common one — keep-listening on, the keyboard
  typing into A, the person switches to B (or submits a field that closes); A's keyboard is dismissed
  mid-insertion, so the dictation ends and B adopts nothing. A field switch *within* one app is already
  closed by the within-presentation anchor above.

- **The residual, which is a limit of the platform and not a defect to keep chasing.** A dictation
  that is still live and has inserted nothing when the person goes from the app *straight to a different
  app* (rather than back to the original field) is adopted into that different app. A keyboard extension
  cannot tell this from a legitimate return, because it is given no identifier for its host application:
  the whole of its interface to the host is `UITextDocumentProxy`
  (`developer.apple.com/documentation/uikit/uitextdocumentproxy`, read 2026-09-16), which exposes the
  document's text context and `documentIdentifier` and no host-app identity, and `documentIdentifier`
  itself does not survive the keyboard being torn down (measured, 0.0.72/0.0.75). With no signal that
  both survives the teardown and distinguishes "my field" from "another app", the return case and the
  replay case are identical to the keyboard, and the design chooses the direction that inserts. The
  live-transcript and liveness-window bounds (0.0.66/0.0.67) still hold, so only a transcript being
  actively written is ever in play. This residual is stated once, with the build, so a replay
  that is seen is matched against a documented platform limit rather than read as a regression.

- **Tests** (keyboard-side, device-independent): `aDictationTypedIntoAFieldStopsWhenTheKeyboardIsDismissedSoItCannotReplay`
  (armed path: dismissed mid-insertion, the dictation is stopped and a fresh keyboard adopts nothing),
  `aColdOpenHandoffIsNotStoppedByDismissalAndIsAdoptedOnReturn` (cold path: the pre-insertion handoff
  survives the dismissal and is adopted on return — the fail-open half), and
  `anAdoptedDictationBeforeItsFirstWordIsNotStoppedByDismissal` (the other pre-insertion boundary).
  Which real-world sequences are closed versus residual is device-only, so the What to Test asks the owner
  to run both the sequence (keep-listening, dictate in A, switch to B, tap a field — closed) and
  the residual sequence (from the app straight to B — not closed).

#### The nested dictation states, their two controls, and preloading at launch (0.0.73)

**What was reported, three things in one sitting, 2026-09-15.** First, the microphone session and
the transcription session are not separately controllable or legible: turning the microphone off
does not work either way, and ending the microphone session only ends the transcription session.
Second, the states nest and no surface shows it: a transcription session implies a microphone
session, which implies a loaded model, and none of the interfaces represent this prominently or
correctly. Third, the model should preload from launch, and its loading should be prominent: loading
should start at boot rather than when requested, and the loading state belongs at the forefront, not
in the footer.

**The nesting is a fact about the machinery, not a UI choice, so it is modelled once.** Three
facts already live on `DictationRecorder`, and they are strictly nested: a model is loaded in
memory (`loadedModelID == selectedModel?.id`) ⊃ contains the microphone being open
(`isArmed`, i.e. `capture != nil`) ⊃ contains a transcription running (`status == .listening`).
Each inner state implies its outer one by construction of the start path: `performStart` loads the
model before it opens the tap (`engine.load` then `AudioCapture.start`), and routes a session into
the tap only once it is armed. So the outer-implies-inner incoherence that was drawn before is
unrepresentable in the machinery; what was missing was a **single derived reading** that names
which rung the ladder is on, so every surface shows the same rung and the two controls attach to
the right ones. That reading is `DictationRecorder.EngineActivity`, a derivation (not a stored
state) with these rungs, outermost first:

- `unloaded` — no model in memory. Nothing is warm.
- `loading` — the selected model is being read into memory right now (the preload below, or a
  cold start's load). This is the rung that must be prominent, not a footer.
- `loaded` — model in memory, microphone closed. Warm, not armed. A hold will open the mic.
- `listening` — model in memory and microphone open (armed), no transcription running. This is the
  "microphone session" as distinct from the "transcription session": the mic is held and the app
  is background-alive, but nothing is being transcribed. It exists only when keep-listening has
  armed the app between dictations.
- `transcribing` — model in memory, microphone open, and a session is transcribing. The innermost
  rung.

`EngineActivity` is derived purely from `loadedModelID`, `isArmed`, `status`, and a new
`isLoadingModel` flag set around the load, so it cannot disagree with the machinery. `Status` stays
the session lifecycle; `DictationState` stays the one blocker-or-running reading a start path
surfaces; `EngineActivity` is the orthogonal engine/mic/transcription ladder, and a screen reads
whichever of the two it needs (a start path reads `DictationState`; the nesting indicator reads
`EngineActivity`).

**The two controls, each ending exactly one session.** The observed defect was that both stops ended
the transcription and neither ended the microphone. The model already has both operations; 0.0.73
makes both reachable and distinct:

- **Stop Transcribing** ends the transcription session and stays armed: it is `stop()` with
  keep-listening on, which drops the live session and the `.listening` status but leaves the tap
  open, so `EngineActivity` falls from `transcribing` to `listening`. Available only at
  `transcribing`.
- **Stop Listening** ends the microphone session: it is `disarm()`, which releases the tap and
  (the model unload riding with it) returns to `unloaded`. Available at `listening` and
  `transcribing` (from `transcribing` it stops the transcription and the mic together). A new
  request action, `DictationRequest.Action.disarm`, lets the keyboard ask for it over the container
  the same way `.stop` asks to end a transcription; the armed app honours it in `watchRequests`
  while idle-armed or transcribing.

**Model unload is automatic, not a third button (a judgment, overturnable).** A third, separate unload control was considered. Stop Listening already unloads as it disarms, and a separate "unload
but keep the mic" control would expose a rung (`listening` with no model) the start path cannot
produce and the next hold would immediately undo. So unload is not its own control; it rides
disarm. If a reason to keep a model resident with the mic released appears, this is the decision to
revisit.

**Preloading the selected model from launch.** `warmSelectedEngine()` already loads the selected
model into memory, but it was only called from `becameActive()`, and SwiftUI's
`.onChange(of: scenePhase)` does not fire for the initial `.active` on a cold launch, so a
freshly-launched app did not preload — the first dictation paid the load. 0.0.73 calls
`warmSelectedEngine()` once at app construction (a `.task` on the root, which runs on first
appearance regardless of scene-phase transitions), so the model is `loading` from boot and `loaded`
before the first hold. The prominence called for is the `EngineActivity` indicator showing
`loading`/`loaded` at the top of the dictation surfaces rather than a footer line.

**Where the indicator's shape is grounded, and what the comparison found.** The nesting is drawn as
concentric/again-nested rungs using iOS's own recording vocabulary already established here — the
`systemRed` capture colour for `transcribing` (the same the orange system indicator and every
record button use), a filled-but-not-red mark for `listening` (mic held, not transcribing), and a
neutral "Ready in memory"/"Loading" for the engine rungs. The dictus / Wispr Flow comparison owed
here was made on 2026-09-16 (from source and marketing, not from a device) and is written up in
**A.93**, which supersedes the `listening` half of this paragraph: the orange `listening` colour is
dropped there, because neither reference uses orange and it read as a second alarm beside
the red. The `transcribing` red and the neutral engine rungs are unchanged and are consistent with
both references (dictus's recording red `#EF4444`, its calm accent for idle).

**What is device-only.** `listening` (mic armed, not transcribing) and `transcribing` both require
real capture, which the simulator cannot do (no speech models, `AURemoteIO` will not start there),
so the ladder above `loaded` is exercised on a device. `unloaded`/`loading`/`loaded` and the
`EngineActivity` derivation itself are unit-tested against the recorder's three facts directly.

### A.92 — the settings footer budget: two lines, measured, enforced

**Every settings footer must render in at most two lines, and a test measures each one rather
than trusting the writer.** Footers were running two to three times the height of
the rows they explained; rewrite them for a person on a phone, one or two short lines, not
agent-facing mechanism descriptions; and add a mechanical check, holistic across the app.

**No SwiftLint or SwiftUI rule does this, so the check is a test.** SwiftLint is not in this
environment and adding it is a machine change; there is no built-in SwiftUI or Xcode rule for a
footer's rendered height. `FooterLengthTests` renders each footer at the footnote text style
(13.0pt, 15.5pt line height, measured 2026-09-16 on iPhone 17 Pro / iOS 26.5) and the inset-grouped
footer text width (about 362pt on a 402pt screen; the test measures at a conservative 355pt so a
passing footer has margin) and fails the build when one wraps past two lines.

**The copy is gathered so it can be measured.** A footer written inline in a `Section` closure
cannot be reached by a test, so every footer is a named value: the static copy in
`SettingsFooter` (with `allForTesting` listing it), and the state-derived footers on the type whose
state they read — `FullAccess.State.footer`, `KeyboardInstallation.State.footer`,
`DictationRecorder.MicAuthorization.footer`, `DictationState.guidance`, and a word source's
`explanation`. A view maps a model value to `Text(...)` and never composes footer prose itself
(the spine rule). `FooterLengthTests.everyFooterComesFromANamedValue` scans the view sources and
fails on a string literal inside any `footer:` closure, so the length budget cannot be bypassed by
inlining.

**Two footers are the path to a setting and carry no preamble**, because the two-line budget cannot
hold the Apple "then"-form route (`FullAccess.settingsSentence`, A.58's shape) as well as a
sentence about what the setting does: `installationNotAdded` and `fullAccessDenied` are the route
alone. What Full Access buys, and that nothing typed is sent, is on `fullAccessGranted`; the off
state's row already says it is off, so its footer spends its two lines on the actionable half.
This was a content trade made under the budget, reversible in copy, and is called out here so it
can be overturned.

### A.93 — the dictation strip made legible, the mic-on state made small, the return key marked (0.0.78)

**Two coloured banners that a person could not tell apart were the defect.** 0.0.73 drew the
live-dictation strip as one of two full-width banners of identical shape, `● WORD · tap to …`,
separated by colour and one word: red `systemRed` for `transcribing` ("tap to stop"), orange
`systemOrange` for `listening`, the mic held between dictations ("tap to turn off the mic"). The words were already on the strip; the
defect was that the two read as two flavours of one alarm, told apart by a red/orange code with no
key. The 2026-09-15 request had been for *distinct* indicators, and distinct is not the same as
legible. This is a miss of the kind where a feature satisfies a checklist rather than serving the
person using it.

**The comparison the fix is designed against** (owed on 0.0.73; made 2026-09-16 from source and
marketing, not from a device, and honest about which):

- **dictus-ios** (`getdictus/dictus-ios`, our exact keyboard-plus-app architecture, open source,
  read at HEAD 2026-09-16). Its indicator is in `DictusCore/Sources/DictusCore/Design/`. Colours
  (`DictusColors.swift`): recording red `#EF4444`, a calm blue accent `#3D7EFF` for the mic/idle,
  green `#22C55E` for success. **It never uses orange.** The live glyph is a moving waveform
  (`BrandWaveform.swift`, a 30-bar `CADisplayLink` mic-level renderer) plus an `AnimatedMicButton`
  (`Image(systemName: "mic.fill")`, a pulsing disc with a breathing ring), and `ProcessingAnimation`
  (three pulsing gradient bars) for the processing state. State reads from the glyph's motion and
  words, not from a colour a user must decode.
- **Wispr Flow** (closed, cloud; `docs.wisprflow.ai` and the App Store listing, read 2026-09-12).
  Its listening indicator is a waveform ("the waveform appears when it's working") plus a live timer
  in the Dynamic Island and Lock Screen. One live glyph, not two static banners.
- **The finding.** Neither reference distinguishes states with two differently-coloured banners.
  Each has one loud/live state and one calm state, one accent colour, and dictus never uses orange.
  0.0.73's strip did the one thing neither does. **A second finding bears on the return key below:**
  both references trigger dictation from a *dedicated mic button* on the keyboard (dictus's toolbar
  mic pill, "inspired by Wispr Flow"; Wispr's mic button), so neither marks its return key, because
  neither dictates from it. Our trigger is a hold on the return key (A.91), so the return-key mark
  is ours by necessity; only the mic glyph is grounded on them.

**The design, three parts, one build (0.0.78).**

1. **Transcribing keeps the strip and says what it is in words.** While words are being written into
   the field the three prediction bubbles are moot, so the recording state may take the whole strip.
   It stays `systemRed`, the one colour iOS's own orange indicator, every record button, and both
   references use for capture, and it reads as a plain sentence rather than a coded banner: "Typing
   what you say — tap to stop" (the model-name variant folds in as before). This is the loud state.

2. **The mic-on-between-dictations state is small and leaves the bubbles in use.** The requirement
   was that the indicator be small and not obstruct the visual use of the rest of the keyboard's
   suggestions. So `listening` is no longer a
   banner and no longer replaces the strip: the three bubbles stay drawn and tappable, and the
   mic-held fact is a small mark at one end of the strip. **Orange is dropped**, per the red/orange
   confusion and because neither reference uses it, and because iOS already lights its own orange dot
   when a process holds the microphone — a second orange of ours competes with the OS's own signal.
   The small mark carries its meaning in a mic glyph plus, where the strip has room, a short word,
   not in a rival colour.

3. **The return key is marked while dictation is enabled.** The request was for an indicator on the return key showing that it doubles as the hold for
dictation. A small mic glyph is drawn on the return-key cap whenever
   the dictation trial is on, always and not only while dictating, so the affordance (hold return to
   dictate) is visible without a manual. The glyph is `mic`, the SF Symbol family stock's dictation
   key and dictus's mic button both use (dictus draws `mic.fill` for its active button; the return
   mark is the outline `mic`, matching this keyboard's own resting-vs-active vocabulary — outline for
   shift-off and delete, filled for the active `shift.fill`). The *placement* on the return key is
   ours, recorded as ours because the references have no return-key mark to measure (finding above).

**Holistic across the app's Dictation tab.** The nested `EngineActivity` indicator (A.91) shares
the vocabulary, so its `listening` headline drops orange for the same calm treatment and its wording
matches the strip's, so the strip and the tab cannot say the same state two different ways.

**The waveform is the named follow-up, not built here.** Both references animate the live state with
a waveform, and motion would make "I am hearing you right now" legible without any word. It is left
out of 0.0.78 deliberately: it is a heavier addition to the keyboard extension, which stays lean
(A.91), and adding motion is a taste call that the owner decides, rather than one to pre-empt. It
is recorded here so whoever picks it up has the reference (`BrandWaveform`'s 30-bar `CADisplayLink`
mic-level renderer) and does not have to re-derive it.

**What is device-only.** As in A.91, `listening` and `transcribing` both need real capture, which
the simulator cannot do, so the strip's two live states and the return-key mark's behaviour during a
real dictation are a device reading. What the simulator does check: the strip wording and
colour per `DictationBarState`, that the bubbles stay drawn in the mic-on state, and that the return
key carries the mic glyph when the trial is on and drops it when off — all driven from the model
without capture. The unit tests pin the state-to-wording mapping and the return-key mark's
on/off gate against the recorder's facts directly.

### A.94 — the follower reads the field before it rewrites; the mic mark made orthogonal; the return key marked hold-to-end (0.0.79)

**The defect: the follower typed a correction into a field that had moved on.** The specimen was a phone screenshot on build 0.0.77, from 2026-09-16: a message was dictated and
sent, and a moment later the compose field filled with the tail of what had just been sent, the last
few words of the clip. The behaviour reads as a default applied to an empty field when a correction
is applied, rather than an understanding that the contents were deleted or that the message was
sent. It is not inferring intent. The cause, verified in the tree at
`fc994f0`: `TranscriptFollower` kept its own record of what it had inserted and diffed the transcript
against that record, never reading the field (`DictationTranscript.swift`, the old `edit(for:)`); when
the engine finalized the sent clip — a correction that would delete the old tail and retype it —
`poll` applied it blind, the `deleteBackward` was a no-op on the emptied field, and the retype landed
the tail back in. The strip still read Transcribing after the send, confirming the dictation had not
ended.

**The correction to the first fix, and the mandate.** The first design ended the dictation on an
emptied field. The part rejected was ending the whole dictation. The requirement was that only the dictated chunk
be cleared from anything that will be written back: when a previously transcribed thing is
rewritten, the code should check whether it is still there, and if it is not, not rewrite it. The
edit should be simplifying, removing edge cases and correcting the code architecturally. So the fix is not a new guard beside the others; it is the
follower's contract corrected.

**The invariant.** A dictation may rewrite only the text it last wrote, and only while that exact text
still sits immediately before the caret; the follower reads the field to decide, rather than trusting
its own record. A keyboard extension can only delete backward from the caret, so "still there" is
"still at the caret", which is the same limit the mechanism already had.

**What it deletes.** The blind apply in `poll`; and the whole `documentIdentifier` field-switch guard
in `poll` together with the `boundTarget` field it existed for. That guard ended a dictation with a
notice when the focused field's identity changed under a staying keyboard. Its case — the field no
longer holds what we wrote — now falls out of the follower re-anchoring, so it is not a separate
branch. **This is an observable behaviour change:** tapping a different field mid-dictation no longer
ends the dictation; the microphone stays open and new speech follows the caret into the field in front
of the person. `willDismiss` (the teardown stop that keeps the app
from being left capturing) and the stale-heartbeat guard (the app died) are unchanged: neither is the
insert path.

**What it adds, one rule.** `TranscriptFollower.reconcile(_:fieldBefore:)` replaces `edit`/`apply`.
It computes the divergent tail as before (`common`, `toDelete`, `toInsert`), then:

- A pure append (`toDelete` empty) always lands at the caret, wherever it is — this is what lets
  typing and dictation interleave (typing and transcription must be able to intermingle).
- A rewrite applies while the field is consistent with what it would delete. `documentContextBeforeInput`
  is a bounded suffix of the field, not the whole field, so consistency is over the overlap: the
  shorter of `fieldBefore` and `toDelete` is a suffix of the longer, and the overlap is non-empty. A
  rewrite longer than the returned context still applies in full — `deleteBackward` reaches past the
  visible window — because withholding it would break the 0.0.72 never-withhold rule from the
  truncation side.
- Otherwise the field has moved on (sent, hand-edited, caret moved, a different field): the follower
  re-anchors, writing nothing and taking the transcript as its new baseline. The stale clip is not
  rewritten; new speech continues as ordinary appends on the revisions that follow.

A `nil` `fieldBefore` (the host declines to report context) is "unknown" and fails open to applying,
keeping never-withhold; an empty `fieldBefore` is "the field is empty" and re-anchors. **Superseded in
0.0.81 (A.94b):** Messages and Safari report `nil` when nothing precedes the caret (A.87), so `nil` is
now read as empty and there is no fail-open branch.

**The delivered mark: the same principle across a teardown.** The follower's baseline is persisted to
the container as `DictationDelivery` (`delivery.json`, written on each edit that lands, cleared with
the transcript). A keyboard that adopts a live dictation on presentation restores it as the follower's
baseline instead of starting empty, so a dictation that was sent and then adopted after the app was
killed does not re-insert the whole transcript into the new field — the "multiple paragraphs plopped
inside" report. A cold-open return has no mark, so the baseline is empty and the
whole transcript lands: the 0.0.72 never-withhold rule, kept by construction. The mark holds a prefix
of the transcript's own text, so it adds no new category of stored text (DictationHandoff says so).

**Two residuals, to be observed on the device, not asserted here.** The rule gates rewrites, not
appends, and re-anchoring writes nothing in the revision that re-anchors. So:

- A correction and brand-new words that arrive in the *single* revision that re-anchors: the new
  words in that revision are not emitted; words in later revisions are. Whether that is a rare
  sub-100 ms coincidence in practice is a derivation, not a measurement, until the device says so.
- A pure-append finalize into an emptied field — the engine adding trailing punctuation to the sent
  clip — is not gated, so a stray character can trickle into the emptied field. The observed dump (a
  re-decode of the tail) is a rewrite and is gated; this is the milder append case.
  **Superseded in 0.0.82 (A.94c):** what trickled in was the message's tail, not a character, and a
  send now closes the clip, appends included.

Both are the place to listen on the device. If either shows, the next step is a committed-offset
state that carries the boundary between the sent clip and new speech; it is not built now because the
transcript carries no clip boundary to split on (no segments; `settled`/`volatile` does not mark the
delivery point, since a send can precede the engine's finalize), so recovering the boundary needs a
length heuristic — added state and a guess, against the "simplifying edit" mandate. Built when the
device says it is needed, not guessed. (Design decisions, 2026-09-16.)

**The mic-on indicator made orthogonal (change to A.93).** 0.0.78 made the mic-held state a small
mark and dropped orange; it still tied the mark to a single `DictationBarState` case, so the strip
swapped between the transcribing line and the bubbles with a frame of neither in between. The requirements were that the strip should not flicker to neither, that the mark should be
orthogonal to what the strip shows, and that the mic being hot must be shown on the keyboard as well
as by the operating system, without taking the whole strip." So the mark is now lit whenever the microphone
is open — `micIsHot` is true for `transcribing` *and* `listening`, independent of who owns the strip —
and stays lit continuously across the transcribing-to-listening transition, so the eye never sees
"neither". The redundancy with the red strip while transcribing is deliberate: it is what buys the
continuity. `starting` and `stopping` do not light it (the mic is not yet, or no longer, open).

**The return key marked hold-to-end (change to A.93).** The return key doubles as the dictation key
(A.91), and a second hold on it ends a live transcription (`DictationClient.toggle`). Nothing showed that holding return again ends
dictation. So the return badge, which 0.0.78 drew as a `mic` whenever the trial was on, now switches
to `mic.slash` while a transcription is live (`starting`, `transcribing`, `stopping` — the states a
hold would stop), and back to `mic` for the mic-held `listening` state, where a hold starts a new
dictation rather than ending one. The badge follows `dictationBarState` through `updateBar` without a
key rebuild.

**What is device-only.** As throughout A.91, the live states need real capture, so the follower's
behaviour under a real send, the orthogonal mark's continuity across a real transition, and the two
residuals above are a device reading. The simulator checks, and the unit tests pin: the
follower's reconcile against `fieldBefore` for every case (append, rewrite, truncated context both
ways, nil context, sent, hand-edited, caret-moved, different field, cold-open adoption, adoption after
a send via the delivered mark); the mic mark lit for `transcribing` and `listening` and dark for
`starting`/`stopping`; and the return badge's `mic`/`mic.slash`/none mapping.

### A.94a — the loading state given the states it actually has: per-engine, timed, and able to fail (0.0.79 follow-up)

**The report.** On 0.0.79 the app would not load a model. Its "Loading…" state spun forever, in the
app and not the keyboard, and the engine was not named.

**Not from the 0.0.79 diff.** The whole model-load path is in `KeyBored/Dictation/` (the recorder and
the engines), and `git diff --name-only fc994f0 0029fe4 -- KeyBored/Dictation/` is empty: that
directory is byte-identical to 0.0.78. The app also references none of the types 0.0.79 changed (the
follower, the delivered mark), and the container I/O it might have shared holds no lock — `DictationHandoff`
reads with `FileManager.contents` and writes with `Data.write(.atomic)`, no `NSFileCoordinator` or
`NSFilePresenter` anywhere, so the keyboard's new `delivery.json` write cannot stall the app. Both
pipeline gates, which load the real Whisper and real Parakeet models, passed on the 0.0.79 tree. So
nothing in the cut can be the cause, and the same hang would meet 0.0.78 on the same device.

**The hypothesis, held as a hypothesis.** The "Loading…" text (`DictationScreen`) is gated on the
catalogue load, which ran `for engine in engines { await engine.loadCatalogue() }` and set one global
`catalogueLoaded` bool only after the whole loop. Of the three engines only `AppleSpeechEngine`
overrides `loadCatalogue`; the other two inherit the no-op default. `AppleSpeechEngine.loadCatalogue`
does `await SpeechTranscriber.supportedLocales` (`AppleSpeechEngine.swift:47`), it is first in the list,
and it is present only `if #available(iOS 26, *)`. `SpeechTranscriber`/`SpeechAnalyzer` are the iOS 26
beta speech APIs. **If** `supportedLocales` stalls on the iOS 27 beta (the 2026-09-14 crash on file was
an iOS 27.0 device), the loop never passes the first engine, the bool never flips, and the screen loads
forever with Whisper and Parakeet never shown either. This is a hypothesis, not a measurement: it is
confirmed by a 0.0.78 reinstall hanging the same way on that phone (identical code), or by a call
to `SpeechTranscriber.supportedLocales` stalling on an iOS 27 simulator runtime and returning on 26. As
of 2026-09-16 only the iOS 26.5 runtime is installed on the test machine (`xcrun simctl list runtimes`), so the
runtime check is not yet run, and installing a 27 runtime is a system change held for approval.

**The observation: the first half is confirmed.** On the phone, 0.0.78 also failed to load a model
at all. So 0.0.78, whose model-load and catalogue code is byte-identical to 0.0.79 and 0.0.80, hangs the
same way on that phone. That confirms the half the diff argument predicted: the cause predates 0.0.79 and
is not in its change. It does **not** yet name the engine — 0.0.78 has no per-engine failure state, so it
cannot say which `loadCatalogue` stalled, which is the whole reason 0.0.80 adds one. The engine name is
the still-open half, and 0.0.80's failed row (or a 27-runtime check) is what closes it. It is recorded
here as a device observation, not as proof the Apple Speech call is the one hanging.

**The fix, general and independent of that reading.** A screen gated on an unbounded loop with a single
bool, no per-engine outcome and no timeout, is an error state that looks like loading — the fail-loudly
rule (operating-values.md), and a defect whatever the device says. The states each load actually has are
now modelled, per engine, not as a global flag:

- **Per-engine catalogue state.** `DictationRecorder.EngineCatalogue` is `loading`/`loaded`/`failed(String)`,
  stored per engine id. `loadCatalogue` runs the engines concurrently in a task group, each under
  `withTimeout(seconds: catalogueTimeout)`; a stalled engine becomes `.failed` after the timeout while the
  others load. `catalogueLoaded` is gone, replaced by `catalogueSettled` (no engine still loading), so a
  warm-up or a start waits on settled, never on every engine succeeding.

- **The Models section maps the selected engine's own state** (`selectedEngineCatalogue`): its models when
  loaded, a spinner while loading, a named failure line when failed. One stuck engine no longer hides the
  rest, and the failure names the engine and why (`modelsUnavailableLine`).

- **The in-memory model load, same shape.** `warmSelectedEngine` and the start path wrap `engine.load`
  in `withTimeout(seconds: modelLoadTimeout)`; a hang or a throw sets `modelLoadFailure`, which the engine
  section shows as a red line (`modelLoadFailureLine`) rather than a spinner that never clears. The start
  path also surfaces it through the existing `fail` status.

- **`withTimeout`** is a free function racing the work against `Task.sleep`; it cancels the loser and, on
  the sleep winning, was to throw `DictationTimeout`. **This did not work until 0.0.94**: a task group waits for its children even
  after it is cancelled, so a call that ignores cancellation held the caller for as long as it ran. A.104 has
  the measurement and the mechanism that replaced it.

**The timeouts are provisional.** `catalogueTimeout` 8s and `modelLoadTimeout` 60s, set from reasoning
(a catalogue fill is sub-second; a first-run CoreML compile is tens of seconds), recorded as provisional
until the device tunes them; a value too small fails a slow but honest load. The
recorder takes them as init parameters so a test drives short ones.

**What the tests pin, all app-side, no device.** A stalled engine's catalogue goes `.failed` under a short
timeout while a second engine's models load and the catalogue settles; the selected engine being the
stalled one surfaces as `.failed` with the unavailable line, not a spinner; a model load that hangs times
out to `modelLoadFailure` and a load that throws surfaces the engine's reason; and `withTimeout` throws on
overrun and returns a fast result. (Their hangs were cancellable sleeps, which is why they passed; A.104.)
What stays device-only is the confirmation of the hypothesis itself —
whether `SpeechTranscriber.supportedLocales` is the call that hangs on iOS 27, which only the phone or a 27
runtime shows.


### A.94b — a dismissal's stop left for the app to read; `nil` before the caret read as nothing there (0.0.81)

**The specimens, all BoreKey 0.0.80 on a phone, Parakeet.** The bug persisted, and came and went.

- A screenshot: the sent bubble began with a doubled first word, the emptied field held the whole sent
  dictation again, and the strip still read "Typing what you say · Parakeet". A message two seconds after
  a send joined the sent text and its repeat with no space between them.
- One message held the same dictation three times, each copy longer than the last and each joined to the
  next with no space.
- Three sends in five seconds: each copy after a send was missing its first letter, and the middle one
  was a different reading of the same speech.

**0.0.80 did not cause it.** `git diff 0029fe4 535bfa9 -- Shared/ KeyBoredKeyboard/` is empty; 0.0.80
changed only the app's loading state (A.94a). These are two paths 0.0.79 did not close.

**Path A: the dismissal erased its own stop.** `DictationClient.willDismiss` (0.0.77 to 0.0.80) wrote a
stop request and then called `consume`, and `DictationHandoff.clear()` removes `request.json` together
with the transcript and `delivery.json`. The app reads requests every 0.2 s, so it never saw the stop and
went on transcribing; its one-second heartbeat rewrote `.listening` with the whole run; and the next
presentation adopted it with the delivered mark deleted, so the follower started empty and typed the
whole transcript at the caret. Every seam this path makes has no space, because Parakeet's text is
trimmed (`ParakeetEngine.swift`, the transcribe closure). That accounts for the specimens above.
0.0.79's test of the dismissal passed because its fake store's `consume` never cleared the request. The
real one does.

**Path B: `nil` before the caret was read as "unknown" and the rewrite applied.** 0.0.79 gave
`reconcile` a `nil` context that failed open (A.94). Messages and Safari report `nil` when nothing
precedes the caret (A.87, measured 2026-09-10), and an emptied field after a send is exactly that. So
whenever Parakeet's whole-run re-decode (every 2 s, unwindowed) changed an early word after a send, the
rewrite applied: its deletes met an empty field and did nothing, and its insert, which is the correction
less its common prefix with the sent text, landed alone. With "Well" and "While" the common prefix is "W",
which is why the first letter is missing.

**"I I" is Parakeet's reading, not the keyboard's.** A derivation from the code: the follower only ever
inserts suffixes of a trimmed transcript, so every join it makes has no space ("again.I"), and "I I" has
one. It came from inside a single decode. The sent text and one of the specimens both carry it and the refill does not,
because the whole-run decode reads the opening differently from pass to pass.

**The change.**

- `willDismiss` writes the stop and clears nothing. The stop is the record that the dictation is ending,
  and the app keeps it until it has written the `.finished` that answers it (`performStop` clears the
  request only after publishing). `didPresent` reads it through `DictationStore.stopPending(for:)` and
  does not adopt a `.listening` whose session has a stop pending. The `.finished` is cleared by whichever
  presentation finds it, as before. After this, a presentation mid-dictation cannot type the transcript a
  second time. Closing and reopening the keyboard while dictating now actually ends that dictation, which
  is what 0.0.77 meant it to do.
- `reconcile(_:fieldBefore:)` takes a `String`, and the client passes the host's `nil` as `""`, the same
  reading `KeyboardController` already made of it. There is no "unknown" context left in the follower, so
  a rewrite with nothing before the caret re-anchors instead of typing its tail. Appends are not gated, so
  never-withhold (0.0.72) is untouched. A host that reports `nil` while text *does* precede the caret would
  now lose rewrites (not appends). No such host has been measured; the A.94 fail-open was written for one
  that was assumed.

**What the tests pin, and what they do not.** `aDismissalsStopReachesTheContainerAndStaysThere` goes
through the real app-group container on the simulator: after `willDismiss` the stop is in `request.json`
and the delivered mark is still there. `aPresentationWhileADictationIsBeingStoppedTypesNothingAgain` and
`aRewriteAfterASendTypesNothingIntoTheEmptiedField` reproduce two of the specimens on the fake store, which
now clears the request on `consume` as the container does. All three failed on 0.0.80's code in the form
first written (2026-09-23, "Test run with 3 tests", 5 issues) and pass after the change. A reading
that has not yet caught up with the host's own clear (a stale context, rather than `nil`) is not handled
and has no evidence behind it. Whether Messages dismisses and re-presents the keyboard around a send,
which Path A needs, is device-only. So is the whole of the live behaviour, as throughout A.91.

### A.94c — a send closes the clip, appends included; the dictation carries on as a new transcription (0.0.82)

**The specimen.** Text was still typed into the field after a message had been sent or edited, and
after a dictation was ended from the strip. The report opened with a stray leading phrase before the
intended words, itself an instance of the bug. Which build it came from is not known; this path is the same in every build up to 0.0.81.

**The cause: an extension of the sent clip was let through as an append.** A.94b closed the two ways a
send let text back in, and neither is an append. 0.0.79's rule was that "a pure append always lands at
the caret", so that typing and dictation interleave. But Parakeet re-reads the whole run every two
seconds and takes time to decode (`ParakeetEngine.makeSession`), so it runs up to about two seconds
behind the voice. The last words of a message are therefore often read after the person has tapped
send. They arrive as an extension of the transcript, the follower appended them into the emptied field,
and the next dictation continued after them. The red bar does the same thing a step later: a stop starts
the final decode (`ChunkedDictationSession.finish`), and a send made while it runs puts the final
reading's extra words into the emptied field. A.94's second residual ("a stray character can trickle into
the emptied field") named this path and underestimated it: what trickles in is the tail of the message,
not a punctuation mark. The leading space in that message is consistent with it: an append after a send
carries the separator, and a person starting a message does not type one. That reading is not checked,
because the message before it is not on record.

**The rule, and why it has to cover appends.** The transcript carries no boundary between the words
that belonged to the sent message and the words said next, so no rule over the text alone can tell a
late tail from new speech. The field can: after a send, nothing precedes the caret. So
`TranscriptFollower.reconcile` now has a fourth outcome, `.closed`. When the clip has written and the
field holds nothing before the caret, the clip is closed and nothing more of that transcript is written,
corrections and extensions alike. The follower answers `nil` from then on. The other three outcomes
(append, consistent rewrite, re-anchor under a hand edit) are unchanged while the field holds something.
A dictation that has not written yet is never closed, because starting in an empty field is normal.

**The dictation carries on.** A closed live clip does not end the dictation as a whole. Only that
chunk of dictated text is cleared from anything that will be written back (A.94). The client begins a new one
(`DictationClient.carryOn(afterClosing:)`) with a `.start` for a fresh session, which the armed app now
takes as superseding the live transcription (`DictationRecorder.takesStart`: from rest or over
`.listening`, never for the running session). `performStart` already ended a live transcription without
disarming. The microphone stays open throughout. The strip passes through "Starting" for the moment the
new transcription takes to begin, and what is said next is a transcript of its own. A clip closed while
stopping (the red bar, then a send) simply ends there: its final reading belongs to the sent message, and
the terminal transcript is consumed when it arrives.

**What else this changes.** A different, empty field tapped under a staying keyboard, and an adoption
into an empty field after a teardown, now close the clip the same way and carry on as a new
transcription. Before, new speech continued the old transcript by appending. Words said in the moment
between the send and the new transcription beginning belong to neither and are not typed. On a device
that moment is a model already in memory and a tap already running, so it should be short. It has not been
measured.

**What the tests pin.** On the fake store: a sent clip's tail read after the send types nothing, and the
next transcript lands on its own (`aSentClipsTailTranscribedAfterTheSendIsNotTyped`); a stop, then a send,
then the final reading types nothing (`aStoppedDictationSentBeforeItFinishesTypesNothing`). Both failed on
0.0.81's code with " being there." in the field. In the follower: a send closes the clip whether the next
revision corrects or extends it, and a dictation that has not written is never closed. For the app:
`takesStart` accepts a start from rest and over a live transcription and nothing else. What stays
device-only: the length of the carry-on gap, and every live reading, as throughout A.91.

### A.95 — landscape is its own layout (0.0.83)

**The specimen.** A report called the landscape layout poor design that missed a use case. It came
with two landscape captures of the same GitHub comment field on a 430pt phone (iOS 27): stock, and
BoreKey 0.0.82. Ours was its portrait large-phone layout drawn sideways, 135px
caps on a 168px pitch against stock's 96 on 120, about 150px taller, and the host's field went under
its own toolbar. Nothing in the code or this document had mentioned landscape: every metric was chosen
by width alone.

**What iOS gives an extension in landscape**, read on the iPhone 17 Pro Max simulator (956pt, iOS 26.5)
by logging the extension's view and by capturing stock and this keyboard in one Messages field:

- A centred view, the screen less 117pt a side: 722pt on a 956pt screen. The side columns carry the
  globe and dictation keys, drawn by the system.
- Vertical size class compact. That is what selects the posture (`Posture(_:)`), so an iPad, which is
  never compact vertically, keeps its portrait keyboard in either orientation.
- No system band above the view: the plate's top is the view's top. Portrait's 48px band does not exist.
- A band under the view: 63px on 26.5 (the view's bottom logged at 1257 of 1320) and 60px on the phone.

**Stock's landscape keyboard**, 3x pixels. The 26.5 figures are simulator captures; the iOS 27 ones
are read off one photo and have not been checked against a second.

    row tops    26.5 sim   846  952  1057.3  1163   caps 82   pitch 105.67   75px under the last row
                27 phone   768  888  1008    1128   caps 96   pitch 120      66px under the last row
    bar         150px from the view's top to the first row, both releases
    columns     12px margin, 18px gap, ten equal letters: 198px at 722pt, 189 on the phone
    shift/del   4/3 of a letter
    bottom row  on the letter columns: `123` over q-w, return over o-p, space between;
                the input-mode key, where the system asks for one, takes w's column
    fields      email `@` and `.` one column each; URL `.` `/` `.com` two each;
                address `.` 155px and return 284px, 0.8 and 1.4 columns, the one row off whole columns
    glyphs      letters 0.867 of portrait (q 45 vs 52, l 46 vs 53, L 40 vs 46 ink height);
                titles 0.845 (`123` 69x34 vs 82x40); symbols 19pt (60x52 vs 63x54 at 20);
                baseline 16px under the cap's centre
    preview     bulb 270px over a 198px cap, 190px above the cap's top; sides leave it 47px above
                the cap's top and meet the cap 14px below it; `g` 48x79 ink, top 78px under the bulb's

On the phone the bottom row is a letter-wide `123` and emoji key, a 1232px space bar and a 398px
return; the rule above predicts 191, 191, 1235 and 400 at 698pt.

**The rework.** `KeyboardMetrics` is the single resolved size: a width, a posture and a release go in,
and every length the keyboard draws comes out. The geometry carries it, and the view, the extension's
height constraint and the try-it keyboard read it rather than asking `StockMetrics` by width. Portrait's
values pass through unchanged; landscape's are `StockMetrics.Landscape`. The release is chosen by the
running OS's major version, because the rows are the one thing 26 and 27 disagree on. The bottom row
cells are widths of three kinds (a fraction of the width, a number of columns, or flexible), so one
list describes both postures.

**Measured after, same simulator, same field, 2026-09-29.** Row tops 846/952/1057/1163 against stock's
846/952/1058/1163; caps 82. Every cap edge within 2px of stock's along all four rows. Glyph ink boxes:
`q` 29x45 on both at the same position; `123` 70x33 vs 69x34; shift, delete and return within 1px,
return 2px low. Preview outline within 3px of stock's at every row scanned; `g` 48x77 at stock's top
against 48x79. In dark appearance it draws and types in Messages. Portrait at 440pt afterwards: 135px
caps on a 168px pitch, as before.

**What is not the same, and not chased.**

- Stock's top-row preview rises through the top of its keyboard into the host: its `t` sits 15px higher
  than ours. Ours clamps to the view's top, as it does in portrait (`KeyPreview.layoutSubviews`).
  Whether an extension can draw above its own view was not tested.
- The iOS 27 row values rest on one photo. The 27 simulator was not run.
- The bar's bubble text is portrait's size; stock's landscape candidates were not measured.
- Horizontal centring against the system's side columns was checked on the 956pt simulator only.

### A.96 — the double-space period, on iOS's own switch (0.0.84)

**The ask.** A double tap of space for a period, as stock has it, was requested. A stock attribute
BoreKey lacks is a bug under the definition in AGENTS.md. The system's own setting is the source of
truth for whether this is enabled or disabled, and the change is built as one architectural change,
not a patch.

**The switch.** Settings, General, Keyboard, "." Shortcut, described there as "Double tapping the
space bar will insert a period followed by a space." Its specifier in the runtime's
`KeyboardSettings` bundle (A.50 has the path) names `KeyboardPeriodShortcut` in
`com.apple.keyboard.preferences`, default 1. Measured on the iPhone 17 Pro Max simulator, iOS 26.5,
2026-10-23, with `xcrun simctl spawn <id> defaults read com.apple.keyboard.preferences
KeyboardPeriodShortcut`: absent on a fresh device whose switch draws on; 0 after one flip off; 1
after flipping back. So absent reads as on. The domain is the one A.51 measured this extension
reading from another process with `hasFullAccess` false.

**Stock's rule**, measured the same day in a Messages compose field on that simulator, stock English
keyboard, taps posted with `tools/tap.swift` (30 to 50 ms holds), the field read off a screenshot
after each run:

- `hi`, space, space at about 0.3 s: `Hi. `, and the next letter is a capital (`Hi. X`).
- The window, start of tap to start of tap: 0.6, 0.7, 0.8, 0.9, 1.0, 1.1 and 1.25 s made the period;
  1.3 s (twice), 1.35 s (twice), 1.4, 1.7 and 2.2 s made two spaces. The two taps carry the same
  process-launch latency, so the interval is close to what the extension would see; it is not
  measured on a device.
- A third quick space after the period: a plain space, `Hi.  `.
- Two quick spaces in an empty field: no period.
- The character before the first space: a period followed a letter, a digit, `)`, `"`, `'`, `/` and
  `@`. It did not follow `.`, `,`, `!`, `?`, `:`, `;` or `-`, each of which left two spaces. The
  quotes were typed with Messages' smart punctuation on, so the characters were most likely the
  curly ones.
- `teh`, space, space: `the.`, the correction in first and the period after it.
- One delete after the period took out the space only, leaving `Hi.`.
- With the switch off, this keyboard: two spaces (`Hi  x`).

**What was built.** `PeriodShortcut.applies(before:elapsed:)` is the rule as a pure function: the
text in front of the cursor must end in a space with a character in front of it that is neither
whitespace nor one of the seven refused, and the space before it must be the previous insertion,
within 1.25 s. `PeriodShortcut.isEnabled` reads `SystemKeyboardPreferences.periodShortcutEnabled`,
on when absent. Both space bars reach `KeyboardController.commitWordWithSpace(at:)`, which commits
the word, then either replaces the space with `. ` or inserts a plain one, so there is one place a
double space is decided. "The previous insertion was a space" is one optional time: the insert
funnel clears it and the space path sets it, so anything inserted between two spaces ends the pair
without knowing there is one. There is no switch in the app: the system's is the only one, the same
arrangement as A.51's haptics since 0.0.74. `SystemKeyboardPreferences` moved out of
`KeyPressHaptics.swift` into its own file, the one place that opens the domain.

**Checked on this keyboard**, in Messages on the same simulator, BoreKey 0.0.83 plus this change,
mark read off the space bar: a quick pair `Hi. ` with a capital after; 1.1 s `Hi. `; 1.5 s two spaces;
a third space plain; the switch written off with `defaults write` while the keyboard stayed up gave
`Hi  x` and written back on gave `Hi. X`, so the read is live; dark appearance types `Hi. X`.

**Not measured:** stock in URL, email and secure fields; any other character before the first
space (an em dash among them, which `-` suggests is refused); whether a space or a delete, a shift or
a plane key between the two spaces ends stock's pair (here a delete or a cursor move is decided by
what it leaves in the field, and shift and the plane keys do not end it); all of it on a device.

### A.97 — the gap in front of delete goes to the key before it (0.0.85)

**The ask.** The logical (not drawn) box for the delete key was to be made slightly smaller, because
it was hit when reaching for an apostrophe.

**Stock, measured** on the iPhone 17 Pro Max simulator (440pt, iOS 26.5), 2026-10-23, in Messages:
`hi` typed, then one tap in the gap, the field read back with Vision OCR off a screenshot, the plane
confirmed the same way before each tap. Key edges read off the screenshot's white runs at y 785 to 812:

- Letters row 3: shift 6.7 to 56.7, z 71.3 to 108.7, m 331.3 to 368.7, delete 383.3 to 433.7.
  Numbers row 3: `#+=` 6.7 to 56.7, `’` 314.0 to 368.7, delete 383.3 to 433.7.
- `’`/delete gap: `’` at 362 to 375, delete at 376 to 387. So stock splits it at about the midpoint.
- m/delete gap: m at 370 to 376, delete at 378 and 380. Also about the midpoint.
- shift/z gap, for contrast: shift at 56 to 66, z at 69. Not the midpoint: shift takes about three
  quarters of its gap. So stock has no single "nearest edge" rule, and this is not one either.

**This keyboard before the change** (BoreKey 0.0.84, same field): `’` through 372, delete from 375,
which is the nearest-centre fallback in `KeyboardGeometry.hitTest` (the centres' midpoint is 374.9).
So it was within about 1pt of stock, and "smaller" means smaller than stock: a deliberate departure.

**What was built.** In `hitTest`'s gap fallback, delete is not a candidate for a point in front of its
drawn leading edge, so that gap goes to the key before it, on every plane, width and posture. Delete
keeps its frame, the margin beyond it, and the row gaps. One rule in the one place a point becomes a
key; `DeleteKeyRegionTests` sweeps the gap at four widths on all three planes.

**Checked on this keyboard**, same field, BoreKey 0.0.84 plus this change: `’` at 372, 375, 378, 381
and 383; delete at 385 and 390; m at 372, 376, 380 and 383; delete at 385 and 437. In dark appearance
m at 380 and delete at 390. Not measured: a device, and landscape on the simulator.

**Restated as each key's claim, 0.0.86.** The first version was a patch: the rule was a `role == .delete` test inside the
general nearest-centre fallback. Each key now states which gaps it may answer for, `Key.reach`, beside
its drawn `frame`, and `hitTest` reads only that; delete's reach starts at its leading edge and every
other key's is unbounded. Behaviour is unchanged and `DeleteKeyRegionTests` still sweeps it.

### A.98 — long words, and Auto-Correction as a level (0.0.86)

**The asks.** Two requests: long words were not known to the dictionary, and auto-correction should
have an adjustable aggression. They turned out to be one change, built as one architectural change
rather than a patch.

**What was measured.** `KeyBoredTests/LongWordMeasurement.swift`, disabled, run on the iPhone 17 Pro
Max simulator on 2026-11-01 against the bundled list at 402pt. For each length, 120 words drawn from
the list with a fixed seed, typed as taps on their key centres with Gaussian noise of σ key pitches
in each axis, either as spelled or with one slip at an interior position: a letter dropped, doubled,
swapped with the next, or replaced by a letter two keys along the row. And the same words held out:
typed correctly, with the word itself struck from what the taps could become, which models a real
word that is missing from the list.

**The matcher was not the problem.** With one slip and σ 0.2, the wanted word was the top reading for
68 to 79 of 80 ten-to-fourteen-letter words (dropped letter), and 79 of 80 (doubled). **The boundary
was.** It committed none of the dropped-letter words at any length, at most 2 of 80 doubled, and 2 to
11 of 80 swapped. A.29's rule, that a boundary never buys an edit, was the cause: its probe set held
no long word with a slip, so "the edit count separates the classes exactly" was true of a set without
the case that was reported. Its junk is all eight taps or shorter.

**The list was mostly not the problem either.** Every common long word checked was in it, from
`unfortunately` to `troubleshooting`. What is missing is newer compounds and names: `screenshot`,
`smartphone`, `workflow`, `bluetooth`, `instagram`.

**The rule now** (section 6.3): an edit costs a price on top of the matcher's penalty, set so that one
dropped tap commits at dead centre from a level's `shortestEditedWord` taps; a space nobody struck is
never bought. Percentages, the four levels against today's rule, from the same rows (σ 0 and 0.25):

    held out, rewritten, by length 2..14
    σ 0     today      0 72 67 63 58 52 28 22 27 11 12 14  6
            light      0 72 55 49 51 41 22 20 26 11 12 14  6
            standard   0 72 67 63 58 52 28 68 68 64 53 63 48
            strong    60 83 88 74 93 92 89 91 87 72 64 69 52
    σ 0.25  today     39 88 89 67 59 52 38 27 21 14  7  8 10
            light     26 75 77 52 53 44 34 24 18 14  7  8 10
            standard  39 88 89 67 59 57 65 73 70 70 58 49 49
            strong    71 92 92 88 96 93 91 90 82 75 62 53 52

    slipped, fixed, by length 4..14 (four slips pooled)
    σ 0     today and light  0 at every length
            standard   0  0  0  0  0 61 65 92 92 93 96
            strong     0  0 42 65 75 84 87 92 92 93 96
    σ 0.25  today      1  2  2  2  2  2  2  2  2  1  2
            standard   1  2  2  8 24 64 82 88 91 94 93
            strong     3 18 43 58 69 81 85 89 92 94 93

Correctly typed words commit as themselves 99 to 100% at every level.

**What the held-out rows overstate.** A long word held out of this list is nearly always an inflection
whose siblings are still in it, one edit away, so it is the worst case. The words actually missing
are compounds and names, and a probe of 39 of them at dead centre stood 33 at today's rule, light and
standard alike, and 28 at strong (which added `iphone` → `phone`, `wifi` → `wick`, `postgres` →
`postures`, `backend` → `backed`). Priced like a letter, a missing space had split six more at
standard (`smartphone`, `bluetooth`, `livestream`, `autocorrect`, `javascript`, `washington`), which is
why it is never bought. Of 29 slipped long words, standard fixed 18 and strong 23; light, 2.

**Whose the numbers are.** Light, standard and strong at (0.35, never), (0.5, 9) and (0.65, 6) are a
judgment from the tables, and can be overturned by whoever disagrees.
Standard keeps today's slack, so everything short is as it was, and nine taps is one past the longest
junk in A.29's set. Whether the default should give up some held-out long words for long slips depends
on how often a person's long words are missing from the list against how often they slip, and neither
was measured; a level is how somebody for whom that comes out differently says so.

**Found and left alone.** `screenshot` → `scree shot`, `macbook` → `ma book`, `frontend` → `fro tend`
and `superclass` → `super lass` happen at every level, today's included: `n`, `b` and `v` border the
space bar, so the matcher can read one as a struck space with no edit. Recorded as a defect of its
own, not addressed here.

**Not measured:** a device, real typing (every row is synthetic taps), the words a real user typed, landscape.

### A.99 — the voice keyboard: a second extension that starts on appear when the app is armed

**What was asked.** A separate, audio-only keyboard that could start dictation as soon as it is
presented, without removing anything from the typing keyboard.

**Both presumptions behind it, checked.** One app may carry several keyboard extensions: Apple's
archived Custom Keyboard guide, read 2026-11-18, "Create one keyboard per language, each as a
separate target that you add to a common containing app". And presentation is observable:
`UIInputViewController` is a `UIViewController`, and `viewDidAppear` already drives the typing
keyboard's presentation work.

**The shape.** A second extension target, `VoiceKeyboard` (`com.tg-techie.app.keybored.voice`,
displayed as "BoreKey Voice"), compiling the same `Shared/` code without its resources, and the
plumbing both keyboards need (`ProxyDocument`, opening the app through the responder chain) moved
to `KeyboardExtensionShared/` so it exists once. The voice keyboard draws `VoiceKeyboardFace`, a
value computed from `DictationClient`: one line and at most one button (Start Dictation, Stop or
Dismiss), plus delete and return, and its own globe only when `needsInputModeSwitchKey` says iOS
is not drawing one.

**The one rule it adds is `DictationClient.beginIfArmed()`.** On each presentation the voice
keyboard adopts a live dictation (`didPresent`) and otherwise starts one only if the app is armed,
over the container, so focus stays in the host. From cold it waits for the button. Opening the
app from an appear would loop: the app comes forward, the person swipes back, and the keyboard
presents again. That path is not expressible: `beginIfArmed` has no route to `open`.

**Measured 2026-11-18, iPhone 17 Pro Max simulator, iOS 26.5, Contacts' search field, build of
`689c3f3+` signed for the simulator, keyboard chosen by name from the globe's
list.**

- Full Access off: the face read "Turn on Full Access to dictate." with no button.
- With Full Access on and a fresh `armed.json` heartbeat written into the app group every half
  second by hand (the app not running), presenting the keyboard wrote `request.json` with
  `"action":"start"` and the face read "Starting…" with Stop. Contacts stayed frontmost. With no
  app to answer, the start timed out at 15 s to "Dictation didn’t start. Tap to dismiss." with
  Dismiss, in dark appearance. Dismissed while the heartbeat was still fresh, it read "The
  microphone is on." with Start Dictation.
- With the heartbeat stale, re-presenting started nothing and read "The app opens to start
  listening."; tapping Start Dictation opened the app on its dictation screen.
- Not measured: a real capture end to end. The simulator capture failed in the suite
  (`AURemoteIO ... failed: -10851`), so the words arriving in the host is a device check.

**Two observations, not acted on.**

- iOS lists the extension as "BoreKey Voice — BoreKey", in the globe's list and in Settings, while
  the typing keyboard is listed as "BoreKey". It appears to add the app's name when the
  keyboard's differs. This reading was not tested with another name.
- The Full Access alert read "Allow Full Access for “BoreKey” Keyboards?", plural. Whether one
  switch now covers both keyboards was not settled: the second Settings page could not
  be told apart from the first. It matters because `fullAccess.lastReported` is one value that
  both keyboards now write, so the app shows whichever presented last.

**The microphone as its own reading.** 0.0.87's face was one sentence per phase, and only
armed-and-idle mentioned the mic ("The microphone is on."). On the device, what was missing was
whether the microphone was on or off. The mic and the dictation are
two nested facts (A.91), and the face now carries both: a calm "Microphone on" / "Microphone off"
indicator with `mic.fill` / `mic.slash`, worded as the app's Dictation screen words it, above the
line, in every phase; and Stop Listening, offered only at rest with the mic open, since a live
dictation is ended by Stop first. Without Full Access the indicator is not drawn, because the
container cannot be read.

The reading under it changed shape rather than gaining a twin. `DictationClient.isListeningArmed`
was read only at `.idle`, so it could not say whether the mic was open during a dictation. The app
writes the armed heartbeat for as long as its capture runs, transcribing or not, and removes it
on disarm (`DictationRecorder.startArmedHeartbeat`, `performDisarm`; read 2026-11-19). So
`isMicrophoneOpen` is that heartbeat read in every phase, and `isListeningArmed` is now derived
from it (`phase == .idle && isMicrophoneOpen`), so the typing keyboard's strip and the voice
keyboard's indicator cannot disagree.

### A.100 — one dictation state for every surface, and each keyboard set up on its own

**What was asked.** On 0.0.88 the states and the two keyboards were not represented everywhere, and
the work had become a stack of patches. Stop Listening should take one tap, and the fix should be a
net reduction in code, architecturally as well. The plan was one shared state for the app, both
keyboards, and the Live Activity; one-tap Stop Listening; and the app showing both keyboards' setup.

**The cause was one fact with four spellings.** The typing keyboard's strip drew
`KeyboardView.DictationBarState`, the voice keyboard drew `VoiceKeyboardFace`, the app drew
`DictationRecorder.EngineActivity` and `ModelReadiness`, and each derived its own words and its own
allowed actions from `DictationClient`'s or the recorder's raw state. Three of them offered Stop
Listening under different conditions, and only one knew about a muted mic, because there was no
muted mic anywhere.

**The shape.** `Shared/Dictation/DictationStatus.swift` is the one value: the microphone
(`off`, `on`, `muted`) and the dictation being typed (`starting`, `live(model:)`, `stopping`,
`failed`, or none), plus whether this surface has Full Access. The two halves are orthogonal
because the app holds the mic across dictations (A.91). Every word a surface shows and every
action it offers (`canStopListening`, `canStopTyping`, `canMute`, `primaryAction`, `isRecording`,
`line`, `typingLine`, `microphoneSymbol`) is a property of it. `DictationClient.status` builds it on
the keyboard side and `DictationRecorder.dictationStatus` on the app's, and the four types above
are deleted.

- **Stop Listening is one tap from any state** (`DictationClient.stopListening`): the mic mark on
  the strip is a tap target whenever the mic is held, and the voice keyboard has the button
  whenever it is. It writes the `.disarm` request; a live dictation moves to `.stopping` and is
  followed to its `.finished`, so its words still land; one still starting has typed nothing and
  returns to rest at once, because the app's disarm ends its start. A tap anywhere else on a live strip is
  Stop (`stopTyping`), which leaves the mic held.
- **Mute** is new: `.mute`/`.unmute` requests, `DictationRecorder.setMuted`, and a `muted` field
  in the armed heartbeat, which `pollMicrophone` reads in every phase. While muted the mic is
  held, the dictation stays live, and nothing heard is typed (`routeCapture` routes the tap to
  nothing). This is a reading of the requested "mute unmute" control, and it is
  still awaiting confirmation.
- **The polls are owned by the client.** `present()` and `dismiss()` start and stop both timers,
  the live poll and the once-a-second mic poll, so neither keyboard controller has a timer or a
  phase switch of its own.

**Each keyboard set up on its own.** Setup drew one install row and one Full Access row, read from
`.first` of the embedded extensions and from one `fullAccess.lastReported` key that both keyboards
wrote, so the app showed whichever keyboard presented last (A.99's second observation). Now
`KeyboardSetup.current` lists every embedded extension on the keyboard extension point
(`com.apple.keyboard-service`, so a widget extension never appears), and each has its own install
state and its own report, under `fullAccess.lastReported.<bundle identifier>`. The dictation
blocker is Full Access off on every keyboard, since either one can start a dictation. The old key
is left in existing containers, unread. Whether iOS lets the two keyboards' Full Access differ is
still not measured; keying the reports apart means the app never has to assume it. The Full Access
route now ends with the keyboard's own name. A.99 records that Settings lists the voice keyboard as
"BoreKey Voice — BoreKey", so the route's "then BoreKey Voice." names the row by its first words.

**Measured 2026-11-19, `c92ee09`.** `git diff --shortstat 85b3c45 c92ee09`: code (excluding
`KeyBoredTests`) 595 insertions and 828 deletions, net −233; tests 324 and 217, net +107; all
together −126. The fast suite: "Test run with 425 tests in 1 suite passed", iPhone 17 Pro Max
simulator, iOS 26.5, through `tools/xctest-resume.sh`. Not yet measured: mute and Stop Listening
on a device, with a real capture.

### A.101 — the Live Activity: the microphone shown and stoppable while the app holds it

**What was asked.** While the microphone is on, a Live Activity, with a stop reachable by holding
the Dynamic Island. The controls were to be mute and unmute, and stop listening. Whether a swipe
stops listening was to be built either way, so the change is trivial. The rest was left to the
implementer.

**The shape.** The activity's content state is `DictationStatus` itself (A.100), now `Codable` and
`Hashable`, so the activity cannot name a state the keyboards and the app do not.

- `LiveActivityShared/` is compiled into the app and the widget extension and nowhere else: the
  attributes, `DictationActivityReading` (what each presentation shows, decided off the views), and
  the two intents, `SetDictationMutedIntent` and `StopListeningIntent`. Both are `LiveActivityIntent`,
  which iOS runs in the app's process; there they call `DictationActivityActions`, which the app sets
  at launch to the recorder's own `setMuted` and `stopListening`. So the activity's buttons and the
  app's and keyboards' buttons reach the same two functions.
- `LiveActivity/` is the widget extension, `com.tg-techie.app.keybored.liveactivity`, with no app
  group and no home screen widget. Compact: the mic in `microphoneSymbol`, red while words are being
  written, with a red waveform trailing only then. Minimal: the mic. Expanded and Lock Screen: the
  mic, `microphoneTitle`, `typingLine`, then Mute or Unmute and Stop Listening. Never transcript text
  (the HIG's "Avoid displaying sensitive information").
- `KeyBored/Dictation/DictationLiveActivity.swift` is the only code that talks to ActivityKit. It
  follows `dictationStatus` under observation tracking and applies one pure rule, `step`: the mic
  opening requests the activity, a change updates it, the mic closing ends it with `.immediate`,
  whichever surface closed it. The request happens where the mic is armed, which is always with the
  app active (`startPending`), where ActivityKit allows it; updates and the end come from the
  background, where an armed app keeps running.

**Decisions, each one line to change.**

- **Removing the activity stops listening** (`dismissalStopsListening`, on). It is on because a held mic with nothing showing it is the state this item exists to prevent. The
  system's eight-hour end is treated the same. Off, only the activity goes, and it is not requested
  again until the mic next opens (`declined`).
- **No idle timeout.** A five-minute timeout, from Wispr Flow's default, was proposed and not built.
  The answer to that question pointed at the controls, and keep listening is on by default, because
  a held mic is what lets the next start stay in the host. A timeout would close
  it silently and cost the next start a trip to the app. The activity is what makes the held mic
  visible and stoppable instead.
- **Two buttons, against the HIG's "prefer limiting it to a single element".** He named both.
- **Stale after 150 s, refreshed every 60 s.** An app ended without the chance to end its activity
  stops refreshing; the reading then says "Microphone status unknown" and "Open BoreKey to check.",
  and offers no button. A launch ends any activity it finds, since a fresh process holds no mic.

**Measured 2026-11-19, iPhone 17 Pro Max simulator, iOS 26.5**, with a temporary in-process test
driving the real widget (not committed). ActivityKit directly: compact drew the red mic and waveform;
expanded drew "Microphone on", "Typing what you say · Whisper Base", Mute, Stop Listening; Mute ran
the intent in the app's process and the activity redrew as "Microphone muted" with Unmute; the Lock
Screen drew the same, and Stop Listening there ran in the app's process and the activity was gone.
Then `DictationLiveActivity` itself, fed by a stub status: the mic opening started the activity;
Mute updated it; swiping it left on the Lock Screen logged "removed outside the app; stops listening:
true" and called `stopListening`. **iOS asks "Allow Live Activities from BoreKey?" under the
activity on the Lock Screen the first time**; that prompt was left unanswered and the activity worked.

**Not measured:** the real recorder arming on a simulator (this one has the mic denied and no speech
model), the stale presentation on screen (the reading is unit-tested), the leftover sweep at launch,
and anything on a device. One known edge: a start that re-arms for a different model tears the tap
down first, so the activity ends; if that start came from the background, the new request fails and
that session runs without an activity.

### A.102 — the small moments of dictating

**What was asked.** Make the dictation moments more delightful, with the design left open. The
reading: BoreKey used mostly by voice, in the moments a person waits on it. Three were flat or
fiddly, found by using both keyboards in Contacts on the simulator.

- **Nothing said when to start talking.** A start went from "Starting…" to "Typing what you say" in
  text alone, so a person who held return and looked at the field, or at the person they were
  talking to, had no cue that the keyboard was now listening.
- **The voice keyboard snapped between faces.** Start, Stop, Mute, and Stop Listening appeared and
  vanished from one frame to the next, so each state change read as a different keyboard.
- **The voice keyboard's delete took one character per tap.** Correcting a dictated sentence meant
  tapping delete once per letter; the typing keyboard's delete repeats on hold, as stock's does, so
  this was a missing stock behaviour and a defect by AGENTS.md's definition.

**The shape.** Each change is one mechanism both keyboards share, so neither keyboard can feel
different from the other in these moments.

- **The moment is a rule on the status.** `DictationStatus.beganRecording(since:)` is true exactly
  when words start being written: a start going live, or an unmute. A model being named, a mute, or a
  stop is not it. `DictationFeedback` remembers the last status and plays a medium impact when the
  rule holds; `DictationClient` owns one and feeds it from its single change hook (`statusChanged`),
  and `present()` resets it, so a keyboard appearing over a dictation already being written gives no
  tap. It follows the system's keyboard haptic switch (`KeyPressHaptics`), not a switch of ours: it is
  a keyboard's haptic, so turning those off turns this off too.
- **The mic shows the same motion on both keyboards.** `MicrophoneImageView` draws
  `microphoneSymbol` with the morphing replace (the slash drawn on and off), and breathes while
  `isRecording`, unless Reduce Motion is on. It is the strip's mic mark and the voice keyboard's mic.
  It keeps one size, the largest of the three mic symbols, so the words beside it never move.
- **The voice keyboard's face eases.** Its controls fade, the column settles around them, and the
  line cross-fades; Mute and Stop Listening fade as one row, because they always show together.
  Mute and Stop Listening carry their symbols, which are `DictationStatus.muteSymbol`,
  `unmuteSymbol`, and `stopListeningSymbol`, the same values the Live Activity's buttons now read.
- **One delete repeat.** `KeyRepeat` (wait 0.4 s, then every 0.1 s) is the typing keyboard's repeat
  moved out of `KeyboardView`; the voice keyboard's delete acts on touch-down and holds one. Its
  delete and return keys tap through `KeyPressFeedback`, as the typing keyboard's keys do.

**Not changed, on purpose.** The Live Activity already uses a replace transition on its glyph and
gains only the shared symbols. The app's screens were not touched. No sound was added.

**Measured 2026-11-19, iPhone 17 Pro Max simulator, iOS 26.5**, signed simulator build, in Contacts,
the space bar reading "BoreKey 0.0.90" before every reading (the version was bumped afterwards). The
fast suite: "Test run with 446 tests in 4 suites passed". A 1.5 s hold on either keyboard's delete
cleared a seven-character field. With the app's heartbeat faked in the container, a screen
recording at 20 frames a second showed the controls fading in and out as one row and the mic
morphing in place; the first two builds of this showed the two buttons squeezing into each other and
the mic sliding out of its row, and both were fixed before the third. With a live transcript also
faked, the voice keyboard's mic brightness cycled between 43.5 and 53.2 (luma, 60×70 px crop) about
every three seconds. "The cat" typed with BoreKey in light and dark.

**Not measured:** the haptic (no simulator produces one), anything on a device, and the strip's mic
mark breathing on screen (the same view, unit-tested, but not recorded on the strip).

### A.103 — swiping a word

**What was asked.** Swipe typing, as a feature in its own module with a switch. Read as "FUTO based",
it means the feature, not its code: no FUTO code or model was read or copied for it, and their swipe
model is a neural one, which section 2 rules out here. This is the constellation method with the taps joined
together.

**The score.** A word is a line through its letters' key centres. The path is evened out to points a
quarter of a letter pitch apart, and the walk down the trie keeps, for each point, the least it costs
to have reached this letter there. Distances are in letter pitches. The cost of a word is the sum of:

- how far the path strays from each leg of the word's line, over the leg's length (weight 1);
- how far the path goes backwards along a leg (1.0);
- how far the path misses each letter (0.5 per pitch, none further than 1.2);
- the word's band, 1 to 21, or 22 unlisted (0.08 per band). `Shared/Resources/README.md` has the
  table. A word a person chose, and the hand-held lists, count as band 9.

Doubled letters cost nothing extra, so `god` and `good` are one stroke and the band decides; so are
`put`, `pot`, and `pit`, and `or` and `our`. The others are in the strip. Nothing reads how fast the
finger moved. The walk drops a partial word only once it costs more than the third best whole one,
and costs only rise, so the readings are exact and not a beam's.

**What a swiped word does.** It is `TypingInput.swiped`, not a run: a boundary has nothing to
correct in it. The strip carries the word, then the next two readings, and a bubble is that
word and a space (A.105). It never reaches the kept words. `Stroke` lives from the landing to the lift.

**Stock, measured 2026-11-24**, iPhone 17 Pro Max simulator, iOS 26.5, Contacts search, stock
English (space bar reading "EN"), swipes posted by `tools/drag.swift`:

- A second swipe puts a space before its word. Ours does.
- Delete after a swipe takes the whole word and leaves the space. Ours does.
- A letter tapped after a swipe gets a space first: "there's" then `s` gave "there's s". Ours does.
- Tapping a reading in the strip replaces the word, types a space, and empties the strip. Ours does.
- The strip shows three other readings and not the word in the field. **Ours differs**: the left
  bubble is what is in the field here as everywhere (6.1), so it offers two others.
- Swiping the same path again after deleting its word gave "there's" where it had given "there".
  **Ours differs**: the same stroke is the same word.

Not measured on stock: punctuation after a swipe, a password field, the travel before a press becomes
a stroke, and the trail's look. Ours: no space before punctuation, no strokes in a password field,
0.75 pitch, and a 7pt translucent blue line.

**A press until it travels.** The first finger down on a letter becomes a stroke past 0.75 pitch, and
then its preview, highlight, and hold go. A finger landing while another is down is typing and never
a stroke. A stroke that reads as nothing is an ordinary press. With the switch off, none of this runs
and no table is loaded.

**On by default from 0.0.93** (off in 0.0.92). Stock's switch is on too:
`Preferences_base.plist` in the iOS 26.5 runtime's `KeyboardSettings.bundle` gives
`KeyboardContinuousPathEnabled` a `"default" => true`, read 2026-11-24. The storage key did not change.
Only the app's switch writes it, so nobody who left it alone has a value stored, and a stored off was
somebody turning it off. `SharedSettings.swipesType(stored:)` is the rule and the test asks it.

**Measured, all of it on synthetic strokes.** `swiftc -O` on the Mac, 800 words per row, Gaussian
noise on each letter's centre (in pitches) and the corners cut twice:

    words           noise   first   in the top three
    band <= 8       0.15    0.966   0.996
    band <= 8       0.25    0.879   0.966
    band <= 8       0.35    0.748   0.866
    every band      0.15    0.929   0.984
    every band      0.25    0.843   0.943

Reading took 0.4 to 0.7 ms on average and 6 ms at worst there, and the table took 14 ms to load. The
slowest read of 213 in an unoptimized simulator build was 147 ms. The backwards term is what
separates `there` from `the`: without it the swept rows at noise 0.25 were 0.03 to 0.12 lower.

In Contacts with BoreKey up (space bar "BoreKey 0.0.91" before the bump): `hello`, `there`,
`keyboard`, `thanks`, and `put` swiped in light or dark, with delete, a bubble, a tapped letter, and
tapped words after them.

**Not measured:** a real finger, any device, the memory the decoder adds, and rotation mid-stroke.

### A.104 — a model load that could hold dictation for good

**The report.** The screen showed Status "Starting", "Loading model"
with a spinner, "Microphone off", a Stop button, Parakeet.

**Reproduced** the same day, in the real recorder on the iPhone 17 Pro Max simulator (iOS 26.5) with a
fake engine whose load ignores cancellation:

- **The timeout waited for the load.** A 0.2 s limit on a 5 s load returned after 5.09 s. In a Mac program
  with the same function, a load that never returned was still being waited for 8 s into a 1 s limit.
  `withTimeout` raced its work in a task group, and a group waits for every child before it returns.
- **Stop and the next hold queued behind it** on the lifecycle chain. With a 6 s load, Stop returned at
  6.04 s having done nothing, and the second hold's start then ran.
- **Launch, foreground, and a hold ran three loads at once.** `ParakeetLoader` checks whether it has the
  model only before it starts loading.

**Read in the code, not run.** Parakeet's load calls `MLModel(contentsOf:)`, which is synchronous and cannot
be cancelled (`ModelHub.loadModelsOnce`). On a failure that is neither cancellation nor a network error,
`ModelHub.loadModels` deletes the model and downloads it again, inside the load.

**What is now true.**

- A wait ends at its limit or at its caller's cancellation, whatever the work does:
  `Task.value(within:)` in `Within.swift`, which `withTimeout` is made of. No task group.
- There is one load per model, in `DictationRecorder.loads`, and everything that wants the model waits on
  it. A load is never given up, because nothing can end it, so a later start joins it rather than starting
  a second. One that lands after its limit counts; one released while loading is let go of when it lands.
- Stop, and a newer start, cancel a start that has not got going. The keyboard is told its dictation
  finished, empty. The app reads the keyboard's stop from the moment a start begins, where it had waited
  for the microphone.
- A load never downloads. FluidAudio is offline except inside `ParakeetLoader.fetch`, which the Download
  button runs. Files that fail to load are offered for download again; `fetch` keeps files that do load.

**What a load stuck for good leaves**: "The model did not load in time.", at 60 s, for each hold until the
app is closed and opened again or another engine is chosen.

**Not bounded.** The microphone prompt, and an engine's `preferredFormat` and `makeSession` after the model
is loaded, are still waited for without a limit, and Stop waits with them.

**Not known.** Which of these the report met, and why a load stalled on that phone; no device was
used.
**Not changed:** Whisper's tokenizer. WhisperKit's `loadTokenizer` looks for it on disk and, read but not
run, its wrapper can fetch one, so Whisper's load has not been shown never to go online.

### A.105 — the space after a suggestion

**What was wrong.** A tap on a bubble never typed a space, in any build: `commitBubble` inserted the word
and stopped, and the tests asserted exactly that.

**Stock, measured 2026-11-25**, iPhone 17 Pro Max simulator, iOS 26.5, Contacts search, stock English, one
run per case. `the` typed and the middle suggestion, `They`, tapped:

- The field reads `They `, caret after the space, and the strip empties. The left suggestion brings the
  space too.
- A space then changes nothing; a letter after it gives `They s`. A second space gives `They. `.
- Every key on the two symbol planes but the digits: `- / : ; ) ] } . , ? ! '` take the space back, so
  `They,`. The rest leave it: `( $ & @ " [ { # % ^ * + = _ \ | ~ < > € £ ¥ •`. A digit leaves it (`1`
  only). A letter after `They,` follows directly: `They,s`.
- Delete takes only the space, and stock then offers `The` back. A space typed after that is ordinary.
- **In front of a space already in the field**, `The| they` becomes `They |they`: one space, the caret past
  it. That space is the person's. A comma goes after it (`They ,they`) and a space is a second one.
- After a swipe, a reading tapped in the strip is the word and a space, and the next swipe adds none.

**What is now true.** A bubble is a word and its space, typed or swiped, in one insertion.
`TypingInput.suggested` is that word until anything else happens: it is the one state in which the space is
the keyboard's, so it is the one place a struck space or a closing mark can be about it. Past a space
already there it is never entered. `TextDocument` grew `textAfterInput` to see that space.

**Ours differs:** the typed word is offered back in the strip, not under the word (A.109). In an address row no space goes
in, as for a swipe; stock was not measured there. **Not measured on stock:** return or a paste after a
suggestion, an accent off a long press, and a text replacement taken from the strip. Replacing a selection
(A.89) is unchanged and brings no space; stock's was not measured for one.

### A.106 — the Dictation screen's rows, and the credits screen

**What was asked.** The Dictation sheet's layout was inconsistent, and a credits detail page was wanted
for the libraries the app uses.

**What the screenshot showed.** "Model ready" at the leading edge; "Microphone off" indented 20pt under
it with the separator following the indent; a leading dot and a sentence in that group, a label and a
value in every other. The sheet named the microphone and the model twice each: their state, and the
permission and the chosen model under Setup, both called "Microphone" and "Model".

**What is now true.** The group is label and value rows, Model, Microphone, and Dictation while there is
one, outermost first, with the dot trailing the value. The order carries the nesting of A.91, where the
indent did. The values are `DictationRecorder.modelValue`, `DictationStatus.microphoneValue`, and
`typingValue`; `microphoneTitle`, which the voice keyboard and the Live Activity draw, is spelled from
`microphoneValue`. Setup's rows are "Microphone Access" and "Selected Model". A failed dictation's reason
is the Status row's, on the same screen. These choices were not specified, so they can be revised.

**The credits.** `CreditGroup.all` is the list, read by `CreditsScreen` from the About section in both
roots. Each credit carries its terms: the licence text for what the app distributes (files in
`KeyBored/Credits/`, verbatim, held to the vendored originals and to `Shared/Resources/README.md` by
`CreditsTests`), and a link for the two model families, which a person downloads. The models' licences are
what their Hugging Face pages stated on 2026-11-25. A licence's hard line breaks are removed for the
screen and nothing else is.

**Measured 2026-11-25**, iPhone 17 Pro Max simulator, iOS 26.5, signed build: the Dictation tab and the live
sheet with Full Access off, the credits list, and one credit with two texts. Not seen: the group with the
microphone on, or a dictation running, which need real capture.

### A.107 — the emoji panel

**What was asked.** An emoji keyboard, which the app lacked. The decision was a panel inside BoreKey. What the smiley did before is A.45: it advanced to the next input mode, which is
the emoji keyboard only when that happens to be next.

**One state.** `KeyboardController.face` is the keys, the panel over them, or a search. A touch, the
height, the swipe and the dictation hold read it. A search is a second `KeyboardController` over an
in-memory document with an empty lexicon and no storage, so its typing has no correction and no
suggestions, and nothing in it reaches the host or a file. The panel is `KeyboardView`'s to hit-test; a
dictation keeps the strip above it. A fresh presentation is always the keys.

**The cap.** `InputModeKey.forHost` is the globe when iOS asks for one and otherwise the smiley, whether
or not Apple's emoji keyboard is installed. A phone that needs the globe has no smiley.

**Stock, measured 2026-11-25**, iPhone 17 Pro Max simulator, iOS 26.5, 440pt, light, in Contacts: five
rows, pitch 41.9 by 40pt, the panel 52pt taller than the keys, tabs 35.4pt apart behind a 30pt disc. Rows
of ink (3x px) are 1911-1998, 2031-2118, 2151-2238, 2271-2358, 2391-2478; ours 1911-1997, 2031-2117,
2151-2237, 2271-2357, 2391-2477. Landscape shows two rows here and was not compared with stock.

**Memory is why the emoji are drawn here and not by labels.** The system font keeps a decoded glyph, 112
KB each, for as long as the font lives. A scroll of 45 drags through every emoji took the extension from
51 MB to 275 MB (`footprint`); with `EmojiArtist`, which opens the font's own file afresh every 64
pictures and lets the last one go, 51 MB to 61-66 MB, and 57 MB after leaving for the letters. All 3,944
pictures matched the system font's byte for byte, and none was blank. Simulator only: that the font file
opens from an extension on a phone was not checked, and when it does not a 64 ppem strike of the system
font is used instead.

**What is remembered, and only in the panel.** How many times each emoji was inserted on each of the last
60 days, and the skin tone last chosen for each, in one file in the extension's own container
(`FileEmojiUseStorage`, complete file protection). Nothing in a secure field. Today is today's count;
Frequently Used is the 60 days', filled out with a fixed list until there is enough. The sections are a
snapshot taken as the panel opens, so nothing moves under a finger. On unless switched off. The switch and Clear are in the app, and the keyboard obeys Clear the next
time its panel opens. The switch, the 60 days and the Clear button are a reading of a request for
recent use to be remembered for about two months.

**Search** matches the start of every word of a query against the short name, CLDR's keywords, the
Unicode character names and the subgroup. A flag is not found by the letters it is spelled with.
`tools/emoji-data.pl` writes the list; `Shared/Resources/README.md` has its sources.

**Not offered:** an emoji newer than 16.0 that the phone does not draw as one picture.

**The search keeps the panel's height.** Stock's search, measured 2026-11-29 on the same simulator in
Messages, dark: the backdrop stays as tall as the panel's; the field is full width, 40pt from 9pt below its top;
under it a row of results 53pt apart, the first centered 29pt in, about 37pt of ink, centered 76pt below the
backdrop's top; the q row starts 104pt below it. So the search's keys have `KeyboardMetrics.Strip.emojiSearch` over
them, the bar plus the panel's 52pt, and `EmojiPanelMetrics` puts the field where the panel's pill is and the results
between it and the keys. Ours, read off the same screen: field 37pt tall from the view's top, results centered 61.8pt
into the view (79pt below the backdrop's top), q row at the same 104pt. Landscape was not measured and keeps the
field and its results side by side in the bar.

**No edge effects.** On a phone, 0.0.106 drew the section titles blurred, and only the titles. They are the top 20pt
of the grid, where iOS 26's scroll edge effect softens what scrolls under a bar. The grid and the search's results
hide all four edge effects. The simulator never showed the blur, so this is the inferred cause, not a reproduced one.

**Before a letter is typed** the search's row is the panel's Frequently Used, from one function
(`EmojiBoard.frequentlyUsed`), so it is never empty: learned emoji first, then the fixed starter list. 0.0.107 offered
learned emoji only, and a phone that had learned none showed an empty row. With the history off nothing is learned and
the row is the starter list.

**The band iOS draws above the view went missing once, on a phone.** 0.0.107's search in Messages, dark,
2026-11-30, 1290px wide: the backdrop's top was at the view's top, so the field's corners crossed the backdrop's. The
view itself sat exactly where 0.0.106 put its panel the day before (pill and field both 1142-1145px above the screen's
bottom, the a row 717px above it in both builds), and on that day the backdrop began 51px (17pt) higher. So iOS dropped
its band; the view did not move. Not reproduced: on the iPhone 17 Pro Max simulator, iOS 26.5, in Messages, the band was
there with text in the field, with the field empty, with the Subject field shown and with either field focused. From
inside the extension the band cannot be seen: the extension's window is exactly the view's size (0, 0, 440, 306.67 for
the panel), and every view up the chain has zero safe-area insets. Nothing was changed for it.

### A.108 — the Dictation screen's actions

**What was asked.** The Dictation screen was missing actions.

**What was true.** Stop, Mute, and Stop Listening were each drawn only while they applied, so with the model
ready and the microphone off there was nothing to press. A failed dictation and a failed model load had no
button, and the buttons that clear a blocker were on the sheet and not the tab.

**What is now true, on both.** Mute and the microphone's own control (Start Listening, or Stop Listening
while it is on) are drawn in every state, dimmed when they have nothing to do. Try Again is drawn after a
failed dictation, Load Model whenever the model is on the device and not in memory, Stop while typing.
`DictationBlockerSection` is the one drawing of the blocker's action.

**Start Listening** opens the microphone with no dictation, which is the state a dictation already left
behind when the microphone is kept: `DictationRecorder.openMicrophone` is the part of a start that gets it,
and a start is that plus a session. It needs Keep Listening, because without it leaving the app releases the
microphone. A request left in the container is cleared first, so an old one does not start a dictation. A
hold made while it is still opening cancels it and gets the microphone itself.

**Measured 2026-11-25**, iPhone 17 Pro Max simulator, iOS 26.5, signed build, light: the tab blocked on Full
Access, with no model, with a model to download, and ready; Start Listening from ready, which loaded Whisper
Tiny and then failed with "The microphone is not available right now."; the sheet after a failed dictation.
**Not seen: the microphone opening**, which the simulator does not do, so not Stop Listening, Mute, or a hold
after Start Listening. Full Access was marked on in the simulator's app group by hand.

### A.109 — the typed word offered back, and the search key over a field with text

**Stock, measured 2026-11-26**, iPhone 17 Pro Max simulator, iOS 26.5, Contacts search, stock English, one
run. `Yhe` typed and `They` tapped gives `They `. A delete takes the space and the strip stays empty; the
host draws `Yhe ↺` in a small capsule under the word. Tapping it gives `Yhe`, with no space, and the strip
stays empty. The capsule is drawn by the host under the word's own position, which a keyboard extension
can neither draw in nor read.

**What is now true.** A bubble's word carries what it replaced (`Suggestion`). A delete while its space is
still the keyboard's takes the space and makes the input `offeringBack`, which puts the replaced text in the
left bubble alone, the slot whose job is what you typed. Tapping it erases the word and types the replaced
text, with no space, and the strip empties. Anything else ends the offer, as it ends a suggestion: a second
delete is an ordinary one. Nothing is offered when the word taken was the typed word itself. With text on the
clipboard the paste offer stands in the strip instead, as it does for any bar with no prediction (`BarRule`).

**The search key.** Stock's key was blue with nothing typed when BoreKey was switched to over a field holding
text (0.0.94, Contacts). `returnKeyIsDimmed` now also needs the field empty on both sides of the
caret, so the A.13 latch is unchanged. Measured 2026-11-26 on the same simulator with BoreKey switched to over
`Yhe`: blue. Not measured: a field the host fills after the keyboard is up.

**Seen in a host on BoreKey**, the same day: `The` typed, `He` tapped, a delete gives `He` with `"The"` in the
left bubble, and tapping it gives `The` and an empty strip.

### A.110 — transcribing an audio file

**Asked**: a feature to upload audio files and get them transcribed. Formats, where the text goes and
length were not specified; the
answers below are chosen and can be overturned.

**A file is one more session on the dictation engine.** `FileTranscriber` reads the file with
`AudioFileReader` into the selected engine's `preferredFormat`, mixed down to one channel (`downmix`; without it
a stereo file's right channel is dropped), and appends it to a session opened with `DictationInput.file`. So
every engine transcribes files, with no engine code of its own. `DictationRecorder.withSelectedModel` is where a
file meets a dictation: the same model and the same load, joined rather than repeated, and a held count that
keeps the model through a trip to the background.

**A file is decoded once.** Its audio arrives all at once, so the block engines' session (`ChunkedDictationSession`)
takes no preview interval for a file and decodes only at `finish`; for the microphone it still previews every
two seconds. Apple Speech asks for final results only for a file, which arrive as it works and are shown.

**Ways in.** *Transcribe Audio File* on the Dictation screen opens the Files picker for `public.audio`. The app
also declares `public.audio` as a document type (Alternate rank, opened in place), so a recording can be shared
to BoreKey from another app's share sheet; Voice Memos keeps its recordings out of Files, which is why. The
Audio Files section, Engine and Models are drawn whether or not dictating by holding return is on; a file
needs a model and nothing of the hold.

**What is kept.** Nothing on disk. The last transcript is held in memory, in `FileTranscriber.phase`: Done or
a swipe closes its sheet and *Show Last Transcript* in Audio Files opens it again, until the next file
replaces it or the process ends. A failure is let go on Done. The file is read where it is. (Before 0.0.101
Done threw the text away, which lost a 31-minute transcript to one tap.)

**While it works** (0.0.101). The sheet shows the recording's Length and Model as two rows, and a progress
bar with the percentage and, once the run has moved 2% over at least 5 s, an estimate of the time left
(`FileTranscriber.remaining`, the rate since the first reading; the file read and the model load come
before that reading, so they do not skew it). The progress comes from `DictationSession.progress`, seconds
of the recording decoded so far (`DecodeProgress.reached`), which only the final decode reports: Parakeet from FluidAudio's
`transcriptionProgressStream` (emitted only for runs over one ~15 s window), Whisper from KVO on
`WhisperKit.progress`. Apple Speech reports none and keeps the spinner with its words as they come. Once the
engine has been through all the audio the bar gives way to "Finishing…". **Parakeet's windows give no
estimate** (`DictationSession.decodedCountsTheWholeRun` is false for it): after them FluidAudio re-decodes
the seams between windows (`ChunkProcessor.repairSeamGaps`), a third of the run below, and how many seams
it will probe is not known until the windows are merged. **The seams are a stage of their own**
(after 0.0.104): the vendored copy reports probes done of probes found
(`TranscriptionProgress.seamRepair`, `DecodeProgress.finishing`), and "Finishing…" gets a bar and an
estimate from that stage's own rate. An engine that does not count its tail keeps the spinner. Copy and
Share sit in the bottom bar, reachable without scrolling past the text.

**Leaving the app** (0.0.101). `ContinuedWork` submits a `BGContinuedProcessingTask` on iOS 26, one
identifier per run under `<bundle id>.transcribe.*` in `BGTaskSchedulerPermittedIdentifiers`, with the
`.fail` strategy so it starts now or not at all; it reports the same fraction to the task's `Progress` and
the time left as the Live Activity's subtitle. Stopping it there leaves the sheet saying "Transcription was
stopped before it finished." When iOS refuses the task, or before iOS 26, it holds `beginBackgroundTask`
and hands the time back when it runs out, so the app is suspended with the work paused rather than ended
with it. Before 0.0.101 that background task had no expiration handler: on the simulator runningboardd ended
BoreKey 30 s after it left ("Timed-out waiting for process … to invalidate assertion"), and the whole
transcription was lost. No background GPU is asked for: that is an entitlement on the account.

**Measured 2026-11-26**, iOS 26.5 simulator:
- `aRecordingOnDiskIsTranscribed`, in both pipeline suites: synthesized speech written as stereo AAC m4a at
  16 kHz, speech on the right channel only, through `FileTranscriber`. Whisper Base and Parakeet each returned
  "The quick brown fox jumps over the lazy dog." exactly. 545 tests passed with both gates.
- `AVAudioFile.read` asked at the end of the file throws an empty error rather than returning no frames, so the
  reader checks `framePosition` first. Every reader test failed on it before the check.
- In the app on iPhone 17 Pro Max, light and dark: `say` wrote a 5.6 s mono AAC m4a; opened into BoreKey as
  a file URL, Whisper Tiny returned "Pick up the dry cleaning on Friday, and call the dentist about moving the
  appointment to next week."; Copy put that exact text on the pasteboard. With Apple Speech selected (no
  speech assets on a simulator) the sheet said "No speech model is available on this device."

**Not seen**: Apple Speech on a file, the Files picker returning a file (the one placed for it was copied
in behind the Files provider, which could not open it), BoreKey in another app's share sheet, and any
recording longer than a minute. All four need a phone.

**Measured 2026-11-26, 0.0.100 against 0.0.101**, iPhone 17 Pro simulator (iOS
26.5), dark appearance, on a 31 min 40 s mono AAC recording (a person's own, so its words are not recorded
here):
- 0.0.100, Parakeet, foreground: 5 min 19 s, a spinner throughout, peak memory 1.3 GB at the start.
- 0.0.100, Whisper Base, foreground: 3 min 26 s, peak 365 MB.
- 0.0.100, Whisper Base, home at 30 s: runningboardd ended BoreKey ("Timed-out waiting for
  process … to invalidate assertion", then "Terminating"); the run was lost.
- 0.0.101, Whisper Base, home at 55 s: `BGTaskScheduler.submit` refused the continued task with
  `BGTaskSchedulerErrorDomain` 1, which the SDK header (BGTaskScheduler.h) gives as what the Simulator
  returns, so the fallback ran. Then the background time ran out and BoreKey handed it back, and
  runningboardd logged "Ignoring suspend because this process is simulated and has background audio
  capabilities". It kept running at background priority and finished, 8 min 43 s in all, without
  being reopened. The bar read 21% and "About 3 min left" at 45 s, which matched the foreground run.
- 0.0.101, Parakeet, foreground: 0%, 90%, the windows done, then
  "Finishing…", 3 min 5 s in all; three runs gave 3:03, 3:01 and 3:05. `sample` during the
  tail put it in `ChunkProcessor.repairSeamGaps` → `transcribeChunk` (ChunkProcessor.swift:701).
- 0.0.101: Copy put all 13,118 characters on the pasteboard and its button turned to a checkmark; Done closed
  the sheet, *Show Last Transcript* appeared under Audio Files with the file's name, and opened it again.

**Not seen on 0.0.101**: the continued processing task and its Live Activity (the Simulator refuses it),
whether a phone suspends and then resumes a run when the background time runs out (this simulator never
suspends BoreKey, because of its background audio mode), whether Core ML on a phone runs in the background
without the GPU entitlement, and the haptic on Copy. All four need a phone.

**0.0.103.** What a file's transcript looks like, what a failure says, and what shows when the
app leaves.

- **Paragraphs** (`Paragraphs`). A file's text breaks where the speaker paused, `pause` (1.5 s)
  or more, after a sentence ended, once the paragraph holds `shortParagraph` (20) words; past
  `longParagraph` (120) words it breaks at the next sentence end whatever the pause. Whisper's segments
  carry their own times; Parakeet's one decode is cut into sentences from its token timings
  (`ParakeetEngine.sentences(from:)`). Segments that are not speech are dropped, and the pause is measured
  across them. A dictation from the microphone is never broken: a blank line nobody asked for in a text
  field is a defect.
- **A failed decode says so.** A file whose final decode throws used to read "No speech was
  found". It now fails as `DictationEngineError.decodeFailed`, and the sheet says "The model stopped with an
  error before it finished. Try again, or choose another model on the Dictation screen." with Try Again,
  which runs the same file on whichever model is selected. A dictation keeps what its previews confirmed.
- **The app's own Live Activity** (`ContinuedWorkActivity`). When iOS will not run the continued processing
  task (the Simulator always refuses it, and before iOS 26 there is none), the app draws the same title, line
  and progress in a Live Activity of its own while it works on background time. It refreshes it every 15 s,
  and the content goes stale after 45 s, so a suspended app's activity reads as paused rather than counting
  down. Exactly one of the two activities shows. Stop on either ends the run as `onExpire` does.
- **FluidAudio stays at 0.15.7.** 0.18.4 was vendored to run the seam repair on the workers and
  measured slower overall (below), so it is not in this build; the vendoring is on the local branch
  `fluidaudio-0.18.4`.

**Measured 2026-11-27**, simulator iPhone 17 Pro Max (iOS 26.5), Debug builds, on the 31 min 40 s recording
above. Time runs from `simctl openurl` to BoreKey's CPU going idle, sampled every 5 s:
- Parakeet, FluidAudio 0.15.7: 5:31 (0.0.102) and 3:16 (0.0.102), and 3:20 with this build's changes.
- Parakeet, FluidAudio 0.18.4: 8:10 (0.0.102's app code) and 8:04 (this build's). One more run took about 23
  minutes, the first launch after that build was installed; why was not found.
- `sample` during a 0.18.4 run put the time in Core ML predictions under `ChunkProcessor.process`, on the
  window workers. Its window layout and worker count read the same as 0.15.7's.
- Whisper Base: 2:28 and 2:23.
- Paragraphs, counted in words per paragraph and never read for content: Parakeet, before `shortParagraph`,
  3,046 words in 41 paragraphs, median about 50, 13 ended by the 120-word rule. Whisper Base, before it:
  2,801 words in 79, about twenty of them five words or fewer; after it: 2,815 words in 48, the shortest 15.
  Parakeet was not run again after `shortParagraph`.

**Seen on the simulator, 2026-11-27**, same device, this build, light and dark:
- The Files picker: a short synthesized recording, downloaded in Safari from a local web server into Files >
  Downloads, picked through *Transcribe Audio File*, transcribed on Whisper Base.
- The share sheet: from Files, Share on the same recording lists BoreKey, and tapping it opens the
  transcript sheet.
- The app's own Live Activity: home during a 3 min 34 s synthesized recording, the compact Dynamic Island
  showed a waveform and a percentage that rose (about 30% to 52% within 30 s), and was gone once the run
  finished. The Lock Screen and the expanded activity were not captured.
- The typing keyboard in Messages, in both appearances: letters drawn, text inserted, space bar "BoreKey
  0.0.102".

**Not seen**: anything of the voice keyboard dictating. Full Access is off for BoreKey Voice on this
simulator, so it shows "Turn on Full Access to dictate."; turning it on means accepting iOS's Full Access
alert, which was left unanswered. So the simulator microphone, Pause and Turn Off on the voice
keyboard, and the dictation Live Activity were not exercised.

**0.0.104: the seam repair runs on the workers.** The vendored 0.15.7 `repairSeamGaps` finds a
pass's probes first, decodes them across the worker pool, and splices them in gap order, which is the serial
loop's result (`Vendor/FluidAudio/VENDORING.md`). Measured 2026-11-27, same simulator and recording,
unpatched and patched Debug builds alternated: 5:48 (unpatched) then 3:37 (patched), then 5:32 then 2:23,
with the machine's load varying between runs. The four transcripts were the same 3,003 words, compared
by a hash of the word sequence.

**After 0.0.104: the seams are counted.** Measured 2026-11-27, same simulator and recording,
Debug builds, times from the app's own "reached" log lines. On 0.0.104, three runs: windows
(0% to 100%) 99, 113 and 94 s, then the tail to the transcript 44, 54 and 43 s. The third run's
FluidAudio console showed a worker pool of 4 and 7 seams recovered, all logged at the end, so one pass. With the
seams counted: windows 0% and 100%; the first seam reading 5 s later, "0 of 32"
(32 is FluidAudio's cap); then 4, 7, 10, 13, 16, 20, 23, 26, 29 and 32 of 32 at intervals of 2–11 s,
the last, 44 s after the first, and the transcript 0.2 s later. The screen showed the
Finishing bar filling, with "Less than a minute left" beside it; on this simulator the tail is under a
minute, so that is the only estimate it shows. **Not seen:** a phone, where the tail's length is not
known; dark appearance on this row; a second repair pass, which this recording never ran.

### A.111 — a long recording loses whole windows of speech under Whisper

**The question.** The 0.0.101 Whisper Base transcript of the 31 min
40 s recording in A.110 had 2,418 words for 1,900 s, about 76 a minute. Was that pauses, or speech lost
between windows?

**Lost.** WhisperKit decodes a long file thirty seconds at a time. `DecodingOptions` defaults
`firstTokenLogProbThreshold` to -1.5: when a window's first sampled token is less likely than that, the
decode stops with no tokens (TextDecoder.swift, `isFirstTokenLogProbTooLow`) and is retried at the next
temperature. When all six temperatures, 0 to 1.0, stop the same way, `decodeWithFallback`
(TranscribeTask.swift) keeps the last empty result, and the seek moves on a full window. The window comes
back as no text, which nothing downstream can tell from silence. The threshold is WhisperKit's own; OpenAI's
Whisper retries on compression ratio and average log probability only.

**Measured 2026-11-26**, iPhone 17 Pro simulator (iOS 26.5), WhisperKit 1.1.0,
Whisper Base, the same recording read through `AudioFileReader` at 16 kHz mono and decoded once from 0 with
the app's options, as a file is. The segments and their times went to a scratch file and were compared
against Parakeet's text from the app's own session. The content stayed in scratch.
- Default options: 398 segments, 2,461 words, decode 211 s. Nine segments were exactly 30.0 s, with no
  text, at temperature 1.0, average log probability 0 and compression ratio 0, i.e. no tokens at all:
  starting at 112, 406, 490, 962, 992, 1204, 1317, 1661 and 1835 s. That is 270 s, 14% of the recording.
  Per-second RMS put 19–30 of each window's 30 s at or above half the median level at segment starts.
  Parakeet had 34–88 words in each place where Whisper had 0–4. 153 segments needed a fallback temperature.
- `firstTokenLogProbThreshold = nil`, everything else the same: 453 segments, 2,897 words (+18%), decode
  128 s. No empty window remained. Eight segments needed a fallback. Parakeet's 3,102 words still had two
  runs of 27 and 32 words with no Whisper counterpart, at about 174 s and 319 s, where Whisper Base wrote
  fewer words over long segments rather than nothing. Identical consecutive segments: six of one or two
  words with the default, three with the threshold off.
- Through the app's own path with the fix (`WhisperKitEngine.makeSession(input: .file)`, `AudioFileReader`,
  `finish()`): 2,840 words in 138 s. The saved 0.0.101 transcript has 2,441 words. Against Parakeet's text,
  runs of 12 or more Parakeet words with no Whisper counterpart went from 12 (494 words) to 3 (74 words).
- Two runs with the default options also disagreed with each other (word-sequence similarity 0.70 between
  this run and the app's saved transcript), because a fallback samples at a temperature above 0.
- Silence, with and without the threshold, on synthesized input: 30 s of zeros and 3 s of zeros gave
  `[BLANK_AUDIO]`, 30 s of ±0.01 noise gave `[BLANK_AUDIO]`, a 120 Hz hum with noise gave `[Music]`, and the
  pipeline sentence followed by 20 s of zeros gave the sentence alone. They were identical both ways.
  WhisperKit 1.1.0 does not compute a no-speech probability (TextDecoder.swift: `noSpeechProb: Float = 0 //
  TODO`), so the threshold was the only thing besides the model that could have kept silence empty, and
  on these inputs the model did it alone. `WhisperTranscript` drops both annotations.

**Decided**: the threshold is off for every Whisper decode, a dictation's included, in
`WhisperKitEngine.decodingOptions`, which `WhisperDecodingOptionsTests` reads. The live path shares the
options because it shares the failure: a two-second re-decode whose first token is unlikely comes back
empty too.

**Not measured**: real-world silence and noise under the threshold off (the inputs above are synthetic),
a dictation from the microphone, any model but Base, and a phone.

### A.112 — one vocabulary for dictation: the microphone, and a dictation

**What was asked.** The words mixed up mute and listen, and stopping listening was unclear about what
that action does. One abstraction was wanted across the app.

**What was true.** `DictationStatus` (A.100) already had the two halves, but named them with words that
overlapped. The microphone was "listening", and was ended by Stop Listening, a word for hearing, so it read
as the same kind of thing as Mute. Mute was a state of the microphone. A dictation was "Transcribing", the
word the app also uses for audio files, and was ended by "Stop", "Stop Transcribing", or a hold. Mute could
also be pressed with no dictation, and did nothing: every dictation start cleared it
(`DictationRecorder.start`, `isMuted = false`), and between dictations the tap's buffers are thrown away.

**What is now true.** Two things, each with its own noun and verbs, and no word shared between them:

- **The microphone** is On or Off. Its controls are Turn On Microphone and Turn Off Microphone. Turning it off
  ends a dictation in progress, and that dictation's words are kept (A.100's one-tap rule, unchanged). Where
  "Microphone on" is drawn beside the button, on the voice keyboard and the Live Activity, the button reads
  Turn Off; its accessibility label is the full name. The setting is Keep Microphone On Between Dictations,
  still stored under `dictation.keepListening`, so a choice already made carries over.
- **A dictation** is Starting, Dictating, Paused, Finishing, or Failed. Its controls are Start Dictation,
  Pause and Resume, and Stop Dictation.

"Listening" and "Mute" are gone from every surface, and "Transcribe" is left to audio files.

**Pause belongs to the dictation.** `Microphone` lost `.muted`, and `Dictation` gained `.paused(model:)`.
So a pause with no dictation, the state that did nothing, can no longer be written. `canPause` and
`canResume` come from the dictation, and `pauseControl` is the one place that chooses Pause or Resume. The
request actions are `.pause` and `.resume`, and the armed heartbeat's field is `paused`. The recorder clears
the pause when a dictation ends, as well as when one starts. Its own internal phases (`.listening` in
`DictationState` and in the client's phase) keep their names: no surface shows them.

**Measured:** nothing yet. The code was written on 2026-11-27 and was not built or run then. Still to check on the simulator: the fast suite, including
`FooterLengthTests` on the new footers, and the voice keyboard and Live Activity button widths in both
appearances. Still to check on a phone: Pause and Turn Off Microphone during a real capture.


**The typing keyboard's strip, rebuilt on this model, 2026-11-27 (after 0.0.104).** Before the change,
the strip's states and transitions were broken, and it did not represent the underlying dictation
model well.

*Measured before the change* on the iPhone 17 Pro Max simulator, iOS 26.5, with a build of 86f4357 and the
simulator microphone (`SimulatorMicrophone`) playing a synthesized recording. While dictating, the return
key's badge was `mic.slash`, the glyph this appendix gives to turning the microphone off. The strip was one
red sentence, "Typing what you say · Parakeet · tap to stop", and all of it stopped the dictation, except
its trailing 44 pt, where the mic mark sat inside the same red line and turned the microphone off. Stop drew
"Finishing…" for about 4 s and then the words with the mic mark, which was right. *Read in the code:* the
strip had no Pause or Resume, so a pause made elsewhere drew "Paused · tap to stop" with no way back from
this keyboard. A failure's reason carried "Tap to dismiss." in its own words.

*What is now true.* The strip draws the dictation as the voice keyboard does, in a line: `dictationSummary`
("Starting…", "Dictating · Parakeet", "Paused · Parakeet", "Finishing…", or a failure's reason). Then come
its controls as labelled words, `pauseControl` (Pause or Resume) and `primaryAction` (Stop, or Dismiss on a
failure). The mic mark stays the microphone's, at the trailing edge, whether or not a dictation is up.
"Stop" is `Action.shortTitle`, because the summary beside it already names the dictation, the same rule as
Turn Off beside "Microphone on". Its accessibility label is "Stop Dictation". The summary is words, not a
control: the whole strip is no longer one stop. Where each control is drawn and where a tap on it lands are
one function, `KeyboardView.dictationStripLayout`. The return key's badge is `DictationStatus.holdSymbol`:
`mic` while a hold would start a dictation, `stop.fill` while it would stop one. Failure reasons no longer
say "Tap to dismiss.", because every surface now draws Dismiss.

*Measured after,* same simulator and build plus this change, in light and dark. Dictating drew "Dictating ·
Parakeet" in red with Pause, Stop, and the mic mark, and the return badge was a stop square. Pause drew
"Paused · Parakeet" in grey with Resume and Stop. Resume went back to the red line. Stop drew "Finishing…"
and then the words. **Not seen:** whether words stop arriving while paused (the field could not be read
reliably from a screenshot), a failure on the strip (the unit test covers its words and Dismiss), and
anything on a phone.

**The live Dictation screen's Status row, same day.** The voice keyboard dictates whether or not Dictate by
Holding Return is on. `DictationRecorder.state` returned an `off` case whenever that switch was off, so the
live screen drew a running dictation as an empty Status row with the switch's footer ("Turn this on to hold
the return key and dictate.") and no switch. Measured on the same simulator with the switch off. `off` is
gone: the switch is the typing keyboard's way in, not a state of dictation, and the Dictation screen already
hides its sections behind it. The guidance under Status now names neither keyboard's gesture alone. Ready
reads "Hold the return key, or tap Start Dictation on the voice keyboard."; Dictating reads "Speak now. Go
back to where you were typing to see the words."; Failed reads "Start a dictation from the keyboard to try
again." Measured after, with the switch off: a voice-keyboard dictation read Status: Dictating.

### A.113 — where a model load stopped, in Copy Diagnostics

**The report.** On 2026-11-28 a tester reported dictation still regularly stuck, with the screen showing Status
"Starting", Model "Loading" with a spinner, Microphone "Off", Engine and Selected Model Parakeet. Which
build it was is not on the screen.

**What could not be found from here.** A.104 bounded every wait on a load and left the load itself
running, since `MLModel(contentsOf:)` cannot be ended. Why a load stalls on a phone is still not known,
and the simulator cannot show it: on the iPhone 17 Pro Max simulator (iOS 26.5) Parakeet loaded in about
4 s with CoreML's compiled cache present and in about 4 s with it moved away (2026-11-28 21:57 and 21:58,
read from the `MMapped` lines in the app's log), so the simulator pays nothing like the Neural Engine
compile a phone does. No phone was available to measure on. The Copy Diagnostics text from an affected phone
has not arrived, and as it stood it would not have answered the question: it said nothing about loads.

**What is now true.** Copy Diagnostics carries a "model loads" section, `DictationRecorder.loadTrail`:

- each load, with the app's state when it began, and how it ended (loaded, let go, or failed and why),
  or "not returned";
- each part of the load as it began, one after another, so the part that never returned is the one it
  is stuck in. Parakeet names its four model files, from FluidAudio's `.compiling(modelName:)` progress,
  and then "decoder setup". Whisper names none: its load is one `WhisperKit` call;
- the app going to the background or coming back while a load runs;
- each wait that gave up at its limit.

Measured on the real Parakeet model, simulator as above, 2026-11-28 22:12: Preprocessor under 1 s,
Encoder 5 s, Decoder 1 s, Joint and decoder setup under 1 s (`ParakeetPipelineTests`, which asserts the
four files and their order). The Live Activity's trail is the same type, `CallTrail`.

**Not changed.** Nothing about how a load runs or how long anything waits.

**Every install compiles every model again, and where the model is kept does not change that.**
Measured 2026-11-30, simulator as above. `simctl install` of an identical app gives it a new data
container path each time, and the next load adds a new compiled entry per model file to
`Library/Caches/com.tg-techie.app.keybored/com.apple.e5rt.e5bundlecache`: four for Parakeet (the
encoder's is 1.1 GB) and three for Whisper. Within one install, loading the same model a second time
reused its entries (0.10 s against 3.9 s); loading a copy of it from another folder made new ones.
That pointed at the model's path, which lives in the data container and so moves on every install.
So the models were moved to the app group's container, whose path stayed the same across every
reinstall, and the pipeline suites were run four times from there. Every install still added
Parakeet's four entries, including the two runs whose test host never connected, because the app loads
Parakeet at launch. The entries' `intel.e5` files carry the absolute path of the cache directory, which
is itself in the moving data container. Core ML documents no way to choose that directory. So no
change to where the models are kept prevents the recompile, and the change was not kept. Whether a phone
moves the data container on a TestFlight update, and how long its Neural Engine compile takes, were not
measured. Nothing on the simulator says that this compile is what holds a phone on "Loading".

### A.114 — Smart Punctuation: the system switch, the quote table, dashes and the ellipsis

**The report.** 2026-12-17: the quote keys and smart punctuation do not match the system's state, and are
not right when smart punctuation is on. No build, device or app was named.

**What was wrong, from reading the code before measuring.** The keyboard never read Settings' Smart
Punctuation switch, so with it off the quote keys still went in curly. It implemented the quotes alone: `--`
and `...` were never replaced (A.10 listed them as "not chased"). And its rule for opening a quote
(after nothing, whitespace or an opening bracket) was a subset of stock's.

**The switch.** Flipping Settings, General, Keyboard, Smart Punctuation off on the iPhone 17 Pro Max
simulator (iOS 26.5, 2026-12-17) wrote `SmartQuotesEnabled = 0` and `SmartDashesEnabled = 0` into
`com.apple.keyboard.preferences`, read with `xcrun simctl spawn <device> defaults read`; back on wrote 1 and
1. Before the first flip the domain did not exist. Stock follows `SmartQuotesEnabled` alone, after the host
was relaunched: with it 0 and `SmartDashesEnabled` 1, quotes, `--` and `...` all went in as typed; with it
1 and `SmartDashesEnabled` 0, all three were still converted. With the key deleted, stock converts. So
`SystemKeyboardPreferences.smartPunctuationEnabled` reads `SmartQuotesEnabled`, absent means on, and one
switch covers quotes, dashes and the ellipsis. Not measured: a field whose `smartQuotesType` or
`smartDashesType` is `.yes` while the switch is off. The keyboard treats the system switch as the
authority, and the field can only refuse.

**How stock was read.** Typing in Messages with Smart Punctuation on, through the Mac's keyboard into the
simulator (the same text system, which was checked against the soft keyboard on `1--2` before relying on
it), then Select All and Copy, and the pasteboard read with `xcrun simctl pbpaste` and decoded to
codepoints. Typing faster than about 0.1 s a character let later characters through unconverted, and some
runs returned the previous run's text; every row below was read with a token unique to the run in it, and
a row that did not carry its token was discarded and typed again.

**The quote table.** Each row typed `x`, the character, a quote key, a letter. Both keys opened after
whitespace and after `( [ { < = @ - / – —`. Both closed after `) ] } > + * & # $ % ^ _ \ | ~ `` ` `` , . ! ? : ;`,
after `’ ” … « » •`, after a letter and after a digit. The nesting pair is the one rule with a shape:
a quote closes after its own opening quote and opens after the other kind's (`“"` is `“”`, `“'` is `“‘`,
`‘'` is `‘’`, `‘"` is `‘“`). `<`, `=` and `@` open while `>`, `+` and `#` close and nothing says why, so
`SmartPunctuation.openers` is a list. `'tis` and `'90s` open (`‘tis`), and `'n'` is `‘n’`; stock has no
exception for them.

**Dashes and the ellipsis.** Converted at the character that completes them: `a--` is `a—` (U+2014)
immediately, `1--` is `1–` (U+2013), `1 --` is `1 —`, and a third hyphen after the dash stays a hyphen
(`a---` is `a—-`). `a...` is `a…` immediately and a fourth period stays a period (`a....` is `a….`);
`. ..`, `.. .` and `1.5` are untouched. Not measured: a `--` at the very start of a field (the run
that tried it returned stale text), what a delete does to a converted dash in stock, and whether the
ellipsis follows `smartDashesType` or `smartQuotesType` in a field that refuses one.

**What was built.** `SmartPunctuation.strike(_:after:quotes:dashes:)` is the one place that turns the four
keys into text, and says how many characters in front of the cursor it replaces. `KeyboardController`
reads Settings' switch at each strike (`smartPunctuation`), combines it with the field's two refusals
(`DocumentTraits.smartQuotes` and the new `smartDashes`), takes the replaced characters out of the field
and the run together, and records what went in. `DictationTranscript.separator` reads the same table.
`SmartPunctuationTests` holds the rows above and `KeyboardControllerTests` the behaviour.

**Verified on BoreKey in a host.** BoreKey 0.0.109 (Debug, built from the working tree), in Messages on the
iPhone 17 Pro Max simulator, light appearance, space bar mark read first, typed by tapping its keys. Smart
Punctuation on: `a--` gave `A—`; `1--2` gave `1–2` (U+2013); `...` gave `…`; `"5"` gave `“5”`; `'5'`
gave `‘5’`, each read off the pasteboard as codepoints. With `SmartQuotesEnabled` and `SmartDashesEnabled`
written 0, without presenting the keyboard again: `"--...'` came back as ASCII, all seven characters.
**Not measured:** dark appearance, a physical device, the keyboard in any host but Messages, and a field
that sets `smartQuotesType` or `smartDashesType`. `RELEASING.md` requires both appearances on a device
before an upload.

### A.115 — Email Diagnostics, and why the addresses are not in the source

The Dictation screen's Diagnostics section has an Email Diagnostics button beside Copy Diagnostics. It opens
`mailto:<to>?cc=<cc>&subject=<name> diagnostics&body=<report>` through `openURL`, so the message is composed in
whichever mail app the phone has set as default, and nothing is sent by this app. `DiagnosticsMail` builds the
link: every query value is percent-encoded down to the unreserved characters, because a report contains `&`
and `+`, and the address keeps its literal `+` in the path as RFC 6068 has it.

**The recipients are build settings, not source.** `DIAGNOSTICS_EMAIL_TO` and `DIAGNOSTICS_EMAIL_CC` come
from the builder's untracked `Local.xcconfig` (`Signing.xcconfig` documents the names), land in the app's
`Info.plist` as `DiagnosticsEmailTo` and `DiagnosticsEmailCc`, and are read back off the bundle. An unset
setting expands to an empty string, `isAvailable` is false, and the button is not drawn. So a clone of the
public repository builds and runs with no recipient, and the project carries nobody's address. Measured
2026-12-17 on the simulator build: the plist of a build made with the settings carries the To address; the
plist of a build made from a tree with no `Local.xcconfig` carries neither key's value.

**Not measured:** the button on a screen, in either appearance; a device; a phone with no mail app (the
`mailto:` open then does nothing visible, and the button gives no sign of it); a report long enough for a mail
client to truncate the body.
