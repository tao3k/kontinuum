;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/lease/belady-moe-envelope-residency.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-residency-corouting
        :tao3k/kontinuum/std/lease/belady-moe-envelope-residency)

(include "conformance-funflow-runner.ss")

(def (%mk-pool cap res-eids)
  (let ((p (create-pre-wired-pool-state 30 128 8 slice-bytes: 3345408 dense-and-kv-mib: 2005
                                        um2a-wired-budget-mib: 7500 cap-per-layer: cap)))
    (pre-wired-pool-activate-pools! p)
    (when (pair? res-eids)
      (pre-wired-pool-plan-wave! p 0 res-eids 1 #f)
      (pre-wired-pool-mark-wave-submitted! p 0 res-eids 1)
      (pre-wired-pool-complete-epoch! p 1))
    p))

(.def (StdLeaseBeladyMoeEnvelopeSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-lease-belady-moe-envelope-safety"
  source-path:          "std/lease/belady-moe-envelope-residency.ss"
  boundary-probe-id:    "std-lease-belady-moe-envelope-safety:bounds"
  concurrency-probe-id: "std-lease-belady-moe-envelope-safety:p8-storm"
  attack-probe-id:      "std-lease-belady-moe-envelope-safety:attack:swap-or-top1-drop"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((kp    (cf-jint (cf-jref st "kernelPressure")))
           (sw    (cf-jint (cf-jref st "swapoutRate")))
           (bf    (cf-jint (cf-jref st "burstFactor")))
           (alpha (cf-jint (cf-jref st "alphaQ16")))
           (pf    (cf-jbool (cf-jref st "isPrefill")))
           (live  (cf-jint (cf-jref st "liveHotSlots")))
           (cap   (cf-jint (cf-jref st "envCap")))
           (t1d   (cf-jint (cf-jref st "top1Dropped")))
           (dres  (cf-jint (cf-jref st "droppedRes")))
           (got-bf (belady-burst-factor kp sw))
           (got-fl (belady-effective-row-floor-q16 alpha (if pf 32 8) 1 1 live cap pf)))
      (cf-assert-eq! "replay-burst" got-bf bf)
      (when (or (fx= alpha 0) (and pf (fx< (fx* live 4) (fx* cap 3))))
        (cf-assert-eq! "replay-exact-fl" got-fl +hr-q16-one+))
      (cf-assert-true! "replay-row-ok"
        (belady-row-compliant? alpha (if pf 32 8) 1 1 live cap pf 4 8 3 8 0 dres t1d 0 1000 1000 #f))))

  boundary-check!:
  (lambda ()
    ;; 1. BE-1a burst factor, budget & envelope cap boundaries
    (cf-assert-eq! "bf-normal" (belady-burst-factor 0 0) 6)
    (cf-assert-eq! "bf-p1" (belady-burst-factor 1 0) 6)
    (cf-assert-eq! "bf-p2" (belady-burst-factor 2 0) 1)
    (cf-assert-eq! "bf-swap" (belady-burst-factor 0 1) 1)

    (cf-assert-eq! "cap-m2" (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 0 0) 37)
    (cf-assert-eq! "cap-hi" (belady-safe-envelope-cap 30 128 8 3345408 1954 51 12000 1638 21300 4901 0 0) 48)
    (cf-assert-eq! "cap-p2" (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 2 0) 8)
    (cf-assert-eq! "cap-sw" (belady-safe-envelope-cap 30 128 8 3345408 1954 51 9126 1638 21300 4901 0 3) 8)
    (cf-assert-eq! "cap-zero-layers" (belady-safe-envelope-cap 0 128 8 3345408 1954 51 9126 1638 21300 4901 0 0) 0)
    (cf-assert-eq! "cap-topk-ge-ne" (belady-safe-envelope-cap 30 8 8 3345408 1954 51 9126 1638 21300 4901 0 0) 0)
    (cf-assert-eq! "cap-budget-le-base" (belady-safe-envelope-cap 30 128 8 3345408 5000 500 9126 1638 4000 4000 0 0) 0)
    (cf-assert-eq! "cap-clamped-lt-topk" (belady-safe-envelope-cap 30 128 8 3345408 1954 51 4000 1638 2400 2400 0 0) 0)
    (let ((tot (belady-total-envelope-mib 30 37 3345408 1954 51))
          (bud (belady-safe-budget-mib 9126 1638 21300 4901 0 0)))
      (cf-assert-true! "tot-le-bud" (fx<= tot bud)))

    ;; 2. BE-1b cold-miss classification, WAR staging safety & micro-wave count
    (cf-assert-eq! "miss-free" (belady-classify-cold-miss 1 1 5 2 10 10 #f) 'fill-free-hot-core)
    (cf-assert-eq! "miss-promote" (belady-classify-cold-miss 0 5 3 2 10 10 #f) 'promote-hot-core)
    (cf-assert-eq! "miss-hyst-fail" (belady-classify-cold-miss 0 4 3 2 10 10 #f) 'stage-transient-bypass)
    (cf-assert-eq! "miss-epoch-unq" (belady-classify-cold-miss 0 9 3 2 11 10 #f) 'stage-transient-bypass)
    (cf-assert-eq! "miss-pinned" (belady-classify-cold-miss 0 9 3 2 10 10 #t) 'stage-transient-bypass)
    (cf-assert-true! "stage-ok" (belady-staging-write-safe? 16 16 10 10))
    (cf-assert-false! "stage-neg" (belady-staging-write-safe? -1 16 10 10))
    (cf-assert-false! "stage-over" (belady-staging-write-safe? 17 16 10 10))
    (cf-assert-false! "stage-war" (belady-staging-write-safe? 12 16 11 10))
    (cf-assert-eq! "mw-zero-cap" (belady-two-tier-microwave-count 4 0) 0)
    (cf-assert-eq! "mw-one" (belady-two-tier-microwave-count 16 16) 1)
    (cf-assert-eq! "mw-two" (belady-two-tier-microwave-count 17 16) 2)

    ;; 3. BE-1c effective row floor across prefill/speculative/B=1 regimes
    (cf-assert-eq! "fl-alpha0" (belady-effective-row-floor-q16 0 32 5 1 48 48 #t) +hr-q16-one+)
    (cf-assert-eq! "fl-cold-pf" (belady-effective-row-floor-q16 34499 32 5 1 35 48 #t) +hr-q16-one+)
    (cf-assert-true! "fl-warm-pf"
      (let ((f (belady-effective-row-floor-q16 34499 32 5 1 36 48 #t)))
        (and (fx>= f +be-prefill-min-floor-q16+) (fx< f +hr-q16-one+))))
    (cf-assert-eq! "fl-spine0" (belady-effective-row-floor-q16 34499 8 0 1 48 48 #f) +hr-q16-one+)
    (cf-assert-true! "fl-offspine" (fx< (belady-effective-row-floor-q16 34499 8 1 1 48 48 #f) +hr-q16-one+))
    (cf-assert-eq! "fl-b1-hi-alpha" (belady-effective-row-floor-q16 +hr-b1-prune-max-alpha-q16+ 1 0 1 48 48 #f) +hr-q16-one+)
    (cf-assert-true! "fl-b1-lo-alpha" (fx< (belady-effective-row-floor-q16 10000 1 0 1 48 48 #f) +hr-q16-one+))

    ;; 4. Single-pass `belady-prune-envelope-row` (exact, pruned, tie-breaking, zero-weight, error)
    (let ((p (%mk-pool 48 '(1 2 3))))
      ;; Exact alpha=0 skips zero weight only
      (let-values (((ke kw zw cd ren?)
                    (belady-prune-envelope-row p 0 '(1 2 90 91) '(0.5 0.5 0.0 -0.1) 0 48 48 2)))
        (cf-assert-eq! "row-ex-zw" zw 2)
        (cf-assert-eq! "row-ex-cd" cd 0)
        (cf-assert-true! "row-ex-ren" ren?)
        (cf-assert-eq! "row-ex-len" (length ke) 2))
      ;; Pruned B=1 with Top-1 cold (99, 0.35), 3 resident (1,2,3 = 0.15 each),
      ;; equal-weight cold tie (105, 102 = 0.05 each) + tiny cold (108 = 0.05) + zero weight (109 = 0.0)
      (let-values (((ke kw zw cd ren?)
                    (belady-prune-envelope-row p 0 '(99 1 2 3 105 102 108 109)
                                               '(0.35 0.15 0.15 0.15 0.05 0.05 0.05 0.0)
                                               10000 48 48 4)))
        (cf-assert-eq! "row-pr-zw" zw 1)
        (cf-assert-true! "row-pr-cd-pos" (fx> cd 0))
        (cf-assert-true! "row-pr-ren" ren?)
        (cf-assert-true! "row-pr-top1-kept" (if (memv 99 ke) #t #f))
        (cf-assert-true! "row-pr-res-kept" (and (memv 1 ke) (memv 2 ke) (memv 3 ke) #t))
        ;; Sum of kept weights conserved to 0.95 (original positive sum)
        (let ((s (foldl fl+ 0.0 kw)))
          (cf-assert-true! "row-pr-l1" (fl< (flabs (fl- s 0.95)) 1e-5))))
      (cf-assert-true! "row-neg-kmin"
        (cf-rejects-error? (lambda () (belady-prune-envelope-row p 0 '(1) '(1.0) 0 48 48 -1))))

      ;; 5. Zero-cons scratch-vector `belady-prune-envelope-batch!`
      ;; Speculative verify B=2: row 0 is spine (exact!), row 1 is off-spine (pruned + tie-broken cold sort + L1!)
      (let ((ids (u32vector 99 1 2 3 105 102 108 109
                            99 1 2 3 105 102 108 109))
            (ws  (f32vector 0.35 0.15 0.15 0.15 0.05 0.05 0.05 0.05
                            0.35 0.15 0.15 0.15 0.05 0.05 0.05 0.05)))
        (let-values (((zw cd rp re ren? pfp)
                      (belady-prune-envelope-batch! p 0 2 8 128 ids ws 34499 48 48 4 #f 1)))
          (cf-assert-eq! "batch-zw" zw 0)
          (cf-assert-eq! "batch-re" re 1)
          (cf-assert-eq! "batch-rp" rp 1)
          (cf-assert-true! "batch-cd-pos" (fx> cd 0))
          (cf-assert-eq! "batch-pfp-0" pfp 0)
          (cf-assert-true! "batch-ren" ren?)
          ;; Spine row 0 untouched
          (cf-assert-eq! "batch-spine-tail" (u32vector-ref ids 7) 109)
          ;; Off-spine row 1 keeps Top-1 (99) & resident (1,2,3) and drops cold tail with L1 = 1.0
          (cf-assert-eq! "batch-r1-top1" (u32vector-ref ids 8) 99)
          (let ((s1 (let lp ((k 0) (acc 0.0))
                      (if (fx= k 8) acc (lp (fx+ k 1) (fl+ acc (f32vector-ref ws (fx+ 8 k))))))))
            (cf-assert-true! "batch-r1-l1" (fl< (flabs (fl- s1 1.0)) 1e-5)))))
      ;; Warm prefill B=1 with tie-breaking cold admission (need 1 cold expert to reach target -> lower eid 102 wins over 105!)
      (let ((ids (u32vector 99 1 105 102 108 109))
            (ws  (f32vector 0.50 0.20 0.10 0.10 0.05 0.05)))
        (let-values (((zw cd rp re ren? pfp)
                      (belady-prune-envelope-batch! p 0 1 6 128 ids ws 34499 48 48 3 #t 1)))
          (cf-assert-eq! "pf-tie-rp" rp 1)
          (cf-assert-eq! "pf-tie-pfp" pfp cd)
          (cf-assert-eq! "pf-tie-lower-eid-kept" (u32vector-ref ids 3) 102)))
      ;; Exact zero-alpha wave: zero scratch allocation, all rows exact, zero-weight marked sentinel
      (let ((ids (u32vector 99 1 2 3))
            (ws  (f32vector 0.5 0.5 0.0 -1.0)))
        (let-values (((zw cd rp re ren? pfp)
                      (belady-prune-envelope-batch! p 0 1 4 128 ids ws 0 48 48 2 #t 1)))
          (cf-assert-eq! "ex-zw" zw 2)
          (cf-assert-eq! "ex-cd" cd 0)
          (cf-assert-eq! "ex-re" re 1)
          (cf-assert-eq! "ex-sentinel" (u32vector-ref ids 2) 128)))
      ;; Fail-closed dimension & buffer-length guards
      (cf-assert-true! "batch-neg-b"
        (cf-rejects-error? (lambda () (belady-prune-envelope-batch! p 0 -1 4 128 (u32vector 1 2 3 4) (f32vector 1.0 1.0 1.0 1.0) 0 48 48))))
      (cf-assert-true! "batch-zero-k"
        (cf-rejects-error? (lambda () (belady-prune-envelope-batch! p 0 1 0 128 (u32vector 1) (f32vector 1.0) 0 48 48))))
      (cf-assert-true! "batch-short-buf"
        (cf-rejects-error? (lambda () (belady-prune-envelope-batch! p 0 2 4 128 (u32vector 1 2 3 4) (f32vector 1.0 1.0 1.0 1.0) 0 48 48)))))

    ;; 6. BE-1e compliance, prefetch & system certificate + POO policies
    (let ((row-ok (belady-row-compliant? 34499 32 5 1 37 37 #t 4 8 3 5 3 0 0 0 1000 820 #t))
          (pf-ok  (belady-corouter-prefetch-safe? 4 4 4 0 0)))
      (cf-assert-true! "row-comp-ok" row-ok)
      (cf-assert-true! "pf-comp-ok" pf-ok)
      (cf-assert-false! "pf-evict-fail" (belady-corouter-prefetch-safe? 4 4 4 1 0))
      (cf-assert-false! "pf-block-fail" (belady-corouter-prefetch-safe? 4 4 4 0 1))
      (cf-assert-true! "sys-cert-ok"
        (belady-envelope-system-certified?
          30 128 8 3345408 1954 51 37 16 9126 1638 21300 4901 0 0 0 0 12 10 10 row-ok pf-ok))
      (cf-assert-false! "sys-cert-overcap"
        (belady-envelope-system-certified?
          30 128 8 3345408 1954 51 80 16 9126 1638 21300 4901 0 0 0 0 12 10 10 row-ok pf-ok))
      (cf-assert-eq! "policy-id" (.@ BeladyPreWiredPoolPolicy. policy-id) 'law36-belady-pre-wired-pool-policy)
      (cf-assert-eq! "env-policy-burst" (.@ BeladyMoeEnvelopePolicy. max-belady-burst-factor) 6)))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((p   (%mk-pool 48 '(1 2 3)))
           (ids (u32vector 99 1 2 3 105 102 108 109))
           (ws  (f32vector 0.35 0.15 0.15 0.15 0.05 0.05 0.05 0.05))
           (kp  (fxmodulo (fx+ tid iter) 3)))
      (cf-assert-eq! "w-bf" (belady-burst-factor kp 0) (if (fx>= kp 2) 1 6))
      (let-values (((_zw cd rp _re _ren? _pfp)
                    (belady-prune-envelope-batch! p 0 1 8 128 ids ws 34499 48 48 4 #t 1)))
        (cf-assert-eq! "w-rp" rp 1)
        (cf-assert-true! "w-cd" (fx> cd 0))
        (cf-assert-eq! "w-top1" (u32vector-ref ids 0) 99))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((kp    (cf-jint (cf-jref final-st "kernelPressure")))
           (sw    (cf-jint (cf-jref final-st "swapoutRate")))
           (bf    (cf-jint (cf-jref final-st "burstFactor")))
           (alpha (cf-jint (cf-jref final-st "alphaQ16")))
           (pf    (cf-jbool (cf-jref final-st "isPrefill")))
           (live  (cf-jint (cf-jref final-st "liveHotSlots")))
           (cap   (cf-jint (cf-jref final-st "envCap")))
           (t1d   (cf-jint (cf-jref final-st "top1Dropped")))
           (dres  (cf-jint (cf-jref final-st "droppedRes"))))
      ;; Live runtime clamps burst to 1 (rejecting forged burst=6 under swapout/pressure)
      (cf-assert-false! "attack-burst-clamp" (fx= (belady-burst-factor kp sw) bf))
      ;; Live runtime rejects Top-1 or resident drop
      (cf-assert-false! "attack-top1-res-reject"
        (belady-row-compliant? alpha 32 1 1 live cap pf 4 8 3 5 3 dres t1d 0 1000 820 #t))
      ;; Live runtime rejects forged high envCap under swapout/pressure
      (cf-assert-false! "attack-syscert-reject"
        (belady-envelope-system-certified?
          30 128 8 3345408 1954 51 cap 16 9126 1638 21300 4901 kp sw 0 0 12 10 10 #t #t)))))

(def (main . args)
  (conformance-funflow-main! StdLeaseBeladyMoeEnvelopeSpec. args))
