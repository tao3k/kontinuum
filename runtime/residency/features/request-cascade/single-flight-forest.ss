;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Single-Flight Continuation Forest & Cross-Tenant `<think>` Sub-Tree
;;; Memoization (`runtime/residency/features/request-cascade/single-flight-forest.ss`):
;;;   - Wait-free `ConcurrentTable` memo direct path + atomic `retract-snap` watermark.
;;;   - 64-shard 128B-padded inline `struct-atomic-cas!` leader election & follower
;;;     attach (0 mutexes, exact `N -> 1` coalescing, 2-phase memo publish+recheck).
;;;   - Strict `opaque-top?` / non-det bypass & `C4 x C2` mode isolation.
;;;   - Completion-based follower fan-out (zero polling, zero duplicate compute).
;;;   - Leader exception/abort wakes ALL followers (`0` deadlocked waiters).
;;;   - Bi-temporal retraction join-semilattice poisons matching `IN_FLIGHT` flights
;;;     AND evicts dirty `COMPLETED` memos while keeping immune entries 100% intact.
;;;   - Non-blocking remote Bit-30 opcode-14 (`FLIGHT_JOIN`, 64B) actor using
;;;     deferred waiter reply queues so the mailbox thread NEVER deadlocks.
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane`).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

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
        remote-flight-retract!
        single-flight-teardown-fault-count
        reset-single-flight-teardown-fault-count!)

(defrule (%sf-fx-add! type obj slot delta)
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref type obj slot acquire) :fixnum))
           (nxt (fx+ cur delta)))
      (unless (fx= (:- (struct-atomic-cas! type obj slot cur nxt acquire-release) :fixnum) cur)
        (lp)))))

(def +u64-max+ #xffffffffffffffff)
(def %single-flight-teardown-faults (make-atomic-fxbox 0))
(def (single-flight-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %single-flight-teardown-faults (memory-order acquire)))
(def (reset-single-flight-teardown-fault-count!) => :void
  (atomic-fxbox-set! %single-flight-teardown-faults 0 (memory-order release)) (void))
(def (%single-flight-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %single-flight-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))
(def +zero-key32+ (make-u8vector 32 0))
(def +sf-shard-count+ 64)
(def +sf-shard-mask+ 63)

(defstruct sf-memo-entry
  ((zone-mask  : :t)
   (fact-kt    : :t)
   (value      : :t)
   (valid-slot :- :fixnum)) ;; inline atomic (1=valid, 0=evicted/poisoned)
  final: #t)

(defstruct sf-live-entry
  ((zone-mask     : :t)
   (fact-kt       : :t)
   (comp          : :t)      ;; `:std/sync/completion` carrying `(cons tag val)`
   (poisoned-slot :- :fixnum) ;; inline atomic (0=clean, 1=poisoned mid-flight)
   (waiters-slot  :- :fixnum))
  final: #t)

(defstruct %sf-bucket
  ((memo-alist : :list)
   (live-alist : :list))
  final: #t)

;; 128B-padded inline-atomic shard cell (eliminates false sharing across fan-out cores).
(defstruct %sf-shard
  ((state :- :t)
   (p0 :- :fixnum) (p1 :- :fixnum) (p2 :- :fixnum) (p3 :- :fixnum)
   (p4 :- :fixnum) (p5 :- :fixnum) (p6 :- :fixnum) (p7 :- :fixnum)
   (p8 :- :fixnum) (p9 :- :fixnum) (p10 :- :fixnum) (p11 :- :fixnum)
   (p12 :- :fixnum) (p13 :- :fixnum) (p14 :- :fixnum))
  final: #t)

(def (%make-sf-shard) => %sf-shard
  (make-%sf-shard (make-%sf-bucket '() '())
                  0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

(defstruct single-flight-forest
  ((max-memo             : :fixnum)
   (memo-tbl             : :t) ;; ConcurrentTable[key32-u8 -> sf-memo-entry] (wait-free read!)
   (shards               : :vector) ;; 64 x `%sf-shard` inline CAS buckets
   (retract-snap         :- :t) ;; inline atomic `#(epoch dirty-mask max-kt)`
   (leaders-slot         :- :fixnum)
   (followers-slot       :- :fixnum)
   (memo-hits-slot       :- :fixnum)
   (bypasses-slot        :- :fixnum)
   (aborts-slot          :- :fixnum)
   (poisoned-slot        :- :fixnum)
   (breaker-denials-slot :- :fixnum)
   (memo-size-slot       :- :fixnum)
   (live-flights-slot    :- :fixnum))
  final: #t)

(def (new-single-flight-forest max-memo: (max-memo : :fixnum := 2048)
                               initial-max-kt: (init-kt +u64-max+)) => single-flight-forest
  (let ((sh (make-vector +sf-shard-count+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +sf-shard-count+))
      (vector-set! sh i (%make-sf-shard)))
    (make-single-flight-forest
      (fxmax 1 max-memo)
      (make-concurrent-table 1024 equal? equal?-hash)
      sh
      (vector 0 0 init-kt)
      0 0 0 0 0 0 0 0 0)))

(def (%sf-shard-for (f : single-flight-forest) (key32 : :u8vector)) => %sf-shard
  (:- (vector-ref f.shards (fxand (:- (equal?-hash key32) :fixnum) +sf-shard-mask+)) %sf-shard))

(def (%sf-alist-get (al : :list) (key32 : :u8vector))
  (let lp ((xs al))
    (cond
     ((null? xs) #f)
     ((equal? (caar xs) key32) (cdar xs))
     (else (lp (cdr xs))))))

(def (%sf-alist-put (al : :list) (key32 : :u8vector) val)
  ;; Returns `(values new-alist existed?)`.
  (let lp ((xs al) (acc '()) (found? #f))
    (cond
     ((null? xs)
      (if found? (values (reverse acc) #t) (values (cons (cons key32 val) al) #f)))
     ((equal? (caar xs) key32)
      (lp (cdr xs) (cons (cons key32 val) acc) #t))
     (else
      (lp (cdr xs) (cons (car xs) acc) found?)))))

(def (%sf-alist-remove-eq-val (al : :list) (key32 : :u8vector) val)
  ;; Removes `(key32 . val)` iff `(eq? (cdr pair) val)`; returns `(values new-alist removed?)`.
  (let lp ((xs al) (acc '()) (removed? #f))
    (cond
     ((null? xs)
      (if removed? (values (reverse acc) #t) (values al #f)))
     ((and (equal? (caar xs) key32) (eq? (cdar xs) val))
      (lp (cdr xs) acc #t))
     (else
      (lp (cdr xs) (cons (car xs) acc) removed?)))))

(def (single-flight-stats (f : single-flight-forest)) => :list
  `((leaders . ,(:- (struct-atomic-ref single-flight-forest f leaders-slot) :fixnum))
    (followers . ,(:- (struct-atomic-ref single-flight-forest f followers-slot) :fixnum))
    (memo-hits . ,(:- (struct-atomic-ref single-flight-forest f memo-hits-slot) :fixnum))
    (bypasses . ,(:- (struct-atomic-ref single-flight-forest f bypasses-slot) :fixnum))
    (aborts . ,(:- (struct-atomic-ref single-flight-forest f aborts-slot) :fixnum))
    (poisoned . ,(:- (struct-atomic-ref single-flight-forest f poisoned-slot) :fixnum))
    (breaker-denials . ,(:- (struct-atomic-ref single-flight-forest f breaker-denials-slot acquire) :fixnum))
    (memo-size . ,(fxmax 0 (:- (struct-atomic-ref single-flight-forest f memo-size-slot acquire) :fixnum)))
    (live-flights . ,(fxmax 0 (:- (struct-atomic-ref single-flight-forest f live-flights-slot acquire) :fixnum)))))

;; Wait-free O(1) memo read (zero mutex, atomic retract-snap watermark!).
(def (single-flight-lookup-memo (f : single-flight-forest) (key32 : :u8vector))
  (let ((raw (concurrent-table-ref f.memo-tbl key32 #f)))
    (if (not raw)
      (values #f #f)
      (let ((me (:- raw sf-memo-entry))
            (rs (:- (struct-atomic-ref single-flight-forest f retract-snap acquire) :vector)))
        (if (and (fx= (:- (struct-atomic-ref sf-memo-entry me valid-slot acquire) :fixnum) 1)
                 (single-flight-valid-retraction?
                   (sf-memo-entry-zone-mask me) (sf-memo-entry-fact-kt me)
                   (vector-ref rs 1) (vector-ref rs 2)))
          (values #t (sf-memo-entry-value me))
          (values #f #f))))))

(def (%sf-evict-all-memos! (f : single-flight-forest)) => :void
  (let lp ((i 0))
    (when (fx< i +sf-shard-count+)
      (let ((sh (:- (vector-ref f.shards i) %sf-shard)))
        (let cas ()
          (let* ((cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket))
                 (ms (%sf-bucket-memo-alist cur)))
            (when (pair? ms)
              (let ((nxt (make-%sf-bucket '() (%sf-bucket-live-alist cur))))
                (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
                  (let ((dropped (length ms)))
                    (for-each
                      (lambda (p)
                        (let ((me (:- (cdr p) sf-memo-entry)))
                          (struct-atomic-fx-set! sf-memo-entry me valid-slot 0 release)
                          (when (eq? (concurrent-table-ref f.memo-tbl (car p) #f) me)
                            (concurrent-table-delete! f.memo-tbl (car p)))))
                      ms)
                    (%sf-fx-add! single-flight-forest f memo-size-slot (fx- 0 dropped)))
                  (cas)))))))
      (lp (fx+ i 1)))))

(def (%sf-remove-live-entry! (f : single-flight-forest) (sh : %sf-shard)
                             (key32 : :u8vector) (le : sf-live-entry)) => :void
  (let cas ()
    (let ((cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket)))
      (let-values (((nl rem?) (%sf-alist-remove-eq-val (%sf-bucket-live-alist cur) key32 le)))
        (when rem?
          (let ((nxt (make-%sf-bucket (%sf-bucket-memo-alist cur) nl)))
            (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
              (%sf-fx-add! single-flight-forest f live-flights-slot -1)
              (cas))))))))

(def (%sf-complete-live-to-memo! (f : single-flight-forest) (sh : %sf-shard)
                                 (key32 : :u8vector) (le : sf-live-entry) (me : sf-memo-entry)) => :void
  ;; Atomic single-CAS handoff: removes `le` from `live-alist` AND publishes `me` into
  ;; `memo-alist` simultaneously so zero racing callers see an empty gap between live & memo!
  (concurrent-table-set! f.memo-tbl key32 me)
  (let cas ()
    (let ((cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket)))
      (let-values (((nl rem?) (%sf-alist-remove-eq-val (%sf-bucket-live-alist cur) key32 le))
                   ((nm existed?) (%sf-alist-put (%sf-bucket-memo-alist cur) key32 me)))
        (let ((nxt (make-%sf-bucket nm nl)))
          (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
            (begin
              (when rem? (%sf-fx-add! single-flight-forest f live-flights-slot -1))
              (unless existed? (%sf-fx-add! single-flight-forest f memo-size-slot 1)))
            (cas)))))))

(def (%sf-retract-memo-entry! (f : single-flight-forest) (sh : %sf-shard)
                              (key32 : :u8vector) (me : sf-memo-entry)) => :void
  (struct-atomic-fx-set! sf-memo-entry me valid-slot 0 release)
  (when (eq? (concurrent-table-ref f.memo-tbl key32 #f) me)
    (concurrent-table-delete! f.memo-tbl key32))
  (let cas ()
    (let ((cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket)))
      (let-values (((nm rem?) (%sf-alist-remove-eq-val (%sf-bucket-memo-alist cur) key32 me)))
        (when rem?
          (let ((nxt (make-%sf-bucket nm (%sf-bucket-live-alist cur))))
            (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
              (%sf-fx-add! single-flight-forest f memo-size-slot -1)
              (cas))))))))

;; Execute `compute-thunk` under lock-free sharded CAS single-flight coalescing.
;; Returns `(values role result)` where `role` is one of:
;;   `'memo-hit | 'leader | 'follower | 'bypass | 'leader-aborted | 'poisoned | 'residency-breaker-open`.
(def (single-flight-run! (f : single-flight-forest) (key32 : :u8vector)
                         zone-mask fact-kt (compute-thunk : :procedure)
                         opaque-top?: (opaque? : :boolean := #f)
                         deterministic?: (det? : :boolean := #t))
  (if (not (single-flight-eligible? opaque? det?))
    (let-values (((adm? madm? plvl) (mesh-residency-state)))
      (if (not (mesh-residency-sf-leader-admissible? adm? madm? plvl))
        (begin
          (%sf-fx-add! single-flight-forest f breaker-denials-slot 1)
          (mesh-residency-governor-record-sf-breaker-denial!)
          (values 'residency-breaker-open #f))
        (begin
          (%sf-fx-add! single-flight-forest f bypasses-slot 1)
          (values 'bypass (compute-thunk)))))
    ;; Fast lock-free memo probe (100% breaker-immune zero-GPU bypass!)
    (let-values (((hit? mval) (single-flight-lookup-memo f key32)))
      (if hit?
        (begin
          (%sf-fx-add! single-flight-forest f memo-hits-slot 1)
          (mesh-residency-governor-record-zero-gpu-bypass!)
          (values 'memo-hit mval))
        ;; Elect single leader OR attach as follower via shard CAS (zero mutexes!)
        (let-values (((adm? madm? plvl) (mesh-residency-state)))
          (let ((sh (%sf-shard-for f key32))
                (cand-le #f))
            (let-values (((role entry)
                          (let cas ()
                            (let* ((rs  (:- (struct-atomic-ref single-flight-forest f retract-snap acquire) :vector))
                                   (dm  (vector-ref rs 1))
                                   (mkt (vector-ref rs 2))
                                   (cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket))
                                   (raw-m (%sf-alist-get (%sf-bucket-memo-alist cur) key32)))
                              (if (and raw-m
                                       (fx= (:- (struct-atomic-ref sf-memo-entry (:- raw-m sf-memo-entry) valid-slot acquire) :fixnum) 1)
                                       (single-flight-valid-retraction?
                                         (sf-memo-entry-zone-mask (:- raw-m sf-memo-entry))
                                         (sf-memo-entry-fact-kt (:- raw-m sf-memo-entry))
                                         dm mkt))
                                (values 'memo-hit (sf-memo-entry-value (:- raw-m sf-memo-entry)))
                                (let ((raw-l (%sf-alist-get (%sf-bucket-live-alist cur) key32)))
                                  (if (and raw-l
                                           (fx= (:- (struct-atomic-ref sf-live-entry (:- raw-l sf-live-entry) poisoned-slot acquire) :fixnum) 0))
                                    (let ((le (:- raw-l sf-live-entry)))
                                      (%sf-fx-add! sf-live-entry le waiters-slot 1)
                                      (%sf-fx-add! single-flight-forest f followers-slot 1)
                                      (values 'follower le))
                                    (if (not (mesh-residency-sf-leader-admissible? adm? madm? plvl))
                                      (begin
                                        (%sf-fx-add! single-flight-forest f breaker-denials-slot 1)
                                        (mesh-residency-governor-record-sf-breaker-denial!)
                                        (values 'residency-breaker-open #f))
                                      (let ((nle (or cand-le
                                                     (let ((e (make-sf-live-entry
                                                                zone-mask fact-kt
                                                                (make-completion 'kont-sf-wait)
                                                                0 0)))
                                                       (set! cand-le e)
                                                       e))))
                                        (let-values (((nl existed?)
                                                      (%sf-alist-put (%sf-bucket-live-alist cur) key32 nle)))
                                          (let ((nxt (make-%sf-bucket (%sf-bucket-memo-alist cur) nl)))
                                            (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
                                              (begin
                                                (unless existed?
                                                  (%sf-fx-add! single-flight-forest f live-flights-slot 1))
                                                (%sf-fx-add! single-flight-forest f leaders-slot 1)
                                                (values 'leader nle))
                                              (cas)))))))))))))
              (cond
               ((eq? role 'memo-hit)
                (%sf-fx-add! single-flight-forest f memo-hits-slot 1)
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
                                    (with-catch (lambda (e)
                                                  (display-exception e (host-console-error-port))
                                                  (values #f #f))
                                      (lambda () (values #t (compute-thunk))))))
                        (let-values (((cadm? cmadm? cplvl) (mesh-residency-state)))
                          (let* ((rs1 (:- (struct-atomic-ref single-flight-forest f retract-snap acquire) :vector))
                                 (outcome
                                  (cond
                                   ((not ok?)
                                    (%sf-remove-live-entry! f sh key32 le)
                                    (%sf-fx-add! single-flight-forest f aborts-slot 1)
                                    (cons 'aborted #f))
                                   ((or (fx= (:- (struct-atomic-ref sf-live-entry le poisoned-slot acquire) :fixnum) 1)
                                        (not (single-flight-valid-retraction?
                                               zone-mask fact-kt (vector-ref rs1 1) (vector-ref rs1 2))))
                                    (%sf-remove-live-entry! f sh key32 le)
                                    (%sf-fx-add! single-flight-forest f poisoned-slot 1)
                                    (cons 'poisoned #f))
                                   (else
                                    (let ((ec (mesh-residency-effective-memo-cap
                                                f.max-memo cadm? cmadm? cplvl)))
                                      (when (fx>= (:- (struct-atomic-ref single-flight-forest f memo-size-slot acquire) :fixnum) ec)
                                        (%sf-evict-all-memos! f))
                                      (if (fx> ec 0)
                                        (let ((me (make-sf-memo-entry zone-mask fact-kt val 1)))
                                          (%sf-complete-live-to-memo! f sh key32 le me)
                                          ;; 2-phase re-check against concurrent retract-snap advancement!
                                          (let ((rs2 (:- (struct-atomic-ref single-flight-forest f retract-snap acquire) :vector)))
                                            (if (not (single-flight-valid-retraction?
                                                       zone-mask fact-kt (vector-ref rs2 1) (vector-ref rs2 2)))
                                              (begin
                                                (%sf-retract-memo-entry! f sh key32 me)
                                                (%sf-fx-add! single-flight-forest f poisoned-slot 1)
                                                (cons 'poisoned #f))
                                              (cons 'ok val))))
                                        (begin
                                          (%sf-remove-live-entry! f sh key32 le)
                                          (cons 'ok val))))))))
                            (set! done? #t)
                            (completion-try-post! comp outcome)
                            (cond
                             ((eq? (car outcome) 'ok) (values 'leader (cdr outcome)))
                             ((eq? (car outcome) 'poisoned) (values 'poisoned #f))
                             (else (values 'leader-aborted #f)))))))
                    (lambda ()
                      (unless done?
                        (%sf-remove-live-entry! f sh key32 le)
                        (%sf-fx-add! single-flight-forest f aborts-slot 1)
                        (completion-try-post! comp (cons 'aborted #f)))))))))))))))

;; Bi-temporal retraction via lock-free join-semilattice CAS + 64-shard sweep.
;; Returns `(values evicted-memos poisoned-live)`.
(def (single-flight-retract-zones! (f : single-flight-forest) dirty-zone-mask
                                   max-valid-kt: (max-kt #f))
  ;; 1. Monotonically advance atomic retract-snap watermark first (linearizes all readers/writers).
  (let* ((rs-new
          (let cas ()
            (let* ((cur (:- (struct-atomic-ref single-flight-forest f retract-snap acquire) :vector))
                   (ep  (:- (vector-ref cur 0) :fixnum))
                   (dm  (bitwise-ior (vector-ref cur 1) dirty-zone-mask))
                   (mkt (if max-kt (min (vector-ref cur 2) max-kt) (vector-ref cur 2)))
                   (nxt (vector (fx+ ep 1) dm mkt)))
              (if (eq? (struct-atomic-cas! single-flight-forest f retract-snap cur nxt acquire-release) cur)
                nxt
                (cas)))))
         (eff-mask (vector-ref rs-new 1))
         (eff-kt   (vector-ref rs-new 2))
         (evicted  0)
         (pois-l   0))
    ;; 2. Lock-free sweep across all 64 shards.
    (let lp ((i 0))
      (when (fx< i +sf-shard-count+)
        (let ((sh (:- (vector-ref f.shards i) %sf-shard)))
          (let cas ()
            (let* ((cur (:- (struct-atomic-ref %sf-shard sh state acquire) %sf-bucket))
                   (ms  (%sf-bucket-memo-alist cur))
                   (ls  (%sf-bucket-live-alist cur)))
              (let flt ((xs ms) (keep '()) (drop '()))
                (if (null? xs)
                  (if (null? drop)
                    ;; Still scan live flights for poisoning even when no memo drops.
                    (for-each
                      (lambda (p)
                        (let ((le (:- (cdr p) sf-live-entry)))
                          (unless (single-flight-valid-retraction?
                                    (sf-live-entry-zone-mask le) (sf-live-entry-fact-kt le)
                                    eff-mask eff-kt)
                            (when (fx= (:- (struct-atomic-cas! sf-live-entry le poisoned-slot 0 1 acquire-release) :fixnum) 0)
                              (set! pois-l (fx+ pois-l 1))))))
                      ls)
                    (let ((nxt (make-%sf-bucket (reverse keep) ls)))
                      (if (eq? (struct-atomic-cas! %sf-shard sh state cur nxt acquire-release) cur)
                        (let ((nd (length drop)))
                          (for-each
                            (lambda (p)
                              (let ((me (:- (cdr p) sf-memo-entry)))
                                (struct-atomic-fx-set! sf-memo-entry me valid-slot 0 release)
                                (when (eq? (concurrent-table-ref f.memo-tbl (car p) #f) me)
                                  (concurrent-table-delete! f.memo-tbl (car p)))))
                            drop)
                          (%sf-fx-add! single-flight-forest f memo-size-slot (fx- 0 nd))
                          (set! evicted (fx+ evicted nd))
                          (for-each
                            (lambda (p)
                              (let ((le (:- (cdr p) sf-live-entry)))
                                (unless (single-flight-valid-retraction?
                                          (sf-live-entry-zone-mask le) (sf-live-entry-fact-kt le)
                                          eff-mask eff-kt)
                                  (when (fx= (:- (struct-atomic-cas! sf-live-entry le poisoned-slot 0 1 acquire-release) :fixnum) 0)
                                    (set! pois-l (fx+ pois-l 1))))))
                            ls))
                        (cas))))
                  (let ((me (:- (cdar xs) sf-memo-entry)))
                    (if (single-flight-valid-retraction?
                          (sf-memo-entry-zone-mask me) (sf-memo-entry-fact-kt me)
                          eff-mask eff-kt)
                      (flt (cdr xs) (cons (car xs) keep) drop)
                      (flt (cdr xs) keep (cons (car xs) drop)))))))))
        (lp (fx+ i 1))))
    (when (fx> (fx+ evicted pois-l) 0)
      (%sf-fx-add! single-flight-forest f poisoned-slot (fx+ evicted pois-l)))
    (values evicted pois-l)))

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
          (let-values (((adm? madm? plvl) (mesh-residency-state)))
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
            (let-values (((adm? madm? plvl) (mesh-residency-state)))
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
      (%single-flight-teardown-step! (lambda () (thread-send-fast! a.thread 'stop)))
      (%single-flight-teardown-step! (lambda () (host-thread-join! a.thread 2.0)))))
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
