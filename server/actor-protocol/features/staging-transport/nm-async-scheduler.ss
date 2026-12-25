;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Pinned-Carrier True N:M SRFI-226 One-Shot Delimited-Continuation
;;; Async Staging Scheduler (`nm-async-scheduler.ss`).
;;;
;;; Multiplexes `N` logical staging actors over `M` Gambit SMP carriers with:
;;;   - `0` pinned OS carriers (`actor-staging-nonblocking-pinned-carriers`),
;;;   - `0` `thread-sleep!`, `0` OS mutexes, `0` `##continuation-frame` STW GC,
;;;   - multi-hop non-blocking UC-drop -> idempotent IP-escape resumption,
;;;   - 120Hz VSync-bounded micro-quantum harvesting (`<= 32` normal, `<= 8` tight, `0` closed),
;;;   - atomic lock-free Tree-Race cancellation with strictly-once arena slot release.
;;;
;;; Formal grounding:
;;;   - `dev/proofs/lean/FabricBackendsAndOneshotSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotSpec.lean`
;;;   - `std/lease/actor-staging-dispatch-law.ss`

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/blind-interconnect-port-capability
                 +interconnect-max-harvest-budget+
                 +interconnect-status-ok+
                 +interconnect-status-ring-full+
                 +interconnect-status-uc-dropped+
                 +interconnect-status-qp-cap-evict+
                 interconnect-ep-post-doorbell!
                 interconnect-ep-harvest!)
        (only-in :tao3k/kontinuum/std/ops/control-ops
                 make-prompt-token
                 call-with-control-prompt
                 with-control-mark
                 current-control-marks
                 current-commit-barrier-depth)
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-nonblocking-pinned-carriers
                 actor-continuation-overlap-admissible?)
        (only-in :tao3k/kontinuum/kernel/ring-buffer/features/staging-arena/objects
                 +staging-law3-risk-cap-mnats+
                 staging-select-bucket-class
                 staging-bucket-frame-bytes
                 staging-compute-payload-fnv64
                 staging-arena-acquire-tx-offset!
                 staging-arena-release-tx-offset!
                 staging-arena-inflight-count)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/oneshot-io-ticket/objects
                 oneshot-io-ticket-bank
                 oneshot-io-ticket-bank-capacity
                 oneshot-ticket-slot
                 oneshot-ticket-epoch
                 oneshot-ticket-acquire!
                 oneshot-ticket-cancel!
                 oneshot-ticket-release!
                 oneshot-ticket-suspend-with-prompt!
                 oneshot-ticket-harvest-batch!
                 oneshot-ticket-inflight-count)
        "./objects.ss"
        "./shannon-roofline-policy.ss")

(export
  (struct-out staging-nm-async-scheduler)
  create-staging-nm-async-scheduler
  staging-nm-scheduler-active?
  staging-nm-scheduler-overlap-admissible?
  staging-nm-scheduler-run-actor!
  staging-nm-async-send-capsule!
  staging-nm-scheduler-cancel-ticket!
  staging-nm-scheduler-harvest-quantum!
  staging-nm-scheduler-drain-until-idle!
  staging-nm-scheduler-stats)

(def +staging-sched-mark-key+ 'kontinuum/staging/nm-async-scheduler)
(def +lease-lane-fast+ 0)
(def +lease-lane-ip+   1)
(def +lease-off-mask+  #x1FFFFFF)
(def +lease-epoch-mask+ #xFFFFF)

(def (%pack-slot-lease (epoch : :fixnum) (lane : :fixnum) (b-cls : :fixnum) (off : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left (fxand epoch +lease-epoch-mask+) 28)
         (fxarithmetic-shift-left (fxand lane 1) 27)
         (fxarithmetic-shift-left (fxand b-cls 3) 25)
         (fxand off +lease-off-mask+)))

(def (%lease-epoch (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 28) +lease-epoch-mask+))

(def (%lease-lane (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 27) 1))

(def (%lease-bcls (w : :fixnum)) => :fixnum
  (fxand (fxarithmetic-shift-right w 25) 3))

(def (%lease-off (w : :fixnum)) => :fixnum
  (fxand w +lease-off-mask+))

(defstruct staging-nm-async-scheduler
  ((endpoint            : staging-transport-endpoint)
   prompt-tag
   (slot-cap            : :fixnum)
   (slot-leases-afs     : :vector)      ; AtomicFxBox[slot-cap]: packed 48b (epoch|lane|bcls|off) or -1
   (slot-cleanups-abs   : :vector)      ; AtomicBox[slot-cap]: (epoch . cancel-thunk) or #f
   (parked-af           : AtomicFxBox)
   (suspended-total-af  : AtomicFxBox)
   (resumed-total-af    : AtomicFxBox)
   (cancelled-total-af  : AtomicFxBox)
   (sync-fallback-af    : AtomicFxBox)
   (ip-async-hops-af    : AtomicFxBox)
   (harvest-quanta-af   : AtomicFxBox))
  id: tao3k/kontinuum#staging-nm-async-scheduler
  final: #t)

(def (%make-af-vec (cap : :fixnum) (init : :fixnum)) => :vector
  (let ((v (make-vector cap #f)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! v i (make-atomic-fxbox init))
        (lp (fx+ i 1))))
    v))

(def (%make-ab-vec (cap : :fixnum) init) => :vector
  (let ((v (make-vector cap #f)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! v i (make-atomic-box init))
        (lp (fx+ i 1))))
    v))

(def (create-staging-nm-async-scheduler (ep : staging-transport-endpoint))
  => staging-nm-async-scheduler
  (let ((cap (oneshot-io-ticket-bank-capacity (staging-transport-endpoint-ticket-bank ep))))
    (make-staging-nm-async-scheduler
      ep
      (make-prompt-token 'staging-nm-async)
      cap
      (%make-af-vec cap -1)
      (%make-ab-vec cap #f)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; True iff running inside `staging-nm-scheduler-run-actor!` for `sched` with zero commit barriers.
(def (staging-nm-scheduler-active? (sched : staging-nm-async-scheduler)) => :boolean
  (and (fx= (current-commit-barrier-depth) 0)
       (let lp ((ms (current-control-marks +staging-sched-mark-key+)))
         (cond
           ((null? ms) #f)
           ((eq? (car ms) sched) #t)
           (else (lp (cdr ms)))))))

;; Pure Lean-bound overlap admissibility fused with unbypassable commit-barrier guard.
(def (staging-nm-scheduler-overlap-admissible?
       (t-io-us : :integer)
       (t-compute-us : :integer)) => :boolean
  (and (fx= (current-commit-barrier-depth) 0)
       (actor-continuation-overlap-admissible? t-io-us t-compute-us)))

(def (%release-packed-arena-slot! (e : staging-transport-endpoint) (packed : :fixnum)) => :void
  (using (ep e :- staging-transport-endpoint)
    (staging-arena-release-tx-offset!
      (if (fx= (%lease-lane packed) +lease-lane-ip+) ep.ip-geometry ep.fast-geometry)
      (%lease-bcls packed)
      (%lease-off packed)))
  (void))

;; Atomically bind single-word 48b lease `(epoch|lane|bcls|off)` + optional epoch-tagged cancel hook.
;; Uses lock-free helping if a freed predecessor epoch's lease word has not yet drained.
(def (%bind-slot-lease!
       (sched : staging-nm-async-scheduler)
       (ticket : :fixnum) (lane : :fixnum) (b-cls : :fixnum) (off : :fixnum)
       (on-cancel : :t := #f)) => :void
  (using (s sched :- staging-nm-async-scheduler)
    (let* ((slot   (oneshot-ticket-slot ticket))
           (tep    (oneshot-ticket-epoch ticket))
           (packed (%pack-slot-lease tep lane b-cls off))
           (laf    (:- (vector-ref s.slot-leases-afs slot) AtomicFxBox))
           (cab    (:- (vector-ref s.slot-cleanups-abs slot) AtomicBox)))
      (atomic-box-set! cab (if (procedure? on-cancel) (cons tep on-cancel) #f) (memory-order release))
      (let lp ()
        (let ((cur (atomic-fxbox-ref laf (memory-order acquire))))
          (if (fx= (atomic-fxbox-compare-and-swap! laf cur packed (memory-order acquire-release)) cur)
            (if (fx< cur 0)
              (atomic-fxbox-fetch-add! s.parked-af 1 (memory-order release))
              ;; Helped reclaim stale predecessor lease on this slot (net parked-af delta = 0).
              (%release-packed-arena-slot! s.endpoint cur))
            (lp))))))
  (void))

;; Epoch-guarded strictly-once drain of optional cancel cleanup hook for `ticket`.
(def (%drain-slot-cleanup! (sched : staging-nm-async-scheduler) (ticket : :fixnum) (invoke? : :boolean)) => :void
  (using (s sched :- staging-nm-async-scheduler)
    (let ((slot (oneshot-ticket-slot ticket))
          (tep  (oneshot-ticket-epoch ticket)))
      (when (and (fx>= ticket 0) (fx< slot s.slot-cap))
        (let* ((cab  (:- (vector-ref s.slot-cleanups-abs slot) AtomicBox))
               (cell (atomic-box-ref cab (memory-order acquire))))
          (when (and (pair? cell)
                     (fx= (:- (car cell) :fixnum) tep)
                     (eq? (atomic-box-compare-and-swap! cab cell #f (memory-order acquire-release)) cell)
                     invoke?)
            ((cdr cell)))))))
  (void))

;; Linearizable epoch-checked strictly-once release of arena slot lease bound to `ticket`.
;; Returns `#t` iff this caller won CAS `packed -> -1` for exact `ticket` epoch.
(def (%release-bound-slot!
       (sched : staging-nm-async-scheduler)
       (ticket : :fixnum)
       (invoke-cancel? : :boolean := #f)) => :boolean
  (using (s sched :- staging-nm-async-scheduler)
    (let ((slot (oneshot-ticket-slot ticket))
          (tep  (oneshot-ticket-epoch ticket)))
      (if (or (fx< ticket 0) (fx>= slot s.slot-cap))
        #f
        (let ((laf (:- (vector-ref s.slot-leases-afs slot) AtomicFxBox)))
          (let lp ()
            (let ((cur (atomic-fxbox-ref laf (memory-order acquire))))
              (if (or (fx< cur 0) (not (fx= (%lease-epoch cur) tep)))
                (begin
                  (%drain-slot-cleanup! sched ticket invoke-cancel?)
                  #f)
                (if (fx= (atomic-fxbox-compare-and-swap! laf cur -1 (memory-order acquire-release)) cur)
                  (begin
                    (%release-packed-arena-slot! s.endpoint cur)
                    (atomic-fxbox-fetch-add! s.parked-af -1 (memory-order release))
                    (%drain-slot-cleanup! sched ticket invoke-cancel?)
                    #t)
                  (lp))))))))))

;; Run a logical staging actor inside `sched`'s zero-GC SRFI-226 prompt.
;; Returns the actor's result if completed inline, or `'suspended` when parked (`0` pinned carriers).
(def (staging-nm-scheduler-run-actor!
       (sched : staging-nm-async-scheduler)
       (thunk : :procedure))
  (using (s sched :- staging-nm-async-scheduler)
    (call-with-control-prompt
      s.prompt-tag
      (lambda ()
        (with-control-mark +staging-sched-mark-key+ sched thunk))
      (lambda (yield-val) yield-val))))

;; Non-blocking IP-escape hop (also uses SRFI-226 suspension -> `0` pinned carriers even on escape!).
(def (%async-send-ip-escape!
       (sched : staging-nm-async-scheduler)
       (b-cls : :fixnum) (kind : :fixnum) (peer-slot : :fixnum)
       (ucan-slot : :fixnum) (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum) (fnv : :integer)
       (merkle-spine-lo : :integer) (merkle-dirty-lo : :integer)
       (reason-status : :symbol)
       (on-ticket-armed : :t := #f)
       (on-cancel : :t := #f)) => staging-tx-receipt
  (using (s sched :- staging-nm-async-scheduler)
    (using (e s.endpoint :- staging-transport-endpoint)
      (let* ((flen (staging-bucket-frame-bytes b-cls))
             (off  (staging-arena-acquire-tx-offset! e.ip-geometry b-cls)))
        (if (fx< off 0)
          ;; IP geometry momentarily saturated: fall back cleanly to synchronous cooperative escape.
          (begin
            (atomic-fxbox-fetch-add! s.sync-fallback-af 1 (memory-order relaxed))
            (staging-transport-send-capsule!
              e kind peer-slot ucan-slot epoch-seq risk-mnats
              payload-u8 payload-len merkle-spine-lo merkle-dirty-lo))
          (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
            (if (fx< tkt 0)
              (begin
                (staging-arena-release-tx-offset! e.ip-geometry b-cls off)
                (make-staging-tx-receipt 'fail-closed-ip-write 'rejected b-cls off flen epoch-seq))
              (let* ((slot     (oneshot-ticket-slot tkt))
                     (hdr-base (fxarithmetic-shift-left slot 6)))
                (if (not (staging-write-capsule-into-endpoint!
                           e.ip-escape-ep e.hdr-scratch-bank hdr-base off b-cls kind peer-slot
                           ucan-slot epoch-seq risk-mnats payload-u8 payload-len fnv
                           merkle-spine-lo merkle-dirty-lo 0))
                  (begin
                    (oneshot-ticket-release! e.ticket-bank tkt)
                    (staging-arena-release-tx-offset! e.ip-geometry b-cls off)
                    (make-staging-tx-receipt 'fail-closed-ip-write 'rejected b-cls off flen epoch-seq))
                  (begin
                    (%bind-slot-lease! sched tkt +lease-lane-ip+ b-cls off on-cancel)
                    (let ((rc (interconnect-ep-post-doorbell! e.ip-escape-ep b-cls peer-slot off flen tkt)))
                      (if (not (fx= rc +interconnect-status-ok+))
                        (begin
                          (%release-bound-slot! sched tkt #f)
                          (oneshot-ticket-release! e.ticket-bank tkt)
                          (make-staging-tx-receipt 'fail-closed-ip-ring 'rejected b-cls off flen epoch-seq))
                        (begin
                          (when (procedure? on-ticket-armed)
                            (on-ticket-armed tkt))
                          (atomic-fxbox-fetch-add! s.suspended-total-af 1 (memory-order relaxed))
                          (let ((cqe (oneshot-ticket-suspend-with-prompt! e.ticket-bank s.prompt-tag tkt)))
                            (%release-bound-slot! sched tkt #f)
                            (atomic-fxbox-fetch-add! s.resumed-total-af 1 (memory-order relaxed))
                            (cond
                              ((fx= cqe +interconnect-status-ok+)
                               (make-staging-tx-receipt reason-status 'ip-escape b-cls off flen epoch-seq))
                              ((fx< cqe 0)
                               (make-staging-tx-receipt 'cancelled 'rejected b-cls off flen epoch-seq))
                              (else
                               (make-staging-tx-receipt 'fail-closed-ip-cqe 'rejected b-cls off flen epoch-seq)))))))))))))))))

;; Zero-pinned-carrier SRFI-226 async capsule TX:
;; Suspends the caller's one-shot continuation on fast-ring doorbell and resumes linearly on
;; bounded 120Hz VSync harvest; seamlessly executes multi-hop IP escape on UC drop or 10-QP evict.
(def (staging-nm-async-send-capsule!
       (sched : staging-nm-async-scheduler)
       (kind : :fixnum) (peer-slot : :fixnum) (ucan-slot : :fixnum)
       (epoch-seq : :integer) (risk-mnats : :integer)
       (payload-u8 : :u8vector) (payload-len : :fixnum)
       (merkle-spine-lo : :integer := 0) (merkle-dirty-lo : :integer := 0)
       (on-ticket-armed : :t := #f)
       (on-cancel : :t := #f))
  => staging-tx-receipt
  (using (s sched :- staging-nm-async-scheduler)
    (using (e s.endpoint :- staging-transport-endpoint)
      (let ((b-cls (staging-select-bucket-class payload-len)))
        (cond
          ((or (fx< b-cls 0) (fx> payload-len (u8vector-length payload-u8)))
           (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
           (make-staging-tx-receipt 'fail-closed-oversize 'rejected b-cls -1 0 epoch-seq))
          ((> risk-mnats +staging-law3-risk-cap-mnats+)
           (atomic-fxbox-fetch-add! e.law3-reject-af 1 (memory-order relaxed))
           (make-staging-tx-receipt 'fail-closed-law3 'rejected b-cls -1 (staging-bucket-frame-bytes b-cls) epoch-seq))
          ((not (staging-nm-scheduler-active? sched))
           (atomic-fxbox-fetch-add! s.sync-fallback-af 1 (memory-order relaxed))
           (staging-transport-send-capsule!
             e kind peer-slot ucan-slot epoch-seq risk-mnats
             payload-u8 payload-len merkle-spine-lo merkle-dirty-lo))
          (else
           (let* ((fnv  (staging-compute-payload-fnv64 payload-u8 0 payload-len))
                  (flen (staging-bucket-frame-bytes b-cls))
                  (off  (staging-arena-acquire-tx-offset! e.fast-geometry b-cls)))
             (if (fx< off 0)
               (begin
                 (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                 (atomic-fxbox-fetch-add! s.ip-async-hops-af 1 (memory-order relaxed))
                 (%async-send-ip-escape! sched b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                         payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                         'ok-ip-deflected on-ticket-armed on-cancel))
               (let ((tkt (oneshot-ticket-acquire! e.ticket-bank)))
                 (if (fx< tkt 0)
                   (begin
                     (staging-arena-release-tx-offset! e.fast-geometry b-cls off)
                     (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                     (atomic-fxbox-fetch-add! s.ip-async-hops-af 1 (memory-order relaxed))
                     (%async-send-ip-escape! sched b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                             payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                             'ok-ip-deflected on-ticket-armed on-cancel))
                   (let* ((slot     (oneshot-ticket-slot tkt))
                          (hdr-base (fxarithmetic-shift-left slot 6)))
                     (staging-write-capsule-into-endpoint!
                       e.fast-ep e.hdr-scratch-bank hdr-base off b-cls kind peer-slot
                       ucan-slot epoch-seq risk-mnats payload-u8 payload-len fnv
                       merkle-spine-lo merkle-dirty-lo 0)
                     (%bind-slot-lease! sched tkt +lease-lane-fast+ b-cls off on-cancel)
                     (let ((rc (interconnect-ep-post-doorbell! e.fast-ep b-cls peer-slot off flen tkt)))
                       (cond
                         ((fx= rc +interconnect-status-ok+)
                          (when (procedure? on-ticket-armed)
                            (on-ticket-armed tkt))
                          (atomic-fxbox-fetch-add! s.suspended-total-af 1 (memory-order relaxed))
                          (let ((cqe (oneshot-ticket-suspend-with-prompt! e.ticket-bank s.prompt-tag tkt)))
                            (%release-bound-slot! sched tkt #f)
                            (atomic-fxbox-fetch-add! s.resumed-total-af 1 (memory-order relaxed))
                            (cond
                              ((fx= cqe +interconnect-status-ok+)
                               (atomic-fxbox-fetch-add! e.fast-tx-af 1 (memory-order relaxed))
                               (make-staging-tx-receipt 'ok-fast 'fast-ring b-cls off flen epoch-seq))
                              ((fx= cqe +interconnect-status-uc-dropped+)
                               (atomic-fxbox-fetch-add! e.ip-escape-uc-af 1 (memory-order relaxed))
                               (atomic-fxbox-fetch-add! s.ip-async-hops-af 1 (memory-order relaxed))
                               (%async-send-ip-escape! sched b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                                       payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                                       'ok-ip-escaped on-ticket-armed on-cancel))
                              ((fx< cqe 0)
                               (make-staging-tx-receipt 'cancelled 'rejected b-cls off flen epoch-seq))
                              (else
                               (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                               (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq)))))
                         ((or (fx= rc +interconnect-status-qp-cap-evict+)
                              (fx= rc +interconnect-status-ring-full+))
                          (%release-bound-slot! sched tkt #f)
                          (oneshot-ticket-release! e.ticket-bank tkt)
                          (atomic-fxbox-fetch-add! e.ip-deflect-qp-af 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! s.ip-async-hops-af 1 (memory-order relaxed))
                          (%async-send-ip-escape! sched b-cls kind peer-slot ucan-slot epoch-seq risk-mnats
                                                  payload-u8 payload-len fnv merkle-spine-lo merkle-dirty-lo
                                                  'ok-ip-deflected on-ticket-armed on-cancel))
                         (else
                          (%release-bound-slot! sched tkt #f)
                          (oneshot-ticket-release! e.ticket-bank tkt)
                          (atomic-fxbox-fetch-add! e.integrity-rej-af 1 (memory-order relaxed))
                          (make-staging-tx-receipt 'fail-closed-integrity 'rejected b-cls off flen epoch-seq)))))))))))))))

;; Atomic Tree-Race cancellation: SATB-clears parked continuation, bumps epoch so late CQEs
;; are `'stale-epoch`-fenced, strictly-once releases arena slot AND invokes `on-cancel` (`0` leaks).
(def (staging-nm-scheduler-cancel-ticket!
       (sched : staging-nm-async-scheduler)
       (ticket : :fixnum)) => :boolean
  (using (s sched :- staging-nm-async-scheduler)
    (using (e s.endpoint :- staging-transport-endpoint)
      (if (oneshot-ticket-cancel! e.ticket-bank ticket)
        (begin
          (%release-bound-slot! sched ticket #t)
          (atomic-fxbox-fetch-add! s.cancelled-total-af 1 (memory-order relaxed))
          #t)
        #f))))

;; 120Hz VSync-bounded micro-quantum harvest draining BOTH fast-ring and IP-escape CQEs
;; within a single strict ceiling (`n1 + n2 <= eff <= 32`, `<= 8` tight headroom, `0` closed).
(def (staging-nm-scheduler-harvest-quantum!
       (sched : staging-nm-async-scheduler)
       (vsync-guard-opt : :t := #f)
       (requested-budget : :fixnum := +interconnect-max-harvest-budget+)) => :fixnum
  (let ((eff (staging-vsync-effective-harvest-budget vsync-guard-opt requested-budget)))
    (if (fx<= eff 0)
      0
      (using (s sched :- staging-nm-async-scheduler)
        (using (e s.endpoint :- staging-transport-endpoint)
          (atomic-fxbox-fetch-add! s.harvest-quanta-af 1 (memory-order relaxed))
          (let* ((n1  (oneshot-ticket-harvest-batch!
                        e.ticket-bank
                        (lambda (lim tkts sts) (interconnect-ep-harvest! e.fast-ep lim tkts sts))
                        eff))
                 (rem (fx- eff n1))
                 (n2  (if (fx> rem 0)
                        (oneshot-ticket-harvest-batch!
                          e.ticket-bank
                          (lambda (lim tkts sts) (interconnect-ep-harvest! e.ip-escape-ep lim tkts sts))
                          rem)
                        0)))
            (fx+ n1 n2)))))))

;; Drain parked SRFI-226 staging actors over bounded VSync quanta until idle (`parked == 0`).
(def (staging-nm-scheduler-drain-until-idle!
       (sched : staging-nm-async-scheduler)
       (vsync-guard-opt : :t := #f)
       (max-quanta : :fixnum := 256)) => :fixnum
  (using (s sched :- staging-nm-async-scheduler)
    (let lp ((q 0) (total 0))
      (if (fx>= q max-quanta)
        total
        (let ((n (staging-nm-scheduler-harvest-quantum! sched vsync-guard-opt)))
          (if (and (fx= n 0)
                   (fx<= (atomic-fxbox-ref s.parked-af (memory-order acquire)) 0))
            total
            (lp (fx+ q 1) (fx+ total n))))))))

(def (staging-nm-scheduler-stats (sched : staging-nm-async-scheduler)) => :list
  (using (s sched :- staging-nm-async-scheduler)
    (using (e s.endpoint :- staging-transport-endpoint)
      (let* ((parked (atomic-fxbox-ref s.parked-af (memory-order acquire)))
             (procs  (fxmax 1 (host-os-port-processor-count))))
        `((parked-fibers . ,parked)
          (carrier-procs . ,procs)
          (pinned-carriers . ,(actor-staging-nonblocking-pinned-carriers parked procs #t))
          (suspended-total . ,(atomic-fxbox-ref s.suspended-total-af (memory-order acquire)))
          (resumed-total . ,(atomic-fxbox-ref s.resumed-total-af (memory-order acquire)))
          (cancelled-total . ,(atomic-fxbox-ref s.cancelled-total-af (memory-order acquire)))
          (sync-fallbacks . ,(atomic-fxbox-ref s.sync-fallback-af (memory-order acquire)))
          (ip-async-hops . ,(atomic-fxbox-ref s.ip-async-hops-af (memory-order acquire)))
          (harvest-quanta . ,(atomic-fxbox-ref s.harvest-quanta-af (memory-order acquire)))
          (inflight-tickets . ,(oneshot-ticket-inflight-count e.ticket-bank))
          (inflight-arena-slots . ,(fx+ (staging-arena-inflight-count e.fast-geometry 0)
                                        (staging-arena-inflight-count e.fast-geometry 1)
                                        (staging-arena-inflight-count e.fast-geometry 2)
                                        (staging-arena-inflight-count e.ip-geometry 0)
                                        (staging-arena-inflight-count e.ip-geometry 1)
                                        (staging-arena-inflight-count e.ip-geometry 2))))))))
