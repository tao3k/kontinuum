;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase G/I Hardware-Calibrated Cost-Driven Execution-Mode Selector &
;;; Heterogeneous Per-Request Speculative Window Allocator (`M0..M3`).
;;;
;;; Hardware wave-curve calibration, adaptive prefill chunking, and Phase N1
;;; ITL self-healing live in `:tao3k/kontinuum/server/wire/hw-calibration` and are
;;; transparently re-exported here for zero caller churn.
;;;
;;; Formal grounding:
;;;   - Quint Spec #11 (`execution_mode_selector.qnt`, 7 adversarial mutants)
;;;   - Quint Spec #13 (`match_guided_spec_scheduler.qnt`, 7 adversarial mutants)
;;;   - Lean 4 Theorems 39--41 & 45--47.
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-dispatch-default-governor
                 substrate-dispatch-adaptive-spec-cap)
        (only-in :clan/poo/object .call)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/algorithms/lineage-pool
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-observer-admissible?)
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile)

(export +mode-auto+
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

;; Shared reusable pre-staging buffers sized strictly from single-source ABI table (`spec-tables.ss`).
(def *stage-stride* +spec-alloc-stride+)
(def *staged-drafts-buf* (make-s32vector (* +spec-alloc-max-reqs+ +spec-alloc-stride+) 0))
(def *dfa-stage-tmp* (make-s32vector 64 0))
(def *stage-meta-buf* (make-s32vector 2 0))

(defstruct mode-wave-state
  ((last-mode : :symbol)
   (last-r    : :fixnum)
   (hold-rem  : :fixnum))
  final: #t)

(def *mode-mu*           (make-completion-fifo-gate 'mode-selector))
(def %req-mode-tbl-box   (make-atomic-box (make-hash-table)))
(def %mode-wave-state-box (make-atomic-box (make-mode-wave-state 'm0 0 0)))

(def *sel-calls* (make-atomic-fxbox 0))
(def *sel-switches* (make-atomic-fxbox 0))
(def *sel-waves-m0* (make-atomic-fxbox 0))
(def *sel-waves-m1* (make-atomic-fxbox 0))
(def *sel-waves-m2* (make-atomic-fxbox 0))
(def *sel-waves-m3* (make-atomic-fxbox 0))
(def *sel-hetero-waves* (make-atomic-fxbox 0))
(def *sel-dfa-auto-staged* (make-atomic-fxbox 0))
(def *sel-pressure-collapses* (make-atomic-fxbox 0))
(def *sel-maxwell-throttles* (make-atomic-fxbox 0))
(def *sel-us-total-fx* (make-atomic-fxbox 0))

(def (get-req-mode-state! (rid : :string))
  => req-mode-state
  (with-completion-fifo-gate *mode-mu*
    (let* ((tbl (atomic-box-ref %req-mode-tbl-box (memory-order acquire)))
           (st (hash-get tbl rid)))
      (if st
        st
        (let ((fresh (make-req-mode-state 1600 2100 720 0 0 0)))
          (hash-put! tbl rid fresh)
          fresh)))))

(def (cleanup-req-mode-state! (rid : :string))
  => :void
  (with-completion-fifo-gate *mode-mu*
    (hash-remove! (atomic-box-ref %req-mode-tbl-box (memory-order acquire)) rid))
  (void))

(def (reset-mode-selector-stats!)
  => :void
  (atomic-box-set! %mode-wave-state-box (make-mode-wave-state 'm0 0 0) (memory-order release))
  (with-completion-fifo-gate *mode-mu*
    (atomic-box-set! %req-mode-tbl-box (make-hash-table) (memory-order release)))
  (reset-hw-calibration-stats!)
  (atomic-fxbox-set! *sel-calls* 0 (memory-order release))
  (atomic-fxbox-set! *sel-switches* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m0* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m1* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m2* 0 (memory-order release))
  (atomic-fxbox-set! *sel-waves-m3* 0 (memory-order release))
  (atomic-fxbox-set! *sel-hetero-waves* 0 (memory-order release))
  (atomic-fxbox-set! *sel-dfa-auto-staged* 0 (memory-order release))
  (atomic-fxbox-set! *sel-pressure-collapses* 0 (memory-order release))
  (atomic-fxbox-set! *sel-maxwell-throttles* 0 (memory-order release))
  (atomic-fxbox-set! *sel-us-total-fx* 0 (memory-order release)))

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
  (let ((switched?
         (let lp ()
           (let* ((cur (:- (atomic-box-ref %mode-wave-state-box (memory-order acquire)) mode-wave-state))
                  (sw (not (eq? mode (mode-wave-state-last-mode cur))))
                  (hold-base (if sw +hold-min-waves+ (mode-wave-state-hold-rem cur)))
                  (next-hold (if (fx> hold-base 0) (fx- hold-base 1) 0))
                  (nxt (make-mode-wave-state mode r-cnt next-hold)))
             (if (eq? (atomic-box-compare-and-swap! %mode-wave-state-box cur nxt (memory-order acquire-release)) cur)
               sw
               (lp))))))
    (when switched?
      (atomic-fxbox-fetch-add! *sel-switches* 1 (memory-order relaxed))))
  (cond
   ((eq? mode 'm0) (atomic-fxbox-fetch-add! *sel-waves-m0* 1 (memory-order relaxed)))
   ((eq? mode 'm1) (atomic-fxbox-fetch-add! *sel-waves-m1* 1 (memory-order relaxed)))
   ((eq? mode 'm2) (atomic-fxbox-fetch-add! *sel-waves-m2* 1 (memory-order relaxed)))
   (else           (atomic-fxbox-fetch-add! *sel-waves-m3* 1 (memory-order relaxed))))
  (when hetero?
    (atomic-fxbox-fetch-add! *sel-hetero-waves* 1 (memory-order relaxed))))

;; Profile-driven confidence cap & continuation prior lookup (ADR-0072: zero scattered hardcodes).
(def (match-confidence-cap (pol : spec-policy-desc) (mlen : :fixnum))
  => :fixnum
  (spec-policy-conf-cap pol mlen))

(def (match-accept-prob (pol : spec-policy-desc) (mlen : :fixnum)
                        (from-pool : :fixnum) (ms : req-mode-state))
  => :flonum
  (using ((p pol :- spec-policy-desc)
          (m ms  :- req-mode-state))
    (let ((prior
           (if (and (fx<= mlen 2) (fx>= m.miss-streak 2))
             (flmin 0.25 (spec-policy-prior p mlen from-pool))
             (spec-policy-prior p mlen from-pool))))
      (if (fx< m.probes 2)
        prior
        (let* ((obs (flmax 0.05 (flmin 0.99 (fl/ (fixnum->flonum m.accept-milli) 1000.0))))
               (wp  (if (fx>= mlen p.deep-mlen-thresh) p.deep-prior-weight p.normal-prior-weight)))
          (fl+ (fl* wp prior) (fl* (fl- 1.0 wp) obs)))))))

;; Exact pure-Scheme small-fixnum exponentiation (0 libm `_pow` dependency, faster for w in [0..15]).
(def (%fl-pow (x : :flonum) (n : :fixnum))
  => :flonum
  (let lp ((k n :- :fixnum) (acc 1.0 :- :flonum))
    => :flonum
    (if (fx<= k 0)
      acc
      (lp (fx- k 1) (fl* acc x)))))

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
;; enforces `invZeroWasteOnZeroMatch`, `invMatchConfidenceCapped`, and SLA envelope invariants.
(def (select-wave-plan! (st : server-state) (ready-reqs : :list))
  => wave-plan
  (using ((s st :- server-state)
          (pol (active-spec-policy) :- spec-policy-desc))
    (let-values (((rwg-admitted? rwg-plvl _rwg-vsync) (residency-wave-guard-horizon-state)))
      (let* ((t0 (now-s))
             (r-cnt (length ready-reqs))
             (eff-max-w (substrate-dispatch-adaptive-spec-cap pol.max-w rwg-admitted? rwg-plvl)))
        ;; Under breaker OPEN or pressure >= 2, collapse immediately to zero-spec
        ;; ('m0/'m1, w_r = 0, pre-staged? = #f) without burning CPU on speculative draft staging!
        (if (fx<= eff-max-w 0)
          (let* ((w-vec (make-vector r-cnt 0))
                 (mode (classify-wave-mode r-cnt #f)))
            (atomic-fxbox-fetch-add! *sel-calls* 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! *sel-pressure-collapses* 1 (memory-order relaxed))
            (.call (substrate-dispatch-default-governor) record-mode-spec-collapse!)
            (bump-mode-counters! mode #f r-cnt)
            (make-wave-plan mode #f w-vec #f r-cnt #f #f))
          (let* ((gpu-batch (fxmax (fxmax s.max-batch s.prefill-chunk)
                                   (fxmin (server-gpu-batch-cap) pol.max-verify-rows)))
                 (b-ridge (hw-b-ridge))
                 (pol-max-w eff-max-w)
                 (pol-min-n pol.min-ngram)
                 (req-vec (list->vector ready-reqs))
                 (w-vec (make-vector r-cnt 0))
                 (tau-vec (make-f64vector r-cnt 1.0))
                 (prob-vec (make-f64vector r-cnt 0.0))
                 (cap-vec (make-vector r-cnt 0))
                 (mlen-vec (make-vector r-cnt 0))
                 (fp-vec (make-vector r-cnt 0))
                 (obs-ms-vec (make-f64vector r-cnt 0.0))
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
                (vector-set! w-vec i (fxmin pol-max-w r.speculative-w)))
               (else
                ;; +mode-auto+: Zero-Waste Single-Pass Pre-Staging governed by `active-spec-policy`
                ;; and Shannon Predictive Entropy Maxwell's Demon observer admissibility.
                (set! auto-any? #t)
                (let* ((ms (get-req-mode-state! r.id))
                       (cur-pos (fx+ r.plen r.decode-step -1))
                       (rem-room (fx- s.max-seq-len cur-pos 1))
                       (rem-gen (fx- r.max-tokens r.decode-step 1))
                       (rem-cap (fxmin pol-max-w (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))))
                  (vector-set! ms-vec i ms)
                  (when (and (not urg?) (fx> rem-cap 0) (fx< i +spec-alloc-max-reqs+))
                    (let* ((t-p0 (now-s))
                           (V (if s.model (c-kont-model-vocab-size s.model) 0))
                           (ple-qcap (if (and s.model (fx= (c-kont-model-state-kind s.model) 2)) 16 0))
                           (dfa-cap (compute-dfa-auto-spec-cap rem-cap rem-cap ple-qcap 4))
                           (dfa-avail
                            (if (and r.dfa (not r.in-thinking?) s.tok (fx> V 0) (fx>= r.dfa-state 0) (fx> dfa-cap 0))
                              (dfa-jump-forward-spec-drafts!
                                r.dfa s.tok V r.dfa-state dfa-cap *dfa-stage-tmp* ple-qcap 4)
                              0)))
                      (if (fx> dfa-avail 0)
                        ;; Deterministic Byte-DFA forced span: exact unit acceptance (p = 1.0,
                        ;; 0 rejects, 0 SSM rollbacks) so `+mode-auto+` never throttles structured turns!
                        (let ((base-off (fx* i *stage-stride*))
                              (take (fxmin dfa-avail (fxmin rem-cap *stage-stride*)))
                              (prop-us (* (- (now-s) t-p0) 1000000.0)))
                          (let cp ((k 0 :- :fixnum))
                            (when (fx< k take)
                              (s32vector-set! *staged-drafts-buf* (fx+ base-off k)
                                              (s32vector-ref *dfa-stage-tmp* k))
                              (cp (fx+ k 1))))
                          (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                          (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                          (set! pre-staged? #t)
                          (vector-set! cap-vec i take)
                          (vector-set! mlen-vec i take)
                          (vector-set! fp-vec i 1)
                          (f64vector-set! prob-vec i 1.0)
                          (atomic-fxbox-fetch-add! *sel-dfa-auto-staged* 1 (memory-order relaxed)))
                        (let ((lkey (req-lineage-key r)))
                          (let-values (((hist hlen) (get-req-history-s32! r)))
                            (let* ((avail (lineage-pool-propose-ex!
                                            (ensure-lineage-pool!) lkey hist hlen rem-cap pol-min-n
                                            *staged-drafts-buf* (fx* i *stage-stride*) *stage-meta-buf*))
                                   (ml (s32vector-ref *stage-meta-buf* 0))
                                   (fp (s32vector-ref *stage-meta-buf* 1))
                                   (prop-us (* (- (now-s) t-p0) 1000000.0)))
                              (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                              (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                              (set! pre-staged? #t)
                              (when (fx> avail 0)
                                (let ((cap (fxmin avail (match-confidence-cap pol ml))))
                                  (vector-set! cap-vec i cap)
                                  (vector-set! mlen-vec i ml)
                                  (vector-set! fp-vec i fp)
                                  (f64vector-set! obs-ms-vec i (fl/ prop-us 1000.0))
                                  (f64vector-set! prob-vec i (match-accept-prob pol ml fp ms)))))))))))))))
          (p1 (fx+ i 1))))

      ;; Pass 2: Context-Aware & Stride-4 SSM-Ring-Aware Hardware-Calibrated Joint Wave Cost Minimization
      ;; over `w_r in [0..cap_r]` (ADR-0072 Lean Thm 7 `ssm_ring_aware_spec_net_gain`).
      (when auto-any?
        (let* ((mean-ctx (fxquotient ctx-sum (fxmax 1 r-cnt)))
               (extra-kv (estimate-kv-extra-ms r-cnt mean-ctx))
               (ssm-slot-mb
                (if (fx= (c-kont-model-ssm-decoupled s.model) 1)
                  (fl/ (fixnum->flonum (c-kont-model-ssm-pool-slot-bytes s.model)) 1048576.0)
                  0.0))
               (replay-wave-ms (flmax 0.0 (estimate-wave-ms 2)))
               ;; Profile-driven sparse Hybrid-SSM ring write + parallel rollback +
               ;; coalesced mismatch replay wave overhead (0.0 on pure GQA/MLA profiles).
               (ssm-overhead-ms
                (lambda ((ckpts : :fixnum) (exp-rejects : :flonum) (p-any-replay : :flonum))
                  => :flonum
                  (if (or (fl<= ssm-slot-mb 1.0) (fx<= ckpts 0)
                          (and (fl<= pol.ssm-ring-write-ms-per-mb 0.0)
                               (fl<= pol.ssm-rollback-ms-per-mb 0.0)))
                    0.0
                    (fl+ (fl* (fixnum->flonum ckpts) (fl* pol.ssm-ring-write-ms-per-mb ssm-slot-mb))
                         (fl+ (fl* exp-rejects (fl* pol.ssm-rollback-ms-per-mb ssm-slot-mb))
                              (fl+ (fl* p-any-replay replay-wave-ms)
                                   (if (fx>= r-cnt 2) pol.ssm-sync-ms 0.0)))))))
               (req-ckpts
                (lambda ((wi : :fixnum))
                  => :fixnum
                  (spec-policy-ckpts-for-w pol wi)))
               (req-replay-prob
                (lambda ((wi : :fixnum) (pi : :flonum))
                  => :flonum
                  (if (or (fx<= wi 1) (fx<= (spec-policy-stride-for-w pol wi) 1))
                    0.0
                    (fl* pi (fl- 1.0 (%fl-pow pi (fx- wi 1)))))))
               ;; ADR-0013 Stage 3A (Lean Thm 77): when an active SSE victim shares a >=4K wave,
               ;; cap speculative draft expansion so multi-tenant speculation never blows victim ITL.
               (row-cap (cond
                         ((and stream-any? (fx> r-cnt 1) (fx>= mean-ctx 4096)) r-cnt)
                         ((or urgent-any? (fx>= rwg-plvl 1)) (fxmin gpu-batch b-ridge))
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
           ;; Exact global optimum for R == 1 (evaluates every w in [0..cap] against (T_gemm(1+w)+extra_kv+ssm)/E[tau(w)]
           ;; gated by Shannon Predictive Entropy Maxwell's Demon observer cost admissibility).
           ((and (fx= r-cnt 1) (vector-ref ms-vec 0))
            (let* ((cap0 (fxmin (:- (vector-ref cap-vec 0) :fixnum) (fxmax 0 (fx- row-cap 1))))
                   (p0 (f64vector-ref prob-vec 0))
                   (obs0-ms (f64vector-ref obs-ms-vec 0))
                   (t1-ms (flmax 0.05 (fl+ (estimate-wave-ms 1) extra-kv)))
                   (obs-ratio (fl/ obs0-ms t1-ms)))
              (when (fx> cap0 0)
                (let ((best-w 0)
                      (best-j (fl+ (estimate-wave-ms 1) extra-kv))
                      (maxwell-blocked? #f))
                  (let wlp ((w 1 :- :fixnum))
                    (when (fx<= w cap0)
                      (let* ((ew (geom-expected-tau w p0))
                             (ck0 (req-ckpts w))
                             (rej0 (fl- 1.0 (%fl-pow p0 w)))
                             (rep0 (req-replay-prob w p0))
                             (w-ms (fl+ (fl+ (estimate-wave-ms (fx+ 1 w)) extra-kv)
                                        (ssm-overhead-ms ck0 rej0 rep0)))
                             (vtau (fl/ w-ms t1-ms))
                             (md-ok? (or (fl<= obs-ratio 0.0001)
                                         (entropy-observer-admissible? obs-ratio ew vtau)))
                             (jw (fl/ w-ms (flmax 0.1 ew))))
                        (if (not md-ok?)
                          (set! maxwell-blocked? #t)
                          (when (fl< jw (fl* 0.995 best-j))
                            (set! best-j jw)
                            (set! best-w w))))
                      (wlp (fx+ w 1))))
                  (when (and (fx= best-w 0) maxwell-blocked?)
                    (atomic-fxbox-fetch-add! *sel-maxwell-throttles* 1 (memory-order relaxed)))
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
                  (let* ((eval-j
                          (lambda ((rows : :fixnum) (toks : :flonum) (ov-idx : :fixnum) (ov-w : :fixnum))
                            => :flonum
                            (let ((ckpts 0) (erej 0.0) (no-rep 1.0))
                              (for-each
                                (lambda ((k :- :fixnum))
                                  (let ((wk (if (fx= k ov-idx) ov-w (:- (vector-ref w-vec k) :fixnum))))
                                    (when (fx> wk 0)
                                      (let ((pk (f64vector-ref prob-vec k)))
                                        (set! ckpts (fx+ ckpts (req-ckpts wk)))
                                        (set! erej (fl+ erej (fl- 1.0 (%fl-pow pk wk))))
                                        (set! no-rep (fl* no-rep (fl- 1.0 (req-replay-prob wk pk))))))))
                                sorted)
                              (fl/ (fl+ (fl+ (estimate-wave-ms rows) extra-kv)
                                        (ssm-overhead-ms ckpts erej (fl- 1.0 no-rep)))
                                   (flmax 0.1 toks)))))
                         (j0 (fl/ (fl+ (estimate-wave-ms base-rows) extra-kv) (flmax 0.1 base-toks)))
                         (best-j j0)
                         (best-wcap 0))
                    (let ((n-sorted (length sorted)))
                      (for-each
                        (lambda ((wcap :- :fixnum))
                          (let* ((avail (fxmax 0 (fx- row-cap base-rows)))
                                 (fair-cap (if (and pol.fair-share-concurrent? (fx>= n-sorted 2))
                                             (fxmin wcap (fxmax 1 (fxquotient avail n-sorted)))
                                             wcap))
                                 (assign-vec (make-vector r-cnt 0))
                                 (rows base-rows)
                                 (toks base-toks)
                                 (ckpts 0)
                                 (erej 0.0)
                                 (no-rep 1.0)
                                 (n-hi 0))
                            ;; Pass A: Fair equal-share floor across every matching stream (zero starvation).
                            (for-each
                              (lambda ((idx :- :fixnum))
                                (let* ((cap (:- (vector-ref cap-vec idx) :fixnum))
                                       (rem-room (fxmax 0 (fx- row-cap rows)))
                                       (wi (fxmin fair-cap (fxmin cap rem-room))))
                                  (when (fx> wi 0)
                                    (vector-set! assign-vec idx wi)
                                    (set! rows (fx+ rows wi)))))
                              sorted)
                            ;; Pass B: Distribute any remaining verify-row headroom to deepest matches.
                            (when (and pol.fair-share-concurrent? (fx< rows row-cap))
                              (for-each
                                (lambda ((idx :- :fixnum))
                                  (let* ((cur-w (:- (vector-ref assign-vec idx) :fixnum))
                                         (cap (fxmin wcap (:- (vector-ref cap-vec idx) :fixnum)))
                                         (rem-room (fxmax 0 (fx- row-cap rows)))
                                         (add-w (fxmin (fxmax 0 (fx- cap cur-w)) rem-room)))
                                    (when (fx> add-w 0)
                                      (vector-set! assign-vec idx (fx+ cur-w add-w))
                                      (set! rows (fx+ rows add-w)))))
                                sorted))
                            (for-each
                              (lambda ((idx :- :fixnum))
                                (let ((wi (:- (vector-ref assign-vec idx) :fixnum)))
                                  (when (fx> wi 0)
                                    (let ((pi (f64vector-ref prob-vec idx)))
                                      (set! toks (fl+ toks (fl- (geom-expected-tau wi pi) 1.0)))
                                      (set! ckpts (fx+ ckpts (req-ckpts wi)))
                                      (set! erej (fl+ erej (fl- 1.0 (%fl-pow pi wi))))
                                      (set! no-rep (fl* no-rep (fl- 1.0 (req-replay-prob wi pi))))
                                      (when (fl>= pi pol.cohort-hi-prob) (set! n-hi (fx+ n-hi 1)))))))
                              sorted)
                            (when (or (fx<= pol.cohort-gate-pct 0)
                                      (fl<= ssm-slot-mb 1.0)
                                      (fx>= (fx* n-hi 100) (fx* r-cnt pol.cohort-gate-pct)))
                              (let ((jw (fl/ (fl+ (fl+ (estimate-wave-ms rows) extra-kv)
                                                  (ssm-overhead-ms ckpts erej (fl- 1.0 no-rep)))
                                             (flmax 0.1 toks))))
                                (when (fl< jw (if (fx= best-wcap 0) (fl* 0.992 best-j) best-j))
                                  (set! best-j jw)
                                  (set! best-wcap wcap))))))
                        pol.w-candidates)

                      ;; Commit winning collective cap with identical fair-share + surplus schedule.
                      (let ((cur-rows base-rows)
                            (cur-toks base-toks))
                        (when (fx> best-wcap 0)
                          (let* ((avail (fxmax 0 (fx- row-cap base-rows)))
                                 (fair-cap (if (and pol.fair-share-concurrent? (fx>= n-sorted 2))
                                             (fxmin best-wcap (fxmax 1 (fxquotient avail n-sorted)))
                                             best-wcap)))
                            (for-each
                              (lambda ((idx :- :fixnum))
                                (let* ((cap (:- (vector-ref cap-vec idx) :fixnum))
                                       (rem-room (fxmax 0 (fx- row-cap cur-rows)))
                                       (wi (fxmin fair-cap (fxmin cap rem-room))))
                                  (when (fx> wi 0)
                                    (vector-set! w-vec idx wi)
                                    (set! cur-rows (fx+ cur-rows wi)))))
                              sorted)
                            (when (and pol.fair-share-concurrent? (fx< cur-rows row-cap))
                              (for-each
                                (lambda ((idx :- :fixnum))
                                  (let* ((cur-w (:- (vector-ref w-vec idx) :fixnum))
                                         (cap (fxmin best-wcap (:- (vector-ref cap-vec idx) :fixnum)))
                                         (rem-room (fxmax 0 (fx- row-cap cur-rows)))
                                         (add-w (fxmin (fxmax 0 (fx- cap cur-w)) rem-room)))
                                    (when (fx> add-w 0)
                                      (vector-set! w-vec idx (fx+ cur-w add-w))
                                      (set! cur-rows (fx+ cur-rows add-w)))))
                                sorted))
                            (for-each
                              (lambda ((idx :- :fixnum))
                                (let ((wi (:- (vector-ref w-vec idx) :fixnum)))
                                  (when (fx> wi 0)
                                    (let ((ti (geom-expected-tau wi (f64vector-ref prob-vec idx))))
                                      (f64vector-set! tau-vec idx ti)
                                      (set! cur-toks (fl+ cur-toks (fl- ti 1.0)))))))
                              sorted)))

                      ;; Step 2b: Heterogeneous refinement governed by `pol.allow-hetero-hijack?`.
                      (when (or pol.allow-hetero-hijack? (fl<= ssm-slot-mb 1.0) (fx> best-wcap 0))
                        (for-each
                          (lambda ((idx :- :fixnum))
                            (let ((wi (:- (vector-ref w-vec idx) :fixnum)))
                              (when (fx> wi 0)
                                (let* ((ti (f64vector-ref tau-vec idx))
                                       (n-rows (fx- cur-rows wi))
                                       (n-toks (fl+ (fl- cur-toks ti) 1.0))
                                       (j-cur (eval-j cur-rows cur-toks -1 0))
                                       (j-trim (eval-j n-rows n-toks idx 0)))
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
                                       (j-cur (eval-j cur-rows cur-toks -1 0))
                                       (j-new (eval-j n-rows n-toks idx new-w)))
                                  (when (fl< j-new j-cur)
                                    (vector-set! w-vec idx new-w)
                                    (f64vector-set! tau-vec idx new-t)
                                    (set! cur-rows n-rows)
                                    (set! cur-toks n-toks))))))
                          sorted))))))))))))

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
               (raw-dt (* (- (now-s) t0) 1000000.0))
               (dt-us-fx (if (and (flfinite? raw-dt) (fl>= raw-dt 0.0))
                           (inexact->exact (round raw-dt))
                           0)))
          (atomic-fxbox-fetch-add! *sel-us-total-fx* dt-us-fx (memory-order relaxed))
          (bump-mode-counters! mode hetero? r-cnt)
          (make-wave-plan mode any-spec? w-vec hetero? tot-rows pre-staged?
                          (if pre-staged? *staged-drafts-buf* #f))))))))))

;; Feed live post-wave execution observations back into per-request geometric MLE EWMA & KV residual.
(def (record-wave-feedback! (r : gen-req) (assigned-w : :fixnum) (actual-dlen : :fixnum)
                            (accepted-toks : :fixnum) (wave-rows : :fixnum) (wave-ms : :flonum))
  => :void
  (let ((last-r (mode-wave-state-last-r
                  (:- (atomic-box-ref %mode-wave-state-box (memory-order acquire)) mode-wave-state))))
    (update-hw-curve-ewma! wave-rows wave-ms last-r))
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

;; Export live Phase G/I mode-selector metrics for `/metrics`.
(def (mode-selector-metrics)
  (let ((calls (atomic-fxbox-ref *sel-calls* (memory-order acquire)))
        (sel-us (exact->inexact (atomic-fxbox-ref *sel-us-total-fx* (memory-order acquire)))))
    (hash ("calibrated" (hw-calibrated?))
          ("calibrated_b_ridge" (hw-b-ridge))
          ("calibrated_kv_ms_per_k" (hw-kv-ms-per-k))
          ("calibrated_t_wave_ms"
           (hash ("B1"  (hw-t-anchor-ref 0))
                 ("B4"  (hw-t-anchor-ref 1))
                 ("B8"  (hw-t-anchor-ref 2))
                 ("B16" (hw-t-anchor-ref 3))
                 ("B32" (hw-t-anchor-ref 4))
                 ("B60" (hw-t-anchor-ref 5))))
          ("select_calls" calls)
          ("select_us_total" sel-us)
          ("select_us_mean" (if (fx> calls 0) (/ sel-us (exact->inexact calls)) 0.0))
          ("mode_switches" (atomic-fxbox-ref *sel-switches* (memory-order acquire)))
          ("waves_m0" (atomic-fxbox-ref *sel-waves-m0* (memory-order acquire)))
          ("waves_m1" (atomic-fxbox-ref *sel-waves-m1* (memory-order acquire)))
          ("waves_m2" (atomic-fxbox-ref *sel-waves-m2* (memory-order acquire)))
          ("waves_m3" (atomic-fxbox-ref *sel-waves-m3* (memory-order acquire)))
          ("hetero_waves" (atomic-fxbox-ref *sel-hetero-waves* (memory-order acquire)))
          ("dfa_auto_forced_staged" (atomic-fxbox-ref *sel-dfa-auto-staged* (memory-order acquire)))
          ("pressure_collapses" (atomic-fxbox-ref *sel-pressure-collapses* (memory-order acquire)))
          ("maxwell_throttles" (atomic-fxbox-ref *sel-maxwell-throttles* (memory-order acquire))))))
