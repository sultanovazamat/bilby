# English to Russian translation latency and context

## Decision

Use Apple's low latency preference for exactly `en` to `ru` when the SDK and
system expose it and the matching assets are installed. Keep the original
system choice for every other pair and when those assets are missing.
[Apple's availability check](https://developer.apple.com/documentation/translation/languageavailability/init(preferredstrategy:))
takes the same strategy as the session. Only setup can request a download.
An unavailable pair still leaves the original on screen. Sessions stay
cached by pair. A failed call evicts its session. A separate control audit
once saw an installed status followed by a `notInstalled` error. Repeating
the audit succeeded for both strategies. Only that error on the fast route
permits one attempt with the installed standard route. A cancelled draft
cannot start that fallback. There is no retry loop.

The measurement below concerns a single M3 Pro with 18 GiB of memory,
macOS 26.5.2 and Xcode 26.4.1. The system session reported a preference
for high fidelity. [Apple can fall back to another model](https://developer.apple.com/documentation/translation/translationsession/strategy).
The active weights aren't identified by that preference. Check parity on
other OS builds and Apple Intelligence configurations before extending the
decision to more pairs.

## Repeat the comparisons

Install the English to Russian pair first. Run one probe at a time. The
strategy and replay comparisons need the macOS 26.4 SDK and runtime. The
regular suite uses no translation assets for the new tests.

```sh
BILBY_CONTEXT_PROBE=strategy swift test --filter ContextProbe
BILBY_CONTEXT_PROBE=matched swift test --filter ContextProbe
BILBY_CONTEXT_PROBE=replay swift test --filter ContextProbe
BILBY_CONTEXT_PROBE=apple swift test --filter ContextProbe
```

All examples are synthetic. Only aggregate counts, fixture indices, score
bits and timings leave the test harness. No audio or user history is used.
Times below are in milliseconds. Percentiles for translation calls use
nearest rank. The replay medians average the two middle observations.
Four rotations of 64 inputs give 256 timed calls per variant. The
repetitions measure timing variability. There are still only 24 ambiguous
lines, each in two contexts, and 16 controls. Variants alternate order.

## Apple strategy and display

The paired strategy test compares plain Apple sessions, one with the
default preference and one with low latency. Both see the same current
text without history. In the first run the warm median / p95 went from
57.4 / 73.1 to 21.2 / 27.7. All 256 output strings compared equal.
No call took over 400 ms. The second paired run measured 66.5 / 106.4
and 23.9 / 33.2 respectively, again with zero string differences. Response
equality is useful for checking a change in speed. It does not establish
translation quality.

The replay uses ten independent turns and a free bar at the start of
each. Three partials and one final go through CaptionSession and
CaptionModel. The clock starts when synthetic recognition updates begin.
The first visible translation means the model exposes translated words.
The stable opening is the last change to the first two words, regardless
of their correctness. This excludes audio recognition, drawing and
reading time. Erasures count previously visible words after the common
prefix, including legitimate corrections. Each replay ends with 98 words.

The replays below compared a standard session against the updated
AppleTranslator in the app. The matched run forced all three drafts
through at 400 ms intervals by disabling the test session's throttle.
The other rows used production throttling. Each cell gives **standard /
Bilby**. The first two timing columns are medians over ten turns.

| Input spacing (ms) | First translation | Stable opening | Drafts shown to model | Erased words |
| --- | ---: | ---: | ---: | ---: |
| 400, matched | 59 / 17 | 59 / 20.5 | 30 / 30 | 20 / 20 |
| 380 | 58 / 22.5 | 59 / 23 | 21 / 20 | 17 / 16 |
| 400 | 61 / 21.5 | 70 / 22.5 | 24 / 23 | 16 / 15 |
| 420 | 61.5 / 19.5 | 67.5 / 23 | 30 / 30 | 20 / 20 |

Both routes produced identical strings for all 40 inputs and for 24
additional long sentences compared directly after playback. On the
latter, p95 was 74.8 / 39.1 ms in the throttled replay. In an earlier
comparison of the same actor it was 110.8 / 57.3 ms. A small sample
and background work make the exact tail estimate noisy.

After adding the missing-asset fallback, a further matched replay
measured 59.5 / 19.5 ms to first translation, 64 / 23 ms to a stable
opening and 20 / 20 erased words. All 64 direct checks again returned
equal strings. The long-sentence p95 was 85.9 / 39.6 ms. The recovery
branch itself was exercised with injected failures.

The matched erasure counts were identical on every turn. With normal
throttling an earlier experiment with two explicit Apple sessions had
15 / 13, 17 / 17 and 19 / 20 erasures at 380, 400 and 420 ms. One
400 ms trial had 18 / 20. Which updates get coalesced can change near
the throttle boundary. There is no consistent evidence of less flicker.
Do not extrapolate the measured time savings to speech onset or to a
busy bar still showing a previous turn.

## Does the previous line help?

A contrast passes only when **both** contexts produce their expected
Russian sense and neither produces the opposite one. A context-free
deterministic translator cannot pass a pair. The side count shows its
performance on the individual readings. Controls cover topic changes,
digits, negation, names and a potential false correction. Stems, exact
words and exclusion lists were set before the first comparison. They can
miss synonyms or admit poor phrasing. These are lexical checks, with no
human fluency or comprehension rating.

| Apple route | Both / 24 | Sides / 48 | Controls / 16 | Warm median / p95 |
| --- | ---: | ---: | ---: | ---: |
| Original, current line | 0 | 20 | 15 | 54.4 / 63.3 |
| Original, joined | 0 | 20 | 15 | 85.1 / 98.1 |
| Original, glossary | 1 | 21 | 14 | 61.1 / 79.0 |
| Updated, current line | 0 | 20 | 15 | 23.5 / 42.1 |
| Updated, joined | 0 | 20 | 15 | 58.9 / 134.1 |
| Updated, glossary | 1 | 21 | 14 | 31.5 / 70.2 |

The first three rows were collected before the strategy change. The last
three use the updated actor. Use the paired strategy comparison above for
the direct timing comparison. Within each run all four passes agreed on
every lexical check. The first translation after pair discovery took 591
and 124 ms respectively. Background state and OS caches were uncontrolled.
After the fallback change, repeating the last three rows gave the same
scores and 21.6 / 26.6, 56.4 / 66.4 and 27.0 / 43.3 ms respectively.

- Joining the preceding line with a unique marker preserved the boundary
  in all 256 calls per run. The score did not change. A missing, duplicated
  or empty boundary would require a second timed call for the current line.
- A twelve-entry English glossary used sentence embedding distances to
  choose between two descriptions. This exercise shares vocabulary with
  the test. It rewrote two of 64 inputs per pass, resolved the baseball
  sense of “bat” and lost the rust-on-a-bicycle control after a software
  discussion. The per-call timer includes selection. Loading and warming
  the embedding separately took 55 and 105 ms.

Neither experiment is in the application.

## Optional local model probe

The app does not depend on MLX, Python or these weights. For this
experiment the separate Python worker used CPython 3.12.8, mlx-lm 0.32.2,
mlx and mlx-metal 0.33.0 and transformers 5.27.1. Set up a local environment
at `.build/context-lab/venv` and put the model files from the
[pinned four-bit Qwen3-4B-Instruct-2507 snapshot](https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit/tree/50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b)
in `.build/context-lab/qwen`. Setup requires network access. The test runs
offline. The original run verified all eleven files against the revision
metadata. The SHA-256 for `model.safetensors` was
`2a73c6c248601ab904e035548abd8e6abb65ea27dcb5f342fb0a8910eb44173f`.

```sh
uv venv --python 3.12 .build/context-lab/venv
uv pip install --python .build/context-lab/venv/bin/python --only-binary :all: \
    mlx-lm==0.32.2 mlx==0.33.0 mlx-metal==0.33.0 transformers==5.27.1
.build/context-lab/venv/bin/hf download mlx-community/Qwen3-4B-Instruct-2507-4bit \
    --revision 50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b --local-dir .build/context-lab/qwen \
    --include '*.json' '*.jinja' '*.safetensors' '*.txt'
shasum -a 256 .build/context-lab/qwen/model.safetensors
BILBY_CONTEXT_PROBE=mlx swift test --filter ContextProbe
```

Swift sends only the synthetic English inputs and their order to the
worker over pipes. The three variants have the same instruction, greedy
decoding and a limit of 64 generated tokens. The unrelated variant shifts
the preceding line by 32 fixture positions. There is no cross-request
conversation or prompt cache. The time includes prompt construction,
tokenization, generation and a device sync. First word means the first
word followed by whitespace, or completion if there is no such boundary.
Apple returns complete strings. A streamed first word would require
different presentation behavior in Bilby.

Each queue estimate replays the measured full durations on one serial
worker with a fresh request every 400 ms. It assumes no cancellation and
reports how long the next draft would wait. It is a stress estimate.
The app can coalesce drafts. GPU contention with speech recognition,
power consumption and a long thermal soak were not measured.

### Qwen results

| Previous line | Both / 24 | Sides / 48 | Controls / 16 | First word median / p95 | Full median / p95 | Over 400 ms / 256 | Peak wait (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Matching | 11 | 32 | 11 | 215.3 / 274.0 | 351.5 / 457.3 | 58 | 147.5 |
| Empty | 0 | 15 | 11 | 214.2 / 262.2 | 342.2 / 448.8 | 47 | 127.2 |
| Unrelated | 1 | 18 | 11 | 214.7 / 267.2 | 351.1 / 451.0 | 49 | 146.5 |

Each of the four passes gave the same lexical outcomes. The strongest
evidence for context comes from varying history on Qwen itself. For
example, both senses of “bank” passed with matching history. Context
helped on this constructed task, while 13 pairs still failed. Compared
with Apple's current line, Qwen with matching history gained 16 of the
48 sides and lost four. The three Qwen variants failed different controls
despite equal totals. A separate repeat of the controls used the same
word lists to identify the types of misses. With matching context, three
of the five missed controls included an explicitly excluded term, on
the bug, Rust and Java examples. The other two lacked the expected term. Apple's single
miss also lacked the expected term. These may include acceptable synonyms.
There was no independent blind review of those cases.

The worker took 6.879 s for imports and model setup after the Python
standard library loaded. The first warm-up request then took 1.809 s to
the first complete word and 1.892 s to completion. Peak MLX allocation
was 2,623,094,388 bytes (2.44 GiB). The process reported 631 MiB peak
RSS. These counters have different accounting and should not be added.
System swap use was 9,285.50 MiB before and 9,435.31 MiB after the run.
Machine-wide changes cannot be attributed solely to the worker.

The simulated queues drained by the end of each run. With matching
context, 58 of 256 calls (22.7%) exceeded the 400 ms draft interval
before any load from recognition. The full p95 exceeded the draft
interval and the control score was below the Apple baseline. Keep
Qwen out of the live path. No model downloads, extra processes or UI
changes are part of the shipping app for this experiment.
