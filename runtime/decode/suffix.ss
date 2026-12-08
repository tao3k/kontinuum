;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-1 Zero-Cost Suffix / N-Gram Prompt + History + Generation Drafter
;;; (`runtime/decode/suffix.ss`).
;;;
;;; Thin domain facade backed directly by top-level Yuanxu `Std.Algorithms`
;;; `:tao3k/kontinuum/std/algorithms/suffix-automaton` (`SuffixTreeDrafter.`),
;;; preserving 100% export compatibility with unboxed `s32vector` storage and
;;; zero-allocation hot-path proposals.

(import :tao3k/kontinuum/std/algorithms/suffix-automaton)

(export
  make-suffix-drafter
  suffix-drafter?
  suffix-drafter-reset!
  suffix-drafter-ingest!
  suffix-drafter-ingest-list!
  suffix-drafter-propose-into!
  suffix-drafter-propose
  suffix-drafter-propose-tree
  suffix-drafter-size
  SuffixTreeDrafter.)
