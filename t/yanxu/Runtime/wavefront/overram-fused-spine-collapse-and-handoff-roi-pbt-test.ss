;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `SMH-3`:
;;;   - `SMH-3a`: Over-RAM Fused Spine-At-Tail `nw = 1` Compaction Admission
;;;   - `SMH-3b`: Shannon Infinite-Distortion-First Zero-Coverage Priority Budgeting
;;;   - `SMH-3c`: One-Time Prefill-Handoff ROI Cold Isolation
;;;
;;; Bound 1-to-1 with:
;;;   - LeanPoo: `dev/proofs/lean/ShannonEntropyBpat/OverramFusedSpineCollapseAndHandoffRoiLaw.lean`
;;;   - Quint:   `dev/proofs/quint/shannon-entropy-bpat/overram_fused_spine_collapse_and_handoff_roi_spec.qnt`

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/fastpath-and-overram-policy
        :tao3k/kontinuum/runtime/wavefront/pre-wired-overram-and-fastpath
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 overram-wave-roi-cold?))

(export overram-fused-spine-collapse-and-handoff-roi-pbt-test)

(def (count-distinct-cold-admitted (B : :fixnum) (K : :fixnum) (E : :fixnum)
                                   (ids : :u32vector) (ws : :f32vector) (e2s : :s32vector))
  (let ((seen (make-u8vector E 0)) (cnt 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i (fx* B K)) cnt)
      (let ((e (u32vector-ref ids i)) (w (f32vector-ref ws i)))
        (when (and (fx>= e 0) (fx< e E) (fl> w 0.0)
                   (fx< (s32vector-ref e2s e) 0)
                   (fx= (u8vector-ref seen e) 0))
          (u8vector-set! seen e 1)
          (set! cnt (fx+ cnt 1)))))))

(def overram-fused-spine-collapse-and-handoff-roi-pbt-test
  (test-suite "SMH-3 Over-RAM Fused Spine nw=1 Collapse, Zero-Cov Priority & Handoff ROI Isolation PBT"

    (test-case "SMH-3a: admission strictly preserves In-RAM, zero-ulp-exact, and verify-suffix safety"
      ;; Positive: Over-RAM fused shortlist hop (B=16, sp-row=15, BoundedKl 39322, stage-cap=16)
      (check (overram-fused-spine-compact-admissible? #t #t 16 15 39322 16 #t) => #t)
      (check (overram-fused-spine-compact-admissible? #t #t 2 1 45430 16 #t) => #t)
      (check ((.@ WavefrontFastPathOverRamPolicy. fused-spine-compact-admissible?) #t #t 39 38 39322 16 #t) => #t)
      ;; Attack SMH3-ATK-1: In-RAM strictly untouched
      (check (overram-fused-spine-compact-admissible? #f #t 16 15 39322 16 #t) => #f)
      ;; Attack SMH3-ATK-2: zero-ulp-exact strictly fails closed
      (check (overram-fused-spine-compact-admissible? #t #t 16 15 65536 16 #t) => #f)
      ;; Attack SMH3-ATK-3: fused verify-suffix (`sp-row < B - 1`) strictly protected
      (check (overram-fused-spine-compact-admissible? #t #t 16 12 39322 16 #t) => #f)
      (check (overram-fused-spine-compact-admissible? #t #t 16 0 39322 16 #t) => #f)
      ;; Non-fused, B < 2, or missing cold madvise eviction fail closed
      (check (overram-fused-spine-compact-admissible? #t #f 16 15 39322 16 #t) => #f)
      (check (overram-fused-spine-compact-admissible? #t #t 1 0 39322 16 #t) => #f)
      (check (overram-fused-spine-compact-admissible? #t #t 16 15 39322 16 #f) => #f))

    (test-case "SMH-3b: zero-coverage infinite-distortion priority budget stays strictly within stage-cap"
      ;; Counterexample 2: B=39, cold-cap=16, sp-used=5, zc-need=2, def-need=15 -> (2, 9), total=16 <= 16
      (let-values (((zc df) (overram-zero-cov-priority-alloc 16 5 2 15)))
        (check zc => 2)
        (check df => 9)
        (check (<= (+ 5 zc df) 16) => #t))
      ;; Exhaustive grid over (cold-cap, sp-used, zc-need, def-need)
      (for-each
        (lambda (ccap)
          (for-each
            (lambda (spu)
              (for-each
                (lambda (zcn)
                  (for-each
                    (lambda (dfn)
                      (let-values (((zc df) (overram-zero-cov-priority-alloc ccap spu zcn dfn)))
                        (when (<= spu ccap)
                          (check (<= (+ spu zc df) ccap) => #t))
                        (when (> df 0)
                          (check zc => zcn))))
                    '(0 1 5 16)))
                '(0 1 2 4)))
            '(0 4 8 16)))
        '(8 16)))

    (test-case "SMH-3b end-to-end: pre-wired-overram-prefill-compact! prioritizes kn=0 inside ccap <= stage-cap"
      ;; Construct B=32, K=8, E=64, stage-cap=16, over-ram?=#t, Tier-1 resident = experts [0..15]
      ;; Spine row 31 uses 5 cold experts [20..24] + 3 resident [0..2].
      ;; Rows 0..1 are ZERO-COVERAGE (kn=0): all 8 experts cold, Top-1 = 30 (row 0) and 31 (row 1).
      ;; Rows 2..30 are PARTIAL-COVERAGE deficit rows with high cold weight on [40..55] (> 11 cold experts).
      ;; Under SMH-3b, cold experts 30 and 31 MUST be admitted inside ccap=16 so total distinct cold == 16 (nw=1)!
      (let* ((B 32) (K 8) (E 64) (sc 16)
             (ctx (make-pre-wired-fastpath-overram-ctx #t 'certified #t #t #t '() #t 22000 16384 16 0 0 #f))
             (e2s (make-s32vector E -1))
             (ids (make-u32vector (* B K) 0))
             (ws  (make-f32vector (* B K) 0.0)))
        (do ((e 0 (fx+ e 1))) ((fx>= e 16)) (s32vector-set! e2s e e))
        ;; Row 0: zero-coverage, Top-1 = 30 (weight 0.30), rest cold [32..38]
        (u32vector-set! ids 0 30) (f32vector-set! ws 0 0.30)
        (do ((k 1 (fx+ k 1))) ((fx>= k K))
          (u32vector-set! ids k (fx+ 31 k)) (f32vector-set! ws k 0.10))
        ;; Row 1: zero-coverage, Top-1 = 31 (weight 0.30), rest cold [32..38]
        (u32vector-set! ids K 31) (f32vector-set! ws K 0.30)
        (do ((k 1 (fx+ k 1))) ((fx>= k K))
          (u32vector-set! ids (fx+ K k) (fx+ 31 k)) (f32vector-set! ws (fx+ K k) 0.10))
        ;; Rows 2..30: 1 resident expert (0, weight 0.15) + 7 cold experts in [40..55] (heavy deficit!)
        (do ((b 2 (fx+ b 1))) ((fx>= b 31))
          (let ((base (fx* b K)))
            (u32vector-set! ids base 0) (f32vector-set! ws base 0.15)
            (do ((k 1 (fx+ k 1))) ((fx>= k K))
              (u32vector-set! ids (fx+ base k) (fx+ 40 (modulo (fx+ b k) 16)))
              (f32vector-set! ws  (fx+ base k) 0.12))))
        ;; Spine row 31: 3 resident [0..2] + 5 cold [20..24]
        (let ((sbase (fx* 31 K)))
          (do ((k 0 (fx+ k 1))) ((fx>= k 3))
            (u32vector-set! ids (fx+ sbase k) k) (f32vector-set! ws (fx+ sbase k) 0.12))
          (do ((k 3 (fx+ k 1))) ((fx>= k K))
            (u32vector-set! ids (fx+ sbase k) (fx+ 17 k)) (f32vector-set! ws (fx+ sbase k) 0.13)))
        (let-values (((zw cd rp re ren? _pfp)
                      (pre-wired-overram-prefill-compact! ctx B K E ids ws e2s 16 sc 39322 31 #t)))
          ;; Spine row 31 stays 100% exact
          (check (u32vector-ref ids (fx* 31 K)) => 0)
          (check (u32vector-ref ids (fx+ (fx* 31 K) 7)) => 24)
          ;; Zero-coverage rows 0 & 1 keep their Top-1 experts 30 & 31
          (check (u32vector-ref ids 0) => 30)
          (check (u32vector-ref ids K) => 31)
          ;; Strictly <= stage-cap=16 distinct cold experts (nw=1, zero stage-cap spill!)
          (let ((tot-cold (count-distinct-cold-admitted B K E ids ws e2s)))
            (check (<= tot-cold sc) => #t)
            (check (> cd 0) => #t))
          ;; Zero-ULP exact (`floor=65536`) fails closed with 0 pruning
          (let-values (((_z2 cd2 _rp2 _re2 ren2? _p2)
                        (pre-wired-overram-prefill-compact! ctx B K E ids ws e2s 16 sc 65536 31 #t)))
            (check cd2 => 0)
            (check ren2? => #f)))))

    (test-case "SMH-3c: prefill-handoff ROI cold isolation isolates Wave-0 handoff while charging steady-state fallback"
      ;; One-time Wave-0 handoff SSD I/O isolated even without cold tape or 1-CB hit
      (check (overram-wave-roi-cold? #f #t #t #f #t) => #t)
      (check (overram-wave-roi-cold? #t #t #t #f #t) => #t)
      ;; Attack SMH3-ATK-5: steady-state Over-RAM fallback remains strictly charged
      (check (overram-wave-roi-cold? #t #t #t #f #f) => #f)
      (check (overram-wave-roi-cold? #f #t #t #f #f) => #f)
      ;; Default 4-arg call compatibility preserved
      (check (overram-wave-roi-cold? #t #t #t #t) => #t)
      (check (overram-wave-roi-cold? #t #t #t #f) => #f))))
