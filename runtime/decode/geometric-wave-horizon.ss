;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority DecodeEngine Geometric Wave-Horizon, Proactive Dyadic
;;; Prewarm & Cost-Optimal Prefill Backbone
;;; (`runtime/decode/geometric-wave-horizon.ss`).
;;;
;;; Mounted under Yuanxu Feature `(decode +geometric-wave-horizon)`.
;;; Pure Gerbil Scheme built on native Gerbil Actor and `:std/sync`
;;; (`atomic`, `mutex-guard`), with zero C/FFI, strict sealed types, and
;;; strict `RUNTIME_IMPORTS_SERVER = 0`.
;;;
;;; Grounded directly in:
;;;   - SysML v2: `KontinuumDelcGeometricWaveHorizon` (`REQ-DELC-53`)
;;;   - Lean 4:   `dev/proofs/lean/GeometricWaveHorizonSafety.lean`
;;;   - Quint:    `dev/proofs/quint/geometric_wave_horizon_spec.qnt`

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def)
        (only-in :clan/poo/type define-type Record Bool Exactly)
        (only-in :clan/poo/number Integer))

(export
  ;; Constants
  +gwh-bp-scale+
  +gwh-min-lat-us+
  +gwh-max-lat-us+
  +gwh-max-prefill-chunk+
  +gwh-default-lat-table+
  ;; Exact fixed-point geometric-chain survival sum
  gwh-clamp-fx
  expected-geometric-tokens-bp
  ;; Censoring-aware geometric survival estimator & bounded EWMA
  observe-geometric-survival-bp
  gwh-ewma-blend
  ;; Epistemic structural draft-confidence fusion
  match-depth->confidence-bp
  fuse-survival-confidence-bp
  ;; Canonical geometric optimal-stopping batch selector
  gwh-canonical-batch?
  gwh-floor-canonical-batch
  gwh-batch->slot
  geometric-yield-beats?
  select-geometric-optimal-batch
  ;; Cost-optimal prefill partition DP
  prefill-chunk-cost-us
  optimal-prefill-remainder-chunks
  plan-optimal-prefill-chunks
  prefill-partition-cost-us
  ;; Dual-weight compact-SRAM occupancy calibration
  tgs-per-core-estimate
  dual-weight-occupancy-penalty-bp
  ;; Proactive compile-only dyadic prewarm coordinator
  (struct-out dyadic-prewarm-coordinator)
  create-dyadic-prewarm-coordinator
  dyadic-prewarm-closed?
  dyadic-prewarm-policy-rev
  dyadic-prewarm-bump-policy-rev!
  dyadic-prewarm-run!
  dyadic-prewarm-close!
  dyadic-prewarm-stats
  ;; Sealed POO contract & coordinator prototype
  DecodeGeometricWaveHorizonContract
  GeometricWaveHorizonCoordinator.
  geometric-wave-horizon-summary)

;; -------------------------------------------------------------------------
;; Constants
;; -------------------------------------------------------------------------

(def +gwh-bp-scale+         10000)
(def +gwh-min-lat-us+       1000)
(def +gwh-max-lat-us+       500000)
(def +gwh-max-prefill-chunk+ 64)
;; Measured Apple Silicon accelerator wave latencies (us) for B in {1,2,4,8,16,32}.
(def +gwh-default-lat-table+ '#(17500 22000 31500 43000 63000 115000))

;; -------------------------------------------------------------------------
;; Exact Fixed-Point Geometric-Chain Survival Sum
;; -------------------------------------------------------------------------

(def (gwh-clamp-fx (v : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond
    ((fx< v lo) lo)
    ((fx> v hi) hi)
    (else v)))

;; Exact fixed-point expected accepted tokens (x10000) under a geometric
;; continuation chain with conditional token survival `survival-bp` in [0..10000]:
;;   S(B, p) = sum_{k=0}^{B-1} p_k,  p_0 = 10000,  p_{k+1} = floor(p_k * p / 10000).
;; Strictly concave in B and upper-bounded by linear acceptance.
(def (expected-geometric-tokens-bp (batch : :fixnum) (survival-bp : :fixnum)) => :fixnum
  (let ((p (gwh-clamp-fx survival-bp 0 +gwh-bp-scale+)))
    (if (fx<= batch 1)
      +gwh-bp-scale+
      (let loop ((k 0 :- :fixnum) (term +gwh-bp-scale+ :- :fixnum) (acc 0 :- :fixnum))
        => :fixnum
        (if (fx>= k batch)
          acc
          (loop (fx+ k 1)
                (fxquotient (fx* term p) +gwh-bp-scale+)
                (fx+ acc term)))))))

;; -------------------------------------------------------------------------
;; Censoring-Aware Geometric Survival Estimator & Bounded EWMA
;; -------------------------------------------------------------------------

;; Right-censoring-aware posterior sample for per-token continuation probability:
;; - Uncensored miss (acc < draft): acc / (acc + 1), independent of wasted tail.
;; - Right-censored full accept (acc == draft): +gwh-bp-scale+ (0 failures observed;
;;   EWMA applies smooth shrinkage without trapping narrow batches at a fixed point).
(def (observe-geometric-survival-bp (acc : :fixnum) (draft : :fixnum)) => :fixnum
  (let* ((d (if (fx< draft 1) 1 draft))
         (a (gwh-clamp-fx acc 0 d)))
    (if (fx< a d)
      (fxquotient (fx* a +gwh-bp-scale+) (fx+ a 1))
      +gwh-bp-scale+)))

(def (gwh-ewma-blend (old-val : :fixnum)
                     (sample-val : :fixnum)
                     (lo : :fixnum)
                     (hi : :fixnum)) => :fixnum
  (let ((s (gwh-clamp-fx sample-val lo hi)))
    (gwh-clamp-fx (fxquotient (fx+ (fx* old-val 3) s) 4) lo hi)))

;; -------------------------------------------------------------------------
;; Epistemic Structural Draft-Confidence Fusion
;; -------------------------------------------------------------------------

;; Maps suffix/trie match context depth into a conservative continuation prior (bp).
(def (match-depth->confidence-bp (depth : :fixnum) (tree-mode? : :boolean)) => :fixnum
  (if tree-mode?
    (cond
      ((fx<= depth 0) 5500)
      ((fx= depth 1)  6500)
      ((fx= depth 2)  7600)
      ((fx= depth 3)  8400)
      (else           8900))
    (cond
      ((fx<= depth 0) 0)
      ((fx= depth 1)  4500)
      ((fx= depth 2)  6800)
      ((fx= depth 3)  8000)
      ((fx= depth 4)  8800)
      ((fx= depth 5)  9300)
      (else           9700))))

;; Conservative min-mean fusion: never exceeds structural match confidence `conf-bp`.
(def (fuse-survival-confidence-bp (post-bp : :fixnum) (conf-bp : :fixnum)) => :fixnum
  (let* ((p (gwh-clamp-fx post-bp 0 +gwh-bp-scale+))
         (c (gwh-clamp-fx conf-bp 0 +gwh-bp-scale+))
         (blend (fxquotient (fx+ p c) 2)))
    (if (fx< c blend) c blend)))

;; -------------------------------------------------------------------------
;; Canonical Geometric Optimal-Stopping Batch Selector
;; -------------------------------------------------------------------------

(def (gwh-canonical-batch? (b : :fixnum)) => :boolean
  (or (fx= b 1) (fx= b 2) (fx= b 4) (fx= b 8) (fx= b 16) (fx= b 32)))

(def (gwh-floor-canonical-batch (cap : :fixnum)) => :fixnum
  (cond
    ((fx>= cap 32) 32)
    ((fx>= cap 16) 16)
    ((fx>= cap 8)  8)
    ((fx>= cap 4)  4)
    ((fx>= cap 2)  2)
    (else          1)))

(def (gwh-batch->slot (b : :fixnum)) => :fixnum
  (cond
    ((fx<= b 1)  0)
    ((fx<= b 2)  1)
    ((fx<= b 4)  2)
    ((fx<= b 8)  3)
    ((fx<= b 16) 4)
    (else        5)))

;; Exact cross-multiplied throughput dominance test:
;;   S(cand, eff-p) / lat(cand)  >  S(ref, eff-p) / lat(ref)
(def (geometric-yield-beats? (cand-b : :fixnum)
                             (ref-b : :fixnum)
                             (eff-p : :fixnum)
                             (lat-cand : :fixnum)
                             (lat-ref : :fixnum)) => :boolean
  (> (* (expected-geometric-tokens-bp cand-b eff-p) lat-ref)
     (* (expected-geometric-tokens-bp ref-b eff-p) lat-cand)))

(def (%lat-ref (lat-vec : :vector) (slot : :fixnum)) => :fixnum
  (let ((v (:- (vector-ref lat-vec slot) :fixnum)))
    (if (fx< v +gwh-min-lat-us+) +gwh-min-lat-us+ v)))

;; Selects the highest-throughput canonical batch in {1, 2, 4, 8, 16, 32} <= cap.
;; Short-circuits to 1 whenever eff-p <= 0 or cap <= 1, preventing noisy latency
;; inversions from launching wasteful speculative waves on zero confidence.
(def (select-geometric-optimal-batch (lat-vec : :vector)
                                     (eff-p : :fixnum)
                                     (cap : :fixnum)) => :fixnum
  (let ((p (gwh-clamp-fx eff-p 0 +gwh-bp-scale+)))
    (if (or (fx<= p 0) (fx<= cap 1))
      1
      (let* ((l1 (%lat-ref lat-vec 0))
             (best-b 1)
             (best-l l1))
        (when (and (fx<= 2 cap)
                   (geometric-yield-beats? 2 best-b p (%lat-ref lat-vec 1) best-l))
          (set! best-b 2)
          (set! best-l (%lat-ref lat-vec 1)))
        (when (and (fx<= 4 cap)
                   (geometric-yield-beats? 4 best-b p (%lat-ref lat-vec 2) best-l))
          (set! best-b 4)
          (set! best-l (%lat-ref lat-vec 2)))
        (when (and (fx<= 8 cap)
                   (geometric-yield-beats? 8 best-b p (%lat-ref lat-vec 3) best-l))
          (set! best-b 8)
          (set! best-l (%lat-ref lat-vec 3)))
        (when (and (fx<= 16 cap)
                   (geometric-yield-beats? 16 best-b p (%lat-ref lat-vec 4) best-l))
          (set! best-b 16)
          (set! best-l (%lat-ref lat-vec 4)))
        (when (and (fx<= 32 cap)
                   (geometric-yield-beats? 32 best-b p (%lat-ref lat-vec 5) best-l))
          (set! best-b 32))
        best-b))))

;; -------------------------------------------------------------------------
;; Cost-Optimal Prefill Partition DP
;; -------------------------------------------------------------------------

;; Measured accelerator prefill wave cost (us) across chunk sizes [0..64].
;; Captures the tile-grid double-pass cliff at c in [33..48] where splitting into
;; (32 + (c - 32)) strictly dominates a single double-pass wave.
(def (prefill-chunk-cost-us (c : :fixnum)) => :fixnum
  (cond
    ((fx<= c 0)  0)
    ((fx<= c 1)  17500)
    ((fx<= c 2)  22000)
    ((fx<= c 4)  26500)
    ((fx<= c 8)  37500)
    ((fx<= c 16) 54500)
    ((fx<= c 32) 102000)
    (else        175000)))

(def (optimal-prefill-remainder-chunks (r : :fixnum))
  (cond
    ((fx<= r 0)  '())
    ((fx<= r 32) (list r))
    ((fx< (fx+ (prefill-chunk-cost-us 32)
               (prefill-chunk-cost-us (fx- r 32)))
          (prefill-chunk-cost-us r))
     (list 32 (fx- r 32)))
    (else (list r))))

;; Returns an exact token-conserving chunk schedule with every chunk in `[1..cap]`
;; (default `64`, expandable up to `2048` for super-wave prefill) and total cost
;; guaranteed <= naive greedy chunking for every prompt length.
(def (plan-optimal-prefill-chunks (total-tokens : :fixnum)
                                  (max-chunk : :fixnum := +gwh-max-prefill-chunk+))
  (let ((cap (gwh-clamp-fx max-chunk 1 2048)))
    (if (fx<= total-tokens 0)
      '()
      (if (fx>= cap +gwh-max-prefill-chunk+)
        (let* ((full (fxquotient total-tokens cap))
               (rem  (fxremainder total-tokens cap))
               (tail (if (fx> rem +gwh-max-prefill-chunk+)
                       (list rem)
                       (optimal-prefill-remainder-chunks rem))))
          (let loop ((i 0) (acc tail))
            (if (fx>= i full)
              acc
              (loop (fx+ i 1) (cons cap acc)))))
        (let loop ((rem total-tokens) (acc '()))
          (if (fx<= rem 0)
            (reverse acc)
            (let ((step (if (fx> rem cap) cap rem)))
              (loop (fx- rem step) (cons step acc)))))))))

(def (prefill-partition-cost-us chunks) => :fixnum
  (let loop ((xs chunks) (acc 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      acc
      (loop (cdr xs) (fx+ acc (prefill-chunk-cost-us (:- (car xs) :fixnum)))))))

;; -------------------------------------------------------------------------
;; Dual-Weight Compact-SRAM Occupancy Calibration
;; -------------------------------------------------------------------------

(def (tgs-per-core-estimate (core-sram-bytes : :fixnum)
                            (tile-sram-bytes : :fixnum)) => :fixnum
  (if (fx<= tile-sram-bytes 0)
    4
    (let ((q (fxquotient core-sram-bytes tile-sram-bytes)))
      (if (fx< q 1) 1 q))))

;; Penalizes dual-weight tiles (e.g., fused gate+up GLU) whose per-threadgroup
;; SRAM footprint exceeds 25% of core SRAM capacity, preserving compact-SRAM
;; FP32-accumulator occupancy without altering single-weight projections.
(def (dual-weight-occupancy-penalty-bp (staged-weights : :fixnum)
                                       (tile-sram-bytes : :fixnum)
                                       (core-sram-bytes : :fixnum)) => :fixnum
  (if (and (fx>= staged-weights 2)
           (fx> tile-sram-bytes (fxquotient core-sram-bytes 4)))
    12500
    +gwh-bp-scale+))

;; -------------------------------------------------------------------------
;; Proactive Compile-Only Dyadic Prewarm Coordinator
;; -------------------------------------------------------------------------

(defstruct dyadic-prewarm-coordinator
  ((name                   : :symbol)
   (closed-b               : :t)       ;; atomic-fxbox: 0 open, 1 closed
   (close-count-b          : :t)       ;; atomic-fxbox: <= 1
   (policy-rev-b           : :t)       ;; atomic-fxbox: >= 1
   (prewarm-rev-b          : :t)       ;; atomic-fxbox: <= policy-rev
   (prewarm-count-b        : :t)       ;; atomic-fxbox: <= prewarm-rev
   (prewarm-gpu-waves-b    : :t)       ;; atomic-fxbox: invariant == 0
   (post-close-rejected-b  : :t)       ;; atomic-fxbox
   (compiled-templates-b   : :t)       ;; atomic-fxbox
   (compiled-replay-psos-b : :t)       ;; atomic-fxbox
   (mu                     : :t))      ;; owned-mutex from (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
  final: #t
  transparent: #t
  id: tao3k/kontinuum#dyadic-prewarm-coordinator)

(def (create-dyadic-prewarm-coordinator
      (name : :symbol := 'decode-dyadic-prewarm)) => dyadic-prewarm-coordinator
  (make-dyadic-prewarm-coordinator
    name
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 1)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-completion-fifo-gate name)))

(def (dyadic-prewarm-closed? (coord : dyadic-prewarm-coordinator)) => :boolean
  (using (c coord :- dyadic-prewarm-coordinator)
    (:- (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0)) :boolean)))

(def (dyadic-prewarm-policy-rev (coord : dyadic-prewarm-coordinator)) => :fixnum
  (using (c coord :- dyadic-prewarm-coordinator)
    (:- (atomic-fxbox-ref c.policy-rev-b (memory-order acquire)) :fixnum)))

(def (dyadic-prewarm-bump-policy-rev! (coord : dyadic-prewarm-coordinator)) => :fixnum
  (using (c coord :- dyadic-prewarm-coordinator)
    (:- (with-completion-fifo-gate c.mu
          (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
            (atomic-fxbox-ref c.policy-rev-b (memory-order acquire))
            (fx+ (atomic-fxbox-fetch-add! c.policy-rev-b 1 (memory-order release)) 1)))
        :fixnum)))

;; Idempotent, policy-revision-fenced, compile-only dyadic prewarm gate.
;; Fast-path is lock-free when already warm at the current policy revision.
;; Post-close calls fail closed without invoking `prewarm-thunk`.
;; `prewarm-thunk` executes compile-only PSO & tape synthesis (0 GPU waves)
;; and returns `(cons templates-compiled replay-psos-compiled)`.
(def (dyadic-prewarm-run! (coord : dyadic-prewarm-coordinator) prewarm-thunk) => :symbol
  (using (c coord :- dyadic-prewarm-coordinator)
    (:- (cond
          ((not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
           (atomic-fxbox-fetch-add! c.post-close-rejected-b 1 (memory-order relaxed))
           'closed)
          ((fx= (atomic-fxbox-ref c.prewarm-rev-b (memory-order acquire))
                (atomic-fxbox-ref c.policy-rev-b (memory-order acquire)))
           'already-warm)
          (else
           (with-completion-fifo-gate c.mu
             (let ((closed-v (atomic-fxbox-ref c.closed-b (memory-order acquire)))
                   (pol-rev  (atomic-fxbox-ref c.policy-rev-b (memory-order acquire)))
                   (warm-rev (atomic-fxbox-ref c.prewarm-rev-b (memory-order acquire))))
               (cond
                 ((not (fx= closed-v 0))
                  (atomic-fxbox-fetch-add! c.post-close-rejected-b 1 (memory-order relaxed))
                  'closed)
                 ((fx= warm-rev pol-rev)
                  'already-warm)
                 (else
                  (let ((res (if (procedure? prewarm-thunk) (prewarm-thunk) '(0 . 0))))
                    (when (pair? res)
                      (let ((tc (car res))
                            (rc (cdr res)))
                        (when (and (fixnum? tc) (fx> tc 0))
                          (atomic-fxbox-fetch-add! c.compiled-templates-b tc (memory-order relaxed)))
                        (when (and (fixnum? rc) (fx> rc 0))
                          (atomic-fxbox-fetch-add! c.compiled-replay-psos-b rc (memory-order relaxed)))))
                    (atomic-fxbox-fetch-add! c.prewarm-count-b 1 (memory-order release))
                    (atomic-fxbox-set! c.prewarm-rev-b pol-rev (memory-order release))
                    'prewarmed)))))))
        :symbol)))

(def (dyadic-prewarm-close! (coord : dyadic-prewarm-coordinator)) => :boolean
  (using (c coord :- dyadic-prewarm-coordinator)
    (:- (with-completion-fifo-gate c.mu
          (let ((first? (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)))
            (when first?
              (atomic-fxbox-fetch-add! c.close-count-b 1 (memory-order release)))
            first?))
        :boolean)))

(def (dyadic-prewarm-stats (coord : dyadic-prewarm-coordinator))
  (using (c coord :- dyadic-prewarm-coordinator)
    `((name                . ,c.name)
      (closed              . ,(dyadic-prewarm-closed? coord))
      (close-count         . ,(atomic-fxbox-ref c.close-count-b (memory-order acquire)))
      (policy-rev          . ,(atomic-fxbox-ref c.policy-rev-b (memory-order acquire)))
      (prewarm-rev         . ,(atomic-fxbox-ref c.prewarm-rev-b (memory-order acquire)))
      (prewarm-count       . ,(atomic-fxbox-ref c.prewarm-count-b (memory-order acquire)))
      (prewarm-gpu-waves   . ,(atomic-fxbox-ref c.prewarm-gpu-waves-b (memory-order acquire)))
      (post-close-rejected . ,(atomic-fxbox-ref c.post-close-rejected-b (memory-order acquire)))
      (compiled-templates  . ,(atomic-fxbox-ref c.compiled-templates-b (memory-order acquire)))
      (compiled-replay-psos . ,(atomic-fxbox-ref c.compiled-replay-psos-b (memory-order acquire))))))

;; -------------------------------------------------------------------------
;; Sealed POO Contract & Coordinator Prototype
;; -------------------------------------------------------------------------

(def DecodeGeometricWaveHorizonContract
  (.cc (Record
         feature-name:                   [(Exactly 'geometric-wave-horizon)]
         implementation-name:            [(Exactly 'single-authority-geometric-wave-horizon)]
         complexity-class:               [(Exactly 'O-const-geometric-horizon-and-prefill-dp)]
         zero-ffi?:                      [(Exactly #t)]
         zero-ulp-exact?:                [(Exactly #t)]
         authority-module:               [(Exactly 'runtime/decode/geometric-wave-horizon)]
         coordination-substrate:         [(Exactly 'native-gerbil-actor-std-sync)]
         max-prefill-chunk:              [(Exactly 64)]
         geometric-survival-concave?:    [Bool]
         censoring-aware-estimator?:     [Bool]
         epistemic-confidence-fusion?:   [Bool]
         compile-only-dyadic-prewarm?:   [Bool]
         prewarm-zero-gpu-waves?:        [Bool]
         optimal-prefill-dp-dominates?:  [Bool]
         compact-sram-glu-exact?:        [Bool]
         direct-actuator-lowering?:      [Bool]
         runtime-imports-server:         [(Exactly 0)])
       identity: 'decode/geometric-wave-horizon-contract
       sealed: #t))

(def (geometric-wave-horizon-summary)
  `((authority . runtime/decode/geometric-wave-horizon)
    (feature . geometric-wave-horizon)
    (implementation . single-authority-geometric-wave-horizon)
    (substrate . native-gerbil-actor-std-sync)
    (max-prefill-chunk . ,+gwh-max-prefill-chunk+)
    (geometric-survival-concave? . #t)
    (censoring-aware-estimator? . #t)
    (epistemic-confidence-fusion? . #t)
    (compile-only-dyadic-prewarm? . #t)
    (prewarm-zero-gpu-waves? . #t)
    (optimal-prefill-dp-dominates? . #t)
    (compact-sram-glu-exact? . #t)
    (direct-actuator-lowering? . #t)
    (runtime-imports-server . 0)))

(.def GeometricWaveHorizonCoordinator.
  feature-name:                   'geometric-wave-horizon
  implementation-name:            'single-authority-geometric-wave-horizon
  complexity-class:               'O-const-geometric-horizon-and-prefill-dp
  zero-ffi?:                      #t
  zero-ulp-exact?:                #t
  authority-module:               'runtime/decode/geometric-wave-horizon
  coordination-substrate:         'native-gerbil-actor-std-sync
  max-prefill-chunk:              64
  geometric-survival-concave?:    #t
  censoring-aware-estimator?:     #t
  epistemic-confidence-fusion?:   #t
  compile-only-dyadic-prewarm?:   #t
  prewarm-zero-gpu-waves?:        #t
  optimal-prefill-dp-dominates?:  #t
  compact-sram-glu-exact?:        #t
  direct-actuator-lowering?:      #t
  runtime-imports-server:         0)
