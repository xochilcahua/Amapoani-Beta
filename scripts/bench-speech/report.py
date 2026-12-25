import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import wer

RECORDED = {"en": 8.02, "es": 3.24, "de": 4.60}
LIMIT_SHORT = 150.0
LIMIT_LONG = 400.0
LIMIT_P95 = 250.0
LIMIT_WER_DELTA = 0.5


def fmt(value, digits=1):
    return f"{value:.{digits}f}"


def median(values):
    values = sorted(values)
    if not values:
        return 0.0
    if len(values) % 2:
        return values[len(values) // 2]
    return (values[len(values) // 2 - 1] + values[len(values) // 2]) / 2


def main():
    folded_path, base_path, parakeet_path, accuracy_path, loadavg, out_path = sys.argv[1:7]
    texts = json.load(open(Path(__file__).resolve().parent / "texts.json"))["listen"]
    folded = json.load(open(folded_path))
    base = json.load(open(base_path))
    parakeet = json.load(open(parakeet_path))
    accuracy = json.load(open(accuracy_path))
    wer_result = wer.score_items(parakeet["items"])
    load_value = loadavg.strip()

    rows = []
    rows.append(("Load average", load_value, load_value, load_value))
    rows.append(("Load time (ms)", fmt(folded["load_ms"]), fmt(base["load_ms"]), fmt(parakeet["load_ms"])))
    rows.append(("Memory footprint (MB)", fmt(folded["footprint_mb"]), fmt(base["footprint_mb"]), fmt(parakeet["footprint_mb"])))
    rows.append(("Disk size (MB)", fmt(folded["disk_mb"]), fmt(base["disk_mb"]), fmt(parakeet["disk_mb"])))
    folded_files = set(folded["required_files"])
    base_files = set(base["required_files"])
    rows.append(("Required asset entries", str(len(folded_files)), str(len(base_files)), "5"))

    passage_order = sorted(k for k, v in texts.items() if v[0] != "de")
    for key in passage_order:
        text, lang = texts[key][1], texts[key][0]
        limit = LIMIT_SHORT if len(text) <= 130 else LIMIT_LONG
        f = folded["passages"].get(key, {})
        b = base["passages"].get(key, {})
        f_first = f.get("first_ms", 0.0)
        b_first = b.get("first_ms", 0.0)
        f_ok = "pass" if f_first <= limit else "FAIL"
        b_ok = "pass" if b_first <= limit else "FAIL"
        rows.append((
            f"First sound {key} ({lang}, {len(text)} chars, limit {int(limit)} ms, median of 9)",
            f"{fmt(f_first)} ms ({f_ok})",
            f"{fmt(b_first)} ms ({b_ok})",
            "-",
        ))
    folded_total = sum(folded["passages"][k]["total_ms"] for k in passage_order)
    folded_audio = sum(folded["passages"][k]["audio_s"] for k in passage_order)
    base_total = sum(base["passages"][k]["total_ms"] for k in passage_order)
    base_audio = sum(base["passages"][k]["audio_s"] for k in passage_order)
    rtf_folded = folded_audio * 1000.0 / max(1.0, folded_total)
    rtf_base = base_audio * 1000.0 / max(1.0, base_total)
    rows.append(("Synthesis speed (aggregate x realtime)", f"{fmt(rtf_folded)}x", f"{fmt(rtf_base)}x", "-"))
    invalid = sum(v.get("invalid_words", 0) for v in folded["passages"].values()) + sum(
        v.get("invalid_words", 0) for v in base["passages"].values()
    )
    rows.append(("Word ranges valid (folded + base)", f"{invalid} invalid", f"{invalid} invalid", "-"))
    german_refused = (
        folded["passages"].get("de1", {}).get("unsupported") is True
        and base["passages"].get("de1", {}).get("unsupported") is True
    )
    rows.append(("German refused as unsupportedLanguage", str(german_refused), str(german_refused), "-"))
    rows.append(("Parakeet median clip time (ms)", "-", "-", fmt(parakeet["median_ms"])))
    p95 = parakeet["p95_ms"]
    rows.append((f"Parakeet p95 clip time (ms, limit {int(LIMIT_P95)})", "-", "-", f"{fmt(p95)} ({'pass' if p95 <= LIMIT_P95 else 'FAIL'})"))
    for lang in ("en", "es", "de"):
        if lang not in wer_result:
            continue
        value = wer_result[lang]["wer"]
        delta = value - RECORDED[lang]
        ok = delta <= LIMIT_WER_DELTA
        rows.append((
            f"WER {lang} (recorded {RECORDED[lang]:.2f}, limit +{LIMIT_WER_DELTA:.1f})",
            "-",
            "-",
            f"{fmt(value, 2)} ({'+' if delta >= 0 else ''}{fmt(delta, 2)}, {'pass' if ok else 'FAIL'})",
        ))
    rows.append((
        "Raw timing comparison vs Parakeet (not a reference: Parakeet starts fall on 80 ms steps and run early; matched words, start MAE/median, end MAE/median ms)",
        "-",
        "-",
        f"{accuracy['matched_words']}/{accuracy['tts_words']} matched, "
        f"{fmt(accuracy['start_mae_ms'])}/{fmt(accuracy['start_median_ms'])} start, "
        f"{fmt(accuracy['end_mae_ms'])}/{fmt(accuracy['end_median_ms'])} end",
    ))
    def short(path):
        parts = Path(path).parts
        return "/".join(parts[-2:]) if len(parts) >= 2 else parts[-1]

    common = sorted(short(p) for p in (folded_files & base_files))
    folded_only = sorted(short(p) for p in (folded_files - base_files))
    base_only = sorted(short(p) for p in (base_files - folded_files))
    rows.append(("Common required files", ", ".join(common) if common else "none", ", ".join(common) if common else "none", "Preprocessor.mlmodelc, Encoder.mlmodelc, Decoder.mlmodelc, JointDecisionv3.mlmodelc, parakeet_vocab.json"))
    rows.append((
        "Files needed only with folded generator",
        ", ".join(folded_only) if folded_only else "none",
        "-",
        "-",
    ))
    rows.append((
        "Files needed only without folded generator",
        "-",
        ", ".join(base_only) if base_only else "none",
        "-",
    ))

    lines = [
        "| Metric | Kokoro folded | Kokoro base | Parakeet Ultra |",
        "| --- | --- | --- | --- |",
    ]
    for metric, folded_cell, base_cell, parakeet_cell in rows:
        lines.append(f"| {metric} | {folded_cell} | {base_cell} | {parakeet_cell} |")
    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    Path(out_path).write_text("\n".join(lines) + "\n")
    print("\n".join(lines))


if __name__ == "__main__":
    main()
