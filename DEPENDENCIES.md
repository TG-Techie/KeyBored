# Dependencies

The KeyBored project has two external code dependencies, WhisperKit and FluidAudio, and both
belong to the container app, not the keyboard extension. The keyboard extension
(`KeyBoredKeyboard`) and the shared code it compiles (`Shared/`) depend on nothing outside the
platform SDK, which is what keeps the keyboard process small and is a claim `PRIVACY.md` rests
on. Both are added to the `KeyBored` app target only, in `project.yml` under `packages:` and the
app target's `dependencies:`. WhisperKit is a pinned remote package; FluidAudio is vendored
in-tree at `Vendor/FluidAudio/` (see below and `Vendor/FluidAudio/VENDORING.md`).

It exists for the dictation trial (`SPEC.md` Appendix A.91): a person can pick a local speech
engine, and Apple's own on-device engine is not the only choice. WhisperKit downloads its
model from Hugging Face on first use, over the network, which is the one thing about it a
reader of `PRIVACY.md` needs to know: the app itself opens no connection for anything else.

The version is pinned exactly (`exactVersion`) so a checkout resolves to the same code.

## WhisperKit

- Package: `https://github.com/argmaxinc/WhisperKit`
- Product: `WhisperKit`
- Version: 1.1.0 (pinned exactly)
- Licence: MIT
- Minimum iOS: 16.0 (the app targets 18.7, well above it)
- What it is: on-device speech-to-text using OpenAI's Whisper models compiled to Core ML.
  It downloads the chosen Whisper model from Hugging Face the first time that model is used
  and runs it on the device thereafter. It decodes over a growing window of audio rather
  than as a true live stream, so recognized text arrives in chunks.
- Linked graph: the `WhisperKit` product depends only on `ArgmaxCore`; it links no binary
  targets. WhisperKit 1.1.0 ships inside the `argmax-oss-swift` monorepo alongside TTS,
  speaker-diarization and a Vapor server CLI, but `Package.resolved` prunes those — the
  effective graph is WhisperKit, FluidAudio's absence aside, plus swift-argument-parser.

## FluidAudio (Parakeet) — vendored in-tree

- Location: `Vendor/FluidAudio/` (a local SwiftPM package, referenced by `path:`)
- Product: `FluidAudio`
- Upstream: `https://github.com/FluidInference/FluidAudio`, tag `v0.15.7`
- Licence: Apache-2.0 (upstream `LICENSE` and `ThirdPartyLicenses/` kept beside the source)
- Minimum iOS: 17.0 (the app targets 18.7, above it)
- What it is: on-device speech-to-text using NVIDIA's Parakeet TDT model (v3), run through
  CoreML. It downloads the model from Hugging Face on first use and runs it on the device
  thereafter. Like Whisper it decodes over a window of audio rather than as a true live stream.
- Why vendored, not a remote package: upstream's 0.15.7 manifest declares `NemoTextProcessing`
  as a remote binary target (~49 MB prebuilt Rust xcframework, `FluidInference/text-processing-rs`
  v0.3.0). SwiftPM fetches binary artifacts at resolve time, and that fetch hangs the whole
  package-graph load on this setup even with the URL reachable by `curl` in seconds; trait pruning
  does not stop the resolve-time fetch. Vendoring the source is the only way to remove the binary
  target from the manifest.
- What is dropped: the `NemoTextProcessing` binary target, and with it inverse text normalization
  (ITN). The source already guards every NeMo call behind `#if canImport(CNemoTextProcessing)`, so
  with the module absent it compiles in the documented degraded mode
  (`TextNormalizer.isNativeAvailable == false`) and passes text through un-normalized. Whisper, the
  default engine, does no ITN either. `Vendor/FluidAudio/VENDORING.md` is the full account,
  including what else was trimmed (the CLI executable, the test target) and how to add NeMo back.

## Unicode emoji data and CLDR

- Location: `Shared/Resources/emoji.txt`, written by `tools/emoji-data.pl`
- Upstream: Unicode 17.0 `emoji-test.txt`, CLDR 48.0.0 English annotations
- Licence: Unicode License V3, kept at `KeyBored/Credits/Unicode-LICENSE.txt`. Data, not code.

## Licences

Both licences permit redistribution in a shipped app, including on the App Store, provided the
notices are preserved; neither carries a non-commercial clause. WhisperKit is MIT. FluidAudio is
Apache-2.0, and its `LICENSE` and `ThirdPartyLicenses/` are kept in the vendored tree at
`Vendor/FluidAudio/`. The app shows the notices on its Credits screen
(`KeyBored/Credits/Credit.swift`, SPEC.md A.106): a dependency added here is added there. FluidAudio's
text-to-speech, part of which has no licence file, is not built.
