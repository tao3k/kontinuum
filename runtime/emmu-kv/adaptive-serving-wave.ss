;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Hexagonal Policy Owner for ADR-0114:
;;;   Adaptive Inline-vs-Async UMA Head Dispatch Governor & Closed-Loop Surgical
;;;   CEGAR Audit-Exact Escalation (`runtime/emmu-kv/adaptive-serving-wave.ss`,
;;;   `Runtime.emmu +adaptive-serving-wave`).
;;;
;;; Pure Hexagonal Yuanxu DI:
;;;   - ZERO static imports of sibling `./runtime/` modules (composes backbone,
;;;     LM-Head, and CEGAR merge via explicit higher-order function injection!).
;;;   - ZERO hardcoded model names or layer counts; ZERO `getenv()`.

(import (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-spawn))
(export AdaptiveServingGovernorPolicy
        make-adaptive-serving-governor-policy
        adaptive-serving-governor-policy?
        select-adaptive-head-dispatch-mode
        plan-cegar-surgical-escalation
        admit-adaptive-serving-wave?
        execute-adaptive-closed-loop-cegar-wave!
        format-unified-wave-sse-frames)

(defstruct AdaptiveServingGovernorPolicy
  (spawn-overhead-us max-surgical-rounds min-headroom-mib audit-exact?)
  transparent: #t)

(def (make-adaptive-serving-governor-policy
      spawn-overhead-us: (spawn-overhead-us : :fixnum := 1500)
      max-surgical-rounds: (max-surgical-rounds : :fixnum := 1)
      min-headroom-mib: (min-headroom-mib : :fixnum := 1024)
      audit-exact?: (audit-exact? : :boolean := #f))
  (unless (>= spawn-overhead-us 0)
    (error "make-adaptive-serving-governor-policy: spawn-overhead-us must be >= 0" spawn-overhead-us))
  (unless (and (>= max-surgical-rounds 1) (<= max-surgical-rounds 2))
    (error "make-adaptive-serving-governor-policy: max-surgical-rounds must be in 1..2" max-surgical-rounds))
  (unless (>= min-headroom-mib 0)
    (error "make-adaptive-serving-governor-policy: min-headroom-mib must be >= 0" min-headroom-mib))
  (make-AdaptiveServingGovernorPolicy
   spawn-overhead-us max-surgical-rounds min-headroom-mib audit-exact?))

(def (adaptive-serving-governor-policy? x)
  (AdaptiveServingGovernorPolicy? x))

;; Empirically-grounded dominant inline-vs-async UMA head dispatch selector:
;;   inline_us = gpu_wave_us + est_lmhead_us
;;   async_us  = max(gpu_wave_us, est_lmhead_us) + spawn_overhead_us
;; Strictly guarantees `chosen_us <= min(inline_us, async_us)` in nominal mode,
;; and strictly forces `'inline` in Audit-Exact mode for determinism.
(def (select-adaptive-head-dispatch-mode
      (pol : AdaptiveServingGovernorPolicy)
      (gpu-wave-us : :fixnum)
      (est-lmhead-us : :fixnum))
  (unless (> gpu-wave-us 0)
    (error "select-adaptive-head-dispatch-mode: gpu-wave-us must be > 0" gpu-wave-us))
  (unless (>= est-lmhead-us 0)
    (error "select-adaptive-head-dispatch-mode: est-lmhead-us must be >= 0" est-lmhead-us))
  (let* ((spawn-us  (AdaptiveServingGovernorPolicy-spawn-overhead-us pol))
         (audit?    (AdaptiveServingGovernorPolicy-audit-exact? pol))
         (inline-us (+ gpu-wave-us est-lmhead-us))
         (async-us  (+ (max gpu-wave-us est-lmhead-us) spawn-us))
         (use-async? (and (not audit?) (< async-us inline-us)))
         (mode      (if use-async? 'async-overlap 'inline))
         (chosen-us (if use-async? async-us inline-us)))
    (list (cons 'dispatch-mode mode)
          (cons 'inline-cost-us inline-us)
          (cons 'async-cost-us async-us)
          (cons 'chosen-cost-us chosen-us)
          (cons 'saved-us (- (if use-async? inline-us async-us) chosen-us)))))

;; Closed-loop surgical CEGAR escalation plan (`<= 1` surgical round, deterministic termination).
(def (plan-cegar-surgical-escalation
      (pol : AdaptiveServingGovernorPolicy)
      (n-reqs : :fixnum)
      (dirty-count : :fixnum))
  (unless (and (> n-reqs 0) (<= n-reqs 256))
    (error "plan-cegar-surgical-escalation: n-reqs must be in 1..256" n-reqs))
  (unless (and (>= dirty-count 0) (<= dirty-count n-reqs))
    (error "plan-cegar-surgical-escalation: dirty-count out of range" dirty-count n-reqs))
  (let* ((audit? (AdaptiveServingGovernorPolicy-audit-exact? pol))
         (eff-dirty (if audit? n-reqs dirty-count))
         (eff-clean (- n-reqs eff-dirty))
         (rounds    (if (> eff-dirty 0) 1 0)))
    (list (cons 'surgical-rounds rounds)
          (cons 'eff-dirty-count eff-dirty)
          (cons 'eff-clean-frozen eff-clean)
          (cons 'require-q4k-lock (> eff-dirty 0)))))

;; Multi-session serving wave admission gate (fail-closed on tenant=0, empty subspace, RAM/pressure).
(def (admit-adaptive-serving-wave?
      (pol : AdaptiveServingGovernorPolicy)
      (tenant-domain : :fixnum)
      (n-reqs : :fixnum)
      (seq-len : :fixnum)
      (vocab-size : :fixnum)
      (cand-count : :fixnum)
      (live-avail-mib : :fixnum)
      (os-pressure-level : :fixnum))
  (and (> tenant-domain 0)
       (> n-reqs 0) (<= n-reqs 256)
       (> seq-len 0) (<= (* n-reqs seq-len) 4096)
       (> vocab-size 0) (> cand-count 0) (<= cand-count 4096) (<= cand-count vocab-size)
       (>= live-avail-mib (AdaptiveServingGovernorPolicy-min-headroom-mib pol))
       (< os-pressure-level 3)))

;; Execute the complete closed-loop adaptive serving wave:
;;   1. Chooses `'inline` vs `'async-overlap` via dominant UMA crossover governor.
;;   2. Runs fast backbone + sparse LM-Head (either inline zero-spawn or async overlapped).
;;   3. Inspects `dirty-count`: if `0`, commits immediately with 0 surgical recompute!
;;      If `> 0`, invokes `(audit-verify-fn)` (real Audit-Exact Q4_K pass) and merges via
;;      `(merge-clean-freeze-fn fast-ids fast-scores ver-ids ver-scores dirty-mask n-reqs)`
;;      so clean slots stay 0-ULP frozen while dirty slots receive exact Q4_K outputs!
(def (execute-adaptive-closed-loop-cegar-wave!
      (pol : AdaptiveServingGovernorPolicy)
      (gpu-wave-us : :fixnum)
      (est-lmhead-us : :fixnum)
      (n-reqs : :fixnum)
      fast-backbone-fn
      fast-head-fn
      prev-y-logical
      audit-verify-fn
      merge-clean-freeze-fn)
  (let* ((dplan (select-adaptive-head-dispatch-mode pol gpu-wave-us est-lmhead-us))
         (mode  (cdr (assq 'dispatch-mode dplan)))
         (bb-res #f)
         (hd-res #f))
    (if (and (eq? mode 'async-overlap) prev-y-logical)
        (let* ((th (host-thread-spawn (lambda () (fast-head-fn prev-y-logical))))
               (bb (fast-backbone-fn))
               (hd (host-thread-join! th)))
          (set! bb-res bb)
          (set! hd-res hd))
        (let* ((bb (fast-backbone-fn))
               (hd (fast-head-fn (cdr (assq 'y-out bb)))))
          (set! bb-res bb)
          (set! hd-res hd)))
    (let* ((dirty-cnt (cdr (assq 'dirty-count hd-res)))
           (cplan     (plan-cegar-surgical-escalation pol n-reqs dirty-cnt))
           (rounds    (cdr (assq 'surgical-rounds cplan))))
      (if (= rounds 0)
          (list (cons 'dispatch-mode mode)
                (cons 'dispatch-plan dplan)
                (cons 'cegar-plan cplan)
                (cons 'backbone bb-res)
                (cons 'head hd-res)
                (cons 'final-ids (cdr (assq 'top1-ids hd-res)))
                (cons 'final-scores (cdr (assq 'top1-scores hd-res)))
                (cons 'upgraded-count 0))
          (let* ((ver-hd (audit-verify-fn))
                 (mres   (merge-clean-freeze-fn
                          (cdr (assq 'top1-ids hd-res))
                          (cdr (assq 'top1-scores hd-res))
                          (cdr (assq 'top1-ids ver-hd))
                          (cdr (assq 'top1-scores ver-hd))
                          (cdr (assq 'dirty-mask hd-res))
                          n-reqs)))
            (list (cons 'dispatch-mode mode)
                  (cons 'dispatch-plan dplan)
                  (cons 'cegar-plan cplan)
                  (cons 'backbone bb-res)
                  (cons 'head hd-res)
                  (cons 'verified-head ver-hd)
                  (cons 'final-ids (cdr (assq 'final-ids mres)))
                  (cons 'final-scores (cdr (assq 'final-scores mres)))
                  (cons 'upgraded-count (cdr (assq 'upgraded-count mres)))))))))

;; Format deterministic SSE `text/event-stream` lines for each verified tail token.
(def (format-unified-wave-sse-frames
      (final-ids : :u32vector)
      (final-scores : :f32vector)
      (mode : :symbol)
      (upgraded-count : :fixnum))
  (let* ((n (u32vector-length final-ids))
         (parts
          (let loop ((i 0) (acc '()))
            (if (= i n)
                (reverse acc)
                (let ((tid (u32vector-ref final-ids i))
                      (sc  (f32vector-ref final-scores i)))
                  (loop (+ i 1)
                        (cons (string-append
                               "data: {\"req\":" (number->string i)
                               ",\"token_id\":" (number->string tid)
                               ",\"score\":" (number->string sc)
                               ",\"mode\":\"" (symbol->string mode) "\""
                               ",\"cegar_upgraded\":" (number->string upgraded-count)
                               "}\n\n")
                              acc)))))))
    (apply string-append (append parts (list "data: [DONE]\n\n")))))
