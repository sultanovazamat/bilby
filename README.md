<p align="center">
  <img src="docs/assets/icon.png" width="128" height="128" alt="Bilby's icon: sound above two lines of captions">
</p>

<h1 align="center">Bilby</h1>

<p align="center">
  Live captions and translation for any audio playing on your Mac.<br>
  Everything runs on device. The microphone is never used.
</p>

<p align="center">
  <a href="https://github.com/sultanovazamat/bilby/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/sultanovazamat/bilby/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-000000?logo=apple">
  <img alt="Apple silicon M1 or newer" src="https://img.shields.io/badge/Apple%20silicon-M1%2B-000000">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/github/license/sultanovazamat/bilby"></a>
</p>

<p align="center">
  <a href="https://github.com/sultanovazamat/bilby/releases/latest"><b>Download Bilby for Mac</b></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hero-dark.png">
  <img alt="Bilby's caption bar: an English sentence, dimmed, above its Spanish translation" src="docs/assets/hero-light.png">
</picture>

## Why it exists

macOS 26 ships live translation only inside Messages, FaceTime and Phone.
Every meeting actually happens in Zoom, Meet or Teams. Bilby is the caption
bar for those — and for a video, a podcast, or anything else your Mac plays.

## What it does

- **Captions the app you choose.** Pick it under *Listen to* in the menu bar.
  Bilby hears what that app plays, and nothing else.
- **Translates each sentence into your language**, with the original above it,
  dimmer, so you can follow both. A draft translation follows the words as
  they come; when the sentence ends, it settles at full strength and does not
  change again.
- **Keeps recent captions.** The green button turns the bar into a
  scrollable column of the latest 500 sentences, for the moment you missed something.
- **Stays out of the way.** The original and its translation wrap to fit
  the bar. Text follows your system size, or Small, Medium or Large.
- **Says when it is on.** While captions run, a dot sits at the end of the
  icon in the menu bar.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/history-dark.png">
    <img alt="The session column: each English sentence, dimmed, above its Spanish translation, with the sentence being spoken at the bottom" src="docs/assets/history-light.png" width="380">
  </picture>
</p>

## Privacy

- Speech recognition runs on your Mac's Neural Engine, and translation runs on
  device through Apple's Translation framework. Audio never leaves the Mac.
- Setup downloads the speech model (about 608 MB) over HTTPS from Hugging Face, and Apple
  downloads each translation language you add. Speech model files use a fixed
  revision and are checked against SHA-256 hashes shipped with Bilby before loading.
  Missing or damaged files, or a future app version with a new model, may require
  another download. Once prepared, recognition and translation work offline.
  Builds with verified downloads use a separate cache, so upgrading from an older
  Bilby build can download the speech model again.
- No account, no analytics. Bilby does not upload audio, captions or translations.
- It never uses the microphone. It reads the audio an app plays, which macOS
  asks you to allow under *Screen & System Audio Recording*.
- Its log, `~/Library/Logs/Bilby/bilby.log`, uses owner-only permissions and
  contains diagnostic counts, timings and error codes, not conversation text.
  Like other files owned by your account, it may be accessible to other
  unsandboxed software running as you.
- The caption bar and the session column are ordinary windows: they **appear in
  screenshots, screen recordings and screen sharing**. To keep captions out of a
  presentation, share a single window instead of the whole screen, or stop
  captions first.

## Install

You need an **Apple silicon Mac with an M1 chip or newer**, running
**macOS 26 Tahoe or later**. Intel Macs are unsupported. A separate minimum
RAM and total disk-space requirement has not been validated.

1. Open the [latest release](https://github.com/sultanovazamat/bilby/releases/latest), download
   `Bilby.dmg` and its `Bilby.dmg.sha256`, and verify it with
   `shasum -a 256 -c Bilby.dmg.sha256` from your Downloads folder.
   Open the image and drag Bilby into Applications.
2. Open it. Bilby is not notarised yet, so macOS stops the first launch. Open
   **System Settings → Privacy & Security**, scroll to the message about Bilby,
   and click **Open Anyway**. It is offered for about an hour after the blocked
   launch. Each new version asks once.
3. Setup asks for permission to hear other apps, and which language you want
   to read, and fetches the speech model.

## Using it

Everything is in the menu bar icon:

- **Listen to** — the app whose audio to caption. Choosing one starts
  captions.
- **Translate to** — a language you have installed, or *Add Language…* for
  another.
- **Text Size** — *Match System Settings*, *Small*, *Medium* or *Large*.

On the bar itself, red stops captions, and green opens the column with recent
captions. *Open Bilby when I log in* is on the last page of setup.

By default, speech is recognised in English. Translation goes into any
language Apple's Translation framework offers for English.

### Experimental multilingual input

Quit Bilby first, then run `swift run Bilby --multilingual` from this
checkout. Select the reading language once and choose an app as usual.
The prototype tries English, German and Russian speech. It loads a separate
verified Parakeet TDT v3 model (632 MB on first use) in place of Unified.
Relaunch normally to return to English streaming.

Recognition runs on growing audio windows. Pauses help separate speakers.
Short replies, product names and languages mixed within a sentence can be
misrecognised. The original appears alone for uncertain or matching languages
and for missing translation pairs. Setup prepares the English pair. Other
directions, such as German to Russian, must already be installed on the Mac.
No language download starts during a call.

## How it works

Apple's frameworks live at the edges. The middle is pure Swift, so the whole
product can be tested with strings — no audio, no network, no Apple
Intelligence.

```
edges (untestable)              core (pure, covered by tests)        ui
──────────────────              ─────────────────────────────        ──────────────
SystemAudioTap    (CoreAudio) ─┐
AudioTranscribing (FluidAudio)─┼──▶  CaptionSession          ──▶   CaptionPanel
Translating       (Translation)┘       └── CaptionEngine            MenuBarExtra
                                             ├── ClauseBuffer
                                             └── Transcript
```

Each edge the core depends on is a protocol with a real implementation and a
fake: `Translating` in `Ports.swift`, `AudioTranscribing` in BilbySources.
Swapping translation for a local model is a new `Translating`; the core does
not change.

`ClauseBuffer` is where the product's feel lives: it decides when speech is
complete enough to translate. Cut too early and the grammar is wrong; cut too
late and captions lag.

The reasoning behind each decision is in [`docs/plans`](docs/plans), written
as it was made.

## Build from source

With Xcode 26 on an Apple silicon Mac:

```
./Scripts/check.sh              # tests, purity, release build, portable app — run this
BILBY_AUDIO_PROBE=1 swift test --filter MultilingualProbe        # six turns across three languages
BILBY_AUDIO_PROBE=unified swift test --filter MultilingualProbe  # four English turns
BILBY_AUDIO_PROBE=tdt swift test --filter MultilingualProbe      # same English turns with TDT
BILBY_AUDIO_PROBE=dialogue swift test --filter MultilingualProbe # eight TDT turns with short gaps
BILBY_AUDIO_PROBE=pause swift test --filter MultilingualProbe    # timed text updates and Apple Translation
BILBY_AUDIO_PROBE=opening swift test --filter MultilingualProbe  # late corrections after matching drafts
./Scripts/make-app.sh           # ~/Applications/Bilby.app, debug
./Scripts/release.sh            # .build/Bilby.dmg: release build, checked, ad-hoc signed
swift run BilbyPreview --output .build/previews   # every setup scene, both appearances
swift run BilbyPreview --repo-assets --output docs/assets   # README images and social preview
```

The pause and opening probes use timed text only. The audio probes use synthetic
speech and may download the selected model on first use. Install English
to Russian translation before running the English probes. Use the same
machine and run one engine at a time. In the dialogue output, `firstSourceMS`
and `firstDraftMS` start at speech onset. `draftWaitMS` measures the time
from the first available draft to the first translation on the bar.
A value of `-1` means that the event or interval was unavailable.
The TDT probes also report window counts and the total number of samples
across overlapping windows. `sourceStableMS` measures when the opening
of the original (up to two words) last changed across nonempty results.
`sourceErased` counts replaced words in recognition updates, including
updates hidden behind an earlier caption. `wrongLanguages` counts source
events with an incorrect language assignment. An undecided language
is reported separately as `-`.

[Measurement notes](docs/plans/2026-12-23-caption-quality.md) explain the timings.
[Dialogue measurements](docs/plans/2026-12-24-caption-pace.md) cover overlapping
reading time, corrections and the delay of individual words.
[Translation measurements](docs/plans/2026-12-24-translation-context.md) compare
Apple strategies, previous-line context and a separate local model on synthetic
English input. Run `BILBY_CONTEXT_PROBE=apple swift test --filter ContextProbe`
with the English to Russian pair installed. The app has no MLX dependency.

`check.sh` builds in release on purpose: strict concurrency finds races under
whole-module optimisation that the debug build accepts.

`release.sh` lays the install window out with `dmgbuild`, which it installs
on first use into `.build/dmgtools`, so that one run needs `python3` and a
network. `Scripts/dmg-settings.py` is what the window looks like;
`Scripts/check-dmg.sh` reads the finished image back and fails if it does not
match. How releases are cut is in [`docs/releasing.md`](docs/releasing.md).

## Contributing

Issues and pull requests are welcome; [`CONTRIBUTING.md`](CONTRIBUTING.md)
says how the code is organised and what a change needs to pass.

## Credits

- [FluidAudio](https://github.com/FluidInference/FluidAudio) by
  FluidInference: speech recognition on the Neural Engine. Apache-2.0.
- [Parakeet Unified 0.6B](https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml),
  based on NVIDIA's Parakeet and converted for Core ML by FluidInference.
  CC BY 4.0.
- [Parakeet TDT 0.6B v3](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml),
  NVIDIA's multilingual model converted to Core ML by FluidInference. CC BY 4.0.
- Apple's Translation framework, for translation on device.
- [dmgbuild](https://github.com/dmgbuild/dmgbuild), for the install window.

Their licences and notices are in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md),
which also ships inside the app.

## Licence

[MIT](LICENSE) © 2026 Azamat Sultanov
