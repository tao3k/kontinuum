;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & JSON-Prototype Contract Tests for
;;; `wave-execution-governor-policy` + `WaveExecutionGovernorSpec.`.

(import :std/test
        (only-in :clan/poo/object .@ .+ .o)
        :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
        :tao3k/kontinuum/profiles/inference/wave-execution-governor)

(export wave-execution-governor-policy-pbt-test)

(def wave-execution-governor-policy-pbt-test
  (test-suite "wave-execution-governor-policy-pbt-test"
    (test-case "L1 json-proto default spec & POO invalid-override rejection"
      (let ((sp (validate-wave-execution-governor-spec! WaveExecutionGovernorSpec.)))
        (check (.@ sp policy-id) => 'wave-execution-governor)
        (check (.@ sp prewarm-max-batch-prewired) => 64)
        (check (.@ sp tape-cache-entries-per-layer) => 256)
        (check (.@ sp stream-fork-probe-max-tokens) => 96)
        (check (.@ sp moe-no-mtp-min-draft-len) => 4)
        (check (.@ sp moe-no-mtp-max-tau-milli) => 2200)
        (check (wave-gov-spec-bounds-valid? 64 512 256 64 96 16 4 2200) => #t)
        (check-exception
          (validate-wave-execution-governor-spec!
            (.+ sp (.o prewarm-max-batch-prewired: 128)))
          error?)
        (check-exception
          (validate-wave-execution-governor-spec!
            (.+ sp (.o tape-cache-entries-per-layer: 16)))
          error?)
        (check-exception
          (validate-wave-execution-governor-spec!
            (.+ sp (.o moe-no-mtp-max-tau-milli: 3000)))
          error?)))

    (test-case "Prewarm mode, scratch batch cap, and tape-cache sizing invariants"
      (check (wave-gov-prewarm-mode #t) => 'prewired-subranges)
      (check (wave-gov-prewarm-mode #f) => 'monolithic-full)
      (for-each
        (lambda (cur)
          (check (<= (wave-gov-prewarm-batch-cap #t #t cur 8 64 512) 64) => #t)
          (check (>= (wave-gov-prewarm-batch-cap #f #t cur 8 64 512) 512) => #t))
        '(1 8 64 256 512))
      (for-each
        (lambda (nl)
          (let ((tc (wave-gov-tape-cache-target nl 256 64)))
            (check (>= tc 256) => #t)
            (check (>= tc (* nl 64)) => #t)))
        '(0 1 16 30 40 64)))

    (test-case "Pre-prefill cert rank, short-prompt prefill, and ZeroUlp spine guard"
      (check (wave-gov-prefill-cert-rank #f 0) => -1)
      (check (wave-gov-prefill-cert-rank #t 0) => 0)
      (check (wave-gov-prefill-cert-rank #t 1) => 1)
      (check (wave-gov-prefill-cert-rank #t 2) => 2)
      (for-each
        (lambda (b)
          (check (wave-gov-is-prefill-wave? #f #f b 16) => #t)
          (check (wave-gov-prefill-staging-fit-spine #f #t b 0) => -1)
          (check (wave-gov-prefill-staging-fit-spine #f #t b 16076) => (- b 1)))
        '(2 4 13 16 32 64))
      (check (wave-gov-is-prefill-wave? #f #t 1 16) => #f)
      (check (wave-gov-is-prefill-wave? #f #t 8 16) => #f)
      (check (wave-gov-is-prefill-wave? #f #t 32 16) => #t)
      (check (wave-gov-is-prefill-wave? #t #f 13 16) => #f))

    (test-case "Zero-load lazy module admission and Sparse-MoE Maxwell ROI gate"
      (check (wave-gov-trigger-a-load-heavy? #t #f) => #f)
      (check (wave-gov-trigger-a-load-heavy? #t #t) => #t)
      (check (wave-gov-trigger-b-probe-budget #t 64 96) => 32)
      (check (wave-gov-trigger-b-probe-budget #t 512 96) => 96)
      (check (wave-gov-trigger-b-probe-budget #f 512 96) => 0)
      (check (wave-gov-trigger-b-load-heavy? #t #t #f) => #f)
      (check (wave-gov-trigger-b-load-heavy? #t #t #t) => #t)
      ;; Sparse-MoE without native MTP rejects short drafts or high tau
      (check (wave-gov-moe-spec-wave-admissible? 4 2 #t #f #f 1600 4 2200) => #f)
      (check (wave-gov-moe-spec-wave-admissible? 5 4 #t #f #f 2500 4 2200) => #f)
      (check (wave-gov-moe-spec-wave-admissible? 5 4 #t #f #f 2200 4 2200) => #t)
      (check (wave-gov-moe-spec-wave-admissible? 4 2 #t #f #t 3500 4 2200) => #t)
      (check (wave-gov-moe-spec-wave-admissible? 4 2 #t #t #f 3500 4 2200) => #t)
      (check (wave-gov-moe-spec-wave-admissible? 1 0 #t #f #f 3500 4 2200) => #t))

    (test-case "Adaptive envelope, cold prefill union pruning, and B=1 IOMMU promotion cap"
      (check (wave-gov-envelope-spec-bounds-valid? 60 55 4096 12 16 8) => #t)
      (check (wave-gov-envelope-spec-bounds-valid? 80 55 4096 12 16 8) => #f)
      (check (wave-gov-adaptive-envelope-budget-mib 13793 1638 21300 4901 0 1 60 55 4096) => 4901)
      (check (wave-gov-adaptive-envelope-budget-mib 13793 1638 21300 4901 2 0 60 55 4096) => 4901)
      (check (> (wave-gov-adaptive-envelope-budget-mib 13793 1638 21300 4901 0 0 60 55 4096) 6000) => #t)
      (check (wave-gov-prefill-staging-union-cap #f #t 48 0 16) => 48)
      (check (wave-gov-prefill-staging-union-cap #f #t 48 16076 16) => 16)
      (check (wave-gov-prefill-staging-union-cap #t #t 48 16076 16) => 48)
      (check (wave-gov-b1-promotion-admissible? #f 1 1 5 1 3) => #f)
      (check (wave-gov-b1-promotion-admissible? #f 1 0 2 1 3) => #f)
      (check (wave-gov-b1-promotion-admissible? #f 1 0 3 1 3) => #t)
      (check (wave-gov-single-cb-superblock-layers 29 128) => 3)
      (check (wave-gov-single-cb-superblock-layers 64 128) => 3)
      (check (wave-gov-single-cb-superblock-layers 72 128) => 5)
      (check (wave-gov-single-cb-superblock-layers 96 128) => 10)
      (check (wave-gov-single-cb-max-layer-misses 30 64 128) => 3)
      (check (wave-gov-single-cb-max-layer-misses 30 80 128) => 4)
      (check (wave-gov-single-cb-max-layer-misses 30 48 128) => 3)
      (check (wave-gov-envelope-burst-factor 0 0 8 6) => 8)
      (check (wave-gov-envelope-burst-factor 1 0 8 6) => 6)
      (check (wave-gov-envelope-burst-factor 2 0 8 6) => 1)
      (check (wave-gov-envelope-burst-factor 0 1 8 6) => 1)
      (check (wave-gov-q4gpu-arena-min-batch #t #f) => 2)
      (check (wave-gov-q4gpu-arena-min-batch #f #f) => 1)
      (check (wave-gov-q4gpu-arena-min-batch #t #t) => 1)
      ;; Cold prefill union pruning preserves ZeroUlp (alpha=0) untouched and spine row B-1 100% exact
      (let* ((B 4) (K 8) (E 128)
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0)))
        (do ((b 0 (+ b 1))) ((>= b B))
          (do ((k 0 (+ k 1))) ((>= k K))
            (u32vector-set! ids (+ (* b K) k) (+ (* b 8) k))
            (f32vector-set! ws  (+ (* b K) k) (if (= k 0) 0.50 0.07))))
        (let-values (((d0 r0 s0) (wave-gov-cold-prefill-prune-batch! B K E ids ws 0 3 16)))
          (check (list d0 r0 s0) => '(0 #f 0)))
        (let-values (((d1 r1 s1) (wave-gov-cold-prefill-prune-batch! B K E ids ws 16076 3 16)))
          (check (> d1 0) => #t)
          (check r1 => #t)
          (check (> s1 0) => #t)
          ;; Spine row B-1 (row 3) must remain 100% unpruned!
          (do ((k 0 (+ k 1))) ((>= k K))
            (check (u32vector-ref ids (+ (* 3 K) k)) => (+ 24 k))))))

    (test-case "Healthy-UMA dense arena, non-blocking M-Cone, and deterministic pre-wired decode floor"
      (let ((sp (validate-wave-execution-governor-spec! WaveExecutionGovernorSpec.)))
        (check (.@ sp dense-arena-headroom-floor-mib) => 4096)
        (check (.@ sp dense-arena-max-idle-swap-mib) => 12288)
        (check (.@ sp natural-fork-prewired-min-cap) => 40)
        (check (.@ sp prewired-decode-min-cert-rank) => 1)
        (check (.@ sp envelope-burst-normal) => 8)
        (check (.@ sp envelope-burst-warn) => 6)
        (check (.@ sp decode-hot-core-min-hyst) => 12)
        (check (.@ sp b1-promote-min-dwaves) => 6)
        (check-exception
          (validate-wave-execution-governor-spec!
            (.+ sp (.o prewired-decode-min-cert-rank: 0)))
          error?)
        (check-exception
          (validate-wave-execution-governor-spec!
            (.+ sp (.o natural-fork-prewired-min-cap: 16)))
          error?))
      ;; Healthy idle macOS swap (5099 MiB, pressure=0, avail=16384) MUST admit dense Q4_0_GPU arena!
      (check (wave-gov-dense-arena-admissible? #f #f #t 0 16384 2350 4096 5099 0 12288) => #t)
      (check (wave-gov-dense-arena-admissible? #f #f #t 0 16384 2350 4096 5099 1 12288) => #f)
      (check (wave-gov-dense-arena-admissible? #f #f #t 0 16384 2350 4096 12288 0 12288) => #f)
      (check (wave-gov-dense-arena-admissible? #f #f #t 0 6000 2350 4096 0 0 12288) => #f)
      (check (wave-gov-dense-arena-admissible? #t #f #t 0 16384 2350 4096 0 0 12288) => #f)
      ;; Non-blocking M-Cone readiness & tight pre-wired Sparse-MoE guard
      (check (wave-gov-natural-fork-dispatch-admissible? #t #f #f 0 0 40) => #f)
      (check (wave-gov-natural-fork-dispatch-admissible? #t #t #t 29 0 40) => #f)
      (check (wave-gov-natural-fork-dispatch-admissible? #t #t #t 48 1 40) => #f)
      (check (wave-gov-natural-fork-dispatch-admissible? #t #t #f 0 0 40) => #t)
      (check (wave-gov-natural-fork-dispatch-admissible? #t #t #t 48 0 40) => #t)
      ;; Deterministic pre-wired Sparse-MoE decode floor (>= ArgmaxInvariant)
      (check (wave-gov-decode-caller-floor-rank #t 0 1) => 1)
      (check (wave-gov-decode-caller-floor-rank #t 2 1) => 2)
      (check (wave-gov-decode-caller-floor-rank #f 0 1) => 0)
      ;; Pre-wired slab driver effective certificate rank (WEG-15: zero cold 0-ULP lockout under Argmax)
      (check (wave-gov-pdrv-effective-cert-rank 1 #f) => 1)
      (check (wave-gov-pdrv-effective-cert-rank 1 #t) => 1)
      (check (wave-gov-pdrv-effective-cert-rank 2 #f) => 2)
      (check (wave-gov-pdrv-effective-cert-rank 0 #f) => 0)
      (check (wave-gov-pdrv-effective-cert-rank 0 #t) => 1)
      ;; Bounded Mode-B miss bailout (WEG-17), quiescent B=1 zero-promote default,
      ;; snapshot KV-coherence (WEG-19), and pre-wired holographic-MoE exclusion (WEG-20)
      (check (wave-gov-single-cb-max-layer-misses 30 64 128) => 3)
      (check (wave-gov-single-cb-max-layer-misses 30 80 128) => 4)
      (check (wave-gov-single-cb-max-layer-misses 30 48 128) => 3)
      (check (wave-gov-b1-promotion-admissible? #f 1 0 8 +weg-default-b1-max-promotes-per-wave+ 6) => #f)
      (check (wave-gov-snapshot-kv-coherent? #t 11 21) => #f)
      (check (wave-gov-snapshot-kv-coherent? #f 21 21) => #f)
      (check (wave-gov-snapshot-kv-coherent? #t 21 21) => #t)
      (check (wave-gov-holographic-moe-admissible? #t #t #f 0 16384 4096 8192) => #f)
      (check (wave-gov-holographic-moe-admissible? #t #f #f 0 16384 4096 8192) => #t)
      (check (wave-gov-holographic-moe-admissible? #f #f #f 0 16384 4096 8192) => #f))

    (test-case "WEG-21: warm Hot-Core calibration only on fresh quiescent empty pre-wired MoE"
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 0 0 0 48) => #t)
      (check (wave-gov-warm-hotcore-calibration-admissible? #f #f 0 0 0 48) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #t 0 0 0 48) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 1 0 0 48) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 0 60 0 48) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 0 0 1 48) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 0 0 0 15) => #f)
      (check (wave-gov-warm-hotcore-calibration-admissible? #t #f 0 0 0 65) => #f))

    (test-case "WEG-22: residency-invariant Top-M cutoff is cache-free, 0-ULP at 65536, and L1-conserving"
      (let-values (((ke0 kw0 zw0 cd0 rn0)
                    (wave-gov-residency-invariant-row-prune '(5 12 3 8 1 9 2 7) '(0.30 0.25 0.20 0.12 0.05 0.04 0.02 0.02) 65536 4)))
        (check (length ke0) => 8) (check cd0 => 0) (check zw0 => 0) (check rn0 => #f))
      (let-values (((ke1 kw1 zw1 cd1 rn1)
                    (wave-gov-residency-invariant-row-prune '(5 12 3 8 1 9 2 7) '(0.30 0.25 0.20 0.12 0.05 0.04 0.02 0.02) 52431 4)))
        (check ke1 => '(5 12 3 8)) (check cd1 => 4) (check rn1 => #t)
        (check (< (abs (- (apply + kw1) 1.0)) 1e-6) => #t)))

    (test-case "WEG-23 & WEG-24: residency-invariant BoundedKl unlock & UMA-bounded OOPP prefill chunk cap"
      (check (wave-gov-residency-invariant-collapse-cert-rank #t #t 0 1) => 0)
      (check (wave-gov-residency-invariant-collapse-cert-rank #t #t 2 1) => 2)
      (check (wave-gov-residency-invariant-collapse-cert-rank #t #f 0 1) => 1)
      (check (wave-gov-residency-invariant-collapse-cert-rank #f #f 0 1) => 0)
      (check (wave-gov-oopp-prefill-chunk-cap #t #f 1024) => 64)
      (check (wave-gov-oopp-prefill-chunk-cap #f #f 1024) => 64)
      (check (wave-gov-oopp-prefill-chunk-cap #t #t 1024) => 256)
      (check (wave-gov-oopp-prefill-chunk-cap #f #t 1024) => 512)
      (check (wave-gov-oopp-prefill-chunk-cap #t #t 128) => 128)
      (check (wave-gov-oopp-prefill-chunk-cap #t #t 24) => 64)
      (check (wave-gov-quiescent-promote-admissible? #t 0 0) => #t)
      (check (wave-gov-quiescent-promote-admissible? #f 0 0) => #f)
      (check (wave-gov-quiescent-promote-admissible? #t 1 0) => #f)
      (check (wave-gov-quiescent-promote-admissible? #t 0 1) => #f))))
