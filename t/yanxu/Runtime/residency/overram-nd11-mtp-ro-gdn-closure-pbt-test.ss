;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT & Regression Suite: Worktree-Invariant Model Identity Digest,
;;; Fail-Closed Sediment Admissibility, Zero-Hole B=1 MTP KV Pre-Sync,
;;; and Linear-Chain PLE Read-Only GDN Admission
;;; (`SchemeParallelPillarsSafety.lean` Theorems 22-26).

(import :std/test
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget
        :tao3k/kontinuum/std/lease/lexicographic-lcb-tiering
        :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
        :tao3k/kontinuum/runtime/wavefront/expert-residency-handoff
        :tao3k/kontinuum/runtime/wavefront/expert-slab-split-ind
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
        :tao3k/kontinuum/runtime/wavefront/topic-sediment-store
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-reduce-and-mtp-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver)

(export overram-nd11-mtp-ro-gdn-closure-pbt-test)

(def overram-nd11-mtp-ro-gdn-closure-pbt-test
  (test-suite "Over-RAM Worktree-Invariant Sediment, Zero-Hole B=1 MTP Pre-Sync & Linear PLE RO-GDN (Theorems 22-26)"

    (test-case "1. Theorem 22: expert-model-identity-digest is invariant across worktree prefixes and rel/abs paths"
      (let* ((d-rel  (expert-model-identity-digest "models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-wt1  (expert-model-identity-digest "/tmp/wt-alpha/.cache/models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-wt2  (expert-model-identity-digest "/Users/dev/wt-beta/.cache/models/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf"))
             (d-diff (expert-model-identity-digest "/tmp/wt-alpha/.cache/models/Gemma-4-26B-Q4_0.gguf")))
        (check (= d-rel d-wt1) => #t)
        (check (= d-wt1 d-wt2) => #t)
        (check (= d-wt1 d-diff) => #f)
        (check (not (= d-wt1 0)) => #t)))

    (test-case "2. Theorem 23: digest-admissible sediment check breaks stale-file 0-calib double-deadlock"
      (let* ((tmp-dir "/tmp/kont-sediment-adm-test")
             (sed-p   (string-append tmp-dir "/nd11-test.sexp"))
             (stale-d 1111111111111111)
             (live-d  (expert-model-identity-digest "/tmp/any-wt/TestModel-Q4.gguf"))
             (pay     (list (list (list (cons 0 10) (cons 1 8)) (list (cons 2 9))))))
        (check (expert-sediment-save! sed-p stale-d 2 16 #t 0 0 0 pay) => #t)
        ;; Stale legacy digest file exists on disk, yet MUST fail admissibility -> triggers bounded calibration (> 0)!
        (check (host-storage-file-exists? sed-p) => #t)
        (let* ((adm-stale? (expert-sediment-file-admissible? sed-p live-d 2 16 #t))
               (cal-stale  (silence-warm-overram-calib-tokens adm-stale? 0 64)))
          (check adm-stale? => #f)
          (check (and (fx>= cal-stale 1) (fx<= cal-stale 8)) => #t))
        ;; Re-saved with canonical worktree-invariant digest -> admissible across any worktree, 0 cold calib!
        (check (expert-sediment-save! sed-p live-d 2 16 #t 0 0 0 pay) => #t)
        (let* ((adm-live? (expert-sediment-file-admissible?
                            sed-p (expert-model-identity-digest "/other/worktree/TestModel-Q4.gguf") 2 16 #t))
               (cal-live  (silence-warm-overram-calib-tokens adm-live? 0 64)))
          (check adm-live? => #t)
          (check cal-live => 0))))

    (test-case "3. Theorem 24: mtp-b1-presync-required? preserves inductive base-pos + 1 == main-pos across B=1 waves"
      ;; Aligned state before Wave 0 (main-pos=24, base-pos=23, dr=0) -> pre-sync required!
      (check (mtp-kv-aligned? 23 24) => #t)
      (check (mtp-b1-presync-required? 23 24 0 4096) => #t)
      ;; After pre-sync (base-pos -> 24) + B=1 target wave (main-pos -> 25), alignment holds inductively!
      (check (mtp-kv-aligned? 24 25) => #t)
      ;; On any speculative MTP wave (dr > 0), pre-sync MUST be #f (zero duplicate KV writes!)
      (check (mtp-b1-presync-required? 24 25 1 4096) => #f)
      (check (mtp-b1-presync-required? 24 25 3 4096) => #f)
      ;; On desynced state (base-pos=23, main-pos=25) or near max-seq, fails closed cleanly!
      (check (mtp-b1-presync-required? 23 25 0 4096) => #f)
      (check (mtp-b1-presync-required? 4094 4095 0 4096) => #f)
      ;; Planner b1-presync hook fires cleanly and releases without error
      (let* ((p (create-jacobi-lookahead-planner 0 0))
             (seen '()))
        (check (jacobi-planner-set-b1-presync-fn! p (lambda (tk) (set! seen (cons tk seen)))) => #t)
        (jacobi-planner-sync-b1-pre! p 42)
        (jacobi-planner-sync-b1-pre! p 99)
        (check (reverse seen) => '(42 99))))

    (test-case "4. Theorem 25: jacobi-ro-gdn-linear-ple-admissible? unlocks linear B=2..8 on PLE while blocking trees"
      ;; Qwen4-35B-A3B: has-rec=#t, has-ple=#t, linear chain (is-tree=#f) for B in 2..8 -> ADMITTED!
      (do ((b 2 (fx+ b 1))) ((fx> b 8))
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #t #f) => #t)
        ;; Branching trees on PLE MUST stay strictly forbidden!
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #t #t) => #f)
        ;; Non-PLE recurrent models allow both linear and branching trees
        (check (jacobi-ro-gdn-linear-ple-admissible? #t b #f #t) => #t))
      ;; B=1 and B>8 and non-recurrent stay #f
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 1 #t #f) => #f)
      (check (jacobi-ro-gdn-linear-ple-admissible? #t 9 #t #f) => #f)
      (check (jacobi-ro-gdn-linear-ple-admissible? #f 2 #f #f) => #f))

    (test-case "5. Theorem 28: epistemic-session-extract-sediment-layer-scores parses topic-sediment-export-records alists"
      (let* ((nl 2) (ne 8)
             (l0 (make-s32vector ne 0))
             (l1 (make-s32vector ne 0))
             (_  (begin (s32vector-set! l0 3 120) (s32vector-set! l0 5 80)
                        (s32vector-set! l1 1 200) (s32vector-set! l1 7 50)))
             (cfg (nd13-resolve-sediment-config #f))
             (raw (list (list 11 1 1 99 '(7) 3 5 (vector l0 l1) 1 0)))
             (recs (topic-sediment-export-records 12345 nl ne 5 cfg raw)))
        (check (fx> (length recs) 0) => #t)
        (let-values (((sv tot) (epistemic-session-extract-sediment-layer-scores recs nl ne)))
          (check (fx> tot 0) => #t)
          (check (s32vector-ref (vector-ref sv 0) 3) => 120)
          (check (s32vector-ref (vector-ref sv 0) 5) => 80)
          (check (s32vector-ref (vector-ref sv 1) 1) => 200)
          (check (s32vector-ref (vector-ref sv 1) 7) => 50)
          (check (s32vector-ref (vector-ref sv 0) 0) => 0))))

    (test-case "6. Theorem 29: overram-wave-roi-cold? exempts 1-time Split-Ind 1-CB PSO compile while charging fallback"
      (check (overram-wave-roi-cold? #t #t #t #t) => #t)
      (check (overram-wave-roi-cold? #t #t #t #f) => #f)
      (check (overram-wave-roi-cold? #f #t #t #t) => #f)
      (check (overram-wave-roi-cold? #t #t #f #f) => #t)
      (check (overram-wave-roi-cold? #t #f #t #f) => #t))

    (test-case "7. Theorems 30-31: split-ind-mark-recur-saved-flag enables GDN+PLE replay & decode batch floor preserves 0-ULP"
      (check (split-ind-mark-recur-saved-flag #t 420 420) => 1)
      (check (split-ind-mark-recur-saved-flag #t 200 420) => 0)
      (check (split-ind-mark-recur-saved-flag #f 420 420) => 0)
      (check (split-ind-row-floor-q16 2 0 45430 65536) => 65536)
      (check (split-ind-row-floor-q16 2 1 45430 65536) => 65536)
      (check (split-ind-row-floor-q16 2 0 45430 45430) => 45430)
      (check (split-ind-row-floor-q16 2 1 45430 45430) => 39322))

    (test-case "8. Theorems 32-33: O(1) Split-Ind suffix slice bounds & residency-gated full 1-CB batch admission"
      (check (split-ind-suffix-slice-nd 1 120) => 120)
      (check (split-ind-suffix-slice-nd 45 120) => 76)
      (check (split-ind-suffix-slice-nd 119 120) => 2)
      (check (split-ind-suffix-slice-nd 0 120) => 0)
      (check (split-ind-suffix-slice-nd 120 120) => 0)
      ;; High residency (75%+) or consec-clean >= 1 -> full 1-CB admitted
      (check (split-ind-full-1cb-batch-admissible? 2 45430 192 256 0) => #t)
      (check (split-ind-full-1cb-batch-admissible? 2 45430 122 256 1) => #t)
      ;; Over-RAM 47.6% with consec-clean = 0 -> Mode-B superblocks (no O(M^2) full-40 miss storm)
      (check (split-ind-full-1cb-batch-admissible? 2 45430 122 256 0) => #f)
      ;; ZeroUlpExactCert (65536) -> never full 1-CB bypass
      (check (split-ind-full-1cb-batch-admissible? 2 65536 256 256 5) => #f))

    (test-case "9. Law OMR-1 & OMR-2: decode-untouched dynamic slot exits Schmitt-Core to Halo & cold expert enters"
      ;; Untouched slot (`dt=0`) accumulates decode waves even when Split-Ind keeps tick-misses=0
      (check (handoff-victim-effective-misses 0 0 12) => 12)
      (check (handoff-victim-effective-misses 0 5 12) => 12)
      (check (handoff-victim-effective-misses 0 0 400) => 256)
      ;; Decode-touched slot (`dt>0`) preserves exact tick-misses (protected from wave aging)
      (check (handoff-victim-effective-misses 1 0 50) => 0)
      (check (handoff-victim-effective-misses 1 7 50) => 7)
      ;; Exact Lean 4 OMR-2c parity: untouched f=4 exits Schmitt-Core (< 3500), wtc=2/gf=10 enters (>= 5000)
      (let* ((lcb-old  (empirical-bayes-beta-lcb-bp 1 1 4 0 256))
             (lcb-new  (empirical-bayes-beta-lcb-bp 1 1 4 (handoff-victim-effective-misses 0 0 12) 256))
             (lcb-cand (empirical-bayes-beta-lcb-bp 2 1 10 2 256)))
        (check (schmitt-core-admitted? #t lcb-old 5000 3500) => #t)
        (check (schmitt-core-admitted? #t lcb-new 5000 3500) => #f)
        (check (schmitt-core-admitted? #f lcb-cand 5000 3500) => #t)))

    (test-case "10. Law OMR-3: overram-midturn-quiescent-promote-admissible? enforces Over-RAM, cooldown, misses & calm UMA"
      ;; Admitted strictly on Over-RAM + >=12 waves + >=24 misses + calm UMA (swp=0, press=0)
      (check (overram-midturn-quiescent-promote-admissible? #t 12 24 0 0) => #t)
      (check (overram-midturn-quiescent-promote-admissible? #t 20 50 0 0) => #t)
      ;; In-RAM, swapout, pressure, cooldown, or low-miss -> strictly #f
      (check (overram-midturn-quiescent-promote-admissible? #f 20 50 0 0) => #f)
      (check (overram-midturn-quiescent-promote-admissible? #t 11 50 0 0) => #f)
      (check (overram-midturn-quiescent-promote-admissible? #t 20 23 0 0) => #f)
      (check (overram-midturn-quiescent-promote-admissible? #t 20 50 1 0) => #f)
      (check (overram-midturn-quiescent-promote-admissible? #t 20 50 0 1) => #f))

    (test-case "11. Law OMR-5: split-ind-subrange-is-prefill? preserves enclosing decode identity on interior recoveries"
      ;; Interior Split-Ind recovery (`sub-lm? = #f`) inside decode wave (`wave-lm? = #t`, B=2..16) -> NOT prefill!
      (check (split-ind-subrange-is-prefill? #f #t #f 2 16) => #f)
      (check (split-ind-subrange-is-prefill? #f #t #f 8 16) => #f)
      (check (split-ind-subrange-is-prefill? #f #t #f 16 16) => #f)
      ;; Genuine prefill (`wave-lm? = #f`, `sub-lm? = #f`, not fused) -> prefill preserved!
      (check (split-ind-subrange-is-prefill? #f #f #f 2 16) => #t)
      (check (split-ind-subrange-is-prefill? #f #f #f 64 16) => #t)
      ;; Fused spine or large batch > corouted-max-batch behave identically to wave-gov-is-prefill-wave?
      (check (split-ind-subrange-is-prefill? #t #f #f 64 16) => #f)
      (check (split-ind-subrange-is-prefill? #f #t #f 32 16) => #t))

    (test-case "12. Law OMR-6: split-ind-rate-gated-bailout? protects cold pools while eliminating warm-wave cliffs"
      ;; Cold pool: 10 misses by layer 15 (10/16 = 62.5% > 50%) with 24 layers left -> bailout!
      (check (split-ind-rate-gated-bailout? 10 15 40 10) => #t)
      ;; Warm pool: 10 misses by layer 20 (10/21 = 47.6% <= 50%) -> NO bailout!
      (check (split-ind-rate-gated-bailout? 10 20 40 10) => #f)
      ;; Warm pool: 10 misses by layer 29 (10/30 = 33.3%) -> NO bailout!
      (check (split-ind-rate-gated-bailout? 10 29 40 10) => #f)
      ;; Near end of model (< 3 layers left: mk=37, m=40 -> rem=2) -> NO bailout even if miss rate > 50%!
      (check (split-ind-rate-gated-bailout? 25 37 40 10) => #f)
      ;; Below max-mm -> NO bailout!
      (check (split-ind-rate-gated-bailout? 9 10 40 10) => #f))

    (test-case "13. Law OMR-7: overram-calm-burst-upper-cap unlocks Near-RAM 72% on calm E=256 while failing closed"
      ;; Calm UMA (press=0, swp=0): E=256, K=8, bm=16, near=72% -> 184 (unlocked from 128!)
      (check (overram-calm-burst-upper-cap 256 8 16 72 0 0) => 184)
      ;; E=128 stays at 128 (100%)
      (check (overram-calm-burst-upper-cap 128 8 16 72 0 0) => 128)
      ;; Any kernel pressure or swapout -> strictly fails closed to min(E, K * bm) = 128!
      (check (overram-calm-burst-upper-cap 256 8 16 72 1 0) => 128)
      (check (overram-calm-burst-upper-cap 256 8 16 72 0 1) => 128)
      ;; Never exceeds E even if near-pct > 100
      (check (overram-calm-burst-upper-cap 256 8 16 150 0 0) => 256))

    (test-case "14. Law OMR-8: base-reduce-and-mtp-ops emits zero duplicate kernels & base KMSL symbol seal active"
      (let* ((ast (emit-base-reduce-and-mtp-ops-ast))
             (names (let lp ((xs ast) (acc '()))
                      (if (null? xs) acc
                        (let ((item (car xs)))
                          (lp (cdr xs)
                              (if (and (pair? item) (eq? (car item) 'kernel) (pair? (cdr item)))
                                (cons (cadr item) acc)
                                acc))))))
             (count-sym (lambda (s)
                          (let lp ((xs names) (c 0))
                            (if (null? xs) c (lp (cdr xs) (if (eq? (car xs) s) (fx+ c 1) c)))))))
        (check (count-sym 'mg_moe_gu_split_q4_k) => 1)
        (check (count-sym 'mg_moe_down_q6_k) => 1)
        (check (and (member "mg_moe_gu_split_q4_k" (kmsl-required-base-symbols)) #t) => #t)
        (check (and (member "mg_moe_down_q6_k" (kmsl-required-base-symbols)) #t) => #t)
        (check (kmsl-symbol-seal-admissible? 42 42 0 99) => #f)
        (check (kmsl-symbol-seal-admissible? 42 42 99 99) => #t)))

    (test-case "15. Laws OMR-9 & OMR-10: strict zero-miss consec-clean & non-punitive hit-gated wave-end cooldown"
      ;; Strict zero-miss consec-clean (`OMR-9`): misses=0 increments, misses>=1 or bailed resets to 0!
      (check (split-ind-next-consec-clean 0 #f 0) => 1)
      (check (split-ind-next-consec-clean 2 #f 0) => 3)
      (check (split-ind-next-consec-clean 2 #f 1) => 0)
      (check (split-ind-next-consec-clean 2 #t 0) => 0)
      ;; Hit-gated wave-end cooldown (`OMR-10`): hits>0 -> 0 cooldown, hits=0 -> preserves raw-cd!
      (check (split-ind-wave-end-cooldown 7 4) => 0)
      (check (split-ind-wave-end-cooldown 1 4) => 0)
      (check (split-ind-wave-end-cooldown 0 4) => 4)
      (check (split-ind-wave-end-cooldown 0 0) => 0))))
