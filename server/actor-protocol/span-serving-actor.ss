;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/span-serving-actor
;;; Supervised Entropy-Driven Span-First Pure-Scheme Continuation Serving Kernel
;;; (`:std/actor`, certified algebraic effects, `Std.Lease`, `TreeWaveActuatorIface`,
;;; `still-telemetry-sink`; zero C/FFI, zero `Any`, zero `ObjectContract.`).

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/serving-effects
        :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
        :tao3k/kontinuum/server/epistemic-plane/serving-regime-mop
        :tao3k/kontinuum/server/epistemic-plane/tree-spec-drafter
        :tao3k/kontinuum/server/actor-protocol/adaptive-actor-supervisor)

(export
  proto:/kontinuum-span-kernel
  (struct-out span-kernel-supervisor)
  (struct-out span-turn-request)
  start-span-kernel-supervisor!
  stop-span-kernel-supervisor!
  span-kernel-supervisor-closed?
  span-kernel-supervisor-stats
  span-kernel-call
  execute-span-turn-actor!
  serve-span-turn-via-actor!
  default-span-kernel-telemetry-sink
  SpanKernelTelemetryCollector.
  span-kernel-telemetry-snapshot
  reset-span-kernel-telemetry!)

(def proto:/kontinuum-span-kernel "/tao3k/kontinuum/span-kernel/v1")

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=turns-completed   1=turns-r0-short-circuit  2=turns-aborted
;;   3=r0-tokens         4=r1-forced-tokens        5=r2-draft-accepted
;;   6=r3-neural-tokens  7=gpu-waves-total         8=mcde-depth-exits
;;   9=actor-forks      10=pressure-parks         11=cold-novelty-turns
(def default-span-kernel-telemetry-sink
  (make-still-telemetry-sink
    16
    '(span-kernel-turns-completed
      span-kernel-turns-r0-hit
      span-kernel-turns-aborted
      span-kernel-r0-tokens
      span-kernel-r1-forced-tokens
      span-kernel-r2-draft-accepted
      span-kernel-r3-neural-tokens
      span-kernel-gpu-waves
      span-kernel-mcde-depth-exits
      span-kernel-actor-forks
      span-kernel-pressure-parks
      span-kernel-cold-novelty-turns)))

(.def (SpanKernelTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'span-serving-actor-kernel-telemetry
  implementation-name: 'still-slab-backed-span-actor-kernel-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-span-kernel-telemetry-sink)

(def (reset-span-kernel-telemetry!) => :void
  (telemetry-sink-reset! default-span-kernel-telemetry-sink)
  (void))

(def (span-kernel-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-span-kernel-telemetry-sink idx)))
                s))))
    (list (cons 'turns-completed    (rd 0))
          (cons 'turns-r0-hit       (rd 1))
          (cons 'turns-aborted      (rd 2))
          (cons 'r0-tokens          (rd 3))
          (cons 'r1-forced-tokens   (rd 4))
          (cons 'r2-draft-accepted  (rd 5))
          (cons 'r3-neural-tokens   (rd 6))
          (cons 'gpu-waves          (rd 7))
          (cons 'mcde-depth-exits   (rd 8))
          (cons 'actor-forks        (rd 9))
          (cons 'pressure-parks     (rd 10))
          (cons 'cold-novelty-turns (rd 11)))))

;; ============================================================================
;; 2. Supervisor & Turn Request Structs (`final: #t`)
;; ============================================================================

(defstruct span-kernel-supervisor
  ((lease-ledger      : resource-lease-ledger)
   (lease-iface       : :t)                       ;; `LeaseLedgerIface`
   (backbone          : epistemic-execution-backbone)
   (admission-policy  : :t)                       ;; POO `SpanServingAdmissionPolicyBase.`
   (active-turns-b    : :t)                       ;; atomic-fxbox
   (active-children-b : :t)                       ;; atomic-fxbox
   (closed-b          : :t)                       ;; atomic-fxbox exact-once
   (adaptive-pool     : :t)                       ;; hardware-adaptive supervised Actor pool
   (peer              : :t))                      ;; `:std/actor` `LocalActor` Peer
  final: #t)

(defstruct span-turn-request
  ((req-id           : :string)
   (model-name       : :string)
   (is-chat?         : :boolean)
   (max-tokens       : :fixnum)
   (n-choices        : :fixnum)
   (first-tok        : :fixnum)
   (plan             : turn-span-plan)
   (emitter          : :t)        ;; `SpanEmitterIface`
   (actuator         : :t)        ;; `WaveActuatorIface`
   (decode-piece-fn  : :procedure)
   (r0-probe-fn      : :t)        ;; #f or `(plan dred-epoch) -> (values hit? text est-toks)`
   (on-distill-fn    : :t)        ;; #f or `(reason text) -> void`
   (cancel-flag-b    : :t)        ;; #f or atomic-fxbox (1 = cancelled)
   (eos-ids          : :list)
   (stop-seqs        : :list)
   (base-wave-bytes  : :integer)
   (layer-hint       : :fixnum)
   (total-layers     : :fixnum)
   (min-rec-layer    : :fixnum)
   (top1-logit       : :flonum)
   (top2-logit       : :flonum)
   (rem-bound        : :flonum))
  final: #t)

;; ============================================================================
;; 3. Internal Helpers (Zero-Alloc Token Formatting & Stop-Sequence Trimming)
;; ============================================================================

(def (%tok-in-eos? (tok : :fixnum) (eos-ids : :list)) => :boolean
  (if (fx< tok 0)
    #t
    (let lp ((xs eos-ids))
      (cond
       ((null? xs) #f)
       ((fx= (:- (car xs) :fixnum) tok) #t)
       (else (lp (cdr xs)))))))

(def (%decode-s32-span (decode-fn : :procedure) (vec : :s32vector) (start : :fixnum) (count : :fixnum)) => :string
  (cond
   ((fx<= count 0) "")
   ((fx= count 1)  (:- (decode-fn (s32vector-ref vec start)) :string))
   (else
    (let lp ((i (fx- (fx+ start count) 1)) (acc '()))
      (if (fx< i start)
        (apply string-append acc)
        (lp (fx- i 1) (cons (:- (decode-fn (s32vector-ref vec i)) :string) acc)))))))

(def (%find-stop-in-str (s : :string) (stops : :list))
  (if (null? stops)
    #f
    (let ((slen (string-length s)))
      (let lp ((xs stops) (best #f))
        (if (null? xs)
          best
          (let* ((st (car xs))
                 (idx (and (string? st)
                           (let ((tlen (string-length st)))
                             (and (fx> tlen 0)
                                  (fx<= tlen slen)
                                  (let scan ((i 0))
                                    (cond
                                     ((fx> (fx+ i tlen) slen) #f)
                                     ((let cmp ((j 0))
                                        (cond
                                         ((fx>= j tlen) #t)
                                         ((char=? (string-ref s (fx+ i j)) (string-ref st j))
                                          (cmp (fx+ j 1)))
                                         (else #f)))
                                      i)
                                     (else (scan (fx+ i 1))))))))))
            (lp (cdr xs)
                (cond
                 ((not idx) best)
                 ((not best) idx)
                 ((fx< idx best) idx)
                 (else best)))))))))

;; RT-27a: Every forked branch MUST pass `admit-serving-wave?` and hold a conserved
;; 4D `LeaseLedgerIface` lease via `unwind-protect`, returning `(values wvec waves dram)`.
(def (%run-actor-fork-race! (sup : span-kernel-supervisor)
                            (fork-req : actor-fork-effect)
                            (actuator : WaveActuatorIface)
                            (lease-if : LeaseLedgerIface)
                            (lvec : :s64vector)
                            (dred-ep0 : :fixnum)
                            owner-tag
                            (sync-s32 : :s32vector) (sync-n : :fixnum)
                            (draft-s32 : :s32vector) (draft-n : :fixnum)
                            (mcde-ok? : :boolean)
                            (actor-ctx : :list))
  (using (sp sup :- span-kernel-supervisor)
    (let* ((n-br    (fxmax 2 (fxmin 4 (actor-fork-effect-branch-count fork-req))))
           (win-b   (make-atomic-fxbox -1))
           (waves-b (make-atomic-fxbox 0))
           (dram-b  (make-atomic-fxbox 0))
           (done-c  (make-completion 'span-actor-fork-winner))
           (res-v   (make-vector n-br #f))
           (ch-b    sp.active-children-b))
      (with-actor-context
        actor-ctx
        (lambda ()
          (with-actor-nursery
            (lambda (an)
              (let lp ((i 0 :- :fixnum))
                (when (fx< i n-br)
                  (let ((idx i))
                    (atomic-fxbox-fetch-add! ch-b 1 (memory-order acquire-release))
                    (nursery-spawn-actor/name an (list 'span-fork-branch idx)
                      (lambda ()
                        (unwind-protect
                          (when (and (fx= (atomic-fxbox-ref win-b (memory-order acquire)) -1)
                                     (not (span-kernel-supervisor-closed? sup)))
                            (let* ((wreq (make-wave-admission-request
                                           (s64vector-ref lvec 0) (s64vector-ref lvec 1)
                                           (s64vector-ref lvec 2) (s64vector-ref lvec 3)
                                           (epistemic-backbone-dred-epoch sp.backbone) dred-ep0
                                           (epistemic-backbone-all-engines-safe? sp.backbone)))
                                   (adm? (admit-serving-wave?-fast sp.admission-policy sp.lease-ledger wreq)))
                              (when adm?
                                (let ((dec (using (lg lease-if :- LeaseLedgerIface)
                                             (lg.acquire! owner-tag lvec #f '()))))
                                  (when (lease-decision-admitted? dec)
                                    (let ((lh (lease-decision-handle dec)))
                                      (unwind-protect
                                        (let* ((wvec (using (act actuator :- WaveActuatorIface)
                                                       (act.exec-coalesced-wave! sync-s32 sync-n draft-s32 draft-n mcde-ok?)))
                                               (dby  (if (and (vector? wvec) (fx>= (vector-length wvec) 5)
                                                              (fixnum? (vector-ref wvec 4)))
                                                       (:- (vector-ref wvec 4) :fixnum)
                                                       0)))
                                          (atomic-fxbox-fetch-add! waves-b 1 (memory-order relaxed))
                                          (when (fx> dby 0)
                                            (atomic-fxbox-fetch-add! dram-b dby (memory-order relaxed)))
                                          (vector-set! res-v idx wvec)
                                          (when (fx= (atomic-fxbox-compare-and-swap! win-b -1 idx (memory-order acquire-release)) -1)
                                            (completion-try-post! done-c wvec)))
                                        (when (lease-handle? lh)
                                          (using (lg lease-if :- LeaseLedgerIface)
                                            (lg.release! lh))))))))))
                          (atomic-fxbox-fetch-add! ch-b -1 (memory-order acquire-release))))))
                  (lp (fx+ i 1))))))))
      (values (or (and (completion-ready? done-c) (completion-wait! done-c))
                  (vector-ref res-v 0))
              (atomic-fxbox-ref waves-b (memory-order acquire))
              (atomic-fxbox-ref dram-b (memory-order acquire))))))

;; ============================================================================
;; 4. Core Entropy-Driven Span-First Pure-Scheme Continuation Turn Executor
;; ============================================================================

(def (execute-span-turn-actor! (sup : span-kernel-supervisor) (treq : span-turn-request))
  => span-turn-receipt
  (using ((sp sup :- span-kernel-supervisor)
          (rq treq :- span-turn-request))
    (let* ((plan     rq.plan)
           (emitter  (:- rq.emitter SpanEmitterIface))
           (actuator (:- rq.actuator WaveActuatorIface))
           (lease-if (:- sp.lease-iface LeaseLedgerIface))
           (oracle   (:- (turn-span-plan-span-oracle plan) SpanOracleIface))
           (drafter  (:- (turn-span-plan-span-drafter plan) SpanDrafterIface))
           ;; Zero-overhead once-per-turn Tree-First interface capability casts (`0 B/op` on hot waves!)
           (tree-act (and (interface-instance? rq.actuator)
                          (try-cast TreeWaveActuatorIface (interface-instance-object rq.actuator))))
           (tree-dr  (and (interface-instance? (turn-span-plan-span-drafter plan))
                          (try-cast TreeSpanDrafterIface (interface-instance-object (turn-span-plan-span-drafter plan)))))
           (tree-toks (make-s32vector 64 0))
           (tree-pars (make-s32vector 64 -1))
           (tree-n-b  (box 0))
           (tree-acc-b (box #f))
           (reg-name (turn-span-plan-regime-name plan))
           (cold?    (turn-span-plan-cold-bypass? plan))
           (sync-cap (turn-span-plan-max-sync-chunk plan))
           (gamma    (turn-span-plan-max-draft-gamma plan))
           (lvec     (turn-span-plan-lease-vec-4d plan))
           (done-b   (make-atomic-fxbox 0))
           ;; Per-turn conserved span accounting boxes (zero hash allocation on hot loop)
           (tot-toks 0) (r0-toks 0) (r1-toks 0) (r2-acc 0) (r3-toks 0)
           (gpu-waves 0) (mcde-exits 0) (forks 0) (parks 0)
           (r0-probes 0) (r1-probes 0) (r2-drafts 0)
           (dram-read 0) (dram-saved 0)
           (sse-frames 0) (sse-bytes 0)
           (out-rev '())
           (status 'ok) (reason 'stop)
           (dred-ep (epistemic-backbone-dred-epoch sp.backbone))
           (actor-ctx `((req-id . ,rq.req-id)
                        (regime . ,reg-name)
                        (cone-mask . ,(turn-span-plan-cone-mask plan))
                        (dred-epoch . ,dred-ep)))
           (emit-done-once!
             (lambda (fin-reason)
               (when (fx= (atomic-fxbox-swap! done-b 1 (memory-order acquire-release)) 0)
                 (using (em emitter :- SpanEmitterIface)
                   (em.emit-final! rq.req-id rq.model-name rq.is-chat? fin-reason #f #f)
                   (em.emit-done!))
                 (set! sse-frames (fx+ sse-frames 1)))))
           (on-emit
             (lambda ((er :- span-emit-effect))
               (let ((txt er.text))
                 (when (fx> (string-length txt) 0)
                   (let ((nb (using (em emitter :- SpanEmitterIface)
                               (em.emit-delta! er.req-id er.model-name er.is-chat? txt))))
                     (set! sse-frames (fx+ sse-frames 1))
                     (set! sse-bytes (fx+ sse-bytes (fxmax 0 nb)))
                     (set! out-rev (cons txt out-rev))))
                 (set! tot-toks (fx+ tot-toks er.token-count))
                 (case er.tier
                   ((r0-tlb)    (set! r0-toks (fx+ r0-toks er.token-count)))
                   ((r1-forced) (set! r1-toks (fx+ r1-toks er.token-count)))
                   ((r2-draft)  (set! r2-acc  (fx+ r2-acc  er.token-count)))
                   (else        (set! r3-toks (fx+ r3-toks er.token-count))))
                 er.token-count)))
           (on-resolve
             (lambda ((rr :- span-resolve-effect))
               (if cold?
                 (make-span-resolve-result 'r3-cold-bypass 0 #f 0 400 0)
                 (let ((pl rr.plan))
                   ;; R0 probe only at turn start (emitted == 0); never mutate R1 oracle during Phase A!
                   (if (fx= rr.emitted-so-far 0)
                     (if (and (turn-span-plan-r0-enabled? pl)
                              (procedure? rq.r0-probe-fn)
                              (epistemic-backbone-all-engines-safe? sp.backbone))
                       (begin
                         (set! r0-probes (fx+ r0-probes 1))
                         (let-values (((hit? r0-txt r0-est) (rq.r0-probe-fn pl rr.dred-epoch)))
                           (if (and hit? (string? r0-txt) (fx> (string-length r0-txt) 0))
                             (let ((est (fxmax 1 (if (fixnum? r0-est) r0-est 1))))
                               (set! dram-saved (+ dram-saved (* est rq.base-wave-bytes)))
                               (make-span-resolve-result 'r0-hit est r0-txt 0 0 (* est rq.base-wave-bytes)))
                             (make-span-resolve-result 'r3-bifurcation 0 #f 0 200 0))))
                       (make-span-resolve-result 'r3-bifurcation 0 #f 0 200 0))
                     (let ((n-forced (if (turn-span-plan-r1-forced-enabled? pl)
                                       (begin
                                         (set! r1-probes (fx+ r1-probes 1))
                                         (using (orcl oracle :- SpanOracleIface)
                                           (orcl.probe-forced-span!
                                             rr.cur-tok rr.scratch-s32
                                             (fxmin rr.remaining-budget sync-cap))))
                                       0)))
                       (if (fx> n-forced 0)
                         (let ((saved (* n-forced rq.base-wave-bytes)))
                           (set! dram-saved (+ dram-saved saved))
                           (make-span-resolve-result 'r1-forced n-forced #f 0 0 saved))
                         (let* ((cdeg (if (turn-span-plan-r1-forced-enabled? pl)
                                        (using (orcl oracle :- SpanOracleIface)
                                          (orcl.probe-closed-set! rr.cur-tok rr.closed-s32 16))
                                        0))
                                (ndraft (if (and (turn-span-plan-r2-draft-enabled? pl) (fx> gamma 0))
                                          (begin
                                            (set! r2-drafts (fx+ r2-drafts 1))
                                            (if (and tree-dr tree-act)
                                              (let ((nn (using (td tree-dr :- TreeSpanDrafterIface)
                                                          (td.draft-tree!
                                                            rr.cur-tok tree-toks tree-pars
                                                            (fxmin 64 (fx+ 1 (fxmin rr.remaining-budget gamma)))))))
                                                (set-box! tree-n-b nn)
                                                (fxmax 0 (fx- nn 1)))
                                              (begin
                                                (set-box! tree-n-b 0)
                                                (using (dr drafter :- SpanDrafterIface)
                                                  (dr.draft-span!
                                                    rr.closed-s32 cdeg rr.scratch-s32
                                                    (fxmin rr.remaining-budget gamma))))))
                                          (begin (set-box! tree-n-b 0) 0))))
                           (if (fx> ndraft 0)
                             (make-span-resolve-result 'r2-draft ndraft #f cdeg 120 0)
                             (make-span-resolve-result 'r3-bifurcation 0 #f cdeg 350 0))))))))))
           (on-entropy
             (lambda ((eg :- entropy-gate-effect))
               (evaluate-entropy-gate eg)))
           (on-lease
             (lambda ((lr :- wave-lease-effect))
               (let* ((wreq (make-wave-admission-request
                              lr.uma-mib lr.vsync-us lr.thermal-mw lr.slots
                              (epistemic-backbone-dred-epoch sp.backbone) dred-ep
                              (epistemic-backbone-all-engines-safe? sp.backbone)))
                      (adm? (admit-serving-wave?-fast sp.admission-policy sp.lease-ledger wreq)))
                 (if (not adm?)
                   'pressure-park
                   (let ((dec (using (lg lease-if :- LeaseLedgerIface)
                                (lg.acquire! lr.owner-tag
                                             (s64vector lr.uma-mib lr.vsync-us lr.thermal-mw lr.slots)
                                             #f '()))))
                     (if (lease-decision-admitted? dec)
                       (lease-decision-handle dec)
                       'pressure-park))))))
           (on-wave
             (lambda ((gw :- gpu-wave-effect) _ek)
               (let ((lh gw.lease-handle))
                 (with-cleanup-fast
                   (when (lease-handle? lh)
                     (using (lg lease-if :- LeaseLedgerIface)
                       (lg.release! lh)))
                   (let* ((tn   (unbox tree-n-b))
                          (wvec (if (and tree-act (fx> tn 1) (fx> gw.draft-n 0))
                                  (begin
                                    (set-box! tree-n-b 0)
                                    (using (ta tree-act :- TreeWaveActuatorIface)
                                      (ta.exec-tree-wave!
                                        gw.sync-s32 gw.sync-n tree-toks tree-pars tn gw.mcde-certified?)))
                                  (begin
                                    (set-box! tree-n-b 0)
                                    (using (act actuator :- WaveActuatorIface)
                                      (act.exec-coalesced-wave!
                                        gw.sync-s32 gw.sync-n gw.draft-s32 gw.draft-n gw.mcde-certified?)))))
                          (acc  (fxmax 0 (fxmin gw.draft-n (:- (vector-ref wvec 0) :fixnum))))
                          (ntok (:- (vector-ref wvec 1) :fixnum))
                          (ecb  (:- (vector-ref wvec 2) :fixnum))
                          (dex? (and (vector-ref wvec 3) #t))
                          (dby  (:- (vector-ref wvec 4) :integer)))
                     (set-box! tree-acc-b
                               (and (fx>= (vector-length wvec) 6) (s32vector? (vector-ref wvec 5))
                                    (vector-ref wvec 5)))
                     (set! gpu-waves (fx+ gpu-waves 1))
                     (set! dram-read (+ dram-read dby))
                     (when dex? (set! mcde-exits (fx+ mcde-exits 1)))
                     (when (fx> acc 0)
                       (set! dram-saved (+ dram-saved (* acc rq.base-wave-bytes))))
                     (make-gpu-wave-result acc ntok ecb dex? dby #f))))))
           (on-fork
             (lambda ((fr :- actor-fork-effect) k dup)
               ;; Multi-shot COW continuation fork: validate clone succeeded, run
               ;; supervised `:std/actor` nursery race, abort unused sibling clone
               ;; cleanly (`abort-effect-k! dup`), and resume primary exact-once!
               (set! forks (fx+ forks 1))
               (when (effect-continuation? dup)
                 (abort-effect-k! dup))
               (let ((dummy-s32 (make-s32vector 1 (actor-fork-effect-base-tok fr))))
                 (let-values (((wvec fw fdr)
                               (%run-actor-fork-race!
                                 sup fr actuator lease-if lvec dred-ep rq.req-id
                                 dummy-s32 0 dummy-s32 0 #f actor-ctx)))
                   (set! gpu-waves (fx+ gpu-waves fw))
                   (set! dram-read (+ dram-read fdr))
                   (resume-effect-k! k wvec)))))
           (on-abort
             (lambda ((ar :- turn-abort-effect))
               (set! status 'aborted)
               (set! reason ar.reason)
               (emit-done-once! ar.reason)
               'aborted)))
      (atomic-fxbox-fetch-add! sp.active-turns-b 1 (memory-order acquire-release))
      (when cold?
        (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 11 1))
      (with-cleanup-fast
        (begin
          (emit-done-once! reason)
          (atomic-fxbox-fetch-add! sp.active-turns-b -1 (memory-order acquire-release)))
        (with-actor-context
          actor-ctx
          (lambda ()
            (with-continuation-epoch
              dred-ep
              (lambda ()
                (let ((run-body
                       (lambda ()
                         (when (or (span-kernel-supervisor-closed? sup)
                                   (not (epistemic-backbone-all-engines-safe? sp.backbone)))
                           (perform-abort-turn!
                             (make-turn-abort-effect 'backbone-closed "supervisor or epistemic backbone closed")))
                         (let ((sync-s32    (make-s32vector (fxmax 4 sync-cap) 0))
                               (draft-s32   (make-s32vector (fxmax 4 (fxmax 1 gamma)) 0))
                               (closed-s32  (make-s32vector 16 0))
                               (sync-n      0)
                               (forked-once? #f))
                           ;; Phase A: Optional R0 Sub-Turn Causal Cone Short-Circuit (skipped on ColdNovelty)
                           (let ((r0-res (if (and (not cold?)
                                                  (turn-span-plan-r0-enabled? plan)
                                                  (procedure? rq.r0-probe-fn))
                                           (perform-resolve-span!
                                             (make-span-resolve-effect
                                               plan rq.first-tok 0 rq.max-tokens dred-ep draft-s32 closed-s32))
                                           #f)))
                             (if (and r0-res (eq? (span-resolve-result-tier r0-res) 'r0-hit))
                               (begin
                                 (perform-emit-span!
                                   (make-span-emit-effect
                                     rq.req-id rq.model-name rq.is-chat?
                                     (:- (span-resolve-result-r0-text r0-res) :string)
                                     (span-resolve-result-token-count r0-res)
                                     'r0-tlb 0))
                                 (set! status 'r0-short-circuit)
                                 (set! reason 'stop)
                                 (emit-done-once! 'stop))
                               ;; Phase B: Entropy-Driven Span-First Loop (R1 Forced -> R2 Draft -> R3 Coalesced Wave)
                               (let lp ((cur-tok rq.first-tok :- :fixnum)
                                        (last-ecb 200 :- :fixnum)
                                        (did-r1-probe? #f))
                                 (cond
                                  ((and rq.cancel-flag-b
                                        (not (fx= (atomic-fxbox-ref rq.cancel-flag-b (memory-order acquire)) 0)))
                                   (perform-abort-turn!
                                     (make-turn-abort-effect 'client-disconnect "client cancelled turn")))
                                  ((fx>= tot-toks rq.max-tokens)
                                   (set! reason 'length)
                                   (emit-done-once! 'length))
                                  (else
                                   (let* ((rem (fx- rq.max-tokens tot-toks))
                                          (res (if (or cold? (fx>= sync-n sync-cap))
                                                 (make-span-resolve-result 'r3-cold-bypass 0 #f 0 last-ecb 0)
                                                 (perform-resolve-span!
                                                   (make-span-resolve-effect
                                                     plan cur-tok (fxmax 1 tot-toks) rem dred-ep draft-s32 closed-s32))))
                                          (rtier (span-resolve-result-tier res))
                                          (rcnt  (span-resolve-result-token-count res)))
                                     (cond
                                      ;; R1 Forced Span (|O(C)| = 1): emit immediately at 0 B DRAM & enqueue lazy KV sync!
                                      ((and (eq? rtier 'r1-forced) (fx> rcnt 0))
                                       (let* ((take-n (fxmin rcnt (fxmin rem (fx- sync-cap sync-n))))
                                              (span-txt (%decode-s32-span rq.decode-piece-fn draft-s32 0 take-n))
                                              (sidx (%find-stop-in-str span-txt rq.stop-seqs))
                                              (emit-txt (if sidx (substring span-txt 0 sidx) span-txt)))
                                         (let copy-lp ((i 0 :- :fixnum))
                                           (when (fx< i take-n)
                                             (let ((tid (s32vector-ref draft-s32 i)))
                                               (s32vector-set! sync-s32 (fx+ sync-n i) tid)
                                               (using (dr drafter :- SpanDrafterIface)
                                                 (dr.ingest-token! tid)))
                                             (copy-lp (fx+ i 1))))
                                         (set! sync-n (fx+ sync-n take-n))
                                         (perform-emit-span!
                                           (make-span-emit-effect
                                             rq.req-id rq.model-name rq.is-chat?
                                             emit-txt take-n 'r1-forced 0))
                                         (let ((next-cur (s32vector-ref draft-s32 (fx- take-n 1))))
                                           (if sidx
                                             (begin (set! reason 'stop) (emit-done-once! 'stop))
                                             (lp next-cur 0 #t)))))
                                      ;; R2 / R3 Bifurcation -> Entropy Gate -> 4D Lease -> Coalesced GPU Wave
                                      (else
                                       (let* ((draft-n (if (and (eq? rtier 'r2-draft) (fx> rcnt 0))
                                                         (fxmin rcnt rem)
                                                         0))
                                              (eg-dec  (perform-entropy-gate!
                                                         (make-entropy-gate-effect
                                                           reg-name cold? (turn-span-plan-mcde-enabled? plan)
                                                           (fxmax 1 (span-resolve-result-entropy-cb res))
                                                           rq.top1-logit rq.top2-logit rq.rem-bound
                                                           rq.layer-hint rq.total-layers
                                                           (turn-span-plan-recurrent-model? plan)
                                                           rq.min-rec-layer 0 rq.n-choices draft-n)))
                                              (_fork   (when (and (entropy-gate-decision-allow-actor-fork? eg-dec)
                                                                  (not forked-once?))
                                                         (set! forked-once? #t)
                                                         (perform-fork-actor!
                                                           (make-actor-fork-effect rq.n-choices '(1 2) cur-tok))))
                                              (lh      (let try-l ((attempt 0 :- :fixnum))
                                                         (let ((h (perform-acquire-lease!
                                                                    (make-wave-lease-effect
                                                                      rq.req-id
                                                                      (s64vector-ref lvec 0)
                                                                      (s64vector-ref lvec 1)
                                                                      (s64vector-ref lvec 2)
                                                                      (s64vector-ref lvec 3)))))
                                                           (cond
                                                            ((lease-handle? h) h)
                                                            ((fx= attempt 0)
                                                             (set! parks (fx+ parks 1))
                                                             (thread-yield!)
                                                             (try-l 1))
                                                            (else
                                                             (set! parks (fx+ parks 1))
                                                             (perform-abort-turn!
                                                               (make-turn-abort-effect
                                                                 'pressure-abort
                                                                 "4D conserved lease saturated; fail-closed abort"))))))))
                                         (let* ((wres (perform-await-gpu-wave!
                                                        (make-gpu-wave-effect
                                                          sync-s32 sync-n draft-s32 draft-n
                                                          (entropy-gate-decision-mcde-certified? eg-dec)
                                                          lh)))
                                                (acc  (gpu-wave-result-accepted-draft wres))
                                                (ntok (gpu-wave-result-next-tok wres))
                                                (necb (gpu-wave-result-entropy-cb wres)))
                                           (set! sync-n 0)
                                           (when (fx> draft-n 0)
                                             (using (dr drafter :- SpanDrafterIface)
                                               (dr.record-accept! draft-n acc)))
                                           ;; Emit accepted R2 draft span (0 extra GPU waves!)
                                           (let ((stopped-r2? #f))
                                             (when (fx> acc 0)
                                               (let* ((acc-src (or (unbox tree-acc-b) draft-s32))
                                                      (take-a  (fxmin acc (fx- rq.max-tokens tot-toks)))
                                                      (txt-a   (%decode-s32-span rq.decode-piece-fn acc-src 0 take-a))
                                                      (sidx    (%find-stop-in-str txt-a rq.stop-seqs))
                                                      (emit-a  (if sidx (substring txt-a 0 sidx) txt-a)))
                                                 (let adv ((i 0 :- :fixnum))
                                                   (when (fx< i take-a)
                                                     (let ((tid (s32vector-ref (:- acc-src :s32vector) i)))
                                                       (using (orcl oracle :- SpanOracleIface)
                                                         (orcl.advance-token! tid))
                                                       (using (dr drafter :- SpanDrafterIface)
                                                         (dr.ingest-token! tid)))
                                                     (adv (fx+ i 1))))
                                                 (perform-emit-span!
                                                   (make-span-emit-effect
                                                     rq.req-id rq.model-name rq.is-chat?
                                                     emit-a take-a 'r2-draft 100))
                                                 (when sidx
                                                   (set! stopped-r2? #t))))
                                             (cond
                                              (stopped-r2?
                                               (set! reason 'stop)
                                               (emit-done-once! 'stop))
                                              ((fx>= tot-toks rq.max-tokens)
                                               (set! reason 'length)
                                               (emit-done-once! 'length))
                                              ((%tok-in-eos? ntok rq.eos-ids)
                                               (set! reason 'stop)
                                               (emit-done-once! 'stop))
                                              (else
                                               (let* ((piece (:- (rq.decode-piece-fn ntok) :string))
                                                      (sidx  (%find-stop-in-str piece rq.stop-seqs))
                                                      (em-p  (if sidx (substring piece 0 sidx) piece)))
                                                 (using (orcl oracle :- SpanOracleIface)
                                                   (orcl.advance-token! ntok))
                                                 (using (dr drafter :- SpanDrafterIface)
                                                   (dr.ingest-token! ntok))
                                                 (perform-emit-span!
                                                   (make-span-emit-effect
                                                     rq.req-id rq.model-name rq.is-chat?
                                                     em-p 1 'r3-neural necb))
                                                 (if sidx
                                                   (begin (set! reason 'stop) (emit-done-once! 'stop))
                                                   (lp ntok necb #f))))))))))))))))))))
                  (if (fx<= rq.n-choices 1)
                    (with-fast-span-serving-effects
                      on-emit on-resolve on-entropy on-lease on-wave on-abort run-body)
                    (with-full-span-serving-effects
                      on-emit on-resolve on-entropy on-lease on-wave on-fork on-abort run-body))))))))
      ;; Record 128B still-slab telemetry & build honest post-bandwidth receipt
      (let* ((full-text (if (null? out-rev) "" (apply string-append (reverse out-rev))))
             (skip-toks (fx+ r0-toks r1-toks r2-acc))
             (nsr       (if (fx> tot-toks 0)
                          (fl/ (fixnum->flonum skip-toks) (fixnum->flonum tot-toks))
                          0.0))
             (stride    (if (fx> gpu-waves 0)
                          (fl/ (fixnum->flonum tot-toks) (fixnum->flonum gpu-waves))
                          (fixnum->flonum (fxmax 1 tot-toks))))
             (conserved? (lease-ledger-conserved-fast? sp.lease-ledger))
             (children   (atomic-fxbox-ref sp.active-children-b (memory-order acquire)))
             (done-cnt   (atomic-fxbox-ref done-b (memory-order acquire))))
        (cond
         ((eq? status 'r0-short-circuit)
          (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 0 1)
          (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 1 1))
         ((eq? status 'aborted)
          (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 2 1))
         (else
          (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 0 1)))
        (when (fx> r0-toks 0)    (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 3 r0-toks))
        (when (fx> r1-toks 0)    (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 4 r1-toks))
        (when (fx> r2-acc 0)     (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 5 r2-acc))
        (when (fx> r3-toks 0)    (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 6 r3-toks))
        (when (fx> gpu-waves 0)  (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 7 gpu-waves))
        (when (fx> mcde-exits 0) (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 8 mcde-exits))
        (when (fx> forks 0)      (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 9 forks))
        (when (fx> parks 0)      (telemetry-sink-record-slot! default-span-kernel-telemetry-sink 10 parks))
        (when (and (procedure? rq.on-distill-fn)
                   (eq? status 'ok)
                   (eq? reason 'stop)
                   (fx> (string-length full-text) 0))
          (with-catch void (lambda () (rq.on-distill-fn reason full-text))))
        (make-span-turn-receipt
          rq.req-id reg-name status reason
          tot-toks r0-toks r1-toks r2-acc r3-toks
          gpu-waves mcde-exits forks parks
          r0-probes r1-probes r2-drafts
          dram-read dram-saved nsr stride
          sse-frames sse-bytes done-cnt
          #t conserved? children full-text)))))

;; ============================================================================
;; 5. Native `:std/actor` Supervisor Lifecycle & Zero-Hop Local Dispatch
;; ============================================================================

(def (span-kernel-supervisor-closed? (sup : span-kernel-supervisor)) => :boolean
  (or (not (fx= (atomic-fxbox-ref (span-kernel-supervisor-closed-b sup) (memory-order acquire)) 0))
      (lease-ledger-closed? (span-kernel-supervisor-lease-ledger sup))))

(def (span-kernel-supervisor-stats (sup : span-kernel-supervisor))
  (using (sp sup :- span-kernel-supervisor)
    `((protocol . ,proto:/kontinuum-span-kernel)
      (closed? . ,(span-kernel-supervisor-closed? sup))
      (active-turns . ,(atomic-fxbox-ref sp.active-turns-b (memory-order acquire)))
      (active-children . ,(atomic-fxbox-ref sp.active-children-b (memory-order acquire)))
      (lease-conserved? . ,(lease-ledger-conserved? sp.lease-ledger))
      (lease-active-count . ,(lease-ledger-active-count sp.lease-ledger))
      (backbone-safe? . ,(epistemic-backbone-all-engines-safe? sp.backbone))
      (adaptive-actor-pool . ,(if (adaptive-actor-supervisor? sp.adaptive-pool)
                                (adaptive-actor-supervisor-stats sp.adaptive-pool)
                                '()))
      (telemetry . ,(span-kernel-telemetry-snapshot)))))

(def (start-span-kernel-supervisor!
       total-4d-vec:     (tot-vec-opt #f)
       lease-policy:     (lpol LeasePolicyBase.)
       backbone:         (bb-opt #f)
       admission-policy: (apol SpanServingAdmissionPolicyBase.)
       adaptive-policy:  (asap-pol AdaptiveActorPolicy.))
  => span-kernel-supervisor
  (let* ((hw      (probe-adaptive-actor-hardware))
         (apool   (start-adaptive-actor-supervisor! policy: asap-pol hardware-sample: hw))
         (aplan   (adaptive-actor-supervisor-plan apool))
         (tot-vec (or tot-vec-opt
                      (list (fxmax 4096 (adaptive-hardware-sample-avail-mib hw))
                            8333
                            35000
                            (fxmax 16 (adaptive-actor-plan-max-inflight aplan)))))
         (ledger  (make-lease-ledger tot-vec lpol #f 'span-kernel-4d))
         (lif     (cast LeaseLedgerIface ledger))
         (bb      (if (epistemic-execution-backbone? bb-opt) bb-opt (epistemic-backbone-create)))
         (sup     (make-span-kernel-supervisor
                    ledger lif bb apol
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    apool
                    #f))
         (ready   (make-completion 'span-kernel-supervisor-ready))
         (th      (spawn/name 'kontinuum-span-kernel-supervisor
                    (lambda ()
                      (completion-try-post! ready #t)
                      (let serve ()
                        (<- protocol: proto:/kontinuum-span-kernel
                            (['health]
                             (--> `((status . "ok")
                                    (protocol . ,proto:/kontinuum-span-kernel)
                                    (closed? . ,(span-kernel-supervisor-closed? sup))
                                    (lease-conserved? . ,(lease-ledger-conserved? ledger))
                                    (backbone-safe? . ,(epistemic-backbone-all-engines-safe? bb))
                                    (adaptive-actor-pool . ,(adaptive-actor-supervisor-stats apool))))
                             (serve))
                            (['stats]
                             (--> (span-kernel-supervisor-stats sup))
                             (serve))
                            (['serve-turn treq]
                             (let* ((in-reply @envelope)
                                    (req-obj  (:- treq span-turn-request))
                                    (dispatched
                                     (adaptive-actor-dispatch-cast!
                                       apool
                                       (lambda ()
                                         (with-catch
                                           (lambda (ex)
                                             (with-catch void
                                               (lambda ()
                                                 (send-reply! (make-actor-fault-reply 0 1 ex) in-reply))))
                                           (lambda ()
                                             (let ((receipt (execute-span-turn-actor! sup req-obj)))
                                               (send-reply! receipt in-reply)))))
                                       context: (list (cons 'req-id (span-turn-request-req-id req-obj))))))
                               (when (actor-backpressure-shed? dispatched)
                                 (with-catch void (lambda () (send-reply! dispatched in-reply)))))
                             (serve))
                            ('stop
                             (when (fx= (atomic-fxbox-swap! (span-kernel-supervisor-closed-b sup) 1 (memory-order acquire-release)) 0)
                               (stop-adaptive-actor-supervisor! apool)
                               (lease-ledger-close! ledger))
                             (--> 'stopped))))))))
    (completion-wait! ready)
    (set! (span-kernel-supervisor-peer sup) (LocalActor th))
    sup))

(def (span-kernel-call (sup : span-kernel-supervisor) msg timeout: (timeo : :real := 30.0))
  (let ((peer (span-kernel-supervisor-peer sup)))
    (unless peer (error "span-kernel-supervisor peer not initialized"))
    (actor-call (:- peer Peer) msg proto:/kontinuum-span-kernel timeout: timeo)))

(def (stop-span-kernel-supervisor! (sup : span-kernel-supervisor)) => :boolean
  (if (fx= (atomic-fxbox-swap! (span-kernel-supervisor-closed-b sup) 1 (memory-order acquire-release)) 0)
    (begin
      (with-catch void (lambda () (span-kernel-call sup 'stop timeout: 5.0)))
      (let ((apool (span-kernel-supervisor-adaptive-pool sup)))
        (when (adaptive-actor-supervisor? apool)
          (stop-adaptive-actor-supervisor! apool)))
      (lease-ledger-close! (span-kernel-supervisor-lease-ledger sup))
      #t)
    #f))

(def (serve-span-turn-via-actor! (sup : span-kernel-supervisor)
                                 (treq : span-turn-request)
                                 timeout: (timeo : :real := 60.0))
  => span-turn-receipt
  (:- (span-kernel-call sup (list 'serve-turn treq) timeout: timeo) span-turn-receipt))
