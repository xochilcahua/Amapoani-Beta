# Third-party software and models

Amapoani's source is licensed under Apache 2.0. Each dependency and model keeps its upstream license. The version 1 beta includes app source, icons and locally synthesized Kokoro audition clips. The disk image includes the app and its MIT-licensed Whisper runtime. Amapoani downloads Sherpa-ONNX, ONNX Runtime and model weights during speech setup. Local development builds can bundle the runtime from the bootstrap.

## Version 2.0

| Component | License and source |
| --- | --- |
| Parakeet Ultra (dictation) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). [Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra) by Moondream, based on [parakeet-tdt-0.6b-v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by NVIDIA. Converted to Core ML by [FluidInference](https://huggingface.co/FluidInference/parakeet-ultra-coreml). Amapoani uses the converted files unchanged. |
| Kokoro-82M (reading) | Apache 2.0. [Model card and credits](https://huggingface.co/hexgrad/Kokoro-82M) by Hexgrad. Converted to Core ML by [FluidInference](https://huggingface.co/FluidInference/kokoro-82m-coreml). |
| FluidAudio 0.18.8 | Apache 2.0. [Source](https://github.com/FluidInference/FluidAudio) and [notices for the parts it includes](https://github.com/FluidInference/FluidAudio/tree/v0.18.8/ThirdPartyLicenses). |

The app downloads the models from Hugging Face. They are not part of this repository.

## Version 1

| Component | License and source |
| --- | --- |
| OpenAI Whisper checkpoints | MIT. [Upstream model and license](https://github.com/openai/whisper#license). The app downloads converted checkpoints from the [whisper.cpp model repository](https://huggingface.co/ggerganov/whisper.cpp). |
| whisper.cpp and ggml | MIT. [Pinned whisper.cpp license](https://github.com/ggml-org/whisper.cpp/blob/v1.9.5/LICENSE). |
| Kokoro-82M weights and voices | Apache 2.0. [Hexgrad model card and training-data credits](https://huggingface.co/hexgrad/Kokoro-82M). The app obtains its model pack from [Sherpa-ONNX](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models). The bundled preview clips were synthesized with Kokoro. |
| Sherpa-ONNX | Apache 2.0. [Pinned license](https://github.com/k2-fsa/sherpa-onnx/blob/v1.13.8/LICENSE). |
| ONNX Runtime | MIT. [License and third-party notices](https://github.com/microsoft/onnxruntime). |
| eSpeak NG | GPL-3.0-or-later. Sherpa-ONNX's pronunciation support and model data may include eSpeak NG components. [Upstream source and license](https://github.com/espeak-ng/espeak-ng). |
| Rust dependencies | See the exact versions in [Cargo.lock](core/Cargo.lock) and the upstream crate licenses. |

Keep third-party notices with any redistributed build. Review the licenses and corresponding-source obligations of the exact runtime and data included before distributing a compiled app bundle.
