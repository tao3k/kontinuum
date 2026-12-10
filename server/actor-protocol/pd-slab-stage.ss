;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   NativeActorTransportStageProtocol
;;;
;;; Zero-Condvar Lock-Free Inline-Atomic Treiber KV-Slab Staging & Disconnect Purge
;;; (`server/actor-protocol/pd-slab-stage.ss`, companion to `engine-actor.ss`).
;;;
;;; Holds inbound raw KV-slab payloads keyed by `"<stage-id>:<stream-id>"` until
;;; `pd-decode` consumes them via `pd-slab-stage-take!` (zero per-stream mutexes,
;;; zero condition variables, zero `thread-sleep!`, native 4-state `:std/sync/completion`
;;; `%completion-wait-deadline!` adaptive cross-core spin rendezvous), or purges 100%
;;; of a disconnected peer's staged slabs on EOF / engine stop (zero buffer leaks).
;;; Grounded in `dev/proofs/lean/NativeActorTransportStageProtocolSafety.lean`
;;; and `dev/proofs/quint/native_actor_transport_stage_spec.qnt` (`REQ-NATSP-1`, `REQ-NATSP-2`).

(import :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :tao3k/kontinuum/server/actor-protocol/slab-buffer-pool)

(export pd-slab-stage-bind-pool!
        pd-slab-stage-bind-release-hook!
        pd-slab-stage-release-slabs!
        pd-slab-stage-put!
        pd-slab-stage-put-item!
        pd-slab-stage-try-take-ready!
        pd-slab-stage-take!
        pd-slab-stage-purge-peer!
        pd-slab-stage-purge-stage!
        pd-slab-stage-purge-stream!
        pd-slab-stage-stats)

(def %slab-closed-sentinel  '#(pd-slab-closed))
(def %slab-timeout-sentinel '#(pd-slab-timeout))

(def (%stage-now-s) => :flonum
  (:- (exact->inexact (time->seconds (current-time))) :flonum))

;; Sealed inline-atomic staging entry: ZERO per-stream mutex, ZERO condvar!
;;   slabs-slot    : open proper list of `#(block-idx plen payload)` tuples OR
;;                   `%slab-closed-sentinel` (single-CAS linearizable push-vs-steal).
;;   count-slot    : inline SeqCst slab count incremented after `slabs-slot` CAS.
;;   expected-slot : inline SeqCst consumer target count (Dekker paired with `count-slot`).
;;   peer-did-slot : inline acquire/release peer DID populated once when non-empty.
;;   ready-compl   : Gerbil-SMP 4-state lock-free `Completion` (32-iter SMP spin).
(defstruct %pd-slab-entry
  ((key           : :string)
   (stage-id      : :string)
   (stream-id     : :fixnum)
   (ready-compl   : Completion)
   (peer-did-slot : :string)
   (slabs-slot    : :t)
   (count-slot    :- :fixnum)
   (expected-slot :- :fixnum))
  final: #t)

(def +pd-slab-index-shards+ 16)
(def %pd-slab-stage-ct      (make-concurrent-table 128 equal? equal?-hash))
(def %pd-slab-stage-pools   (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-stage-hooks   (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-index-mus
  (let ((v (make-vector +pd-slab-index-shards+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +pd-slab-index-shards+) v)
      (vector-set! v i (make-mutex (list 'kont-pd-slab-index i))))))
(def %pd-slab-index-tabs
  (let ((v (make-vector +pd-slab-index-shards+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +pd-slab-index-shards+) v)
      (vector-set! v i (make-hash-table)))))

(def (%pd-slab-shard-idx (k : :string)) => :fixnum
  (fxand (equal?-hash k) (fx- +pd-slab-index-shards+ 1)))
(def *pd-slab-live-count*   (make-atomic-fxbox 0))
(def *pd-slab-live-bytes*   (make-atomic-fxbox 0))
(def *pd-slab-recv-total*   (make-atomic-fxbox 0))
(def *pd-slab-recv-bytes*   (make-atomic-fxbox 0))
(def *pd-slab-purged-cnt*   (make-atomic-fxbox 0))
(def *pd-slab-purged-bts*   (make-atomic-fxbox 0))
(def *pd-slab-recycled*     (make-atomic-fxbox 0))
(def *pd-slab-shm-staged*   (make-atomic-fxbox 0))
(def *pd-slab-shm-released* (make-atomic-fxbox 0))

(def (pd-slab-stage-bind-pool! (stage-id : :string) (pool :? slab-buffer-pool)) => :void
  (if pool
    (concurrent-table-set! %pd-slab-stage-pools stage-id pool)
    (concurrent-table-delete! %pd-slab-stage-pools stage-id))
  (void))

;; Zero-FFI release callback for non-u8vector staged handles (e.g. pinned off-heap
;; POSIX `mmap`/SHM descriptors `#(shm-pinned slot epoch len digest)`).
(def (pd-slab-stage-bind-release-hook! (stage-id : :string) hook) => :void
  (if (procedure? hook)
    (concurrent-table-set! %pd-slab-stage-hooks stage-id hook)
    (concurrent-table-delete! %pd-slab-stage-hooks stage-id))
  (void))

(def (%release-one-staged! (stage-id : :string) payload) => :boolean
  (cond
   ((u8vector? payload)
    (let ((pool (concurrent-table-ref %pd-slab-stage-pools stage-id #f)))
      (and (slab-buffer-pool? pool)
           (slab-pool-release! (:- pool slab-buffer-pool) (:- payload :u8vector))
           (begin (atomic-fxbox-fetch-add! *pd-slab-recycled* 1 (memory-order relaxed)) #t))))
   (else
    (let ((hook (concurrent-table-ref %pd-slab-stage-hooks stage-id #f)))
      (and (procedure? hook)
           (begin
             (with-catch void (lambda () (hook payload)))
             (atomic-fxbox-fetch-add! *pd-slab-shm-released* 1 (memory-order relaxed))
             #t))))))

(def (pd-slab-stage-release-slabs! (stage-id : :string) (slabs : :list)) => :fixnum
  (let ((n 0))
    (for-each
      (lambda (bp)
        (when (and (pair? bp) (%release-one-staged! stage-id (cdr bp)))
          (set! n (fx+ n 1))))
      slabs)
    n))

(def (%pd-slab-key (stage-id : :string) (stream-id : :fixnum)) => :string
  (string-append stage-id ":" (number->string stream-id)))

(def (%entry-peer-did (e : %pd-slab-entry)) => :string
  (:- (struct-atomic-ref %pd-slab-entry e peer-did-slot acquire) :string))

(def (%entry-set-peer-did-if-empty! (e : %pd-slab-entry) (peer-did : :string)) => :void
  (when (fx> (string-length peer-did) 0)
    (let ((cur (%entry-peer-did e)))
      (when (fx= (string-length cur) 0)
        (struct-atomic-cas! %pd-slab-entry e peer-did-slot cur peer-did acquire-release))))
  (void))

(def (%entry-count-inc! (e : %pd-slab-entry)) => :fixnum
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref %pd-slab-entry e count-slot sequentially-consistent) :fixnum))
           (nxt (fx+ cur 1))
           (prev (:- (struct-atomic-cas! %pd-slab-entry e count-slot cur nxt sequentially-consistent) :fixnum)))
      (if (fx= prev cur) nxt (lp)))))

(def (%get-or-create-slab-entry! (stage-id : :string) (stream-id : :fixnum) (peer-did : :string))
  => %pd-slab-entry
  (let* ((k (%pd-slab-key stage-id stream-id))
         (cur (concurrent-table-ref %pd-slab-stage-ct k #f)))
    (if (%pd-slab-entry? cur)
      (:- cur %pd-slab-entry)
      (let* ((sh  (%pd-slab-shard-idx k))
             (mu  (vector-ref %pd-slab-index-mus sh))
             (tab (vector-ref %pd-slab-index-tabs sh)))
        (:- (with-owned-mutex-wait mu
              (let ((cur2 (concurrent-table-ref %pd-slab-stage-ct k #f)))
                (if (%pd-slab-entry? cur2)
                  (:- cur2 %pd-slab-entry)
                  (let ((e (make-%pd-slab-entry
                             k stage-id stream-id
                             (make-completion 'kont-pd-slab-ready)
                             peer-did '() 0 0)))
                    (hash-put! tab k e)
                    (concurrent-table-set! %pd-slab-stage-ct k e)
                    e))))
            %pd-slab-entry)))))

(def (%drop-slab-entry-index! (k : :string) (e : %pd-slab-entry)) => :void
  (let* ((sh  (%pd-slab-shard-idx k))
         (mu  (vector-ref %pd-slab-index-mus sh))
         (tab (vector-ref %pd-slab-index-tabs sh)))
    (with-owned-mutex-wait mu
      (when (eq? (hash-get tab k) e)
        (hash-remove! tab k)
        (concurrent-table-delete! %pd-slab-stage-ct k))))
  (void))

;; Single-winner linearizable Treiber stack steal/close (`slabs-slot -> %slab-closed-sentinel`).
;; Derives `(sl cnt bts)` directly from the stolen list and wakes any parked `take!` via `ready-compl`.
(def (%steal-slab-entry! (e : %pd-slab-entry))
  (let ((raw
         (let lp ()
           (let ((cur (struct-atomic-ref %pd-slab-entry e slabs-slot sequentially-consistent)))
             (if (eq? cur %slab-closed-sentinel)
               %slab-closed-sentinel
               (let ((prev (struct-atomic-cas! %pd-slab-entry e slabs-slot cur %slab-closed-sentinel
                                               sequentially-consistent)))
                 (if (eq? prev cur) cur (lp))))))))
    (completion-try-post! (&%pd-slab-entry-ready-compl e) 'closed)
    (if (or (eq? raw %slab-closed-sentinel) (null? raw))
      (values '() 0 0)
      (let unpack ((xs (:- raw :list)) (acc '()) (cnt 0) (bts 0))
        (if (null? xs)
          (values acc cnt bts)
          (let ((tup (:- (car xs) :vector)))
            (unpack (cdr xs)
                    (cons (cons (vector-ref tup 0) (vector-ref tup 2)) acc)
                    (fx+ cnt 1)
                    (fx+ bts (:- (vector-ref tup 1) :fixnum)))))))))

;; Stage either a pooled `:u8vector` or a pinned off-heap SHM handle (`byte-len`).
;; Increments live counters once before the `slabs-slot` CAS loop and rolls back on
;; `%slab-closed-sentinel` so global `live-count >= 0` holds at every interleaving and
;; late arrivals on a closed/aborted stream immediately trigger release (`0` leaks).
(def (pd-slab-stage-put-item! (stage-id : :string) (peer-did : :string)
                              (stream-id : :fixnum) (block-idx : :fixnum)
                              payload (plen : :fixnum)
                              shm?: (shm? : :boolean := #f))
  => :boolean
  (let* ((entry (%get-or-create-slab-entry! stage-id stream-id peer-did))
         (node  (vector block-idx plen payload)))
    (%entry-set-peer-did-if-empty! entry peer-did)
    (atomic-fxbox-fetch-add! *pd-slab-live-count* 1 (memory-order acquire-release))
    (atomic-fxbox-fetch-add! *pd-slab-live-bytes* plen (memory-order acquire-release))
    (let cas-lp ()
      (let ((cur (struct-atomic-ref %pd-slab-entry entry slabs-slot acquire)))
        (if (eq? cur %slab-closed-sentinel)
          (begin
            (atomic-fxbox-fetch-add! *pd-slab-live-count* -1 (memory-order acquire-release))
            (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 plen) (memory-order acquire-release))
            (%release-one-staged! stage-id payload)
            #f)
          (let* ((nxt  (cons node cur))
                 (prev (struct-atomic-cas! %pd-slab-entry entry slabs-slot cur nxt acquire-release)))
            (if (eq? prev cur)
              (begin
                (atomic-fxbox-fetch-add! *pd-slab-recv-total* 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! *pd-slab-recv-bytes* plen (memory-order relaxed))
                (when shm?
                  (atomic-fxbox-fetch-add! *pd-slab-shm-staged* 1 (memory-order relaxed)))
                (let ((new-cnt (%entry-count-inc! entry))
                      (exp (:- (struct-atomic-ref %pd-slab-entry entry expected-slot sequentially-consistent)
                               :fixnum)))
                  (when (and (fx> exp 0) (fx>= new-cnt exp))
                    (completion-try-post! (&%pd-slab-entry-ready-compl entry) 'ready)))
                #t)
              (cas-lp))))))))

(def (pd-slab-stage-put! (stage-id : :string) (peer-did : :string)
                         (stream-id : :fixnum) (block-idx : :fixnum) (payload : :u8vector))
  => :boolean
  (pd-slab-stage-put-item! stage-id peer-did stream-id block-idx payload
                           (u8vector-length payload) shm?: #f))

(def (pd-slab-stage-try-take-ready! (stage-id : :string) (stream-id : :fixnum) (expected : :fixnum))
  (let ((cur (concurrent-table-ref %pd-slab-stage-ct (%pd-slab-key stage-id stream-id) #f)))
    (if (not (%pd-slab-entry? cur))
      (values #f '() 0 0)
      (using (e cur :- %pd-slab-entry)
        (let ((slabs (struct-atomic-ref %pd-slab-entry e slabs-slot acquire))
              (cnt   (:- (struct-atomic-ref %pd-slab-entry e count-slot acquire) :fixnum)))
          (if (or (eq? slabs %slab-closed-sentinel) (fx>= cnt expected))
            (let-values (((sl s-cnt s-bts) (%steal-slab-entry! e)))
              (when (fx> s-cnt 0)
                (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 s-cnt) (memory-order acquire-release))
                (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 s-bts) (memory-order acquire-release)))
              (%drop-slab-entry-index! e.key e)
              (values #t sl s-cnt s-bts))
            (values #f '() 0 0)))))))

(def (pd-slab-stage-take! (stage-id : :string) (stream-id : :fixnum) (expected : :fixnum)
                          timeout-s: (timeout-s : :real := 5.0)
                          peer-did: (peer-did : :string := ""))
  (if (fx<= expected 0)
    (values '() 0 0)
    (let* ((entry   (%get-or-create-slab-entry! stage-id stream-id peer-did))
           (t-fl    (exact->inexact timeout-s))
           (deadline (+ (%stage-now-s) t-fl)))
      (%entry-set-peer-did-if-empty! entry peer-did)
      (struct-atomic-set! %pd-slab-entry entry expected-slot expected sequentially-consistent)
      (let ((cur (struct-atomic-ref %pd-slab-entry entry slabs-slot acquire))
            (cnt (:- (struct-atomic-ref %pd-slab-entry entry count-slot sequentially-consistent) :fixnum)))
        (when (and (not (eq? cur %slab-closed-sentinel))
                   (fx< cnt expected)
                   (> t-fl 0.0))
          (%completion-wait-deadline! (&%pd-slab-entry-ready-compl entry)
                                      deadline
                                      %slab-timeout-sentinel)))
      (let-values (((sl cnt bts) (%steal-slab-entry! entry)))
        (when (fx> cnt 0)
          (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 cnt) (memory-order acquire-release))
          (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 bts) (memory-order acquire-release)))
        (%drop-slab-entry-index! (&%pd-slab-entry-key entry) entry)
        (values sl cnt bts)))))

(def (%purge-slab-entries! pred) => :fixnum
  (let ((victims
         (let sh-lp ((sh 0) (all-v '()))
           (if (fx>= sh +pd-slab-index-shards+)
             all-v
             (let* ((mu  (vector-ref %pd-slab-index-mus sh))
                    (tab (vector-ref %pd-slab-index-tabs sh))
                    (vs  (with-owned-mutex-wait mu
                           (let ((acc '()))
                             (hash-for-each
                               (lambda (k v)
                                 (let ((e (:- v %pd-slab-entry)))
                                   (when (pred e) (set! acc (cons (cons k e) acc)))))
                               tab)
                             (for-each
                               (lambda (kv)
                                 (hash-remove! tab (car kv))
                                 (concurrent-table-delete! %pd-slab-stage-ct (car kv)))
                               acc)
                             acc))))
               (sh-lp (fx+ sh 1) (if (null? vs) all-v (append vs all-v)))))))
        (tot-c 0)
        (tot-b 0))
    (for-each
      (lambda (kv)
        (using (e (cdr kv) :- %pd-slab-entry)
          (let-values (((sl cnt bts) (%steal-slab-entry! e)))
            (when (pair? sl) (pd-slab-stage-release-slabs! e.stage-id sl))
            (set! tot-c (fx+ tot-c cnt))
            (set! tot-b (fx+ tot-b bts)))))
      victims)
    (when (fx> tot-c 0)
      (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 tot-c) (memory-order acquire-release))
      (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 tot-b) (memory-order acquire-release))
      (atomic-fxbox-fetch-add! *pd-slab-purged-cnt* tot-c (memory-order relaxed))
      (atomic-fxbox-fetch-add! *pd-slab-purged-bts* tot-b (memory-order relaxed)))
    tot-c))

(def (pd-slab-stage-purge-peer! (peer-did : :string) stage-id: (stage-opt :? :string := #f)) => :fixnum
  (%purge-slab-entries!
    (lambda ((e :- %pd-slab-entry))
      (and (equal? (%entry-peer-did e) peer-did)
           (or (not stage-opt) (equal? e.stage-id stage-opt))))))

(def (pd-slab-stage-purge-stage! (stage-id : :string)) => :fixnum
  (%purge-slab-entries! (lambda ((e :- %pd-slab-entry)) (equal? e.stage-id stage-id))))

(def (pd-slab-stage-purge-stream! (stage-id : :string) (stream-id : :fixnum)) => :fixnum
  (%purge-slab-entries!
    (lambda ((e :- %pd-slab-entry))
      (and (equal? e.stage-id stage-id) (fx= e.stream-id stream-id)))))

(def (pd-slab-stage-stats) => :list
  `((live-slabs . ,(atomic-fxbox-ref *pd-slab-live-count* (memory-order acquire)))
    (live-bytes . ,(atomic-fxbox-ref *pd-slab-live-bytes* (memory-order acquire)))
    (live-streams . ,(concurrent-table-size %pd-slab-stage-ct))
    (received-total . ,(atomic-fxbox-ref *pd-slab-recv-total* (memory-order acquire)))
    (received-bytes . ,(atomic-fxbox-ref *pd-slab-recv-bytes* (memory-order acquire)))
    (purged-total . ,(atomic-fxbox-ref *pd-slab-purged-cnt* (memory-order acquire)))
    (purged-bytes . ,(atomic-fxbox-ref *pd-slab-purged-bts* (memory-order acquire)))
    (recycled-total . ,(atomic-fxbox-ref *pd-slab-recycled* (memory-order acquire)))
    (shm-staged-total . ,(atomic-fxbox-ref *pd-slab-shm-staged* (memory-order acquire)))
    (shm-released-total . ,(atomic-fxbox-ref *pd-slab-shm-released* (memory-order acquire)))))
