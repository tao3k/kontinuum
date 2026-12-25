;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for SMH-4:
;;;   - SMH-4a: Over-RAM Fused Closed-Set Shortlist Resident-First `BoundedKl` Spine & Cold Cap
;;;   - SMH-4b: Bidirectional KV-Regime `B=1` Baseline Recalibration & Zero-Blindspot MTP Gate
;;;
;;; Mirrors `OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean` &
;;; `overram_shortlist_spine_bounded_kl_and_kv_regime_recal_spec.qnt` 1-to-1.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/residency-stratum-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
        :tao3k/kontinuum/models/mtl-graph/compiler-hc-mtp
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver)

(export overram-shortlist-spine-bounded-kl-and-kv-regime-recal-pbt-test)

(def (%mk-overram-ctx over?)
  (make-pre-wired-residency-stratum-ctx
    #t 'certified #t #t #t '()
    over? 21000 24576 16 0 0 #f))

(def overram-shortlist-spine-bounded-kl-and-kv-regime-recal-pbt-test
  (test-suite "SMH-4 Over-RAM Shortlist Bounded-KL Spine & Bidirectional KV-Regime Recalibration PBT"
    (test-case "SMH-4a fail-closed admission boundaries (In-RAM, ZeroUlp, open-vocab, wide FR-Spec, suffix)"
      ;; Admitted on Over-RAM fused tail-spine closed-set shortlist under BoundedKl
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 13 39322 16 #t 7 64) => #t)
      (check ((.@ WavefrontResidencyStratumPolicy. fused-shortlist-spine-bounded-kl?)
              #t #t 12 11 45875 16 #t 3 1024) => #t)
      ;; In-RAM strictly untouched
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #f #t 14 13 39322 16 #t 7 64) => #f)
      ;; Zero-ULP exact strictly fail-closed
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 13 65536 16 #t 7 64) => #f)
      ;; Open-vocab prompt prefill (shortlist-len = 0 or buf < 0) keeps 100% exact spine
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 13 39322 16 #t 7 0) => #f)
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 13 39322 16 #t -1 64) => #f)
      ;; Wide FR-Spec shortlist (> 1024) excluded
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 13 39322 16 #t 7 32768) => #f)
      ;; Fused verify-suffix (sp-row < B - 1) excluded
      (check (overram-fused-shortlist-spine-bounded-kl-admissible? #t #t 14 10 39322 16 #t 7 64) => #f))

    (test-case "SMH-4a shortlist cold cap single-micro-wave bound and 2x Syntactic Roofline savings"
      ;; Exact Lean counterexample: B=14, K=8, kMin=3, baseCcap=8, stageCap=16, spUsed=2 -> 4 (2x fewer!)
      (check (overram-shortlist-cold-cap 8 16 14 3 2) => 4)
      (check ((.@ WavefrontResidencyStratumPolicy. shortlist-cold-cap) 8 16 14 3 2) => 4)
      ;; Exhaustive property sweep: always <= min(base, stageCap) and preserves spUsed + 1 when room exists
      (for-each
        (lambda (sc)
          (for-each
            (lambda (b)
              (for-each
                (lambda (sp)
                  (let* ((base (min sc (max 8 (quotient (+ b 1) 2))))
                         (cap  (overram-shortlist-cold-cap base sc b 3 sp)))
                    (check (<= cap sc) => #t)
                    (check (<= cap base) => #t)
                    (when (<= (+ sp 1) (min base sc))
                      (check (>= cap (+ sp 1)) => #t))))
                '(0 1 2 3 4 6 8)))
            '(2 8 12 14 16 24 32)))
        '(8 16 32)))

    (test-case "SMH-4a live pre-wired-overram-prefill-compact! protects Top-1 & BoundedKl while cutting cold union"
      ;; Construct B=14, K=8, E=64 with 20 hot experts (0..19) and 44 cold experts (20..63).
      ;; Spine row sp-r=13 has 2 hot experts (w=0.22, 0.20 = 0.42) + Top-1 cold expert 25 (w=0.25)
      ;; + 5 weaker cold experts (26..30, w=0.066 each).
      ;; Resident-first BoundedKl (0.60, k-min=3) needs ONLY cold expert 25 (total kept = 0.67 >= 0.60, kn = 3)!
      (let* ((ctx (make-pre-wired-residency-stratum-ctx #t 'certified #t #t #t '() #t 21000 24576 16 0 0 #f))
             (B 14) (K 8) (E 64)
             (e2s (make-s32vector E -1))
             (mk-vecs
               (lambda ()
                 (let ((ids (make-u32vector (* B K) 0))
                       (ws  (make-f32vector (* B K) 0.0)))
                   ;; Bulk rows 0..12: distinct cold experts 31..60 + hot 0
                   (do ((b 0 (+ b 1))) ((>= b 13))
                     (let ((base (* b K)))
                       (u32vector-set! ids base 0)
                       (f32vector-set! ws  base 0.15)
                       (do ((k 1 (+ k 1))) ((>= k K))
                         (u32vector-set! ids (+ base k) (+ 31 (modulo (+ (* b 3) k) 30)))
                         (f32vector-set! ws  (+ base k) 0.12))))
                   ;; Spine row 13: Top-1 cold=25 (0.25), hot=1 (0.22), hot=2 (0.20), cold=26..30 (0.066)
                   (let ((sb (* 13 K)))
                     (u32vector-set! ids (+ sb 0) 25) (f32vector-set! ws (+ sb 0) 0.25)
                     (u32vector-set! ids (+ sb 1) 1)  (f32vector-set! ws (+ sb 1) 0.22)
                     (u32vector-set! ids (+ sb 2) 2)  (f32vector-set! ws (+ sb 2) 0.20)
                     (do ((k 3 (+ k 1))) ((>= k K))
                       (u32vector-set! ids (+ sb k) (+ 23 k))
                       (f32vector-set! ws  (+ sb k) 0.066)))
                   (values ids ws))))
             (count-cold
               (lambda (ids)
                 (let ((seen (make-u8vector E 0)) (c 0))
                   (do ((i 0 (+ i 1))) ((>= i (* B K)) c)
                     (let ((e (u32vector-ref ids i)))
                       (when (and (>= e 0) (< e E) (< (s32vector-ref e2s e) 0) (= (u8vector-ref seen e) 0))
                         (u8vector-set! seen e 1)
                         (set! c (+ c 1)))))))))
        (do ((e 0 (+ e 1))) ((>= e 20)) (s32vector-set! e2s e e))
        (let-values (((ids-open ws-open) (mk-vecs))
                     ((ids-sl   ws-sl)   (mk-vecs)))
          ;; Open-vocab mode (#f): keeps ALL 6 cold experts on spine + 2 bulk = 8 cold total
          (pre-wired-overram-prefill-compact! ctx B K E ids-open ws-open e2s 20 16 39322 13 #t #f)
          ;; Shortlist BoundedKl mode (#t) with covered spine (`sp-kn = 2 > 0`): pays 0 cold SSD reads!
          (pre-wired-overram-prefill-compact! ctx B K E ids-sl ws-sl e2s 20 16 39322 13 #t #t)
          (check (count-cold ids-open) => 8)
          (check (count-cold ids-sl) => 0)
          ;; Zero-coverage spine (`sp-kn = 0`) under Shortlist BoundedKl admits Top-1 cold expert 25
          ;; (`count-cold = 1`) and renormalizes total mass to 1.0!
          (let-values (((ids-z ws-z) (mk-vecs)))
            (let ((sb (* 13 K)))
              (u32vector-set! ids-z (+ sb 1) 26)
              (u32vector-set! ids-z (+ sb 2) 27))
            (pre-wired-overram-prefill-compact! ctx B K E ids-z ws-z e2s 20 16 39322 13 #t #t)
            (check (count-cold ids-z) => 1)
            (let ((sb (* 13 K)) (has-25? #f) (wsum 0.0))
              (do ((k 0 (+ k 1))) ((>= k K))
                (let ((e (u32vector-ref ids-z (+ sb k)))
                      (w (f32vector-ref ws-z (+ sb k))))
                  (when (= e 25) (set! has-25? #t))
                  (set! wsum (+ wsum w))))
              (check has-25? => #t)
              (check (< (abs (- wsum 1.0)) 0.01) => #t))))))

    (test-case "SMH-4b bidirectional KV-regime recalibration symmetry, stability, and zero-blindspot gate"
      ;; 4K expansion (187 -> 3864) and 4K-to-short contraction (3864 -> 41) BOTH trigger recalibration
      (check (kv-regime-b1-recal-required? #t 187 3864) => #t)
      (check (kv-regime-b1-recal-required? #t 3864 41) => #t)
      ;; Short-context turns (< 512) never churn
      (check (kv-regime-b1-recal-required? #t 159 27) => #f)
      (check (kv-regime-b1-recal-required? #t 40 300) => #f)
      ;; Uninitialized calibration never triggers
      (check (kv-regime-b1-recal-required? #f 187 3864) => #f)
      ;; Exact symmetry sweep
      (for-each
        (lambda (p1)
          (for-each
            (lambda (p2)
              (check (kv-regime-b1-recal-required? #t p1 p2)
                     => (kv-regime-b1-recal-required? #t p2 p1)))
            '(0 27 187 512 1024 3864 8192)))
        '(0 27 187 512 1024 3864 8192))
      ;; Zero-blindspot MTP admission barrier while recal-pending? = #t
      (check (jacobi-mtp-roi-admit-policy? #f #t 0 #t) => #f)
      (check (jacobi-mtp-roi-admit-policy? #t #t 0 #t) => #f)
      (check (jacobi-mtp-roi-admit-policy? #t #t 0 #f) => #t)
      ;; EntropyTreeGovernor invalidation snaps cleanly on next warm B=1
      (let ((gov (create-entropy-tree-governor 2380000000.0 #t #t)))
        (entropy-governor-calibrate-t1! gov 125.0)
        (check (entropy-tree-governor-t1-obs-count gov) => 1)
        (entropy-governor-invalidate-t1! gov)
        (check (entropy-tree-governor-t1-obs-count gov) => 0)
        (entropy-governor-calibrate-t1! gov 165.0)
        (check (< (abs (- (entropy-tree-governor-t1-ms-ewma gov) 165.0)) 0.01) => #t)))

    (test-case "SMH-9d miss-safe Split-Ind oracle fast-exit and cooldown-stash rewind safety"
      ;; Exact 4K+80 silicon counterexample: lucky B=1 = 42.753 ms (thr = 43.608 ms), Wave 1 B=2 = 102.826 ms
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 102826.0 1.0 43608.0 2 #f) => #t)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 102826.0 1.0 43608.0 2 #t) => #f)
      ;; Live OverramMtpSpeculativeRoiPolicy gate: Wave-1 miss burst survives; profitable Waves 2..4 keep MTP active
      (let ((g (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g #t 1 5000.0 97826.0 0.0 42753.0 #f #t 2 #t)
        (check (speculative-roi-gate-in-cooldown? g) => #f)
        (speculative-roi-gate-observe! g #t 2 4500.0 52000.0 0.0 42753.0 #f #t 2 #t)
        (speculative-roi-gate-observe! g #t 2 4500.0 52000.0 0.0 42753.0 #f #t 2 #t)
        (speculative-roi-gate-observe! g #t 2 4500.0 52000.0 0.0 42753.0 #f #t 2 #t)
        (check (speculative-roi-gate-in-cooldown? g) => #f))
      ;; Genuine 4-wave Over-RAM loss STILL enters cooldown cleanly
      (let ((g (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (do ((i 0 (+ i 1))) ((>= i 4))
          (speculative-roi-gate-observe! g #t 1 5000.0 60000.0 0.0 42753.0 #f #t 2 #t))
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        (check (speculative-roi-gate-skip-rem g) => 16))
      ;; Zero-miss or non-Split-Ind wave STILL exits immediately on Wave 1 (`skip-rem = 128`)
      (let ((g (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g #t 1 5000.0 97826.0 0.0 42753.0 #f #t 2 #f)
        (check (speculative-roi-gate-in-cooldown? g) => #t)
        (check (speculative-roi-gate-skip-rem g) => 128))
      ;; Cooldown rewind invariant sweep: NEVER advances bp past computed KV; preserves contiguous stash
      (for-each
        (lambda (bp)
          (for-each
            (lambda (tgt)
              (for-each
                (lambda (cln)
                  (let-values (((nbp nln) (mtp-cooldown-rewind-next-state bp tgt bp cln)))
                    (check (<= nbp bp) => #t)
                    (when (<= tgt bp)
                      (check nbp => tgt)
                      (check nln => 0))
                    (when (and (> tgt bp) (<= tgt (+ bp cln)))
                      (check nbp => bp)
                      (check (+ nbp nln) => tgt))))
                '(0 1 4 16)))
            '(0 5 10 12 14 20 30)))
        '(0 10 20)))))
