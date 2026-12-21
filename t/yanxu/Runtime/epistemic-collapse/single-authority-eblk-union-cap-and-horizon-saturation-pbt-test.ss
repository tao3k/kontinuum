;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Batch 7:
;;;   1. Single-Authority In-RAM `eblk` ROI isolation (`std-decoding-roi-observe-admissible?`)
;;;   2. Entropy-Stratified Asymmetric Root-Exact Union Cap (`std-decoding-mi-preserving-union-cap-pct`)
;;;   3. Full-Horizon Saturation Guard (`std-decoding-horizon-saturated?` / `next-horizon-sat-streak`)
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`
;;;   - Quint:  `dev/proofs/quint/single_authority_eblk_union_cap_and_horizon_saturation_spec.qnt`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/std/decoding/features/dflash/objects
        :tao3k/kontinuum/std/decoding/features/bpat-governor/objects
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy)

(export single-authority-eblk-union-cap-and-horizon-saturation-pbt-test)

(def single-authority-eblk-union-cap-and-horizon-saturation-pbt-test
  (test-suite "Single-Authority In-RAM eblk ROI, Entropy-Stratified Union Cap, and Full-Horizon Saturation"
    (test-case "Section 1: Single-Authority In-RAM eblk ROI Isolation (Theorems 1-5)"
      ;; Force-unthrottled never feeds outer ROI gate
      (for-each
        (lambda (ir)
          (for-each
            (lambda (ver)
              (check (std-decoding-roi-observe-admissible? ir ver #t) => #f)
              (check (dflash-roi-observe-admissible? ir ver #t) => #f))
            '(#t #f)))
        '(#t #f))
      ;; Verified waves ALWAYS feed outer ROI gate (100% honest accounting)
      (check (std-decoding-roi-observe-admissible? #t #t #f) => #t)
      (check (std-decoding-roi-observe-admissible? #f #t #f) => #t)
      ;; Over-RAM unverified eblk remains observed (cold-DMA protection)
      (check (std-decoding-roi-observe-admissible? #f #f #f) => #t)
      ;; In-RAM unverified eblk is strictly isolated from outer SpeculativeRoiGate
      (check (std-decoding-roi-observe-admissible? #t #f #f) => #f)
      (check (dflash-roi-observe-admissible? #t #f #f) => #f)
      ;; Synthetic witness: 4-wave In-RAM canary probe survives intervening In-RAM eblk waves
      ;; without poisoning `SpeculativeRoiGate`, while genuinely slow verified waves still trip cooldown!
      (let ((g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        ;; Put gate into cooldown via 8 genuinely losing verified waves (`55ms / 1 tok > 1.12 * 18ms`)
        (do ((k 0 (fx+ k 1))) ((fx>= k 8))
          (when (dflash-roi-observe-admissible? #t #t #f)
            (speculative-roi-gate-observe! g #t 1 5.0 50.0 0.0 18.0 #f #t 8)))
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        ;; Drain cooldown to arm 4-wave aggregate canary (`mode = 1`)
        (let ((sk (speculative-roi-gate-skip-rem g)))
          (do ((k 0 (fx+ k 1))) ((fx>= k sk))
            (check (speculative-roi-gate-admit? g #t) => #f)))
        (check (speculative-roi-gate-mode g) => 1)
        ;; Interleave 3 In-RAM eblk waves: single-authority gate MUST NOT feed them into outer canary!
        (do ((k 0 (fx+ k 1))) ((fx>= k 3))
          (when (dflash-roi-observe-admissible? #t #f #f)
            (speculative-roi-gate-observe! g #f 1 6.0 0.0 0.0 18.0 #f #t 1)))
        (check (speculative-roi-gate-mode g) => 1)
        (check (speculative-roi-gate-probe-cnt g) => 0)
        ;; Feed 4 profitable verified waves (`45ms / 3 toks = 15ms/tok <= 1.12 * 18ms = 20.16ms/tok`)
        (do ((k 0 (fx+ k 1))) ((fx>= k 4))
          (when (dflash-roi-observe-admissible? #t #t #f)
            (speculative-roi-gate-observe! g #t 3 4.0 41.0 0.0 18.0 #f #t 8)))
        (check (speculative-roi-gate-mode g) => 0)
        (check (speculative-roi-gate-in-cooldown? g) => #f)))

    (test-case "Section 2: Entropy-Stratified Asymmetric Root-Exact Union Cap (Theorems 6-14)"
      ;; 0-ULP Exactness & disabled guards
      (for-each
        (lambda (B)
          (check (std-decoding-mi-preserving-union-cap-pct B 2 #t 500 150) => 0)
          (check (wavefront-inram-mi-preserving-union-cap-pct B 2 #t 500 150) => 0)
          (check (std-decoding-mi-preserving-union-cap-pct B 0 #t 500 0) => 0))
        '(1 2 4 8 16 32))
      (check (std-decoding-mi-preserving-union-cap-pct 1 0 #t 500 150) => 0)
      (check (std-decoding-mi-preserving-union-cap-pct 32 1 #t 500 150) => 0)
      ;; Strict margin-snap cost reduction: calm/mid ArgmaxInvariant (cert=1) stays at 200%/225% (no 250% spike!)
      (check (wavefront-inram-mi-preserving-union-cap-pct 8 1 #t 500 150) => 200)
      (check (wavefront-inram-mi-preserving-union-cap-pct 8 1 #t 1500 150) => 200)
      (check (wavefront-inram-mi-preserving-union-cap-pct 8 1 #t 2000 150) => 225)
      (check (wavefront-inram-mi-preserving-union-cap-pct 8 1 #t 2800 150) => 250)
      (check (wavefront-inram-mi-preserving-union-cap-pct 8 1 #f 500 150) => 250)
      ;; For K=8, E=128: calm ArgmaxInvariant margin-snap saves 4 experts/layer (`16` vs `20`)!
      (check (wavefront-inram-speculative-union-cap #t #t 52429 8 8 128
               (wavefront-inram-mi-preserving-union-cap-pct 8 1 #t 500 150)) => 16)
      ;; Exhaustive grid: dominance over legacy adaptive, upper bound <= 300, monotonicity in B, H, cert
      (for-each
        (lambda (bp)
          (for-each
            (lambda (h)
              (for-each
                (lambda (B)
                  (let ((c0 (std-decoding-mi-preserving-union-cap-pct B 0 #t h bp))
                        (c1 (std-decoding-mi-preserving-union-cap-pct B 1 #t h bp))
                        (a0 (std-decoding-adaptive-union-cap-pct 0 #t h bp))
                        (a1 (std-decoding-adaptive-union-cap-pct 1 #t h bp)))
                    (check (<= c0 300) => #t)
                    (check (<= c1 300) => #t)
                    (check (>= c0 a0) => #t)
                    (check (>= c1 a1) => #t)
                    (check (<= c0 c1) => #t)
                    (when (>= B 5)
                      (check (>= c0 200) => #t)
                      (check (>= c1 200) => #t))
                    ;; 1-to-1 delegation parity
                    (check (wavefront-inram-mi-preserving-union-cap-pct B 0 #t h bp) => c0)
                    (check (wavefront-inram-mi-preserving-union-cap-pct B 1 #t h bp) => c1)))
                '(2 3 4 6 8 12 16)))
            '(0 500 1500 1501 2000 2500 2501 3500))
          (for-each
            (lambda (ck)
              (let ((prev 0))
                (for-each
                  (lambda (B)
                    (let ((v (std-decoding-mi-preserving-union-cap-pct B ck #t 1000 bp)))
                      (check (>= v prev) => #t)
                      (set! prev v)))
                  '(2 3 4 6 8 12 16)))
              (check (<= (std-decoding-mi-preserving-union-cap-pct 8 ck #t 500 bp)
                         (std-decoding-mi-preserving-union-cap-pct 8 ck #t 2000 bp)) => #t)
              (check (<= (std-decoding-mi-preserving-union-cap-pct 8 ck #t 2000 bp)
                         (std-decoding-mi-preserving-union-cap-pct 8 ck #t 3000 bp)) => #t))
            '(0 1)))
        '(125 150 200 250 300)))

    (test-case "Section 3: Full-Horizon Saturation Guard & Std.Decoding POO Wiring (Theorems 15-17)"
      ;; Partial 7/8 reject is NOT saturated and resets streak to 0
      (check (std-decoding-horizon-saturated? 7 8) => #f)
      (check (dflash-horizon-saturated? 7 8) => #f)
      (check (std-decoding-next-horizon-sat-streak 7 8 2) => 0)
      (check (dflash-next-horizon-sat-streak 7 8 2) => 0)
      ;; Full 8/8 accept IS saturated and increments streak -> unlocks bd=16 after 3 full waves!
      (check (std-decoding-horizon-saturated? 8 8) => #t)
      (check (dflash-horizon-saturated? 8 8) => #t)
      (check (std-decoding-next-horizon-sat-streak 8 8 0) => 1)
      (check (std-decoding-next-horizon-sat-streak 8 8 2) => 3)
      (check (dflash-adaptive-diffusion-block-size 16 8 8 8
               (dflash-next-horizon-sat-streak 8 8 2)) => 16)
      ;; Partial 7/8 NEVER expands bd=8 -> 16!
      (check (dflash-adaptive-diffusion-block-size 16 8 7 8
               (dflash-next-horizon-sat-streak 7 8 2)) => 8)
      ;; POO Prototype & Yuanxu Module Wiring Parity
      (check (eq? (.@ DflashDecodingProto. roi-observe-admit?) std-decoding-roi-observe-admissible?) => #t)
      (check (eq? (.@ DflashDecodingProto. horizon-saturated?) std-decoding-horizon-saturated?) => #t)
      (check (eq? (.@ BpatGovernorDecodingProto. roi-observe-admit?) std-decoding-roi-observe-admissible?) => #t)
      (check (eq? (.@ BpatGovernorDecodingProto. mi-union-cap-pct) std-decoding-mi-preserving-union-cap-pct) => #t)
      (check (eq? (.@ (.@ (.@ Decoding core) exports) roi-observe-admit?) std-decoding-roi-observe-admissible?) => #t)
      (check (eq? (.@ (.@ (.@ Decoding core) exports) mi-union-cap-pct) std-decoding-mi-preserving-union-cap-pct) => #t)
      (check (eq? (.@ (.@ (.@ Decoding core) exports) horizon-saturated?) std-decoding-horizon-saturated?) => #t)
      (check (eq? (.@ std-decoding-dflash-feature std-decoding-roi-observe-admissible?) std-decoding-roi-observe-admissible?) => #t)
      (check (eq? (.@ std-decoding-bpat-governor-feature std-decoding-mi-preserving-union-cap-pct) std-decoding-mi-preserving-union-cap-pct) => #t))))
