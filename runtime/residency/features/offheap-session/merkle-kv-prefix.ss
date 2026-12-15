;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/residency
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Bi-Temporal Causal Merkle KV-Prefix Index & 1-RTT Bit-30 Opcode-12 Probe
;;; Actor (`runtime/residency/features/offheap-session/merkle-kv-prefix.ss`):
;;;   - Zero raw mutexes: 32-shard inline CAS chain directory, `ConcurrentTable`
;;;     atomic `concurrent-table-update!` hash buckets, atomic `watermark-snap`
;;;     retraction join-semilattice, and monotonic CAS-min `valid-len` shrink.
;;;   - Exact monotone O(log M) divergence narrowing on partial hits, zone-isolated
;;;     BPE domain separation, `< 512`-token anti-ROI skip gate, and strict
;;;     bi-temporal causal retraction.
;;;
;;; Zero direct FFI imports (layers cleanly over `shm-slab-lane`).

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/threads
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export +mkv-probe-flag-want-partial+
        merkle-kv-index
        merkle-kv-index?
        new-merkle-kv-index
        merkle-kv-index-server-kt
        merkle-kv-index-stats
        merkle-kv-chain-root
        merkle-kv-register-chain!
        merkle-kv-retract-zones!
        merkle-kv-match-local
        merkle-kv-filter-missing-blocks
        merkle-kv-probe-actor
        merkle-kv-probe-actor?
        spawn-merkle-kv-probe-actor!
        stop-merkle-kv-probe-actor!
        merkle-kv-probe-peer!
        merkle-kv-plan-delta-handoff!
        merkle-kv-select-best-peer
        merkle-kv-probe-best-peer!
        merkle-kv-teardown-fault-count
        reset-merkle-kv-teardown-fault-count! merkle-kv-prefix-fault-count reset-merkle-kv-prefix-fault-count!)
(def *merkle-kv-prefix-fault-count* (make-atomic-fxbox 0)) (def (merkle-kv-prefix-fault-count) => :fixnum (atomic-fxbox-ref *merkle-kv-prefix-fault-count* (memory-order acquire))) (def (reset-merkle-kv-prefix-fault-count!) => :void (atomic-fxbox-set! *merkle-kv-prefix-fault-count* 0 (memory-order release)) (void)) (def (%merkle-kv-prefix-record-fault-mv-unreachable! _e) (atomic-fxbox-fetch-add! *merkle-kv-prefix-fault-count* 1 (memory-order relaxed)) (values #f 'unreachable 0 0 0))

(defrule (%mkv-fx-add! obj slot delta)
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref merkle-kv-index obj slot acquire) :fixnum))
           (nxt (fx+ cur delta)))
      (unless (fx= (:- (struct-atomic-cas! merkle-kv-index obj slot cur nxt acquire-release) :fixnum) cur)
        (lp)))))

(def +mkv-probe-flag-want-partial+ 1)
(def %merkle-kv-teardown-faults (make-atomic-fxbox 0))
(def (merkle-kv-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %merkle-kv-teardown-faults (memory-order acquire)))
(def (reset-merkle-kv-teardown-fault-count!) => :void
  (atomic-fxbox-set! %merkle-kv-teardown-faults 0 (memory-order release)) (void))
(def (%merkle-kv-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %merkle-kv-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))
(def +u64-max+ #xffffffffffffffff)
(def +zero-hash32+ (make-u8vector 32 0))
(def +mkv-chain-shards+ 32)
(def +mkv-chain-mask+ 31)

(defstruct merkle-kv-entry
  ((chain-id       : :string)
   (chain-u8       : :u8vector)
   (zones-u32      : :t)
   (fact-kts-u64   : :t)
   (orig-len       : :fixnum)
   (valid-len-slot :- :fixnum)) ;; inline atomic, monotonically shrunk via CAS-min
  final: #t)

(defstruct %mkv-chain-shard
  ((entries :- :t)
   (p0 :- :fixnum) (p1 :- :fixnum) (p2 :- :fixnum) (p3 :- :fixnum)
   (p4 :- :fixnum) (p5 :- :fixnum) (p6 :- :fixnum) (p7 :- :fixnum))
  final: #t)

(defstruct merkle-kv-index
  ((by-chain-shards  : :vector) ;; 32 x `%mkv-chain-shard` inline CAS alist[chain-id -> entry]
   (by-hash          : :t)      ;; ConcurrentTable[hash32-u8 -> list of (entry . prefix-len)]
   (retracted-roots  : :t)      ;; ConcurrentTable[hash32-u8 -> #t]
   (watermark-snap   :- :t)     ;; inline atomic `#(epoch server-kt dirty-mask)`
   (chains-slot      :- :fixnum)
   (probes-slot      :- :fixnum)
   (full-hits-slot   :- :fixnum)
   (partial-hits-slot :- :fixnum)
   (misses-slot      :- :fixnum)
   (retractions-slot :- :fixnum))
  final: #t)

(def (merkle-kv-index-server-kt (idx : merkle-kv-index))
  (vector-ref (:- (struct-atomic-ref merkle-kv-index idx watermark-snap acquire) :vector) 1))

(def (%slice32 (chain-u8 : :u8vector) (idx : :fixnum)) => :u8vector
  (let ((out (make-u8vector 32))
        (off (fx* idx 32)))
    (subu8vector-move! chain-u8 off (fx+ off 32) out 0)
    out))

(def (merkle-kv-chain-root (chain-u8 : :u8vector) (count : :fixnum := -1)) => :u8vector
  (let ((n (if (fx< count 0) (fxquotient (u8vector-length chain-u8) 32) count)))
    (if (fx<= n 0)
      (make-u8vector 32 0)
      (%slice32 chain-u8 (fx- n 1)))))

(def (new-merkle-kv-index (initial-kt +u64-max+)) => merkle-kv-index
  (let ((sh (make-vector +mkv-chain-shards+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +mkv-chain-shards+))
      (vector-set! sh i (make-%mkv-chain-shard '() 0 0 0 0 0 0 0 0)))
    (make-merkle-kv-index
      sh
      (make-concurrent-table 1024 equal? equal?-hash)
      (make-concurrent-table 128 equal? equal?-hash)
      (vector 0 initial-kt 0)
      0 0 0 0 0 0)))

(def (merkle-kv-index-stats (idx : merkle-kv-index)) => :list
  (let ((wm (:- (struct-atomic-ref merkle-kv-index idx watermark-snap acquire) :vector)))
    `((chains . ,(fxmax 0 (:- (struct-atomic-ref merkle-kv-index idx chains-slot acquire) :fixnum)))
      (server-kt . ,(vector-ref wm 1))
      (dirty-mask . ,(vector-ref wm 2))
      (probes . ,(:- (struct-atomic-ref merkle-kv-index idx probes-slot relaxed) :fixnum))
      (full-hits . ,(:- (struct-atomic-ref merkle-kv-index idx full-hits-slot relaxed) :fixnum))
      (partial-hits . ,(:- (struct-atomic-ref merkle-kv-index idx partial-hits-slot relaxed) :fixnum))
      (misses . ,(:- (struct-atomic-ref merkle-kv-index idx misses-slot relaxed) :fixnum))
      (retractions . ,(:- (struct-atomic-ref merkle-kv-index idx retractions-slot relaxed) :fixnum)))))

(def (%hash-live? (idx : merkle-kv-index) (h32 : :u8vector) (want-len : :fixnum := -1)) => :boolean
  (let ((lst (concurrent-table-ref idx.by-hash h32 #f)))
    (and (pair? lst)
         (let lp ((xs lst))
           (and (pair? xs)
                (let* ((p (car xs))
                       (e (:- (car p) merkle-kv-entry))
                       (l (:- (cdr p) :fixnum))
                       (vl (:- (struct-atomic-ref merkle-kv-entry e valid-len-slot acquire) :fixnum)))
                  (if (and (fx<= l vl) (or (fx< want-len 0) (fx= l want-len)))
                    #t
                    (lp (cdr xs)))))))))

(def (%remove-entry-hashes! (idx : merkle-kv-index) (e : merkle-kv-entry)
                            (from-i : :fixnum) (to-i : :fixnum))
  (let lp ((i from-i))
    (when (fx< i to-i)
      (let ((h (%slice32 e.chain-u8 i)))
        (concurrent-table-update! idx.by-hash h
          (lambda (existed? old)
            (if (and existed? (pair? old))
              (let flt ((xs old) (acc '()))
                (if (null? xs) (reverse acc)
                    (if (eq? (caar xs) e)
                      (flt (cdr xs) acc)
                      (flt (cdr xs) (cons (car xs) acc)))))
              '()))))
      (lp (fx+ i 1)))))

(def (%mkv-shrink-entry! (idx : merkle-kv-index) (e : merkle-kv-entry)
                         eff-kt eff-mask) => :fixnum
  (:-
    (let cas ()
      (let ((old-v (:- (struct-atomic-ref merkle-kv-entry e valid-len-slot acquire) :fixnum)))
        (if (fx<= old-v 0)
          0
          (let ((new-v (merkle-kv-valid-prefix-len
                         (merkle-kv-entry-fact-kts-u64 e)
                         (merkle-kv-entry-zones-u32 e)
                         eff-kt eff-mask count: old-v)))
            (if (fx>= new-v old-v)
              0
              (if (fx= (:- (struct-atomic-cas! merkle-kv-entry e valid-len-slot old-v new-v acquire-release) :fixnum) old-v)
                (let ((old-tip (%slice32 (merkle-kv-entry-chain-u8 e) (fx- old-v 1))))
                  (%remove-entry-hashes! idx e new-v old-v)
                  (unless (%hash-live? idx old-tip)
                    (concurrent-table-set! idx.retracted-roots old-tip #t))
                  (fx- old-v new-v))
                (cas)))))))
    :fixnum))

;; Register a content-addressed Merkle KV prefix chain (`chain-u8` = 32*n bytes).
;; Lock-free CAS shard swap + atomic `concurrent-table-update!` + post-install watermark recheck.
(def (merkle-kv-register-chain! (idx : merkle-kv-index) (chain-id : :string)
                                (chain-u8 : :u8vector) zones-u32 fact-kts-u64
                                count: (cnt : :fixnum := -1)) => :fixnum
  (let ((n (if (fx< cnt 0) (fxquotient (u8vector-length chain-u8) 32) cnt)))
    (when (or (fx< n 0) (fx< (u8vector-length chain-u8) (fx* n 32)))
      (error "merkle-kv-register-chain! length mismatch" n (u8vector-length chain-u8)))
    (let* ((wm1  (:- (struct-atomic-ref merkle-kv-index idx watermark-snap acquire) :vector))
           (vlen (if (fx= n 0) 0
                   (merkle-kv-valid-prefix-len fact-kts-u64 zones-u32
                                               (vector-ref wm1 1) (vector-ref wm1 2) count: n)))
           (e    (make-merkle-kv-entry chain-id chain-u8 zones-u32 fact-kts-u64 n vlen))
           (sh   (:- (vector-ref idx.by-chain-shards
                                 (fxand (:- (equal?-hash chain-id) :fixnum) +mkv-chain-mask+))
                     %mkv-chain-shard))
           (old-e
            (let cas ()
              (let ((cur (:- (struct-atomic-ref %mkv-chain-shard sh entries acquire) :list)))
                (let lp ((xs cur) (acc '()) (prev #f))
                  (cond
                   ((null? xs)
                    (let ((nxt (if prev (reverse acc) (cons (cons chain-id e) cur))))
                      (if (eq? (struct-atomic-cas! %mkv-chain-shard sh entries cur nxt acquire-release) cur)
                        (begin
                          (unless prev
                            (%mkv-fx-add! idx chains-slot 1))
                          prev)
                        (cas))))
                   ((equal? (caar xs) chain-id)
                    (lp (cdr xs) (cons (cons chain-id e) acc) (cdar xs)))
                   (else
                    (lp (cdr xs) (cons (car xs) acc) prev))))))))
      (when old-e
        (let* ((oe (:- old-e merkle-kv-entry))
               (ov (:- (struct-atomic-swap! merkle-kv-entry oe valid-len-slot 0 acquire-release) :fixnum)))
          (when (fx> ov 0)
            (%remove-entry-hashes! idx oe 0 ov))))
      (let lp ((i 0))
        (when (fx< i vlen)
          (let ((h (%slice32 chain-u8 i)))
            (concurrent-table-delete! idx.retracted-roots h)
            (concurrent-table-update! idx.by-hash h
              (lambda (existed? old)
                (cons (cons e (fx+ i 1)) (if (and existed? (pair? old)) old '())))))
          (lp (fx+ i 1))))
      ;; Post-install watermark re-check closes concurrent register-vs-retract window!
      (let ((wm2 (:- (struct-atomic-ref merkle-kv-index idx watermark-snap acquire) :vector)))
        (unless (eq? wm1 wm2)
          (%mkv-shrink-entry! idx e (vector-ref wm2 1) (vector-ref wm2 2))))
      (:- (struct-atomic-ref merkle-kv-entry e valid-len-slot acquire) :fixnum))))

;; Lock-free bi-temporal retraction: CAS-joins `watermark-snap` and monotonically
;; shrinks every chain's `valid-len-slot` via CAS-min (exact once-per-block drop accounting).
(def (merkle-kv-retract-zones! (idx : merkle-kv-index) dirty-zone-mask
                               max-valid-kt: (max-kt #f)) => :fixnum
  (let* ((wm-new
          (let cas ()
            (let* ((cur (:- (struct-atomic-ref merkle-kv-index idx watermark-snap acquire) :vector))
                   (ep  (:- (vector-ref cur 0) :fixnum))
                   (kt  (if max-kt (min (vector-ref cur 1) max-kt) (vector-ref cur 1)))
                   (dm  (bitwise-ior (vector-ref cur 2) dirty-zone-mask))
                   (nxt (vector (fx+ ep 1) kt dm)))
              (if (eq? (struct-atomic-cas! merkle-kv-index idx watermark-snap cur nxt acquire-release) cur)
                nxt
                (cas)))))
         (eff-kt   (vector-ref wm-new 1))
         (eff-mask (vector-ref wm-new 2))
         (dropped  0))
    (let lp ((i 0))
      (when (fx< i +mkv-chain-shards+)
        (let ((sh (:- (vector-ref idx.by-chain-shards i) %mkv-chain-shard)))
          (for-each
            (lambda (p)
              (let ((d (%mkv-shrink-entry! idx (:- (cdr p) merkle-kv-entry) eff-kt eff-mask)))
                (when (fx> d 0) (set! dropped (fx+ dropped d)))))
            (:- (struct-atomic-ref %mkv-chain-shard sh entries acquire) :list)))
        (lp (fx+ i 1))))
    (when (fx> dropped 0)
      (%mkv-fx-add! idx retractions-slot 1))
    dropped))

;; Local O(log M) exact prefix match against a candidate chain in `idx`.
;; Returns `(values status match-len)` where `status ∈ {'full-hit 'partial-hit 'retracted 'miss}`.
(def (merkle-kv-match-local (idx : merkle-kv-index) (chain-u8 : :u8vector)
                            count: (cnt : :fixnum := -1))
  (let ((n (if (fx< cnt 0) (fxquotient (u8vector-length chain-u8) 32) cnt)))
    (if (fx<= n 0)
      (values 'full-hit 0)
      (let ((tip (%slice32 chain-u8 (fx- n 1))))
        (cond
         ((%hash-live? idx tip n) (values 'full-hit n))
         (else
          ;; Binary search over monotone downward Merkle prefix hashes in O(log M).
          (let lp ((lo 0) (hi (fx- n 1)))
            (if (fx>= lo hi)
              (cond
               ((fx> lo 0) (values 'partial-hit lo))
               ((concurrent-table-ref idx.retracted-roots tip #f) (values 'retracted 0))
               (else (values 'miss 0)))
              (let* ((mid (fx+ lo (fxquotient (fx- hi lo) 2)))
                     (h (%slice32 chain-u8 mid)))
                (if (%hash-live? idx h (fx+ mid 1))
                  (lp (fx+ mid 1) hi)
                  (lp lo mid)))))))))))

;; Utility: given a `match-len` prefix hit out of `total-blocks`, returns the
;; suffix slice descriptor `(values skip-blocks missing-blocks saved-pct)`.
(def (merkle-kv-filter-missing-blocks (total-blocks : :fixnum) (match-len : :fixnum))
  (let* ((clamped (fxmax 0 (fxmin match-len total-blocks)))
         (missing (fx- total-blocks clamped))
         (pct (if (fx<= total-blocks 0) 0.0
                  (* 100.0 (/ (exact->inexact clamped) (exact->inexact total-blocks))))))
    (values clamped missing pct)))

;; --- Bit-30 Opcode-12 Remote Probe Actor (Lane-0 mTLS, zero-serde) ---

(defstruct merkle-kv-probe-actor
  ((ehost      : ensemble-actor-host)
   (actor-name : :string)
   (index      : merkle-kv-index)
   (thread     : :t)
   (closed-b   : :t))
  final: #t)

(def (%handle-probe-with-idx! (ehost : ensemble-actor-host) (idx : merkle-kv-index) (msg : :vector))
  (let* ((seq  (fast-rpc-seqno msg))
         (pl   (:- (fast-rpc-payload msg) :vector))
         (root (mkv-probe-root32 pl))
         (cnt  (mkv-probe-count pl))
         (sidx (mkv-probe-sample-idxs pl))
         (shsh (mkv-probe-sample-hashes pl))
         (skt  (merkle-kv-index-server-kt idx)))
    (%mkv-fx-add! idx probes-slot 1)
    (let-values (((status match-len)
                  (cond
                   ((fx<= cnt 0) (values +mkv-status-full-hit+ 0))
                   ((and (not sidx) (%hash-live? idx root cnt))
                    (%mkv-fx-add! idx full-hits-slot 1)
                    (values +mkv-status-full-hit+ cnt))
                   (sidx
                    ;; Binary search ascending sampled `(block_idx, hash32)` pairs.
                    (let* ((sc (u32vector-length sidx))
                           (sh (:- shsh :u8vector)))
                      (let lp ((lo 0) (hi sc) (best 0))
                        (if (fx>= lo hi)
                          (if (fx> best 0)
                            (begin
                              (%mkv-fx-add! idx partial-hits-slot 1)
                              (values +mkv-status-partial+ best))
                            (begin
                              (%mkv-fx-add! idx misses-slot 1)
                              (values +mkv-status-miss+ 0)))
                          (let* ((mid (fx+ lo (fxquotient (fx- hi lo) 2)))
                                 (bidx (:- (u32vector-ref sidx mid) :fixnum))
                                 (h (%slice32 sh mid)))
                            (if (%hash-live? idx h (fx+ bidx 1))
                              (lp (fx+ mid 1) hi (fx+ bidx 1))
                              (lp lo mid best)))))))
                   ((concurrent-table-ref idx.retracted-roots root #f)
                    (%mkv-fx-add! idx misses-slot 1)
                    (values +mkv-status-retracted+ 0))
                   (else
                    (%mkv-fx-add! idx misses-slot 1)
                    (values +mkv-status-miss+ 0)))))
      (ensemble-host-reply-fast-rpc!
        ehost msg
        (encode-fast-rpc-merkle-probe "" +zero-hash32+ match-len skt
                                      status #f #f seq +frpc-flag-reply+)))))

(def (%handle-probe-req! (pa : merkle-kv-probe-actor) (msg : :vector))
  (%handle-probe-with-idx! pa.ehost pa.index msg))

(def (spawn-merkle-kv-probe-actor! (ehost : ensemble-actor-host)
                                   (index : merkle-kv-index)
                                   actor-name: (aname : :string := "kontinuum-kv/merkle-probe"))
  => merkle-kv-probe-actor
  (let* ((pa  (make-merkle-kv-probe-actor ehost aname index #f (make-atomic-fxbox 0)))
         (ah  (ensemble-host-actor-host ehost))
         (rdy (make-completion 'mkv-probe-rdy))
         (th  (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (parameterize ((current-actor-host ah))
                    (ActorHost-register! ah aname)
                    (completion-try-post! rdy #t)
                    (let ((handle-msg!
                           (lambda (msg)
                             (when (and (fast-rpc-message? msg)
                                        (fx= (fast-rpc-opcode msg) +frpc-op-merkle-kv-probe+)
                                        (fx= (fast-rpc-flags msg) +frpc-flag-req+))
                               (%handle-probe-req! pa msg)))))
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
                '() (list 'kont-mkv-probe aname) #f)))
    (completion-wait! rdy)
    (set! (merkle-kv-probe-actor-thread pa) th)
    pa))

(def (stop-merkle-kv-probe-actor! (pa : merkle-kv-probe-actor)) => :void
  (when (fx= (atomic-fxbox-swap! pa.closed-b 1 (memory-order acquire-release)) 0)
    (when pa.thread
      (%merkle-kv-teardown-step! (lambda () (thread-send-fast! pa.thread 'stop)))
      (%merkle-kv-teardown-step! (lambda () (host-thread-join! pa.thread 2.0)))))
  (void))

(def (%rpc-probe! (ehost : ensemble-actor-host) (peer-did : :string) (aname : :string)
                  (root32 : :u8vector) (cnt : :fixnum) fact-kt (pflags : :fixnum)
                  sidx shsh)
  (let ((rep (ensemble-host-call-fast-rpc!
               ehost peer-did
               (lambda (sq)
                 (encode-fast-rpc-merkle-probe aname root32 cnt fact-kt pflags
                                               sidx shsh sq +frpc-flag-req+)))))
    (unless (and (fast-rpc-message? rep)
                 (fx= (fast-rpc-opcode rep) +frpc-op-merkle-kv-probe+))
      (error "merkle-kv-probe transport failure" peer-did rep))
    (:- (fast-rpc-payload rep) :vector)))

(def (%build-bracket-samples (chain-u8 : :u8vector) (lo : :fixnum) (hi : :fixnum)
                             (max-k : :fixnum := 16))
  ;; Produces ascending indices strictly inside `[lo, hi)` (at most `max-k`).
  (let* ((span (fx- hi lo))
         (idxs (if (fx<= span max-k)
                 (let ((v (make-u32vector span)))
                   (let lp ((i 0))
                     (when (fx< i span)
                       (u32vector-set! v i (fx+ lo i))
                       (lp (fx+ i 1))))
                   v)
                 (let* ((step (fxquotient (fx+ span max-k) (fx+ max-k 1)))
                        (raw (let lp ((pos (fx+ lo (fx- step 1))) (acc '()))
                               (if (fx>= pos hi) (reverse acc)
                                   (lp (fx+ pos step) (cons pos acc)))))
                        (k (length raw))
                        (v (make-u32vector k)))
                   (let lp ((i 0) (xs raw))
                     (unless (null? xs)
                       (u32vector-set! v i (car xs))
                       (lp (fx+ i 1) (cdr xs))))
                   v)))
         (sc (u32vector-length idxs))
         (sh (make-u8vector (fx* sc 32))))
    (let lp ((i 0))
      (when (fx< i sc)
        (let ((bidx (:- (u32vector-ref idxs i) :fixnum)))
          (subu8vector-move! chain-u8 (fx* bidx 32) (fx* (fx+ bidx 1) 32) sh (fx* i 32)))
        (lp (fx+ i 1))))
    (values idxs sh)))

;; Remote peer Causal Merkle KV probe over Bit-30 opcode 12 (Lane-0 mTLS).
;; Returns `(values status match-len server-kt wire-payload-bytes rtts)`.
;;   - Skips network completely (`0 B`, `0 RTT`) when `0 <= prompt-tokens < 512`.
;;   - Full hit finishes in **1 RTT, 48-byte payload** (`1,398,101x` cut vs 64 MiB!).
;;   - Partial hit narrows to the exact divergence block via 16-way sampled search.
(def (merkle-kv-probe-peer! (ehost : ensemble-actor-host) (peer-did : :string)
                            (chain-u8 : :u8vector)
                            actor-name: (aname : :string := "kontinuum-kv/merkle-probe")
                            count: (cnt : :fixnum := -1)
                            prompt-tokens: (ptoks : :fixnum := -1)
                            fact-kt: (fkt 0)
                            resolve-partial?: (partial? : :boolean := #t))
  (let ((n (if (fx< cnt 0) (fxquotient (u8vector-length chain-u8) 32) cnt)))
    (cond
     ((and (fx>= ptoks 0) (not (merkle-kv-should-probe? ptoks)))
      (values 'skip-short-prompt 0 0 0 0))
     ((fx<= n 0)
      (values 'full-hit 0 0 0 0))
     (else
      (let* ((root (%slice32 chain-u8 (fx- n 1)))
             (pl (%rpc-probe! ehost peer-did aname root n fkt
                              (if partial? +mkv-probe-flag-want-partial+ 0) #f #f))
             (st (mkv-probe-flags pl))
             (ml (mkv-probe-count pl))
             (skt (mkv-probe-kt pl)))
        (cond
         ((fx= st +mkv-status-full-hit+)
          (values 'full-hit ml skt +mkv-probe-hdr-bytes+ 1))
         ((or (not partial?) (fx<= n 1))
          (values (if (fx= st +mkv-status-retracted+) 'retracted 'miss)
                  0 skt +mkv-probe-hdr-bytes+ 1))
         (else
          (let lp ((lo 0) (hi (fx- n 1)) (bytes +mkv-probe-hdr-bytes+) (rtts 1) (last-kt skt))
            (if (fx>= lo hi)
              (values (cond
                       ((fx> lo 0) 'partial-hit)
                       ((fx= st +mkv-status-retracted+) 'retracted)
                       (else 'miss))
                      lo last-kt bytes rtts)
              (let-values (((sidx shsh) (%build-bracket-samples chain-u8 lo hi 16)))
                (let* ((sc (u32vector-length sidx))
                       (w  (fx+ +mkv-probe-hdr-bytes+ (fx* sc +mkv-probe-sample-bytes+)))
                       (r2 (%rpc-probe! ehost peer-did aname root n fkt
                                        +mkv-probe-flag-want-partial+ sidx shsh))
                       (m2 (mkv-probe-count r2))
                       (kt2 (mkv-probe-kt r2))
                       ;; Next sample index strictly above `m2 - 1` bounds `hi`.
                       (new-hi
                        (if (fx= m2 0)
                          (:- (u32vector-ref sidx 0) :fixnum)
                          (let fnd ((i 0))
                            (if (fx>= i sc) hi
                                (let ((bi (:- (u32vector-ref sidx i) :fixnum)))
                                  (if (fx>= bi m2) bi (fnd (fx+ i 1)))))))))
                  (lp (fxmax lo m2) new-hi (fx+ bytes w) (fx+ rtts 1) kt2))))))))))))

;; --- Lever H14b: Automatic Merkle Pre-Probe & Multi-Peer Prefix-Affinity Selector ---

;; Plans a suffix-only KV delta handoff against `peer-did` using Bit-30 opcode 12.
;; Returns `(values status start-block missing-blocks wire-bytes rtts saved-bytes)`.
;; Bypasses probing completely (`0 B`, `0 RTT`) when `0 <= prompt-tokens < 512`.
(def (merkle-kv-plan-delta-handoff! (ehost : ensemble-actor-host) (peer-did : :string)
                                    (chain-u8 : :u8vector)
                                    block-bytes: (block-bytes : :fixnum := 262144)
                                    actor-name: (aname : :string := "kontinuum-kv/merkle-probe")
                                    count: (cnt : :fixnum := -1)
                                    prompt-tokens: (ptoks : :fixnum := -1)
                                    fact-kt: (fkt 0)
                                    resolve-partial?: (partial? : :boolean := #t))
  (let ((n (if (fx< cnt 0) (fxquotient (u8vector-length chain-u8) 32) cnt)))
    (if (fx<= n 0)
      (values 'full-hit 0 0 0 0 0)
      (let-values (((st ml _skt wb rtts)
                    (merkle-kv-probe-peer! ehost peer-did chain-u8 actor-name: aname
                                           count: n prompt-tokens: ptoks fact-kt: fkt
                                           resolve-partial?: partial?)))
        (let-values (((start miss) (merkle-kv-plan-suffix n ml)))
          (values st start miss wb rtts (* start block-bytes)))))))

;; Pure CBMC-verified multi-peer prefix-affinity selector (`argmax` eligible peer).
;; `candidates` is a list of `#(peer-did live? retracted? match-len)` vectors.
;; Returns winning vector, or `#f` when no live non-retracted peer exists.
(def (merkle-kv-select-best-peer (candidates : :list))
  (let ((n (length candidates)))
    (if (fx= n 0)
      #f
      (let ((lv (make-u8vector n 0))
            (rt (make-u8vector n 0))
            (ml (make-u32vector n 0))
            (vec (list->vector candidates)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (:- (vector-ref vec i) :vector)))
              (u8vector-set! lv i (if (vector-ref c 1) 1 0))
              (u8vector-set! rt i (if (vector-ref c 2) 1 0))
              (u32vector-set! ml i (:- (vector-ref c 3) :fixnum)))
            (lp (fx+ i 1))))
        (let ((best (merkle-kv-select-best-peer-idx n lv rt ml)))
          (and (fx>= best 0) (vector-ref vec best)))))))

;; Probes a list of `(peer-did . actor-name)` pairs (or plain `peer-did` strings)
;; using a two-phase root-first short-circuit strategy:
;;   Stage 1: 48-byte root-only probes (`resolve-partial?: #f`). Immediately
;;            short-circuits on the first live `'full-hit` (`match == n` is a
;;            provable global maximum per Lean 4 Thm 10!).
;;   Stage 2: Only if no peer holds the full root and `resolve-partial?` is `#t`,
;;            narrows partial divergence across reachable peers and selects the
;;            `argmax` live non-retracted peer via CBMC-verified selector.
;; Returns `(values best-peer-did status start-block missing-blocks total-wire-b total-rtts)`.
(def (merkle-kv-probe-best-peer! (ehost : ensemble-actor-host) (peers : :list)
                                 (chain-u8 : :u8vector)
                                 default-actor: (def-aname : :string := "kontinuum-kv/merkle-probe")
                                 count: (cnt : :fixnum := -1)
                                 prompt-tokens: (ptoks : :fixnum := -1)
                                 fact-kt: (fkt 0)
                                 resolve-partial?: (partial? : :boolean := #t))
  (let ((n (if (fx< cnt 0) (fxquotient (u8vector-length chain-u8) 32) cnt)))
    (cond
     ((null? peers) (values #f 'no-peers 0 n 0 0))
     ((and (fx>= ptoks 0) (not (merkle-kv-should-probe? ptoks)))
      (let* ((first-p (car peers))
             (pdid (if (pair? first-p) (:- (car first-p) :string) (:- first-p :string))))
        (values pdid 'skip-short-prompt 0 n 0 0)))
     (else
      ;; Stage 1: 48-byte root-only probes with instant full-hit short-circuit.
      (let lp1 ((ps peers) (live-ps '()) (cands1 '()) (tot-wb 0) (tot-rtt 0) (st-map '()))
        (if (null? ps)
          (if (or (not partial?) (fx<= n 1) (null? live-ps))
            (let ((win (merkle-kv-select-best-peer (reverse cands1))))
              (if (not win)
                (values #f 'no-eligible-peer 0 n tot-wb tot-rtt)
                (let* ((wdid (:- (vector-ref win 0) :string))
                       (wml  (:- (vector-ref win 3) :fixnum))
                       (wst  (let ((p (assoc wdid st-map))) (if p (cdr p) 'miss))))
                  (let-values (((start miss) (merkle-kv-plan-suffix n wml)))
                    (values wdid wst start miss tot-wb tot-rtt)))))
            ;; Stage 2: partial narrowing strictly across reachable peers.
            (let lp2 ((rps (reverse live-ps)) (cands2 '()) (wb2 tot-wb) (rtt2 tot-rtt) (sm2 '()))
              (if (null? rps)
                (let ((win (merkle-kv-select-best-peer (reverse cands2))))
                  (if (not win)
                    (values #f 'no-eligible-peer 0 n wb2 rtt2)
                    (let* ((wdid (:- (vector-ref win 0) :string))
                           (wml  (:- (vector-ref win 3) :fixnum))
                           (wst  (let ((p (assoc wdid sm2))) (if p (cdr p) 'miss))))
                      (let-values (((start miss) (merkle-kv-plan-suffix n wml)))
                        (values wdid wst start miss wb2 rtt2)))))
                (let* ((entry (car rps))
                       (pdid (:- (car entry) :string))
                       (an   (:- (cdr entry) :string)))
                  (let-values (((ok? st ml wb rtts)
                                (with-catch
                                  %merkle-kv-prefix-record-fault-mv-unreachable!
                                  (lambda ()
                                    (let-values (((s m _k w r)
                                                  (merkle-kv-probe-peer!
                                                    ehost pdid chain-u8 actor-name: an count: n
                                                    prompt-tokens: ptoks fact-kt: fkt
                                                    resolve-partial?: #t)))
                                      (values #t s m w r))))))
                    (let ((retr? (and (eq? st 'retracted) (fx= ml 0))))
                      (lp2 (cdr rps) (cons (vector pdid ok? retr? ml) cands2)
                           (fx+ wb2 wb) (fx+ rtt2 rtts) (cons (cons pdid st) sm2))))))))
          (let* ((item (car ps))
                 (pdid (if (pair? item) (:- (car item) :string) (:- item :string)))
                 (an   (if (pair? item) (:- (cdr item) :string) def-aname)))
            (let-values (((ok? st ml wb rtts)
                          (with-catch
                            %merkle-kv-prefix-record-fault-mv-unreachable!
                            (lambda ()
                              (let-values (((s m _k w r)
                                            (merkle-kv-probe-peer!
                                              ehost pdid chain-u8 actor-name: an count: n
                                              prompt-tokens: ptoks fact-kt: fkt
                                              resolve-partial?: #f)))
                                (values #t s m w r))))))
              (let ((nwb (fx+ tot-wb wb))
                    (nrtt (fx+ tot-rtt rtts)))
                (if (and ok? (eq? st 'full-hit) (fx= ml n))
                  (values pdid 'full-hit n 0 nwb nrtt)
                  (let ((retr? (and (eq? st 'retracted) (fx= ml 0))))
                    (lp1 (cdr ps)
                         (if ok? (cons (cons pdid an) live-ps) live-ps)
                         (cons (vector pdid ok? retr? ml) cands1)
                         nwb nrtt (cons (cons pdid st) st-map)))))))))))))
