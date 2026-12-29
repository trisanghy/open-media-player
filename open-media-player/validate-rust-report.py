#!/usr/bin/env python3
"""Reject missing or incomplete OMP Rust A/B evidence, not valid Swift decisions."""
import json
import math
import sys

MODULES = set("search hls extinf extension batch similarity lrc index dedup group m3u subtitle".split())
DECISIONS = {"ENABLE", "SWIFT_NO_MATERIAL_GAIN", "SWIFT_PARITY_FAIL"}


def validate(report):
    if report.get("status") != "AB_COMPLETE" or report.get("fixture") != "omp-native-hybrid-v4" or report.get("rounds") != 7:
        raise ValueError("missing completed v4 seven-round benchmark")
    modules = report.get("modules")
    if not isinstance(modules, dict) or set(modules) != MODULES:
        raise ValueError("missing or unexpected benchmark modules")
    for name, item in modules.items():
        if not isinstance(item, dict) or item.get("decision") not in DECISIONS or type(item.get("pairs")) is not int or item["pairs"] <= 0:
            raise ValueError(f"{name}: invalid decision or pair count")
        if item["decision"] == "SWIFT_PARITY_FAIL":
            continue  # Explicit safe per-module rejection, not a missing benchmark.
        if item.get("rounds") != 7 or type(item.get("wins")) is not int or not 0 <= item["wins"] <= 7:
            raise ValueError(f"{name}: invalid rounds/wins")
        for key in ("swiftSamplesMs", "rustSamplesMs"):
            samples = item.get(key)
            if not isinstance(samples, list) or len(samples) != 7 or not all(type(v) in (int, float) and math.isfinite(v) and v >= 0 for v in samples):
                raise ValueError(f"{name}: missing or invalid samples ({key})")
        for key in ("swiftMedianMs", "rustMedianMs", "swiftMaxMs", "rustMaxMs", "ratio"):
            v = item.get(key)
            if type(v) not in (int, float) or not math.isfinite(v) or v < 0:
                raise ValueError(f"{name}: invalid {key}")
        eligible = item["swiftMedianMs"] >= 1 and item["ratio"] <= 0.90 and item["rustMaxMs"] <= item["swiftMaxMs"] * 1.05 and item["wins"] >= 5
        if (item["decision"] == "ENABLE") != eligible:
            raise ValueError(f"{name}: decision disagrees with A/B policy")


def main():
    try:
        with open(sys.argv[1], encoding="utf-8") as f:
            validate(json.load(f))
    except (OSError, ValueError, TypeError, AttributeError, IndexError) as exc:
        print(f"OMP_RUST_REPORT_INVALID: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
