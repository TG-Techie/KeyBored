// swift-tools-version: 6.0
import PackageDescription

// Vendored, trimmed copy of FluidAudio 0.15.7 (FluidInference/FluidAudio, Apache-2.0).
//
// This is not upstream's manifest. The remote 49 MB `NemoTextProcessing` binary target,
// the CLI executable and the test target are all removed; only the `FluidAudio` library
// and its two C wrapper targets remain. VENDORING.md records exactly what was taken out
// and why, and what the app loses by it (inverse text normalization). The source is
// unmodified: it already gates every NeMo call behind `#if canImport(CNemoTextProcessing)`,
// so with the binary target absent it compiles in the documented degraded mode
// (`TextNormalizer.isNativeAvailable == false`) and passes text through unchanged.
let package = Package(
  name: "FluidAudio",
  platforms: [
    .macOS(.v14),
    .iOS(.v17),
  ],
  products: [
    .library(
      name: "FluidAudio",
      targets: ["FluidAudio"],
    )
  ],
  dependencies: [],
  targets: [
    .target(
      name: "FluidAudio",
      dependencies: [
        "FastClusterWrapper",
        "MachTaskSelfWrapper",
      ],
      path: "Sources/FluidAudio",
      // The app only transcribes. Text-to-speech is left out of the build, except the three files of
      // names that `ModelNames.swift` uses.
      exclude: [
        "ASR/Parakeet/Unified/benchmark.md",
        "TTS/G2P",
        "TTS/Inflect/Assets",
        "TTS/Inflect/InflectError.swift",
        "TTS/Inflect/InflectManager.swift",
        "TTS/Inflect/InflectSymbols.swift",
        "TTS/Inflect/Pipeline",
        "TTS/KokoroAne",
        "TTS/LuxTts",
        "TTS/NeuTts",
        "TTS/PocketTTS/Assets",
        "TTS/PocketTTS/Pipeline",
        "TTS/PocketTTS/PocketTTSError.swift",
        "TTS/PocketTTS/PocketTtsComputeUnits.swift",
        "TTS/PocketTTS/PocketTtsManager.swift",
        "TTS/PocketTTS/Tokenizer",
        "TTS/SSML",
        "TTS/Shared",
        "TTS/StyleTTS2",
        "TTS/Supertonic3",
        "TTS/TtsBackend.swift",
        "TTS/TtsConstants.swift",
      ],
    ),
    .target(
      name: "FastClusterWrapper",
      path: "Sources/FastClusterWrapper",
      publicHeadersPath: "include",
    ),
    .target(
      name: "MachTaskSelfWrapper",
      path: "Sources/MachTaskSelfWrapper",
      publicHeadersPath: "include",
    ),
  ],
  cxxLanguageStandard: .cxx17,
)
