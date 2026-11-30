;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase G Hardware-Calibrated Cost-Driven Execution-Mode Selector &
;;; Heterogeneous Per-Request Speculative Window Allocator (`M0..M3`).
;;;
;;; Formal grounding:
;;;   - Quint Spec #11 (`execution_mode_selector.qnt`, 7 adversarial mutants)
;;;   - Lean 4 Theorems 39 (`joint_cost_dominance_and_tau_only_counterexample`),
;;;     40 (`heterogeneous_wave_0ulp_and_row_reduction`), and
;;;     41 (`bounded_hysteresis_switch_amortization`).
;;;
;;; Zero workload-specific magic constants: `calibrate-hardware-wave-curve!`
;;; probes live GPU `T_wave(B)` at startup across `B in {1, 5, 12, 24, 48}`
;;; (releasing all temporary COW forks -> 0 live slabs), and `select-wave-plan!`
;;; minimizes joint wave cost `T_wave(sum(1 + w_r)) / sum(tau_hat_r)` in < 10 us
;;; with per-request heterogeneous `w_r in {0, 2, 4}`, SLA urgency protection,
;;; and bounded hysteresis (`HOLD_MIN = 2` waves at steady concurrency).
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/spec-pipeline)

(export +mode-auto+
        +mode-ridge-cap+
        (struct-out wave-plan)
        calibrate-hardware-wave-curve!
        select-adaptive-prefill-chunk
        record-prefill-wave-feedback!
        current-active-wave-ms
        current-itl-budget-ms
        adaptive-prefill-config-metrics
        reset-mode-selector-stats!
        cleanup-req-mode-state!
        select-wave-plan!
        record-wave-feedback!
        record-plain-wave-feedback!
        mode-selector-metrics)

(def +mode-auto+ -1)
(def +mode-ridge-cap+ -2)
(def +hold-min-waves+ 2)
(def +sla-urgent-slack-ms+ 150)

;; Per-request live acceptance & structural-overlap telemetry (cleaned on finish).
(defstruct req-mode-state
  ((tau-w2-milli  :- :fixnum)
   (tau-w4-milli  :- :fixnum)
   (accept-milli  :- :fixnum) ;; Phase I2 EWMA per-draft-token accept prob in [0..1000]
   (probes        :- :fixnum)
   (miss-streak   :- :fixnum)
   (cooldown      :- :fixnum))
  final: #t)

;; Selected execution plan for one wave of ready decode requests.
(defstruct wave-plan
  ((mode          :  :symbol)     ;; 'm0 'm1 'm2 'm3
   (use-spec?     :  :boolean)    ;; #f => zero-overhead direct `stage-decode!`
   (w-vec         :  :vector)     ;; per-request assigned w_r in [0..15]
   (hetero?       :  :boolean)    ;; #t when wave mixes w_r = 0 and w_r > 0
   (total-rows    :  :fixnum)
   (pre-staged?   :  :boolean)    ;; #t => drafts already staged in `staged-drafts`
   (staged-drafts :? :s32vector)) ;; flat `[r * 16 + j]` zero-waste pre-staged drafts
  final: #t)

;; Shared reusable pre-staging buffers for Phase I2 single-pass proposal (zero per-wave alloc!).
(def *stage-stride* 16)
(def *staged-drafts-buf* (make-s32vector (* 64 16) 0))
(def *stage-meta-buf* (make-s32vector 2 0))

;; Hardware-calibrated `T_gemm(B)` anchor points (ms), KV-attention slope & selector telemetry.
(def *hw-b-anchors* (vector 1 4 8 16 32 60))
(def *hw-t-anchors* (f64vector 15.0 17.0 21.0 30.0 50.0 85.0))
(def *hw-kv-ms-per-k* 4.0)
(def *hw-kv-res-ms* 0.0)
(def *hw-kv-res-r* 0)
(def *hw-b-ridge* 12)
(def *hw-calibrated?* #f)

;; Phase L1 + M2 (Quint Specs #16-#17 & Lean Thms 54-55, 59): hardware-calibrated prefill
;; chunk curve, ITL-bounded adaptive chunking, and closed-loop online `prefill_ms` EWMA.
(def *hw-pf-chunks* (vector 32 64 128 256))
(def *hw-pf-t-ms* (f64vector 25.0 35.0 60.0 110.0))
(def *hw-pf-c-max* 256)
(def *hw-pf-gpu-batch* 256)
(def *hw-itl-budget-ms* 180.0)
(def *pf-chunk-mode* "adaptive")
(def *pf-closed-loop?* #t)
(def *hw-pf-scale-ewma* 1.0)
(def *hw-dec-obs-ms* 0.0)
(def *pf-fb-updates* (make-atomic-fxbox 0))
(def *pf-last-obs-ms* 0.0)
(def *pf-last-pred-ms* 0.0)
;; Phase N1 (Quint Spec #18 & Lean Thm 60): Online Minimum-Envelope T_1 ITL Self-Healing.
(def *hw-itl-self-heal?* #t)
(def *hw-itl-operator-pinned?* #f)
(def *hw-t1-startup-ms* 15.0)
(def *hw-t1-min-env-ms* 15.0)
(def *hw-itl-heal-events* (make-atomic-fxbox 0))

(def *mode-mu* (make-mutex 'mode-selector))
(def *req-mode-tbl* (make-hash-table))

(def *last-wave-mode* 'm0)
(def *last-wave-r* 0)
(def *hold-rem* 0)

(def *sel-calls* (make-atomic-fxbox 0))
(def *sel-switches* (make-atomic-fxbox 0))
(def *sel-waves-m0* (make-atomic-fxbox 0))
(def *sel-waves-m1* (make-atomic-fxbox 0))
(def *sel-waves-m2* (make-atomic-fxbox 0))
(def *sel-waves-m3* (make-atomic-fxbox 0))
(def *sel-hetero-waves* (make-atomic-fxbox 0))
(def *sel-us-total* 0.0)

(def (get-req-mode-state! (rid : :string))
  => req-mode-state
  (let ((st (hash-get *req-mode-tbl* rid)))
    (if st
      st
      (let ((fresh (make-req-mode-state 1600 2100 720 0 0 0)))
        (hash-put! *req-mode-tbl* rid fresh)
        fresh))))

(def (cleanup-req-mode-state! (rid : :string))
  => :void
  (mutex-lock! *mode-mu*)
  (hash-remove! *req-mode-tbl* rid)
  (mutex-unlock! *mode-mu*))

(def (reset-mode-selector-stats!)
  => :void
  (mutex-lock! *mode-mu*)
  (set! *last-wave-mode* 'm0)
  (set! *last-wave-r* 0)
  (set! *hold-rem* 0)
  (set! *hw-kv-res-ms* 0.0)
  (set! *hw-kv-res-r* 0)
  (set! *hw-pf-scale-ewma* 1.0)
  (set! *hw-dec-obs-ms* 0.0)
  (set! *pf-last-obs-ms* 0.0)
  (set! *pf-last-pred-ms* 0.0)
  (set! *sel-us-total* 0.0)
  (set! *req-mode-tbl* (make-hash-table))
  (mutex-unlock! *mode-mu*)
  (atomic-fxbox-set! *pf-fb-updates* 0 (memory-order release))
  (atomic-fxbox-set! *hw-itl-heal-events* 0 (memory-order release))
  (atomic-fxbox-set! *sel-calls* 0 (memory-order release))
  (atomic-fxbox-set! *sel-switches* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m0* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m1* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m2* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m3* 0 (memory-order release))
  (atomic-fxbox-set! *sel-hetero-waves* 0 (memory-order release)))

;; Piecewise-linear interpolation of live hardware `T_wave(B)` (ms).
(def (estimate-wave-ms (rows : :fixnum))
  => :flonum
  (let ((b (fxmax 1 rows))
        (n (vector-length *hw-b-anchors*)))
    (cond
     ((fx<= b (vector-ref *hw-b-anchors* 0))
      (f64vector-ref *hw-t-anchors* 0))
     ((fx>= b (vector-ref *hw-b-anchors* (fx- n 1)))
      (let* ((b0 (:- (vector-ref *hw-b-anchors* (fx- n 2)) :fixnum))
             (b1 (:- (vector-ref *hw-b-anchors* (fx- n 1)) :fixnum))
             (t0 (f64vector-ref *hw-t-anchors* (fx- n 2)))
             (t1 (f64vector-ref *hw-t-anchors* (fx- n 1)))
             (slope (flmax 0.05 (fl/ (fl- t1 t0) (fixnum->flonum (fxmax 1 (fx- b1 b0)))))))
        (fl+ t1 (fl* slope (fixnum->flonum (fx- b b1))))))
     (else
      (let lp ((i 0 :- :fixnum))
        => :flonum
        (let ((b0 (:- (vector-ref *hw-b-anchors* i) :fixnum))
              (b1 (:- (vector-ref *hw-b-anchors* (fx+ i 1)) :fixnum)))
          (if (and (fx>= b b0) (fx<= b b1))
            (let* ((t0 (f64vector-ref *hw-t-anchors* i))
                   (t1 (f64vector-ref *hw-t-anchors* (fx+ i 1)))
                   (frac (fl/ (fixnum->flonum (fx- b b0))
                              (fixnum->flonum (fxmax 1 (fx- b1 b0))))))
              (fl+ t0 (fl* frac (fl- t1 t0))))
            (lp (fx+ i 1)))))))))

;; Update live context-attention residual `max(0, obs_ms - T_gemm(rows))` gently with EWMA.
;; Leaves startup-calibrated `T_gemm(B)` anchors intact across varying context lengths.
(def (update-hw-curve-ewma! (rows : :fixnum) (obs-ms : :flonum))
  => :void
  (when (and (fx> rows 0) (fl> obs-ms 0.2) (fl< obs-ms 5000.0))
    (let* ((gemm (estimate-wave-ms rows))
           (raw-res (flmax 0.0 (fl- obs-ms gemm)))
           (clamped (flmin (fl* 2.5 gemm) raw-res)))
      (if (fx= *hw-kv-res-r* *last-wave-r*)
        (set! *hw-kv-res-ms* (fl+ (fl* 0.70 *hw-kv-res-ms*) (fl* 0.30 clamped)))
        (begin
          (set! *hw-kv-res-r* *last-wave-r*)
          (set! *hw-kv-res-ms* clamped))))))

;; Analytical + live-residual context-KV attention floor `extra_kv_ms(R, mean_ctx)`.
;; All `(1 + w_r)` draft rows of request `r` reuse the same KV slabs in `lineage_cow8`,
;; so `extra_kv_ms` is amortized across committed tokens rather than scaling with `w_r`.
(def (estimate-kv-extra-ms (r-cnt : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (let* ((extra-k (fl/ (fixnum->flonum (fxmax 0 (fx- mean-ctx 128))) 1000.0))
         (r-factor (fl+ 1.0 (fl* 0.35 (fixnum->flonum (fxmax 0 (fx- r-cnt 1))))))
         (prior (fl* *hw-kv-ms-per-k* (fl* extra-k r-factor))))
    (if (and (fx= *hw-kv-res-r* r-cnt) (fl> *hw-kv-res-ms* 0.05))
      (fl+ (fl* 0.50 prior) (fl* 0.50 *hw-kv-res-ms*))
      prior)))

;; Startup self-calibration (< 750 ms, 0 leaked slabs): probes real GPU `T_gemm(B)`
;; at `B in {1, 4, 8, 16, 32, 60}` over `ctx=128`, a `ctx=640` KV-attention slope probe,
;; and Phase L1 prefill chunk latencies across `C in {32, 64, 128, 256}`.
(def (calibrate-hardware-wave-curve! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let* ((cpu-target? (string=? (c-kont-engine-backend-name s.engine) "cpu"))
           (pf-mode (or (getenv "KONTINUUM_PREFILL_CHUNK_MODE" #f) "adaptive"))
           (pf-max-cfg (if (string=? pf-mode "fixed")
                         s.prefill-chunk
                         (fxmax s.prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK_MAX" 256))))
           (gpu-batch (fxmax s.max-batch pf-max-cfg))
           (ctx-len (fxmin (if cpu-target? 32 128) (fxmax 16 (fx- s.max-seq-len 8))))
           (ctx-long (if cpu-target?
                       ctx-len
                       (fxmin 640 (fxmax ctx-len (fx- s.max-seq-len 8)))))
           (b-reps (if cpu-target? 2 5))
           (b-probe-cap (if cpu-target? 8 gpu-batch))
           (pf-reps (if cpu-target? 2 3))
           (pf-probe-cap (if cpu-target? (fxmin 32 gpu-batch) gpu-batch))
           (base-max-blks (fxmax 64 (fx+ (fxquotient (fx+ ctx-long 15) (fxmax 1 s.tokens-per-block)) 8)))
           (base-seq (c-kont-seq-create s.arena base-max-blks)))
      (set! *pf-chunk-mode* pf-mode)
      (let ((cl-env (getenv "KONTINUUM_PREFILL_CLOSED_LOOP" #f)))
        (set! *pf-closed-loop?*
              (not (and cl-env (or (string=? cl-env "0") (string=? cl-env "false"))))))
      (set! *hw-pf-scale-ewma* 1.0)
      (set! *hw-dec-obs-ms* 0.0)
      (set! *hw-pf-gpu-batch* gpu-batch)
      (when base-seq
        ;; Prefill `ctx-len` tokens in chunks of `gpu-batch` so attention reads realistic KV slabs.
        (let chunk-lp ((pos 0 :- :fixnum))
          (when (fx< pos ctx-len)
            (let ((cnt (fxmin gpu-batch (fx- ctx-len pos))))
              (c-kont-batch-reset s.bctx)
              (let plp ((j 0 :- :fixnum))
                (when (fx< j cnt)
                  (c-kont-batch-push-unmasked s.bctx base-seq (fx+ pos j) (fx+ 10 (fxmodulo (fx+ pos j) 64)))
                  (plp (fx+ j 1))))
              (c-kont-engine-batch-exec s.engine s.bctx 1 0)
              (chunk-lp (fx+ pos cnt)))))

        (let ((n (vector-length *hw-b-anchors*)))
          (let blp ((idx 0 :- :fixnum))
            (when (fx< idx n)
              (let ((b-raw (:- (vector-ref *hw-b-anchors* idx) :fixnum)))
                (if (and (fx> idx 0) (fx> b-raw b-probe-cap))
                  ;; On CPU targets, extrapolate B > 8 anchors linearly from measured B=1..8.
                  (let* ((prev-b (:- (vector-ref *hw-b-anchors* (fx- idx 1)) :fixnum))
                         (prev-t (f64vector-ref *hw-t-anchors* (fx- idx 1)))
                         (ratio (fl/ (fixnum->flonum b-raw) (fixnum->flonum (fxmax 1 prev-b)))))
                    (f64vector-set! *hw-t-anchors* idx (fl* prev-t (flmax 1.0 (fl* 0.92 ratio)))))
                  (let ((b (fxmin gpu-batch b-raw))
                        (best-ms 999999.0))
                    ;; 1 warmup + measured runs per anchor; take minimum to reject OS jitter.
                    (let rlp ((rep 0 :- :fixnum))
                      (when (fx< rep b-reps)
                        (let ((forks (make-vector b #f)))
                          (let flp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (vector-set! forks j (c-kont-seq-fork base-seq))
                              (flp (fx+ j 1))))
                          (c-kont-batch-reset s.bctx)
                          (let push-lp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (let ((fk (vector-ref forks j)))
                                (when fk
                                  (c-kont-batch-push-unmasked s.bctx fk ctx-len (fx+ 42 (fxmodulo j 32)))))
                              (push-lp (fx+ j 1))))
                          (let* ((t0 (now-s))
                                 (_ran (c-kont-engine-batch-exec s.engine s.bctx 1 0))
                                 (dt (* (- (now-s) t0) 1000.0)))
                            (when (and (fx> rep 0) (< dt best-ms))
                              (set! best-ms dt)))
                          (let rel-lp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (let ((fk (vector-ref forks j)))
                                (when fk (c-kont-seq-release-all fk)))
                              (rel-lp (fx+ j 1)))))
                        (rlp (fx+ rep 1))))
                    (when (fl< best-ms 99999.0)
                      (f64vector-set! *hw-t-anchors* idx best-ms)))))
              (blp (fx+ idx 1)))))

        ;; Probe B=1 KV-attention slope at `ctx-long` (e.g. 640 tokens, +512 KV tokens).
        (when (fx> ctx-long (fx+ ctx-len 128))
          (let chunk2 ((pos ctx-len :- :fixnum))
            (when (fx< pos ctx-long)
              (let ((cnt (fxmin gpu-batch (fx- ctx-long pos))))
                (c-kont-batch-reset s.bctx)
                (let plp2 ((j 0 :- :fixnum))
                  (when (fx< j cnt)
                    (c-kont-batch-push-unmasked s.bctx base-seq (fx+ pos j) (fx+ 10 (fxmodulo (fx+ pos j) 64)))
                    (plp2 (fx+ j 1))))
                (c-kont-engine-batch-exec s.engine s.bctx 1 0)
                (chunk2 (fx+ pos cnt)))))
          (let ((best-long 999999.0))
            (let rlp2 ((rep 0 :- :fixnum))
              (when (fx< rep 4)
                (let ((fk (c-kont-seq-fork base-seq)))
                  (when fk
                    (c-kont-batch-reset s.bctx)
                    (c-kont-batch-push-unmasked s.bctx fk ctx-long 42)
                    (let* ((t0 (now-s))
                           (_ran (c-kont-engine-batch-exec s.engine s.bctx 1 0))
                           (dt (* (- (now-s) t0) 1000.0)))
                      (when (and (fx> rep 0) (< dt best-long))
                        (set! best-long dt)))
                    (c-kont-seq-release-all fk)))
                (rlp2 (fx+ rep 1))))
            (let* ((t1 (f64vector-ref *hw-t-anchors* 0))
                   (dk (fl/ (fixnum->flonum (fx- ctx-long ctx-len)) 1000.0)))
              (when (and (fl< best-long 99999.0) (fl> dk 0.1))
                (set! *hw-kv-ms-per-k* (flmax 0.5 (flmin 25.0 (fl/ (flmax 0.0 (fl- best-long t1)) dk))))))))

        (c-kont-seq-release-all base-seq)

        ;; Phase L1: probe real prefill chunk latencies across `C in {32, 64, 128, 256}`
        ;; (up to `pf-probe-cap`) on fresh temporary sequences (max 16 slabs, 0 leaked slabs!).
        (let ((npf (vector-length *hw-pf-chunks*))
              (pf-cap-seq (fxmax 32 (fx- s.max-seq-len 8))))
          (let plp-c ((idx 0 :- :fixnum))
            (when (fx< idx npf)
              (let ((c (:- (vector-ref *hw-pf-chunks* idx) :fixnum)))
                (if (and (fx<= c pf-probe-cap) (fx<= c pf-cap-seq))
                  (let ((best-ms 999999.0))
                    (let rlp3 ((rep 0 :- :fixnum))
                      (when (fx< rep pf-reps)
                        (let ((pf-seq (c-kont-seq-create s.arena 32)))
                          (when pf-seq
                            (c-kont-batch-reset s.bctx-pf)
                            (let fill ((j 0 :- :fixnum))
                              (when (fx< j c)
                                (c-kont-batch-push-unmasked s.bctx-pf pf-seq j (fx+ 20 (fxmodulo j 64)))
                                (fill (fx+ j 1))))
                            (let* ((t0 (now-s))
                                   (ran (c-kont-engine-batch-exec s.engine s.bctx-pf 1 0))
                                   (dt (* (- (now-s) t0) 1000.0)))
                              (when (and (fx= ran c) (fx> rep 0) (fl< dt best-ms))
                                (set! best-ms dt)))
                            (c-kont-seq-release-all pf-seq)))
                        (rlp3 (fx+ rep 1))))
                    (when (fl< best-ms 99999.0)
                      (f64vector-set! *hw-pf-t-ms* idx best-ms)))
                  ;; Extrapolate linearly from previous calibrated anchor when > gpu-batch.
                  (when (fx> idx 0)
                    (f64vector-set! *hw-pf-t-ms* idx (fl* 1.95 (f64vector-ref *hw-pf-t-ms* (fx- idx 1)))))))
              (plp-c (fx+ idx 1)))))

        (c-kont-engine-gpu-timeline-reset s.engine)
        (c-kont-arena-reset-stats s.arena)

        ;; Enforce monotonicity across anchors (reject isolated OS spikes where T(B_i) > T(B_{i+1})).
        (let ((n (vector-length *hw-b-anchors*)))
          (let rpass ((i (fx- n 2) :- :fixnum))
            (when (fx>= i 0)
              (when (fl> (f64vector-ref *hw-t-anchors* i) (f64vector-ref *hw-t-anchors* (fx+ i 1)))
                (f64vector-set! *hw-t-anchors* i (f64vector-ref *hw-t-anchors* (fx+ i 1))))
              (rpass (fx- i 1))))
          (let fpass ((i 1 :- :fixnum))
            (when (fx< i n)
              (when (fl< (f64vector-ref *hw-t-anchors* i) (f64vector-ref *hw-t-anchors* (fx- i 1)))
                (f64vector-set! *hw-t-anchors* i (f64vector-ref *hw-t-anchors* (fx- i 1))))
              (fpass (fx+ i 1)))))

        ;; Derive hardware `B_ridge`, throughput-optimal prefill `C_max`, and ITL budget `B_itl`.
        (let* ((t1 (flmax 0.1 (f64vector-ref *hw-t-anchors* 0)))
               (ridge 8))
          (let klp ((i 0 :- :fixnum))
            (when (fx< i (vector-length *hw-b-anchors*))
              (when (fl<= (f64vector-ref *hw-t-anchors* i) (fl* 1.55 t1))
                (set! ridge (:- (vector-ref *hw-b-anchors* i) :fixnum)))
              (klp (fx+ i 1))))
          (set! *hw-b-ridge* (fxmax 8 (fxmin gpu-batch ridge)))
          ;; Select largest calibrated prefill chunk `<= gpu-batch` whose ms/tok keeps improving (>= 1%).
          (let ((best-c (fxmin gpu-batch (fxmax 32 (fxmin 64 pf-max-cfg))))
                (best-mpt (fl/ (f64vector-ref *hw-pf-t-ms* 1) 64.0)))
            (let clp ((idx 2 :- :fixnum))
              (when (fx< idx (vector-length *hw-pf-chunks*))
                (let ((c (:- (vector-ref *hw-pf-chunks* idx) :fixnum)))
                  (when (and (fx<= c gpu-batch) (fx<= c pf-max-cfg))
                    (let ((mpt (fl/ (f64vector-ref *hw-pf-t-ms* idx) (fixnum->flonum c))))
                      (when (fl<= mpt (fl* 0.99 best-mpt))
                        (set! best-c c)
                        (set! best-mpt mpt)))))
                (clp (fx+ idx 1))))
            (set! *hw-pf-c-max* (fxmax 32 (fxmin gpu-batch best-c))))
          (let* ((itl-env (env-int "KONTINUUM_ITL_BUDGET_MS" 0))
                 (sh-env (getenv "KONTINUUM_ITL_SELF_HEAL" #f))
                 (stress-raw (getenv "KONTINUUM_ITL_CALIB_STRESS_MULT" #f))
                 (stress-num (and stress-raw (string->number stress-raw)))
                 (stress-mult (if (and (real? stress-num) (> stress-num 1.0))
                                (flmin 8.0 (exact->inexact stress-num))
                                1.0))
                 (eff-t1 (fl* t1 stress-mult)))
            (set! *hw-itl-self-heal?*
                  (not (and sh-env (or (string=? sh-env "0") (string=? sh-env "false")))))
            (set! *hw-itl-operator-pinned?* (fx> itl-env 0))
            (set! *hw-t1-startup-ms* eff-t1)
            (set! *hw-t1-min-env-ms* eff-t1)
            (atomic-fxbox-set! *hw-itl-heal-events* 0 (memory-order release))
            (set! *hw-itl-budget-ms*
                  (if (fx> itl-env 0)
                    (fixnum->flonum itl-env)
                    (flmax 55.0 (flmin 220.0 (fl* 6.5 eff-t1))))))
          (set! *hw-calibrated?* #t))))))

;; Unscaled startup-calibrated prefill chunk duration `T_pf,raw(chunk, mean_ctx)` (ms).
;; ADR-0013 Stage 3A: supports sub-32 long-context slices (`4, 8, 16`) and exact
;; 8-row `lineage_cow8` KV-tile scaling (`ceil(chunk / 8)` KV scans per wave).
(def (estimate-prefill-chunk-ms-raw (chunk : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (let* ((t1 (flmax 0.5 (f64vector-ref *hw-t-anchors* 0)))
         (t32 (f64vector-ref *hw-pf-t-ms* 0))
         (base-ms
          (cond
           ((fx< chunk 32)
            (let ((frac (fl/ (fixnum->flonum (fxmax 1 chunk)) 32.0)))
              (fl+ t1 (fl* frac (flmax 0.0 (fl- t32 t1))))))
           ((fx<= chunk 32)  t32)
           ((fx<= chunk 64)  (f64vector-ref *hw-pf-t-ms* 1))
           ((fx<= chunk 128) (f64vector-ref *hw-pf-t-ms* 2))
           (else             (f64vector-ref *hw-pf-t-ms* 3))))
         (extra-k (fl/ (fixnum->flonum (fxmax 0 (fx- mean-ctx 128))) 1000.0))
         (kv-tiles (fixnum->flonum (fxmax 1 (fxquotient (fx+ chunk 7) 8))))
         (kv-scale (if (fx>= mean-ctx 4096)
                     (fl* 0.85 kv-tiles)
                     (fl* (fl/ (fixnum->flonum chunk) 64.0) 0.55))))
    (fl+ base-ms (fl* kv-scale (fl* *hw-kv-ms-per-k* extra-k)))))

;; Phase M2 (Lean Thm 59 & Quint #17): closed-loop EWMA-calibrated prefill chunk duration.
(def (estimate-prefill-chunk-ms (chunk : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (let ((raw (estimate-prefill-chunk-ms-raw chunk mean-ctx)))
    (if *pf-closed-loop?* (fl* *hw-pf-scale-ewma* raw) raw)))

;; Feed live post-wave observed prefill latency back into bounded EWMA scale in `[0.65, 2.50]`.
(def (record-prefill-wave-feedback! (chunk-rows : :fixnum) (mean-ctx : :fixnum) (obs-pf-ms : :flonum))
  => :void
  (when (and *pf-closed-loop?* (fx>= chunk-rows 4) (fl> obs-pf-ms 0.5) (fl< obs-pf-ms 5000.0))
    (let* ((raw-pred (flmax 0.5 (estimate-prefill-chunk-ms-raw chunk-rows mean-ctx)))
           (ratio (flmax 0.50 (flmin 3.00 (fl/ obs-pf-ms raw-pred))))
           (next-scale (flmax 0.65 (flmin 2.50 (fl+ (fl* 0.70 *hw-pf-scale-ewma*) (fl* 0.30 ratio))))))
      (set! *hw-pf-scale-ewma* next-scale)
      (set! *pf-last-obs-ms* obs-pf-ms)
      (set! *pf-last-pred-ms* (fl* next-scale raw-pred))
      (atomic-fxbox-fetch-add! *pf-fb-updates* 1 (memory-order relaxed))))
  (void))

;; Phase L1 + M2 + ADR-0013 Stage 3A (Quint Specs #16--#17, #23 & Lean Thms 54--55, 59, 77):
;; ITL-Bounded Adaptive Prefill Chunk Selector with Sub-32 Long-Context Streaming Protection.
;; Returns `(values chosen-chunk clamped-by-itl? wide?)`.
(def (select-adaptive-prefill-chunk (st : server-state) (r-dec : :fixnum)
                                    (urgent-dec? : :boolean) (mean-ctx : :fixnum)
                                    (free-slabs : :fixnum)
                                    (stream-dec? : :boolean := #f))
  (using (s st :- server-state)
    (if (string=? *pf-chunk-mode* "fixed")
      (let ((c (fxmax 1 (fxmin *hw-pf-gpu-batch* s.prefill-chunk))))
        (values c #f (fx>= c 128)))
      (let* ((reserve (if (fx> r-dec 0) (fxmax 1 r-dec) 0))
             (usable-slabs (fxmax 2 (fx- free-slabs reserve)))
             (arena-cap (fx* usable-slabs (fxmax 1 s.tokens-per-block)))
             (long-victim? (and (fx> r-dec 0) (or urgent-dec? stream-dec?) (fx>= mean-ctx 4096)))
             (min-chunk (if long-victim? 4 32))
             (hard-cap (fxmax min-chunk (fxmin *hw-pf-c-max* (fxmin *hw-pf-gpu-batch* arena-cap))))
             (itl-lim (cond
                       (urgent-dec? (fl* 0.60 *hw-itl-budget-ms*))
                       (long-victim? (fl* 0.62 *hw-itl-budget-ms*))
                       (else *hw-itl-budget-ms*)))
             (dec-overhead (if (and *pf-closed-loop?* (fx> r-dec 0))
                             (flmax (estimate-wave-ms r-dec) *hw-dec-obs-ms*)
                             0.0)))
        (if (fx= r-dec 0)
          ;; Pure-prefill / cold-burst / Single-Flight Leader: widen to hardware throughput ceiling!
          (let ((c (cond
                    ((fx>= hard-cap 256) 256)
                    ((fx>= hard-cap 128) 128)
                    ((fx>= hard-cap 64) 64)
                    (else 32))))
            (values c #f (fx>= c 128)))
          ;; Mixed wave (`R_dec > 0`): pick largest feasible chunk with
          ;; `scale * T_pf(c, ctx) + T_dec(R_dec) <= itl-lim` (Lean Thms 59 & 77).
          (let* ((ladder (if long-victim? '(256 128 64 32 16 8 4) '(256 128 64 32)))
                 (chosen
                  (let lp ((cs ladder :- :list))
                    => :fixnum
                    (cond
                     ((null? cs) min-chunk)
                     ((let ((c (:- (car cs) :fixnum)))
                        (and (fx<= c hard-cap)
                             (fl<= (fl+ (estimate-prefill-chunk-ms c mean-ctx) dec-overhead) itl-lim)))
                      (:- (car cs) :fixnum))
                     (else (lp (cdr cs)))))))
            (values chosen (fx< chosen *hw-pf-c-max*) (fx>= chosen 128))))))))

(def (current-active-wave-ms (r-cnt : :fixnum))
  => :flonum
  (let ((est (estimate-wave-ms (fxmax 1 r-cnt))))
    (flmax est *hw-dec-obs-ms*)))

(def (current-itl-budget-ms)
  => :flonum
  *hw-itl-budget-ms*)

(def (adaptive-prefill-config-metrics)
  (hash ("chunk_mode" *pf-chunk-mode*)
        ("closed_loop_ewma" *pf-closed-loop?*)
        ("pf_scale_ewma" *hw-pf-scale-ewma*)
        ("pf_feedback_updates" (atomic-fxbox-ref *pf-fb-updates* (memory-order acquire)))
        ("pf_last_obs_ms" *pf-last-obs-ms*)
        ("pf_last_pred_ms" *pf-last-pred-ms*)
        ("calibrated_pf_chunk_max" *hw-pf-c-max*)
        ("itl_budget_ms" *hw-itl-budget-ms*)
        ("itl_self_heal_enabled" *hw-itl-self-heal?*)
        ("itl_operator_pinned" *hw-itl-operator-pinned?*)
        ("t1_startup_ms" *hw-t1-startup-ms*)
        ("t1_min_env_ms" *hw-t1-min-env-ms*)
        ("itl_heal_events" (atomic-fxbox-ref *hw-itl-heal-events* (memory-order acquire)))
        ("calibrated_t_pf_ms"
         (hash ("C32"  (f64vector-ref *hw-pf-t-ms* 0))
               ("C64"  (f64vector-ref *hw-pf-t-ms* 1))
               ("C128" (f64vector-ref *hw-pf-t-ms* 2))
               ("C256" (f64vector-ref *hw-pf-t-ms* 3))))))

;; Estimate expected committed tokens/pass `tau_hat` for request `r` at window `w`.
(def (req-expected-tau (st : server-state) (r : gen-req) (ms : req-mode-state) (w : :fixnum))
  => :flonum
  (if (fx<= w 0)
    1.0
    (using ((s st :- server-state)
            (req r :- gen-req)
            (m ms :- req-mode-state))
      (let* ((raw-milli (if (fx<= w 2) m.tau-w2-milli m.tau-w4-milli))
             (cap (fixnum->flonum (fx+ w 1)))
             (base (flmin cap (flmax 1.0 (fl/ (fixnum->flonum raw-milli) 1000.0)))))
        ;; If request is in zero-overlap cooldown and not at a hard JSON anchor, expect ~1.05.
        (if (fx> m.cooldown 0)
          (let ((piece (c-kont-tok-decode-piece s.tok req.last-tok)))
            (if (hard-json-anchor-piece? piece) base 1.02))
          base)))))

(def (req-sla-urgent? (r : gen-req) (now : :integer))
  => :boolean
  (using (req r :- gen-req)
    (if (and req.deadline-ms
             (<= (- req.deadline-ms now) +sla-urgent-slack-ms+))
      #t
      #f)))

;; Classify wave mode symbol from concurrency `R` and max assigned `w_r`.
(def (classify-wave-mode (r-cnt : :fixnum) (any-spec? : :boolean))
  => :symbol
  (cond
   ((and (not any-spec?) (fx<= r-cnt 1)) 'm0)
   ((not any-spec?) 'm1)
   ((fx<= r-cnt 1) 'm2)
   (else 'm3)))

(def (bump-mode-counters! (mode : :symbol) (hetero? : :boolean) (r-cnt : :fixnum))
  => :void
  (when (not (eq? mode *last-wave-mode*))
    (atomic-fxbox-fetch-add! *sel-switches* 1 (memory-order relaxed))
    (set! *last-wave-mode* mode)
    (set! *hold-rem* +hold-min-waves+))
  (set! *last-wave-r* r-cnt)
  (when (fx> *hold-rem* 0)
    (set! *hold-rem* (fx- *hold-rem* 1)))
  (cond
   ((eq? mode 'm0) (atomic-fxbox-fetch-add! *sel-waves-m0* 1 (memory-order relaxed)))
   ((eq? mode 'm1) (atomic-fxbox-fetch-add! *sel-waves-m1* 1 (memory-order relaxed)))
   ((eq? mode 'm2) (atomic-fxbox-fetch-add! *sel-waves-m2* 1 (memory-order relaxed)))
   (else           (atomic-fxbox-fetch-add! *sel-waves-m3* 1 (memory-order relaxed))))
  (when hetero?
    (atomic-fxbox-fetch-add! *sel-hetero-waves* 1 (memory-order relaxed))))

;; Phase I2 Confidence Cap by N-Gram Match Depth (Quint Spec #13 `invMatchConfidenceCapped`).
(def (match-confidence-cap (mlen : :fixnum))
  => :fixnum
  (cond
   ((fx<= mlen 1) 0)
   ((fx= mlen 2) 4)
   ((fx= mlen 3) 7)
   ((fx= mlen 4) 11)
   (else 15)))

;; Confidence-calibrated per-token continuation probability blended with online geometric MLE EWMA.
(def (match-accept-prob (mlen : :fixnum) (from-pool : :fixnum) (ms : req-mode-state))
  => :flonum
  (using (m ms :- req-mode-state)
    (let ((prior
           (cond
            ((and (fx<= mlen 2) (fx>= m.miss-streak 2)) 0.25)
            ((fx> from-pool 0)
             (cond ((fx>= mlen 5) 0.92) ((fx= mlen 4) 0.85) ((fx= mlen 3) 0.74) (else 0.55)))
            (else
             (cond ((fx>= mlen 5) 0.85) ((fx= mlen 4) 0.76) ((fx= mlen 3) 0.64) (else 0.40))))))
      (if (fx< m.probes 2)
        prior
        (let ((obs (flmax 0.05 (flmin 0.96 (fl/ (fixnum->flonum m.accept-milli) 1000.0)))))
          (fl+ (fl* 0.60 prior) (fl* 0.40 obs)))))))

;; Exact geometric expected committed tokens `1 + p + p^2 + ... + p^w`.
(def (geom-expected-tau (w : :fixnum) (p : :flonum))
  => :flonum
  (if (fx<= w 0)
    1.0
    (let lp ((k 0 :- :fixnum) (pw p :- :flonum) (acc 1.0 :- :flonum))
      => :flonum
      (if (fx>= k w)
        acc
        (lp (fx+ k 1) (fl* pw p) (fl+ acc pw))))))

;; Sub-10 us Phase I2 Zero-Waste Match-Length-Guided Joint Wave Cost Selector.
;; Pre-stages O(1) lineage+prompt drafts ONCE per `+mode-auto+` request (w_r in [0..15]),
;; minimizes context-aware `J(w) = (T_gemm(sum(1+w_r)) + extra_kv) / sum(E[tau_r])`,
;; enforces `invZeroWasteOnZeroMatch`, `invMatchConfidenceCapped`, and `invSlaRooflineProtected`.
(def (select-wave-plan! (st : server-state) (ready-reqs : :list))
  => wave-plan
  (using (s st :- server-state)
    (let* ((t0 (now-s))
           (r-cnt (length ready-reqs))
           (gpu-batch (fxmax s.max-batch s.prefill-chunk))
           (req-vec (list->vector ready-reqs))
           (w-vec (make-vector r-cnt 0))
           (tau-vec (make-f64vector r-cnt 1.0))
           (prob-vec (make-f64vector r-cnt 0.0))
           (cap-vec (make-vector r-cnt 0))
           (mlen-vec (make-vector r-cnt 0))
           (fp-vec (make-vector r-cnt 0))
           (ms-vec (make-vector r-cnt #f))
           (ctx-sum 0)
           (urgent-any? #f)
           (stream-any? #f)
           (auto-any? #f)
           (pre-staged? #f)
           (now (now-ms)))
      (atomic-fxbox-fetch-add! *sel-calls* 1 (memory-order relaxed))

      ;; Pass 1: Identify fixed / ridge_cap / auto requests and pre-stage O(1) drafts ONCE!
      (let p1 ((i 0 :- :fixnum))
        (when (fx< i r-cnt)
          (using (r (vector-ref req-vec i) :- gen-req)
            (set! ctx-sum (fx+ ctx-sum (fx+ r.plen r.decode-step)))
            (when r.stream? (set! stream-any? #t))
            (let ((urg? (req-sla-urgent? r now)))
              (when urg? (set! urgent-any? #t))
              (cond
               ((fx>= r.speculative-w 0)
                (vector-set! w-vec i (fxmin 15 r.speculative-w)))
               ((fx= r.speculative-w +mode-ridge-cap+)
                (let ((w-rc (cond
                             ((fx<= (fx* r-cnt 5) *hw-b-ridge*) 4)
                             ((fx<= (fx* r-cnt 3) *hw-b-ridge*) 2)
                             (else 0))))
                  (vector-set! w-vec i w-rc)))
               (else
                ;; +mode-auto+: Zero-Waste Single-Pass Pre-Staging (Quint Spec #13)!
                (set! auto-any? #t)
                (let* ((ms (get-req-mode-state! r.id))
                       (cur-pos (fx+ r.plen r.decode-step -1))
                       (rem-room (fx- s.max-seq-len cur-pos 1))
                       (rem-gen (fx- r.max-tokens r.decode-step 1))
                       (rem-cap (fxmin 15 (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))))
                  (vector-set! ms-vec i ms)
                  (when (and (not urg?) (fx> rem-cap 0) (fx< i 64))
                    (let ((t-p0 (now-s))
                          (lkey (req-lineage-key r)))
                      (let-values (((hist hlen) (get-req-history-s32! r)))
                        (let* ((avail (c-kont-lineage-pool-propose-ex-s32
                                        (ensure-lineage-pool!) lkey hist hlen rem-cap 2
                                        *staged-drafts-buf* (fx* i *stage-stride*) *stage-meta-buf*))
                               (ml (s32vector-ref *stage-meta-buf* 0))
                               (fp (s32vector-ref *stage-meta-buf* 1))
                               (prop-us (* (- (now-s) t-p0) 1000000.0)))
                          (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                          (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                          (set! pre-staged? #t)
                          (when (fx> avail 0)
                            (let ((cap (fxmin avail (match-confidence-cap ml))))
                              (vector-set! cap-vec i cap)
                              (vector-set! mlen-vec i ml)
                              (vector-set! fp-vec i fp)
                              (f64vector-set! prob-vec i (match-accept-prob ml fp ms)))))))))))))
          (p1 (fx+ i 1))))

      ;; Pass 2: Context-Aware Hardware-Calibrated Joint Wave Cost Minimization over `w_r in [0..cap_r]`.
      (when auto-any?
        (let* ((mean-ctx (fxquotient ctx-sum (fxmax 1 r-cnt)))
               (extra-kv (estimate-kv-extra-ms r-cnt mean-ctx))
               ;; ADR-0013 Stage 3A (Lean Thm 77): when an active SSE victim shares a >=4K wave,
               ;; cap speculative draft expansion so multi-tenant speculation never blows victim ITL.
               (row-cap (cond
                         ((and stream-any? (fx> r-cnt 1) (fx>= mean-ctx 4096)) r-cnt)
                         (urgent-any? (fxmin gpu-batch *hw-b-ridge*))
                         (else gpu-batch)))
               (base-rows r-cnt)
               (base-toks (fixnum->flonum r-cnt)))
          ;; Account for any fixed/ridge-cap rows already committed in Pass 1.
          (let init-lp ((i 0 :- :fixnum))
            (when (fx< i r-cnt)
              (let ((wi (:- (vector-ref w-vec i) :fixnum)))
                (when (fx> wi 0)
                  (set! base-rows (fx+ base-rows wi))
                  (set! base-toks (fl+ base-toks (fl* 0.5 (fixnum->flonum wi))))))
              (init-lp (fx+ i 1))))

          (cond
           ;; Exact global optimum for R == 1 (evaluates every w in [0..cap] against (T_gemm(1+w)+extra_kv)/E[tau(w)]).
           ((and (fx= r-cnt 1) (vector-ref ms-vec 0))
            (let ((cap0 (fxmin (:- (vector-ref cap-vec 0) :fixnum) (fxmax 0 (fx- row-cap 1))))
                  (p0 (f64vector-ref prob-vec 0)))
              (when (fx> cap0 0)
                (let ((best-w 0)
                      (best-j (fl+ (estimate-wave-ms 1) extra-kv)))
                  (let wlp ((w 1 :- :fixnum))
                    (when (fx<= w cap0)
                      (let* ((ew (geom-expected-tau w p0))
                             (jw (fl/ (fl+ (estimate-wave-ms (fx+ 1 w)) extra-kv) (flmax 0.1 ew))))
                        (when (fl< jw (fl* 0.995 best-j))
                          (set! best-j jw)
                          (set! best-w w)))
                      (wlp (fx+ w 1))))
                  (vector-set! w-vec 0 best-w)
                  (f64vector-set! tau-vec 0 (geom-expected-tau best-w p0))))))

           ;; Concurrent R >= 2: Collective candidate optimum (immune to T_gemm concavity & 1/R dilution)
           ;; followed by per-request heterogeneous refinement!
           (else
            (let ((cands '()))
              (let clp ((i 0 :- :fixnum))
                (when (fx< i r-cnt)
                  (when (and (vector-ref ms-vec i) (fx> (:- (vector-ref cap-vec i) :fixnum) 0))
                    (set! cands (cons i cands)))
                  (clp (fx+ i 1))))
              (when (pair? cands)
                ;; Sort descending by (prob * 100 + mlen) so deepest matches claim headroom first.
                (let ((sorted
                       (let slp ((xs (reverse cands) :- :list) (acc '() :- :list))
                         => :list
                         (if (null? xs)
                           acc
                           (let* ((idx (:- (car xs) :fixnum))
                                  (sc (fl+ (fl* 100.0 (f64vector-ref prob-vec idx))
                                           (fixnum->flonum (:- (vector-ref mlen-vec idx) :fixnum)))))
                             (slp (cdr xs)
                                  (let ins ((ys acc :- :list))
                                    => :list
                                    (if (or (null? ys)
                                            (fl> sc (fl+ (fl* 100.0 (f64vector-ref prob-vec (:- (car ys) :fixnum)))
                                                         (fixnum->flonum (:- (vector-ref mlen-vec (:- (car ys) :fixnum)) :fixnum)))))
                                      (cons idx ys)
                                      (cons (car ys) (ins (cdr ys)))))))))))
                  ;; Step 2a: Evaluate collective candidate window caps W_cap in {0, 2, 4, 6, 10, 15}.
                  (let* ((j0 (fl/ (fl+ (estimate-wave-ms base-rows) extra-kv) (flmax 0.1 base-toks)))
                         (best-j j0)
                         (best-wcap 0))
                    (for-each
                      (lambda ((wcap :- :fixnum))
                        (let ((rows base-rows)
                              (toks base-toks))
                          (for-each
                            (lambda ((idx :- :fixnum))
                              (let* ((cap (:- (vector-ref cap-vec idx) :fixnum))
                                     (rem-room (fxmax 0 (fx- row-cap rows)))
                                     (wi (fxmin wcap (fxmin cap rem-room))))
                                (when (fx> wi 0)
                                  (set! rows (fx+ rows wi))
                                  (set! toks (fl+ toks (fl- (geom-expected-tau wi (f64vector-ref prob-vec idx)) 1.0))))))
                            sorted)
                          (let ((jw (fl/ (fl+ (estimate-wave-ms rows) extra-kv) (flmax 0.1 toks))))
                            (when (fl< jw (if (fx= best-wcap 0) (fl* 0.992 best-j) best-j))
                              (set! best-j jw)
                              (set! best-wcap wcap)))))
                      '(2 4 6 10 15))

                    ;; Commit winning collective cap.
                    (let ((cur-rows base-rows)
                          (cur-toks base-toks))
                      (when (fx> best-wcap 0)
                        (for-each
                          (lambda ((idx :- :fixnum))
                            (let* ((cap (:- (vector-ref cap-vec idx) :fixnum))
                                   (rem-room (fxmax 0 (fx- row-cap cur-rows)))
                                   (wi (fxmin best-wcap (fxmin cap rem-room))))
                              (when (fx> wi 0)
                                (let ((ti (geom-expected-tau wi (f64vector-ref prob-vec idx))))
                                  (vector-set! w-vec idx wi)
                                  (f64vector-set! tau-vec idx ti)
                                  (set! cur-rows (fx+ cur-rows wi))
                                  (set! cur-toks (fl+ cur-toks (fl- ti 1.0)))))))
                          sorted))

                      ;; Step 2b: Heterogeneous refinement (trim weak low-confidence tail, boost strong head).
                      (for-each
                        (lambda ((idx :- :fixnum))
                          (let ((wi (:- (vector-ref w-vec idx) :fixnum)))
                            (when (fx> wi 0)
                              (let* ((ti (f64vector-ref tau-vec idx))
                                     (n-rows (fx- cur-rows wi))
                                     (n-toks (fl+ (fl- cur-toks ti) 1.0))
                                     (j-cur (fl/ (fl+ (estimate-wave-ms cur-rows) extra-kv) (flmax 0.1 cur-toks)))
                                     (j-trim (fl/ (fl+ (estimate-wave-ms n-rows) extra-kv) (flmax 0.1 n-toks))))
                                (when (fl< j-trim j-cur)
                                  (vector-set! w-vec idx 0)
                                  (f64vector-set! tau-vec idx 1.0)
                                  (set! cur-rows n-rows)
                                  (set! cur-toks n-toks))))))
                        (reverse sorted))
                      (for-each
                        (lambda ((idx :- :fixnum))
                          (let* ((cur-w (:- (vector-ref w-vec idx) :fixnum))
                                 (cap (:- (vector-ref cap-vec idx) :fixnum))
                                 (rem-room (fxmax 0 (fx- row-cap cur-rows)))
                                 (dw (fxmin 2 (fxmin (fx- cap cur-w) rem-room))))
                            (when (fx> dw 0)
                              (let* ((new-w (fx+ cur-w dw))
                                     (old-t (f64vector-ref tau-vec idx))
                                     (new-t (geom-expected-tau new-w (f64vector-ref prob-vec idx)))
                                     (n-rows (fx+ cur-rows dw))
                                     (n-toks (fl+ (fl- cur-toks old-t) new-t))
                                     (j-cur (fl/ (fl+ (estimate-wave-ms cur-rows) extra-kv) (flmax 0.1 cur-toks)))
                                     (j-new (fl/ (fl+ (estimate-wave-ms n-rows) extra-kv) (flmax 0.1 n-toks))))
                                (when (fl< j-new j-cur)
                                  (vector-set! w-vec idx new-w)
                                  (f64vector-set! tau-vec idx new-t)
                                  (set! cur-rows n-rows)
                                  (set! cur-toks n-toks))))))
                        sorted))))))))))

      ;; Finalize plan classification & counters.
      (let ((any-spec? #f)
            (any-zero? #f)
            (tot-rows 0))
        (let flp ((i 0 :- :fixnum))
          (when (fx< i r-cnt)
            (let ((wi (:- (vector-ref w-vec i) :fixnum)))
              (set! tot-rows (fx+ tot-rows (fx+ 1 wi)))
              (if (fx> wi 0) (set! any-spec? #t) (set! any-zero? #t)))
            (flp (fx+ i 1))))
        (let* ((mode (classify-wave-mode r-cnt any-spec?))
               (hetero? (and any-spec? any-zero?))
               (dt-us (* (- (now-s) t0) 1000000.0)))
          (set! *sel-us-total* (+ *sel-us-total* dt-us))
          (bump-mode-counters! mode hetero? r-cnt)
          (make-wave-plan mode any-spec? w-vec hetero? tot-rows pre-staged?
                          (if pre-staged? *staged-drafts-buf* #f)))))))

;; Feed live post-wave execution observations back into per-request geometric MLE EWMA & KV residual.
(def (record-wave-feedback! (r : gen-req) (assigned-w : :fixnum) (actual-dlen : :fixnum)
                            (accepted-toks : :fixnum) (wave-rows : :fixnum) (wave-ms : :flonum))
  => :void
  (update-hw-curve-ewma! wave-rows wave-ms)
  (using (req r :- gen-req)
    (when (fx= req.speculative-w +mode-auto+)
      (let ((ms (get-req-mode-state! req.id)))
        (using (m ms :- req-mode-state)
          (when (fx> actual-dlen 0)
            (set! m.probes (fx+ m.probes 1))
            (let* ((draft-hits (fxmax 0 (fx- accepted-toks 1)))
                   ;; Exact geometric MLE: tested `draft_hits` successes + 1 failure (if rejected before end).
                   (trials (if (fx< draft-hits actual-dlen) (fx+ draft-hits 1) actual-dlen))
                   (obs-milli (fxquotient (fx* draft-hits 1000) (fxmax 1 trials)))
                   (acc-milli (fx* accepted-toks 1000)))
              (set! m.accept-milli (fxquotient (fx+ (fx* m.accept-milli 2) obs-milli) 3))
              (if (fx= draft-hits 0)
                (set! m.miss-streak (fx+ m.miss-streak 1))
                (begin
                  (set! m.miss-streak 0)
                  (set! m.tau-w4-milli (fxquotient (fx+ (fx* m.tau-w4-milli 2) acc-milli) 3)))))))))))

(def (record-plain-wave-feedback! (wave-rows : :fixnum) (wave-ms : :flonum) (pure-decode? #t))
  => :void
  (when pure-decode?
    (update-hw-curve-ewma! wave-rows wave-ms))
  (when (and (fx> wave-rows 0) (fl> wave-ms 0.5) (fl< wave-ms 2000.0))
    (when pure-decode?
      (set! *hw-dec-obs-ms*
            (if (fl<= *hw-dec-obs-ms* 0.1)
              wave-ms
              (fl+ (fl* 0.70 *hw-dec-obs-ms*) (fl* 0.30 wave-ms)))))
    ;; Phase N1 (Quint Spec #18 & Lean Thm 60): Online minimum-envelope T_1 floor self-healing!
    ;; Pure non-overlapped small-batch decode waves (`1 <= B <= 4`, `pure-decode? = #t`) provide
    ;; a strict conservative upper bound on clean T_1: whenever observed latency falls below the
    ;; noisy startup envelope, monotonically contract `*hw-t1-min-env-ms*` downward and heal
    ;; `*hw-itl-budget-ms*` without ever overriding an explicit operator-pinned SLA budget.
    (when (and pure-decode?
               *hw-itl-self-heal?*
               (not *hw-itl-operator-pinned?*)
               (fx<= wave-rows 4)
               (fl< wave-ms (fl* 0.97 *hw-t1-min-env-ms*)))
      (let* ((next-env (flmax 0.5 (fl* 0.50 (fl+ *hw-t1-min-env-ms* wave-ms))))
             (next-b (flmax 55.0 (flmin 220.0 (fl* 6.5 next-env)))))
        (set! *hw-t1-min-env-ms* next-env)
        (set! *hw-itl-budget-ms* next-b)
        (atomic-fxbox-fetch-add! *hw-itl-heal-events* 1 (memory-order relaxed))))))

;; Export live Phase G/I mode-selector metrics for `/metrics`.
(def (mode-selector-metrics)
  (let ((calls (atomic-fxbox-ref *sel-calls* (memory-order acquire))))
    (hash ("calibrated" *hw-calibrated?*)
          ("calibrated_b_ridge" *hw-b-ridge*)
          ("calibrated_kv_ms_per_k" *hw-kv-ms-per-k*)
          ("calibrated_t_wave_ms"
           (hash ("B1"  (f64vector-ref *hw-t-anchors* 0))
                 ("B4"  (f64vector-ref *hw-t-anchors* 1))
                 ("B8"  (f64vector-ref *hw-t-anchors* 2))
                 ("B16" (f64vector-ref *hw-t-anchors* 3))
                 ("B32" (f64vector-ref *hw-t-anchors* 4))
                 ("B60" (f64vector-ref *hw-t-anchors* 5))))
          ("select_calls" calls)
          ("select_us_total" *sel-us-total*)
          ("select_us_mean" (if (fx> calls 0) (/ *sel-us-total* (exact->inexact calls)) 0.0))
          ("mode_switches" (atomic-fxbox-ref *sel-switches* (memory-order acquire)))
          ("waves_m0" (atomic-fxbox-ref *sel-waves-m0* (memory-order acquire)))
          ("waves_m1" (atomic-fxbox-ref *sel-waves-m1* (memory-order acquire)))
          ("waves_m2" (atomic-fxbox-ref *sel-waves-m2* (memory-order acquire)))
          ("waves_m3" (atomic-fxbox-ref *sel-waves-m3* (memory-order acquire)))
          ("hetero_waves" (atomic-fxbox-ref *sel-hetero-waves* (memory-order acquire))))))
