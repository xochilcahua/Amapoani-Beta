# Amapoani

Amapoani reads text aloud and types what you say, on your Mac, without sending anything to a server. It is a small capsule you control with the keyboard, for **Apple Silicon Macs with macOS 15 or later**.

- **Read aloud:** select text in any app and press **Control–S**. English and Spanish, with the language chosen per sentence.
- **Dictate:** press **Control–D**, speak, and press it again. The text goes into the app where you started. English, Spanish, German and 22 other European languages.
- **Draft:** **Control–T** opens the capsule to follow the reading or edit a draft.
- **Your words:** skip symbols and phrases when reading, and replace words when dictating.

Reading uses [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) and dictation uses [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra), both through [FluidAudio](https://github.com/FluidInference/FluidAudio) on the Apple Neural Engine. The app downloads them once, about 850 MB, and works offline afterwards.

## Start

- [Install and set up](docs/setup.md)
- [Using Amapoani](docs/guide.md), with all shortcuts
- [Microphone key](docs/microphone-key.md)
- [Build and test](docs/build.md)

## For developers

| Document | Purpose |
| --- | --- |
| [AGENTS.md](AGENTS.md) | Rules, layout and checks |
| [GLOSSARY.md](GLOSSARY.md) | The words used in the code |
| [docs/adr/](docs/adr/) | Decisions and their reasons |
| [docs/audits/](docs/audits/) | Code audits with open findings |
| [docs/roadmap.md](docs/roadmap.md) | How version 2.0 was built |

`Sources/` is version 2.0. The folders `app/`, `core/` and `speech/` hold version 1 and are not part of the build. Plans for later updates are in the [issues](https://github.com/xochilcahua/Amapoani-Beta/issues).

## License

[Apache 2.0](LICENSE) covers the source code. The Amapoani name and artwork are reserved under [BRAND.md](BRAND.md). Libraries and models keep their own licenses ([THIRD_PARTY.md](THIRD_PARTY.md)). Model files are never part of this repository.
