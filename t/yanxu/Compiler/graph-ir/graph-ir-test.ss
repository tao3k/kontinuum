;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export graph-ir-test)

(def graph-ir-test
  (test-suite "Compiler.graph-ir"
    (test-case "Local incremental graph repair preserves unaffected nodes and matches cold compilation 100%"
      (let* ((mod (.get Compiler graph-ir))
             ;; 32-layer Transformer decode graph: 32*7 + 4 = 228 typed IR nodes
             (g ((.get mod make-transformer-decode-graph) 32)))
        (check ((.get mod graph-node-count) g) => 228)
        (check ((.get mod graph-generation) g) => 1)

        ;; Regime change 1: KV tier shifts (HBM -> DRAM) -> ONLY 32 Attention nodes dirty!
        ;; 196 / 228 = 85% of compiled graph preserved untouched.
        (let ((r1 ((.get mod graph-incremental-repair!) g 'kv-tier 1)))
          (check ((.get mod graph-repair-report-total-nodes) r1) => 228)
          (check ((.get mod graph-repair-report-dirty-nodes) r1) => 32)
          (check ((.get mod graph-repair-report-preserved-nodes) r1) => 196)
          (check (>= ((.get mod graph-repair-report-reused-ratio-pct) r1) 85) => #t)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r1) => #t))

        ;; Regime change 2: Vocabulary expands to 151,936 -> ONLY 3 nodes dirty (embed, lm-head, mask)!
        ;; 225 / 228 = 98% of compiled graph preserved untouched.
        (let ((r2 ((.get mod graph-incremental-repair!) g 'vocab-size 151936)))
          (check ((.get mod graph-repair-report-dirty-nodes) r2) => 3)
          (check ((.get mod graph-repair-report-preserved-nodes) r2) => 225)
          (check (>= ((.get mod graph-repair-report-reused-ratio-pct) r2) 98) => #t)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r2) => #t))

        ;; Regime change 3: Batch size scales (1 -> 32) -> Embed, RMSNorm, RoPE, VocabMask untouched!
        (let ((r3 ((.get mod graph-incremental-repair!) g 'batch-size 32)))
          (check ((.get mod graph-repair-report-dirty-nodes) r3) => 129)
          (check ((.get mod graph-repair-report-preserved-nodes) r3) => 99)
          (check ((.get mod graph-repair-report-equivalent-to-cold?) r3) => #t))))))
