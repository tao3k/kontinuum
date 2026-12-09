;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Partitioned Remote Fact-Retraction Topic Directory, Decentralized
;;; Wait-Free Prefix Affinity Table & Compact 256-Bit MoE Hot-Expert Residency
;;; Bitmap (`runtime/concurrency/topic-directory.ss`).
;;;
;;; Implements ADR-0073 §3.9 Laws 2, 4 (remote mesh) & 5 (`REQ-ANIP-2/4/5`),
;;; grounded in `dev/proofs/lean/TopicDirectoryAffinitySafety.lean` (4/4 thms).
;;; Zero dependency on `server/` or `csrc/` FFI (Lever E compliant); zero
;;; `thread-sleep!`, zero `Any`/`:t`, zero `getenv(`.

(import :std/sync/atomic
        :std/sync/concurrent
        :std/sync/mutex-guard
        "./atomic.ss")

(export ;; Partitioned remote fact-retraction TopicDirectory (`REQ-ANIP-4`)
        (struct-out topic-directory)
        new-topic-directory
        topic-directory-subscribe!
        topic-directory-unsubscribe!
        topic-directory-remove-node!
        topic-directory-targets
        topic-directory-record-dispatch!
        topic-directory-has-topic?
        topic-directory-stats
        ;; Compact MoE hot-expert residency bitmap (`REQ-ANIP-5`, default 256 bits = 32B)
        make-expert-bitmap
        expert-bitmap-from-ids
        expert-bitmap->ids
        expert-bitmap-set!
        expert-bitmap-popcount
        expert-bitmap-overlap
        expert-bitmap-cold-misses
        expert-bitmap-union-count
        expert-bitmap-jaccard
        ;; Decentralized wait-free prefix + expert affinity table (`REQ-ANIP-2/5`)
        (struct-out affinity-entry)
        (struct-out affinity-directory)
        new-affinity-directory
        affinity-put!
        affinity-lookup
        affinity-delete!
        affinity-evict-node!
        affinity-advance-epoch!
        worker-expert-bitmap-set!
        worker-expert-bitmap-ref
        select-expert-affinity-node)

(def (%make-str-ct (buckets : :fixnum))
  (make-concurrent-table buckets equal? equal?-hash))
(def (%sct-ref ct key) (concurrent-table-ref ct key #f))
(def (%sct-set! ct key val) (concurrent-table-set! ct key val))
(def (%sct-delete! ct key) => :boolean (concurrent-table-delete! ct key))
(def (%sct-size ct) => :fixnum (concurrent-table-size ct))

;; ============================================================================
;; 1. Partitioned Remote Fact-Retraction Topic Directory (`REQ-ANIP-4`)
;; ============================================================================

(def +TOPIC-STRIPES+ 64)

(def (%topic-stripe-mu (stripes : :vector) key) => :mutex
  (:- (vector-ref stripes (fxand (equal?-hash key) (fx- +TOPIC-STRIPES+ 1))) :mutex))

;; Lock order strictly `meta-mu -> stripe-mu -> bk.mu` (zero ABA delete-vs-create
;; or subscribe-vs-remove membership drift).
;; `nodes-snap` holds an atomic-box of an immutable COW list of subscribed `node-id`
;; strings so `topic-directory-targets` executes 100% wait-free with acquire ordering.
(defstruct %topic-bucket
  ((mu         : :mutex)
   (counts     : :object)   ;; equal? hash-table: node-id (string) -> positive fixnum count
   (nodes-snap : :object)   ;; atomic-box holding immutable COW list of subscribed node-ids
   (closed?    :- :boolean))
  final: #t)

(def (%new-topic-bucket) => %topic-bucket
  (make-%topic-bucket (make-mutex 'kont-topic-bkt) (make-hash-table) (make-atomic-box '()) #f))

(def (%new-topic-bucket-with (node-id : :string) (delta : :fixnum)) => %topic-bucket
  (let ((ht (make-hash-table)))
    (hash-put! ht node-id delta)
    (make-%topic-bucket (make-mutex 'kont-topic-bkt) ht (make-atomic-box (list node-id)) #f)))

(defstruct topic-directory
  ((key-ct           : :object)   ;; ConcurrentTable[fact-key -> %topic-bucket]
   (stripes          : :vector)   ;; 64 striped mutexes for safe create/unlink
   (meta-mu          : :mutex)    ;; outer lock guarding `node-keys`, `opaque-tbl` & key-ct parity
   (node-keys        : :object)   ;; equal? hash-table: node-id -> (hash-table fact-key -> count)
   (opaque-tbl       : :object)   ;; equal? hash-table: node-id -> positive opaque count
   (opaque-snap      : :object)   ;; atomic-box holding immutable COW list of opaque node-ids
   opaque-node-cnt
   stat-routed-frames
   stat-suppressed-frames
   stat-lookups)
  final: #t
  id: tao3k/kontinuum#topic-directory)

(def (new-topic-directory (min-buckets : :fixnum := 1024)) => topic-directory
  (let ((st (make-vector +TOPIC-STRIPES+ #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i +TOPIC-STRIPES+)
        (vector-set! st i (make-mutex 'kont-topic-stripe))
        (lp (fx+ i 1))))
    (make-topic-directory
      (%make-str-ct min-buckets) st
      (make-mutex 'kont-topic-meta)
      (make-hash-table)
      (make-hash-table)
      (make-atomic-box '())
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-fx-counter 0))))

(def (%topic-key-inc! ct (stripes : :vector) key (node-id : :string) (delta : :fixnum)) => :void
  (let ((raw (%sct-ref ct key))
        (done? #f))
    (when (%topic-bucket? raw)
      (using (bk (:- raw %topic-bucket) :- %topic-bucket)
        (with-owned-mutex-wait bk.mu
          (unless bk.closed?
            (let ((prev (:- (or (hash-get bk.counts node-id) 0) :fixnum)))
              (hash-put! bk.counts node-id (fx+ prev delta))
              (when (fx= prev 0)
                (atomic-box-set! bk.nodes-snap
                                 (cons node-id (:- (atomic-box-ref bk.nodes-snap (memory-order acquire)) :list))
                                 (memory-order release))))
            (set! done? #t)))))
    (unless done?
      (let ((smu (%topic-stripe-mu stripes key)))
        (with-owned-mutex-wait smu
          (let ((cur (%sct-ref ct key)))
            (if (%topic-bucket? cur)
              (using (bk (:- cur %topic-bucket) :- %topic-bucket)
                (let ((was-closed?
                       (with-owned-mutex-wait bk.mu
                         (if bk.closed?
                           #t
                           (let ((prev (:- (or (hash-get bk.counts node-id) 0) :fixnum)))
                             (hash-put! bk.counts node-id (fx+ prev delta))
                             (when (fx= prev 0)
                               (atomic-box-set!
                                 bk.nodes-snap
                                 (cons node-id (:- (atomic-box-ref bk.nodes-snap (memory-order acquire)) :list))
                                 (memory-order release)))
                             #f)))))
                  (when was-closed?
                    (%sct-set! ct key (%new-topic-bucket-with node-id delta)))))
              (%sct-set! ct key (%new-topic-bucket-with node-id delta))))))))
  (void))

(def (%topic-key-dec! ct (stripes : :vector) key (node-id : :string) (delta : :fixnum)) => :void
  (let ((raw (%sct-ref ct key)))
    (when (%topic-bucket? raw)
      (let ((maybe-empty?
             (using (bk (:- raw %topic-bucket) :- %topic-bucket)
               (with-owned-mutex-wait bk.mu
                 (let ((prev (hash-get bk.counts node-id)))
                   (when (fixnum? prev)
                     (let ((nxt (fx- (:- prev :fixnum) delta)))
                       (if (fx> nxt 0)
                         (hash-put! bk.counts node-id nxt)
                         (begin
                           (hash-remove! bk.counts node-id)
                           (atomic-box-set! bk.nodes-snap (hash-keys bk.counts) (memory-order release)))))))
                 (and (not bk.closed?) (fx= (hash-length bk.counts) 0))))))
        (when maybe-empty?
          (let ((smu (%topic-stripe-mu stripes key)))
            (with-owned-mutex-wait smu
              (when (eq? (%sct-ref ct key) raw)
                (using (bk (:- raw %topic-bucket) :- %topic-bucket)
                  (with-owned-mutex-wait bk.mu
                    (when (and (not bk.closed?) (fx= (hash-length bk.counts) 0))
                      (set! bk.closed? #t)
                      (atomic-box-set! bk.nodes-snap '() (memory-order release))
                      (%sct-delete! ct key)))))))))))
  (void))

;; Strict `meta-mu -> stripe-mu -> bk.mu` lock order guarantees atomic parity between
;; `node-keys` and `key-ct` across concurrent `subscribe!`, `unsubscribe!`, and `remove-node!`.
(def (topic-directory-subscribe! (dir : topic-directory)
                                 (node-id : :string)
                                 (keys : :list)
                                 (opaque? : :boolean := #f))
  => :void
  (using (d dir :- topic-directory)
    (with-owned-mutex-wait d.meta-mu
      (if opaque?
        (let ((prev (:- (or (hash-get d.opaque-tbl node-id) 0) :fixnum)))
          (hash-put! d.opaque-tbl node-id (fx+ prev 1))
          (when (fx= prev 0)
            (atomic-box-set! d.opaque-snap
                             (cons node-id (:- (atomic-box-ref d.opaque-snap (memory-order acquire)) :list))
                             (memory-order release))
            (fx-counter-add! d.opaque-node-cnt 1)))
        (when (pair? keys)
          (let ((nt (or (hash-get d.node-keys node-id)
                        (let ((fresh (make-hash-table)))
                          (hash-put! d.node-keys node-id fresh)
                          fresh))))
            (for-each
              (lambda (k)
                (%topic-key-inc! d.key-ct d.stripes k node-id 1)
                (hash-put! nt k (fx+ (:- (or (hash-get nt k) 0) :fixnum) 1)))
              keys))))))
  (void))

(def (topic-directory-unsubscribe! (dir : topic-directory)
                                   (node-id : :string)
                                   (keys : :list)
                                   (opaque? : :boolean := #f))
  => :void
  (using (d dir :- topic-directory)
    (with-owned-mutex-wait d.meta-mu
      (if opaque?
        (let ((prev (hash-get d.opaque-tbl node-id)))
          (when (fixnum? prev)
            (let ((nxt (fx- (:- prev :fixnum) 1)))
              (if (fx> nxt 0)
                (hash-put! d.opaque-tbl node-id nxt)
                (begin
                  (hash-remove! d.opaque-tbl node-id)
                  (atomic-box-set! d.opaque-snap (hash-keys d.opaque-tbl) (memory-order release))
                  (fx-counter-add! d.opaque-node-cnt -1))))))
        (when (pair? keys)
          (let ((nt (hash-get d.node-keys node-id)))
            (when nt
              (for-each
                (lambda (k)
                  (let ((prev (hash-get nt k)))
                    (when (and (fixnum? prev) (fx> (:- prev :fixnum) 0))
                      (let ((nxt (fx- (:- prev :fixnum) 1)))
                        (if (fx> nxt 0)
                          (hash-put! nt k nxt)
                          (hash-remove! nt k)))
                      (%topic-key-dec! d.key-ct d.stripes k node-id 1))))
                keys)
              (when (fx= (hash-length nt) 0)
                (hash-remove! d.node-keys node-id))))))))
  (void))

;; Instant crash/disconnect cleanup (`mark-worker-down!`): zero stale remote frames!
(def (topic-directory-remove-node! (dir : topic-directory) (node-id : :string)) => :fixnum
  (using (d dir :- topic-directory)
    (:-
      (with-owned-mutex-wait d.meta-mu
        (let ((pairs '())
              (had-opaque? #f))
          (let ((nt (hash-get d.node-keys node-id)))
            (when nt
              (hash-for-each (lambda (k cnt) (set! pairs (cons (cons k (:- cnt :fixnum)) pairs))) nt)
              (hash-remove! d.node-keys node-id)))
          (when (hash-key? d.opaque-tbl node-id)
            (hash-remove! d.opaque-tbl node-id)
            (atomic-box-set! d.opaque-snap (hash-keys d.opaque-tbl) (memory-order release))
            (fx-counter-add! d.opaque-node-cnt -1)
            (set! had-opaque? #t))
          (for-each
            (lambda (pr) (%topic-key-dec! d.key-ct d.stripes (car pr) node-id (:- (cdr pr) :fixnum)))
            pairs)
          (fx+ (length pairs) (if had-opaque? 1 0))))
      :fixnum)))

;; Returns deduplicated list of `node-id` strings that MUST receive `lost-keys`.
;; 100% WAIT-FREE read path via acquire-loaded atomic COW snapshots.
(def (topic-directory-targets (dir : topic-directory) (lost-keys : :list)) => :list
  (if (null? lost-keys)
    '()
    (using (d dir :- topic-directory)
      (fx-counter-add! d.stat-lookups 1)
      (let ((has-opaque? (fx> (fx-counter-ref d.opaque-node-cnt) 0)))
        (if (and (not has-opaque?) (null? (cdr lost-keys)))
          ;; Zero-alloc single-key wait-free fast path (no hash-table, no lock, no copy).
          (let ((raw (%sct-ref d.key-ct (car lost-keys))))
            (if (%topic-bucket? raw)
              (:- (atomic-box-ref (%topic-bucket-nodes-snap (:- raw %topic-bucket)) (memory-order acquire))
                  :list)
              '()))
          (let ((seen #f)
                (out  '())
                (cnt  0))
            (def (add-node! nid)
              (cond
               (seen
                (unless (hash-key? seen nid)
                  (hash-put! seen nid #t)
                  (set! out (cons nid out))
                  (set! cnt (fx+ cnt 1))))
               ((member nid out) (void))
               (else
                (set! out (cons nid out))
                (set! cnt (fx+ cnt 1))
                (when (fx= cnt 8)
                  (let ((ht (make-hash-table)))
                    (for-each (lambda (x) (hash-put! ht x #t)) out)
                    (set! seen ht))))))
            (for-each
              (lambda (k)
                (let ((raw (%sct-ref d.key-ct k)))
                  (when (%topic-bucket? raw)
                    (for-each add-node!
                      (:- (atomic-box-ref (%topic-bucket-nodes-snap (:- raw %topic-bucket))
                                          (memory-order acquire))
                          :list)))))
              lost-keys)
            (when has-opaque?
              (for-each add-node!
                (:- (atomic-box-ref d.opaque-snap (memory-order acquire)) :list)))
            (reverse out)))))))

(def (topic-directory-record-dispatch! (dir : topic-directory)
                                       (sent : :fixnum)
                                       (total-healthy : :fixnum))
  => :void
  (using (d dir :- topic-directory)
    (when (fx> sent 0) (fx-counter-add! d.stat-routed-frames sent))
    (let ((sup (fxmax 0 (fx- total-healthy sent))))
      (when (fx> sup 0) (fx-counter-add! d.stat-suppressed-frames sup))))
  (void))

(def (topic-directory-has-topic? (dir : topic-directory) key) => :boolean
  (using (d dir :- topic-directory)
    (let ((raw (%sct-ref d.key-ct key)))
      (and (%topic-bucket? raw)
           (not (%topic-bucket-closed? (:- raw %topic-bucket)))))))

(def (topic-directory-stats (dir : topic-directory))
  (using (d dir :- topic-directory)
    (let ((tracked (:- (with-owned-mutex-wait d.meta-mu (hash-length d.node-keys)) :fixnum)))
      `((topic_keys_count . ,(%sct-size d.key-ct))
        (opaque_nodes_count . ,(fx-counter-ref d.opaque-node-cnt))
        (tracked_nodes_count . ,tracked)
        (lookups_total . ,(fx-counter-ref d.stat-lookups))
        (routed_frames_total . ,(fx-counter-ref d.stat-routed-frames))
        (suppressed_frames_total . ,(fx-counter-ref d.stat-suppressed-frames))))))

;; ============================================================================
;; 2. Compact 256-Bit MoE Hot-Expert Residency Bitmap (`REQ-ANIP-5`)
;; ============================================================================

;; 8 x 32-bit unsigned words (`u32vector`) = 32 bytes for `E = 256` experts (Qwen4-35B-A3B).
(def (%popcount32 (x0 : :fixnum)) => :fixnum
  (let* ((x  (fxand x0 #xFFFFFFFF))
         (x1 (fx- x (fxand (fxarithmetic-shift-right x 1) #x55555555)))
         (x2 (fx+ (fxand x1 #x33333333)
                  (fxand (fxarithmetic-shift-right x1 2) #x33333333)))
         (x3 (fxand (fx+ x2 (fxarithmetic-shift-right x2 4)) #x0F0F0F0F))
         (x4 (fx+ x3 (fxarithmetic-shift-right x3 8)))
         (x5 (fx+ x4 (fxarithmetic-shift-right x4 16))))
    (fxand x5 #x3F)))

(def (make-expert-bitmap (num-experts : :fixnum := 256)) => :u32vector
  (let ((words (fxmax 1 (fxquotient (fx+ (fxmax 1 num-experts) 31) 32))))
    (make-u32vector words 0)))

(def (expert-bitmap-set! (bm : :u32vector) (eid : :fixnum)) => :void
  (when (fx>= eid 0)
    (let ((w (fxarithmetic-shift-right eid 5))
          (b (fxand eid 31)))
      (when (fx< w (u32vector-length bm))
        (u32vector-set! bm w (fxior (u32vector-ref bm w)
                                    (fxarithmetic-shift-left 1 b))))))
  (void))

(def (expert-bitmap-from-ids (ids : :list) (num-experts : :fixnum := 256)) => :u32vector
  (let ((bm (make-expert-bitmap num-experts)))
    (for-each
      (lambda (x) (when (fixnum? x) (expert-bitmap-set! bm (:- x :fixnum))))
      ids)
    bm))

(def (expert-bitmap->ids (bm : :u32vector)) => :list
  (let ((nw (u32vector-length bm)))
    (let wlp ((w 0 :- :fixnum) (acc '() :- :list))
      => :list
      (if (fx>= w nw)
        (reverse acc)
        (let ((word (u32vector-ref bm w)))
          (if (fx= word 0)
            (wlp (fx+ w 1) acc)
            (let blp ((b 0 :- :fixnum) (cur acc :- :list))
              => :list
              (if (fx>= b 32)
                (wlp (fx+ w 1) cur)
                (blp (fx+ b 1)
                     (if (fx= (fxand word (fxarithmetic-shift-left 1 b)) 0)
                       cur
                       (cons (fx+ (fxarithmetic-shift-left w 5) b) cur)))))))))))

(def (expert-bitmap-popcount (bm : :u32vector)) => :fixnum
  (let ((nw (u32vector-length bm)))
    (let lp ((w 0 :- :fixnum) (acc 0 :- :fixnum))
      => :fixnum
      (if (fx>= w nw)
        acc
        (lp (fx+ w 1) (fx+ acc (%popcount32 (u32vector-ref bm w))))))))

(def (expert-bitmap-overlap (a : :u32vector) (b : :u32vector)) => :fixnum
  (let ((nw (fxmin (u32vector-length a) (u32vector-length b))))
    (let lp ((w 0 :- :fixnum) (acc 0 :- :fixnum))
      => :fixnum
      (if (fx>= w nw)
        acc
        (lp (fx+ w 1) (fx+ acc (%popcount32 (fxand (u32vector-ref a w) (u32vector-ref b w)))))))))

(def (expert-bitmap-cold-misses (req : :u32vector) (node : :u32vector)) => :fixnum
  (let ((nr (u32vector-length req))
        (nn (u32vector-length node)))
    (let lp ((w 0 :- :fixnum) (acc 0 :- :fixnum))
      => :fixnum
      (if (fx>= w nr)
        acc
        (let ((rw (u32vector-ref req w))
              (nw (if (fx< w nn) (u32vector-ref node w) 0)))
          (lp (fx+ w 1) (fx+ acc (%popcount32 (fxand rw (fxnot nw))))))))))

(def (expert-bitmap-union-count (a : :u32vector) (b : :u32vector)) => :fixnum
  (let ((na (u32vector-length a))
        (nb (u32vector-length b)))
    (let ((mx (fxmax na nb)))
      (let lp ((w 0 :- :fixnum) (acc 0 :- :fixnum))
        => :fixnum
        (if (fx>= w mx)
          acc
          (let ((aw (if (fx< w na) (u32vector-ref a w) 0))
                (bw (if (fx< w nb) (u32vector-ref b w) 0)))
            (lp (fx+ w 1) (fx+ acc (%popcount32 (fxior aw bw))))))))))

(def (expert-bitmap-jaccard (a : :u32vector) (b : :u32vector)) => :flonum
  (let ((u (expert-bitmap-union-count a b)))
    (if (fx= u 0)
      0.0
      (fl/ (exact->inexact (expert-bitmap-overlap a b)) (exact->inexact u)))))

;; ============================================================================
;; 3. Decentralized Wait-Free Prefix & Expert Affinity Directory (`REQ-ANIP-2`)
;; ============================================================================

(defstruct affinity-entry
  ((node-id         : :string)
   (epoch           : :fixnum)
   (warm-blocks     : :fixnum)
   (producer-digest : :string))
  final: #t
  id: tao3k/kontinuum#affinity-entry)

(defstruct affinity-directory
  ((prefix-ct    : :object)   ;; ConcurrentTable[prefix-or-sid -> affinity-entry]
   (expert-ct    : :object)   ;; ConcurrentTable[node-id -> u32vector]
   (evict-mu     : :mutex)    ;; write-side index only; reads are 100% wait-free!
   (keys-by-node : :object)   ;; equal? hash-table: node-id -> (hash-table key -> #t)
   (node-by-key  : :object)   ;; equal? hash-table: key -> node-id (O(1) scrub on delete/move)
   stat-hits
   stat-misses)
  final: #t
  id: tao3k/kontinuum#affinity-directory)

(def (new-affinity-directory (min-buckets : :fixnum := 1024)) => affinity-directory
  (make-affinity-directory
    (%make-str-ct min-buckets)
    (%make-str-ct 64)
    (make-mutex 'kont-aff-evict)
    (make-hash-table)
    (make-hash-table)
    (make-fx-counter 0)
    (make-fx-counter 0)))

(def (%affinity-scrub-key-locked! (d : affinity-directory) (key : :string)) => :void
  (using (ad d :- affinity-directory)
    (let ((old-nid (hash-get ad.node-by-key key)))
      (when old-nid
        (hash-remove! ad.node-by-key key)
        (let ((nt (hash-get ad.keys-by-node old-nid)))
          (when nt
            (hash-remove! nt key)
            (when (fx= (hash-length nt) 0)
              (hash-remove! ad.keys-by-node old-nid)))))))
  (void))

(def (affinity-put! (dir : affinity-directory)
                    (key : :string)
                    (node-id : :string)
                    (epoch : :fixnum)
                    (warm-blocks : :fixnum := 0)
                    (producer-digest : :string := ""))
  => :void
  (using (d dir :- affinity-directory)
    (%sct-set! d.prefix-ct key (make-affinity-entry node-id epoch warm-blocks producer-digest))
    (with-owned-mutex-wait d.evict-mu
      (let ((prev-nid (hash-get d.node-by-key key)))
        (unless (and prev-nid (equal? prev-nid node-id))
          (%affinity-scrub-key-locked! d key)
          (let ((nt (or (hash-get d.keys-by-node node-id)
                        (let ((fresh (make-hash-table)))
                          (hash-put! d.keys-by-node node-id fresh)
                          fresh))))
            (hash-put! nt key #t)
            (hash-put! d.node-by-key key node-id))))))
  (void))

;; 100% wait-free single-acquire read! Rejects stale entries when `expected-epoch >= 0`.
(def (affinity-lookup (dir : affinity-directory)
                      (key : :string)
                      (expected-epoch : :fixnum := -1))
  (using (d dir :- affinity-directory)
    (let ((raw (%sct-ref d.prefix-ct key)))
      (if (and (affinity-entry? raw)
               (or (fx< expected-epoch 0)
                   (fx= (affinity-entry-epoch (:- raw affinity-entry)) expected-epoch)))
        (begin (fx-counter-add! d.stat-hits 1) raw)
        (begin (fx-counter-add! d.stat-misses 1) #f)))))

(def (affinity-delete! (dir : affinity-directory) (key : :string)) => :boolean
  (using (d dir :- affinity-directory)
    (let ((del? (%sct-delete! d.prefix-ct key)))
      (with-owned-mutex-wait d.evict-mu
        (%affinity-scrub-key-locked! d key))
      del?)))

(def (affinity-evict-node! (dir : affinity-directory) (node-id : :string)) => :fixnum
  (using (d dir :- affinity-directory)
    (%sct-delete! d.expert-ct node-id)
    (let ((ks (:- (with-owned-mutex-wait d.evict-mu
                    (let ((nt (hash-get d.keys-by-node node-id))
                          (out '()))
                      (when nt
                        (hash-for-each
                          (lambda (k _v)
                            (set! out (cons k out))
                            (when (equal? (hash-get d.node-by-key k) node-id)
                              (hash-remove! d.node-by-key k)))
                          nt)
                        (hash-remove! d.keys-by-node node-id))
                      out))
                  :list))
          (n 0))
      (for-each
        (lambda (k)
          (let ((raw (%sct-ref d.prefix-ct k)))
            (when (and (affinity-entry? raw)
                       (equal? (affinity-entry-node-id (:- raw affinity-entry)) node-id))
              (%sct-delete! d.prefix-ct k)
              (set! n (fx+ n 1)))))
        ks)
      n)))

(def (affinity-advance-epoch! (dir : affinity-directory)
                              (new-epoch : :fixnum)
                              (dead-node-id :? :string := #f))
  => :void
  (when dead-node-id
    (affinity-evict-node! dir dead-node-id))
  (using (d dir :- affinity-directory)
    (let ((updates
           (:- (with-owned-mutex-wait d.evict-mu
                 (let ((acc '()))
                   (hash-for-each
                     (lambda (_nid nt)
                       (hash-for-each (lambda (k _v) (set! acc (cons k acc))) nt))
                     d.keys-by-node)
                   acc))
               :list)))
      (for-each
        (lambda (k)
          (let ((raw (%sct-ref d.prefix-ct k)))
            (when (affinity-entry? raw)
              (concurrent-table-update! d.prefix-ct k
                (lambda (found? cur)
                  (if (and found? (affinity-entry? cur))
                    (using (ae (:- cur affinity-entry) :- affinity-entry)
                      (if (and (not (and dead-node-id (equal? ae.node-id dead-node-id)))
                               (fx> new-epoch ae.epoch))
                        (make-affinity-entry ae.node-id new-epoch
                                             ae.warm-blocks ae.producer-digest)
                        cur))
                    cur))))))
        updates)))
  (void))

(def (worker-expert-bitmap-set! (dir : affinity-directory)
                                (node-id : :string)
                                (bm : :u32vector))
  => :void
  (using (d dir :- affinity-directory)
    (%sct-set! d.expert-ct node-id bm))
  (void))

(def (worker-expert-bitmap-ref (dir : affinity-directory) (node-id : :string))
  (using (d dir :- affinity-directory)
    (%sct-ref d.expert-ct node-id)))

;; Scores `node-ids` by `base-cost-fn(nid) + cold_misses(req-bm, node-bm) * cold-expert-ms`.
;; Returns `(values best-nid best-score best-cold best-overlap)`.
(def (select-expert-affinity-node (dir : affinity-directory)
                                  (node-ids : :list)
                                  (req-bm : :u32vector)
                                  (cold-expert-ms : :flonum)
                                  (base-cost-fn : :procedure))
  (let ((req-pop (expert-bitmap-popcount req-bm)))
    (let lp ((ns node-ids) (best #f) (best-sc 1e18) (best-cold req-pop) (best-ov 0))
      (if (null? ns)
        (values best best-sc best-cold best-ov)
        (let* ((nid  (:- (car ns) :string))
               (nbm  (worker-expert-bitmap-ref dir nid))
               (cold (if (u32vector? nbm) (expert-bitmap-cold-misses req-bm (:- nbm :u32vector)) req-pop))
               (ov   (if (u32vector? nbm) (expert-bitmap-overlap req-bm (:- nbm :u32vector)) 0))
               (base (exact->inexact (base-cost-fn nid)))
               (sc   (fl+ base (fl* (exact->inexact cold) cold-expert-ms))))
          (if (or (not best)
                  (fl< sc best-sc)
                  (and (fl= sc best-sc) (fx< cold best-cold)))
            (lp (cdr ns) nid sc cold ov)
            (lp (cdr ns) best best-sc best-cold best-ov)))))))
