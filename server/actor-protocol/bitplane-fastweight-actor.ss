;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor
;;; Feature:   Native `:std/actor` Supervised Progressive Bit-Plane 0-ULP,
;;;            MoE Top-K Expert Interval Pruner, Local Depth Early-Exit &
;;;            Homoiconic Online Symbolic Fast-Weights Distillation Kernel
;;;            (`proto:/tao3k/kontinuum/bitplane-fastweight/v1`).
;;;
;;; Unites:
;;;   - Native `:std/actor` non-blocking `LocalActor` supervisor +
;;;     `with-actor-context` + `with-actor-nursery` zero-orphan supervision for
;;;     BOTH Lane-A decode actors AND Lane-B online symbolic distillation actors
;;;   - Compile-time certified algebraic effects (`with-full-wave-f-effects` +
;;;     `with-wave-f-certified-frame`) across ALL 4 KUse modes (`'tail-resumptive`,
;;;     `'abort-only`, linear CAS `park-effect-k!` coalescing LSB barrier, and
;;;     COW `'multi-shot` `clone-effect-k!` probationary distillation branch)
;;;   - Direct handoff of partial symbolic fast-weights (with residual holes)
;;;     into Wave E `mcone-hole-supervisor`
;;;   - Live Executable Quint Trace-Refinement verification on every turn!
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/hole-dag-effects
        :tao3k/kontinuum/server/continuation-plane/bitplane-fastweight-effects
        :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/mcone-hole-mop
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
        :tao3k/kontinuum/server/epistemic-plane/symbolic-fastweight-store
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor)

(export
  proto:/kontinuum-bitplane-fastweight
  (struct-out wave-f-kernel-supervisor)
  (struct-out wave-f-turn-request)
  start-wave-f-kernel-supervisor!
  stop-wave-f-kernel-supervisor!
  wave-f-kernel-supervisor-closed?
  wave-f-kernel-supervisor-stats
  wave-f-supervisor-distill-rule!
  wave-f-supervisor-distill-observation!
  execute-wave-f-distill-observation!
  wave-f-supervisor-match-fastweight
  wave-f-supervisor-trigger-dred-invalidation!
  wave-f-kernel-call
  execute-wave-f-turn-actor!
  serve-wave-f-turn-via-actor!
  default-wave-f-actor-telemetry-sink
  BitPlaneFastWeightActorCollector.
  wave-f-actor-telemetry-snapshot
  reset-wave-f-actor-telemetry!)

(def proto:/kontinuum-bitplane-fastweight "/tao3k/kontinuum/bitplane-fastweight/v1")

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=turns-completed         1=fastweight-full-hits    2=fastweight-mcone-hits
;;   3=progressive-turns       4=turns-aborted           5=dred-invalidations
;;   6=msb-skips-total         7=lsb-upgrades-total      8=moe-pruned-total
;;   9=local-exits-total      10=lane-b-distillations   11=refinement-ok
;;  12=refinement-fail
(def default-wave-f-actor-telemetry-sink
  (make-still-telemetry-sink
    16
    '(wave-f-actor-turns-completed
      wave-f-actor-fastweight-full-hits
      wave-f-actor-fastweight-mcone-hits
      wave-f-actor-progressive-turns
      wave-f-actor-turns-aborted
      wave-f-actor-dred-invalidations
      wave-f-actor-msb-skips-total
      wave-f-actor-lsb-upgrades-total
      wave-f-actor-moe-pruned-total
      wave-f-actor-local-exits-total
      wave-f-actor-lane-b-distillations
      wave-f-actor-refinement-ok
      wave-f-actor-refinement-fail)))

(.def (BitPlaneFastWeightActorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'wave-f-bitplane-fastweight-actor-telemetry
  implementation-name: 'still-slab-backed-wave-f-actor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-wave-f-actor-telemetry-sink)

(def (reset-wave-f-actor-telemetry!) => :void
  (telemetry-sink-reset! default-wave-f-actor-telemetry-sink)
  (void))

(def (wave-f-actor-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-wave-f-actor-telemetry-sink idx))) s))))
    `((turns-completed . ,(rd 0)) (fastweight-full-hits . ,(rd 1)) (fastweight-mcone-hits . ,(rd 2))
      (progressive-turns . ,(rd 3)) (turns-aborted . ,(rd 4)) (dred-invalidations . ,(rd 5))
      (msb-skips-total . ,(rd 6)) (lsb-upgrades-total . ,(rd 7)) (moe-pruned-total . ,(rd 8))
      (local-exits-total . ,(rd 9)) (lane-b-distillations . ,(rd 10))
      (refinement-ok . ,(rd 11)) (refinement-fail . ,(rd 12)))))

;; ============================================================================
;; 2. Supervisor & Turn Request Typed Structs
;; ============================================================================

(defstruct wave-f-kernel-supervisor
  ((peer                 : :t)       ;; LocalActor Peer
   (thread               : :t)
   (fw-store-iface       : :t)       ;; SymbolicFastWeightStoreIface
   (fw-store-raw         : live-symbolic-fastweight-store)
   (moe-pruner-iface     : :t)       ;; MoEIntervalPrunerIface
   (lease-ledger-iface   : :t)       ;; LeaseLedgerIface
   (lease-ledger-raw     : resource-lease-ledger)
   (backbone             : epistemic-execution-backbone)
   (cont-registry        : :t)       ;; parked-continuation-registry (44-bit QSBR)
   (mcone-sup            : mcone-hole-supervisor)
   (owns-mcone-sup?      : :boolean)
   (dred-epoch-box       : :t)       ;; atomic-fxbox
   (inv-cone-box         : :t)       ;; atomic-fxbox
   (active-coalescers-mu : :t)
   (active-coalescers-b  : :t)       ;; box of list of lsb-plane-coalescer
   (obs-mu               : :t)
   (obs-box              : :t)       ;; box of list of #(regime prompt output)
   (turns-box            : :t)       ;; atomic-fxbox
   (closed-box           : :t))      ;; atomic-fxbox (0=open, 1=closed)
  final: #t)

(defstruct wave-f-turn-request
  ((req-id               : :string)
   (model-name           : :string)
   (is-chat?             : :boolean)
   (prompt-str           : :string)
   (regime-sym           : :symbol)
   (slot-count           : :fixnum)
   (total-experts        : :fixnum)
   (visited-experts      : :fixnum)
   (moe-rem-bound        : :fixnum)
   (candidate-exit-layer : :fixnum)
   (local-rem-bound      : :fixnum)
   (emitter              : :t)        ;; SpanEmitterIface
   (bitplane-decoder     : :t)        ;; ProgressiveBitPlaneIface
   (batched-actuator     : :t)        ;; #f or BatchedWaveActuatorIface (for partial fast-weight -> M-Cone!)
   (decode-piece-fn      : :procedure)
   (lease-vec-4d         : :s64vector)
   (distill-candidate    : :t)        ;; #f or #(rule proposer-id endorser-id root-valid?)
   (pre-lsb-hook         : :t))       ;; #f or (coalescer) -> void (adversarial DRED mid-park hook!)
  final: #t)

;; ============================================================================
;; 3. Coalescer Tracking Helpers (Instant Mid-Park DRED Invalidation)
;; ============================================================================

(def (%register-lsb-coalescer! (sup : wave-f-kernel-supervisor)
                               (c : lsb-plane-coalescer)) => :void
  (using (sp sup :- wave-f-kernel-supervisor)
    (with-owned-mutex-wait sp.active-coalescers-mu
      (set-box! sp.active-coalescers-b (cons c (unbox sp.active-coalescers-b)))))
  (void))

(def (%unregister-lsb-coalescer! (sup : wave-f-kernel-supervisor)
                                 (c : lsb-plane-coalescer)) => :void
  (using (sp sup :- wave-f-kernel-supervisor)
    (with-owned-mutex-wait sp.active-coalescers-mu
      (set-box! sp.active-coalescers-b
                (let lp ((xs (unbox sp.active-coalescers-b)) (acc '()))
                  (cond
                    ((null? xs) (reverse acc))
                    ((eq? (car xs) c) (lp (cdr xs) acc))
                    (else (lp (cdr xs) (cons (car xs) acc))))))))
  (void))

(def (%prompt-hash-fx (s : :string)) => :fixnum
  (let ((n (string-length s)))
    (:- (let lp ((i 0) (h 5381))
          (if (fx>= i n)
            (fxand h #x1FFFFFFF)
            (lp (fx+ i 1)
                (fxand (fx+ (fx* h 33) (char->integer (string-ref s i)))
                       #x1FFFFFFF))))
        :fixnum)))

;; ============================================================================
;; 4. Lane-B Supervised Distillation Nursery (`with-actor-nursery`)
;; ============================================================================

(def (%take-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((cur xs) (k n) (acc '()))
    (if (or (null? cur) (fx<= k 0))
      (reverse acc)
      (lp (cdr cur) (fx- k 1) (cons (car cur) acc)))))

(def (%run-lane-b-distill-rule! (sup : wave-f-kernel-supervisor)
                                (rule : symbolic-fast-weight-rule)
                                (proposer-id : :fixnum)
                                (endorser-id : :fixnum)
                                (root-valid? : :boolean))
  (using (sp sup :- wave-f-kernel-supervisor)
    (let ((res-box (box (cons #f 'uninitialized))))
      (with-actor-nursery
        (lambda (nursery)
          (nursery-spawn-actor/name
            nursery 'wave-f-lane-b-distiller
            (lambda ()
              (let ((out (with-catch
                           (lambda (_e) (cons #f 'distill-error))
                           (lambda ()
                             (using (fw sp.fw-store-iface :- SymbolicFastWeightStoreIface)
                               (fw.distill-rule! rule proposer-id endorser-id root-valid?))))))
                (set-box! res-box out))))))
      (let ((r (unbox res-box)))
        (when (and (pair? r) (car r))
          (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 10 1))
        r))))

(def (%run-lane-b-distill-observation! (sup : wave-f-kernel-supervisor)
                                       (regime-sym : :symbol)
                                       (prompt-str : :string)
                                       (output-str : :string)
                                       (cone-mask : :fixnum)
                                       (proposer-id : :fixnum)
                                       (endorser-id : :fixnum))
  (using (sp sup :- wave-f-kernel-supervisor)
    (let ((prior #f))
      (with-owned-mutex-wait sp.obs-mu
        (let ((cur (unbox sp.obs-box)))
          (let lp ((xs cur))
            (when (pair? xs)
              (let ((v (:- (car xs) :vector)))
                (if (and (eq? (vector-ref v 0) regime-sym)
                         (not (string=? (:- (vector-ref v 1) :string) prompt-str)))
                  (set! prior v)
                  (lp (cdr xs))))))
          (set-box! sp.obs-box
                    (%take-n (cons (vector regime-sym prompt-str output-str) cur) 16))))
      (if (not prior)
        (cons #f 'buffered-first-observation)
        (let* ((p1 (:- (vector-ref prior 1) :string))
               (o1 (:- (vector-ref prior 2) :string))
               (ep (atomic-fxbox-ref sp.dred-epoch-box (memory-order acquire)))
               (rid (string-append "fw-" (symbol->string regime-sym) "-"
                                   (number->string (%prompt-hash-fx prompt-str))))
               (cand (anti-unify-prompt-pair
                       rid regime-sym p1 o1 prompt-str output-str -1 ep cone-mask)))
          (if (not cand)
            (cons #f 'no-isomorphic-anti-unification)
            (%run-lane-b-distill-rule! sup (:- cand symbolic-fast-weight-rule)
                                       proposer-id endorser-id #t)))))))

;; ============================================================================
;; 5. Lane-A Progressive Bit-Plane + MoE + Local-Exit + Fast-Weight Turn Actor
;; ============================================================================

(def (%run-progressive-slot-worker! (tr : wave-f-turn-request)
                                    (dec : ProgressiveBitPlaneIface)
                                    (coalescer : lsb-plane-coalescer)
                                    (idx : :fixnum) (phash : :fixnum) (cur-ep : :fixnum)
                                    (slot-outs : :vector)
                                    msb-skips-b lsb-upgs-b moe-pruned-b min-exit-b
                                    dram-read-b dram-saved-b aborted-b) => :void
  (using (req tr :- wave-f-turn-request)
    (let* ((probe (using (d dec :- ProgressiveBitPlaneIface)
                    (d.eval-msb-plane! req.req-id idx phash)))
           (t1    (msb-plane-probe-top-logit probe))
           (t2    (msb-plane-probe-runner-logit probe))
           (moe-d (perform-prune-moe-experts!
                    req.total-experts req.visited-experts t1 t2 req.moe-rem-bound))
           (ex-d  (perform-check-local-exit!
                    req.candidate-exit-layer t1 t2 req.local-rem-bound))
           (prec  (perform-certify-msb-interval! probe req.regime-sym)))
      (when (admit-moe-expert-prune?-fast BitPlaneFastWeightEngine. ProgressiveColdRegime. moe-d)
        (atomic-fxbox-fetch-add! moe-pruned-b (moe-prune-decision-pruned-experts moe-d)
                                 (memory-order relaxed)))
      (when (local-depth-exit-decision-exited? ex-d)
        (let ((el (local-depth-exit-decision-exit-layer ex-d)))
          (when (fx< el (atomic-fxbox-ref min-exit-b (memory-order acquire)))
            (atomic-fxbox-set! min-exit-b el (memory-order release)))))
      (atomic-fxbox-fetch-add! dram-read-b (msb-plane-probe-msb-bytes probe) (memory-order relaxed))
      (if (eq? prec 'msb-only)
        (begin
          (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 0 1)
          (atomic-fxbox-fetch-add! msb-skips-b 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! dram-saved-b (msb-plane-probe-lsb-bytes probe) (memory-order relaxed))
          (lsb-coalescer-retire-slot! coalescer)
          (vector-set! slot-outs idx (msb-plane-probe-partial-text probe)))
        (begin
          (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 1 1)
          (let ((lres (perform-lazy-load-lsb-plane! req.req-id idx probe cur-ep)))
            (if (eq? (lsb-upgrade-result-status lres) 'ok)
              (begin
                (atomic-fxbox-fetch-add! lsb-upgs-b 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! dram-read-b (lsb-upgrade-result-lsb-bytes-read lres)
                                         (memory-order relaxed))
                (vector-set! slot-outs idx (lsb-upgrade-result-final-text lres)))
              (atomic-fxbox-set! aborted-b 1 (memory-order release)))))))))

(def (%finalize-wave-f-receipt! (trace-rec : wave-f-trace-recorder)
                                (total-l : :fixnum) (min-rec : :fixnum)
                                (ev-kind : :symbol) (req-id : :string) (status : :symbol)
                                (abort-reason : :symbol) (out-txt : :string) (ntoks : :fixnum)
                                (gpu-waves : :fixnum) (msb-skips : :fixnum) (lsb-upgs : :fixnum)
                                (moe-pr : :fixnum) (exit-l : :fixnum) (d-read : :fixnum)
                                (d-saved : :fixnum) (fw-hit? : :boolean) (fw-rid : :string)
                                (distilled? : :boolean) (stale-rejs : :fixnum)
                                (done? : :boolean) (lc? : :boolean)) => wave-f-turn-receipt
  (record-wave-f-trace-event!
    trace-rec
    (make-wave-f-trace-event
      ev-kind 0 0 lsb-upgs 0 moe-pr exit-l min-rec 0 gpu-waves 0 0 0 0
      (if done? 1 0) 0 lc? #t))
  (let-values (((ref-ok? viols) (verify-wave-f-refinement-trace trace-rec total-l)))
    (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink (if ref-ok? 11 12) 1)
    (make-wave-f-turn-receipt
      req-id status abort-reason out-txt ntoks gpu-waves msb-skips lsb-upgs 0
      moe-pr exit-l d-read d-saved fw-hit? fw-rid distilled? stale-rejs done? lc? ref-ok? viols)))

(def (execute-wave-f-turn-actor! (sup : wave-f-kernel-supervisor)
                                 (treq : wave-f-turn-request)) => wave-f-turn-receipt
  (using ((sp sup :- wave-f-kernel-supervisor)
          (tr treq :- wave-f-turn-request))
    (atomic-fxbox-fetch-add! sp.turns-box 1 (memory-order relaxed))
    (let* ((trace-rec (make-wave-f-trace-recorder-empty))
           (mcde      (fastweight-store-mcde sp.fw-store-raw))
           (total-l   (mcde-total-layers mcde))
           (min-rec   (mcde-min-rec-layer mcde))
           (cur-ep    (atomic-fxbox-ref sp.dred-epoch-box (memory-order acquire)))
           (inv-cone  (atomic-fxbox-ref sp.inv-cone-box (memory-order acquire)))
           (em        (:- tr.emitter SpanEmitterIface))
           (dec       (:- tr.bitplane-decoder ProgressiveBitPlaneIface))
           (pruner    (:- sp.moe-pruner-iface MoEIntervalPrunerIface))
           (fw-iface  (:- sp.fw-store-iface SymbolicFastWeightStoreIface))
           (lg        (:- sp.lease-ledger-iface LeaseLedgerIface))
           (on-probe-fw
            (lambda ((req : ef-probe-fastweight-req))
              (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                (fw.match-prompt
                  (ef-probe-fastweight-req-prompt-str req)
                  (ef-probe-fastweight-req-regime-sym req)
                  (ef-probe-fastweight-req-cur-epoch req)
                  (ef-probe-fastweight-req-inv-cone-mask req)))))
           (on-msb-check
            (lambda ((req : ef-msb-interval-req))
              (select-bitplane-precision-fast
                BitPlaneFastWeightEngine.
                ProgressiveColdRegime.
                (ef-msb-interval-req-probe req))))
           (on-moe-prune
            (lambda ((req : ef-moe-prune-req))
              (using (mp pruner :- MoEIntervalPrunerIface)
                (mp.prune-experts-interval
                  (ef-moe-prune-req-total-experts req)
                  (ef-moe-prune-req-visited-experts req)
                  (ef-moe-prune-req-partial-top req)
                  (ef-moe-prune-req-partial-runner req)
                  (ef-moe-prune-req-rem-bound req)))))
           (on-local-exit
            (lambda ((req : ef-local-exit-req))
              (certify-local-interval-depth-exit
                mcde
                (ef-local-exit-req-exit-layer req)
                (ef-local-exit-req-z1 req)
                (ef-local-exit-req-z2 req)
                (ef-local-exit-req-local-rem-bound req))))
           (on-abort
            (lambda ((req : ef-abort-wave-f-req))
              (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 4 1)
              (%finalize-wave-f-receipt!
                trace-rec total-l min-rec 'aborted tr.req-id 'aborted-error
                (ef-abort-wave-f-req-reason req) "" 0 0 0 0 0 total-l 0 0
                #f "" #f 0 #f (lease-ledger-conserved-fast? sp.lease-ledger-raw))))
           (on-spec-distill
            (lambda ((req : ef-distill-spec-req) (k : effect-continuation) (k-clone : effect-continuation))
              ;; COW multi-shot `clone-effect-k!` probationary distillation race inside
              ;; a supervised nested `with-actor-nursery`!
              (let ((b1-box (box #f))
                    (b2-box (box #f)))
                (with-actor-nursery
                  (lambda (nursery)
                    (nursery-spawn-actor/name
                      nursery 'wave-f-spec-distill-primary
                      (lambda ()
                        (let ((r (%run-lane-b-distill-rule!
                                   sup
                                   (ef-distill-spec-req-rule req)
                                   (ef-distill-spec-req-proposer-id req)
                                   (ef-distill-spec-req-endorser-id req)
                                   (ef-distill-spec-req-root-valid? req))))
                          (set-box! b1-box (and (pair? r) (car r))))))
                    (nursery-spawn-actor/name
                      nursery 'wave-f-spec-distill-shadow
                      (lambda ()
                        (set-box! b2-box (sev-refines-root-all-fast?
                                           (fastweight-store-sev sp.fw-store-raw)))))))
                (let ((ok? (and (unbox b1-box) (unbox b2-box))))
                  (abort-effect-k! k-clone)
                  (resume-effect-k! k ok?)))))
           (noop-lazy-lsb
            (lambda ((req : ef-lazy-lsb-req) (k : effect-continuation))
              (resume-effect-k!
                k (make-lsb-upgrade-result
                    (ef-lazy-lsb-req-req-id req)
                    (ef-lazy-lsb-req-step-idx req)
                    (msb-plane-probe-top-tok (ef-lazy-lsb-req-probe req))
                    0 0 "" 0 'aborted-error)))))
      (with-wave-f-certified-frame
        (lambda ()
          (with-full-wave-f-effects
            on-probe-fw on-msb-check on-moe-prune on-local-exit
            on-abort noop-lazy-lsb on-spec-distill
            (lambda ()
              ;; Step 1: Zero-capture `'tail-resumptive` Online Symbolic Fast-Weight Probe!
              (let ((fw-hit (perform-probe-fast-weight!
                              tr.prompt-str tr.regime-sym cur-ep inv-cone)))
                (cond
                  ;; 1A. Complete symbolic fast-weight hit (0 residual holes -> 0 GPU waves!)
                  ((and (fastweight-match-result? fw-hit)
                        (fx= (fastweight-match-result-residual-holes fw-hit) 0))
                   (let* ((m    (:- fw-hit fastweight-match-result))
                          (txt  (fastweight-match-result-instantiated-text m))
                          (rid  (symbolic-fast-weight-rule-rule-id
                                  (fastweight-match-result-rule m)))
                          (ntok (fxmax 1 (fxquotient (string-length txt) 4))))
                     (using (e em :- SpanEmitterIface)
                       (when (fx> (string-length txt) 0)
                         (e.emit-delta! tr.req-id tr.model-name tr.is-chat? txt))
                       (e.emit-final! tr.req-id tr.model-name tr.is-chat? "stop" #f #f)
                       (e.emit-done!))
                     (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 0 1)
                     (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 1 1)
                     (%finalize-wave-f-receipt!
                       trace-rec total-l min-rec 'done tr.req-id 'ok-fastweight 'none
                       txt ntok 0 0 0 0 total-l 0 0 #t rid #f 0 #t
                       (lease-ledger-conserved-fast? sp.lease-ledger-raw))))

                  ;; 1B. Partial symbolic fast-weight hit (residual holes -> Wave E M-Cone!)
                  ((and (fastweight-match-result? fw-hit)
                        (fx> (fastweight-match-result-residual-holes fw-hit) 0)
                        tr.batched-actuator)
                   (let* ((m    (:- fw-hit fastweight-match-result))
                          (tpl  (fastweight-match-result-instantiated-text m))
                          (rid  (symbolic-fast-weight-rule-rule-id
                                  (fastweight-match-result-rule m)))
                          (dag  (parse-template-into-hole-dag tpl tr.regime-sym cur-ep (fxmax 1 tr.slot-count)))
                          (mreq (make-mcone-turn-request
                                  tr.req-id tr.model-name tr.is-chat? dag
                                  MConeCodingEditRegime. tr.emitter tr.batched-actuator
                                  (make-msb-bitplane-interval-oracle-iface)
                                  tr.decode-piece-fn '(-1) tr.lease-vec-4d 4096 #f #f #f))
                          (mrec (execute-mcone-turn-actor! sp.mcone-sup mreq))
                          (ok?  (or (eq? (mcone-turn-receipt-status mrec) 'ok)
                                    (eq? (mcone-turn-receipt-status mrec) 'pure-skeleton))))
                     (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 0 1)
                     (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 2 1)
                     (%finalize-wave-f-receipt!
                       trace-rec total-l min-rec (if ok? 'done 'aborted) tr.req-id
                       (if ok? 'ok-fastweight-mcone 'aborted-error)
                       (mcone-turn-receipt-finish-reason mrec)
                       (mcone-turn-receipt-output-text mrec)
                       (mcone-turn-receipt-total-tokens mrec)
                       (mcone-turn-receipt-gpu-waves mrec)
                       0 0 0 total-l
                       (:- (mcone-turn-receipt-dram-bytes-read mrec) :fixnum)
                       (:- (mcone-turn-receipt-dram-bytes-saved mrec) :fixnum)
                       #t rid #f 0
                       (fx= (mcone-turn-receipt-done-emitted-count mrec) 1)
                       (lease-ledger-conserved-fast? sp.lease-ledger-raw))))

                  ;; 2. Cold-Novelty Progressive Multi-Plane + MoE Pruning + Local Depth-Exit
                  (else
                   (let* ((nslots (fxmax 1 tr.slot-count))
                          (phash  (%prompt-hash-fx tr.prompt-str))
                          (ldec   (using (l lg :- LeaseLedgerIface)
                                    (l.acquire! tr.req-id tr.lease-vec-4d #f '()))))
                     (if (not (lease-decision-admitted? ldec))
                       (perform-abort-wave-f-turn! 'lease-saturated "4D Std.Lease saturated")
                       (let ((lh (lease-decision-handle ldec))
                             (prog-out #f))
                         (set! prog-out
                               (unwind-protect
                                 (let* ((pf-hook
                                         (and (procedure? tr.pre-lsb-hook)
                                              (lambda (parked-slots)
                                                (for-each
                                                  (lambda (sl)
                                                    (invalidate-effect-k!
                                                      (:- (lsb-parked-slot-k (:- sl lsb-parked-slot))
                                                          effect-continuation)))
                                                  parked-slots)
                                                ((:- tr.pre-lsb-hook :procedure) parked-slots))))
                                        (coalescer (make-lsb-plane-coalescer-barrier dec nslots pf-hook))
                                        (slot-outs (make-vector nslots #f))
                                        (msb-skips-b   (make-atomic-fxbox 0))
                                        (lsb-upgs-b    (make-atomic-fxbox 0))
                                        (moe-pruned-b  (make-atomic-fxbox 0))
                                        (min-exit-b    (make-atomic-fxbox total-l))
                                        (dram-read-b   (make-atomic-fxbox 0))
                                        (dram-saved-b  (make-atomic-fxbox 0))
                                        (aborted-b     (make-atomic-fxbox 0))
                                        (on-slot-lsb
                                         (lambda ((lreq : ef-lazy-lsb-req) (ek : effect-continuation))
                                           (park-effect-k!
                                             sp.cont-registry ek
                                             (list 'wave-f-lsb (ef-lazy-lsb-req-step-idx lreq))
                                             0 3 -1 #f #t)
                                           (let ((lres (lsb-coalescer-submit-parked! coalescer lreq ek)))
                                             (if (eq? (lsb-upgrade-result-status lres) 'ok)
                                               (let ((r (resume-effect-k! ek lres)))
                                                 (if (lsb-upgrade-result? r) r
                                                   (begin (abort-effect-k! ek) (atomic-fxbox-set! aborted-b 1 (memory-order release))
                                                     (make-lsb-upgrade-result (ef-lazy-lsb-req-req-id lreq) (ef-lazy-lsb-req-step-idx lreq) 0 0 0 "" 0 'aborted-dred))))
                                               (begin
                                                 (invalidate-effect-k! ek) (resume-effect-k! ek lres) (abort-effect-k! ek)
                                                 (atomic-fxbox-set! aborted-b 1 (memory-order release)) lres))))))
                                   (%register-lsb-coalescer! sp coalescer)
                                   (unwind-protect
                                     (with-actor-nursery
                                       (lambda (nursery)
                                         (let spawn-lp ((i 0))
                                           (when (fx< i nslots)
                                             (let ((idx i))
                                               (nursery-spawn-actor/name
                                                 nursery (list 'wave-f-slot idx)
                                                 (lambda ()
                                                   (with-catch
                                                     (lambda (_e)
                                                       (atomic-fxbox-set! aborted-b 1 (memory-order release))
                                                       (lsb-coalescer-retire-slot! coalescer))
                                                     (lambda ()
                                                       (with-full-wave-f-effects
                                                         on-probe-fw on-msb-check on-moe-prune on-local-exit
                                                         (lambda (_ar)
                                                           (atomic-fxbox-set! aborted-b 1 (memory-order release))
                                                           (lsb-coalescer-retire-slot! coalescer)
                                                           #f)
                                                         on-slot-lsb on-spec-distill
                                                         (lambda ()
                                                           (%run-progressive-slot-worker!
                                                             tr dec coalescer idx phash cur-ep
                                                             slot-outs msb-skips-b lsb-upgs-b
                                                             moe-pruned-b min-exit-b
                                                             dram-read-b dram-saved-b aborted-b))))))))
                                             (spawn-lp (fx+ i 1))))))
                                     (%unregister-lsb-coalescer! sp coalescer))
                                   (using (l lg :- LeaseLedgerIface)
                                     (l.release! lh))
                                   (set! lh #f)
                                   (let* ((cstats     (lsb-coalescer-stats coalescer))
                                          (stale-rejs (cdr (assq 'lsb-stale-rejects cstats)))
                                          (lsb-waves  (cdr (assq 'lsb-waves-coalesced cstats)))
                                          (aborted?   (or (fx> (atomic-fxbox-ref aborted-b (memory-order acquire)) 0)
                                                          (fx> stale-rejs 0)))
                                          (msb-skips  (atomic-fxbox-ref msb-skips-b (memory-order acquire)))
                                          (lsb-upgs   (atomic-fxbox-ref lsb-upgs-b (memory-order acquire)))
                                          (moe-pr     (atomic-fxbox-ref moe-pruned-b (memory-order acquire)))
                                          (exit-l     (atomic-fxbox-ref min-exit-b (memory-order acquire)))
                                          (d-read     (atomic-fxbox-ref dram-read-b (memory-order acquire)))
                                          (d-saved    (atomic-fxbox-ref dram-saved-b (memory-order acquire))))
                                     (vector aborted? stale-rejs lsb-waves msb-skips lsb-upgs
                                             moe-pr exit-l d-read d-saved slot-outs)))
                                 (when lh
                                   (using (l lg :- LeaseLedgerIface)
                                     (l.release! lh)))))
                         (let* ((pv         (:- prog-out :vector))
                                (aborted?   (and (vector-ref pv 0) #t))
                                (stale-rejs (:- (vector-ref pv 1) :fixnum)) (lsb-waves (:- (vector-ref pv 2) :fixnum))
                                (msb-skips  (:- (vector-ref pv 3) :fixnum)) (lsb-upgs  (:- (vector-ref pv 4) :fixnum))
                                (moe-pr     (:- (vector-ref pv 5) :fixnum)) (exit-l    (:- (vector-ref pv 6) :fixnum))
                                (d-read     (:- (vector-ref pv 7) :fixnum)) (d-saved   (:- (vector-ref pv 8) :fixnum))
                                (slot-outs  (:- (vector-ref pv 9) :vector))
                                (lc?        (lease-ledger-conserved-fast? sp.lease-ledger-raw)))
                           (if aborted?
                             (begin
                               (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 4 1)
                               (%finalize-wave-f-receipt!
                                 trace-rec total-l min-rec 'aborted tr.req-id
                                 'aborted-dred 'dred-lsb-invalidated "" 0
                                 (if (fx> lsb-waves 0) lsb-waves 0)
                                 msb-skips lsb-upgs moe-pr exit-l d-read d-saved
                                 #f "" #f stale-rejs #f lc?))
                             (let* ((pieces (let lp ((i 0) (acc '()))
                                              (if (fx>= i nslots) (reverse acc)
                                                (let ((s (vector-ref slot-outs i)))
                                                  (lp (fx+ i 1) (if (string? s) (cons s acc) acc))))))
                                    (merged (apply string-append pieces))
                                    (distilled?
                                     (and (vector? tr.distill-candidate)
                                          (let ((dv (:- tr.distill-candidate :vector)))
                                            (and (perform-speculate-fastweight-distill!
                                                   (:- (vector-ref dv 0) symbolic-fast-weight-rule)
                                                   (:- (vector-ref dv 1) :fixnum)
                                                   (:- (vector-ref dv 2) :fixnum)
                                                   (and (vector-ref dv 3) #t))
                                                 #t)))))
                               (using (e em :- SpanEmitterIface)
                                 (when (fx> (string-length merged) 0)
                                   (e.emit-delta! tr.req-id tr.model-name tr.is-chat? merged))
                                 (e.emit-final! tr.req-id tr.model-name tr.is-chat? "stop" #f #f)
                                 (e.emit-done!))
                               (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 0 1)
                               (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 3 1)
                               (when (fx> msb-skips 0) (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 6 msb-skips))
                               (when (fx> lsb-upgs 0) (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 7 lsb-upgs))
                               (when (fx> moe-pr 0) (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 8 moe-pr))
                               (when (fx< exit-l total-l) (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 9 1))
                               (%finalize-wave-f-receipt!
                                 trace-rec total-l min-rec 'done tr.req-id 'ok-progressive 'none
                                 merged nslots (fx+ 1 lsb-waves) msb-skips lsb-upgs moe-pr exit-l
                                 d-read d-saved #f "" distilled? stale-rejs #t lc?)))))))))))))))))

;; ============================================================================
;; 6. Native `:std/actor` Supervisor Lifecycle & RPC Entrypoints
;; ============================================================================

(def (start-wave-f-kernel-supervisor! (backbone :? epistemic-execution-backbone := #f)
                                      (mcone-sup :? mcone-hole-supervisor := #f)
                                      (lease-totals : :list := '(65536 65536 4096 1024)))
  => wave-f-kernel-supervisor
  (let-values (((fw-iface fw-raw) (make-live-symbolic-fastweight-store-iface)))
    (let* ((bb      (or backbone (epistemic-backbone-create)))
           (creg    (make-parked-continuation-registry))
           (ms      (or mcone-sup (start-mcone-hole-supervisor! backbone: bb)))
           (owns-m? (not mcone-sup))
           (ledger  (make-lease-ledger lease-totals LeasePolicyBase. #f 'wave-f-lease-ledger))
           (lg-if   (cast LeaseLedgerIface ledger))
           (pruner  (make-interval-moe-pruner-iface))
           (dep-b   (make-atomic-fxbox 1))
           (icm-b   (make-atomic-fxbox 0))
           (ac-mu   (make-mutex 'wave-f-active-coalescers))
           (ac-b    (box '()))
           (obs-mu  (make-mutex 'wave-f-obs))
           (obs-b   (box '()))
           (turns-b (make-atomic-fxbox 0))
           (cls-b   (make-atomic-fxbox 0))
           (sup-box (box #f))
           (ready-c (make-completion 'wave-f-sup-ready))
           (th
            (spawn/name 'kontinuum-wave-f-supervisor
              (lambda ()
                (completion-try-post! ready-c #t)
                (let loop ()
                  (<- protocol: proto:/kontinuum-bitplane-fastweight
                      (['serve-turn treq]
                       (let ((in-env @envelope)
                             (sp     (:- (unbox sup-box) wave-f-kernel-supervisor)))
                         (spawn/name 'wave-f-turn-worker
                           (lambda ()
                             (let ((ans (with-catch
                                          (lambda (e) (list 'error (error-message e)))
                                          (lambda ()
                                            (execute-wave-f-turn-actor!
                                              sp (:- treq wave-f-turn-request))))))
                               (send-reply! ans in-env)))))
                       (loop))
                      (['distill-rule rule proposer endorser root-valid?]
                       (let ((in-env @envelope)
                             (sp     (:- (unbox sup-box) wave-f-kernel-supervisor)))
                         (spawn/name 'wave-f-distill-rule-worker
                           (lambda ()
                             (let ((ans (with-catch
                                          (lambda (_e) (cons #f 'distill-error))
                                          (lambda ()
                                            (%run-lane-b-distill-rule!
                                              sp (:- rule symbolic-fast-weight-rule)
                                              (:- proposer :fixnum)
                                              (:- endorser :fixnum)
                                              (and root-valid? #t))))))
                               (send-reply! ans in-env)))))
                       (loop))
                      (['distill-observation reg prompt out cmask prop endr]
                       (let ((in-env @envelope)
                             (sp     (:- (unbox sup-box) wave-f-kernel-supervisor)))
                         (spawn/name 'wave-f-distill-obs-worker
                           (lambda ()
                             (let ((ans (with-catch
                                          (lambda (_e) (cons #f 'distill-error))
                                          (lambda ()
                                            (%run-lane-b-distill-observation!
                                              sp (:- reg :symbol)
                                              (:- prompt :string)
                                              (:- out :string)
                                              (:- cmask :fixnum)
                                              (:- prop :fixnum)
                                              (:- endr :fixnum))))))
                               (send-reply! ans in-env)))))
                       (loop))
                      (['trigger-dred cone-mask]
                       (let* ((new-ep (fx+ (atomic-fxbox-fetch-add! dep-b 1 (memory-order acquire-release)) 1))
                              (cm     (:- cone-mask :fixnum))
                              (prev-m (atomic-fxbox-ref icm-b (memory-order acquire))))
                         (atomic-fxbox-set! icm-b (fxior prev-m cm) (memory-order release))
                         (epistemic-backbone-on-supersession! bb)
                         (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                           (fw.invalidate-cone! new-ep cm))
                         (let ((cs (with-owned-mutex-wait ac-mu (unbox ac-b))))
                           (let ((aborted-n 0))
                             (for-each
                               (lambda (c)
                                 (set! aborted-n
                                       (fx+ aborted-n
                                            (lsb-coalescer-abort-all! (:- c lsb-plane-coalescer)))))
                               cs)
                             (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 5 1)
                             (--> (cons new-ep aborted-n))))
                         (loop)))
                      (['stats]
                       (let ((rc (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                                   (fw.rule-count))))
                         (--> `((dred-epoch       . ,(atomic-fxbox-ref dep-b (memory-order acquire)))
                                (inv-cone-mask    . ,(atomic-fxbox-ref icm-b (memory-order acquire)))
                                (fastweight-rules . ,rc)
                                (turns-processed  . ,(atomic-fxbox-ref turns-b (memory-order acquire)))
                                (lease-conserved? . ,(lease-ledger-conserved? ledger)))))
                       (loop))
                      (['shutdown]
                       (atomic-fxbox-set! cls-b 1 (memory-order release))
                       (--> 'shutdown-ok)))))))
           (peer (LocalActor th))
           (sup  (make-wave-f-kernel-supervisor
                   peer th fw-iface fw-raw pruner lg-if ledger bb creg ms owns-m?
                   dep-b icm-b ac-mu ac-b obs-mu obs-b turns-b cls-b)))
      (set-box! sup-box sup)
      (completion-wait! ready-c)
      sup)))

(def (wave-f-kernel-supervisor-closed? (sup : wave-f-kernel-supervisor)) => :boolean
  (fx= (atomic-fxbox-ref (wave-f-kernel-supervisor-closed-box sup) (memory-order acquire)) 1))

(def (wave-f-kernel-call (sup : wave-f-kernel-supervisor) msg (timeout-s : :real := 15.0))
  (actor-call (:- (wave-f-kernel-supervisor-peer sup) Peer)
              msg proto:/kontinuum-bitplane-fastweight
              timeout: timeout-s))

(def (stop-wave-f-kernel-supervisor! (sup : wave-f-kernel-supervisor)) => :void
  (unless (wave-f-kernel-supervisor-closed? sup)
    (with-catch (lambda (_e) (void))
                (lambda () (wave-f-kernel-call sup ['shutdown] 5.0)))
    (atomic-fxbox-set! (wave-f-kernel-supervisor-closed-box sup) 1 (memory-order release))
    (lease-ledger-close! (wave-f-kernel-supervisor-lease-ledger-raw sup))
    (when (wave-f-kernel-supervisor-owns-mcone-sup? sup)
      (stop-mcone-hole-supervisor! (wave-f-kernel-supervisor-mcone-sup sup))))
  (void))

(def (wave-f-kernel-supervisor-stats (sup : wave-f-kernel-supervisor)) => :list
  (:- (wave-f-kernel-call sup ['stats] 5.0) :list))

(def (wave-f-supervisor-distill-rule! (sup : wave-f-kernel-supervisor)
                                      (rule : symbolic-fast-weight-rule)
                                      (proposer-id : :fixnum) (endorser-id : :fixnum)
                                      (root-valid? : :boolean := #t))
  (wave-f-kernel-call sup ['distill-rule rule proposer-id endorser-id root-valid?] 10.0))

(def (execute-wave-f-distill-observation! (sup : wave-f-kernel-supervisor)
                                          (regime-sym : :symbol) (prompt-str : :string)
                                          (output-str : :string) (cone-mask : :fixnum := 1)
                                          (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (if (wave-f-kernel-supervisor-closed? sup)
    (cons #f 'supervisor-closed)
    (%run-lane-b-distill-observation! sup regime-sym prompt-str output-str cone-mask proposer-id endorser-id)))

(def (wave-f-supervisor-distill-observation! (sup : wave-f-kernel-supervisor)
                                             (regime-sym : :symbol) (prompt-str : :string)
                                             (output-str : :string) (cone-mask : :fixnum := 1)
                                             (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (wave-f-kernel-call sup ['distill-observation regime-sym prompt-str output-str cone-mask proposer-id endorser-id] 10.0))

(def (wave-f-supervisor-match-fastweight (sup : wave-f-kernel-supervisor)
                                         (prompt-str : :string) (regime-sym : :symbol := 'any))
  (using (sp sup :- wave-f-kernel-supervisor)
    (let ((ep  (atomic-fxbox-ref sp.dred-epoch-box (memory-order acquire)))
          (icm (atomic-fxbox-ref sp.inv-cone-box (memory-order acquire))))
      (using (fw sp.fw-store-iface :- SymbolicFastWeightStoreIface)
        (fw.match-prompt prompt-str regime-sym ep icm)))))

(def (wave-f-supervisor-trigger-dred-invalidation! (sup : wave-f-kernel-supervisor) (cone-mask : :fixnum := 1))
  (wave-f-kernel-call sup ['trigger-dred cone-mask] 5.0))

(def (serve-wave-f-turn-via-actor! (sup : wave-f-kernel-supervisor)
                                   (treq : wave-f-turn-request) (timeout-s : :real := 15.0)) => wave-f-turn-receipt
  (let ((ans (wave-f-kernel-call sup ['serve-turn treq] timeout-s)))
    (if (wave-f-turn-receipt? ans)
      (:- ans wave-f-turn-receipt)
      (error "serve-wave-f-turn-via-actor!: unexpected reply" ans))))
