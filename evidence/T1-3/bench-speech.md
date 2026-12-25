| Metric | Kokoro folded | Kokoro base | Parakeet Ultra |
| --- | --- | --- | --- |
| Load average | { 4.23 5.80 5.70 } | { 4.23 5.80 5.70 } | { 4.23 5.80 5.70 } |
| Load time (ms) | 2388.7 | 1179.4 | 223.0 |
| Memory footprint (MB) | 322.9 | 381.1 | 86.0 |
| Disk size (MB) | 1357.5 | 257.5 | 632.2 |
| Required asset entries | 37 | 22 | 5 |
| First sound en1 (en, 174 chars, limit 400 ms, median of 9) | 72.5 ms (pass) | 110.1 ms (pass) | - |
| First sound en2 (en, 165 chars, limit 400 ms, median of 9) | 69.9 ms (pass) | 100.5 ms (pass) | - |
| First sound en3 (en, 117 chars, limit 150 ms, median of 9) | 53.8 ms (pass) | 80.5 ms (pass) | - |
| First sound en4 (en, 104 chars, limit 150 ms, median of 9) | 79.0 ms (pass) | 110.8 ms (pass) | - |
| First sound es1 (es, 159 chars, limit 400 ms, median of 9) | 70.8 ms (pass) | 102.5 ms (pass) | - |
| First sound es2 (es, 172 chars, limit 400 ms, median of 9) | 69.1 ms (pass) | 104.5 ms (pass) | - |
| First sound es3 (es, 114 chars, limit 150 ms, median of 9) | 58.9 ms (pass) | 81.2 ms (pass) | - |
| First sound es4 (es, 132 chars, limit 400 ms, median of 9) | 78.8 ms (pass) | 118.5 ms (pass) | - |
| Synthesis speed (aggregate x realtime) | 49.6x | 34.4x | - |
| Word ranges valid (folded + base) | 0 invalid | 0 invalid | - |
| German refused as unsupportedLanguage | True | True | - |
| Parakeet median clip time (ms) | - | - | 51.8 |
| Parakeet p95 clip time (ms, limit 250) | - | - | 110.4 (pass) |
| WER en (recorded 8.02, limit +0.5) | - | - | 8.17 (+0.15, pass) |
| WER es (recorded 3.24, limit +0.5) | - | - | 3.24 (+0.00, pass) |
| WER de (recorded 4.60, limit +0.5) | - | - | 4.60 (+0.00, pass) |
| Raw timing comparison vs Parakeet (not a reference: Parakeet starts fall on 80 ms steps and run early; matched words, start MAE/median, end MAE/median ms) | - | - | 206/209 matched, 134.7/125.0 start, 93.7/80.0 end |
| Common required files | base/KokoroAlbert.mlmodelc, base/KokoroNoise_v2.mlmodelc, base/KokoroPostAlbert.mlmodelc, base/KokoroProsody_v2.mlmodelc, base/KokoroTail_v2.mlmodelc, base/KokoroVocoder.mlmodelc, base/KokoroVocoder_v2.mlmodelc, en/base-index-v3.json, en/manifest.json, en/vocab.json, en/vocoder-v2-index-v3.json, fast/KokoroAlbert_128.mlmodelc, fast/KokoroAlbert_32.mlmodelc, fast/KokoroAlbert_64.mlmodelc, kokoro/G2PDecoder.mlmodelc, kokoro/G2PEncoder.mlmodelc, kokoro/es_lexicon_cache.json, kokoro/g2p_vocab.json, kokoro/us_lexicon_cache.json, voices/af_heart.bin, voices/ef_dora.bin, voices/em_alex.bin | base/KokoroAlbert.mlmodelc, base/KokoroNoise_v2.mlmodelc, base/KokoroPostAlbert.mlmodelc, base/KokoroProsody_v2.mlmodelc, base/KokoroTail_v2.mlmodelc, base/KokoroVocoder.mlmodelc, base/KokoroVocoder_v2.mlmodelc, en/base-index-v3.json, en/manifest.json, en/vocab.json, en/vocoder-v2-index-v3.json, fast/KokoroAlbert_128.mlmodelc, fast/KokoroAlbert_32.mlmodelc, fast/KokoroAlbert_64.mlmodelc, kokoro/G2PDecoder.mlmodelc, kokoro/G2PEncoder.mlmodelc, kokoro/es_lexicon_cache.json, kokoro/g2p_vocab.json, kokoro/us_lexicon_cache.json, voices/af_heart.bin, voices/ef_dora.bin, voices/em_alex.bin | Preprocessor.mlmodelc, Encoder.mlmodelc, Decoder.mlmodelc, JointDecisionv3.mlmodelc, parakeet_vocab.json |
| Files needed only with folded generator | decoder/KokoroDecoderPre_100.mlmodelc, decoder/KokoroDecoderPre_120.mlmodelc, decoder/KokoroDecoderPre_140.mlmodelc, decoder/KokoroDecoderPre_160.mlmodelc, decoder/KokoroDecoderPre_180.mlmodelc, decoder/KokoroDecoderPre_200.mlmodelc, decoder/KokoroDecoderPre_240.mlmodelc, fast/native-source.json, fold/KokoroGeneratorFold_100.mlmodelc, fold/KokoroGeneratorFold_120.mlmodelc, fold/KokoroGeneratorFold_140.mlmodelc, fold/KokoroGeneratorFold_160.mlmodelc, fold/KokoroGeneratorFold_180.mlmodelc, fold/KokoroGeneratorFold_200.mlmodelc, fold/KokoroGeneratorFold_240.mlmodelc | - | - |
| Files needed only without folded generator | - | none | - |
