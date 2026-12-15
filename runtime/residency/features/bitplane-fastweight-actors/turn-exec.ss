;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/turn-exec
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Progressive bit-plane decoding, MoE interval pruning, online symbolic
;;; fast-weight distillation helpers, and typed supervisor/request records.

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        ./effects.ss
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/decode/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor)

(export
  proto:/kontinuum-bitplane-fastweight
  default-bitplane-fw-actor-telemetry-sink
  (struct-out bitplane-fw-kernel-supervisor)
  (struct-out bitplane-fw-turn-request)
  bitplane-fw-kernel-supervisor-closed?
  %run-lane-b-distill-rule!
  %run-lane-b-distill-observation!
  execute-bitplane-fw-turn-actor!)

(def proto:/kontinuum-bitplane-fastweight "/tao3k/kontinuum/bitplane-fastweight/v1")

;; Slots:
;;   0=turns-completed         1=fastweight-full-hits    2=fastweight-mcone-hits
;;   3=progressive-turns       4=turns-aborted           5=dred-invalidations
;;   6=msb-skips-total         7=lsb-upgrades-total      8=moe-pruned-total
;;   9=local-exits-total      10=lane-b-distillations   11=refinement-ok
;;  12=refinement-fail
(def default-bitplane-fw-actor-telemetry-sink
  (make-still-telemetry-sink
    16
    '(bitplane-fw-actor-turns-completed
      bitplane-fw-actor-fastweight-full-hits
      bitplane-fw-actor-fastweight-mcone-hits
      bitplane-fw-actor-progressive-turns
      bitplane-fw-actor-turns-aborted
      bitplane-fw-actor-dred-invalidations
      bitplane-fw-actor-msb-skips-total
      bitplane-fw-actor-lsb-upgrades-total
      bitplane-fw-actor-moe-pruned-total
      bitplane-fw-actor-local-exits-total
      bitplane-fw-actor-lane-b-distillations
      bitplane-fw-actor-refinement-ok
      bitplane-fw-actor-refinement-fail)))

(defstruct bitplane-fw-kernel-supervisor
  ((peer                   : :t)       ;; LocalActor Peer
   (thread                 : :t)
   (fw-store-iface         : :t)       ;; SymbolicFastWeightStoreIface
   (fw-store-raw           : symbolic-fastweight-store)
   (moe-pruner-iface       : :t)       ;; MoEIntervalPrunerIface
   (lease-ledger-iface     : :t)       ;; LeaseLedgerIface
   (lease-ledger-raw       : resource-lease-ledger)
   (backbone               : epistemic-execution-backbone)
   (cont-registry          : :t)       ;; parked-continuation-registry (44-bit QSBR)
   (mcone-sup              : mcone-hole-supervisor)
   (owns-mcone-sup?        : :boolean)
   (dred-epoch-slot        : :fixnum)  ;; inline atomic fixnum
   (inv-cone-slot          : :fixnum)  ;; inline atomic fixnum bitmask
   (active-coalescers-slot : :t)       ;; inline atomic immutable list of lsb-plane-coalescer
   (obs-slot               : :t)       ;; inline atomic bounded <=16 list of #(regime prompt output)
   (turns-slot             : :fixnum)  ;; inline atomic fixnum
   (closed-slot            : :fixnum)  ;; inline atomic fixnum (0=open, 1=closed)
   (dispatch-pool          : :t))      ;; persistent actor-dispatch-pool
  final: #t)

(defstruct bitplane-fw-turn-request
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

(def (bitplane-fw-kernel-supervisor-closed? (sup : bitplane-fw-kernel-supervisor)) => :boolean
  (fx= (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sup closed-slot acquire) :fixnum) 1))

(def (%register-lsb-coalescer! (sup : bitplane-fw-kernel-supervisor)
                               (c : lsb-plane-coalescer)) => :void
  (let cas ()
    (let ((cur (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sup active-coalescers-slot acquire) :list)))
      (unless (eq? (struct-atomic-cas! bitplane-fw-kernel-supervisor sup active-coalescers-slot cur (cons c cur) acquire-release) cur)
        (cas))))
  (void))

(def (%unregister-lsb-coalescer! (sup : bitplane-fw-kernel-supervisor)
                                 (c : lsb-plane-coalescer)) => :void
  (let cas ()
    (let* ((cur (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sup active-coalescers-slot acquire) :list))
           (nxt (let lp ((xs cur) (acc '()))
                  (cond
                    ((null? xs) (reverse acc))
                    ((eq? (car xs) c) (lp (cdr xs) acc))
                    (else (lp (cdr xs) (cons (car xs) acc)))))))
      (unless (eq? (struct-atomic-cas! bitplane-fw-kernel-supervisor sup active-coalescers-slot cur nxt acquire-release) cur)
        (cas))))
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

(def (%run-lane-b-distill-rule! (sup : bitplane-fw-kernel-supervisor)
                                (rule : symbolic-fast-weight-rule)
                                (proposer-id : :fixnum)
                                (endorser-id : :fixnum)
                                (root-valid? : :boolean))
  (using (sp sup :- bitplane-fw-kernel-supervisor)
    (let ((res-box (make-atomic-box (cons #f 'uninitialized))))
      (with-actor-nursery
        (lambda (nursery)
          (nursery-spawn-actor/name
            nursery 'bitplane-fw-lane-b-distiller
            (lambda ()
              (let ((out (with-catch
                           (lambda (_e) (cons #f 'distill-error))
                           (lambda ()
                             (using (fw sp.fw-store-iface :- SymbolicFastWeightStoreIface)
                               (fw.distill-rule! rule proposer-id endorser-id root-valid?))))))
                (atomic-box-set! res-box out (memory-order release)))))))
      (let ((r (atomic-box-ref res-box (memory-order acquire))))
        (when (and (pair? r) (car r))
          (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 10 1))
        r))))

(def (%run-lane-b-distill-observation! (sup : bitplane-fw-kernel-supervisor)
                                       (regime-sym : :symbol)
                                       (prompt-str : :string)
                                       (output-str : :string)
                                       (cone-mask : :fixnum)
                                       (proposer-id : :fixnum)
                                       (endorser-id : :fixnum))
  (using (sp sup :- bitplane-fw-kernel-supervisor)
    (let* ((entry (vector regime-sym prompt-str output-str))
           (prior
             (let cas ()
               (let* ((cur (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp obs-slot acquire) :list))
                      (hit (let lp ((xs cur))
                             (if (null? xs)
                               #f
                               (let ((v (:- (car xs) :vector)))
                                 (if (and (eq? (vector-ref v 0) regime-sym)
                                          (not (string=? (:- (vector-ref v 1) :string) prompt-str)))
                                   v
                                   (lp (cdr xs)))))))
                      (nxt (%take-n (cons entry cur) 16)))
                 (if (eq? (struct-atomic-cas! bitplane-fw-kernel-supervisor sp obs-slot cur nxt acquire-release) cur)
                   hit
                   (cas))))))
      (if (not prior)
        (cons #f 'buffered-first-observation)
        (let* ((p1 (:- (vector-ref prior 1) :string))
               (o1 (:- (vector-ref prior 2) :string))
               (ep (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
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

(def (%run-progressive-slot-worker! (tr : bitplane-fw-turn-request)
                                    (dec : ProgressiveBitPlaneIface)
                                    (coalescer : lsb-plane-coalescer)
                                    (idx : :fixnum) (phash : :fixnum) (cur-ep : :fixnum)
                                    (slot-outs : :vector)
                                    msb-skips-b lsb-upgs-b moe-pruned-b min-exit-b
                                    dram-read-b dram-saved-b aborted-b) => :void
  (using (req tr :- bitplane-fw-turn-request)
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
          (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 0 1)
          (atomic-fxbox-fetch-add! msb-skips-b 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! dram-saved-b (msb-plane-probe-lsb-bytes probe) (memory-order relaxed))
          (lsb-coalescer-retire-slot! coalescer)
          (vector-set! slot-outs idx (msb-plane-probe-partial-text probe)))
        (begin
          (telemetry-sink-record-slot! default-bitplane-mop-telemetry-sink 1 1)
          (let ((lres (perform-lazy-load-lsb-plane! req.req-id idx probe cur-ep)))
            (if (eq? (lsb-upgrade-result-status lres) 'ok)
              (begin
                (atomic-fxbox-fetch-add! lsb-upgs-b 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! dram-read-b (lsb-upgrade-result-lsb-bytes-read lres)
                                         (memory-order relaxed))
                (vector-set! slot-outs idx (lsb-upgrade-result-final-text lres)))
              (atomic-fxbox-set! aborted-b 1 (memory-order release)))))))))

(def (%finalize-bitplane-fw-receipt! (trace-rec : bitplane-trace-recorder)
                                (total-l : :fixnum) (min-rec : :fixnum)
                                (ev-kind : :symbol) (req-id : :string) (status : :symbol)
                                (abort-reason : :symbol) (out-txt : :string) (ntoks : :fixnum)
                                (gpu-waves : :fixnum) (msb-skips : :fixnum) (lsb-upgs : :fixnum)
                                (moe-pr : :fixnum) (exit-l : :fixnum) (d-read : :fixnum)
                                (d-saved : :fixnum) (fw-hit? : :boolean) (fw-rid : :string)
                                (distilled? : :boolean) (stale-rejs : :fixnum)
                                (done? : :boolean) (lc? : :boolean)) => bitplane-fw-turn-receipt
  (record-bitplane-trace-event!
    trace-rec
    (make-bitplane-trace-event
      ev-kind 0 0 lsb-upgs 0 moe-pr exit-l min-rec 0 gpu-waves 0 0 0 0
      (if done? 1 0) 0 lc? #t))
  (let-values (((ref-ok? viols) (verify-bitplane-refinement-trace trace-rec total-l)))
    (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink (if ref-ok? 11 12) 1)
    (make-bitplane-fw-turn-receipt
      req-id status abort-reason out-txt ntoks gpu-waves msb-skips lsb-upgs 0
      moe-pr exit-l d-read d-saved fw-hit? fw-rid distilled? stale-rejs done? lc? ref-ok? viols)))

(def (execute-bitplane-fw-turn-actor! (sup : bitplane-fw-kernel-supervisor)
                                 (treq : bitplane-fw-turn-request)) => bitplane-fw-turn-receipt
  (using ((sp sup :- bitplane-fw-kernel-supervisor)
          (tr treq :- bitplane-fw-turn-request))
    (let cas ()
      (let ((cur (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp turns-slot relaxed) :fixnum)))
        (unless (fx= (:- (struct-atomic-cas! bitplane-fw-kernel-supervisor sp turns-slot cur (fx+ cur 1) relaxed) :fixnum) cur)
          (cas))))
    (let* ((trace-rec (make-bitplane-trace-recorder-empty))
           (mcde      (fastweight-store-mcde sp.fw-store-raw))
           (total-l   (mcde-total-layers mcde))
           (min-rec   (mcde-min-rec-layer mcde))
           (cur-ep    (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
           (inv-cone  (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp inv-cone-slot acquire) :fixnum))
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
            (lambda ((req : ef-abort-bitplane-fw-req))
              (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 4 1)
              (%finalize-bitplane-fw-receipt!
                trace-rec total-l min-rec 'aborted tr.req-id 'aborted-error
                (ef-abort-bitplane-fw-req-reason req) "" 0 0 0 0 0 total-l 0 0
                #f "" #f 0 #f (lease-ledger-conserved-fast? sp.lease-ledger-raw))))
           (on-spec-distill
            (lambda ((req : ef-distill-spec-req) (k : effect-continuation) (k-clone : effect-continuation))
              ;; COW multi-shot `clone-effect-k!` probationary distillation race inside
              ;; a supervised nested `with-actor-nursery`!
              (let ((b1-box (make-atomic-box #f))
                    (b2-box (make-atomic-box #f)))
                (with-actor-nursery
                  (lambda (nursery)
                    (nursery-spawn-actor/name
                      nursery 'bitplane-fw-spec-distill-primary
                      (lambda ()
                        (let ((r (%run-lane-b-distill-rule!
                                   sup
                                   (ef-distill-spec-req-rule req)
                                   (ef-distill-spec-req-proposer-id req)
                                   (ef-distill-spec-req-endorser-id req)
                                   (ef-distill-spec-req-root-valid? req))))
                          (atomic-box-set! b1-box (and (pair? r) (car r)) (memory-order release)))))
                    (nursery-spawn-actor/name
                      nursery 'bitplane-fw-spec-distill-shadow
                      (lambda ()
                        (atomic-box-set! b2-box
                                         (sev-refines-root-all-fast?
                                           (fastweight-store-sev sp.fw-store-raw))
                                         (memory-order release))))))
                (let ((ok? (and (atomic-box-ref b1-box (memory-order acquire))
                                (atomic-box-ref b2-box (memory-order acquire)))))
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
      (with-bitplane-fw-certified-frame
        (lambda ()
          (with-full-bitplane-fw-effects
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
                     (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 0 1)
                     (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 1 1)
                     (%finalize-bitplane-fw-receipt!
                       trace-rec total-l min-rec 'done tr.req-id 'ok-fastweight 'none
                       txt ntok 0 0 0 0 total-l 0 0 #t rid #f 0 #t
                       (lease-ledger-conserved-fast? sp.lease-ledger-raw))))

                  ;; 1B. Partial symbolic fast-weight hit (residual holes -> execution wave M-Cone!)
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
                     (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 0 1)
                     (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 2 1)
                     (%finalize-bitplane-fw-receipt!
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
                       (perform-abort-bitplane-fw-turn! 'lease-saturated "4D Std.Lease saturated")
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
                                             (list 'bitplane-fw-lsb (ef-lazy-lsb-req-step-idx lreq))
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
                                                 nursery (list 'bitplane-fw-slot idx)
                                                 (lambda ()
                                                   (with-catch
                                                     (lambda (_e)
                                                       (atomic-fxbox-set! aborted-b 1 (memory-order release))
                                                       (lsb-coalescer-retire-slot! coalescer))
                                                     (lambda ()
                                                       (with-full-bitplane-fw-effects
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
                               (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 4 1)
                               (%finalize-bitplane-fw-receipt!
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
                               (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 0 1)
                               (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 3 1)
                               (when (fx> msb-skips 0) (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 6 msb-skips))
                               (when (fx> lsb-upgs 0) (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 7 lsb-upgs))
                               (when (fx> moe-pr 0) (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 8 moe-pr))
                               (when (fx< exit-l total-l) (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 9 1))
                               (%finalize-bitplane-fw-receipt!
                                 trace-rec total-l min-rec 'done tr.req-id 'ok-progressive 'none
                                 merged nslots (fx+ 1 lsb-waves) msb-skips lsb-upgs moe-pr exit-l
                                 d-read d-saved #f "" distilled? stale-rejs #t lc?)))))))))))))))))
