;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Serde Bit-31 `Delta-KV` Raw-Slab Staging & Disconnect Purge
;;; (`server/actor-protocol/pd-slab-stage.ss`, companion to `engine-actor.ss`).
;;;
;;; Holds inbound Bit-31 raw KV-slab payloads keyed by `"<stage-id>:<stream-id>"`
;;; until `pd-decode` consumes them via `pd-slab-stage-take!` (zero `thread-sleep!`,
;;; condvar wake on completion), or purges 100% of a disconnected peer's staged
;;; slabs on EOF / engine stop (zero orphaned buffer leaks).
;;; Grounded in `dev/proofs/lean/ActorWireCoalescingAndOverlapSafety.lean` (Thm 11).

(import :std/sync/atomic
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

(def (%stage-now-s) => :flonum
  (:- (exact->inexact (time->seconds (current-time))) :flonum))

(defstruct %pd-slab-entry
  ((key       : :string)
   (stage-id  : :string)
   (peer-did  : :string)
   (stream-id : :fixnum)
   (mu        : :mutex)
   (cv        : :condvar)
   (slabs     : :list)
   (count     :- :fixnum)
   (bytes     :- :fixnum)
   (expected  :- :fixnum)
   (closed?   : :boolean))
  final: #t)

(def %pd-slab-stage-ct     (make-concurrent-table 128 equal? equal?-hash))
(def %pd-slab-stage-pools  (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-stage-hooks  (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-index-mu     (make-mutex 'kont-pd-slab-index))
(def %pd-slab-keys         (make-hash-table))
(def *pd-slab-live-count*  (make-atomic-fxbox 0))
(def *pd-slab-live-bytes*  (make-atomic-fxbox 0))
(def *pd-slab-recv-total*  (make-atomic-fxbox 0))
(def *pd-slab-recv-bytes*  (make-atomic-fxbox 0))
(def *pd-slab-purged-cnt*  (make-atomic-fxbox 0))
(def *pd-slab-purged-bts*  (make-atomic-fxbox 0))
(def *pd-slab-recycled*    (make-atomic-fxbox 0))
(def *pd-slab-shm-staged*  (make-atomic-fxbox 0))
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

(def (%get-or-create-slab-entry! (stage-id : :string) (stream-id : :fixnum) (peer-did : :string))
  => %pd-slab-entry
  (let* ((k (%pd-slab-key stage-id stream-id))
         (cur (concurrent-table-ref %pd-slab-stage-ct k #f)))
    (if (%pd-slab-entry? cur)
      (:- cur %pd-slab-entry)
      (:- (do-with-lock %pd-slab-index-mu
            (let ((cur2 (concurrent-table-ref %pd-slab-stage-ct k #f)))
              (if (%pd-slab-entry? cur2)
                (:- cur2 %pd-slab-entry)
                (let ((e (make-%pd-slab-entry
                           k stage-id peer-did stream-id
                           (make-mutex 'kont-pd-slab) (make-condition-variable 'kont-pd-slab-cv)
                           '() 0 0 0 #f)))
                  (hash-put! %pd-slab-keys k e)
                  (concurrent-table-set! %pd-slab-stage-ct k e)
                  e))))
          %pd-slab-entry))))

(def (%drop-slab-entry-index! (k : :string) (e : %pd-slab-entry)) => :void
  (do-with-lock %pd-slab-index-mu
    (when (eq? (hash-get %pd-slab-keys k) e)
      (hash-remove! %pd-slab-keys k)
      (concurrent-table-delete! %pd-slab-stage-ct k)))
  (void))

;; Stage either a pooled `:u8vector` or a pinned off-heap SHM handle (`byte-len`).
;; Late arrivals on a closed/aborted stream immediately trigger release (`0` leaks,
;; `ActorShmHandoffAndSimdDigestSafety.lean` Thm 6).
(def (pd-slab-stage-put-item! (stage-id : :string) (peer-did : :string)
                              (stream-id : :fixnum) (block-idx : :fixnum)
                              payload (plen : :fixnum)
                              shm?: (shm? : :boolean := #f))
  => :boolean
  (let ((entry (%get-or-create-slab-entry! stage-id stream-id peer-did)))
    (using (e entry :- %pd-slab-entry)
      (let ((kept?
             (:- (do-with-lock e.mu
                   (if e.closed?
                     #f
                     (begin
                       (when (and (fx= (string-length e.peer-did) 0) (fx> (string-length peer-did) 0))
                         (set! e.peer-did peer-did))
                       (set! e.slabs (cons (cons block-idx payload) e.slabs))
                       (set! e.count (fx+ e.count 1))
                       (set! e.bytes (fx+ e.bytes plen))
                       (atomic-fxbox-fetch-add! *pd-slab-live-count* 1 (memory-order relaxed))
                       (atomic-fxbox-fetch-add! *pd-slab-live-bytes* plen (memory-order relaxed))
                       (atomic-fxbox-fetch-add! *pd-slab-recv-total* 1 (memory-order relaxed))
                       (atomic-fxbox-fetch-add! *pd-slab-recv-bytes* plen (memory-order relaxed))
                       (when shm?
                         (atomic-fxbox-fetch-add! *pd-slab-shm-staged* 1 (memory-order relaxed)))
                       (when (and (fx> e.expected 0) (fx>= e.count e.expected))
                         (condition-variable-broadcast! e.cv))
                       #t)))
                 :boolean)))
        (unless kept? (%release-one-staged! stage-id payload))
        kept?))))

(def (pd-slab-stage-put! (stage-id : :string) (peer-did : :string)
                         (stream-id : :fixnum) (block-idx : :fixnum) (payload : :u8vector))
  => :boolean
  (pd-slab-stage-put-item! stage-id peer-did stream-id block-idx payload
                           (u8vector-length payload) shm?: #f))

(def (%steal-slab-entry-locked! (e : %pd-slab-entry))
  (let ((sl (reverse e.slabs)) (cnt e.count) (bts e.bytes))
    (set! e.slabs '())
    (set! e.count 0)
    (set! e.bytes 0)
    (set! e.closed? #t)
    (condition-variable-broadcast! e.cv)
    (values sl cnt bts)))

(def (pd-slab-stage-try-take-ready! (stage-id : :string) (stream-id : :fixnum) (expected : :fixnum))
  (let ((cur (concurrent-table-ref %pd-slab-stage-ct (%pd-slab-key stage-id stream-id) #f)))
    (if (not (%pd-slab-entry? cur))
      (values #f '() 0 0)
      (using (e cur :- %pd-slab-entry)
        (let-values (((ok? sl cnt bts)
                      (do-with-lock e.mu
                        (if (or e.closed? (fx>= e.count expected))
                          (let-values (((s0 c0 b0) (%steal-slab-entry-locked! e)))
                            (values #t s0 c0 b0))
                          (values #f '() 0 0)))))
          (when ok?
            (when (fx> cnt 0)
              (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 cnt) (memory-order relaxed))
              (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 bts) (memory-order relaxed)))
            (%drop-slab-entry-index! e.key e))
          (values ok? sl cnt bts))))))

(def (pd-slab-stage-take! (stage-id : :string) (stream-id : :fixnum) (expected : :fixnum)
                          timeout-s: (timeout-s : :real := 5.0)
                          peer-did: (peer-did : :string := ""))
  (if (fx<= expected 0)
    (values '() 0 0)
    (let ((entry (%get-or-create-slab-entry! stage-id stream-id peer-did))
          (deadline (+ (%stage-now-s) (exact->inexact timeout-s))))
      (using (e entry :- %pd-slab-entry)
        (let-values (((sl cnt bts)
                      (begin
                        (mutex-lock! e.mu)
                        (when (and (fx= (string-length e.peer-did) 0) (fx> (string-length peer-did) 0))
                          (set! e.peer-did peer-did))
                        (set! e.expected expected)
                        (let lp ()
                          (when (and (not e.closed?) (fx< e.count expected))
                            (let ((rem (- deadline (%stage-now-s))))
                              (when (> rem 0.0)
                                (mutex-unlock! e.mu e.cv rem)
                                (mutex-lock! e.mu)
                                (lp)))))
                        (let-values (((s0 c0 b0) (%steal-slab-entry-locked! e)))
                          (mutex-unlock! e.mu)
                          (values s0 c0 b0)))))
          (when (fx> cnt 0)
            (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 cnt) (memory-order relaxed))
            (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 bts) (memory-order relaxed)))
          (%drop-slab-entry-index! e.key e)
          (values sl cnt bts))))))

(def (%purge-slab-entries! pred) => :fixnum
  (let ((victims
         (do-with-lock %pd-slab-index-mu
           (let ((acc '()))
             (hash-for-each
               (lambda (k v)
                 (let ((e (:- v %pd-slab-entry)))
                   (when (pred e) (set! acc (cons (cons k e) acc)))))
               %pd-slab-keys)
             (for-each
               (lambda (kv)
                 (hash-remove! %pd-slab-keys (car kv))
                 (concurrent-table-delete! %pd-slab-stage-ct (car kv)))
               acc)
             acc)))
        (tot-c 0)
        (tot-b 0))
    (for-each
      (lambda (kv)
        (using (e (cdr kv) :- %pd-slab-entry)
          (let-values (((sl cnt bts) (do-with-lock e.mu (%steal-slab-entry-locked! e))))
            (when (pair? sl) (pd-slab-stage-release-slabs! e.stage-id sl))
            (set! tot-c (fx+ tot-c cnt))
            (set! tot-b (fx+ tot-b bts)))))
      victims)
    (when (fx> tot-c 0)
      (atomic-fxbox-fetch-add! *pd-slab-live-count* (fx- 0 tot-c) (memory-order relaxed))
      (atomic-fxbox-fetch-add! *pd-slab-live-bytes* (fx- 0 tot-b) (memory-order relaxed))
      (atomic-fxbox-fetch-add! *pd-slab-purged-cnt* tot-c (memory-order relaxed))
      (atomic-fxbox-fetch-add! *pd-slab-purged-bts* tot-b (memory-order relaxed)))
    tot-c))

(def (pd-slab-stage-purge-peer! (peer-did : :string) stage-id: (stage-opt :? :string := #f)) => :fixnum
  (%purge-slab-entries!
    (lambda ((e :- %pd-slab-entry))
      (and (equal? e.peer-did peer-did)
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
