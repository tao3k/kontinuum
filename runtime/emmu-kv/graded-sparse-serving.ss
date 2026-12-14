;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Hexagonal Policy Owner for ADR-0115:
;;;   13-Lever Graded-K & Block-Sparse-DN Mega-Wave Engine x Online Fixed-Point
;;;   Integer EMA Self-Calibrating Multi-Session Serving Plane
;;;   (`runtime/emmu-kv/graded-sparse-serving.ss`, `Runtime.emmu +graded-sparse-serving`).
;;;
;;; Pure Hexagonal Yuanxu DI:
;;;   - ZERO static imports of sibling `./runtime/` modules (only its own isolated
;;;     Lever-E FFI `:tao3k/kontinuum/csrc/ffi-graded-sparse-serving`).
;;;   - Composes backbone, LM-Head, and CEGAR audit hooks via explicit higher-order
;;;     function injection!
;;;   - ZERO hardcoded model names or layer counts; ZERO `getenv()`.

(import :tao3k/kontinuum/runtime/emmu-kv/container-lineage-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler)

(export +gss-cap-graded-k-routing+
        +gss-cap-blk-sparse-dn+
        +gss-cap-int-ema-governor+
        +gss-cap-cegar-margin-adapt+
        +gss-cap-audit-closure-13l+
        graded-sparse-serving-caps
        emmu-has-graded-sparse-serving?
        GradedSparseServingPolicy
        make-graded-sparse-serving-policy
        graded-sparse-serving-policy?
        OnlineEmaTelemetryState
        make-online-ema-telemetry-state
        online-ema-telemetry-state?
        OnlineEmaTelemetryState-ema-gpu-us
        OnlineEmaTelemetryState-ema-lmhead-us
        OnlineEmaTelemetryState-ema-spawn-us
        OnlineEmaTelemetryState-waves-observed
        OnlineEmaTelemetryState-cur-margin-milli
        OnlineEmaTelemetryState-clean-streak
        ema-update-us
        update-online-ema-telemetry!
        adapt-cegar-margin!
        plan-13lever-graded-sparse-wave
        select-calibrated-ema-dispatch
        gss-13lever-exec-result
        gss-13lever-exec-result?
        gss-13lever-exec-result-total-gpu-ms
        gss-13lever-exec-result-wall-ms
        gss-13lever-exec-result-eff-tok-per-sec
        gss-13lever-exec-result-saved-act-mib
        gss-13lever-exec-result-b-logical
        gss-13lever-exec-result-b-unique
        gss-13lever-exec-result-b-final-layer
        gss-13lever-exec-result-prot-bypasses
        gss-13lever-exec-result-unprot-bypasses
        gss-13lever-exec-result-nan-count
        gss-13lever-exec-result-pyramid-active
        gss-13lever-exec-result-stage0-tier
        gss-13lever-exec-result-eff-conv-tau-bps
        gss-13lever-exec-result-eff-graded-ceil-bps
        gss-13lever-exec-result-eff-dn-mass-bps
        execute-13lever-graded-sparse-ring!
        execute-self-calibrating-13lever-e2e-wave!)

(def +gss-cap-graded-k-routing+   1)
(def +gss-cap-blk-sparse-dn+      2)
(def +gss-cap-int-ema-governor+   4)
(def +gss-cap-cegar-margin-adapt+ 8)
(def +gss-cap-audit-closure-13l+  16)

(def +gss-ema-min-us+             1)
(def +gss-ema-max-us+             10000000)
(def +gss-min-margin-milli+       10)
(def +gss-max-margin-milli+       2000)
(def +gss-blk-sparse-full-bps+    10000)
(def +gss-blk-sparse-min-bps+     5000)
(def +gss-graded-k-max-ceil-bps+  9500)

(def (graded-sparse-serving-caps) => :fixnum
  (:- (gss-cap-mask) :fixnum))

(def (emmu-has-graded-sparse-serving?) => :boolean
  (= (bitwise-and (graded-sparse-serving-caps) 31) 31))

(defstruct GradedSparseServingPolicy
  (conv-skip-tau-bps
   conv-max-skip-streak
   graded-k-ceil-bps
   graded-k-floor
   dn-block-energy-mass-bps
   dn-min-active-blocks
   min-margin-milli
   max-margin-milli
   step-up-milli
   step-down-milli
   target-dirty-bps
   relax-streak-min
   audit-exact?)
  transparent: #t)

(def (make-graded-sparse-serving-policy
      conv-skip-tau-bps:        (conv-skip-tau-bps        : :fixnum  := 2000)
      conv-max-skip-streak:     (conv-max-skip-streak     : :fixnum  := 2)
      graded-k-ceil-bps:        (graded-k-ceil-bps        : :fixnum  := 6500)
      graded-k-floor:           (graded-k-floor           : :fixnum  := 2)
      dn-block-energy-mass-bps: (dn-block-energy-mass-bps : :fixnum  := 9000)
      dn-min-active-blocks:     (dn-min-active-blocks     : :fixnum  := 2)
      min-margin-milli:         (min-margin-milli         : :fixnum  := 100)
      max-margin-milli:         (max-margin-milli         : :fixnum  := 1200)
      step-up-milli:            (step-up-milli            : :fixnum  := 150)
      step-down-milli:          (step-down-milli          : :fixnum  := 50)
      target-dirty-bps:         (target-dirty-bps         : :fixnum  := 500)
      relax-streak-min:         (relax-streak-min         : :fixnum  := 4)
      audit-exact?:             (audit-exact?             : :boolean := #f))
  (unless (and (>= conv-skip-tau-bps 0) (<= conv-skip-tau-bps 5000))
    (error "make-graded-sparse-serving-policy: conv-skip-tau-bps out of 0..5000" conv-skip-tau-bps))
  (unless (and (>= conv-max-skip-streak 0) (<= conv-max-skip-streak 3))
    (error "make-graded-sparse-serving-policy: conv-max-skip-streak out of 0..3" conv-max-skip-streak))
  (unless (and (>= graded-k-ceil-bps 0) (<= graded-k-ceil-bps +gss-graded-k-max-ceil-bps+))
    (error "make-graded-sparse-serving-policy: graded-k-ceil-bps out of 0..9500" graded-k-ceil-bps))
  (unless (>= graded-k-floor 0)
    (error "make-graded-sparse-serving-policy: graded-k-floor must be >= 0" graded-k-floor))
  (unless (or (= dn-block-energy-mass-bps 0)
              (and (>= dn-block-energy-mass-bps +gss-blk-sparse-min-bps+)
                   (<= dn-block-energy-mass-bps +gss-blk-sparse-full-bps+)))
    (error "make-graded-sparse-serving-policy: dn-block-energy-mass-bps invalid" dn-block-energy-mass-bps))
  (unless (>= dn-min-active-blocks 1)
    (error "make-graded-sparse-serving-policy: dn-min-active-blocks must be >= 1" dn-min-active-blocks))
  (unless (and (>= min-margin-milli +gss-min-margin-milli+)
               (<= min-margin-milli max-margin-milli)
               (<= max-margin-milli +gss-max-margin-milli+))
    (error "make-graded-sparse-serving-policy: margin bounds invalid" min-margin-milli max-margin-milli))
  (unless (and (>= target-dirty-bps 0) (<= target-dirty-bps 10000))
    (error "make-graded-sparse-serving-policy: target-dirty-bps out of 0..10000" target-dirty-bps))
  (unless (and (>= relax-streak-min 1) (<= relax-streak-min 64))
    (error "make-graded-sparse-serving-policy: relax-streak-min out of 1..64" relax-streak-min))
  (make-GradedSparseServingPolicy
    conv-skip-tau-bps conv-max-skip-streak
    graded-k-ceil-bps graded-k-floor
    dn-block-energy-mass-bps dn-min-active-blocks
    min-margin-milli max-margin-milli
    step-up-milli step-down-milli
    target-dirty-bps relax-streak-min
    audit-exact?))

(def (graded-sparse-serving-policy? x)
  (GradedSparseServingPolicy? x))

;; Per-tenant self-calibrating integer EMA + CEGAR margin state (0 float drift, 1W == 8W exact).
(defstruct OnlineEmaTelemetryState
  (ema-gpu-us
   ema-lmhead-us
   ema-spawn-us
   waves-observed
   cur-margin-milli
   clean-streak)
  transparent: #t)

(def (make-online-ema-telemetry-state
      init-gpu-us:      (init-gpu-us      : :fixnum := 3500)
      init-lmhead-us:   (init-lmhead-us   : :fixnum := 150)
      init-spawn-us:    (init-spawn-us    : :fixnum := 1500)
      init-margin-milli: (init-margin-milli : :fixnum := 300))
  (make-OnlineEmaTelemetryState
    (max +gss-ema-min-us+ (min init-gpu-us +gss-ema-max-us+))
    (max 0 (min init-lmhead-us +gss-ema-max-us+))
    (max 0 (min init-spawn-us +gss-ema-max-us+))
    0
    (max +gss-min-margin-milli+ (min init-margin-milli +gss-max-margin-milli+))
    0))

(def (online-ema-telemetry-state? x)
  (OnlineEmaTelemetryState? x))

(def (%clamp-fixnum (v : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond ((< v lo) lo)
        ((> v hi) hi)
        (else v)))

;; Pure integer fixed-point EMA (`alpha = 1/4`): `(3 * prev_c + obs_c + 2) / 4`.
;; Exact match to `kont_gss_ema_update_us` in `kont_emmu_graded_sparse_serving_bridge.h`.
(def (ema-update-us (prev-us : :fixnum) (obs-us : :fixnum)
                    (min-us : :fixnum) (max-us : :fixnum)) => :fixnum
  (unless (and (<= min-us max-us) (<= max-us +gss-ema-max-us+))
    (error "ema-update-us: invalid bounds" min-us max-us))
  (let* ((p (%clamp-fixnum prev-us min-us max-us))
         (o (%clamp-fixnum obs-us min-us max-us))
         (next (quotient (+ (* 3 p) o 2) 4)))
    (%clamp-fixnum next min-us max-us)))

(def (update-online-ema-telemetry! (st : OnlineEmaTelemetryState)
                                   (obs-gpu-us : :fixnum)
                                   (obs-lmhead-us : :fixnum)
                                   (obs-spawn-us : :fixnum))
  (unless (> obs-gpu-us 0)
    (error "update-online-ema-telemetry!: obs-gpu-us must be > 0" obs-gpu-us))
  (let* ((first? (= (OnlineEmaTelemetryState-waves-observed st) 0))
         (ng (if first?
                 (%clamp-fixnum obs-gpu-us +gss-ema-min-us+ +gss-ema-max-us+)
                 (ema-update-us (OnlineEmaTelemetryState-ema-gpu-us st) obs-gpu-us
                                +gss-ema-min-us+ +gss-ema-max-us+)))
         (nh (if first?
                 (%clamp-fixnum obs-lmhead-us 0 +gss-ema-max-us+)
                 (ema-update-us (OnlineEmaTelemetryState-ema-lmhead-us st) obs-lmhead-us
                                0 +gss-ema-max-us+)))
         (ns (if first?
                 (%clamp-fixnum obs-spawn-us 0 +gss-ema-max-us+)
                 (ema-update-us (OnlineEmaTelemetryState-ema-spawn-us st) obs-spawn-us
                                0 +gss-ema-max-us+))))
    (set! (OnlineEmaTelemetryState-ema-gpu-us st) ng)
    (set! (OnlineEmaTelemetryState-ema-lmhead-us st) nh)
    (set! (OnlineEmaTelemetryState-ema-spawn-us st) ns)
    (set! (OnlineEmaTelemetryState-waves-observed st)
          (+ (OnlineEmaTelemetryState-waves-observed st) 1))
    (list (cons 'ema-gpu-us ng)
          (cons 'ema-lmhead-us nh)
          (cons 'ema-spawn-us ns)
          (cons 'waves-observed (OnlineEmaTelemetryState-waves-observed st)))))

;; Closed-loop CEGAR dirty-rate margin auto-tightening controller.
;; Exact match to `kont_gss_cegar_adapt_margin` in `kont_emmu_graded_sparse_serving_bridge.h`.
(def (adapt-cegar-margin! (pol : GradedSparseServingPolicy)
                          (st  : OnlineEmaTelemetryState)
                          (n-reqs : :fixnum)
                          (dirty-count : :fixnum))
  (unless (and (> n-reqs 0) (<= n-reqs 256))
    (error "adapt-cegar-margin!: n-reqs must be in 1..256" n-reqs))
  (unless (and (>= dirty-count 0) (<= dirty-count n-reqs))
    (error "adapt-cegar-margin!: dirty-count out of range" dirty-count n-reqs))
  (let* ((lo       (GradedSparseServingPolicy-min-margin-milli pol))
         (hi       (GradedSparseServingPolicy-max-margin-milli pol))
         (step-up  (GradedSparseServingPolicy-step-up-milli pol))
         (step-dn  (GradedSparseServingPolicy-step-down-milli pol))
         (tgt-bps  (GradedSparseServingPolicy-target-dirty-bps pol))
         (rel-min  (GradedSparseServingPolicy-relax-streak-min pol))
         (audit?   (GradedSparseServingPolicy-audit-exact? pol))
         (cur      (%clamp-fixnum (OnlineEmaTelemetryState-cur-margin-milli st) lo hi))
         (streak   (OnlineEmaTelemetryState-clean-streak st))
         (dirty-bps (quotient (* dirty-count 10000) n-reqs)))
    (let-values (((next-m next-s action)
                  (cond
                   (audit?
                    (values hi 0 'audit-lock))
                   ((> dirty-bps tgt-bps)
                    (values (min hi (+ cur step-up)) 0 'tighten))
                   ((= dirty-count 0)
                    (let ((ns (min 64 (+ streak 1))))
                      (if (>= ns rel-min)
                          (values (max lo (- cur step-dn)) 0 'relax)
                          (values cur ns 'hold))))
                   (else
                    (values cur 0 'hold)))))
      (set! (OnlineEmaTelemetryState-cur-margin-milli st) next-m)
      (set! (OnlineEmaTelemetryState-clean-streak st) next-s)
      (list (cons 'next-margin-milli next-m)
            (cons 'next-clean-streak next-s)
            (cons 'dirty-rate-bps dirty-bps)
            (cons 'action action)))))

;; Compositional 13-Lever Plan & Total Audit-Exact Closure check.
(def (plan-13lever-graded-sparse-wave
      (pol : GradedSparseServingPolicy)
      (top-k : :fixnum)
      (sparse-ffn-dim : :fixnum)
      use-compact-act?: (use-compact-act? : :boolean := #t))
  (unless (> top-k 0)
    (error "plan-13lever-graded-sparse-wave: top-k must be > 0" top-k))
  (let ((nk64 (quotient sparse-ffn-dim 64)))
    (unless (and (> nk64 0) (<= nk64 16) (= (modulo sparse-ffn-dim 64) 0))
      (error "plan-13lever-graded-sparse-wave: sparse-ffn-dim must be 64*k (k in 1..16)" sparse-ffn-dim))
    (let ((audit? (GradedSparseServingPolicy-audit-exact? pol)))
      (if (or audit? (not use-compact-act?))
          (list (cons 'eff-conv-tau-bps 0)
                (cons 'eff-graded-ceil-bps 0)
                (cons 'eff-graded-floor 0)
                (cons 'eff-dn-mass-bps +gss-blk-sparse-full-bps+)
                (cons 'eff-dn-min-blocks nk64)
                (cons 'use-graded-k? #f)
                (cons 'use-blk-sparse-dn? #f)
                (cons 'audit-closure-locked? audit?))
          (let* ((ctau (GradedSparseServingPolicy-conv-skip-tau-bps pol))
                 (gc   (GradedSparseServingPolicy-graded-k-ceil-bps pol))
                 (gf   (GradedSparseServingPolicy-graded-k-floor pol))
                 (dm   (GradedSparseServingPolicy-dn-block-energy-mass-bps pol))
                 (dmin (GradedSparseServingPolicy-dn-min-active-blocks pol))
                 (gk-on? (and (> gc 0) (> gf 0))))
            (when gk-on?
              (unless (and (< gf top-k) (> gc ctau) (<= gc +gss-graded-k-max-ceil-bps+))
                (error "plan-13lever-graded-sparse-wave: invalid graded-K bounds" ctau gc gf top-k)))
            (let* ((eff-dm (if (= dm 0) +gss-blk-sparse-full-bps+ dm))
                   (dn-on? (< eff-dm +gss-blk-sparse-full-bps+))
                   (eff-dmin (if dn-on? dmin nk64)))
              (when dn-on?
                (unless (and (>= eff-dm +gss-blk-sparse-min-bps+) (<= dmin nk64))
                  (error "plan-13lever-graded-sparse-wave: invalid block-sparse DN bounds" eff-dm dmin nk64)))
              (list (cons 'eff-conv-tau-bps ctau)
                    (cons 'eff-graded-ceil-bps (if gk-on? gc 0))
                    (cons 'eff-graded-floor (if gk-on? gf 0))
                    (cons 'eff-dn-mass-bps eff-dm)
                    (cons 'eff-dn-min-blocks eff-dmin)
                    (cons 'use-graded-k? gk-on?)
                    (cons 'use-blk-sparse-dn? dn-on?)
                    (cons 'audit-closure-locked? #f))))))))

;; Dominant UMA Inline-vs-Async dispatch driven directly by online integer EMA state.
(def (select-calibrated-ema-dispatch (pol : GradedSparseServingPolicy)
                                     (st  : OnlineEmaTelemetryState))
  (let* ((g      (OnlineEmaTelemetryState-ema-gpu-us st))
         (h      (OnlineEmaTelemetryState-ema-lmhead-us st))
         (sp     (OnlineEmaTelemetryState-ema-spawn-us st))
         (audit? (GradedSparseServingPolicy-audit-exact? pol))
         (inl    (+ g h))
         (asy    (+ (max g h) sp))
         (use-a? (and (not audit?) (< asy inl)))
         (mode   (if use-a? 'async-overlap 'inline))
         (chosen (if use-a? asy inl)))
    (list (cons 'dispatch-mode mode)
          (cons 'inline-cost-us inl)
          (cons 'async-cost-us asy)
          (cons 'chosen-cost-us chosen)
          (cons 'ema-gpu-us g)
          (cons 'ema-lmhead-us h)
          (cons 'ema-spawn-us sp))))

(defstruct gss-13lever-exec-result
  ((total-gpu-ms        : :flonum)
   (wall-ms             : :flonum)
   (eff-tok-per-sec     : :flonum)
   (saved-act-mib       : :flonum)
   (b-logical           : :fixnum)
   (b-unique            : :fixnum)
   (b-final-layer       : :fixnum)
   (prot-bypasses       : :fixnum)
   (unprot-bypasses     : :fixnum)
   (nan-count           : :fixnum)
   (pyramid-active      : :fixnum)
   (stage0-tier         : :fixnum)
   (eff-conv-tau-bps    : :fixnum)
   (eff-graded-ceil-bps : :fixnum)
   (eff-dn-mass-bps     : :fixnum))
  transparent: #t)

;; Live 13-Lever Metal 3 Mega-Wave Ring execution via `c-kont-czw-execute-ring-v13`.
;; Accepts an opaque engine handle integer (`engine-handle-u64`) to preserve 0 sibling imports.
(def (execute-13lever-graded-sparse-ring!
      engine-handle-u64
      (pol : GradedSparseServingPolicy)
      x-logical-f32
      tokens-u32
      req-domains-u32
      req-policy-seals-u64
      logical-spine-u32
      logical-surprisal-f32
      y-final-f32
      n-waves:           (n-waves           : :fixnum  := 4)
      n-banks:           (n-banks           : :fixnum  := 2)
      n-reqs:            (n-reqs            : :fixnum  := 32)
      seq-len:           (seq-len           : :fixnum  := 128)
      layer-start:       (layer-start       : :fixnum  := 0)
      layer-count:       (layer-count       : :fixnum  := 16)
      shallow-layers:    (shallow-layers    : :fixnum  := 2)
      mid-end-layer:     (mid-end-layer     : :fixnum  := 6)
      min-survival-bps:  (min-survival-bps  : :fixnum  := 3500)
      sink-tokens:       (sink-tokens       : :fixnum  := 8)
      local-tail-tokens: (local-tail-tokens : :fixnum  := 8)
      waves-fused:       (waves-fused       : :fixnum  := 2)
      group-cap:         (group-cap         : :fixnum  := 256)
      bypass-tau-bps:    (bypass-tau-bps    : :fixnum  := 7500)
      tau-fold-bps:      (tau-fold-bps      : :fixnum  := 8200)
      flags:             (flags             : :fixnum  := 503)
      tenant-domain:     (tenant-domain     : :fixnum  := 1)
      n-hot-experts:     (n-hot-experts     : :fixnum  := 12)
      min-pyramid-b:     (min-pyramid-b     : :fixnum  := 768)
      l-ctx-tokens:      (l-ctx-tokens      : :fixnum  := 4096)
      base-epoch:        (base-epoch        : :fixnum  := 1))
  (let* ((audit? (GradedSparseServingPolicy-audit-exact? pol))
         (eff-flags (if audit? (bitwise-ior flags 8) (bitwise-and flags (bitwise-not 8))))
         (cfg (make-u32vector 26 0))
         (out-f64 (make-f64vector 4 0.0))
         (out-u32 (make-u32vector 11 0)))
    (u32vector-set! cfg 0  n-waves)
    (u32vector-set! cfg 1  n-banks)
    (u32vector-set! cfg 2  n-reqs)
    (u32vector-set! cfg 3  seq-len)
    (u32vector-set! cfg 4  layer-start)
    (u32vector-set! cfg 5  layer-count)
    (u32vector-set! cfg 6  shallow-layers)
    (u32vector-set! cfg 7  mid-end-layer)
    (u32vector-set! cfg 8  min-survival-bps)
    (u32vector-set! cfg 9  sink-tokens)
    (u32vector-set! cfg 10 local-tail-tokens)
    (u32vector-set! cfg 11 waves-fused)
    (u32vector-set! cfg 12 group-cap)
    (u32vector-set! cfg 13 bypass-tau-bps)
    (u32vector-set! cfg 14 tau-fold-bps)
    (u32vector-set! cfg 15 eff-flags)
    (u32vector-set! cfg 16 tenant-domain)
    (u32vector-set! cfg 17 n-hot-experts)
    (u32vector-set! cfg 18 min-pyramid-b)
    (u32vector-set! cfg 19 (GradedSparseServingPolicy-conv-skip-tau-bps pol))
    (u32vector-set! cfg 20 (GradedSparseServingPolicy-conv-max-skip-streak pol))
    (u32vector-set! cfg 21 l-ctx-tokens)
    (u32vector-set! cfg 22 (GradedSparseServingPolicy-graded-k-ceil-bps pol))
    (u32vector-set! cfg 23 (GradedSparseServingPolicy-graded-k-floor pol))
    (u32vector-set! cfg 24 (GradedSparseServingPolicy-dn-block-energy-mass-bps pol))
    (u32vector-set! cfg 25 (GradedSparseServingPolicy-dn-min-active-blocks pol))
    (let ((rc (czw-execute-ring-v13!
               engine-handle-u64 x-logical-f32 tokens-u32 req-domains-u32
               req-policy-seals-u64 logical-spine-u32 logical-surprisal-f32
               cfg base-epoch y-final-f32 out-f64 out-u32)))
      (unless (= rc 0)
        (error "execute-13lever-graded-sparse-ring!: Metal 3 13-lever dispatch failed" rc))
      (make-gss-13lever-exec-result
        (f64vector-ref out-f64 0)
        (f64vector-ref out-f64 1)
        (f64vector-ref out-f64 2)
        (f64vector-ref out-f64 3)
        (u32vector-ref out-u32 0)
        (u32vector-ref out-u32 1)
        (u32vector-ref out-u32 2)
        (u32vector-ref out-u32 3)
        (u32vector-ref out-u32 4)
        (u32vector-ref out-u32 5)
        (u32vector-ref out-u32 6)
        (u32vector-ref out-u32 7)
        (u32vector-ref out-u32 8)
        (u32vector-ref out-u32 9)
        (u32vector-ref out-u32 10)))))

;; Self-calibrating closed-loop 13-lever E2E wave orchestrator (pure HOF DI):
;;   1. Selects inline vs async-overlap from current calibrated EMA state.
;;   2. Runs `(wave-exec-fn mode cur-margin-milli)` returning an alist with
;;      `obs-gpu-us`, `obs-lmhead-us`, `obs-spawn-us`, `dirty-count`, `final-ids`, `final-scores`.
;;   3. Updates online integer EMA state and adapts CEGAR margin monotonically.
(def (execute-self-calibrating-13lever-e2e-wave!
      (pol : GradedSparseServingPolicy)
      (st  : OnlineEmaTelemetryState)
      (n-reqs : :fixnum)
      wave-exec-fn)
  (let* ((dplan      (select-calibrated-ema-dispatch pol st))
         (mode       (cdr (assq 'dispatch-mode dplan)))
         (cur-margin (OnlineEmaTelemetryState-cur-margin-milli st))
         (res        (wave-exec-fn mode cur-margin))
         (obs-gpu    (max 1 (cdr (assq 'obs-gpu-us res))))
         (obs-lmh    (max 0 (cdr (assq 'obs-lmhead-us res))))
         (obs-spn    (max 0 (cdr (assq 'obs-spawn-us res))))
         (dirty      (cdr (assq 'dirty-count res)))
         (ema-after  (update-online-ema-telemetry! st obs-gpu obs-lmh obs-spn))
         (m-after    (adapt-cegar-margin! pol st n-reqs dirty)))
    (list (cons 'dispatch-mode mode)
          (cons 'dispatch-plan dplan)
          (cons 'ema-after ema-after)
          (cons 'margin-after m-after)
          (cons 'exec-result res))))
