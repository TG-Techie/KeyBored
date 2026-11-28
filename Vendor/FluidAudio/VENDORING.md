# FluidAudio, vendored

This is a trimmed, in-tree copy of **FluidAudio 0.15.7**
(github.com/FluidInference/FluidAudio, tag `v0.15.7`, Apache-2.0). It backs the
Parakeet dictation engine (`KeyBored/Dictation/ParakeetEngine.swift`). The upstream
`LICENSE` and `ThirdPartyLicenses/` are kept beside the source; the copyright and
licence notices are unmodified.

## Why it is vendored rather than a package reference

Upstream's manifest declares `NemoTextProcessing` as a **remote binary target**: a
~49 MB prebuilt Rust xcframework
(`FluidInference/text-processing-rs` v0.3.0,
`NemoTextProcessing.xcframework.zip`, sha256
`76d0ee9a32b1ee2193231299180ca9bc4fc7e98794e771b3d55d66498352d85f`). SwiftPM fetches
binary artifacts at **resolve time**, before any build, and that fetch hangs the whole
package-graph load on this setup (Xcode's
`waitForRemoteSourcePackagesToFinishLoading` on the main thread, SwiftPM's
`BinaryArtifactsManager.download` on a worker) even with the URL reachable by `curl` in
seconds and memory ample. It made the project unbuildable. On Swift tools ≥ 6.2 the
artifact is an opt-out trait, but **trait pruning does not stop the resolve-time fetch**
(SwiftPM downloads trait-conditioned binary artifacts regardless), so opting out did not
avoid the hang either. Vendoring the source is the only way to remove the binary target
from the manifest, which is what this copy does.

## What was removed from upstream

- The `NemoTextProcessing` binary target, and its entry in the `FluidAudio` target's
  dependencies. Nothing else references it: the source already guards every call behind
  `#if canImport(CNemoTextProcessing)`, so with the module absent it compiles in the
  documented degraded mode, `TextNormalizer.isNativeAvailable == false`, passing text
  through unchanged.
- `Package@swift-6.2.swift`, the tools-6.2 manifest whose only purpose was the opt-out
  trait for that binary. With the binary gone there is no trait to expose, so the one
  `Package.swift` (tools 6.0) serves every toolchain and there is no second manifest to
  keep in sync.
- `Sources/FluidAudioCLI` (the `fluidaudiocli` executable) and `Tests/` (with their audio
  fixtures): the app links only the `FluidAudio` library, so the executable, the test
  target and their resources are not carried.
- Repository chrome not needed to build the library: `banner.png`, `Documentation/`,
  `Scripts/`, `README.md`, `.github/`, and the upstream `.git` history.

- Text-to-speech, from the **build** and not from the tree (2026-11-25): the manifest excludes
  `Sources/FluidAudio/TTS` except the three files `ModelNames.swift` needs, and no longer bundles the
  LuxTTS lexicon (1 MB, with no licence file beside it). The app only transcribes.

The Swift source under `Sources/FluidAudio`, `Sources/FastClusterWrapper` and
`Sources/MachTaskSelfWrapper` is upstream's, with two changes.

## What was changed from upstream

- `ChunkProcessor.repairSeamGaps` (2026-11-27, QUEUE 64): the seam-gap probes of each pass are
  decoded across the worker pool instead of one at a time on the first worker. Within a pass the
  token list is not changed until the pass ends, so the probes are independent; they are found
  first and spliced in gap order, which is the serial loop's result. Upstream's own move of the
  repair onto the workers came in 0.18.4, which was measured slower overall here (QUEUE 64), so
  this tree stays at 0.15.7 with the change carried by hand. Re-apply it, or check that upstream
  has it, when updating.
- The long-run progress stream (2026-11-27, QUEUE 64): `AsrManager.transcriptionProgressStream` yields
  `TranscriptionProgress` (`Shared/ProgressEmitter.swift`) instead of a bare `Double`. `.windows` is
  upstream's fraction; `.seamRepair(done:of:)` counts `repairSeamGaps`'s probes as they finish, so the
  tail after the last window, a third of a long run, can be followed. The stream no longer yields
  `1.0` before it finishes, since after the repair that would read as the windows starting over.
  `ChunkProcessor.process`, `processWithDualDecodeArbitration` and `repairSeamGaps` take the new
  handler type. Carry it by hand when updating, like the change above.

## What the app loses by dropping NeMo

Inverse text normalization (ITN): formatting recognized speech into forms like `2026`
from "twenty twenty-six", `$5` from "five dollars". Without the engine linked, Parakeet
still transcribes; its output is **un-normalized**. This matches Whisper (the default
engine), which does no ITN either. Adding the binary back later is an ordinary commit:
restore the binary target and its dependency line, and `canImport(CNemoTextProcessing)`
turns the ITN paths back on with no source change.

## Updating to a newer FluidAudio

Re-clone the upstream tag, repeat the removals above, and copy `Sources/FluidAudio`,
`Sources/FastClusterWrapper`, `Sources/MachTaskSelfWrapper`, `LICENSE` and
`ThirdPartyLicenses/` over this tree. Verify `#if canImport(CNemoTextProcessing)` still
guards every NeMo reference (`grep -rIn "import CNemoTextProcessing" Sources/FluidAudio`)
before trusting the degraded build.
