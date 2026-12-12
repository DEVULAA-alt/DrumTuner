# DrumTuner

A native, offline, high-precision iOS acoustic drum tuner built with **Swift 5.10**, **SwiftUI (iOS 17+)**, **AVFoundation**, and **Accelerate (`vDSP`)** — with zero third-party dependencies.

## Highlights

- **Measurement-Mode Audio (`AVAudioSession.Mode.measurement`)**: Disables iOS AGC, dynamic range compression, and voice high-pass filtering for accurate low-tom and kick readings at 48 kHz with ~5.3 ms I/O buffers.
- **Drum-Specific DSP Engine (`DrumDSPEngine`)**:
  - 5 ms RMS onset detector with adjustable Noise Gate, hysteresis, 250 ms refractory debounce, and `|x| > 0.98` clipping warning.
  - Configurable post-attack transient skip (default `35 ms`) to discard broadband stick-impact noise.
  - DC removal, 4-term Blackman-Harris windowing, zero-padded **65,536-point real FFT** (`vDSP_fft_zrip`, `~0.73 Hz/bin`), and parabolic interpolation (`~0.1–0.2 Hz` resolution).
  - **Center Mode** (lowest significant fundamental `f01` within `-12 dB` of band peak), **Edge / Lug Mode** (`90–480 Hz` primary `(1,1)` overtone), and **Filter Lock** (`±15%` bandpass window).
- **3-Tab Ergonomic Dark UI**:
  - **Tuner**: Oversized frequency readout legible from 1 m away, note + cents, `Canvas` tuning needle, `Ref / Delta (Δ)` mode, `Filter Lock`, 60 FPS `Canvas` live FFT spectrum, VU meter, and Noise Gate slider.
  - **Lug Map**: Interactive 4/6/8/10/12-lug circular drumhead diagram with Star Pattern crisscross tensioning guide, auto-advance, and color-coded tighten/loosen arrows.
  - **Kits & Calculator**: Built-in Pop, Rock, Jazz, Funk, and Metal presets, Resonance Calculator (Short/Dry, Medium/Pop, Open/Max), custom kit JSON persistence, and click-free `AVAudioSourceNode` sine tone generator.

## Automated Unsigned `.ipa` Build

Pushing to `main` (or triggering the **Build Unsigned DrumTuner IPA** workflow manually) runs on `macos-latest`:
1. Installs `xcodegen` and generates `DrumTuner.xcodeproj` from `project.yml`.
2. Runs `DrumDSPEngineTests` on an iOS Simulator.
3. Builds an unsigned Release `.app` for `iphoneos`, packages `Payload/DrumTuner.app` into `DrumTuner.ipa`, and uploads it as a downloadable GitHub Actions artifact.
