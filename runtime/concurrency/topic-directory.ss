;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Concurrency
;;; Feature:   LockFreeTopicAndAffinityDirectory (`REQ-DELC-67`, `REQ-ANIP-2/4/5`)
;;;
;;; Partitioned Remote Fact-Retraction Topic Directory, Decentralized
;;; Wait-Free Prefix Affinity Table & Compact 256-Bit MoE Hot-Expert Residency
;;; Bitmap (`runtime/concurrency/topic-directory.ss`).
;;;
;;; Grounded in `dev/proofs/lean/TopicDirectoryAffinitySafety.lean`,
;;; `dev/proofs/lean/LockFreeEngineIndexAndTopicDirectorySafety.lean` (7 thms,
;;; `tao3k/lean-poo`), and `dev/proofs/quint/lockfree_engine_index_and_topic_directory_spec.qnt`
;;; (+ 6 surgical negative mutants).
;;; Zero dependency on `server/` or `csrc/` FFI; zero `thread-sleep!`,
;;; zero `Any`/`:t`, zero `getenv(`.

(import :std/sync/atomic
        :std/sync/concurrent
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "./features/topic-directory/objects.ss")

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
;; 1. Lock-Free Partitioned Remote Fact-Retraction Topic Directory (`REQ-DELC-67`)
;; ============================================================================
;; ZERO mutexes! Structural state is an immutable COW vector stored in `state-box`
;; `(vector ver key-counts-alist node-keys-alist opaque-alist opaque-nodes-list)`
;; updated via CAS, while `key-ct` mirrors version-monotone per-key atomic cells
;; `(cons ver nodes-list)` so `topic-directory-targets` is 100% wait-free O(1).

(defstruct topic-directory
  ((key-ct           : :object)   ;; ConcurrentTable[fact-key -> atomic-box[(ver . nodes-list)]]
   (state-box        : :object)   ;; atomic-box holding immutable COW directory snapshot
   opaque-node-cnt
   stat-routed-frames
   stat-suppressed-frames
   stat-lookups)
  final: #t
  id: tao3k/kontinuum#topic-directory)

(def (new-topic-directory (min-buckets : :fixnum := 1024)) => topic-directory
  (make-topic-directory
    (%make-str-ct min-buckets)
    (make-atomic-box (vector 0 '() '() '() '()))
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)))

(def (%topic-cell-get-or-create! ct key)
  (or (%sct-ref ct key)
      (concurrent-table-update!
        ct key
        (lambda (found? old)
          (if found? old (make-atomic-box (cons 0 '())))))))

;; Monotonic version-fenced CAS mirror into `key-ct` (prevents out-of-order stale overwrites).
(def (%topic-mirror-changes! ct (ver : :fixnum) (changes : :list)) => :void
  (for-each
    (lambda (pr)
      (let* ((k     (car pr))
             (nodes (cdr pr))
             (cell  (%topic-cell-get-or-create! ct k)))
        (let lp ()
          (let ((cur (atomic-box-ref cell (memory-order acquire))))
            (when (fx> ver (:- (car cur) :fixnum))
              (unless (eq? (atomic-box-compare-and-swap!
                             cell cur (cons ver nodes) (memory-order acquire-release))
                           cur)
                (lp)))))))
    changes)
  (void))

(def (%topic-key-map-inc (kmap : :list) key (node-id : :string) (delta : :fixnum))
  (let ((hit (assoc key kmap)))
    (let-values (((next-cnts _added?)
                  (cow-count-alist-inc (if hit (:- (cdr hit) :list) '()) node-id delta)))
      (values (cow-assoc-set kmap key next-cnts) (cow-count-alist-keys next-cnts)))))

(def (%topic-key-map-dec (kmap : :list) key (node-id : :string) (delta : :fixnum))
  (let ((hit (assoc key kmap)))
    (if (not hit)
      (values kmap '())
      (let-values (((next-cnts _removed?)
                    (cow-count-alist-dec (:- (cdr hit) :list) node-id delta)))
        (if (null? next-cnts)
          (values (cow-assoc-remove kmap key) '())
          (values (cow-assoc-set kmap key next-cnts) (cow-count-alist-keys next-cnts)))))))

(def (topic-directory-subscribe! (dir : topic-directory)
                                 (node-id : :string)
                                 (keys : :list)
                                 (opaque? : :boolean := #f))
  => :void
  (using (d dir :- topic-directory)
    (if opaque?
      (let ((delta-cnt
             (cas-update-atomic-box!
               d.state-box
               (lambda (st)
                 (let* ((ver   (fx+ (:- (vector-ref st 0) :fixnum) 1))
                        (kmap  (vector-ref st 1))
                        (nmap  (vector-ref st 2))
                        (omap  (:- (vector-ref st 3) :list)))
                   (let-values (((next-omap newly?) (cow-count-alist-inc omap node-id 1)))
                     (values (vector ver kmap nmap next-omap (cow-count-alist-keys next-omap))
                             (if newly? 1 0))))))))
        (when (fx> (:- delta-cnt :fixnum) 0)
          (fx-counter-add! d.opaque-node-cnt 1)))
      (when (pair? keys)
        (let ((res
               (cas-update-atomic-box!
                 d.state-box
                 (lambda (st)
                   (let* ((ver    (fx+ (:- (vector-ref st 0) :fixnum) 1))
                          (kmap0  (:- (vector-ref st 1) :list))
                          (nmap0  (:- (vector-ref st 2) :list))
                          (omap   (vector-ref st 3))
                          (onodes (vector-ref st 4))
                          (n-hit  (assoc node-id nmap0))
                          (nt0    (if n-hit (:- (cdr n-hit) :list) '())))
                     (let lp ((ks keys) (km kmap0) (nt nt0) (chg '()))
                       (if (null? ks)
                         (values (vector ver km (cow-assoc-set nmap0 node-id nt) omap onodes)
                                 (cons ver chg))
                         (let ((k (car ks)))
                           (let-values (((km1 nodes1) (%topic-key-map-inc km k node-id 1))
                                        ((nt1 _a)     (cow-count-alist-inc nt k 1)))
                             (lp (cdr ks) km1 nt1 (cow-assoc-set chg k nodes1)))))))))))
          (%topic-mirror-changes! d.key-ct (:- (car res) :fixnum) (:- (cdr res) :list))))))
  (void))

(def (topic-directory-unsubscribe! (dir : topic-directory)
                                   (node-id : :string)
                                   (keys : :list)
                                   (opaque? : :boolean := #f))
  => :void
  (using (d dir :- topic-directory)
    (if opaque?
      (let ((delta-cnt
             (cas-update-atomic-box!
               d.state-box
               (lambda (st)
                 (let* ((ver   (fx+ (:- (vector-ref st 0) :fixnum) 1))
                        (kmap  (vector-ref st 1))
                        (nmap  (vector-ref st 2))
                        (omap  (:- (vector-ref st 3) :list)))
                   (if (not (assoc node-id omap))
                     (values st 0)
                     (let-values (((next-omap removed?) (cow-count-alist-dec omap node-id 1)))
                       (values (vector ver kmap nmap next-omap (cow-count-alist-keys next-omap))
                               (if removed? -1 0)))))))))
        (when (fx< (:- delta-cnt :fixnum) 0)
          (fx-counter-add! d.opaque-node-cnt -1)))
      (when (pair? keys)
        (let ((res
               (cas-update-atomic-box!
                 d.state-box
                 (lambda (st)
                   (let* ((ver    (fx+ (:- (vector-ref st 0) :fixnum) 1))
                          (kmap0  (:- (vector-ref st 1) :list))
                          (nmap0  (:- (vector-ref st 2) :list))
                          (omap   (vector-ref st 3))
                          (onodes (vector-ref st 4))
                          (n-hit  (assoc node-id nmap0)))
                     (if (not n-hit)
                       (values st #f)
                       (let lp ((ks keys) (km kmap0) (nt (:- (cdr n-hit) :list)) (chg '()))
                         (if (null? ks)
                           (if (null? chg)
                             (values st #f)
                             (let ((nmap1 (if (null? nt)
                                            (cow-assoc-remove nmap0 node-id)
                                            (cow-assoc-set nmap0 node-id nt))))
                               (values (vector ver km nmap1 omap onodes) (cons ver chg))))
                           (let* ((k   (car ks))
                                  (kh  (assoc k nt)))
                             (if (and kh (fx> (:- (cdr kh) :fixnum) 0))
                               (let-values (((km1 nodes1) (%topic-key-map-dec km k node-id 1))
                                            ((nt1 _r)     (cow-count-alist-dec nt k 1)))
                                 (lp (cdr ks) km1 nt1 (cow-assoc-set chg k nodes1)))
                               (lp (cdr ks) km nt chg)))))))))))
          (when (pair? res)
            (%topic-mirror-changes! d.key-ct (:- (car res) :fixnum) (:- (cdr res) :list)))))))
  (void))

;; Instant crash/disconnect cleanup (`mark-worker-down!`): zero stale remote frames, ZERO mutexes!
(def (topic-directory-remove-node! (dir : topic-directory) (node-id : :string)) => :fixnum
  (using (d dir :- topic-directory)
    (let ((res
           (cas-update-atomic-box!
             d.state-box
             (lambda (st)
               (let* ((ver    (fx+ (:- (vector-ref st 0) :fixnum) 1))
                      (kmap0  (:- (vector-ref st 1) :list))
                      (nmap0  (:- (vector-ref st 2) :list))
                      (omap0  (:- (vector-ref st 3) :list)))
                 (let-values (((nmap1 removed-nt) (cow-count-alist-remove nmap0 node-id))
                              ((omap1 removed-op) (cow-count-alist-remove omap0 node-id)))
                   (if (and (not removed-nt) (not removed-op))
                     (values st (vector 0 0 '() #f))
                     (let ((pairs (if (list? removed-nt) (:- removed-nt :list) '())))
                       (let lp ((ps pairs) (km kmap0) (chg '()))
                         (if (null? ps)
                           (values (vector ver km nmap1 omap1 (cow-count-alist-keys omap1))
                                   (vector ver (fx+ (length pairs) (if removed-op 1 0)) chg (if removed-op #t #f)))
                           (let* ((pr (car ps))
                                  (k  (car pr))
                                  (c  (:- (cdr pr) :fixnum)))
                             (let-values (((km1 nodes1) (%topic-key-map-dec km k node-id c)))
                               (lp (cdr ps) km1 (cow-assoc-set chg k nodes1))))))))))))))
      (when (vector-ref res 3)
        (fx-counter-add! d.opaque-node-cnt -1))
      (when (pair? (vector-ref res 2))
        (%topic-mirror-changes! d.key-ct (:- (vector-ref res 0) :fixnum) (:- (vector-ref res 2) :list)))
      (:- (vector-ref res 1) :fixnum))))

;; Returns deduplicated list of `node-id` strings that MUST receive `lost-keys`.
;; 100% WAIT-FREE read path via acquire-loaded versioned atomic COW cells.
(def (topic-directory-targets (dir : topic-directory) (lost-keys : :list)) => :list
  (if (null? lost-keys)
    '()
    (using (d dir :- topic-directory)
      (fx-counter-add! d.stat-lookups 1)
      (let* ((st          (atomic-box-ref d.state-box (memory-order acquire)))
             (onodes      (:- (vector-ref st 4) :list))
             (has-opaque? (pair? onodes)))
        (if (and (not has-opaque?) (null? (cdr lost-keys)))
          (let ((cell (%sct-ref d.key-ct (car lost-keys))))
            (if cell
              (:- (cdr (atomic-box-ref cell (memory-order acquire))) :list)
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
                (let ((cell (%sct-ref d.key-ct k)))
                  (when cell
                    (for-each add-node!
                      (:- (cdr (atomic-box-ref cell (memory-order acquire))) :list)))))
              lost-keys)
            (when has-opaque?
              (for-each add-node! onodes))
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
    (let ((cell (%sct-ref d.key-ct key)))
      (and cell
           (pair? (cdr (atomic-box-ref cell (memory-order acquire))))))))

(def (topic-directory-stats (dir : topic-directory))
  (using (d dir :- topic-directory)
    (let ((st (atomic-box-ref d.state-box (memory-order acquire))))
      `((topic_keys_count . ,(length (:- (vector-ref st 1) :list)))
        (opaque_nodes_count . ,(length (:- (vector-ref st 4) :list)))
        (tracked_nodes_count . ,(length (:- (vector-ref st 2) :list)))
        (lookups_total . ,(fx-counter-ref d.stat-lookups))
        (routed_frames_total . ,(fx-counter-ref d.stat-routed-frames))
        (suppressed_frames_total . ,(fx-counter-ref d.stat-suppressed-frames))))))

;; ============================================================================
;; 2. Compact 256-Bit MoE Hot-Expert Residency Bitmap (`REQ-ANIP-5`)
;; ============================================================================

;; 8 x 32-bit unsigned words (`u32vector`) = 32 bytes for `E = 256` experts.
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

;; Single-authority monotonic-versioned `rev-box` `(vector ver nbk kbn)` updated
;; via CAS, mirrored into per-key version-fenced `atomic-box` cells `(cons ver entry-or-#f)`
;; in `prefix-ct`. Matches `LockFreeEngineIndexAndTopicDirectorySafety.lean` Theorems 6-7
;; and `lockfree_engine_index_and_topic_directory_spec.qnt` 1:1 (ZERO split-brain, ZERO TOCTOU).
(defstruct affinity-directory
  ((prefix-ct   : :object)   ;; ConcurrentTable[prefix-or-sid -> atomic-box[(ver . affinity-entry-or-#f)]]
   (expert-ct   : :object)   ;; ConcurrentTable[node-id -> u32vector]
   (rev-box     : :object)   ;; atomic-box[#(ver node-by-key-alist keys-by-node-alist)] (ZERO mutex!)
   stat-hits
   stat-misses)
  final: #t
  id: tao3k/kontinuum#affinity-directory)

(def (new-affinity-directory (min-buckets : :fixnum := 1024)) => affinity-directory
  (make-affinity-directory
    (%make-str-ct min-buckets)
    (%make-str-ct 64)
    (make-atomic-box (vector 0 '() '()))
    (make-fx-counter 0)
    (make-fx-counter 0)))

(def (%affinity-cell-get-or-create! ct key)
  (or (%sct-ref ct key)
      (concurrent-table-update!
        ct key
        (lambda (found? old)
          (if found? old (make-atomic-box (cons 0 #f)))))))

;; Monotonic version-fenced CAS mirror into `prefix-ct`.
;; Rejects stale writes (`ver <= cur-ver`), preventing both split-brain resurrection
;; after eviction/delete and TOCTOU eviction wiping a fresher healthy-node put.
(def (%affinity-mirror-change! ct (ver : :fixnum) key entry-or-false) => :boolean
  (let ((cell (%affinity-cell-get-or-create! ct key)))
    (let lp ()
      (let ((cur (atomic-box-ref cell (memory-order acquire))))
        (if (fx> ver (:- (car cur) :fixnum))
          (if (eq? (atomic-box-compare-and-swap!
                     cell cur (cons ver entry-or-false) (memory-order acquire-release))
                   cur)
            #t
            (lp))
          #f)))))

(def (%rev-scrub-key (nbk : :list) (kbn : :list) (key : :string))
  (let ((hit (assoc key nbk)))
    (if (not hit)
      (values nbk kbn)
      (let* ((old-nid (cdr hit))
             (nbk1    (cow-assoc-remove nbk key))
             (nhit    (assoc old-nid kbn)))
        (if (not nhit)
          (values nbk1 kbn)
          (let ((ks1 (cow-assoc-remove (:- (cdr nhit) :list) key)))
            (values nbk1
                    (if (null? ks1)
                      (cow-assoc-remove kbn old-nid)
                      (cow-assoc-set kbn old-nid ks1)))))))))

(def (affinity-put! (dir : affinity-directory)
                    (key : :string)
                    (node-id : :string)
                    (epoch : :fixnum)
                    (warm-blocks : :fixnum := 0)
                    (producer-digest : :string := ""))
  => :void
  (using (d dir :- affinity-directory)
    (let* ((entry (make-affinity-entry node-id epoch warm-blocks producer-digest))
           (ver   (:- (cas-update-atomic-box!
                        d.rev-box
                        (lambda (st)
                          (let* ((next-ver (fx+ (:- (vector-ref st 0) :fixnum) 1))
                                 (nbk      (:- (vector-ref st 1) :list))
                                 (kbn      (:- (vector-ref st 2) :list))
                                 (hit      (assoc key nbk)))
                            (if (and hit (equal? (cdr hit) node-id))
                              (values (vector next-ver nbk kbn) next-ver)
                              (let-values (((nbk1 kbn1) (%rev-scrub-key nbk kbn key)))
                                (let* ((nhit (assoc node-id kbn1))
                                       (ks0  (if nhit (:- (cdr nhit) :list) '()))
                                       (ks1  (cow-assoc-set ks0 key #t)))
                                  (values (vector next-ver
                                                  (cow-assoc-set nbk1 key node-id)
                                                  (cow-assoc-set kbn1 node-id ks1))
                                          next-ver)))))))
                      :fixnum)))
      (%affinity-mirror-change! d.prefix-ct ver key entry)))
  (void))

;; 100% wait-free single-acquire read! Rejects stale entries when `expected-epoch >= 0`.
(def (affinity-lookup (dir : affinity-directory)
                      (key : :string)
                      (expected-epoch : :fixnum := -1))
  (using (d dir :- affinity-directory)
    (let* ((cell (%sct-ref d.prefix-ct key))
           (raw  (and cell (cdr (atomic-box-ref cell (memory-order acquire))))))
      (if (and (affinity-entry? raw)
               (or (fx< expected-epoch 0)
                   (fx= (affinity-entry-epoch (:- raw affinity-entry)) expected-epoch)))
        (begin (fx-counter-add! d.stat-hits 1) raw)
        (begin (fx-counter-add! d.stat-misses 1) #f)))))

(def (affinity-delete! (dir : affinity-directory) (key : :string)) => :boolean
  (using (d dir :- affinity-directory)
    (let ((res (cas-update-atomic-box!
                 d.rev-box
                 (lambda (st)
                   (let* ((ver (:- (vector-ref st 0) :fixnum))
                          (nbk (:- (vector-ref st 1) :list))
                          (kbn (:- (vector-ref st 2) :list)))
                     (if (not (assoc key nbk))
                       (values st #f)
                       (let ((next-ver (fx+ ver 1)))
                         (let-values (((nbk1 kbn1) (%rev-scrub-key nbk kbn key)))
                           (values (vector next-ver nbk1 kbn1) next-ver)))))))))
      (if res
        (begin
          (%affinity-mirror-change! d.prefix-ct (:- res :fixnum) key #f)
          #t)
        #f))))

(def (affinity-evict-node! (dir : affinity-directory) (node-id : :string)) => :fixnum
  (using (d dir :- affinity-directory)
    (%sct-delete! d.expert-ct node-id)
    (let ((res (cas-update-atomic-box!
                 d.rev-box
                 (lambda (st)
                   (let* ((ver  (:- (vector-ref st 0) :fixnum))
                          (nbk  (:- (vector-ref st 1) :list))
                          (kbn  (:- (vector-ref st 2) :list))
                          (nhit (assoc node-id kbn)))
                     (if (not nhit)
                       (values st #f)
                       (let ((next-ver (fx+ ver 1))
                             (out      (map car (:- (cdr nhit) :list))))
                         (let lp ((rs out) (nb nbk))
                           (if (null? rs)
                             (values (vector next-ver nb (cow-assoc-remove kbn node-id))
                                     (cons next-ver out))
                             (let* ((k  (car rs))
                                    (kh (assoc k nb)))
                               (lp (cdr rs)
                                   (if (and kh (equal? (cdr kh) node-id))
                                     (cow-assoc-remove nb k)
                                     nb))))))))))))
      (if (not (pair? res))
        0
        (let ((ver (:- (car res) :fixnum))
              (ks  (:- (cdr res) :list)))
          (for-each
            (lambda (k) (%affinity-mirror-change! d.prefix-ct ver k #f))
            ks)
          (length ks))))))

(def (affinity-advance-epoch! (dir : affinity-directory)
                              (new-epoch : :fixnum)
                              (dead-node-id :? :string := #f))
  => :void
  (when dead-node-id
    (affinity-evict-node! dir dead-node-id))
  (using (d dir :- affinity-directory)
    (let* ((st      (atomic-box-ref d.rev-box (memory-order acquire)))
           (updates (map car (:- (vector-ref st 1) :list))))
      (for-each
        (lambda (k)
          (let ((cell (%sct-ref d.prefix-ct k)))
            (when cell
              (let lp ()
                (let* ((cur (atomic-box-ref cell (memory-order acquire)))
                       (ver (:- (car cur) :fixnum))
                       (raw (cdr cur)))
                  (when (affinity-entry? raw)
                    (using (ae (:- raw affinity-entry) :- affinity-entry)
                      (when (and (not (and dead-node-id (equal? ae.node-id dead-node-id)))
                                 (fx> new-epoch ae.epoch))
                        (let ((next (cons ver (make-affinity-entry ae.node-id new-epoch
                                                                   ae.warm-blocks ae.producer-digest))))
                          (unless (eq? (atomic-box-compare-and-swap!
                                         cell cur next (memory-order acquire-release))
                                       cur)
                            (lp)))))))))))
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
