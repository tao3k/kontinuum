;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Property-Based Tests for Autonomous Self-Expanding `M-Cone` Beam-Tree Search:
;;; Live UMA Block-Argmax Top-K Extraction, Dead-Basin Cycle Detection, and
;;; Native Lean 4 Proof-Frame Certification & Digest Chaining
;;; (`models/mtl-graph/mcone-autonomous-search.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/models/mtl-graph/mcone-autonomous-search)

(export mcone-autonomous-search-pbt-test)

(def mcone-autonomous-search-pbt-test
  (test-suite "mcone-autonomous-search-pbt-test"

    (test-case "Top-K block-argmax extractor deduplicates, sorts descending, filters OOV/excluded, and computes Shannon margin"
      (let ((vals (f32vector 2.5 8.2 4.1 8.9 5.5 6.3 9.4 7.1))
            (idxs (u32vector 10  20  30  20  40  50  999 60)))
        ;; Note: tok 20 appears twice (8.2 and 8.9 -> keep 8.9 once); tok 999 >= voc(100) filtered; excl '(50) filtered
        (let-values (((ok? ts vs mrg)
                      (mtl-graph-select-topk-from-blocks vals idxs 8 100 4 '(50))))
          (check ok? => #t)
          (check ts => '(20 60 40 30))
          (check (fl> (car vs) (cadr vs)) => #t)
          (check (fl< (flabs (fl- mrg (fl- (car vs) (cadr vs)))) 1.0e-5) => #t)))
      ;; Fail-closed when fewer than K unique valid tokens exist
      (let ((vals2 (f32vector 5.0 6.0 7.0))
            (idxs2 (u32vector 11  11  12)))
        (let-values (((ok2? _t2 _v2 _m2)
                      (mtl-graph-select-topk-from-blocks vals2 idxs2 3 100 3 '())))
          (check ok2? => #f))))

    (test-case "Dead-basin detector catches 1-gram, 2-gram, 3-gram cycles and low-margin collapse while passing healthy trajectories"
      (let-values (((d1 r1) (mtl-graph-detect-dead-basin '(5 9 7 7 7) margin: 2.0)))
        (check d1 => #t) (check r1 => "cycle_1gram"))
      (let-values (((d2 r2) (mtl-graph-detect-dead-basin '(1 2 3 4 3 4) margin: 2.0)))
        (check d2 => #t) (check r2 => "cycle_2gram"))
      (let-values (((d3 r3) (mtl-graph-detect-dead-basin '(10 20 30 10 20 30) margin: 2.0)))
        (check d3 => #t) (check r3 => "cycle_3gram"))
      (let-values (((d4 r4) (mtl-graph-detect-dead-basin '(8 9 8 11 8) margin: 0.01 min-margin: 0.05)))
        (check d4 => #t) (check r4 => "low_margin_repeat"))
      (let-values (((dh rh) (mtl-graph-detect-dead-basin '(1 2 3 4 5 6) margin: 1.8)))
        (check dh => #f) (check rh => "healthy")))

    (test-case "Lean 4 FormalProofKernelCap FFI discharges 8 autonomous search obligations and chains tamper-evident 128-bit digests"
      (dock-formal-proof-kernel-capability!)
      ;; Round 0: healthy (no repulsion), frontier=6, unique=6, chunk=7<=8, pos 23->25
      (let-values (((ok0 cm0 d0)
                    (mtl-graph-certify-autonomous-search-round
                      0 6 6 7 #t 0 0 2 #f 150 0 23 2 25 0 1 +mcone-autonomous-genesis-digest+)))
        (check ok0 => #t)
        (check cm0 => +mcone-autonomous-cert-mask+)
        (check (fx> (string-length d0) 16) => #t)
        ;; Round 1: repulsed once (`alpha=1.50` -> 150 bps, added_prompt_toks=0), pos 27->29
        (let-values (((ok1 cm1 d1)
                      (mtl-graph-certify-autonomous-search-round
                        1 6 6 7 #t 0 1 2 #t 150 0 27 2 29 0 0 d0)))
          (check ok1 => #t)
          (check cm1 => +mcone-autonomous-cert-mask+)
          (check (not (string=? d0 d1)) => #t)
          ;; Deterministic replay produces bit-identical digest
          (let-values (((ok1b cm1b d1b)
                        (mtl-graph-certify-autonomous-search-round
                          1 6 6 7 #t 0 1 2 #t 150 0 27 2 29 0 0 d0)))
            (check ok1b => #t) (check cm1b => +mcone-autonomous-cert-mask+) (check d1b => d1))
          ;; Tampering prev-digest changes chained digest
          (let-values (((ok1c _cm1c d1c)
                        (mtl-graph-certify-autonomous-search-round
                          1 6 6 7 #t 0 1 2 #t 150 0 27 2 29 0 0 "tampered-prev")))
            (check ok1c => #t) (check (not (string=? d1 d1c)) => #t)))))

    (test-case "Autonomous search Lean 4 certification rejects all 6 invariant violations fail-closed"
      (dock-formal-proof-kernel-capability!)
      ;; 1. Duplicate branch in frontier (unique=5 < frontier=6)
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      0 6 5 7 #t 0 0 2 #f 150 0 23 2 25 0 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t))
      ;; 2. Hybrid GDN chunk cap exceeded (9 > 8)
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      0 6 6 9 #t 0 0 2 #f 150 0 23 2 25 0 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t))
      ;; 3. Excess repulsions (> maxRepulsions=2)
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      1 6 6 7 #t 0 3 2 #t 150 0 27 2 29 0 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t))
      ;; 4. Alpha out of envelope (300 bps > 250 bps)
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      1 6 6 7 #t 0 1 2 #t 300 0 27 2 29 0 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t))
      ;; 5. Non-zero prompt-token bloat during repulsion
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      1 6 6 7 #t 0 1 2 #t 150 4 27 2 29 0 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t))
      ;; 6. Unreset post_ro_mode != 0
      (let-values (((ok? cm _d)
                    (mtl-graph-certify-autonomous-search-round
                      0 6 6 7 #t 0 0 2 #f 150 0 23 2 25 2 0 +mcone-autonomous-genesis-digest+)))
        (check ok? => #f) (check (< cm +mcone-autonomous-cert-mask+) => #t)))))
