#!/usr/bin/env python3
"""Synthetic Indonesian KTP OCR corruption generator (isolated prototype).

Generates anonymized (original_ocr, ground_truth, field_type, corruption_type,
sample_id) pairs for the 15 allowed KTP fields using weighted random corruption.

SECURITY:
- `nik` is explicitly excluded and NEVER included as a correction target.
- Uses only synthetic/anonymized placeholder values (no real PII).
"""

from __future__ import annotations

import json
import random
from collections import Counter
from pathlib import Path
from typing import Callable, Dict, List, Optional, Tuple

ALLOWED_FIELDS = [
    "name",
    "placeBirth",
    "birthDay",
    "gender",
    "address",
    "rt",
    "rw",
    "province",
    "city",
    "district",
    "subDistrict",
    "religion",
    "marital",
    "occupation",
    "nationality",
]

CONFUSION_MAP: Dict[str, str] = {
    "O": "0",
    "0": "O",
    "I": "1",
    "1": "I",
    "S": "5",
    "5": "S",
    "B": "8",
    "8": "B",
    "Z": "2",
    "2": "Z",
}

# Configurable relative weights for the 5 corruption categories.
DEFAULT_CORRUPTION_WEIGHTS: Dict[str, float] = {
    "confusion": 0.35,
    "missing": 0.20,
    "inserted": 0.15,
    "whitespace": 0.15,
    "transposition": 0.15,
}

SYNTHETIC_SEEDS: List[Tuple[str, str]] = [
    ("name", "BUDI SANTOSO"),
    ("name", "SITI AMINAH"),
    ("placeBirth", "YOGYAKARTA"),
    ("birthDay", "14-01-1990"),
    ("gender", "LAKI-LAKI"),
    ("address", "JL. MERDEKA NO. 10"),
    ("rt", "001"),
    ("rw", "002"),
    ("province", "JAWA BARAT"),
    ("city", "KOTA BANDUNG"),
    ("district", "COBLONG"),
    ("subDistrict", "DAGO"),
    ("religion", "ISLAM"),
    ("marital", "BELUM KAWIN"),
    ("occupation", "KARYAWAN SWASTA"),
    ("nationality", "WNI"),
]


def _corrupt_confusion(text: str, rng: random.Random) -> Tuple[str, str]:
    indices = [i for i, ch in enumerate(text) if ch in CONFUSION_MAP]
    if not indices:
        return text, "none"
    idx = rng.choice(indices)
    src = text[idx]
    dst = CONFUSION_MAP[src]
    return text[:idx] + dst + text[idx + 1 :], "confusion"


def _corrupt_missing(text: str, rng: random.Random) -> Tuple[str, str]:
    if len(text) <= 2:
        return text, "none"
    idx = rng.randrange(len(text))
    return text[:idx] + text[idx + 1 :], "missing"


def _corrupt_inserted(text: str, rng: random.Random) -> Tuple[str, str]:
    idx = rng.randrange(len(text) + 1)
    ch = rng.choice(["I", "l", ".", ",", "1"])
    return text[:idx] + ch + text[idx:], "inserted"


def _corrupt_whitespace(text: str, rng: random.Random) -> Tuple[str, str]:
    if " " in text:
        if rng.random() < 0.5:
            return text.replace(" ", "", 1), "whitespace"
        return text.replace(" ", "  ", 1), "whitespace"
    if len(text) >= 4:
        mid = len(text) // 2
        return text[:mid] + " " + text[mid:], "whitespace"
    return f" {text} ", "whitespace"


def _corrupt_transposition(text: str, rng: random.Random) -> Tuple[str, str]:
    if len(text) < 3:
        return text, "none"
    idx = rng.randrange(len(text) - 1)
    chars = list(text)
    chars[idx], chars[idx + 1] = chars[idx + 1], chars[idx]
    return "".join(chars), "transposition"


_CORRUPTION_FNS: Dict[str, Callable[[str, random.Random], Tuple[str, str]]] = {
    "confusion": _corrupt_confusion,
    "missing": _corrupt_missing,
    "inserted": _corrupt_inserted,
    "whitespace": _corrupt_whitespace,
    "transposition": _corrupt_transposition,
}


def generate_dataset(
    seed: int = 42,
    per_seed: int = 5,
    weights: Optional[Dict[str, float]] = None,
) -> List[Dict[str, str]]:
    """Generates anonymized synthetic OCR pairs with weighted random corruption.

    Each generated sample applies exactly ONE corruption operation so samples
    are never over-corrupted.
    """
    active_weights = weights if weights is not None else DEFAULT_CORRUPTION_WEIGHTS
    categories = [k for k in _CORRUPTION_FNS if active_weights.get(k, 0.0) > 0]
    weight_values = [active_weights[k] for k in categories]
    if not categories:
        raise ValueError("At least one corruption category must have weight > 0.")

    rng = random.Random(seed)
    rows: List[Dict[str, str]] = []
    counter = 1

    for field_type, ground_truth in SYNTHETIC_SEEDS:
        assert field_type in ALLOWED_FIELDS and field_type != "nik"
        for _ in range(per_seed):
            chosen = rng.choices(categories, weights=weight_values, k=1)[0]
            corrupted, ctype = _CORRUPTION_FNS[chosen](ground_truth, rng)
            if ctype == "none":
                # Single fallback to missing/inserted so sample stays realistic
                corrupted, ctype = _corrupt_missing(ground_truth, rng)
                if ctype == "none":
                    continue
            rows.append(
                {
                    "sample_id": f"syn_ktp_{counter:04d}",
                    "field_type": field_type,
                    "corruption_type": ctype,
                    "original_ocr": corrupted,
                    "ground_truth": ground_truth,
                }
            )
            counter += 1
    return rows


def main() -> None:
    out_path = Path(__file__).parent / "sample_dataset.jsonl"
    rows = generate_dataset(seed=42, per_seed=5)
    with out_path.open("w", encoding="utf-8") as f:
        for row in rows:
            f.write(json.dumps(row, ensure_ascii=False) + "\n")
    dist = Counter(r["corruption_type"] for r in rows)
    print(f"Generated {len(rows)} anonymized synthetic samples -> {out_path}")
    for ctype in sorted(dist):
        pct = (dist[ctype] / len(rows)) * 100
        print(f"  {ctype}: {dist[ctype]} ({pct:.1f}%)")


if __name__ == "__main__":
    main()
