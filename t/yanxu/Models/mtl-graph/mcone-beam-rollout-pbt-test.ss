;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Property-Based Tests for Wide-Forest Direct `M-Cone` Promotion &
;;; Multi-Round Certified Beam-Tree Rollout Lean 4 Proof-Frame Digest Chaining
;;; (`models/mtl-graph/mcone-beam-rollout.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/models/mtl-graph/mcone-tree-promotion
        :tao3k/kontinuum/models/mtl-graph/mcone-beam-rollout)

(export mcone-beam-rollout-pbt-test)

(def mcone-beam-rollout-pbt-test
  (test-suite "mcone-beam-rollout-pbt-test"

    (test-case "Lean 4 FormalProofKernelCap FFI chains distinct cryptographic 128-bit digests across rollout rounds"
      (dock-formal-proof-kernel-capability!)
      ;; Round 0: 3 branches, max_chunk_nodes = 7 <= 8 (Hybrid GDN), pos 23 -> 26
      (let-values (((ok0 cm0 d0)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 0 23 3 26 0 2 +mcone-beam-genesis-digest+)))
        (check ok0 => #t)
        (check cm0 => +mcone-beam-round-cert-mask+)
        (check (fx> (string-length d0) 16) => #t)
        ;; Round 1 chained onto d0: 6 branches, max_chunk_nodes = 7 <= 8, pos 26 -> 29
        (let-values (((ok1 cm1 d1)
                      (mtl-graph-certify-beam-rollout-round
                        1 6 7 #t 0 26 3 29 0 4 d0)))
          (check ok1 => #t)
          (check cm1 => +mcone-beam-round-cert-mask+)
          (check (fx> (string-length d1) 16) => #t)
          (check (not (string=? d0 d1)) => #t)
          ;; Determinism: re-running exact same inputs produces bit-identical digest
          (let-values (((ok1b cm1b d1b)
                        (mtl-graph-certify-beam-rollout-round
                          1 6 7 #t 0 26 3 29 0 4 d0)))
            (check ok1b => #t)
            (check cm1b => +mcone-beam-round-cert-mask+)
            (check d1b => d1))
          ;; Different prev-digest changes chained digest (tamper evident)
          (let-values (((ok1c _cm1c d1c)
                        (mtl-graph-certify-beam-rollout-round
                          1 6 7 #t 0 26 3 29 0 4 "tampered-prev-digest")))
            (check ok1c => #t)
            (check (not (string=? d1 d1c)) => #t)))))

    (test-case "Lean 4 round proof-frame rejects every adversarial invariant violation fail-closed"
      (dock-formal-proof-kernel-capability!)
      ;; 1. Exceeds Hybrid-GDN chunk cap (9 > 8)
      (let-values (((ok? cm dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 4 9 #t 0 23 3 26 0 1 +mcone-beam-genesis-digest+)))
        (check ok? => #f) (check cm => 0) (check dig => ""))
      ;; Pure attention allows 13 <= 16
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 6 13 #f 0 23 3 26 0 1 +mcone-beam-genesis-digest+)))
        (check ok? => #t) (check cm => +mcone-beam-round-cert-mask+))
      ;; 2. Non-zero cross-branch sibling leakage
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 1 23 3 26 0 1 +mcone-beam-genesis-digest+)))
        (check ok? => #f) (check cm => 0))
      ;; 3. Non-monotonic position mismatch (post != pre + committed_len)
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 0 23 3 27 0 1 +mcone-beam-genesis-digest+)))
        (check ok? => #f) (check cm => 0))
      ;; 4. Stale post_ro_mode != 0
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 0 23 3 26 2 1 +mcone-beam-genesis-digest+)))
        (check ok? => #f) (check cm => 0))
      ;; 5. Out-of-range selected branch index
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 0 23 3 26 0 3 +mcone-beam-genesis-digest+)))
        (check ok? => #f) (check cm => 0))
      ;; 6. Empty previous digest breaks chain
      (let-values (((ok? cm _dig)
                    (mtl-graph-certify-beam-rollout-round
                      0 3 7 #t 0 23 3 26 0 1 "")))
        (check ok? => #f) (check cm => 0)))))
