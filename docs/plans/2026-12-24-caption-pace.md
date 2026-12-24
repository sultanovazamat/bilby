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

Run the four audio commands in the README separately with the models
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

## A skipped extension before a pause

When a speaker continues within the 400 ms draft interval, the previous
session could leave the old translation on the bar until the next input.
In particular, the recognizer could already have added a negation that
was absent from the translation throughout a pause.

Keep one pending extension per stream. A new distinct partial replaces
the pending one. Regular updates still use the original 400 ms throttle.
After one interval of quiet, translate the last extension. An identical
partial leaves its deadline alone.

Early TDT passes advance 420 ms of audio each. Decoding time varies,
so two passes can arrive less than 400 ms apart. A fixed 400 ms timer
then started an extra translation between regular passes in a controlled
replay. When the audio timestamps advance by at least one interval but
the wall clock is still inside the throttle, wait for two quiet intervals
(800 ms by default). A new update outside the throttle still translates
immediately. The trade-off is a longer wait on a real pause in this case.

An endpoint cancels a sleeping timer. If the exact source bytes and
language already have a request in flight in this session, the endpoint
can use its response directly. A failure still permits an independent
final attempt.

Each stream owns its translation state. New source rows are emitted before
waiting for an obsolete request to finish. Its result is discarded. If a
translator ignores cancellation, the next translation still waits for it
to return to preserve serial ordering. Stop closes the output immediately.

### Timed text replay

Run `BILBY_AUDIO_PROBE=pause swift test --filter MultilingualProbe` with
English to Russian installed. The probe warms Apple Translation, feeds
“We should” followed by “We should not deploy” and sends a punctuated
endpoint 1.4 seconds after the scheduled extension. It measures from the
updated source in CaptionModel to the first visible Russian negative
particle. Both partials have zero audio timestamps, so this measures the
single-interval path. This check does not judge the rest of the translation.
The regression assertion checks draft delivery independently of wording.

The same driver ran three times per build, alternating the order of
the two builds on the same Mac. The table compares `abd9188` with the
final timer change. Times are medians in milliseconds.

| Scheduled extension after onset | Before | After |
| --- | ---: | ---: |
| 120 ms | 1,585 | 489 |
| 240 ms | 1,554 | 482 |
| 320 ms | 1,529 | 491 |
| 480 ms control | 68 | 82 |

Across the nine early extensions per build the median was 1,556 → 489 ms,
with ranges of 1,481–1,614 and 478–519 ms. The interval from the final
source event to final translation was 79 → 86 ms at the median and
167 → 102 ms at the maximum. The first draft was 86 → 80 ms at the
median. In the earlier trial before the audio timing rule, the median
delay to the negation was 1,545 → 484 ms.

These are repeated measurements of one synthetic example. They exclude
recognition, audio capture and physical display time. Each early extension
made one additional request because punctuation changed at the endpoint.

### Audio checks after the timer change

The English replays used the same fixtures as the independent run above.
The table gives counts from one run per build. All requests completed in
the latest English runs. Recognition edits were unchanged.

| Probe | Completed requests | Word erasures | Translation gaps |
| --- | ---: | ---: | ---: |
| Unified | 27 → 27 | 22/39 → 20/39 | 0 → 0 |
| TDT | 26 → 26 | 21/39 → 21/39 | 0 → 0 |
| TDT dialogue | 35 → 35 | 13/47 → 13/47 | 0 → 0 |

A run with the earlier fixed timer had a 183 ms gap on TDT. It did not
recur in the run above. A single replay cannot establish that gaps are
eliminated or that overall flicker has changed. Unit tests exercise the
cancelled and superseded requests that these English runs did not hit.

The mixed replay again had four recognition edits in 35 words and two
translated English lines. Five of 15 requests failed. The German to
Russian pair was unavailable on this Mac. The probe now reports attempts,
completions, cancellations and failures separately. Subtracting successful
calls from output events can miscount reuse when a response is superseded.

## Can the next speaker start earlier?

Keep the current handoff. A matching opening followed by a pause still
exposed words that the final translation replaced. No experimental rule
from this comparison runs in the app.

### Where the time goes

Run `BILBY_AUDIO_PROBE=dialogue swift test --filter MultilingualProbe` with
English to Russian installed. The first source is the first nonempty
recognition event for a turn. A draft is available when the session
delivers it. Display times sample the presentation model, including timer
changes. A later draft or a final can be the first translation shown.

| Eight-turn dialogue | Median ms |
| --- | ---: |
| Speech onset to first source event | 869 |
| Speech onset to first available draft | 927 |
| Speech onset to first translation shown | 1,840 |
| Speech onset to the first two words that survived to the final | 2,208.5 |
| First available draft to first translation shown | 914.5 |

The last row takes the median of per-turn waits. Four waits exceeded
one second. The eighth draft arrived at 941 ms and the bar switched at
2,512 ms. Part of that wait lets the viewer finish the preceding line.
The interval from first source to draft was 59 ms at the median and
includes any wait for a translatable phrase. The screen paint time and
human comprehension were not measured.

### Paired experiments

A temporary replay compared alternative rules on the same recognition
and translation events in memory. Each experiment had its own baseline.
Only an uninterrupted prefix already read on the previous caption could
bring its deadline forward. The 900 ms minimum still applied.

- Showing three matching words brought turn five forward by 697 ms.
  The next translation changed two of them. Erasures rose from 13 to 15
  per 47 final words. Requiring four matching words gave no gain.
- Ending the previous time slot on an early switch also advanced turn
  three and exposed three extra words that were replaced. Keeping the
  original schedule prevented this effect.
- With the original schedule, a sentence ending in the translation and
  450 ms of quiet advanced turn two by 128 ms. No other turn improved.
  Requiring two matching words and 450 ms of quiet gave no gain on the
  eight turns. Both runs retained 13 erasures per 47 words.

For a stress test, replay each ordered pair of distinct dialogue turns
with 600, 900 and 1,200 ms gaps. The 168 combinations reuse eight inputs.
Punctuation alone added 44 word erasures across the combinations.
Requiring 450 ms without a new update as well yielded two earlier starts,
both on the same question. These counts do not estimate frequency in calls.

### Independent text cases

Run `BILBY_AUDIO_PROBE=opening swift test --filter MultilingualProbe`.
This compares a candidate prefix with the final wording outside the app.
Sixteen additional synthetic English sequences each have three growing
updates 420 ms apart. Local Apple Translation supplies the Russian text.
Replay each sequence twice with a final 420 or 900 ms after the third
source update. Assign every translation 80 ms of virtual latency. The
previous caption has earned reading credit and stays up until the new
final translation is ready in the unchanged model.

The candidate offers only the whole words shared by the last two drafts,
at least two, after 450 ms without a new source update. The shorter pause
always cancels the offer. With the longer pause the candidate can appear
at 2,270 ms and the final at 2,720 ms. Compare their normalized words
with the same erasure counter as the audio probe.

In 32 replays the candidate started early nine times. The first two words
survived eight times. Two different sequences required one word replacement
each, giving 2/172 erasures compared with 0/172 for the current handoff.
The synthetic timing fixes the possible gain at 450 ms. System translation
wording can vary. These cases now serve as regression data.

The deterministic `lateNegation` test uses an invented translation that
changes from an open bridge to a closed one. Replaying those events with
the rejected rule displaced the preceding line at 4,850 ms, before the
correction arrived. The current model kept the line until the corrected
pair arrived at 5,300 ms. The synthetic example tests a possible reversal.
The two measured erasures above do not by themselves establish a change
in meaning.

All six opt-in probes completed on the same Mac. The English audio runs
had no translation gaps. The German to Russian pair remained unavailable.
`./Scripts/check.sh` passed 261 tests in 32 suites and the release build,
signing, runtime and portability checks. All 28 caption and quality
previews were byte-identical across the two renders. Only the animated
illustration differed on ten setup screens.

## Starting the multilingual decoder earlier

Keep the first pass at 780 ms. Faster recognition did not reliably
deliver an earlier stable translation without additional word changes.
This experiment concerns the opt-in TDT recognizer. The English streaming
recognizer and the caption bar were unchanged.

### Procedure

A temporary test ran each fixture six times through the warmed on-device
model. It replayed identical samples at their original rate with the
first pass set to 780, 720, 700, 700, 720 and 780 ms in sequence.
Compare each trial with the 780 ms run in the same half. These are two
runs per setting on a small set of synthetic voices. They cannot establish
performance on real conversations.

A frame contains 320 samples at 16 kHz, or 20 ms. The trial changed only
the first window and the early step in `SpeechWindow`. After each draft,
use a 22-frame step while the current window is shorter than the rejoin
time in the table, then return to the usual 21-frame step. Keep the
one-second step from three seconds onward. A pause may defer any pass
until the next voiced frame. Silence handling, finalization and the
12-second limit stay the same.

| First pass | Window sizes in ms on continuous speech | Rejoin at |
| --- | --- | --- |
| 780 ms | 780, 1200, 1620, 2040, 2460, 2880, 3300 | Baseline |
| 720 ms | 720, 1160, 1600, 2040, 2460, 2880, 3300 | 2040 ms |
| 700 ms | 700, 1140, 1580, 2020, 2460, 2880, 3300 | 2460 ms |

All three schedules produce 15 drafts and a final in 12 seconds of
uninterrupted input. In the eight-turn dialogue, moving the first pass
forward added one window per run (35 → 36 including finals). Input to all
windows totalled 56.24 s at baseline, 56.98 s at 720 ms and 56.38 s at
700 ms. Overlapping windows count samples repeatedly. These totals do
not measure power or CPU time. For a 760 ms reply followed by 500 ms of
silence, the two early settings scheduled a draft and a final. The usual
schedule needed only the final.

### Paired results

Times below are medians of per-turn differences in milliseconds. A
negative value means earlier. The source event is the first nonempty
original delivered by the session. The stable opening is the first
two normalized translated words that survive to the final. This does
not rate the translation of the entire sentence.

| Fixture | First pass | First source | First translation shown | Stable opening | Translation erasures in each run |
| --- | ---: | ---: | ---: | ---: | ---: |
| Eight dialogue turns | 780 | baseline | baseline | baseline | 13, 13 of 47 |
| Eight dialogue turns | 720 | −46.5 | +9.5 | +24 | 12, 12 of 47 |
| Eight dialogue turns | 700 | −92.5 | −30 | −2.5 | 17, 17 of 47 |
| Four English turns | 780 | baseline | baseline | baseline | 18, 17 of 39 |
| Four English turns | 720 | −49 | −39.5 | +11 | 19, 22 of 39 |
| Four English turns | 700 | −90 | −84.5 | −84.5 | 23, 23 of 39 |

In dialogue the 720 ms pass delivered the source earlier in 13 of 16
comparisons. The translated opening was later in ten. Its first language
estimate was unresolved twice on the same turn. In the four-turn fixture
the first source on turn one arrived at 1,260 ms in both 720 ms runs,
compared with 924 and 894 ms at baseline. A scheduled pass can yield
no usable text.

The 700 ms pass added three erasures on the dialogue turn about price in
each run. These are word revisions within that turn. The counter cannot
identify whether the price itself changed. In all runs the dialogue had
three final recognition edits in 59 words and the four-turn fixture had
two in 46 words. Neither English fixture had a translation gap.

Each mixed-language run had four edits in 35 words. All three schedules
left the short German reply unresolved. The two earlier settings detected
Russian on the first update of the last turn, where the baseline needed
more speech. The final language assignments matched across the six runs.
This Mac had English to Russian installed. German to Russian was unavailable.

The [per-turn data](2026-12-24-tdt-windows.csv) include 108 observations.
Within a fixture, pair runs 2 and 3 with run 1, then runs 4 and 5 with
run 6 by turn number. Compute the difference before taking the median.
A missing time is −1. A dash in a language column means undecided.
Only the four-turn English fixture has preselected acceptable openings
for all turns. The dialogue uses agreement with the final translation.
All timings end at the presentation model and exclude display hardware.

To measure the retained schedule, use the `dialogue`, `tdt` and `1` probes
in the README separately. The test counts scheduled windows by feeding
the same 16 kHz fixture to `SpeechWindow` before playback. Counts include
final windows. No alternate schedule or measurement code ships in Bilby.

After removing the experimental schedules, all three TDT probes and the
English Unified replay passed. The dialogue, four-turn TDT and mixed runs
had 35, 26 and 27 windows respectively, matching the baseline. The fresh
four-turn TDT run had 21 translation erasures versus 18 and 17 in the
paired runs, illustrating the variability of separate replays.
`./Scripts/check.sh` passed 265 tests in 32 suites, core purity, release
build, signature, Hardened Runtime and the isolated launch.
