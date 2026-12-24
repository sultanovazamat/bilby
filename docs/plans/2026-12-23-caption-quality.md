# Caption quality

## Phase 1

The open clause is the unit of translation. A second word budget in the
translator can change the meaning of that clause. Keep one backstop in
ClauseBuffer, and let the bar wrap the result independently. Unified already
removes finished sentences from its cumulative transcript. Mark that boundary
explicitly so repeated openings do not look like revisions.

Replay synthetic hypotheses through the real session and presentation model.
Measure erased words within each utterance, first text, first lasting correct
prefix and exposure to a wrong verb. Try holding just the unconfirmed end of
a longer draft for one update, with a timeout. Finals always win. Keep the
last settled pair readable during a burst, with only one successor waiting.
The transcript remains the complete, bounded record.

### Observations

On macOS 26.5.2 with Swift 6.3.1, both the single update and the growing
21-word example dropped the first word at the translator on the old code.
Both now deliver it. A 103-word burst previously left 78 words pending.
It now closes four 25-word blocks and retains three words.

In CaptionReplayTests the fake translations arrive at 200, 600 and 1000 ms
of **synthetic** time. The old bar showed the wrong verb for the first
400 ms interval, erasing 1/5 words. The new bar shows the same lasting
two-word prefix at 200 ms, the corrected verb at 600 ms and the final at
1000 ms, with 0/5 erased. The separate number correction still replaces
3/3 words. No Apple translation quality or acoustic latency is inferred.
A correct, unconfirmed last word can now wait 450 ms during a pause.
An error before the last word can still be displayed.

Light and dark previews at 560 pt and Large lost the middle of the source
and the end of the translation before the change. The complete pair now
wraps to four plus five lines. The window test also caught a 135 pt frame
for a 363 pt constrained view. Giving the host its real width fixes that.
An immediately following answer used to replace the long pair right away.
Settled pairs now stay for 0.9–3 seconds depending on length. Only the
latest waiting final survives a burst in the bar. All remain in history.
The cost is a taller panel and a delay for the next speaker. A full reading
time for every line is not guaranteed.

Phase 1 passed 70 targeted tests and the repository check (200 tests,
core purity, release build, signing and portable launch).

## Phase 2

English Unified stays the default. Run `swift run Bilby --multilingual`
to opt into one different model at launch. No extra controls or microphone
access. The reading language stays fixed. Each clause carries its source
language, including during drafting. Apple sessions are cached by direction.
Unknown, matching and unavailable pairs settle with the original alone.

### Choice of recogniser

The existing FluidAudio pin `41540ea237350afe5117a082b5c28eda642d0612`
includes both candidates. Nemotron's full vocabulary has 13,087 tokens,
but `detectedLanguage()` returns the first tag. It cannot by itself route
each turn. The [Core ML model card](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML)
asks users to request access. Given the [previous Bilby trial](2026-09-16-engine-choice.md),
we did not acquire or benchmark it again.

[NVIDIA TDT v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)
includes English, German and Russian. The [Core ML conversion](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml)
is available under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
The manifest pins 20 unmodified files at `7dd20fe6b1797d35f5e3307e8b1732d9a178edfe`.
Construct the Core ML components from verified paths to avoid automatic
fetches. Use `AsrManager` directly because the pinned
`SlidingWindowAsrManager.swift` logs partial text at line 606.

Decode a growing window about once a second. Only repeated interior
boundaries or the window final can commit punctuation. A 500 ms pause ends
a window. Prefer a shorter pause after 10 s and force a cut at 12 s. Quiet
speech, background music, rapid switches and words spanning a cut remain
risks. TDT returns text without a language tag. Apple's text recogniser
must give at least 0.70 to one of the three languages across at least two
words with letters. This is a heuristic. No switching within a clause.

The three-sentence replay exposed a dropped middle pair with the Phase 1
queue. The bar now keeps two waiting finals and shortens the current hold
under pressure. Longer bursts can still skip intervening pairs in the bar.
The 500-line history keeps them in order. A second panel test found that
wrapping near the top could push the opening above the visible desktop.
The bar now moves down while tall and returns to its anchor when short.

### Reproducible audio check

Run `BILBY_AUDIO_PROBE=1 swift test --filter MultilingualProbe` on Apple
silicon with the Samantha, Anna and Milena voices. The test synthesises
six turns locally with `say` at rate 160, trims at amplitude 0.005, adds
1.2 s gaps, and feeds 16 kHz mono PCM in real time after model warm-up.
No live input. The test compares lowercase words without punctuation,
and prints only timings, counts, language codes and availability.

On macOS 26.5.2 one run gave the following milliseconds. First pair and
lasting opening start at speech onset. Final line and settled pair start
at speech end. Pair measurements observe `CaptionModel` including its
timers, before physical display. A lasting opening matches two preselected
Russian words and stays until the final. A dash means no local translation.

| Turn | Detected | Word errors | First pair | Final line | Settled pair | Lasting opening |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| English release | en | 0/8 | 1113 | 600 | 679 | 2660 |
| German release | de | 0/7 | 1280 | 602 | 611 | — |
| Russian release | ru | 0/5 | 1461 | 612 | 612 | — |
| German one-word reply | unknown | 1/1 | 1113 | 605 | 853 | — |
| English with SQLite and PyTorch | en | 2/8 | 1080 | 607 | 682 | 3463 |
| Russian with staging | ru | 1/6 | 1984 | 592 | 592 | — |

All six lines ended in punctuation. English to Russian was installed.
German to Russian was unavailable locally and tested with a fake translator.
The two accepted openings do not establish whole-sentence quality. Both
miss the 800 ms research goal. The single-word reply was misrecognised.

In an earlier paired replay, a 640 ms pause threshold gave a median of
812.5 ms from speech end to settled pair. At 500 ms it was 648 ms.
Both runs produced six lines with four edit operations over 35 reference
words. This sample cannot establish performance on real calls or measure
the cost of splitting a hesitation. The selected-app tap, noisy speech,
physical paint time and fullscreen playback were not exercised.

**Cold install remains unverified.** Native requests for the first 243-byte
file repeatedly received HTTP 504 from the CDN. The attachment URL worked
once and failed on a clean retry. The replay used separately fetched bytes
passed through the production cache writer. All 632,169,729 bytes passed
size and digest checks and a second offline verification. No alternate
download client or relaxed checks ship in the app.

The final `./Scripts/check.sh` passed 218 tests in 31 suites, core purity,
the release build, signature and Hardened Runtime verification, and the
portable launch. The opt-in audio test ran separately. Compare
`swift run BilbyPreview --output .build/quality-final` with the same
Phase 1 scenes rendered on the original implementation.
