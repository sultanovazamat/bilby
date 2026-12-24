# Reading time and corrections in consecutive captions

## Failure cases

A period after a digit could close a clause before the rest of a decimal
or version arrived. Repeating the decode of a version could confirm the
wrong boundary and lose digits. Both recognition paths now use the core
boundary rule. A period after a digit waits for another character, an
endpoint or a final. A pause releases even a short punctuated answer.
The word limit cannot split a time or thousands group at an internal
colon or comma. This leaves abbreviations and ambiguously spaced digits
outside the rule.

The bar could drop a corrected number from a previously readable position
until a new delay elapsed. A replacement with the same opening and closing
word, or a correction to just the last word, can now appear in full during
the existing 250 ms handoff. Every word comes from the replacement. Simply
carrying the old word count onto a rephrased technical translation raised
erasures on that turn from 7 to 9 in the paired replay.

## Presentation decisions

The existing 50 ms per character, 900 ms minimum and 3 s maximum still
determine the scheduled reading slot. The next **settled** pair can use
time already spent on an unchanged translated prefix. It keeps its own
scheduled slot. This can give it extra time on screen without bringing
any later guesses forward. A missing translation, an interruption or a
replacement resets credit from the first affected word. The same prefix
cannot earn more time than its own length allows. The estimate uses the
presentation model. It cannot measure eye movement, wrapping or paint.

An experiment that released drafts early reduced median first translation
from 2,038 to 1,363.5 ms on one dialogue stream, but raised erasures from
15 to 22 per 47 words. That version was discarded. The selected rule
keeps the usual 450 ms ending delay unless two opening words already agree
and all three trailing words are still uncertain. Only that case can wait
900 ms. Agreement or a final releases the corresponding text immediately.
An overtaken draft cannot reveal its stale ending on a timer.

CaptionSession also reuses the full successful draft for a single matching
endpoint. The source bytes, source language and session must match. The
target is fixed per session. A failed call, punctuation change, intervening
edit or turn boundary invalidates the result. The test with an identical
endpoint followed by a repeated sentence requires two translator calls
instead of three. This optimization has no demonstrated audio latency gain.

## Measurement

Run the four opt-in commands in the README separately with the models
already prepared. The new dialogue uses three synthetic English voices
and gaps of 600, 900 and 1,200 ms in rotation. It exercises a new speaker
starting while the previous pair still owns the bar. Attribute a pending
translation to its line using the audio timestamp. The fixtures have
distinct final originals. Display changes include timer expirations.

For the paired comparison, each recognizer and translator ran once per
fixture. A temporary test replayed the same timestamped events in memory
through alternative presentation rules, advancing a virtual clock through
every pending timer before applying each event. Only timing and count
data were retained. Baseline used the previous fixed hold and 450 ms tail.
This comparison isolates presentation. It cannot measure ASR accuracy
changes, translation request savings or actual window draw time.

The table gives medians from speech onset in milliseconds. The opening
is the first two normalized words that survive to the final without
disappearing. The four-turn runs also check accepted openings separately
in the audio probe. The dialogue has no human-rated translation reference.
Erasures count each previous word after the common prefix, including
corrections, divided by the total number of final translated words.

| Paired replay | First text | First translation | Surviving opening | Erasures |
| --- | ---: | ---: | ---: | ---: |
| Unified, four turns | 993 | 1,118 | 1,298.5 | 22/39 → 22/39 |
| TDT, same four turns | 882.5 | 956.5 | 983 | 27/39 → 18/39 |
| TDT, eight dialogue turns | 1,840 | 1,840 | 2,291.5 → 2,230.5 | 16/47 → 13/47 |

The first two timing columns were unchanged. No translation gaps were
observed. On TDT, the technical turn went from 7 to 4 erasures, the long
negative from 16 to 10, and the seventh dialogue turn from 6 to 3.
The other turns were unchanged. With only the earlier settled handoff,
dialogue queue time fell from 767 to 313 ms in total, with 16 erasures
unchanged. The second answer moved from 2,856 to 2,402 ms. The eighth
answer still waited 313 ms after its translation was ready.

For each final word, measure when the prefix through that word first
survived without replacement or disappearance. Seven words appeared
454 ms earlier, 112 were unchanged and six appeared later. The 95th
percentile and maximum added time were both 374 ms for the four TDT
turns, 284 ms for dialogue and zero for Unified. Three words in each TDT
set accounted for the delay. The small synthetic fixtures were used in
design decisions. They cannot establish generalization to live calls.

## Independent run on the resulting build

All four audio commands passed on Apple silicon. Timings below are
milliseconds. The last timing column starts at the end of speech.

| Probe | Recognition edits | First text | First translation | Surviving opening | Settled pair | Erasures |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Unified | 2/46 | 991.5 | 1,124.5 | 1,321.5 | 1,463.5 | 22/39 |
| TDT | 2/46 | 899.5 | 990 | 1,023.5 | 684 | 21/39 |
| TDT dialogue | 3/59 | 1,926 | 1,926 | 2,213.5 | 674.5 | 13/47 |

The long TDT negative had 13 erasures in this run and 10 in the paired
run. None of the English fixtures had blank intervals. Both four-turn
runs had accepted two-word openings on all four turns. The phone-call
verb check recorded zero milliseconds. It only checks specific stems.

The mixed session produced six lines and four recognition edits in 35
reference words. The first three languages were English, German and
Russian. The short German reply was unresolved. Only the two English
turns were translated. German to Russian was unavailable locally.
There were zero exact draft reuses across the four runs.

The project check passed 252 tests in 32 suites, core purity, release
build, signature, Hardened Runtime and the isolated launch. All 26
caption quality images matched the previous render byte for byte across
both appearances. The ten differing setup images changed only within
the time-driven illustration. Static renders do not establish timing.
