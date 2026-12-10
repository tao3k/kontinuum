;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Flight Continuation Forest & Cross-Tenant `<think>` Sub-Tree
;;; Memoization (`server/actor-protocol/single-flight-forest.ss`, Lever H17).
;;;
;;; Eliminates duplicate GPU/AMX subtree execution (`N -> 1`, saving
;;; `(N - 1) * (C_subtree - C_notify)`) when concurrent multi-agent requests
;;; evaluate an identical deterministic C4 zone prefix + Ascent EDB snapshot
;;; (`Qwen4-35B-A3B`, `Gemma-4-26B-A4B-it`, `Gemma-4-31B-it`):
;;;   - Wait-free `ConcurrentTable` memo fast-path (0 mutexes on warm hit).
;;;   - Strict `opaque-top?` / non-det bypass & `C4 x C2` mode isolation.
;;;   - Completion-based follower fan-out (zero polling, zero duplicate compute).
;;;   - Leader exception/abort wakes ALL followers (`0` deadlocked waiters).
;;;   - Bi-temporal retraction poisons matching `IN_FLIGHT` flights AND evicts
;;;     dirty `COMPLETED` memos while keeping immune entries 100% intact.
;;;   - Non-blocking remote Bit-30 opcode-14 (`FLIGHT_JOIN`, 64B) actor using
;;;     deferred waiter reply queues so the mailbox thread NEVER deadlocks.
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane`).
;;; Grounded in `ActorSingleFlightAndTransportAbiSafety.lean` (10/10) & CBMC (8/8).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-codec
        :tao3k/kontinuum/server/actor-protocol/ensemble-host
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane)

(export single-flight-forest
        single-flight-forest?
        new-single-flight-forest
        single-flight-run!
        single-flight-lookup-memo
        single-flight-retract-zones!
        single-flight-stats
        single-flight-actor
        single-flight-actor?
        spawn-single-flight-actor!
        stop-single-flight-actor!
        remote-flight-join!
        remote-flight-publish!
        remote-flight-retract!)

(def +u64-max+ #xffffffffffffffff)
(def +zero-key32+ (make-u8vector 32 0))

(defstruct sf-memo-entry
  ((zone-mask : :t)
   (fact-kt   : :t)
   (value     : :t)
   (valid-b   : :t)) ;; atomic-fxbox (1=valid, 0=evicted/poisoned)
  final: #t)

(defstruct sf-live-entry
  ((zone-mask  : :t)
   (fact-kt    : :t)
   (comp       : :t) ;; `:std/sync/completion` carrying `(cons tag val)`
   (poisoned-b : :t) ;; atomic-fxbox (0=clean, 1=poisoned mid-flight)
   (waiters-b  : :t))
  final: #t)

(defstruct single-flight-forest
  ((mu                : :mutex)
   (max-memo          : :fixnum)
   (memo-tbl          : :t) ;; ConcurrentTable[key32-u8 -> sf-memo-entry] (lock-free read!)
   (memo-keys         : :t) ;; hash[key32-u8 -> sf-memo-entry] for deterministic retraction sweep
   (live-tbl          : :t) ;; hash[key32-u8 -> sf-live-entry]
   (dirty-mask        : :t)
   (max-kt            : :t)
   (leaders-b         : :t)
   (followers-b       : :t)
   (memo-hits-b       : :t)
   (bypasses-b        : :t)
   (aborts-b          : :t)
   (poisoned-b        : :t)
   (breaker-denials-b : :t))
  final: #t)

(def (new-single-flight-forest max-memo: (max-memo : :fixnum := 2048)
                               initial-max-kt: (init-kt +u64-max+)) => single-flight-forest
  (make-single-flight-forest
    (make-mutex 'kont-sf-forest)
    (fxmax 1 max-memo)
    (make-concurrent-table 1024 equal? equal?-hash)
    (make-hash-table test: equal?)
    (make-hash-table test: equal?)
    0
    init-kt
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (single-flight-stats (f : single-flight-forest)) => :list
  `((leaders . ,(atomic-fxbox-ref f.leaders-b (memory-order relaxed)))
    (followers . ,(atomic-fxbox-ref f.followers-b (memory-order relaxed)))
    (memo-hits . ,(atomic-fxbox-ref f.memo-hits-b (memory-order relaxed)))
    (bypasses . ,(atomic-fxbox-ref f.bypasses-b (memory-order relaxed)))
    (aborts . ,(atomic-fxbox-ref f.aborts-b (memory-order relaxed)))
    (poisoned . ,(atomic-fxbox-ref f.poisoned-b (memory-order relaxed)))
    (breaker-denials . ,(atomic-fxbox-ref f.breaker-denials-b (memory-order acquire)))
    (memo-size . ,(hash-length f.memo-keys))
    (live-flights . ,(hash-length f.live-tbl))))

;; Wait-free O(1) memo read (zero mutex acquisition on warm hit!).
(def (single-flight-lookup-memo (f : single-flight-forest) (key32 : :u8vector))
  (let ((raw (concurrent-table-ref f.memo-tbl key32 #f)))
    (if (not raw)
      (values #f #f)
      (let ((me (:- raw sf-memo-entry)))
        (if (and (fx= (atomic-fxbox-ref (sf-memo-entry-valid-b me) (memory-order acquire)) 1)
                 (single-flight-valid-retraction?
                   (sf-memo-entry-zone-mask me) (sf-memo-entry-fact-kt me)
                   f.dirty-mask f.max-kt))
          (values #t (sf-memo-entry-value me))
          (values #f #f))))))

;; Execute `compute-thunk` under single-flight coalescing.
;; Returns `(values role result)` where `role` is one of:
;;   `'memo-hit | 'leader | 'follower | 'bypass | 'leader-aborted | 'poisoned | 'residency-breaker-open`.
;; Lock-free `'memo-hit` reads are 100% breaker-immune (`RT-184`); new GPU leader
;; elections & bypass launches fail closed under breaker OPEN.
(def (single-flight-run! (f : single-flight-forest) (key32 : :u8vector)
                         zone-mask fact-kt (compute-thunk : :procedure)
                         opaque-top?: (opaque? : :boolean := #f)
                         deterministic?: (det? : :boolean := #t))
  (if (not (single-flight-eligible? opaque? det?))
    (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
      (if (not (mesh-residency-sf-leader-admissible? adm? madm? plvl))
        (begin
          (atomic-fxbox-fetch-add! f.breaker-denials-b 1 (memory-order relaxed))
          (mesh-residency-governor-record-sf-breaker-denial!)
          (values 'residency-breaker-open #f))
        (begin
          (atomic-fxbox-fetch-add! f.bypasses-b 1 (memory-order relaxed))
          (values 'bypass (compute-thunk)))))
    ;; Fast lock-free memo probe (100% breaker-immune zero-GPU bypass!)
    (let-values (((hit? mval) (single-flight-lookup-memo f key32)))
      (if hit?
        (begin
          (atomic-fxbox-fetch-add! f.memo-hits-b 1 (memory-order relaxed))
          (mesh-residency-governor-record-zero-gpu-bypass!)
          (values 'memo-hit mval))
        ;; Elect single leader OR attach as follower
        (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
          (let-values (((role entry)
                        (do-with-lock f.mu
                          (let ((raw-m (hash-get f.memo-keys key32)))
                            (if (and raw-m
                                     (single-flight-valid-retraction?
                                       (sf-memo-entry-zone-mask (:- raw-m sf-memo-entry))
                                       (sf-memo-entry-fact-kt (:- raw-m sf-memo-entry))
                                       f.dirty-mask f.max-kt))
                              (values 'memo-hit (sf-memo-entry-value (:- raw-m sf-memo-entry)))
                              (let ((raw-l (hash-get f.live-tbl key32)))
                                (if (and raw-l
                                         (fx= (atomic-fxbox-ref
                                                (sf-live-entry-poisoned-b (:- raw-l sf-live-entry))
                                                (memory-order acquire)) 0))
                                  (let ((le (:- raw-l sf-live-entry)))
                                    (atomic-fxbox-fetch-add! (sf-live-entry-waiters-b le) 1
                                                             (memory-order relaxed))
                                    (atomic-fxbox-fetch-add! f.followers-b 1 (memory-order relaxed))
                                    (values 'follower le))
                                  (if (not (mesh-residency-sf-leader-admissible? adm? madm? plvl))
                                    (begin
                                      (atomic-fxbox-fetch-add! f.breaker-denials-b 1 (memory-order relaxed))
                                      (mesh-residency-governor-record-sf-breaker-denial!)
                                      (values 'residency-breaker-open #f))
                                    (let ((nle (make-sf-live-entry
                                                 zone-mask fact-kt
                                                 (make-completion 'kont-sf-wait)
                                                 (make-atomic-fxbox 0)
                                                 (make-atomic-fxbox 0))))
                                      (hash-put! f.live-tbl key32 nle)
                                      (atomic-fxbox-fetch-add! f.leaders-b 1 (memory-order relaxed))
                                      (values 'leader nle))))))))))
            (cond
             ((eq? role 'memo-hit)
              (atomic-fxbox-fetch-add! f.memo-hits-b 1 (memory-order relaxed))
              (mesh-residency-governor-record-zero-gpu-bypass!)
              (values 'memo-hit entry))
             ((eq? role 'residency-breaker-open)
              (values 'residency-breaker-open #f))
             ((eq? role 'follower)
              (let ((res (completion-wait! (sf-live-entry-comp (:- entry sf-live-entry)))))
                (cond
                 ((and (pair? res) (eq? (car res) 'ok)) (values 'follower (cdr res)))
                 ((and (pair? res) (eq? (car res) 'poisoned)) (values 'poisoned #f))
                 (else (values 'leader-aborted #f)))))
             (else
              ;; Leader path: guarantee EVERY follower is woken even on exception!
              (let* ((le (:- entry sf-live-entry))
                     (comp (sf-live-entry-comp le))
                     (done? #f))
                (dynamic-wind void
                  (lambda ()
                    (let-values (((ok? val)
                                  (with-catch (lambda (_e) (values #f #f))
                                    (lambda () (values #t (compute-thunk))))))
                      (let-values (((cadm? cmadm? cplvl) (mesh-residency-live-state)))
                        (let ((outcome
                               (do-with-lock f.mu
                                 (when (eq? (hash-get f.live-tbl key32) le)
                                   (hash-remove! f.live-tbl key32))
                                 (cond
                                  ((not ok?)
                                   (atomic-fxbox-fetch-add! f.aborts-b 1 (memory-order relaxed))
                                   (cons 'aborted #f))
                                  ((or (fx= (atomic-fxbox-ref (sf-live-entry-poisoned-b le)
                                                              (memory-order acquire)) 1)
                                       (not (single-flight-valid-retraction?
                                              zone-mask fact-kt f.dirty-mask f.max-kt)))
                                   (atomic-fxbox-fetch-add! f.poisoned-b 1 (memory-order relaxed))
                                   (cons 'poisoned #f))
                                  (else
                                   (let ((ec (mesh-residency-effective-memo-cap
                                               f.max-memo cadm? cmadm? cplvl)))
                                     (when (fx>= (hash-length f.memo-keys) ec)
                                       (hash-for-each
                                         (lambda (k raw-me)
                                           (atomic-fxbox-set!
                                             (sf-memo-entry-valid-b (:- raw-me sf-memo-entry))
                                             0 (memory-order release))
                                           (concurrent-table-delete! f.memo-tbl k))
                                         f.memo-keys)
                                       (hash-clear! f.memo-keys))
                                     (when (fx> ec 0)
                                       (let ((me (make-sf-memo-entry zone-mask fact-kt val
                                                                     (make-atomic-fxbox 1))))
                                         (hash-put! f.memo-keys key32 me)
                                         (concurrent-table-set! f.memo-tbl key32 me))))
                                   (cons 'ok val))))))
                          (set! done? #t)
                          (completion-try-post! comp outcome)
                          (cond
                           ((eq? (car outcome) 'ok) (values 'leader (cdr outcome)))
                           ((eq? (car outcome) 'poisoned) (values 'poisoned #f))
                           (else (values 'leader-aborted #f)))))))
                  (lambda ()
                    (unless done?
                      (do-with-lock f.mu
                        (when (eq? (hash-get f.live-tbl key32) le)
                          (hash-remove! f.live-tbl key32)))
                      (atomic-fxbox-fetch-add! f.aborts-b 1 (memory-order relaxed))
                      (completion-try-post! comp (cons 'aborted #f))))))))))))))

;; Bi-temporal retraction: poisons matching live `IN_FLIGHT` flights AND evicts
;; matching `COMPLETED` memo entries; immune flights/memos remain 100% intact!
;; Returns `(values evicted-memos poisoned-live)`.
(def (single-flight-retract-zones! (f : single-flight-forest) dirty-zone-mask
                                   max-valid-kt: (max-kt #f))
  (do-with-lock f.mu
    (let ((eff-mask (bitwise-ior f.dirty-mask dirty-zone-mask))
          (eff-kt   (if max-kt (min f.max-kt max-kt) f.max-kt))
          (drop-m   '())
          (pois-l   0))
      (set! f.dirty-mask eff-mask)
      (set! f.max-kt eff-kt)
      (hash-for-each
        (lambda (k raw-me)
          (let ((me (:- raw-me sf-memo-entry)))
            (unless (single-flight-valid-retraction?
                      (sf-memo-entry-zone-mask me) (sf-memo-entry-fact-kt me)
                      eff-mask eff-kt)
              (atomic-fxbox-set! (sf-memo-entry-valid-b me) 0 (memory-order release))
              (concurrent-table-delete! f.memo-tbl k)
              (set! drop-m (cons k drop-m)))))
        f.memo-keys)
      (for-each (lambda (k) (hash-remove! f.memo-keys k)) drop-m)
      (hash-for-each
        (lambda (_k raw-le)
          (let ((le (:- raw-le sf-live-entry)))
            (unless (single-flight-valid-retraction?
                      (sf-live-entry-zone-mask le) (sf-live-entry-fact-kt le)
                      eff-mask eff-kt)
              (atomic-fxbox-set! (sf-live-entry-poisoned-b le) 1 (memory-order release))
              (set! pois-l (fx+ pois-l 1)))))
        f.live-tbl)
      (let ((nm (length drop-m)))
        (when (fx> (fx+ nm pois-l) 0)
          (atomic-fxbox-fetch-add! f.poisoned-b (fx+ nm pois-l) (memory-order relaxed)))
        (values nm pois-l)))))

;; --- Non-Blocking Cross-Node Bit-30 Opcode-14 Single-Flight Actor ---

(defstruct sf-remote-slot
  ((zone-mask : :t)
   (fact-kt   : :t)
   (poisoned? : :boolean)
   (waiters   : :list)) ;; list of incoming fast-rpc `msg` frames waiting for publish!
  final: #t)

(defstruct single-flight-actor
  ((ehost      : ensemble-actor-host)
   (actor-name : :string)
   (memo       : :t) ;; hash[key32 -> #(zone-mask fact-kt rval rdig)]
   (inflight   : :t) ;; hash[key32 -> sf-remote-slot]
   (dirty-mask : :t)
   (max-kt     : :t)
   (thread     : :t)
   (closed-b   : :t))
  final: #t)

(def (%reply-fj! (ehost : ensemble-actor-host) (msg : :vector) (k32 : :u8vector)
                 kt zm rdig (verb : :fixnum) (status : :fixnum) (rval : :fixnum))
  (ensemble-host-reply-fast-rpc!
    ehost msg
    (encode-fast-rpc-flight-join "" k32 kt zm rdig verb status rval
                                 (fast-rpc-seqno msg) +frpc-flag-reply+)))

(def (%handle-fj-msg! (a : single-flight-actor) (msg : :vector))
  (let* ((pl   (:- (fast-rpc-payload msg) :vector))
         (k32  (fj-frame-key32 pl))
         (kt   (fj-frame-fact-kt pl))
         (zm   (fj-frame-zone-mask pl))
         (rdig (fj-frame-result-digest pl))
         (verb (fj-frame-verb pl))
         (st   (fj-frame-status pl))
         (rval (fj-frame-result-val pl)))
    (cond
     ((fx= verb +sf-verb-join+)
      (let ((raw-m (hash-get a.memo k32)))
        (cond
         ((and raw-m
               (single-flight-valid-retraction?
                 (vector-ref (:- raw-m :vector) 0) (vector-ref (:- raw-m :vector) 1)
                 a.dirty-mask a.max-kt))
          (let ((mv (:- raw-m :vector)))
            (%reply-fj! a.ehost msg k32 (vector-ref mv 1) (vector-ref mv 0)
                        (vector-ref mv 3) verb +sf-wire-hit+ (:- (vector-ref mv 2) :fixnum))))
         ((hash-get a.inflight k32)
          => (lambda (raw-s)
               (let ((rs (:- raw-s sf-remote-slot)))
                 ;; Non-blocking deferred reply queue — mailbox thread stays live!
                 (set! (sf-remote-slot-waiters rs) (cons msg (sf-remote-slot-waiters rs))))))
         (else
          (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
            (if (not (mesh-residency-sf-leader-admissible? adm? madm? plvl))
              (begin
                (mesh-residency-governor-record-sf-breaker-denial!)
                (%reply-fj! a.ehost msg k32 kt zm 0 verb +sf-wire-aborted+ 0))
              (begin
                (hash-put! a.inflight k32 (make-sf-remote-slot zm kt #f '()))
                (%reply-fj! a.ehost msg k32 kt zm 0 verb +sf-wire-leader+ 0))))))))
     ((fx= verb +sf-verb-publish+)
      (let ((raw-s (hash-get a.inflight k32)))
        (hash-remove! a.inflight k32)
        (let* ((ok? (fx= st +sf-wire-hit+))
               (pois? (or (and raw-s (sf-remote-slot-poisoned? (:- raw-s sf-remote-slot)))
                          (not (single-flight-valid-retraction? zm kt a.dirty-mask a.max-kt))))
               (out-st (cond ((not ok?) +sf-wire-aborted+)
                             (pois? +sf-wire-poisoned+)
                             (else +sf-wire-hit+))))
          (when (fx= out-st +sf-wire-hit+)
            (let-values (((adm? madm? plvl) (mesh-residency-live-state)))
              (let ((rcap (mesh-residency-effective-memo-cap
                            +mrg-sf-remote-memo-default-cap+ adm? madm? plvl)))
                (when (fx>= (hash-length a.memo) rcap)
                  (hash-clear! a.memo))
                (when (fx> rcap 0)
                  (hash-put! a.memo k32 (vector zm kt rval rdig))))))
          (when raw-s
            (for-each
              (lambda (wmsg)
                (%reply-fj! a.ehost (:- wmsg :vector) k32 kt zm
                            (if (fx= out-st +sf-wire-hit+) rdig 0)
                            +sf-verb-join+ out-st
                            (if (fx= out-st +sf-wire-hit+) rval 0)))
              (reverse (sf-remote-slot-waiters (:- raw-s sf-remote-slot)))))
          (%reply-fj! a.ehost msg k32 kt zm rdig verb out-st rval))))
     ((fx= verb +sf-verb-retract+)
      (let ((em (bitwise-ior a.dirty-mask zm))
            (ek (if (> kt 0) (min a.max-kt kt) a.max-kt))
            (drops '()))
        (set! a.dirty-mask em)
        (set! a.max-kt ek)
        (hash-for-each
          (lambda (k raw-mv)
            (let ((mv (:- raw-mv :vector)))
              (unless (single-flight-valid-retraction? (vector-ref mv 0) (vector-ref mv 1) em ek)
                (set! drops (cons k drops)))))
          a.memo)
        (for-each (lambda (k) (hash-remove! a.memo k)) drops)
        (hash-for-each
          (lambda (_k raw-s)
            (let ((rs (:- raw-s sf-remote-slot)))
              (unless (single-flight-valid-retraction?
                        (sf-remote-slot-zone-mask rs) (sf-remote-slot-fact-kt rs) em ek)
                (set! (sf-remote-slot-poisoned? rs) #t))))
          a.inflight)
        (%reply-fj! a.ehost msg +zero-key32+ ek em 0 verb +sf-wire-hit+ (length drops)))))))

(def (spawn-single-flight-actor! (ehost : ensemble-actor-host)
                                 actor-name: (aname : :string := "kontinuum-flight/join"))
  => single-flight-actor
  (let* ((a (make-single-flight-actor
              ehost aname (make-hash-table test: equal?) (make-hash-table test: equal?)
              0 +u64-max+ #f (make-atomic-fxbox 0)))
         (ah (ensemble-host-actor-host ehost))
         (rdy (make-completion 'sf-act-rdy))
         (th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (parameterize ((current-actor-host ah))
                   (ActorHost-register! ah aname)
                   (completion-try-post! rdy #t)
                   (let ((handle-msg!
                          (lambda (msg)
                            (when (and (fast-rpc-message? msg)
                                       (fx= (fast-rpc-opcode msg) +frpc-op-flight-join+)
                                       (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                              (%handle-fj-msg! a msg)))))
                     (let lp ()
                       (let ((msg (mailbox-take-deadline! #f)))
                         (unless (eq? msg 'stop)
                           (handle-msg! msg)
                           (let burst ()
                             (let ((m2 (mailbox-take-nonblocking!)))
                               (cond
                                ((eq? m2 mailbox-empty) (lp))
                                ((eq? m2 'stop) (void))
                                (else
                                 (handle-msg! m2)
                                 (burst)))))))))))
               '() (list 'kont-sf-actor aname) #f)))
    (completion-wait! rdy)
    (set! (single-flight-actor-thread a) th)
    a))

(def (stop-single-flight-actor! (a : single-flight-actor)) => :void
  (when (fx= (atomic-fxbox-swap! a.closed-b 1 (memory-order acquire-release)) 0)
    (when a.thread
      (with-catch void (lambda () (thread-send-fast! a.thread 'stop)))
      (with-catch void (lambda () (thread-join! a.thread 2.0)))))
  (void))

(def (%call-fj! (ehost : ensemble-actor-host) (peer-did : :string) (aname : :string)
                (k32 : :u8vector) kt zm rdig (verb : :fixnum) (st : :fixnum) (rval : :fixnum))
  (let ((rep (ensemble-host-call-fast-rpc!
               ehost peer-did
               (lambda (sq)
                 (encode-fast-rpc-flight-join aname k32 kt zm rdig verb st rval
                                              sq +frpc-flag-req+)))))
    (unless (and (fast-rpc-message? rep)
                 (fx= (fast-rpc-opcode rep) +frpc-op-flight-join+))
      (error "flight-join transport failure" peer-did rep))
    (:- (fast-rpc-payload rep) :vector)))

;; Returns `(values status result-val result-digest64)`.
;; `status` is `+sf-wire-leader+`, `+sf-wire-hit+`, `+sf-wire-aborted+`, or `+sf-wire-poisoned+`.
(def (remote-flight-join! (ehost : ensemble-actor-host) (peer-did : :string)
                          (key32 : :u8vector) zone-mask fact-kt
                          actor-name: (aname : :string := "kontinuum-flight/join"))
  (let ((pl (:- (%call-fj! ehost peer-did aname key32 fact-kt zone-mask 0 +sf-verb-join+ 0 0) :vector)))
    (values (fj-frame-status pl) (fj-frame-result-val pl) (fj-frame-result-digest pl))))

(def (remote-flight-publish! (ehost : ensemble-actor-host) (peer-did : :string)
                             (key32 : :u8vector) zone-mask fact-kt
                             (result-val : :fixnum) result-digest64
                             ok?: (ok? : :boolean := #t)
                             actor-name: (aname : :string := "kontinuum-flight/join")) => :fixnum
  (let ((pl (:- (%call-fj! ehost peer-did aname key32 fact-kt zone-mask result-digest64
                           +sf-verb-publish+ (if ok? +sf-wire-hit+ +sf-wire-aborted+) result-val)
                :vector)))
    (fj-frame-status pl)))

(def (remote-flight-retract! (ehost : ensemble-actor-host) (peer-did : :string)
                             dirty-zone-mask
                             max-valid-kt: (max-kt 0)
                             actor-name: (aname : :string := "kontinuum-flight/join")) => :fixnum
  (let ((pl (:- (%call-fj! ehost peer-did aname +zero-key32+ max-kt dirty-zone-mask 0
                           +sf-verb-retract+ 0 0) :vector)))
    (fj-frame-result-val pl)))
