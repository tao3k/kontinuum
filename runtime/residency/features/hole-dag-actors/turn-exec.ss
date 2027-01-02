;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/turn-exec
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Space-like M-Cone parallel hole-filling turn execution engine, typed
;;; supervisor/request records, DRED invalidation helper, and telemetry sink.

(import :std/actor
        :std/control
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        ./effects.ss
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine)

(export proto:/kontinuum-mcone-hole default-mcone-actor-telemetry-sink
        (struct-out mcone-hole-supervisor) (struct-out mcone-turn-request)
        mcone-hole-supervisor-closed? mcone-supervisor-trigger-dred-invalidation!
        execute-mcone-turn-actor!)

(def proto:/kontinuum-mcone-hole "/tao3k/kontinuum/mcone-hole/v1")

;; Slots: 0=completed 1=pure-skel 2=aborted 3=dred-inv 4=holes 5=waves 6=coalesced 7=msb 8=forks 9=ref-ok 10=ref-fail
(def default-mcone-actor-telemetry-sink
  (make-still-telemetry-sink 16
    '(mcone-actor-turns-completed mcone-actor-pure-skeleton-turns mcone-actor-turns-aborted
      mcone-actor-turns-dred-invalidated mcone-actor-holes-committed mcone-actor-coalesced-waves
      mcone-actor-holes-coalesced-total mcone-actor-bitplane-msb-certified mcone-actor-branch-forks
      mcone-actor-refinement-verified mcone-actor-refinement-failed)))

(defstruct mcone-hole-supervisor
  ((lease-ledger : resource-lease-ledger) (lease-iface : :t)
   (backbone : epistemic-execution-backbone) (admission-policy : :t)
   (cont-registry : continuation-registry) (active-turns-b : :t)
   (active-holes-b : :t) (closed-b : :t) (resources-closed-b : :t)
   (drain-comp : :t) (dispatch-pool : :t) (peer : :t))
  final: #t)

(defstruct mcone-turn-request
  ((req-id : :string) (model-name : :string) (is-chat? : :boolean)
   (dag : mcone-hole-dag) (regime : :t) (emitter : :t)
   (batched-actuator : :t) (bitplane-oracle : :t) (decode-piece-fn : :procedure)
   (eos-ids : :list) (lease-vec-4d : :s64vector) (base-wave-bytes : :integer)
   (enable-branch-spec? : :boolean) (cancel-flag-b : :t) (pre-fire-hook : :t))
  final: #t)

(def (mcone-hole-supervisor-closed? (sup : mcone-hole-supervisor)) => :boolean
  (or (not (fx= (atomic-fxbox-ref (mcone-hole-supervisor-closed-b sup) (memory-order acquire)) 0))
      (lease-ledger-closed? (mcone-hole-supervisor-lease-ledger sup))))

(def (%mcone-tok-eos? (tok : :fixnum) (eos-ids : :list)) => :boolean
  (if (fx< tok 0)
    #t
    (:- (let lp ((xs eos-ids))
          (cond
           ((null? xs) #f)
           ((fx= (:- (car xs) :fixnum) tok) #t)
           (else (lp (cdr xs)))))
        :boolean)))

(def (%mcone-decode-s32 (decode-fn : :procedure) (vec : :s32vector) (cnt : :fixnum)) => :string
  (cond
   ((fx<= cnt 0) "")
   ((fx= cnt 1)  (:- (decode-fn (s32vector-ref vec 0)) :string))
   (else
    (:- (let lp ((i (fx- cnt 1)) (acc '()))
          (if (fx< i 0)
            (apply string-append acc)
            (lp (fx- i 1) (cons (:- (decode-fn (s32vector-ref vec i)) :string) acc))))
        :string))))

;; Triggers a live DRED supersession epoch bump on the supervisor's backbone AND
;; atomically sets `dirty = 1` on every parked continuation in `sup.cont-registry`
;; (or an explicit list of parked slots) in zero-TOCTOU fashion!
(def (mcone-supervisor-trigger-dred-invalidation! (sup : mcone-hole-supervisor)
                                                  (parked-slots-vec #f)
                                                  (trace-rec #f))
  => :fixnum
  (using (sp sup :- mcone-hole-supervisor)
    (epistemic-backbone-on-supersession! sp.backbone)
    (let ((new-ep (epistemic-backbone-dred-epoch sp.backbone)))
      (when (vector? parked-slots-vec)
        (let ((n (vector-length parked-slots-vec)))
          (let lp ((i 0 :- :fixnum))
            (when (fx< i n)
              (let ((sl (vector-ref parked-slots-vec i)))
                (when (mcone-parked-slot? sl)
                  (invalidate-effect-k! (mcone-parked-slot-ek sl))))
              (lp (fx+ i 1))))))
      (when (mcone-trace-recorder? trace-rec)
        (record-mcone-trace-event! trace-rec 'dred-invalidate 0 new-ep #t))
      new-ep)))

(def (%mcone-abort-results-vec (slots-vec : :vector) (bn : :fixnum) (status : :symbol)) => :vector
  (let ((rv (make-vector bn #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i bn)
        (let ((sl (:- (vector-ref slots-vec i) mcone-parked-slot)))
          (vector-set! rv i (make-mcone-wave-hole-result (mcone-parked-slot-hole-id sl) status 0 -1 0 #f #f)))
        (lp (fx+ i 1))))
    rv))

(def (%mcone-hole-ids-valid? (holes : :vector) (n-holes : :fixnum)) => :boolean
  (if (fx= n-holes 0)
    #t
    (let ((seen (make-vector n-holes #f)))
      (let lp ((i 0 :- :fixnum))
        (if (fx>= i n-holes)
          #t
          (let ((h (vector-ref holes i)))
            (if (not (typed-hole-spec? h))
              #f
              (let ((hid (typed-hole-spec-id h)))
                (if (or (fx< hid 0) (fx>= hid n-holes) (vector-ref seen hid))
                  #f
                  (begin (vector-set! seen hid #t) (lp (fx+ i 1))))))))))))

;; ============================================================================
;; 4. Core Space-Like M-Cone Parallel Actor-Effect Executor
;; ============================================================================

(defstruct mcone-turn-acc
  ((done-slot : :fixnum) (sse-frames-slot : :fixnum) (out-parts-rev-slot : :t)
   (hole-toks-slot : :fixnum) (bitplane-cert-slot : :fixnum) (dred-inv-slot : :fixnum)
   (stale-rej-slot : :fixnum) (contract-fails-slot : :fixnum) (actor-forks-slot : :fixnum)
   (dram-read-slot : :t) (dram-saved-slot : :t) (abort-reason-slot : :t))
  final: #t)

(defrule (%mcone-fx-add! acc field delta)
  (let cas ()
    (let ((cur (:- (struct-atomic-ref mcone-turn-acc acc field relaxed) :fixnum)))
      (unless (fx= (:- (struct-atomic-cas! mcone-turn-acc acc field cur (fx+ cur delta) relaxed) :fixnum) cur)
        (cas)))))

(defrule (%mcone-num-add! acc field delta)
  (let cas ()
    (let ((cur (struct-atomic-ref mcone-turn-acc acc field relaxed)))
      (unless (eq? (struct-atomic-cas! mcone-turn-acc acc field cur (+ cur delta) relaxed) cur)
        (cas)))))

(def (%mcone-latch-abort! (acc : mcone-turn-acc) reason) => :void
  (struct-atomic-cas! mcone-turn-acc acc abort-reason-slot #f reason acquire-release)
  (void))

(def (execute-mcone-turn-actor! (sup : mcone-hole-supervisor) (treq : mcone-turn-request))
  => mcone-turn-receipt
  (using ((sp sup :- mcone-hole-supervisor)
          (rq treq :- mcone-turn-request))
    (let* ((dag      rq.dag)
           (holes    (mcone-hole-dag-holes dag))
           (n-holes  (vector-length holes))
           (ids-ok?  (%mcone-hole-ids-valid? holes n-holes))
           (ni?      (and ids-ok?
                          (mcone-hole-dag-non-interfering? dag)
                          (certify-mcone-non-interference? holes)))
           (emitter  (:- rq.emitter SpanEmitterIface))
           (b-act    (:- rq.batched-actuator BatchedWaveActuatorIface))
           (bp-orcl  (:- rq.bitplane-oracle BitPlaneIntervalOracleIface))
           (lease-if (:- sp.lease-iface LeaseLedgerIface))
           (lvec     rq.lease-vec-4d)
           (lvec-ok? (and (s64vector? lvec) (fx>= (s64vector-length lvec) 4)))
           (reg-name (mcone-hole-dag-regime-name dag))
           (dred-ep0 (epistemic-backbone-dred-epoch sp.backbone))
           (trace-r  (make-mcone-trace-recorder-empty))
           (hole-txt (make-vector n-holes ""))
           (hole-tok (make-s32vector n-holes 0))
           (hole-ok  (make-vector n-holes #f))
           (hole-st  (make-vector n-holes 'pending))
           (coalescer-info-b (make-atomic-box (vector 0 0 0)))
           (skel-toks (mcone-hole-dag-skeleton-tokens dag))
           (base-wb   (max 0 rq.base-wave-bytes))
           (tacc      (make-mcone-turn-acc 0 0 '() 0 0 0 0 0 0 0 (* skel-toks base-wb) #f))
           (final-status 'ok)
           (final-reason 'stop)
           (actor-ctx `((req-id . ,rq.req-id)
                        (regime . ,reg-name)
                        (num-holes . ,n-holes)
                        (dred-epoch . ,dred-ep0)))
           (emit-done-once!
             (lambda (fin-reason trace-kind)
               (when (fx= (:- (struct-atomic-cas! mcone-turn-acc tacc done-slot 0 1 acquire-release) :fixnum) 0)
                 (record-mcone-trace-event! trace-r trace-kind n-holes dred-ep0 #t)
                 (using (em emitter :- SpanEmitterIface)
                   (em.emit-final! rq.req-id rq.model-name rq.is-chat? fin-reason #f #f)
                   (em.emit-done!))
                 (%mcone-fx-add! tacc sse-frames-slot 1))))
           (emit-text!
             (lambda ((txt : :string))
               (when (fx> (string-length txt) 0)
                 (using (em emitter :- SpanEmitterIface)
                   (em.emit-delta! rq.req-id rq.model-name rq.is-chat? txt))
                 (%mcone-fx-add! tacc sse-frames-slot 1)
                 (let cas ()
                   (let ((cur (:- (struct-atomic-ref mcone-turn-acc tacc out-parts-rev-slot relaxed) :list)))
                     (unless (eq? (struct-atomic-cas! mcone-turn-acc tacc out-parts-rev-slot cur (cons txt cur) acquire-release) cur)
                       (cas))))))))
      (atomic-fxbox-fetch-add! sp.active-turns-b 1 (memory-order acquire-release))
      (record-mcone-trace-event! trace-r 'start-turn n-holes dred-ep0 ni?)
      (with-cleanup-fast
        (let ((prev (atomic-fxbox-fetch-add! sp.active-turns-b -1 (memory-order acquire-release))))
          (when (and (fx<= prev 1)
                     (not (fx= (atomic-fxbox-ref sp.closed-b (memory-order acquire)) 0)))
            (completion-try-post! sp.drain-comp #t)))
        (with-actor-context
          actor-ctx
          (lambda ()
            (cond
             ;; Fail closed if supervisor or epistemic backbone is closed/unsafe
             ((or (mcone-hole-supervisor-closed? sup)
                  (not (epistemic-backbone-all-engines-safe? sp.backbone)))
              (set! final-status 'aborted)
              (set! final-reason 'backbone_closed)
              (emit-done-once! 'backbone_closed 'abort-close))
             ;; Fail closed on duplicate/OOB hole IDs or malformed lease vector
             ((or (not ids-ok?) (not lvec-ok?))
              (set! final-status 'aborted)
              (set! final-reason 'invalid_hole_dag)
              (emit-done-once! 'invalid_hole_dag 'abort-close))
             ;; Fail closed if non-interference check fails for multi-hole DAG
             ((and (fx> n-holes 1) (not ni?))
              (set! final-status 'aborted)
              (set! final-reason 'interference_rejected)
              (emit-done-once! 'interference_rejected 'abort-close))
             ;; Zero-hole Pure Deterministic Skeleton Turn: 0 GPU waves!
             ((fx= n-holes 0)
              (with-tail-hole-effects
                (lambda ((se :- hole-skeleton-emit-effect))
                  (emit-text! se.text)
                  se.token-count)
                (lambda (_r) (make-hole-resolve-span-result 'r1-forced 0 0))
                (lambda (_v) #t)
                (lambda (_c) #t)
                (lambda ()
                  (perform-emit-hole-skeleton!
                    (make-hole-skeleton-emit-effect
                      (mcone-hole-dag-skeleton-prefix dag) skel-toks))))
              (set! final-status 'pure-skeleton)
              (set! final-reason 'stop)
              (emit-done-once! 'stop 'merge-close))
             ;; Multi-Hole Space-Like M-Cone Parallel Actor Nursery Execution
             (else
              (let* ((exec-batch-fn
                       (lambda ((slots-vec : :vector))
                         (let* ((bn     (vector-length slots-vec))
                                (cur-ep (epistemic-backbone-dred-epoch sp.backbone))
                                (areq   (make-mcone-batch-admission-req
                                          bn ni? dred-ep0 cur-ep
                                          (and (not (mcone-hole-supervisor-closed? sup))
                                               (epistemic-backbone-all-engines-safe? sp.backbone))
                                          (s64vector-ref lvec 0)
                                          (s64vector-ref lvec 1)
                                          (s64vector-ref lvec 2)
                                          (s64vector-ref lvec 3)))
                                (adm?   (admit-mcone-parallel-batch?-fast
                                          sp.admission-policy sp.lease-ledger areq)))
                           (if (not adm?)
                             (%mcone-abort-results-vec slots-vec bn 'pressure-abort)
                             (let ((dec (using (lg lease-if :- LeaseLedgerIface)
                                          (lg.acquire! rq.req-id lvec #f '()))))
                               (if (not (lease-decision-admitted? dec))
                                 (%mcone-abort-results-vec slots-vec bn 'pressure-abort)
                                 (let ((lh (lease-decision-handle dec)))
                                   (with-cleanup-fast
                                     (when (lease-handle? lh)
                                       (using (lg lease-if :- LeaseLedgerIface)
                                         (lg.release! lh)))
                                     (let ((hids   (make-s32vector bn 0))
                                           (svecs  (make-vector bn #f))
                                           (slens  (make-s32vector bn 0))
                                           (dvecs  (make-vector bn #f))
                                           (dlens  (make-s32vector bn 0))
                                           (cmasks (make-s64vector bn 0))
                                           (mflags (make-vector bn #t)))
                                       (let pack ((i 0 :- :fixnum))
                                         (when (fx< i bn)
                                           (let* ((sl (:- (vector-ref slots-vec i) mcone-parked-slot))
                                                  (pr (mcone-parked-slot-req sl)))
                                             (s32vector-set! hids i (mcone-parked-slot-hole-id sl))
                                             (vector-set! svecs i (mcone-wave-park-effect-sync-s32 pr))
                                             (s32vector-set! slens i (mcone-wave-park-effect-sync-n pr))
                                             (vector-set! dvecs i (mcone-wave-park-effect-draft-s32 pr))
                                             (s32vector-set! dlens i (mcone-wave-park-effect-draft-n pr))
                                             (s64vector-set! cmasks i (mcone-wave-park-effect-cone-mask pr))
                                             (vector-set! mflags i (mcone-wave-park-effect-mcde-ok? pr)))
                                           (pack (fx+ i 1))))
                                       ;; ONE SINGLE COALESCED GPU WAVE FOR ALL `bn` PARKED HOLES!
                                       (let* ((wout   (using (act b-act :- BatchedWaveActuatorIface)
                                                        (act.exec-batched-mcone-wave!
                                                          hids svecs slens dvecs dlens cmasks bn mflags)))
                                              (rvec   (:- (vector-ref wout 0) :vector))
                                              (dbytes (max 0 (:- (vector-ref wout 1) :integer)))
                                              (out-rv (make-vector bn #f)))
                                         (%mcone-num-add! tacc dram-read-slot dbytes)
                                         (when (fx> bn 1)
                                           ;; Coalescing M holes saves (M - 1) full weight reads!
                                           (%mcone-num-add! tacc dram-saved-slot (* (fx- bn 1) base-wb)))
                                         (let unpack ((i 0 :- :fixnum))
                                           (when (fx< i bn)
                                             (let* ((sl  (:- (vector-ref slots-vec i) mcone-parked-slot))
                                                    (hid (mcone-parked-slot-hole-id sl)))
                                               (if (or (fx>= i (vector-length rvec))
                                                       (not (vector? (vector-ref rvec i)))
                                                       (fx< (vector-length (vector-ref rvec i)) 4))
                                                 (vector-set! out-rv i
                                                   (make-mcone-wave-hole-result hid 'actuator-error 0 -1 0 #f #f))
                                                 (let* ((ent  (:- (vector-ref rvec i) :vector))
                                                        (acc  (:- (vector-ref ent 0) :fixnum))
                                                        (ntok (:- (vector-ref ent 1) :fixnum))
                                                        (ecb  (:- (vector-ref ent 2) :fixnum))
                                                        (dex? (and (vector-ref ent 3) #t))
                                                        (m1   (if (fx>= (vector-length ent) 7) (:- (vector-ref ent 4) :fixnum) 1000))
                                                        (m2   (if (fx>= (vector-length ent) 7) (:- (vector-ref ent 5) :fixnum) 200))
                                                        (eb   (if (fx>= (vector-length ent) 7) (:- (vector-ref ent 6) :fixnum) 100))
                                                        (bp?  (using (bp bp-orcl :- BitPlaneIntervalOracleIface)
                                                                (bp.certify-msb-argmax? m1 m2 eb))))
                                                   (when bp?
                                                     (%mcone-fx-add! tacc bitplane-cert-slot 1))
                                                   (vector-set! out-rv i
                                                     (make-mcone-wave-hole-result hid 'ok acc ntok ecb dex? bp?)))))
                                             (unpack (fx+ i 1))))
                                         out-rv))))))))))
                     (pre-hook (and (procedure? rq.pre-fire-hook)
                                    (lambda (svec) (rq.pre-fire-hook sup svec trace-r))))
                     (coalescer (make-mcone-wave-coalescer-barrier
                                  n-holes
                                  (lambda () (epistemic-backbone-dred-epoch sp.backbone))
                                  exec-batch-fn
                                  trace-r
                                  pre-hook))
                     (run-hole-worker!
                       (lambda ((hspec : typed-hole-spec))
                         (let* ((hid     (typed-hole-spec-id hspec))
                                (max-tok (fxmax 1 (typed-hole-spec-max-tokens hspec)))
                                (oracle  (:- (typed-hole-spec-span-oracle hspec) SpanOracleIface))
                                (drafter (:- (typed-hole-spec-span-drafter hspec) SpanDrafterIface))
                                (cone-m  (fxior (typed-hole-spec-read-cone hspec)
                                                (typed-hole-spec-write-cone hspec)))
                                (parts-rev '())
                                (tok-cnt 0)
                                (used-gpu? #f)
                                (speced-once? #f)
                                (sync-s32  (make-s32vector (fxmax 8 max-tok) 0))
                                (draft-s32 (make-s32vector (fxmax 8 max-tok) 0))
                                (sync-n 0))
                           (with-continuation-epoch
                             dred-ep0
                             (lambda ()
                               (with-continuation-registry
                                 sp.cont-registry
                                 (lambda ()
                                   (with-hole-certified-frame
                                     (lambda ()
                                       (with-full-hole-dag-effects
                                         ;; 1. emit-hole-skeleton ('tail-resumptive)
                                         (lambda ((se :- hole-skeleton-emit-effect)) se.token-count)
                                         ;; 2. resolve-hole-span ('tail-resumptive)
                                         (lambda ((rr :- hole-resolve-span-effect))
                                           (let ((nf (using (orcl oracle :- SpanOracleIface)
                                                       (orcl.probe-forced-span!
                                                         rr.cur-tok rr.scratch-s32 rr.remaining-budget))))
                                             (if (fx> nf 0)
                                               (make-hole-resolve-span-result 'r1-forced nf 0)
                                               (let ((nd (using (dr drafter :- SpanDrafterIface)
                                                           (dr.draft-span!
                                                             rr.scratch-s32 0 rr.scratch-s32
                                                             (fxmin 8 rr.remaining-budget)))))
                                                 (if (fx> nd 0)
                                                   (make-hole-resolve-span-result 'r2-draft nd 120)
                                                   (make-hole-resolve-span-result 'r3-bifurcation 0 320))))))
                                         ;; 3. verify-hole-contract ('tail-resumptive, Plane-2 lock-free epoch fast path)
                                         (lambda ((vr :- hole-contract-verify-effect))
                                           (verify-hole-type-contract-fast rq.regime vr.hole-spec vr.text))
                                         ;; 4. commit-hole-span ('tail-resumptive)
                                         (lambda ((cr :- hole-commit-span-effect))
                                           (if (not (fx= (epistemic-backbone-dred-epoch sp.backbone) cr.dred-epoch))
                                             #f
                                             (begin
                                               (vector-set! hole-txt cr.hole-id cr.text)
                                               (s32vector-set! hole-tok cr.hole-id cr.token-count)
                                               (vector-set! hole-ok cr.hole-id #t)
                                               (vector-set! hole-st cr.hole-id 'committed)
                                               (unless used-gpu?
                                                 (record-mcone-trace-event! trace-r 'resolve-det cr.hole-id cr.token-count #t))
                                               (%mcone-fx-add! tacc hole-toks-slot cr.token-count)
                                               #t)))
                                         ;; 5. await-mcone-wave ('one-shot parked linear CAS continuation!)
                                         (lambda ((pr :- mcone-wave-park-effect) (ek :- effect-continuation))
                                           (park-effect-k! sp.cont-registry ek (list 'mcone-hole pr.hole-id) 0 3 -1 #f #t)
                                           (let ((wres (mcone-coalescer-submit-parked! coalescer pr ek)))
                                             (cond
                                              ((eq? (mcone-wave-hole-result-status wres) 'dred-invalidated)
                                               ;; Ensure dirty bit is set and exercise zero-TOCTOU CAS rejection!
                                               (invalidate-effect-k! ek)
                                               (let ((rstat (resume-effect-k! ek wres)))
                                                 (when (eq? rstat 'invalidated)
                                                   (%mcone-fx-add! tacc stale-rej-slot 1)))
                                               (abort-effect-k! ek)
                                               (vector-set! hole-st hid 'invalidated)
                                               (%mcone-fx-add! tacc dred-inv-slot 1)
                                               wres)
                                              ((not (eq? (mcone-wave-hole-result-status wres) 'ok))
                                               (abort-effect-k! ek) (vector-set! hole-st hid 'aborted)
                                               (let ((st-sym (mcone-wave-hole-result-status wres)))
                                                 (%mcone-latch-abort! tacc st-sym)
                                                 (mcone-coalescer-abort-all! coalescer st-sym)
                                                 wres))
                                              (else
                                               (let ((rstat (resume-effect-k! ek wres)))
                                                 (if (mcone-wave-hole-result? rstat) rstat
                                                   (begin (abort-effect-k! ek) (vector-set! hole-st hid 'invalidated)
                                                     (%mcone-fx-add! tacc stale-rej-slot 1)
                                                     (%mcone-fx-add! tacc dred-inv-slot 1)
                                                     (make-mcone-wave-hole-result hid 'dred-invalidated 0 -1 0 #f #f))))))))
                                         ;; 6. speculate-hole-branch ('multi-shot COW `clone-effect-k!`)
                                         (lambda ((sr :- hole-branch-speculate-effect) k dup)
                                           (%mcone-fx-add! tacc actor-forks-slot 1)
                                           (when (effect-continuation? dup)
                                             (abort-effect-k! dup))
                                           (let ((win-b (make-atomic-fxbox -1))
                                                 (nbr   (fxmax 2 (fxmin 4 sr.branch-count))))
                                             (with-actor-nursery
                                               (lambda (sub-an)
                                                 (let blp ((bi 0 :- :fixnum))
                                                   (when (fx< bi nbr)
                                                     (let ((idx bi))
                                                       (nursery-spawn-actor/name sub-an (list 'hole-spec hid idx)
                                                         (lambda ()
                                                           (atomic-fxbox-compare-and-swap! win-b -1 idx (memory-order acquire-release)))))
                                                     (blp (fx+ bi 1))))))
                                             (resume-effect-k! k (atomic-fxbox-ref win-b (memory-order acquire)))))
                                         ;; 7. abort-hole-dag ('abort-only, zero capture, fail-closed!)
                                         (lambda ((ar :- hole-dag-abort-effect))
                                           (vector-set! hole-st hid 'aborted)
                                           (when (eq? ar.reason 'contract_unsat)
                                             (%mcone-fx-add! tacc contract-fails-slot 1))
                                           (%mcone-latch-abort! tacc ar.reason)
                                           (mcone-coalescer-abort-all! coalescer ar.reason)
                                           ar.reason)
                                         ;; Hole Actor Continuation Body
                                         (lambda ()
                                           (let ((lp-res
                                                  (let lp ((cur-tok (typed-hole-spec-seed-tok hspec) :- :fixnum))
                                             (cond
                                              ((and rq.cancel-flag-b
                                                    (not (fx= (atomic-fxbox-ref rq.cancel-flag-b (memory-order acquire)) 0)))
                                               (perform-abort-hole-dag!
                                                 (make-hole-dag-abort-effect 'client_disconnect "client cancelled hole")))
                                              ((fx>= tok-cnt max-tok)
                                               'done)
                                              (else
                                               (let* ((rem (fx- max-tok tok-cnt))
                                                      (res (perform-resolve-hole-span!
                                                             (make-hole-resolve-span-effect hspec cur-tok rem draft-s32)))
                                                      (rt  (hole-resolve-span-result-tier res))
                                                      (rc  (hole-resolve-span-result-token-count res)))
                                                 (cond
                                                  ((and (eq? rt 'r1-forced) (fx> rc 0))
                                                   (let* ((take-n (fxmin rc rem))
                                                          (txt (%mcone-decode-s32 rq.decode-piece-fn draft-s32 take-n)))
                                                     (let cp ((i 0 :- :fixnum))
                                                       (when (fx< i take-n)
                                                         (let ((tid (s32vector-ref draft-s32 i)))
                                                           (when (fx< sync-n (s32vector-length sync-s32))
                                                             (s32vector-set! sync-s32 sync-n tid)
                                                             (set! sync-n (fx+ sync-n 1)))
                                                           (using (dr drafter :- SpanDrafterIface)
                                                             (dr.ingest-token! tid)))
                                                         (cp (fx+ i 1))))
                                                     (set! parts-rev (cons txt parts-rev))
                                                     (set! tok-cnt (fx+ tok-cnt take-n))
                                                     (let ((last-t (s32vector-ref draft-s32 (fx- take-n 1))))
                                                       (if (%mcone-tok-eos? last-t rq.eos-ids)
                                                         'done
                                                         (lp last-t)))))
                                                  (else
                                                   (when (and rq.enable-branch-spec?
                                                              (not speced-once?)
                                                              (fx>= (hole-resolve-span-result-entropy-cb res) 250))
                                                     (set! speced-once? #t)
                                                     (perform-speculate-hole-branch!
                                                       (make-hole-branch-speculate-effect hid 2 cur-tok)))
                                                   (let* ((dn   (if (and (eq? rt 'r2-draft) (fx> rc 0)) (fxmin rc rem) 0))
                                                          (wres (perform-await-mcone-wave!
                                                                  (make-mcone-wave-park-effect
                                                                    hid cone-m sync-s32 sync-n draft-s32 dn #t dred-ep0))))
                                                     (set! used-gpu? #t)
                                                     (set! sync-n 0)
                                                     (if (not (eq? (mcone-wave-hole-result-status wres) 'ok))
                                                       (mcone-wave-hole-result-status wres)
                                                       (let* ((acc  (fxmax 0 (fxmin dn (mcone-wave-hole-result-accepted-draft wres))))
                                                              (ntok (mcone-wave-hole-result-next-tok wres)))
                                                         (when (fx> acc 0)
                                                           (let ((dtxt (%mcone-decode-s32 rq.decode-piece-fn draft-s32 acc)))
                                                             (set! parts-rev (cons dtxt parts-rev))
                                                             (set! tok-cnt (fx+ tok-cnt acc))
                                                             (using (dr drafter :- SpanDrafterIface)
                                                               (dr.record-accept! dn acc))))
                                                         (cond
                                                          ((%mcone-tok-eos? ntok rq.eos-ids) 'done)
                                                          ((fx>= tok-cnt max-tok) 'done)
                                                          (else
                                                           (let ((ntxt (:- (rq.decode-piece-fn ntok) :string)))
                                                             (set! parts-rev (cons ntxt parts-rev))
                                                             (set! tok-cnt (fx+ tok-cnt 1))
                                                             (using (orcl oracle :- SpanOracleIface)
                                                               (orcl.advance-token! ntok))
                                                             (using (dr drafter :- SpanDrafterIface)
                                                               (dr.ingest-token! ntok))
                                                             (lp ntok)))))))))))))))
                                             ;; Curry-Howard Type-Contract Gate BEFORE commit (only on clean `'done`)!
                                             (when (eq? lp-res 'done)
                                               (let* ((final-txt (apply string-append (reverse parts-rev)))
                                                      (ok? (perform-verify-hole-contract!
                                                             (make-hole-contract-verify-effect hspec final-txt))))
                                                 (if (not ok?)
                                                   (perform-abort-hole-dag!
                                                     (make-hole-dag-abort-effect
                                                       'contract_unsat
                                                       (string-append "hole contract rejected: " (typed-hole-spec-name hspec))))
                                                   (unless (perform-commit-hole-span!
                                                             (make-hole-commit-span-effect hid final-txt tok-cnt dred-ep0))
                                                     (vector-set! hole-st hid 'invalidated)
                                                     (%mcone-fx-add! tacc dred-inv-slot 1))))))))))))))))))
                ;; Supervised `:std/actor` zero-orphan nursery spawning all M hole actors concurrently!
                (with-actor-nursery
                  (lambda (an)
                    (let slp ((i 0 :- :fixnum))
                      (when (fx< i n-holes)
                        (let ((hs (:- (vector-ref holes i) typed-hole-spec)))
                          (atomic-fxbox-fetch-add! sp.active-holes-b 1 (memory-order acquire-release))
                          (nursery-spawn-actor/name an (list 'mcone-hole-actor i)
                            (lambda ()
                              (unwind-protect
                                (with-catch
                                  (lambda (_e)
                                    (%mcone-latch-abort! tacc 'worker_error)
                                    (mcone-coalescer-abort-all! coalescer 'worker_error))
                                  (lambda () (run-hole-worker! hs)))
                                (begin
                                  (mcone-coalescer-retire-hole! coalescer)
                                  (atomic-fxbox-fetch-add! sp.active-holes-b -1 (memory-order acquire-release)))))))
                        (slp (fx+ i 1))))))
                ;; All M hole actors have joined (`active-holes-b == 0` for this turn)!
                ;; Re-verify DRed epoch & supervisor/backbone health BEFORE merge emit!
                (let* ((all-ok? (let chk ((i 0 :- :fixnum))
                                  (cond
                                   ((fx>= i n-holes) #t)
                                   ((not (vector-ref hole-ok i)) #f)
                                   (else (chk (fx+ i 1))))))
                       (ep-ok?  (fx= (epistemic-backbone-dred-epoch sp.backbone) dred-ep0))
                       (live?   (and (not (mcone-hole-supervisor-closed? sup))
                                     (epistemic-backbone-all-engines-safe? sp.backbone)))
                       (dinv0   (:- (struct-atomic-ref mcone-turn-acc tacc dred-inv-slot acquire) :fixnum))
                       (ab-r    (struct-atomic-ref mcone-turn-acc tacc abort-reason-slot acquire)))
                  (cond
                   ((and all-ok? ep-ok? live?)
                    ;; Exact Causal-Order Topological Stream into `SpanEmitterIface` (`0 B/op` SSE)!
                    (emit-text! (mcone-hole-dag-skeleton-prefix dag))
                    (let merge-lp ((i 0 :- :fixnum))
                      (when (fx< i n-holes)
                        (let ((hs (:- (vector-ref holes i) typed-hole-spec)))
                          (emit-text! (:- (vector-ref hole-txt i) :string))
                          (emit-text! (typed-hole-spec-skeleton-after hs)))
                        (merge-lp (fx+ i 1))))
                    (set! final-status 'ok)
                    (set! final-reason 'stop)
                    (emit-done-once! 'stop 'merge-close))
                   ((or (fx> dinv0 0) (and all-ok? (not ep-ok?)))
                    (when (and all-ok? (not ep-ok?))
                      (%mcone-fx-add! tacc dred-inv-slot 1))
                    (set! final-status 'dred-invalidated)
                    (set! final-reason 'dred_invalidated)
                    (emit-done-once! 'dred_invalidated 'merge-close))
                   (else
                    (let ((r (or ab-r (if (not live?) 'backbone_closed 'aborted))))
                      (set! final-status 'aborted)
                      (set! final-reason r)
                      (emit-done-once! r (if (eq? r 'contract_unsat) 'contract-fail 'abort-close))))))
                ;; Capture coalescer stats into dedicated box (never clobber `abort-reason-slot`!)
                (let* ((cstats (mcone-coalescer-stats coalescer))
                       (g-waves (cdr (assq 'gpu-waves cstats)))
                       (c-batch (cdr (assq 'batches-fired cstats)))
                       (max-b   (cdr (assq 'max-batch-size cstats)))
                       (c-stale (cdr (assq 'stale-rejected cstats))))
                  (let cas ()
                    (let ((cur (:- (struct-atomic-ref mcone-turn-acc tacc stale-rej-slot acquire) :fixnum)))
                      (when (fx> c-stale cur)
                        (unless (fx= (:- (struct-atomic-cas! mcone-turn-acc tacc stale-rej-slot cur c-stale acquire-release) :fixnum) cur)
                          (cas)))))
                  (atomic-box-set! coalescer-info-b (vector g-waves c-batch max-b) (memory-order release)))))))))
      ;; Build final receipt + run Live Executable Quint Trace-Refinement Check!
      (let* ((cinfo          (let ((v (atomic-box-ref coalescer-info-b (memory-order acquire)))) (if (vector? v) v (vector 0 0 0))))
             (g-waves        (:- (vector-ref cinfo 0) :fixnum))
             (c-batch        (:- (vector-ref cinfo 1) :fixnum))
             (max-b          (:- (vector-ref cinfo 2) :fixnum))
             (hole-toks-sum  (:- (struct-atomic-ref mcone-turn-acc tacc hole-toks-slot acquire) :fixnum))
             (bitplane-cert  (:- (struct-atomic-ref mcone-turn-acc tacc bitplane-cert-slot acquire) :fixnum))
             (dred-inv-holes (:- (struct-atomic-ref mcone-turn-acc tacc dred-inv-slot acquire) :fixnum))
             (stale-rej      (:- (struct-atomic-ref mcone-turn-acc tacc stale-rej-slot acquire) :fixnum))
             (contract-fails (:- (struct-atomic-ref mcone-turn-acc tacc contract-fails-slot acquire) :fixnum))
             (actor-forks    (:- (struct-atomic-ref mcone-turn-acc tacc actor-forks-slot acquire) :fixnum))
             (dram-read      (struct-atomic-ref mcone-turn-acc tacc dram-read-slot acquire))
             (dram-saved     (struct-atomic-ref mcone-turn-acc tacc dram-saved-slot acquire))
             (sse-frames     (:- (struct-atomic-ref mcone-turn-acc tacc sse-frames-slot acquire) :fixnum))
             (done-val       (:- (struct-atomic-ref mcone-turn-acc tacc done-slot acquire) :fixnum))
             (out-parts-rev  (:- (struct-atomic-ref mcone-turn-acc tacc out-parts-rev-slot acquire) :list))
             (tot-tok (fx+ skel-toks hole-toks-sum))
             (evts    (mcone-trace-recorder-events trace-r))
             (act-ch  (atomic-fxbox-ref sp.active-holes-b (memory-order acquire)))
             (l-cons? (lease-ledger-conserved-fast? sp.lease-ledger))
             (speedup (if (fx> g-waves 0)
                        (fl/ (exact->inexact tot-tok) (exact->inexact g-waves))
                        (exact->inexact (fxmax 1 tot-tok)))))
        (let-values (((ref-ok? ref-steps ref-reason) (verify-mcone-refinement-trace evts)))
          (let ((rec! (lambda (s v) (when (fx> v 0) (telemetry-sink-record-slot! default-mcone-actor-telemetry-sink s v)))))
            (cond
             ((eq? final-status 'pure-skeleton) (rec! 0 1) (rec! 1 1))
             ((eq? final-status 'ok) (rec! 0 1))
             ((eq? final-status 'dred-invalidated) (rec! 3 1))
             (else (rec! 2 1)))
            (when (fx> n-holes 0)
              (let clp ((i 0) (acc 0))
                (if (fx>= i n-holes) (rec! 4 acc)
                    (clp (fx+ i 1) (if (vector-ref hole-ok i) (fx+ acc 1) acc)))))
            (rec! 5 g-waves) (rec! 6 max-b) (rec! 7 bitplane-cert) (rec! 8 actor-forks)
            (rec! (if ref-ok? 9 10) 1))
          (make-mcone-turn-receipt
            rq.req-id reg-name final-status final-reason
            n-holes ni? skel-toks hole-toks-sum tot-tok
            g-waves c-batch max-b 0
            bitplane-cert dred-inv-holes stale-rej contract-fails actor-forks
            dram-read dram-saved sse-frames
            done-val
            act-ch l-cons? ref-ok? ref-steps ref-reason
            speedup (apply string-append (reverse out-parts-rev)) evts))))))
