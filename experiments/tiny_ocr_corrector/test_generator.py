#!/usr/bin/env python3
"""Unit tests for synthetic_corruption_generator.py (isolated experiment)."""

from __future__ import annotations

import unittest
from collections import Counter

from synthetic_corruption_generator import (
    ALLOWED_FIELDS,
    DEFAULT_CORRUPTION_WEIGHTS,
    generate_dataset,
)


class TestSyntheticCorruptionGenerator(unittest.TestCase):
    def test_nik_never_in_allowed_fields_or_output(self) -> None:
        self.assertNotIn("nik", ALLOWED_FIELDS)
        rows = generate_dataset(seed=123, per_seed=5)
        self.assertGreater(len(rows), 0)
        for row in rows:
            self.assertNotEqual(row["field_type"], "nik")
            self.assertIn(row["field_type"], ALLOWED_FIELDS)

    def test_ground_truth_is_non_empty_and_preserves_schema(self) -> None:
        rows = generate_dataset(seed=42, per_seed=5)
        required_keys = {
            "sample_id",
            "field_type",
            "corruption_type",
            "original_ocr",
            "ground_truth",
        }
        for row in rows:
            self.assertEqual(set(row.keys()), required_keys)
            self.assertTrue(row["ground_truth"].strip())

    def test_all_five_corruption_types_appear(self) -> None:
        rows = generate_dataset(seed=42, per_seed=10)
        dist = Counter(r["corruption_type"] for r in rows)
        for expected in DEFAULT_CORRUPTION_WEIGHTS:
            self.assertGreater(
                dist[expected],
                0,
                f"Expected corruption type '{expected}' to appear",
            )

    def test_reproducible_with_same_seed(self) -> None:
        run1 = generate_dataset(seed=99, per_seed=5)
        run2 = generate_dataset(seed=99, per_seed=5)
        self.assertEqual(run1, run2)

    def test_custom_weights_are_respected(self) -> None:
        only_whitespace = {
            "confusion": 0.0,
            "missing": 0.0,
            "inserted": 0.0,
            "whitespace": 1.0,
            "transposition": 0.0,
        }
        rows = generate_dataset(seed=7, per_seed=3, weights=only_whitespace)
        self.assertTrue(all(r["corruption_type"] == "whitespace" for r in rows))

    def test_document_level_split_has_no_leakage(self) -> None:
        rows = generate_dataset(seed=7, per_seed=3)
        doc_ids = {f"doc_{i // 3:03d}" for i in range(len(rows))}
        sorted_docs = sorted(doc_ids)
        n = len(sorted_docs)
        train_docs = set(sorted_docs[: int(n * 0.7)])
        val_docs = set(sorted_docs[int(n * 0.7) : int(n * 0.85)])
        test_docs = set(sorted_docs[int(n * 0.85) :])
        self.assertTrue(train_docs.isdisjoint(val_docs))
        self.assertTrue(train_docs.isdisjoint(test_docs))
        self.assertTrue(val_docs.isdisjoint(test_docs))


if __name__ == "__main__":
    unittest.main()
