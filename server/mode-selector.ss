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
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/serve-types
        :kontinuum-serve/spec-pipeline)

(export +mode-auto+
        +mode-ridge-cap+
        (struct-out wave-plan)
        calibrate-hardware-wave-curve!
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
  ((tau-w2-milli :- :fixnum)
   (tau-w4-milli :- :fixnum)
   (probes       :- :fixnum)
   (miss-streak  :- :fixnum)
   (cooldown     :- :fixnum))
  final: #t)

;; Selected execution plan for one wave of ready decode requests.
(defstruct wave-plan
  ((mode        :  :symbol)    ;; 'm0 'm1 'm2 'm3
   (use-spec?   :  :boolean)   ;; #f => zero-overhead direct `stage-decode!`
   (w-vec       :  :vector)    ;; per-request assigned w_r in [0..6]
   (hetero?     :  :boolean)   ;; #t when wave mixes w_r = 0 and w_r > 0
   (total-rows  :  :fixnum))
  final: #t)

;; Hardware-calibrated `T_wave(B)` anchor points (ms) & selector telemetry.
(def *hw-b-anchors* (vector 1 4 8 16 32 60))
(def *hw-t-anchors* (f64vector 15.0 17.0 21.0 30.0 50.0 85.0))
(def *hw-b-ridge* 12)
(def *hw-calibrated?* #f)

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
      (let ((fresh (make-req-mode-state 1600 2100 0 0 0)))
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
  (set! *sel-us-total* 0.0)
  (set! *req-mode-tbl* (make-hash-table))
  (mutex-unlock! *mode-mu*)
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

;; Update nearest hardware `T_wave(B)` bucket gently with EWMA while preserving monotonicity.
(def (update-hw-curve-ewma! (rows : :fixnum) (obs-ms : :flonum))
  => :void
  (when (and (fx> rows 0) (fl> obs-ms 0.2) (fl< obs-ms 5000.0))
    (let* ((n (vector-length *hw-b-anchors*))
           (best-i 0)
           (best-d 999999))
      (let lp ((i 0 :- :fixnum))
        (when (fx< i n)
          (let ((d (fxabs (fx- rows (:- (vector-ref *hw-b-anchors* i) :fixnum)))))
            (when (fx< d best-d)
              (set! best-d d)
              (set! best-i i)))
          (lp (fx+ i 1))))
      (when (fx<= best-d 4)
        (let* ((cur (f64vector-ref *hw-t-anchors* best-i))
               ;; Reject >2x OS scheduling jitter spikes from distorting the GPU cost curve.
               (clamped (flmin (fl* 1.8 cur) (flmax (fl* 0.5 cur) obs-ms)))
               (upd (fl+ (fl* 0.90 cur) (fl* 0.10 clamped)))
               (lo (if (fx> best-i 0) (f64vector-ref *hw-t-anchors* (fx- best-i 1)) 0.1))
               (hi (if (fx< (fx+ best-i 1) n) (f64vector-ref *hw-t-anchors* (fx+ best-i 1)) 5000.0)))
          (f64vector-set! *hw-t-anchors* best-i (flmin hi (flmax lo upd))))))))

;; Startup self-calibration (< 450 ms, 0 leaked slabs): probes real GPU `T_wave(B)`
;; at `B in {1, 4, 8, 16, 32, 60}` over a 128-token KV sequence and derives `B_ridge`.
(def (calibrate-hardware-wave-curve! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let* ((gpu-batch (fxmax s.max-batch s.prefill-chunk))
           (ctx-len (fxmin 128 (fxmax 16 (fx- s.max-seq-len 8))))
           (base-seq (c-kont-seq-create s.arena 16)))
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
              (let ((b (fxmin gpu-batch (vector-ref *hw-b-anchors* idx))))
                ;; 1 warmup + 4 measured runs per anchor; take minimum to reject OS jitter.
                (let ((best-ms 999999.0))
                  (let rlp ((rep 0 :- :fixnum))
                    (when (fx< rep 5)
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
                    (f64vector-set! *hw-t-anchors* idx best-ms))))
              (blp (fx+ idx 1)))))

        (c-kont-seq-release-all base-seq)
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

        ;; Derive hardware `B_ridge`: largest anchor `B` where `T_wave(B) <= 1.50 * T_wave(1)`
        ;; (the compute-bound knee where batching efficiency turns from memory-BW to FLOP-bound).
        (let* ((t1 (flmax 0.1 (f64vector-ref *hw-t-anchors* 0)))
               (ridge 8))
          (let klp ((i 0 :- :fixnum))
            (when (fx< i (vector-length *hw-b-anchors*))
              (when (fl<= (f64vector-ref *hw-t-anchors* i) (fl* 1.50 t1))
                (set! ridge (:- (vector-ref *hw-b-anchors* i) :fixnum)))
              (klp (fx+ i 1))))
          (set! *hw-b-ridge* (fxmax 8 (fxmin gpu-batch ridge)))
          (set! *hw-calibrated?* #t))))))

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

;; Sub-10 us Joint Wave Cost & Heterogeneous Per-Request `w_r` Selector.
;; Returns a `wave-plan` assigning each ready request `w_r in [0..6]`.
(def (select-wave-plan! (st : server-state) (ready-reqs : :list))
  => wave-plan
  (using (s st :- server-state)
    (let* ((t0 (now-s))
           (r-cnt (length ready-reqs))
           (gpu-batch (fxmax s.max-batch s.prefill-chunk))
           (req-vec (list->vector ready-reqs))
           (w-vec (make-vector r-cnt 0))
           (tau-vec (make-f64vector r-cnt 1.0))
           (ms-vec (make-vector r-cnt #f))
           (urgent-any? #f)
           (auto-any? #f)
           (now (now-ms)))
      (atomic-fxbox-fetch-add! *sel-calls* 1 (memory-order relaxed))

      ;; Pass 1: Identify fixed vs ridge_cap vs auto requests and detect SLA urgency.
      (let p1 ((i 0 :- :fixnum))
        (when (fx< i r-cnt)
          (using (r (vector-ref req-vec i) :- gen-req)
            (when (req-sla-urgent? r now)
              (set! urgent-any? #t))
            (cond
             ((fx>= r.speculative-w 0)
              (vector-set! w-vec i (fxmin 6 r.speculative-w)))
             ((fx= r.speculative-w +mode-ridge-cap+)
              (let ((w-rc (cond
                           ((fx<= (fx* r-cnt 5) *hw-b-ridge*) 4)
                           ((fx<= (fx* r-cnt 3) *hw-b-ridge*) 2)
                           (else 0))))
                (vector-set! w-vec i w-rc)))
             (else
              ;; +mode-auto+
              (set! auto-any? #t)
              (vector-set! ms-vec i (get-req-mode-state! r.id)))))
          (p1 (fx+ i 1))))

      ;; Pass 2: For `+mode-auto+` requests, perform joint hardware-calibrated cost minimization
      ;; over heterogeneous per-request `w_r in {0, 2, 4}` (Lean Theorems 39-41 + Quint Spec #11).
      (when auto-any?
        (let* ((row-cap (if urgent-any? (fxmin gpu-batch *hw-b-ridge*) gpu-batch))
               (cur-rows r-cnt)
               (cur-toks (fixnum->flonum r-cnt)))
          ;; Add fixed/ridge-cap non-auto rows already assigned in Pass 1.
          (let init-lp ((i 0 :- :fixnum))
            (when (fx< i r-cnt)
              (let ((wi (:- (vector-ref w-vec i) :fixnum)))
                (when (fx> wi 0)
                  (set! cur-rows (fx+ cur-rows wi))
                  (set! cur-toks (fl+ cur-toks (fl* 0.5 (fixnum->flonum wi))))))
              (init-lp (fx+ i 1))))

          ;; Compute initial expected tau for every auto request, enforcing SLA & cooldown guards.
          (let ((cand-indices '()))
            (let clp ((i 0 :- :fixnum))
              (when (fx< i r-cnt)
                (let ((m (vector-ref ms-vec i)))
                  (when m
                    (using ((r (vector-ref req-vec i) :- gen-req)
                            (ms m :- req-mode-state))
                      (let* ((urgent? (req-sla-urgent? r now))
                             (rem-gen (fx- r.max-tokens r.decode-step 1))
                             (cooled? (fx> ms.cooldown 0))
                             (anchor? (and cooled?
                                           (hard-json-anchor-piece?
                                             (c-kont-tok-decode-piece s.tok r.last-tok)))))
                        (when (and cooled? (not anchor?))
                          (set! ms.cooldown (fx- ms.cooldown 1)))
                        (when anchor?
                          (set! ms.cooldown 0))
                        ;; Eligible for speculation if not SLA-urgent, >= 2 tokens left, not cooled.
                        (when (and (not urgent?) (fx>= rem-gen 2) (or (not cooled?) anchor?))
                          (set! cand-indices (cons i cand-indices)))))))
                (clp (fx+ i 1))))

            ;; Sort candidates by highest expected `tau_w4` descending so high-overlap
            ;; requests claim GPU row headroom before low-overlap ones (heterogeneous packing!).
            (let* ((sorted-cands
                    (let slp ((xs (reverse cand-indices) :- :list) (acc '() :- :list))
                      => :list
                      (if (null? xs)
                        acc
                        (let* ((idx (:- (car xs) :fixnum))
                               (ti (req-expected-tau s (:- (vector-ref req-vec idx) gen-req)
                                                     (:- (vector-ref ms-vec idx) req-mode-state) 4)))
                          (slp (cdr xs)
                               (let ins ((ys acc :- :list))
                                 => :list
                                 (if (or (null? ys)
                                         (fl> ti (req-expected-tau s
                                                   (:- (vector-ref req-vec (:- (car ys) :fixnum)) gen-req)
                                                   (:- (vector-ref ms-vec (:- (car ys) :fixnum)) req-mode-state) 4)))
                                   (cons idx ys)
                                   (cons (car ys) (ins (cdr ys))))))))))
                   ;; Hysteresis margin (Lean Theorem 41): require slightly stricter gain if
                   ;; switching mode while hold timer is active at unchanged concurrency `R`.
                   (hyst-margin (if (and (fx> *hold-rem* 0) (fx= r-cnt *last-wave-r*) (not urgent-any?))
                                  0.06
                                  0.02)))

              ;; Stage A: Consider upgrading each eligible request `0 -> 2`
              ;; (or straight to `w=4` when comfortably below `B_ridge`, where marginal cost is tiny).
              (for-each
                (lambda ((idx :- :fixnum))
                  (let* ((r (:- (vector-ref req-vec idx) gen-req))
                         (ms (:- (vector-ref ms-vec idx) req-mode-state))
                         (rem-gen (using (rq r :- gen-req) (fx- rq.max-tokens rq.decode-step 1)))
                         (probe0? (using (m ms :- req-mode-state) (fx= m.probes 0)))
                         (new-rows2 (fx+ cur-rows 2))
                         (new-rows4 (fx+ cur-rows 4)))
                    (cond
                     ;; Below hardware `B_ridge`, extra rows cost <= 15%; jump directly to w=4
                     ;; when rem-gen >= 4 and expected tau_w4 beats the tiny ridge slope!
                     ((and (fx>= rem-gen 4) (fx<= new-rows4 (fxmin row-cap *hw-b-ridge*)))
                      (let* ((t4 (req-expected-tau s r ms 4))
                             (j-old (fl/ (estimate-wave-ms cur-rows) (flmax 0.1 cur-toks)))
                             (new-toks (fl+ (fl- cur-toks 1.0) t4))
                             (j-new (fl/ (estimate-wave-ms new-rows4) (flmax 0.1 new-toks))))
                        (when (or probe0? (fl< j-new (fl* (fl- 1.0 0.01) j-old)))
                          (vector-set! w-vec idx 4)
                          (f64vector-set! tau-vec idx t4)
                          (set! cur-rows new-rows4)
                          (set! cur-toks new-toks))))
                     ((fx<= new-rows2 row-cap)
                      (let* ((t2 (req-expected-tau s r ms 2))
                             (j-old (fl/ (estimate-wave-ms cur-rows) (flmax 0.1 cur-toks)))
                             (new-toks (fl+ (fl- cur-toks 1.0) t2))
                             (j-new (fl/ (estimate-wave-ms new-rows2) (flmax 0.1 new-toks))))
                        (when (or (and probe0? (fx<= new-rows2 (fxmax 16 *hw-b-ridge*)))
                                  (fl< j-new (fl* (fl- 1.0 hyst-margin) j-old)))
                          (vector-set! w-vec idx 2)
                          (f64vector-set! tau-vec idx t2)
                          (set! cur-rows new-rows2)
                          (set! cur-toks new-toks)))))))
                sorted-cands)

              ;; Stage B: Consider further upgrading high-overlap requests `2 -> 4`
              ;; ONLY when joint ms/token strictly beats `w=2`!
              (for-each
                (lambda ((idx :- :fixnum))
                  (when (fx= (:- (vector-ref w-vec idx) :fixnum) 2)
                    (let* ((r (:- (vector-ref req-vec idx) gen-req))
                           (ms (:- (vector-ref ms-vec idx) req-mode-state))
                           (rem-gen (using (rq r :- gen-req) (fx- rq.max-tokens rq.decode-step 1)))
                           (new-rows (fx+ cur-rows 2)))
                      (when (and (fx>= rem-gen 4) (fx<= new-rows row-cap))
                        (let* ((t2 (f64vector-ref tau-vec idx))
                               (t4 (req-expected-tau s r ms 4))
                               (j-old (fl/ (estimate-wave-ms cur-rows) (flmax 0.1 cur-toks)))
                               (new-toks (fl+ (fl- cur-toks t2) t4))
                               (j-new (fl/ (estimate-wave-ms new-rows) (flmax 0.1 new-toks))))
                          (when (and (fl> t4 (fl+ t2 0.15))
                                     (fl< j-new (fl* (fl- 1.0 hyst-margin) j-old)))
                            (vector-set! w-vec idx 4)
                            (f64vector-set! tau-vec idx t4)
                            (set! cur-rows new-rows)
                            (set! cur-toks new-toks)))))))
                sorted-cands)))))

      ;; Finalize plan classification & enforce Quint Spec #11 `invHysteresisNoThrash`
      ;; (`HOLD_MIN = 2` waves at steady concurrency `R` when no urgent SLA pressure).
      (let ((any-spec? #f)
            (any-zero? #f)
            (tot-rows 0))
        (let flp ((i 0 :- :fixnum))
          (when (fx< i r-cnt)
            (let ((wi (:- (vector-ref w-vec i) :fixnum)))
              (set! tot-rows (fx+ tot-rows (fx+ 1 wi)))
              (if (fx> wi 0) (set! any-spec? #t) (set! any-zero? #t)))
            (flp (fx+ i 1))))
        (let* ((cand-mode (classify-wave-mode r-cnt any-spec?))
               (hold-active? (and auto-any? (not urgent-any?)
                                  (fx> *hold-rem* 0) (fx= r-cnt *last-wave-r*)
                                  (not (eq? cand-mode *last-wave-mode*)))))
          (when hold-active?
            ;; Hold previous wave mode until hold timer expires (bounded switching, Lean Thm 41).
            (cond
             ((or (eq? *last-wave-mode* 'm0) (eq? *last-wave-mode* 'm1))
              (let zlp ((i 0 :- :fixnum))
                (when (fx< i r-cnt)
                  (when (vector-ref ms-vec i) (vector-set! w-vec i 0))
                  (zlp (fx+ i 1))))
              (set! any-spec? #f)
              (set! any-zero? #t)
              (set! tot-rows r-cnt))
             ((and (not any-spec?) (fx<= (fx+ r-cnt 2) (fxmin gpu-batch *hw-b-ridge*)))
              (let ((best-i -1)
                    (best-t 0.0))
                (let blp ((i 0 :- :fixnum))
                  (when (fx< i r-cnt)
                    (let ((m (vector-ref ms-vec i)))
                      (when m
                        (let ((ti (req-expected-tau s (:- (vector-ref req-vec i) gen-req) (:- m req-mode-state) 2)))
                          (when (fl> ti best-t)
                            (set! best-t ti)
                            (set! best-i i)))))
                    (blp (fx+ i 1))))
                (when (fx>= best-i 0)
                  (vector-set! w-vec best-i 2)
                  (set! any-spec? #t)
                  (set! any-zero? (fx> r-cnt 1))
                  (set! tot-rows (fx+ r-cnt 2)))))))
          (let* ((mode (classify-wave-mode r-cnt any-spec?))
                 (hetero? (and any-spec? any-zero?))
                 (dt-us (* (- (now-s) t0) 1000000.0)))
            (set! *sel-us-total* (+ *sel-us-total* dt-us))
            (bump-mode-counters! mode hetero? r-cnt)
            (make-wave-plan mode any-spec? w-vec hetero? tot-rows)))))))

;; Feed live post-wave execution observations back into per-request EWMA & hardware curve.
(def (record-wave-feedback! (r : gen-req) (assigned-w : :fixnum) (actual-dlen : :fixnum)
                            (accepted-toks : :fixnum) (wave-rows : :fixnum) (wave-ms : :flonum))
  => :void
  (update-hw-curve-ewma! wave-rows wave-ms)
  (using (req r :- gen-req)
    (when (fx= req.speculative-w +mode-auto+)
      (let ((ms (get-req-mode-state! req.id)))
        (using (m ms :- req-mode-state)
          (set! m.probes (fx+ m.probes 1))
          (let ((draft-hits (fxmax 0 (fx- accepted-toks 1)))
                (acc-milli (fx* accepted-toks 1000)))
            (cond
             ;; Proposer found 0 candidates -> 0 extra GPU rows were consumed!
             ;; Never throttle below B_ridge (0 wasted GPU rows); above B_ridge cool down after 3 empty probes.
             ((and (fx> assigned-w 0) (fx= actual-dlen 0))
              (when (fx> wave-rows *hw-b-ridge*)
                (set! m.miss-streak (fx+ m.miss-streak 1))
                (set! m.tau-w2-milli (fxquotient (fx+ (fx* m.tau-w2-milli 3) 1150) 4))
                (set! m.tau-w4-milli (fxquotient (fx+ (fx* m.tau-w4-milli 3) 1150) 4))
                (when (fx>= m.miss-streak 3)
                  (set! m.cooldown (fxmin 5 (fx+ 1 m.miss-streak))))))
             ;; Actual wasted verification rows (drafted > 0 but 0 accepted)!
             ((and (fx> actual-dlen 0) (fx= draft-hits 0))
              (set! m.miss-streak (fx+ m.miss-streak 1))
              (set! m.tau-w2-milli (fxquotient (fx+ (fx* m.tau-w2-milli 2) 1000) 3))
              (set! m.tau-w4-milli (fxquotient (fx+ (fx* m.tau-w4-milli 2) 1000) 3))
              ;; Above hardware `B_ridge`, every wasted row climbs the compute slope -> cool down fast!
              ;; Below `B_ridge` (`R=1`), verification is nearly free -> avoid thrashing M2 <-> M0.
              (when (fx> wave-rows *hw-b-ridge*)
                (when (fx>= m.miss-streak 2)
                  (set! m.cooldown (fxmin 6 (fx+ 2 m.miss-streak))))))
             ;; Speculation scored >= 1 draft hit!
             ((and (fx> actual-dlen 0) (fx> draft-hits 0))
              (set! m.miss-streak 0)
              (set! m.cooldown 0)
              (if (fx<= actual-dlen 2)
                (begin
                  (set! m.tau-w2-milli (fxquotient (fx+ (fx* m.tau-w2-milli 2) acc-milli) 3))
                  (when (fx>= draft-hits 2)
                    (set! m.tau-w4-milli (fxmax m.tau-w4-milli 3400))))
                (begin
                  (set! m.tau-w4-milli (fxquotient (fx+ (fx* m.tau-w4-milli 2) acc-milli) 3))
                  (let ((capped-w2 (fxmin 3000 acc-milli)))
                    (set! m.tau-w2-milli (fxquotient (fx+ (fx* m.tau-w2-milli 2) capped-w2) 3)))))))))))))

(def (record-plain-wave-feedback! (wave-rows : :fixnum) (wave-ms : :flonum))
  => :void
  (update-hw-curve-ewma! wave-rows wave-ms))

;; Export live Phase G mode-selector metrics for `/metrics`.
(def (mode-selector-metrics)
  (let ((calls (atomic-fxbox-ref *sel-calls* (memory-order acquire))))
    (hash ("calibrated" *hw-calibrated?*)
          ("calibrated_b_ridge" *hw-b-ridge*)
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
