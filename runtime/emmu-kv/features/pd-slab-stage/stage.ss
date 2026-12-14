;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/concurrency
;;; Feature:   ActorDataPlaneLifecycleProtocol
;;;
;;; Zero-Mutex Zero-Condvar Lock-Free Inline-Atomic Treiber KV-Slab Staging &
;;; Disconnect Purge (`runtime/emmu-kv/features/pd-slab-stage/stage.ss`, companion to
;;; `engine-actor.ss`).
;;;
;;; Eliminates all 16 raw shard mutexes and 9 heap-boxed global atomic counters:
;;;   - 16-shard 128B-isolated inline `struct-atomic-cas!` immutable alist
;;;     directory paired with `ConcurrentTable` hot lookup (`formal contract`).
;;;   - Sealed `%pd-slab-entry` with single-CAS Treiber `slabs-slot` push-vs-steal
;;;     and native 4-state `:std/sync/completion` `%completion-wait-deadline!`.
;;;   - Single 128B-isolated inline `struct-atomic-*` `%pd-slab-telemetry` record.
;;; Grounded in `dev/proofs/lean/ActorDataPlaneLifecycleProtocolSafety.lean`
;;; and `dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt` (`formal contract`).

(import :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :tao3k/kontinuum/runtime/emmu-kv/features/slab-buffer-pool/pool
        "./types.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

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
        pd-slab-stage-stats
        (struct-out runtime-pd-slab-stage-adapter)
        make-pd-slab-stage-iface)

(def %slab-closed-sentinel  '#(pd-slab-closed))
(def %slab-timeout-sentinel '#(pd-slab-timeout))

(def (%stage-now-s) => :flonum
  (:- (exact->inexact (host-clock-now-s)) :flonum))

;; Sealed inline-atomic staging entry: ZERO mutexes, ZERO condvars.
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

;; 128B cache-line-isolated lock-free shard bucket (immutable alist of `(key . entry)`).
(defstruct %pd-slab-shard-bucket
  ((head-slot : :t)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum) (pad-h :- :fixnum)
   (pad-i :- :fixnum) (pad-j :- :fixnum) (pad-k :- :fixnum) (pad-l :- :fixnum)
   (pad-m :- :fixnum) (pad-n :- :fixnum) (pad-o :- :fixnum))
  final: #t)

;; Inline-atomic global telemetry record (ZERO heap-boxed `atomic-fxbox`es).
(defstruct %pd-slab-telemetry
  ((live-count   :- :fixnum)
   (live-bytes   :- :fixnum)
   (recv-total   :- :fixnum)
   (recv-bytes   :- :fixnum)
   (purged-cnt   :- :fixnum)
   (purged-bts   :- :fixnum)
   (recycled     :- :fixnum)
   (shm-staged   :- :fixnum)
   (shm-released :- :fixnum)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum))
  final: #t)

(def +pd-slab-index-shards+ 16)
(def %pd-slab-stage-ct      (make-concurrent-table 128 equal? equal?-hash))
(def %pd-slab-stage-pools   (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-stage-hooks   (make-concurrent-table 64 equal? equal?-hash))
(def %pd-slab-shards
  (let ((v (make-vector +pd-slab-index-shards+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +pd-slab-index-shards+) v)
      (vector-set! v i (make-%pd-slab-shard-bucket '() 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)))))
(def %pd-slab-tel (make-%pd-slab-telemetry 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0))

(def (%pd-slab-shard-idx (k : :string)) => :fixnum
  (fxand (equal?-hash k) (fx- +pd-slab-index-shards+ 1)))

(defrules %tel-add! ()
  ((_ slot delta order)
   (let lp ()
     (let* ((cur  (:- (struct-atomic-ref %pd-slab-telemetry %pd-slab-tel slot relaxed) :fixnum))
            (nxt  (fx+ cur delta))
            (prev (:- (struct-atomic-cas! %pd-slab-telemetry %pd-slab-tel slot cur nxt order) :fixnum)))
       (if (fx= prev cur) nxt (lp))))))

(defrules %tel-ref ()
  ((_ slot)
   (:- (struct-atomic-ref %pd-slab-telemetry %pd-slab-tel slot acquire) :fixnum)))

(def (pd-slab-stage-bind-pool! (stage-id : :string) (pool :? slab-buffer-pool)) => :void
  (if pool
    (concurrent-table-set! %pd-slab-stage-pools stage-id pool)
    (concurrent-table-delete! %pd-slab-stage-pools stage-id))
  (void))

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
           (begin (%tel-add! recycled 1 relaxed) #t))))
   (else
    (let ((hook (concurrent-table-ref %pd-slab-stage-hooks stage-id #f)))
      (and (procedure? hook)
           (begin
             (with-catch
               (lambda (e)
                 (display (string-append "[pd-slab-stage] release hook fault ("
                                         stage-id "): " (error-message e) "\n")
                          (host-console-error-port)))
               (lambda () (hook payload)))
             (%tel-add! shm-released 1 relaxed)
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
    (let* ((cur  (:- (struct-atomic-ref %pd-slab-entry e count-slot sequentially-consistent) :fixnum))
           (nxt  (fx+ cur 1))
           (prev (:- (struct-atomic-cas! %pd-slab-entry e count-slot cur nxt sequentially-consistent) :fixnum)))
      (if (fx= prev cur) nxt (lp)))))

(def (%alist-remove-exact (xs : :list) (k : :string) (e : %pd-slab-entry))
  (let lp ((ys xs) (acc '()) (found? #f))
    (if (null? ys)
      (values (if found? (reverse acc) xs) found?)
      (let ((p (car ys)))
        (if (and (not found?) (equal? (car p) k) (eq? (cdr p) e))
          (lp (cdr ys) acc #t)
          (lp (cdr ys) (cons p acc) found?))))))

(def (%entry-closed? (e : %pd-slab-entry)) => :boolean
  (eq? (struct-atomic-ref %pd-slab-entry e slabs-slot sequentially-consistent)
       %slab-closed-sentinel))

(def (%refresh-slab-ct-entry! (k : :string) (bkt : %pd-slab-shard-bucket)) => :void
  (let* ((head (:- (struct-atomic-ref %pd-slab-shard-bucket bkt head-slot acquire) :list))
         (hit  (assoc k head)))
    (if (and hit (not (%entry-closed? (:- (cdr hit) %pd-slab-entry))))
      (concurrent-table-set! %pd-slab-stage-ct k (cdr hit))
      (concurrent-table-delete! %pd-slab-stage-ct k)))
  (void))

(def (%get-or-create-slab-entry! (stage-id : :string) (stream-id : :fixnum) (peer-did : :string))
  => %pd-slab-entry
  (let* ((k (%pd-slab-key stage-id stream-id))
         (cur (concurrent-table-ref %pd-slab-stage-ct k #f)))
    (if (and (%pd-slab-entry? cur) (not (%entry-closed? (:- cur %pd-slab-entry))))
      (:- cur %pd-slab-entry)
      (let ((bkt  (:- (vector-ref %pd-slab-shards (%pd-slab-shard-idx k)) %pd-slab-shard-bucket))
            (cand (make-%pd-slab-entry
                    k stage-id stream-id
                    (make-completion 'kont-pd-slab-ready)
                    peer-did '() 0 0)))
        (let cas-lp ()
          (let* ((head (:- (struct-atomic-ref %pd-slab-shard-bucket bkt head-slot acquire) :list))
                 (hit  (assoc k head)))
            (if hit
              (let ((existing (:- (cdr hit) %pd-slab-entry)))
                (if (%entry-closed? existing)
                  (begin
                    (%drop-slab-entry-index! k existing)
                    (cas-lp))
                  (begin
                    (concurrent-table-set! %pd-slab-stage-ct k existing)
                    (when (%entry-closed? existing)
                      (%refresh-slab-ct-entry! k bkt))
                    existing)))
              (let* ((nxt  (cons (cons k cand) head))
                     (prev (struct-atomic-cas! %pd-slab-shard-bucket bkt head-slot head nxt acquire-release)))
                (if (eq? prev head)
                  (begin
                    (concurrent-table-set! %pd-slab-stage-ct k cand)
                    (when (%entry-closed? cand)
                      (%refresh-slab-ct-entry! k bkt))
                    cand)
                  (cas-lp))))))))))

(def (%drop-slab-entry-index! (k : :string) (e : %pd-slab-entry)) => :void
  (let ((bkt (:- (vector-ref %pd-slab-shards (%pd-slab-shard-idx k)) %pd-slab-shard-bucket)))
    (let cas-lp ()
      (let ((head (:- (struct-atomic-ref %pd-slab-shard-bucket bkt head-slot acquire) :list)))
        (let-values (((nxt found?) (%alist-remove-exact head k e)))
          (when found?
            (let ((prev (struct-atomic-cas! %pd-slab-shard-bucket bkt head-slot head nxt acquire-release)))
              (if (eq? prev head)
                (let ((fresh (assoc k nxt)))
                  (if fresh
                    (concurrent-table-set! %pd-slab-stage-ct k (cdr fresh))
                    (concurrent-table-delete! %pd-slab-stage-ct k)))
                (cas-lp))))))))
  (void))

;; Single-winner linearizable Treiber stack steal/close (`slabs-slot -> %slab-closed-sentinel`).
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

(def (pd-slab-stage-put-item! (stage-id : :string) (peer-did : :string)
                              (stream-id : :fixnum) (block-idx : :fixnum)
                              payload (plen : :fixnum)
                              shm?: (shm? : :boolean := #f))
  => :boolean
  (let* ((safe-len (fxmax 0 plen))
         (entry (%get-or-create-slab-entry! stage-id stream-id peer-did))
         (node  (vector block-idx safe-len payload)))
    (%entry-set-peer-did-if-empty! entry peer-did)
    (%tel-add! live-count 1 acquire-release)
    (%tel-add! live-bytes safe-len acquire-release)
    (let cas-lp ()
      (let ((cur (struct-atomic-ref %pd-slab-entry entry slabs-slot acquire)))
        (if (eq? cur %slab-closed-sentinel)
          (begin
            (%tel-add! live-count -1 acquire-release)
            (%tel-add! live-bytes (fx- 0 safe-len) acquire-release)
            (%release-one-staged! stage-id payload)
            #f)
          (let* ((nxt  (cons node cur))
                 (prev (struct-atomic-cas! %pd-slab-entry entry slabs-slot cur nxt acquire-release)))
            (if (eq? prev cur)
              (begin
                (%tel-add! recv-total 1 relaxed)
                (%tel-add! recv-bytes safe-len relaxed)
                (when shm? (%tel-add! shm-staged 1 relaxed))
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
                (%tel-add! live-count (fx- 0 s-cnt) acquire-release)
                (%tel-add! live-bytes (fx- 0 s-bts) acquire-release))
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
          (%tel-add! live-count (fx- 0 cnt) acquire-release)
          (%tel-add! live-bytes (fx- 0 bts) acquire-release))
        (%drop-slab-entry-index! (&%pd-slab-entry-key entry) entry)
        (values sl cnt bts)))))

(def (%purge-slab-entries! pred) => :fixnum
  (let ((victims
         (let sh-lp ((sh 0) (all-v '()))
           (if (fx>= sh +pd-slab-index-shards+)
             all-v
             (let* ((bkt (:- (vector-ref %pd-slab-shards sh) %pd-slab-shard-bucket))
                    (vs
                     (let cas-lp ()
                       (let ((head (:- (struct-atomic-ref %pd-slab-shard-bucket bkt head-slot acquire) :list)))
                         (if (null? head)
                           '()
                           (let part ((xs head) (keep '()) (drop '()))
                             (if (null? xs)
                               (if (null? drop)
                                 '()
                                 (let* ((keep-ord (reverse keep))
                                        (prev (struct-atomic-cas! %pd-slab-shard-bucket bkt head-slot
                                                                  head keep-ord acquire-release)))
                                   (if (eq? prev head)
                                     (begin
                                       (for-each
                                         (lambda (kv)
                                           (let ((fresh (assoc (car kv) keep-ord)))
                                             (if fresh
                                               (concurrent-table-set! %pd-slab-stage-ct (car kv) (cdr fresh))
                                               (concurrent-table-delete! %pd-slab-stage-ct (car kv)))))
                                         drop)
                                       drop)
                                     (cas-lp))))
                               (let* ((kv (car xs))
                                      (e  (:- (cdr kv) %pd-slab-entry)))
                                 (if (pred e)
                                   (part (cdr xs) keep (cons kv drop))
                                   (part (cdr xs) (cons kv keep) drop))))))))))
               (sh-lp (fx+ sh 1) (if (null? vs) all-v (append vs all-v)))))))
        (tot-c 0)
        (tot-b 0))
    (for-each
      (lambda (kv)
        (using (e (cdr kv) :- %pd-slab-entry)
          (let-values (((sl cnt bts) (%steal-slab-entry! e)))
            (let ((bkt (:- (vector-ref %pd-slab-shards (%pd-slab-shard-idx e.key)) %pd-slab-shard-bucket)))
              (%refresh-slab-ct-entry! e.key bkt))
            (when (pair? sl) (pd-slab-stage-release-slabs! e.stage-id sl))
            (set! tot-c (fx+ tot-c cnt))
            (set! tot-b (fx+ tot-b bts)))))
      victims)
    (when (fx> tot-c 0)
      (%tel-add! live-count (fx- 0 tot-c) acquire-release)
      (%tel-add! live-bytes (fx- 0 tot-b) acquire-release)
      (%tel-add! purged-cnt tot-c relaxed)
      (%tel-add! purged-bts tot-b relaxed))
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
  `((live-slabs . ,(%tel-ref live-count))
    (live-bytes . ,(%tel-ref live-bytes))
    (live-streams . ,(concurrent-table-size %pd-slab-stage-ct))
    (received-total . ,(%tel-ref recv-total))
    (received-bytes . ,(%tel-ref recv-bytes))
    (purged-total . ,(%tel-ref purged-cnt))
    (purged-bytes . ,(%tel-ref purged-bts))
    (recycled-total . ,(%tel-ref recycled))
    (shm-staged-total . ,(%tel-ref shm-staged))
    (shm-released-total . ,(%tel-ref shm-released))))

(defstruct runtime-pd-slab-stage-adapter () final: #t)

(defmethod {bind-pool! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id pool)
    (pd-slab-stage-bind-pool! stage-id pool)))

(defmethod {bind-release-hook! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id hook)
    (pd-slab-stage-bind-release-hook! stage-id hook)))

(defmethod {release-slabs! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id slabs)
    (pd-slab-stage-release-slabs! stage-id slabs)))

(defmethod {put! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id peer-did stream-id block-idx payload)
    (pd-slab-stage-put! stage-id peer-did stream-id block-idx payload)))

(defmethod {try-take-ready! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id stream-id expected)
    (pd-slab-stage-try-take-ready! stage-id stream-id expected)))

(defmethod {take! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id stream-id expected timeout-s peer-did)
    (pd-slab-stage-take! stage-id stream-id expected timeout-s: timeout-s peer-did: peer-did)))

(defmethod {purge-peer! runtime-pd-slab-stage-adapter}
  (lambda (_self peer-did stage-opt)
    (pd-slab-stage-purge-peer! peer-did stage-id: stage-opt)))

(defmethod {purge-stage! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id)
    (pd-slab-stage-purge-stage! stage-id)))

(defmethod {purge-stream! runtime-pd-slab-stage-adapter}
  (lambda (_self stage-id stream-id)
    (pd-slab-stage-purge-stream! stage-id stream-id)))

(defmethod {stats runtime-pd-slab-stage-adapter}
  (lambda (_self)
    (pd-slab-stage-stats)))

(def (make-pd-slab-stage-iface)
  (PdSlabStageIface (make-runtime-pd-slab-stage-adapter)))
