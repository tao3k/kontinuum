;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware Wave-Curve Self-Calibration, Phase L1/M2 Closed-Loop EWMA
;;; Adaptive Prefill Chunking, and Phase N1 Minimum-Envelope ITL Self-Healing.
;;;
;;; Extracted from `server/scheduler-plane/features/speculative-cascade/mode-selector.ss` (cutting it from 933L -> ~440L) so
;;; hardware calibration & ITL budgeting stay cleanly decoupled from per-request
;;; speculative window selection. Re-exported transparently by `mode-selector.ss`.
;;;
;;; Formal grounding:
;;;   - Quint Specs #16 (`adaptive_prefill_chunking`), #17 (`kv_tiering_closed_loop_itl`),
;;;     #18 (`async_prefetch_envelope_itl`), and #23 (`sliced_pipelined_kv_tiering`)
;;;   - Lean 4 Theorems 54--55, 59--60, 77
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

(export hw-calibrated?
        hw-b-ridge
        hw-kv-ms-per-k
        hw-t-anchor-ref
        reset-hw-calibration-stats!
        estimate-wave-ms
        update-hw-curve-ewma!
        estimate-kv-extra-ms
        calibrate-hardware-wave-curve!
        estimate-prefill-chunk-ms-raw
        estimate-prefill-chunk-ms
        record-prefill-wave-feedback!
        set-adaptive-prefill-chunk-cap!
        adaptive-prefill-chunk-cap
        select-adaptive-prefill-chunk
        current-active-wave-ms
        current-itl-budget-ms
        record-plain-wave-feedback!
        adaptive-prefill-config-metrics)

;; Immutable hardware-calibrated wave-curve, prefill-chunk EWMA, and Phase N1
;; ITL self-healing snapshot published atomically via lock-free CAS.
(def *hw-b-anchors* (vector 1 4 8 16 32 60))
(def *hw-pf-chunks* (vector 32 64 128 256))

(defstruct hw-calib-state
  ((t-anchors         : :f64vector)
   (kv-ms-per-k       : :flonum)
   (kv-res-ms         : :flonum)
   (kv-res-r          : :fixnum)
   (b-ridge           : :fixnum)
   (calibrated?       : :boolean)
   (pf-t-ms           : :f64vector)
   (pf-c-max          : :fixnum)
   (pf-gpu-batch      : :fixnum)
   (itl-budget-ms     : :flonum)
   (pf-chunk-mode     : :string)
   (pf-closed-loop?   : :boolean)
   (pf-scale-ewma     : :flonum)
   (dec-obs-ms        : :flonum)
   (pf-last-obs-ms    : :flonum)
   (pf-last-pred-ms   : :flonum)
   (itl-self-heal?    : :boolean)
   (itl-op-pinned?    : :boolean)
   (t1-startup-ms     : :flonum)
   (t1-min-env-ms     : :flonum))
  final: #t)

(def (%make-initial-hw-calib-state) => hw-calib-state
  (hw-calib-state
    (f64vector 15.0 17.0 21.0 30.0 50.0 85.0)
    4.0 0.0 0 12 #f
    (f64vector 25.0 35.0 60.0 110.0)
    256 256 180.0 "adaptive" #t 1.0 0.0 0.0 0.0
    #t #f 15.0 15.0))

(def %hw-calib-state-ab (make-atomic-box (%make-initial-hw-calib-state)))

(def (%hw-calib-ref) => hw-calib-state
  (:- (atomic-box-ref %hw-calib-state-ab (memory-order acquire))
      hw-calib-state))

(def (%hw-calib-cas! (updater : :procedure)) => hw-calib-state
  (let cas-loop ()
    (let* ((cur (%hw-calib-ref))
           (nxt (:- (updater cur) hw-calib-state))
           (prev (atomic-box-compare-and-swap!
                   %hw-calib-state-ab cur nxt (memory-order acquire-release))))
      (if (eq? prev cur)
        nxt
        (cas-loop)))))

(def *pf-fb-updates* (make-atomic-fxbox 0))
(def *hw-itl-heal-events* (make-atomic-fxbox 0))

(def (hw-calibrated?) => :boolean
  (if (hw-calib-state-calibrated? (%hw-calib-ref)) #t #f))
(def (hw-b-ridge) => :fixnum
  (:- (hw-calib-state-b-ridge (%hw-calib-ref)) :fixnum))
(def (hw-kv-ms-per-k) => :flonum
  (:- (hw-calib-state-kv-ms-per-k (%hw-calib-ref)) :flonum))
(def (hw-t-anchor-ref (idx : :fixnum)) => :flonum
  (f64vector-ref (hw-calib-state-t-anchors (%hw-calib-ref)) idx))

(def (reset-hw-calibration-stats!)
  => :void
  (%hw-calib-cas!
    (lambda ((cur :- hw-calib-state))
      (using (c cur :- hw-calib-state)
        (hw-calib-state
          c.t-anchors c.kv-ms-per-k 0.0 0 c.b-ridge c.calibrated?
          c.pf-t-ms c.pf-c-max c.pf-gpu-batch c.itl-budget-ms
          c.pf-chunk-mode c.pf-closed-loop? 1.0 0.0 0.0 0.0
          c.itl-self-heal? c.itl-op-pinned? c.t1-startup-ms c.t1-min-env-ms))))
  (atomic-fxbox-set! *pf-fb-updates* 0 (memory-order release))
  (atomic-fxbox-set! *hw-itl-heal-events* 0 (memory-order release)))

(def (%estimate-wave-ms-from (t-anchors : :f64vector) (rows : :fixnum))
  => :flonum
  (let ((b (fxmax 1 rows))
        (n (vector-length *hw-b-anchors*)))
    (cond
     ((fx<= b (vector-ref *hw-b-anchors* 0))
      (f64vector-ref t-anchors 0))
     ((fx>= b (vector-ref *hw-b-anchors* (fx- n 1)))
      (let* ((b0 (:- (vector-ref *hw-b-anchors* (fx- n 2)) :fixnum))
             (b1 (:- (vector-ref *hw-b-anchors* (fx- n 1)) :fixnum))
             (t0 (f64vector-ref t-anchors (fx- n 2)))
             (t1 (f64vector-ref t-anchors (fx- n 1)))
             (slope (flmax 0.05 (fl/ (fl- t1 t0) (fixnum->flonum (fxmax 1 (fx- b1 b0)))))))
        (fl+ t1 (fl* slope (fixnum->flonum (fx- b b1))))))
     (else
      (let lp ((i 0 :- :fixnum))
        => :flonum
        (let ((b0 (:- (vector-ref *hw-b-anchors* i) :fixnum))
              (b1 (:- (vector-ref *hw-b-anchors* (fx+ i 1)) :fixnum)))
          (if (and (fx>= b b0) (fx<= b b1))
            (let* ((t0 (f64vector-ref t-anchors i))
                   (t1 (f64vector-ref t-anchors (fx+ i 1)))
                   (frac (fl/ (fixnum->flonum (fx- b b0))
                              (fixnum->flonum (fxmax 1 (fx- b1 b0))))))
              (fl+ t0 (fl* frac (fl- t1 t0))))
            (lp (fx+ i 1)))))))))

;; Piecewise-linear interpolation of live hardware `T_wave(B)` (ms).
(def (estimate-wave-ms (rows : :fixnum))
  => :flonum
  (%estimate-wave-ms-from (hw-calib-state-t-anchors (%hw-calib-ref)) rows))

;; Update live context-attention residual `max(0, obs_ms - T_gemm(rows))` gently with EWMA.
;; Leaves startup-calibrated `T_gemm(B)` anchors intact across varying context lengths.
(def (update-hw-curve-ewma! (rows : :fixnum) (obs-ms : :flonum) (wave-r : :fixnum := 0))
  => :void
  (when (and (fx> rows 0) (fl> obs-ms 0.2) (fl< obs-ms 5000.0))
    (%hw-calib-cas!
      (lambda ((cur :- hw-calib-state))
        (using (c cur :- hw-calib-state)
          (let* ((gemm (%estimate-wave-ms-from c.t-anchors rows))
                 (raw-res (flmax 0.0 (fl- obs-ms gemm)))
                 (clamped (flmin (fl* 2.5 gemm) raw-res))
                 (next-res (if (fx= c.kv-res-r wave-r)
                             (fl+ (fl* 0.70 c.kv-res-ms) (fl* 0.30 clamped))
                             clamped)))
            (hw-calib-state
              c.t-anchors c.kv-ms-per-k next-res wave-r c.b-ridge c.calibrated?
              c.pf-t-ms c.pf-c-max c.pf-gpu-batch c.itl-budget-ms
              c.pf-chunk-mode c.pf-closed-loop? c.pf-scale-ewma c.dec-obs-ms
              c.pf-last-obs-ms c.pf-last-pred-ms
              c.itl-self-heal? c.itl-op-pinned? c.t1-startup-ms c.t1-min-env-ms))))))
  (void))

;; Analytical + live-residual context-KV attention floor `extra_kv_ms(R, mean_ctx)`.
;; All `(1 + w_r)` draft rows of request `r` reuse the same KV slabs in `lineage_cow8`,
;; so `extra_kv_ms` is amortized across committed tokens rather than scaling with `w_r`.
(def (estimate-kv-extra-ms (r-cnt : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (using (c (%hw-calib-ref) :- hw-calib-state)
    (let* ((extra-k (fl/ (fixnum->flonum (fxmax 0 (fx- mean-ctx 128))) 1000.0))
           (r-factor (fl+ 1.0 (fl* 0.35 (fixnum->flonum (fxmax 0 (fx- r-cnt 1))))))
           (prior (fl* c.kv-ms-per-k (fl* extra-k r-factor))))
      (if (and (fx= c.kv-res-r r-cnt) (fl> c.kv-res-ms 0.05))
        (fl+ (fl* 0.50 prior) (fl* 0.50 c.kv-res-ms))
        prior))))

(def *hw-prefill-chunk-mode* (make-parameter "adaptive"))
(def *hw-prefill-closed-loop-default* (make-parameter #t))
(def *hw-itl-self-heal-default* (make-parameter #t))
(def *hw-itl-calib-stress-mult* (make-parameter 1.0))

;; Startup self-calibration (< 750 ms, 0 leaked slabs): probes real GPU `T_gemm(B)`
;; at `B in {1, 4, 8, 16, 32, 60}` over `ctx=128`, a `ctx=640` KV-attention slope probe,
;; and Phase L1 prefill chunk latencies across `C in {32, 64, 128, 256}`.
(def (calibrate-hardware-wave-curve! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let* ((skip-calib? (fx> (env-int "KONTINUUM_SKIP_HW_CALIB" 0) 0))
           (cpu-target? (string=? (c-kont-engine-backend-name s.engine) "cpu"))
           (large-slab? (or (fx>= s.bytes-per-block 16777216)
                            (fx>= (c-kont-model-ssm-pool-slot-bytes s.model) 16777216)))
           (det-flag s.deterministic-gemm)
           (pf-mode (let ((m (*hw-prefill-chunk-mode*))) (if (string? m) m "adaptive")))
           (pf-max-cfg (if (string=? pf-mode "fixed")
                         s.prefill-chunk
                         (fxmax s.prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK_MAX" 256))))
           (gpu-batch (fxmax s.max-batch pf-max-cfg))
           (tpb (fxmax 1 s.tokens-per-block))
           (arena-toks (fx* (fxmax 1 (fx- s.arena-blocks 2)) tpb))
           (ctx-len (fxmin (cond (cpu-target? 32) (large-slab? 64) (else 128))
                           (fxmin arena-toks (fxmax 16 (fx- s.max-seq-len 8)))))
           (ctx-long (if (or cpu-target? large-slab?)
                       ctx-len
                       (fxmin 640 (fxmin arena-toks (fxmax ctx-len (fx- s.max-seq-len 8))))))
           (ctx-blks (fxmax 1 (fxquotient (fx+ ctx-len (fx- tpb 1)) tpb)))
           (ssm-cap (if (fx= (c-kont-model-ssm-decoupled s.model) 1)
                      (fxmax 2 (emmu-arena-ssm-capacity s.arena))
                      s.arena-blocks))
           (max-fork-slabs (fxmin (fxmax 1 (fx- ssm-cap 2))
                                  (fxmax 1 (fx- s.arena-blocks (fx+ ctx-blks 2)))))
           (b-reps (if (or cpu-target? large-slab?) 2 5))
           (b-probe-cap (cond (cpu-target? (fxmin 8 max-fork-slabs))
                              (large-slab? (fxmin 8 (fxmin gpu-batch max-fork-slabs)))
                              (else (fxmin gpu-batch max-fork-slabs))))
           (pf-reps (if (or cpu-target? large-slab?) 2 3))
           (pf-arena-toks (fx* (fxmax 1 (fx- s.arena-blocks 1)) tpb))
           (pf-probe-cap (cond (cpu-target? (fxmin 32 (fxmin gpu-batch pf-arena-toks)))
                               (large-slab? (fxmin 64 (fxmin gpu-batch pf-arena-toks)))
                               (else (fxmin gpu-batch pf-arena-toks))))
           (base-max-blks (fxmax 16 (fx+ (fxquotient (fx+ ctx-long (fx- tpb 1)) tpb) 8)))
           (base-seq (if skip-calib? #f (emmu-seq-create s.arena base-max-blks)))
           (prev-st (%hw-calib-ref))
           (closed-loop? (if (*hw-prefill-closed-loop-default*) #t #f))
           (loc-t-anchors (f64vector-copy (hw-calib-state-t-anchors prev-st)))
           (loc-pf-t-ms   (f64vector-copy (hw-calib-state-pf-t-ms prev-st)))
           (loc-kv-ms-per-k (hw-calib-state-kv-ms-per-k prev-st)))
      (when skip-calib?
        (using (p prev-st :- hw-calib-state)
          (atomic-box-set!
            %hw-calib-state-ab
            (hw-calib-state
              loc-t-anchors loc-kv-ms-per-k p.kv-res-ms p.kv-res-r
              (fxmax 8 (fxmin gpu-batch 16)) #t
              loc-pf-t-ms (fxmax 32 (fxmin gpu-batch (fxmin 64 pf-max-cfg)))
              gpu-batch p.itl-budget-ms pf-mode closed-loop?
              1.0 0.0 p.pf-last-obs-ms p.pf-last-pred-ms
              p.itl-self-heal? p.itl-op-pinned? p.t1-startup-ms p.t1-min-env-ms)
            (memory-order release))))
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
              (c-kont-engine-batch-exec s.engine s.bctx det-flag 0)
              (chunk-lp (fx+ pos cnt)))))

        (let ((n (vector-length *hw-b-anchors*)))
          (let blp ((idx 0 :- :fixnum))
            (when (fx< idx n)
              (let ((b-raw (:- (vector-ref *hw-b-anchors* idx) :fixnum)))
                (if (and (fx> idx 0) (fx> b-raw b-probe-cap))
                  ;; Stage XX (ADR-0072): On large-slab decoupled-SSM models (27B), probe
                  ;; B in (b-probe-cap .. pf-probe-cap] using ONE single-sequence causal fork
                  ;; (only 1 SSM slot!) so `T_wave(16)` & `T_wave(32)` measure real AMX cost
                  ;; instead of linearly extrapolating from `B=8`!
                  (if (and (fx<= b-raw pf-probe-cap)
                           (fx<= (fx+ ctx-len b-raw) (fx- s.max-seq-len 8)))
                    (let ((best-ms 999999.0))
                      (let rlp-c ((rep 0 :- :fixnum))
                        (when (fx< rep b-reps)
                          (let ((fk (emmu-seq-fork base-seq)))
                            (when fk
                              (c-kont-batch-reset s.bctx)
                              (let push-c ((j 0 :- :fixnum))
                                (when (fx< j b-raw)
                                  (c-kont-batch-push-unmasked s.bctx fk (fx+ ctx-len j) (fx+ 42 (fxmodulo j 32)))
                                  (push-c (fx+ j 1))))
                              (let* ((t0 (now-s))
                                     (ran (c-kont-engine-batch-exec s.engine s.bctx det-flag 0))
                                     (dt (* (- (now-s) t0) 1000.0)))
                                (when (and (fx= ran b-raw) (fx> rep 0) (fl< dt best-ms))
                                  (set! best-ms dt)))
                              (emmu-seq-release-all! fk)))
                          (rlp-c (fx+ rep 1))))
                      (if (fl< best-ms 99999.0)
                        (f64vector-set! loc-t-anchors idx best-ms)
                        (let* ((prev-b (:- (vector-ref *hw-b-anchors* (fx- idx 1)) :fixnum))
                               (prev-t (f64vector-ref loc-t-anchors (fx- idx 1)))
                               (ratio (fl/ (fixnum->flonum b-raw) (fixnum->flonum (fxmax 1 prev-b)))))
                          (f64vector-set! loc-t-anchors idx (fl* prev-t (flmax 1.0 (fl* 0.92 ratio)))))))
                    ;; Extrapolate anchors beyond `pf-probe-cap` linearly from measured anchors.
                    (let* ((prev-b (:- (vector-ref *hw-b-anchors* (fx- idx 1)) :fixnum))
                           (prev-t (f64vector-ref loc-t-anchors (fx- idx 1)))
                           (ratio (fl/ (fixnum->flonum b-raw) (fixnum->flonum (fxmax 1 prev-b)))))
                      (f64vector-set! loc-t-anchors idx (fl* prev-t (flmax 1.0 (fl* 0.92 ratio))))))
                  (let ((b (fxmin gpu-batch b-raw))
                        (best-ms 999999.0))
                    ;; 1 warmup + measured runs per anchor; take minimum to reject OS jitter.
                    (let rlp ((rep 0 :- :fixnum))
                      (when (fx< rep b-reps)
                        (let ((forks (make-vector b #f)))
                          (let flp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (vector-set! forks j (emmu-seq-fork base-seq))
                              (flp (fx+ j 1))))
                          (c-kont-batch-reset s.bctx)
                          (let push-lp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (let ((fk (vector-ref forks j)))
                                (when fk
                                  (c-kont-batch-push-unmasked s.bctx fk ctx-len (fx+ 42 (fxmodulo j 32)))))
                              (push-lp (fx+ j 1))))
                          (let* ((t0 (now-s))
                                 (_ran (c-kont-engine-batch-exec s.engine s.bctx det-flag 0))
                                 (dt (* (- (now-s) t0) 1000.0)))
                            (when (and (fx> rep 0) (< dt best-ms))
                              (set! best-ms dt)))
                          (let rel-lp ((j 0 :- :fixnum))
                            (when (fx< j b)
                              (let ((fk (vector-ref forks j)))
                                (when fk (emmu-seq-release-all! fk)))
                              (rel-lp (fx+ j 1)))))
                        (rlp (fx+ rep 1))))
                    (when (fl< best-ms 99999.0)
                      (f64vector-set! loc-t-anchors idx best-ms)))))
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
                (c-kont-engine-batch-exec s.engine s.bctx det-flag 0)
                (chunk2 (fx+ pos cnt)))))
          (let ((best-long 999999.0))
            (let rlp2 ((rep 0 :- :fixnum))
              (when (fx< rep 4)
                (let ((fk (emmu-seq-fork base-seq)))
                  (when fk
                    (c-kont-batch-reset s.bctx)
                    (c-kont-batch-push-unmasked s.bctx fk ctx-long 42)
                    (let* ((t0 (now-s))
                           (_ran (c-kont-engine-batch-exec s.engine s.bctx det-flag 0))
                           (dt (* (- (now-s) t0) 1000.0)))
                      (when (and (fx> rep 0) (< dt best-long))
                        (set! best-long dt)))
                    (emmu-seq-release-all! fk)))
                (rlp2 (fx+ rep 1))))
            (let* ((t1 (f64vector-ref loc-t-anchors 0))
                   (dk (fl/ (fixnum->flonum (fx- ctx-long ctx-len)) 1000.0)))
              (when (and (fl< best-long 99999.0) (fl> dk 0.1))
                (set! loc-kv-ms-per-k (flmax 0.5 (flmin 25.0 (fl/ (flmax 0.0 (fl- best-long t1)) dk))))))))

        (emmu-seq-release-all! base-seq)

        ;; Phase L1: probe real prefill chunk latencies across `C in {32, 64, 128, 256}`
        ;; (up to `pf-probe-cap`) on fresh temporary sequences (0 leaked slabs!).
        (let ((npf (vector-length *hw-pf-chunks*))
              (pf-cap-seq (fxmax 32 (fx- s.max-seq-len 8))))
          (let plp-c ((idx 0 :- :fixnum))
            (when (fx< idx npf)
              (let ((c (:- (vector-ref *hw-pf-chunks* idx) :fixnum)))
                (if (and (fx<= c pf-probe-cap) (fx<= c pf-cap-seq))
                  (let ((best-ms 999999.0))
                    (let rlp3 ((rep 0 :- :fixnum))
                      (when (fx< rep pf-reps)
                        (let ((pf-seq (emmu-seq-create s.arena 32)))
                          (when pf-seq
                            (c-kont-batch-reset s.bctx-pf)
                            (let fill ((j 0 :- :fixnum))
                              (when (fx< j c)
                                (c-kont-batch-push-unmasked s.bctx-pf pf-seq j (fx+ 20 (fxmodulo j 64)))
                                (fill (fx+ j 1))))
                            (let* ((t0 (now-s))
                                   (ran (c-kont-engine-batch-exec s.engine s.bctx-pf det-flag 0))
                                   (dt (* (- (now-s) t0) 1000.0)))
                              (when (and (fx= ran c) (fx> rep 0) (fl< dt best-ms))
                                (set! best-ms dt)))
                            (emmu-seq-release-all! pf-seq)))
                        (rlp3 (fx+ rep 1))))
                    (when (fl< best-ms 99999.0)
                      (f64vector-set! loc-pf-t-ms idx best-ms)))
                  ;; Extrapolate linearly from previous calibrated anchor when > gpu-batch.
                  (when (fx> idx 0)
                    (f64vector-set! loc-pf-t-ms idx (fl* 1.95 (f64vector-ref loc-pf-t-ms (fx- idx 1)))))))
              (plp-c (fx+ idx 1)))))

        (c-kont-engine-gpu-timeline-reset s.engine)
        (emmu-arena-reset-stats! s.arena)

        ;; Enforce monotonicity locally BEFORE atomic publication (reject isolated OS spikes).
        (let ((n (vector-length *hw-b-anchors*)))
          (let rpass ((i (fx- n 2) :- :fixnum))
            (when (fx>= i 0)
              (when (fl> (f64vector-ref loc-t-anchors i) (f64vector-ref loc-t-anchors (fx+ i 1)))
                (f64vector-set! loc-t-anchors i (f64vector-ref loc-t-anchors (fx+ i 1))))
              (rpass (fx- i 1))))
          (let fpass ((i 1 :- :fixnum))
            (when (fx< i n)
              (when (fl< (f64vector-ref loc-t-anchors i) (f64vector-ref loc-t-anchors (fx- i 1)))
                (f64vector-set! loc-t-anchors i (f64vector-ref loc-t-anchors (fx- i 1))))
              (fpass (fx+ i 1)))))

        ;; Derive hardware `B_ridge`, throughput-optimal prefill `C_max`, and ITL budget `B_itl`,
        ;; then publish the entire calibrated snapshot atomically in one release store.
        (let* ((t1 (flmax 0.1 (f64vector-ref loc-t-anchors 0)))
               (ridge 8))
          (let klp ((i 0 :- :fixnum))
            (when (fx< i (vector-length *hw-b-anchors*))
              (when (fl<= (f64vector-ref loc-t-anchors i) (fl* 1.55 t1))
                (set! ridge (:- (vector-ref *hw-b-anchors* i) :fixnum)))
              (klp (fx+ i 1))))
          (let* ((final-ridge (fxmax 8 (fxmin gpu-batch ridge)))
                 (best-c (fxmin gpu-batch (fxmax 32 (fxmin 64 pf-max-cfg))))
                 (best-mpt (fl/ (f64vector-ref loc-pf-t-ms 1) 64.0)))
            (let clp ((idx 2 :- :fixnum))
              (when (fx< idx (vector-length *hw-pf-chunks*))
                (let ((c (:- (vector-ref *hw-pf-chunks* idx) :fixnum)))
                  (when (and (fx<= c gpu-batch) (fx<= c pf-max-cfg))
                    (let ((mpt (fl/ (f64vector-ref loc-pf-t-ms idx) (fixnum->flonum c))))
                      (when (fl<= mpt (fl* 0.99 best-mpt))
                        (set! best-c c)
                        (set! best-mpt mpt)))))
                (clp (fx+ idx 1))))
            (let* ((final-pf-c-max (fxmax 32 (fxmin gpu-batch best-c)))
                   (itl-env (env-int "KONTINUUM_ITL_BUDGET_MS" 0))
                   (stress-num (*hw-itl-calib-stress-mult*))
                   (stress-mult (if (and (real? stress-num) (> stress-num 1.0))
                                  (flmin 8.0 (exact->inexact stress-num))
                                  1.0))
                   (eff-t1 (fl* t1 stress-mult))
                   (self-heal? (if (*hw-itl-self-heal-default*) #t #f))
                   (op-pinned? (fx> itl-env 0))
                   (itl-budget (if op-pinned?
                                 (fixnum->flonum itl-env)
                                 (flmax 55.0 (flmin 220.0 (fl* 6.5 eff-t1))))))
              (atomic-fxbox-set! *hw-itl-heal-events* 0 (memory-order release))
              (c-kont-engine-reclaim-idle-gpu-mem s.engine)
              (using (p prev-st :- hw-calib-state)
                (atomic-box-set!
                  %hw-calib-state-ab
                  (hw-calib-state
                    loc-t-anchors loc-kv-ms-per-k p.kv-res-ms p.kv-res-r
                    final-ridge #t loc-pf-t-ms final-pf-c-max gpu-batch
                    itl-budget pf-mode closed-loop? 1.0 0.0
                    p.pf-last-obs-ms p.pf-last-pred-ms
                    self-heal? op-pinned? eff-t1 eff-t1)
                  (memory-order release))))))))))

(def (%estimate-prefill-chunk-ms-raw-from (st : hw-calib-state) (chunk : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (using (c st :- hw-calib-state)
    (let* ((t1 (flmax 0.5 (f64vector-ref c.t-anchors 0)))
           (t32 (f64vector-ref c.pf-t-ms 0))
           (base-ms
            (cond
             ((fx< chunk 32)
              (let ((frac (fl/ (fixnum->flonum (fxmax 1 chunk)) 32.0)))
                (fl+ t1 (fl* frac (flmax 0.0 (fl- t32 t1))))))
             ((fx<= chunk 32)  t32)
             ((fx<= chunk 64)  (f64vector-ref c.pf-t-ms 1))
             ((fx<= chunk 128) (f64vector-ref c.pf-t-ms 2))
             (else             (f64vector-ref c.pf-t-ms 3))))
           (extra-k (fl/ (fixnum->flonum (fxmax 0 (fx- mean-ctx 128))) 1000.0))
           (kv-tiles (fixnum->flonum (fxmax 1 (fxquotient (fx+ chunk 7) 8))))
           (kv-scale (if (fx>= mean-ctx 4096)
                       (fl* 0.85 kv-tiles)
                       (fl* (fl/ (fixnum->flonum chunk) 64.0) 0.55))))
      (fl+ base-ms (fl* kv-scale (fl* c.kv-ms-per-k extra-k))))))

;; Unscaled startup-calibrated prefill chunk duration `T_pf,raw(chunk, mean_ctx)` (ms).
;; ADR-0013 Stage 3A: supports sub-32 long-context slices (`4, 8, 16`) and exact
;; 8-row `lineage_cow8` KV-tile scaling (`ceil(chunk / 8)` KV scans per wave).
(def (estimate-prefill-chunk-ms-raw (chunk : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (%estimate-prefill-chunk-ms-raw-from (%hw-calib-ref) chunk mean-ctx))

;; Phase M2 (Lean Thm 59 & Quint #17): closed-loop EWMA-calibrated prefill chunk duration.
(def (estimate-prefill-chunk-ms (chunk : :fixnum) (mean-ctx : :fixnum))
  => :flonum
  (let* ((st (%hw-calib-ref))
         (raw (%estimate-prefill-chunk-ms-raw-from st chunk mean-ctx)))
    (if (hw-calib-state-pf-closed-loop? st)
      (fl* (hw-calib-state-pf-scale-ewma st) raw)
      raw)))

;; Feed live post-wave observed prefill latency back into bounded EWMA scale in `[0.65, 2.50]`.
(def (record-prefill-wave-feedback! (chunk-rows : :fixnum) (mean-ctx : :fixnum) (obs-pf-ms : :flonum))
  => :void
  (when (and (fx>= chunk-rows 4) (fl> obs-pf-ms 0.5) (fl< obs-pf-ms 5000.0))
    (let ((updated? #f))
      (%hw-calib-cas!
        (lambda ((cur :- hw-calib-state))
          (using (c cur :- hw-calib-state)
            (if (not c.pf-closed-loop?)
              (begin (set! updated? #f) cur)
              (let* ((raw-pred (flmax 0.5 (%estimate-prefill-chunk-ms-raw-from cur chunk-rows mean-ctx)))
                     (ratio (flmax 0.50 (flmin 3.00 (fl/ obs-pf-ms raw-pred))))
                     (next-scale (flmax 0.65 (flmin 2.50 (fl+ (fl* 0.70 c.pf-scale-ewma) (fl* 0.30 ratio))))))
                (set! updated? #t)
                (hw-calib-state
                  c.t-anchors c.kv-ms-per-k c.kv-res-ms c.kv-res-r c.b-ridge c.calibrated?
                  c.pf-t-ms c.pf-c-max c.pf-gpu-batch c.itl-budget-ms
                  c.pf-chunk-mode c.pf-closed-loop? next-scale c.dec-obs-ms
                  obs-pf-ms (fl* next-scale raw-pred)
                  c.itl-self-heal? c.itl-op-pinned? c.t1-startup-ms c.t1-min-env-ms))))))
      (when updated?
        (atomic-fxbox-fetch-add! *pf-fb-updates* 1 (memory-order relaxed)))))
  (void))

;; Phase L1 + M2 + ADR-0013 Stage 3A (Quint Specs #16--#17, #23 & Lean Thms 54--55, 59, 77):
;; Wait-free dynamic AMX prefill chunk ceiling driven by `'amx-pretrans` lane actuator (`0` = unset).
(def *hw-pf-c-max-override* (make-atomic-fxbox 0))

(def (set-adaptive-prefill-chunk-cap! (cap : :fixnum)) => :void
  (atomic-fxbox-set! *hw-pf-c-max-override*
                     (if (fx> cap 0) cap 0)
                     (memory-order release))
  (void))

(def (adaptive-prefill-chunk-cap) => :fixnum
  (let ((ov (atomic-fxbox-ref *hw-pf-c-max-override* (memory-order acquire)))
        (cmax (:- (hw-calib-state-pf-c-max (%hw-calib-ref)) :fixnum)))
    (if (fx> ov 0)
      (fxmin cmax ov)
      cmax)))

;; ITL-Bounded Adaptive Prefill Chunk Selector with Sub-32 Long-Context Streaming Protection.
;; Returns `(values chosen-chunk clamped-by-itl? wide?)`.
(def (select-adaptive-prefill-chunk (st : server-state) (r-dec : :fixnum)
                                    (urgent-dec? : :boolean) (mean-ctx : :fixnum)
                                    (free-slabs : :fixnum)
                                    (stream-dec? : :boolean := #f))
  (using ((s st :- server-state)
          (hc (%hw-calib-ref) :- hw-calib-state))
    (if (string=? hc.pf-chunk-mode "fixed")
      (let ((c (fxmax 1 (fxmin hc.pf-gpu-batch s.prefill-chunk))))
        (values c #f (fx>= c 128)))
      (let*-values (((_rwg-admit? rwg-lvl rwg-vcap) (residency-wave-guard-horizon-state)))
        (let* ((reserve (if (fx> r-dec 0) (fxmax 1 r-dec) 0))
               (usable-slabs (fxmax 2 (fx- free-slabs reserve)))
               (arena-cap (fx* usable-slabs (fxmax 1 s.tokens-per-block)))
               (long-victim? (and (fx> r-dec 0) (or urgent-dec? stream-dec?) (fx>= mean-ctx 4096)))
               (min-chunk (if long-victim? 4 32))
               (ov (atomic-fxbox-ref *hw-pf-c-max-override* (memory-order acquire)))
               (eff-c-max (if (fx> ov 0) (fxmin hc.pf-c-max ov) hc.pf-c-max))
               (raw-hard-cap (fxmax min-chunk (fxmin eff-c-max (fxmin hc.pf-gpu-batch arena-cap))))
               ;; Contract prefill chunk horizon smoothly under pressure or tight VSync!
               (hard-cap (wave-horizon-prefill-chunk-cap raw-hard-cap min-chunk rwg-lvl rwg-vcap))
               (_ (when (fx< hard-cap raw-hard-cap)
                    (.call (default-wave-horizon-governor) record-prefill-pressure-clamp!)))
               (itl-lim (cond
                         (urgent-dec? (fl* 0.60 hc.itl-budget-ms))
                         (long-victim? (fl* 0.62 hc.itl-budget-ms))
                         (else hc.itl-budget-ms)))
               (dec-overhead (if (and hc.pf-closed-loop? (fx> r-dec 0))
                               (flmax (%estimate-wave-ms-from hc.t-anchors r-dec) hc.dec-obs-ms)
                               0.0)))
          (if (or (fx= r-dec 0) (and (not stream-dec?) (not urgent-dec?)))
            ;; Pure-prefill / cold-burst / non-streaming batch throughput: widen up to
            ;; pressure-contracted `hard-cap` (never exploding to 256 under breaker/pressure!).
            (let ((c (cond
                      ((fx>= hard-cap 256) 256)
                      ((fx>= hard-cap 128) 128)
                      ((fx>= hard-cap 64) 64)
                      ((fx>= hard-cap 32) 32)
                      (else hard-cap))))
              (values c (fx< hard-cap raw-hard-cap) (fx>= c 128)))
            ;; Mixed wave (`R_dec > 0`): pick largest feasible chunk with
            ;; `scale * T_pf(c, ctx) + T_dec(R_dec) <= itl-lim` (Lean Thms 59 & 77).
            (let* ((ladder (if long-victim? '(256 128 64 32 16 8 4) '(256 128 64 32)))
                   (chosen
                    (let lp ((cs ladder :- :list))
                      => :fixnum
                      (cond
                       ((null? cs) min-chunk)
                       ((let* ((c (:- (car cs) :fixnum))
                               (raw (%estimate-prefill-chunk-ms-raw-from hc c mean-ctx))
                               (pf-ms (if hc.pf-closed-loop? (fl* hc.pf-scale-ewma raw) raw)))
                          (and (fx<= c hard-cap)
                               (fl<= (fl+ pf-ms dec-overhead) itl-lim)))
                        (:- (car cs) :fixnum))
                       (else (lp (cdr cs)))))))
              (values chosen (fx< chosen hc.pf-c-max) (fx>= chosen 128)))))))))

(def (current-active-wave-ms (r-cnt : :fixnum))
  => :flonum
  (using (hc (%hw-calib-ref) :- hw-calib-state)
    (let ((est (%estimate-wave-ms-from hc.t-anchors (fxmax 1 r-cnt))))
      (flmax est hc.dec-obs-ms))))

(def (current-itl-budget-ms)
  => :flonum
  (:- (hw-calib-state-itl-budget-ms (%hw-calib-ref)) :flonum))

(def (record-plain-wave-feedback! (wave-rows : :fixnum) (wave-ms : :flonum) (pure-decode? #t))
  => :void
  (when pure-decode?
    (update-hw-curve-ewma! wave-rows wave-ms wave-rows))
  (when (and pure-decode? (fx> wave-rows 0) (fl> wave-ms 0.5) (fl< wave-ms 2000.0))
    (let ((healed? #f))
      (%hw-calib-cas!
        (lambda ((cur :- hw-calib-state))
          (using (c cur :- hw-calib-state)
            (let* ((next-dec (if (fl<= c.dec-obs-ms 0.1)
                               wave-ms
                               (fl+ (fl* 0.70 c.dec-obs-ms) (fl* 0.30 wave-ms))))
                   ;; Phase N1 (Quint Spec #18 & Lean Thm 60): Online minimum-envelope T_1
                   ;; floor self-healing! Monotonically contract `t1-min-env-ms` downward and
                   ;; heal `itl-budget-ms` atomically without overriding an operator-pinned SLA.
                   (do-heal? (and c.itl-self-heal?
                                  (not c.itl-op-pinned?)
                                  (fx<= wave-rows 4)
                                  (fl< wave-ms (fl* 0.97 c.t1-min-env-ms))))
                   (next-env (if do-heal?
                               (flmax 0.5 (fl* 0.50 (fl+ c.t1-min-env-ms wave-ms)))
                               c.t1-min-env-ms))
                   (next-b   (if do-heal?
                               (flmax 55.0 (flmin 220.0 (fl* 6.5 next-env)))
                               c.itl-budget-ms)))
              (set! healed? do-heal?)
              (hw-calib-state
                c.t-anchors c.kv-ms-per-k c.kv-res-ms c.kv-res-r c.b-ridge c.calibrated?
                c.pf-t-ms c.pf-c-max c.pf-gpu-batch next-b
                c.pf-chunk-mode c.pf-closed-loop? c.pf-scale-ewma next-dec
                c.pf-last-obs-ms c.pf-last-pred-ms
                c.itl-self-heal? c.itl-op-pinned? c.t1-startup-ms next-env)))))
      (when healed?
        (atomic-fxbox-fetch-add! *hw-itl-heal-events* 1 (memory-order relaxed)))))
  (void))

(def (adaptive-prefill-config-metrics)
  (using (c (%hw-calib-ref) :- hw-calib-state)
    (hash ("chunk_mode" c.pf-chunk-mode)
          ("closed_loop_ewma" c.pf-closed-loop?)
          ("pf_scale_ewma" c.pf-scale-ewma)
          ("pf_feedback_updates" (atomic-fxbox-ref *pf-fb-updates* (memory-order acquire)))
          ("pf_last_obs_ms" c.pf-last-obs-ms)
          ("pf_last_pred_ms" c.pf-last-pred-ms)
          ("calibrated_pf_chunk_max" c.pf-c-max)
          ("itl_budget_ms" c.itl-budget-ms)
          ("itl_self_heal_enabled" c.itl-self-heal?)
          ("itl_operator_pinned" c.itl-op-pinned?)
          ("t1_startup_ms" c.t1-startup-ms)
          ("t1_min_env_ms" c.t1-min-env-ms)
          ("itl_heal_events" (atomic-fxbox-ref *hw-itl-heal-events* (memory-order acquire)))
          ("calibrated_t_pf_ms"
           (hash ("C32"  (f64vector-ref c.pf-t-ms 0))
                 ("C64"  (f64vector-ref c.pf-t-ms 1))
                 ("C128" (f64vector-ref c.pf-t-ms 2))
                 ("C256" (f64vector-ref c.pf-t-ms 3)))))))
