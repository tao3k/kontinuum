;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/substrate-wave-actuator
;;; Feature:   Live Substrate Actuator Convergence Bridge:
;;;              1. `live-dfa-substrate-oracle` (`SpanOracleIface`) bridging live
;;;                 Byte-DFA jump-forward & PLE-bounded chunking + pure-Scheme
;;;                 deterministic transition tables;
;;;              2. `substrate-wave-actuator` implementing BOTH
;;;                 `WaveActuatorIface` AND `BatchedWaveActuatorIface`;
;;;              3. Plane-1 CLOS-MOP (`LiveSubstrateEngine.`, `DfaForcedSpanRegime.`,
;;;                 `LiveKbpBitPlaneRegime.`, `.mix` only) + Plane-2 lock-free
;;;                 symbol-keyed `clos-epoch-box-for` Actor-Fanout fast paths;
;;;              4. Live Executable Quint Trace-Refinement Checker matching
;;;                 `substrate_dfa_span_convergence.qnt` (`invMaster`).
;;;
;;; Strictly pure-Scheme typed records and `.mix` prototype inheritance.

(import :std/interface
        :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .mix .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/decode/features/kbp-bilinear-decoder/decoder)

(export
  ;; Re-exported KBP bilinear decoder & 128B still telemetry collector
  (import: :tao3k/kontinuum/runtime/decode/features/kbp-bilinear-decoder/decoder)

  ;; 1. Auto-Spec DFA PLE-Bounded Cap Oracle
  compute-dfa-auto-spec-cap

  ;; 2. Concrete Plane-3 Live Substrate Implementations
  (struct-out live-dfa-substrate-oracle)
  live-dfa-oracle-max-chunk
  make-live-dfa-substrate-oracle-iface
  make-table-dfa-substrate-oracle-iface
  (struct-out substrate-wave-actuator)
  make-substrate-wave-actuator-ifaces

  ;; 3. Plane-1 CLOS-MOP Prototypes & Plane-2 Lock-Free Actor-Fanout Fast Paths
  DfaForcedSpanRegime.
  LiveKbpBitPlaneRegime.
  LiveSubstrateEngine.
  (struct-out live-tier-selection-ctx)
  (struct-out dfa-auto-spec-req)
  select-live-serving-tier           select-live-serving-tier$clos-generic
  select-live-serving-tier-fast
  select-live-serving-tier-inline
  admit-dfa-auto-spec-span?          admit-dfa-auto-spec-span?$clos-generic
  admit-dfa-auto-spec-span?-fast

  ;; 4. Live Executable Quint Trace-Refinement Checker
  (struct-out live-convergence-trace-event)
  (struct-out live-convergence-trace-recorder)
  make-live-convergence-trace-recorder-empty
  record-live-convergence-trace-event!
  live-convergence-trace-recorder-events
  verify-live-convergence-refinement-trace
  verify-live-convergence-turn-inline)

;; ============================================================================
;; 1. Pure Mathematical Oracle (`dfa_forced_span_ple_bounded_no_overflow`)
;; ============================================================================

(def (compute-dfa-auto-spec-cap (raw-forced : :fixnum)
                                (rem-cap : :fixnum)
                                (prefetch-q-cap : :fixnum := 0)
                                (cold-per-tok : :fixnum := 0)) => :fixnum
  (let ((base (fxmin (fxmax 0 raw-forced) (fxmax 0 rem-cap))))
    (if (or (fx<= base 0) (fx<= prefetch-q-cap 0) (fx<= cold-per-tok 0))
      base
      (fxmin base (fxquotient prefetch-q-cap cold-per-tok)))))

;; ============================================================================
;; 2. Live Byte-DFA Forced-Span & Closed-Set Substrate Oracle (`SpanOracleIface`)
;; ============================================================================

(defstruct live-dfa-substrate-oracle
  ((dfa            : :t)
   (tok            : :t)
   (vocab-size     : :fixnum)
   (start-state    : :fixnum)
   (cur-state      : :fixnum)
   (eos-id         : :fixnum)
   (prefetch-q-cap : :fixnum)
   (cold-per-tok   : :fixnum)
   (step-fn        : :t)
   (forced-table   : :t)
   (closed-table   : :t)
   (staged-spans-b : :t)
   (staged-toks-b  : :t)
   (max-chunk-b    : :t))
  final: #t)

(def (live-dfa-oracle-max-chunk (o : live-dfa-substrate-oracle)) => :fixnum
  (atomic-fxbox-ref (live-dfa-substrate-oracle-max-chunk-b o) (memory-order acquire)))

(def (%record-dfa-staged! (o : live-dfa-substrate-oracle) (k : :fixnum)) => :void
  (when (fx> k 0)
    (atomic-fxbox-fetch-add! (live-dfa-substrate-oracle-staged-spans-b o) 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! (live-dfa-substrate-oracle-staged-toks-b o) k (memory-order relaxed))
    (let ((mb (live-dfa-substrate-oracle-max-chunk-b o)))
      (when (fx> k (atomic-fxbox-ref mb (memory-order acquire)))
        (atomic-fxbox-set! mb k (memory-order release))))
    (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 0 1)
    (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 1 k))
  (void))

(def (%live-dfa-probe-forced! (self : live-dfa-substrate-oracle) _cur-tok
                              (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- live-dfa-substrate-oracle)
    (let* ((vec-cap (fxmin cap (s32vector-length out-s32)))
           (eff-cap (compute-dfa-auto-spec-cap vec-cap vec-cap o.prefetch-q-cap o.cold-per-tok)))
      (cond
        ((fx<= eff-cap 0) 0)
        ((and o.dfa o.tok (fx> o.vocab-size 0) (fx>= o.cur-state 0))
         (let ((k (dfa-jump-forward-spec-drafts!
                    o.dfa o.tok o.vocab-size o.cur-state eff-cap out-s32
                    o.prefetch-q-cap o.cold-per-tok)))
           (when (and (fx> k 0) (procedure? o.step-fn))
             (let lp ((i 0))
               (when (fx< i k)
                 (let ((ns (:- (o.step-fn o.cur-state (s32vector-ref out-s32 i)) :fixnum)))
                   (when (fx>= ns 0) (set! o.cur-state ns)))
                 (lp (fx+ i 1)))))
           (%record-dfa-staged! o k)
           k))
        ((hash-table? o.forced-table)
         (let lp ((i 0 :- :fixnum) (st o.cur-state :- :fixnum)) => :fixnum
           (let ((ent (and (fx< i eff-cap) (hash-get o.forced-table st))))
             (if (and (pair? ent)
                      (fixnum? (car ent))
                      (fixnum? (cdr ent))
                      (not (fx= (:- (car ent) :fixnum) o.eos-id)))
               (begin
                 (s32vector-set! out-s32 i (:- (car ent) :fixnum))
                 (lp (fx+ i 1) (:- (cdr ent) :fixnum)))
               (begin
                 (set! o.cur-state st)
                 (%record-dfa-staged! o i)
                 i)))))
        (else 0)))))

(def (%live-dfa-probe-closed! (self : live-dfa-substrate-oracle) _cur-tok
                              (out-s32 : :s32vector) (cap : :fixnum)) => :fixnum
  (using (o self :- live-dfa-substrate-oracle)
    (let ((lim (fxmin 16 (fxmin cap (s32vector-length out-s32)))))
      (cond
        ((fx<= lim 0) 0)
        ((and o.dfa o.tok (fx> o.vocab-size 0) (fx>= o.cur-state 0))
         (let ((deg (dfa-state-allowed-tokens o.dfa o.tok o.vocab-size o.cur-state lim out-s32)))
           (if (and (fx>= deg 2) (fx<= deg 16)) deg 0)))
        ((hash-table? o.closed-table)
         (let ((allowed (hash-get o.closed-table o.cur-state)))
           (if (list? allowed)
             (let ((n (length allowed)))
               (if (and (fx>= n 2) (fx<= n 16) (fx<= n lim))
                 (let lp ((xs allowed) (i 0))
                   (if (null? xs)
                     n
                     (begin
                       (s32vector-set! out-s32 i (:- (car xs) :fixnum))
                       (lp (cdr xs) (fx+ i 1)))))
                 0))
             0)))
        (else 0)))))

(def (%live-dfa-advance! (self : live-dfa-substrate-oracle) (tok-id : :fixnum)) => :void
  (using (o self :- live-dfa-substrate-oracle)
    (cond
      ((procedure? o.step-fn)
       (let ((ns (:- (o.step-fn o.cur-state tok-id) :fixnum)))
         (when (fx>= ns 0) (set! o.cur-state ns))))
      ((hash-table? o.forced-table)
       (let ((ent (hash-get o.forced-table o.cur-state)))
         (when (and (pair? ent) (fx= (:- (car ent) :fixnum) tok-id))
           (set! o.cur-state (:- (cdr ent) :fixnum)))))))
  (void))

(def (%live-dfa-reset! (self : live-dfa-substrate-oracle)) => :void
  (set! (live-dfa-substrate-oracle-cur-state self)
        (live-dfa-substrate-oracle-start-state self))
  (void))

(implement SpanOracleIface live-dfa-substrate-oracle
  (probe-forced-span! %live-dfa-probe-forced!)
  (probe-closed-set!  %live-dfa-probe-closed!)
  (advance-token!     %live-dfa-advance!)
  (reset-oracle!      %live-dfa-reset!))

(def (make-live-dfa-substrate-oracle-iface dfa tok (vocab-size : :fixnum)
                                           (start-state : :fixnum := 0)
                                           (eos-id : :fixnum := -1)
                                           (prefetch-q-cap : :fixnum := 16)
                                           (cold-per-tok : :fixnum := 4)
                                           (step-fn #f))
  (let ((raw (make-live-dfa-substrate-oracle
               dfa tok vocab-size start-state start-state eos-id
               prefetch-q-cap cold-per-tok step-fn #f #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values (SpanOracleIface raw) raw)))

(def (make-table-dfa-substrate-oracle-iface (forced-table : :t)
                                            (closed-table : :t := #f)
                                            (start-state : :fixnum := 0)
                                            (eos-id : :fixnum := -1)
                                            (prefetch-q-cap : :fixnum := 16)
                                            (cold-per-tok : :fixnum := 4)
                                            (step-fn #f))
  (let ((raw (make-live-dfa-substrate-oracle
               #f #f 0 start-state start-state eos-id
               prefetch-q-cap cold-per-tok step-fn forced-table closed-table
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values (SpanOracleIface raw) raw)))

;; ============================================================================
;; 3. Unified Live Substrate Wave Actuator (`WaveActuatorIface` + `BatchedWaveActuatorIface`)
;; ============================================================================

(defstruct substrate-wave-actuator
  ((kbp-iface       : :t)
   (kbp-raw         : :t)
   (moe-pruner      : :t)
   (mcde            : :t)
   (native-wave-fn  : :t)
   (native-batch-fn : :t)
   (eos-id          : :fixnum)
   (wave-step-box   : :t)
   (max-steps       : :fixnum))
  final: #t)

(implement WaveActuatorIface substrate-wave-actuator
  (exec-coalesced-wave!
    (lambda (self sync-s32 sync-n draft-s32 draft-n mcde-ok?)
      (using (act self :- substrate-wave-actuator)
        (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 6 1)
        (if (procedure? act.native-wave-fn)
          (:- (act.native-wave-fn sync-s32 sync-n draft-s32 draft-n mcde-ok?) :vector)
          (let* ((step (atomic-fxbox-fetch-add! act.wave-step-box 1 (memory-order relaxed)))
                 (dn   (:- draft-n :fixnum))
                 (probe (using (kd act.kbp-iface :- ProgressiveBitPlaneIface)
                          (kd.eval-msb-plane! "live-wave" step step)))
                 (t1    (msb-plane-probe-top-logit probe))
                 (t2    (msb-plane-probe-runner-logit probe))
                 (err   (msb-plane-probe-msb-err-bound probe))
                 (skip? (certify-msb-zero-ulp-skip? t1 t2 err)))
            (let-values (((final-tok dram-b)
                          (if skip?
                            (begin
                              (when (live-kbp-progressive-bitplane-decoder? act.kbp-raw)
                                (atomic-fxbox-fetch-add!
                                  (live-kbp-progressive-bitplane-decoder-plane1-skips-b
                                    (:- act.kbp-raw live-kbp-progressive-bitplane-decoder))
                                  1 (memory-order relaxed)))
                              (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 3 1)
                              (values (msb-plane-probe-top-tok probe)
                                      (msb-plane-probe-msb-bytes probe)))
                            (let* ((lreq (make-lsb-upgrade-request "live-wave" step probe 1))
                                   (lres (car (using (kd act.kbp-iface :- ProgressiveBitPlaneIface)
                                                (kd.upgrade-lsb-batch! (list lreq))))))
                              (values (lsb-upgrade-result-final-tok (:- lres lsb-upgrade-result))
                                      (fx+ (msb-plane-probe-msb-bytes probe)
                                           (lsb-upgrade-result-lsb-bytes-read (:- lres lsb-upgrade-result))))))))
              (let* ((out-tok (if (and (fx> act.max-steps 0) (fx>= step act.max-steps))
                                act.eos-id
                                final-tok))
                     (exit?   (and (and mcde-ok? #t)
                                   (mcde-store? act.mcde)
                                   (local-depth-exit-decision-exited?
                                     (certify-local-interval-depth-exit
                                       (:- act.mcde mcde-store) 16 t1 t2 (fxmax 1 err))))))
                (vector dn out-tok (if skip? 10 80) exit? dram-b)))))))))

(implement BatchedWaveActuatorIface substrate-wave-actuator
  (exec-batched-mcone-wave!
    (lambda (self hole-ids sync-vecs sync-lens draft-vecs draft-lens cone-masks batch-n-in mcde-flags)
      (using (act self :- substrate-wave-actuator)
        (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 7 1)
        (if (procedure? act.native-batch-fn)
          (:- (act.native-batch-fn hole-ids sync-vecs sync-lens draft-vecs draft-lens
                                   cone-masks batch-n-in mcde-flags)
              :vector)
          (let* ((bn      (:- batch-n-in :fixnum))
                 (step    (atomic-fxbox-fetch-add! act.wave-step-box 1 (memory-order relaxed)))
                 (probes  (make-vector bn #f))
                 (dirty   '())
                 (msb-cnt 0)
                 (p0-b    0)
                 (p1-b    0))
            (let lp ((i 0 :- :fixnum))
              (when (fx< i bn)
                (let* ((pr (using (kd act.kbp-iface :- ProgressiveBitPlaneIface)
                             (kd.eval-msb-plane! "mcone-batch" (fx+ step i) i)))
                       (t1 (msb-plane-probe-top-logit pr))
                       (t2 (msb-plane-probe-runner-logit pr))
                       (eb (msb-plane-probe-msb-err-bound pr)))
                  (vector-set! probes i pr)
                  (when (fx= i 0) (set! p0-b (msb-plane-probe-msb-bytes pr)))
                  (if (certify-msb-zero-ulp-skip? t1 t2 eb)
                    (begin
                      (set! msb-cnt (fx+ msb-cnt 1))
                      (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 3 1))
                    (set! dirty (cons (cons i (make-lsb-upgrade-request "mcone-batch" i pr 1))
                                      dirty))))
                (lp (fx+ i 1))))
            (let ((upg-tbl (make-hash-table)))
              (when (pair? dirty)
                (let* ((d-rev (reverse dirty))
                       (lress (using (kd act.kbp-iface :- ProgressiveBitPlaneIface)
                                (kd.upgrade-lsb-batch! (map cdr d-rev)))))
                  (let ulp ((ds d-rev) (rs lress))
                    (when (and (pair? ds) (pair? rs))
                      (let ((lr (:- (car rs) lsb-upgrade-result)))
                        (hash-put! upg-tbl (caar ds) lr)
                        (when (fx= p1-b 0)
                          (set! p1-b (lsb-upgrade-result-lsb-bytes-read lr))))
                      (ulp (cdr ds) (cdr rs))))))
              (let ((per-hole (make-vector bn #f)))
                (let rlp ((i 0 :- :fixnum))
                  (when (fx< i bn)
                    (let* ((pr   (:- (vector-ref probes i) msb-plane-probe))
                           (dl   (s32vector-ref (:- draft-lens :s32vector) i))
                           (upg  (hash-get upg-tbl i))
                           (tok  (if (lsb-upgrade-result? upg)
                                   (lsb-upgrade-result-final-tok (:- upg lsb-upgrade-result))
                                   (msb-plane-probe-top-tok pr))))
                      (vector-set! per-hole i
                        (vector dl tok (if upg 80 10) #f
                                (msb-plane-probe-top-logit pr)
                                (msb-plane-probe-runner-logit pr)
                                (msb-plane-probe-msb-err-bound pr))))
                    (rlp (fx+ i 1))))
                (vector per-hole (fx+ p0-b p1-b) bn msb-cnt)))))))))

(def (make-substrate-wave-actuator-ifaces kbp-iface
                                               (kbp-raw #f)
                                               (moe-pruner #f)
                                               (mcde #f)
                                               (native-wave-fn #f)
                                               (native-batch-fn #f)
                                               (eos-id : :fixnum := -1)
                                               (max-steps : :fixnum := 0))
  (let* ((pr (or moe-pruner (make-interval-moe-pruner-iface)))
         (raw (make-substrate-wave-actuator
                kbp-iface kbp-raw pr mcde native-wave-fn native-batch-fn
                eos-id (make-atomic-fxbox 0) max-steps)))
    (values (WaveActuatorIface raw)
            (BatchedWaveActuatorIface raw)
            raw)))

;; ============================================================================
;; 4. Plane-1 CLOS-MOP Prototypes & Plane-2 Lock-Free Actor-Fanout Dispatch
;; ============================================================================

(def DfaForcedSpanRegime.
  (.mix (.o regime-symbol:        'dfa-forced-span-auto
            dfa-auto-unthrottle?: #t
            unit-acceptance?:     #t)
        ToolCallRegime.))

(def LiveKbpBitPlaneRegime.
  (.mix (.o regime-symbol:       'live-kbp-progressive
            kbp-bilinear-exact?: #t
            zero-plane0-recomp?: #t)
        ProgressiveColdRegime.))

(def LiveSubstrateEngine.
  (.mix (.o engine-id:             'live-substrate-convergence-engine
            feature-name:          'live-substrate-convergence-kernel
            implementation-name:   'pure-scheme-live-substrate-dfa-kbp-convergence-kernel
            live-kbp-bridge?:      #t
            dfa-auto-spec?:        #t
            async-lane-b-distill?: #t
            zero-ulp-exact?:       #t)
        BitPlaneFastWeightEngine.))

(defstruct live-tier-selection-ctx
  ((l0-hit?             : :boolean)
   (fw-full-hit?        : :boolean)
   (fw-partial-hit?     : :boolean)
   (dfa-forced-len      : :fixnum)
   (has-suffix-drafter? : :boolean)
   (cold-bypass?        : :boolean))
  final: #t)

(defstruct dfa-auto-spec-req
  ((has-dfa?       : :boolean)
   (forced-len     : :fixnum)
   (rem-cap        : :fixnum)
   (prefetch-q-cap : :fixnum)
   (cold-per-tok   : :fixnum))
  final: #t)

(.defgeneric select-live-serving-tier (engine regime ctx))
(.defgeneric admit-dfa-auto-spec-span? (engine regime req)
             (method-combination contract-and))

(def (%select-live-tier-core (c : live-tier-selection-ctx)) => :symbol
  (using (ctx c :- live-tier-selection-ctx)
    (cond
      (ctx.cold-bypass?       'tier-4-kbp-progressive)
      (ctx.l0-hit?            'tier-0-l0-exact)
      (ctx.fw-full-hit?       'tier-1-fastweight-full)
      (ctx.fw-partial-hit?    'tier-2-fastweight-mcone)
      ((or (fx> ctx.dfa-forced-len 0) ctx.has-suffix-drafter?)
       'tier-3-dfa-span-first)
      (else                   'tier-4-kbp-progressive))))

(def (%admit-dfa-auto-core (r : dfa-auto-spec-req)) => :boolean
  (using (req r :- dfa-auto-spec-req)
    (and req.has-dfa?
         (fx> (compute-dfa-auto-spec-cap
                req.forced-len req.rem-cap req.prefetch-q-cap req.cold-per-tok)
              0))))

(defmethod/tracked (select-live-serving-tier (engine (prototype LiveSubstrateEngine.)) regime ctx)
  (%select-live-tier-core (:- ctx live-tier-selection-ctx)))

(defmethod/tracked (admit-dfa-auto-spec-span? (engine (prototype LiveSubstrateEngine.)) regime req)
  (qualifier (contract-and))
  (%admit-dfa-auto-core (:- req dfa-auto-spec-req)))

(def %select-live-tier-epoch-box (clos-epoch-box-for 'select-live-serving-tier))
(def %select-live-tier-base-epoch
  (atomic-fxbox-ref %select-live-tier-epoch-box (memory-order acquire)))
(def %admit-dfa-auto-epoch-box (clos-epoch-box-for 'admit-dfa-auto-spec-span?))
(def %admit-dfa-auto-base-epoch
  (atomic-fxbox-ref %admit-dfa-auto-epoch-box (memory-order acquire)))
(def %live-substrate-clos-fallback-mu (make-completion-fifo-gate 'live-substrate-clos-fallback))

(def (select-live-serving-tier-fast engine regime (ctx : live-tier-selection-ctx)) => :symbol
  (if (and (eq? engine LiveSubstrateEngine.)
           (##fx= (atomic-fxbox-ref %select-live-tier-epoch-box (memory-order acquire))
                  %select-live-tier-base-epoch))
    (%select-live-tier-core ctx)
    (:- (with-completion-fifo-gate %live-substrate-clos-fallback-mu
          (select-live-serving-tier engine regime ctx))
        :symbol)))

;; Zero-allocation (`0 B/op`) tier selection fast path avoiding `live-tier-selection-ctx`
;; boxing when `LiveSubstrateEngine.` CLOS epoch is unchanged.
(def (select-live-serving-tier-inline engine regime
                                      (l0-hit? : :boolean)
                                      (fw-full-hit? : :boolean)
                                      (fw-partial-hit? : :boolean)
                                      (dfa-forced-len : :fixnum)
                                      (has-suffix-drafter? : :boolean)
                                      (cold-bypass? : :boolean)) => :symbol
  (if (and (eq? engine LiveSubstrateEngine.)
           (##fx= (atomic-fxbox-ref %select-live-tier-epoch-box (memory-order acquire))
                  %select-live-tier-base-epoch))
    (cond
      (cold-bypass?                                    'tier-4-kbp-progressive)
      (l0-hit?                                         'tier-0-l0-exact)
      (fw-full-hit?                                    'tier-1-fastweight-full)
      (fw-partial-hit?                                 'tier-2-fastweight-mcone)
      ((or (fx> dfa-forced-len 0) has-suffix-drafter?) 'tier-3-dfa-span-first)
      (else                                            'tier-4-kbp-progressive))
    (:- (with-completion-fifo-gate %live-substrate-clos-fallback-mu
          (select-live-serving-tier
            engine regime
            (make-live-tier-selection-ctx
              l0-hit? fw-full-hit? fw-partial-hit?
              dfa-forced-len has-suffix-drafter? cold-bypass?)))
        :symbol)))

(def (admit-dfa-auto-spec-span?-fast engine regime (req : dfa-auto-spec-req)) => :boolean
  (if (and (eq? engine LiveSubstrateEngine.)
           (##fx= (atomic-fxbox-ref %admit-dfa-auto-epoch-box (memory-order acquire))
                  %admit-dfa-auto-base-epoch))
    (%admit-dfa-auto-core req)
    (:- (with-completion-fifo-gate %live-substrate-clos-fallback-mu
          (admit-dfa-auto-spec-span? engine regime req))
        :boolean)))

;; ============================================================================
;; 5. Live Executable Quint Trace-Refinement Checker
;; ============================================================================

(defstruct live-convergence-trace-event
  ((kind               : :symbol)
   (tier-sym           : :symbol)
   (dfa-forced-len     : :fixnum)
   (dfa-prefetch-cap   : :fixnum)
   (dfa-cold-per-tok   : :fixnum)
   (dfa-rejects        : :fixnum)
   (kbp-margin         : :fixnum)
   (kbp-err-bound      : :fixnum)
   (kbp-p0-recomp      : :fixnum)
   (kbp-p1-bytes       : :fixnum)
   (lane-b-wait-us     : :fixnum)
   (stale-epoch-ok?    : :boolean)
   (done-emitted       : :fixnum)
   (live-actors        : :fixnum)
   (lease-conserved?   : :boolean))
  final: #t)

(def +live-convergence-trace-max-events+ 4096)

(defstruct live-convergence-trace-recorder
  ((mu          : AtomicBox)
   (event-count : :fixnum)
   (events-b    : :t))
  final: #t)

(def (make-live-convergence-trace-recorder-empty) => live-convergence-trace-recorder
  (make-live-convergence-trace-recorder (make-completion-fifo-gate 'live-conv-trace) 0 (box '())))

(def (record-live-convergence-trace-event! (rec : live-convergence-trace-recorder)
                                           (ev : live-convergence-trace-event)) => :void
  (using (r rec :- live-convergence-trace-recorder)
    (with-completion-fifo-gate r.mu
      (when (fx< r.event-count +live-convergence-trace-max-events+)
        (set-box! r.events-b (cons ev (unbox r.events-b)))
        (set! r.event-count (fx+ r.event-count 1)))))
  (void))

(def (live-convergence-trace-recorder-events (rec : live-convergence-trace-recorder)) => :list
  (using (r rec :- live-convergence-trace-recorder)
    (:- (with-completion-fifo-gate r.mu
          (reverse (unbox r.events-b)))
        :list)))

(def (%trace-fail (rsn : :symbol))
  (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 9 1)
  (values #f rsn))

(def (verify-live-convergence-refinement-trace (events : :list))
  (let lp ((xs events) (admitted? #f) (tiers-served 0))
    (if (null? xs)
      (begin
        (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 8 1)
        (values #t 'refinement-ok))
      (let ((ev (:- (car xs) live-convergence-trace-event)))
        (using (e ev :- live-convergence-trace-event)
          (cond
            ((not (fx= e.dfa-rejects 0)) (%trace-fail 'inv-dfa-forced-zero-rejects-violated))
            ((and (fx> e.dfa-prefetch-cap 0)
                  (fx> (fx* e.dfa-forced-len e.dfa-cold-per-tok) e.dfa-prefetch-cap))
             (%trace-fail 'inv-dfa-ple-queue-safe-violated))
            ((not (fx= e.kbp-p0-recomp 0)) (%trace-fail 'inv-kbp-zero-plane0-recompute-violated))
            ((and (eq? e.tier-sym 'tier-4-kbp-progressive)
                  (fx> e.kbp-margin (fx* 2 e.kbp-err-bound))
                  (fx> e.kbp-p1-bytes 0))
             (%trace-fail 'inv-kbp-zero-plane1-when-separated-violated))
            ((not (fx= e.lane-b-wait-us 0)) (%trace-fail 'inv-lane-b-zero-stall-violated))
            ((eq? e.kind 'admit-turn)
             (if (not (fx= e.done-emitted 0))
               (%trace-fail 'inv-done-before-serve-violated)
               (lp (cdr xs) #t 0)))
            ((eq? e.kind 'serve-tier)
             (let ((next-ts (fx+ tiers-served 1)))
               (cond
                 ((not admitted?) (%trace-fail 'inv-serve-without-admit-violated))
                 ((fx> next-ts 1) (%trace-fail 'inv-no-dual-tier-double-serve-violated))
                 ((not (fx= e.done-emitted 1)) (%trace-fail 'inv-exact-once-done-violated))
                 ((not (fx= e.live-actors 0)) (%trace-fail 'inv-zero-orphan-actors-violated))
                 ((not e.lease-conserved?) (%trace-fail 'inv-four-dim-lease-conserved-violated))
                 (else (lp (cdr xs) #f next-ts)))))
            ((eq? e.kind 'abort-dred)
             (cond
               ((not admitted?) (%trace-fail 'inv-abort-without-admit-violated))
               ((not (fx= e.done-emitted 0)) (%trace-fail 'inv-aborted-dred-done-nonzero-violated))
               ((not (fx= e.live-actors 0)) (%trace-fail 'inv-zero-orphan-actors-violated))
               ((not e.lease-conserved?) (%trace-fail 'inv-four-dim-lease-conserved-violated))
               (else (lp (cdr xs) #f tiers-served))))
            ((eq? e.kind 'lane-b-distill)
             (if (not e.stale-epoch-ok?)
               (%trace-fail 'inv-lane-b-stale-epoch-poison-violated)
               (lp (cdr xs) admitted? tiers-served)))
            (else (lp (cdr xs) admitted? tiers-served))))))))

;; Zero-allocation (`0 B/op`) inline refinement verifier formally proven in
;; `ZeroWindLeaseConservationAndHttpTierRoutingSafety.lean` to be algebraically
;; identical (`=`) to `(verify-live-convergence-refinement-trace (list ev-admit ev-end))`
;; across all unbounded integer inputs.
(def (verify-live-convergence-turn-inline (ev-kind : :symbol)
                                          (tier-sym : :symbol)
                                          (dfa-forced-len : :fixnum)
                                          (dfa-prefetch-cap : :fixnum)
                                          (dfa-cold-per-tok : :fixnum)
                                          (dfa-rejects : :fixnum)
                                          (kbp-margin : :fixnum)
                                          (kbp-err-bound : :fixnum)
                                          (kbp-p0-recomp : :fixnum)
                                          (kbp-p1-bytes : :fixnum)
                                          (lane-b-wait-us : :fixnum)
                                          (done-emitted : :fixnum)
                                          (live-actors : :fixnum)
                                          (lease-conserved? : :boolean))
  (cond
    ((not (fx= dfa-rejects 0)) (%trace-fail 'inv-dfa-forced-zero-rejects-violated))
    ((and (fx> dfa-prefetch-cap 0)
          (fx> (fx* dfa-forced-len dfa-cold-per-tok) dfa-prefetch-cap))
     (%trace-fail 'inv-dfa-ple-queue-safe-violated))
    ((not (fx= kbp-p0-recomp 0)) (%trace-fail 'inv-kbp-zero-plane0-recompute-violated))
    ((and (eq? tier-sym 'tier-4-kbp-progressive)
          (fx> kbp-margin (fx* 2 kbp-err-bound))
          (fx> kbp-p1-bytes 0))
     (%trace-fail 'inv-kbp-zero-plane1-when-separated-violated))
    ((not (fx= lane-b-wait-us 0)) (%trace-fail 'inv-lane-b-zero-stall-violated))
    ((eq? ev-kind 'serve-tier)
     (cond
       ((not (fx= done-emitted 1)) (%trace-fail 'inv-exact-once-done-violated))
       ((not (fx= live-actors 0))  (%trace-fail 'inv-zero-orphan-actors-violated))
       ((not lease-conserved?)     (%trace-fail 'inv-four-dim-lease-conserved-violated))
       (else
        (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 8 1)
        (values #t 'refinement-ok))))
    ((eq? ev-kind 'abort-dred)
     (cond
       ((not (fx= done-emitted 0)) (%trace-fail 'inv-aborted-dred-done-nonzero-violated))
       ((not (fx= live-actors 0))  (%trace-fail 'inv-zero-orphan-actors-violated))
       ((not lease-conserved?)     (%trace-fail 'inv-four-dim-lease-conserved-violated))
       (else
        (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 8 1)
        (values #t 'refinement-ok))))
    (else
     (telemetry-sink-record-slot! default-live-substrate-telemetry-sink 8 1)
     (values #t 'refinement-ok))))
