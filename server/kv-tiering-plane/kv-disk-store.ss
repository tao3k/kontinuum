;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store Bridge
;;; (`server/kv-tiering-plane/kv-disk-store.ss`, ADR-0017; Quint Spec #25; Lean Thms 83--86).
;;; Wraps `csrc/core/arena_disk.c` with model/backend/dtype-fenced domain keys,
;;; strictly typed u32 token marshalling, and atomic metrics counters.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/sync/atomic
        :std/sync/atom
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/residency/dispatch-residency-governor
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/server/compute-plane/worker-executor
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/scheduler-plane/serve-types)

(export configure-kv-disk-store!
        shutdown-kv-disk-store!
        kv-disk-store-enabled?
        kv-disk-persist-prefix!
        kv-disk-persist-prefix-async!
        kv-disk-drain-completed-snaps!
        kv-disk-await-req-persists!
        kv-disk-drain-all-persists!
        kv-disk-prefetch-prefix-async!
        kv-disk-take-prefetched-prefix!
        kv-disk-discard-prefetched-prefix!
        kv-disk-drain-all-prefetches!
        kv-disk-prefetch-pending-reqs!
        kv-disk-restore-prefix!
        kv-disk-pin-cartridge!
        kv-disk-hydrate-cartridge!
        smp-parallel-disk-persist-prefix!
        smp-parallel-disk-hydrate-prefix!
        smp-disk-persist-waves-count
        smp-disk-hydrate-waves-count
        record-disk-cartridge-hit!
        record-disk-cartridge-persist!
        kv-disk-store-metrics
        kv-disk-set-floor-pressure-fn!
        reset-kv-disk-store-stats!)

(def *disk-store*            #f)
(def *disk-root-dir*         "")
(def *disk-engine-prefix*    "")
(def *disk-ssm-decoupled?*   #f)
(def *disk-tokens-per-block* 0)
(def *disk-restore-hits*     (make-atomic-fxbox 0))
(def *disk-persist-calls* (make-atomic-fxbox 0))
(def *disk-cartridge-hits* (make-atomic-fxbox 0))
(def *disk-cartridge-tokens* (make-atomic-fxbox 0))
(def *disk-cartridge-persists* (make-atomic-fxbox 0))
(def *disk-smp-persist-waves* (make-fx-counter 0))
(def *disk-smp-hydrate-waves* (make-fx-counter 0))
;; RT-117: Lock-free atom for `*disk-restore-ms*`, owned-mutex guard for
;; `*disk-req-inflight*` RMW and `*disk-hydrate-ct*` check-and-insert, plus
;; floor-pressure gate preventing Tier-3 NVMe->HBM hydration bypass under pressure.
(def *disk-restore-ms*    (atom 0.0))
(def %disk-ct-mu          (make-mutex 'kv-disk-store-ct))
(def %disk-floor-pressure-fn (make-atomic-box #f))
(def *disk-floor-skips*   (make-atomic-fxbox 0))
(def *disk-dup-hyd-skips* (make-atomic-fxbox 0))

(def (kv-disk-set-floor-pressure-fn! fn) => :void
  (atomic-box-set! %disk-floor-pressure-fn (and (procedure? fn) fn) (memory-order release))
  (void))

(def (%disk-live-floor-pressure-level) => :fixnum
  (let ((fn (atomic-box-ref %disk-floor-pressure-fn (memory-order acquire))))
    (if (not (procedure? fn))
      0
      (let ((res (with-catch
                   (lambda (_e) 3)
                   (lambda ()
                     (let ((lvl (fn)))
                       (if (fixnum? lvl) lvl 3))))))
        (if (fixnum? res) (:- res :fixnum) 3)))))

(def (%disk-floor-allows-hbm-hydrate?) => :boolean
  (dispatch-residency-disk-hydrate-admissible? #t (%disk-live-floor-pressure-level)))
;; Zero-bubble async COW Tier-3 NVMe prefix persist state (Lane B overlap).
;; Completed COW `kont_seq_t*` snapshots are returned on `*disk-ready-snaps*`
;; so `c-kont-seq-release-all` executes strictly single-owner on the scheduler thread!
(def *disk-req-inflight*   (make-concurrent-table 128 equal? equal?-hash))
(def *disk-all-inflight*   (make-lf-queue))
(def *disk-ready-snaps*    (make-lf-queue))
(def *disk-async-sub*      (make-atomic-fxbox 0))
(def *disk-async-zero-wt*  (make-atomic-fxbox 0))
(def *disk-async-waited*   (make-atomic-fxbox 0))
(def *disk-async-released* (make-atomic-fxbox 0))
(def *disk-async-bg-us*    (make-atomic-fxbox 0))
(def *disk-async-wait-us*  (make-atomic-fxbox 0))
;; Zero-bubble async Tier-3 NVMe prefix hydrate prefetch (Lane B, lock-free CAS `kont_slab_alloc`).
;; Entry vector: `#(comp done-b claimed-b res-box req-id)`.
(def *disk-hydrate-ct*     (make-concurrent-table 128 equal? equal?-hash))
(def *disk-all-hydrates*   (make-lf-queue))
(def *disk-hyd-sub*        (make-atomic-fxbox 0))
(def *disk-hyd-zero-wt*    (make-atomic-fxbox 0))
(def *disk-hyd-waited*     (make-atomic-fxbox 0))
(def *disk-hyd-discarded*  (make-atomic-fxbox 0))
(def *disk-hyd-bg-us*      (make-atomic-fxbox 0))
(def *disk-hyd-wait-us*    (make-atomic-fxbox 0))

(def (record-disk-cartridge-hit! (tokens : :fixnum))
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-hits* 1 (memory-order relaxed))
  (when (fx> tokens 0)
    (atomic-fxbox-fetch-add! *disk-cartridge-tokens* tokens (memory-order relaxed)))
  (void))

(def (record-disk-cartridge-persist!)
  => :void
  (atomic-fxbox-fetch-add! *disk-cartridge-persists* 1 (memory-order relaxed))
  (void))

(def (smp-disk-persist-waves-count) => :fixnum
  (fx-counter-ref *disk-smp-persist-waves*))

(def (smp-disk-hydrate-waves-count) => :fixnum
  (fx-counter-ref *disk-smp-hydrate-waves*))

(def (reset-kv-disk-store-stats!)
  => :void
  (atomic-fxbox-set! *disk-restore-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-persist-calls* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-hits* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-tokens* 0 (memory-order release))
  (atomic-fxbox-set! *disk-cartridge-persists* 0 (memory-order release))
  (fx-counter-set! *disk-smp-persist-waves* 0)
  (fx-counter-set! *disk-smp-hydrate-waves* 0)
  (atomic-fxbox-set! *disk-async-sub* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-zero-wt* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-waited* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-released* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-bg-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-async-wait-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-sub* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-zero-wt* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-waited* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-discarded* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-bg-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-hyd-wait-us* 0 (memory-order release))
  (atomic-fxbox-set! *disk-floor-skips* 0 (memory-order release))
  (atomic-fxbox-set! *disk-dup-hyd-skips* 0 (memory-order release))
  (atom-reset! *disk-restore-ms* 0.0)
  (void))

(def (kv-disk-store-enabled?)
  => :boolean
  (if *disk-store* #t #f))

(def (configure-kv-disk-store! (st : server-state)
                               (root-dir :? :string)
                               (max-mb : :fixnum := 1024)
                               (do-fsync? : :boolean := #f))
  => :boolean
  (shutdown-kv-disk-store!)
  (reset-kv-disk-store-stats!)
  (if (or (not root-dir) (fx= (string-length root-dir) 0))
    #f
    (using (s st :- server-state)
      (let* ((kv-dt    (c-kont-model-kv-dtype s.model))
             (sk       (c-kont-model-state-kind s.model))
             (ssm-dec? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (ssm-sb   (c-kont-model-ssm-pool-slot-bytes s.model))
             (max-b    (* (max 1 max-mb) 1048576))
             (ds       (emmu-disk-store-create
                         root-dir max-b s.bytes-per-block s.tokens-per-block
                         kv-dt sk (if do-fsync? 1 0))))
        (if ds
          (begin
            (set! *disk-store* ds)
            (set! *disk-root-dir* root-dir)
            (set! *disk-ssm-decoupled?* ssm-dec?)
            (set! *disk-tokens-per-block* s.tokens-per-block)
            (set! *disk-engine-prefix*
                  (string-append s.model-name "|"
                                 (c-kont-engine-backend-name s.engine) "|"
                                 (dtype-name (c-kont-model-weight-dtype s.model)) "|"
                                 (dtype-name kv-dt) "|"
                                 s.linear-mode "|"
                                 (if s.linear-0ulp? "0ulp" "non0ulp") "|"
                                 (if ssm-dec?
                                   (string-append "ssmd:" (number->string ssm-sb) "|")
                                   "")))
            #t)
          #f)))))

(def (shutdown-kv-disk-store!)
  => :void
  (kv-disk-drain-all-persists!)
  (kv-disk-drain-all-prefetches!)
  (when *disk-store*
    (emmu-disk-store-destroy! *disk-store*)
    (set! *disk-store* #f)
    (set! *disk-root-dir* "")
    (set! *disk-engine-prefix* "")
    (set! *disk-ssm-decoupled?* #f)
    (set! *disk-tokens-per-block* 0))
  (void))

(def (%pvec->u32vector (pvec : :vector) (n : :fixnum))
  (let ((u32 (make-u32vector n 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((v (:- (vector-ref pvec i) :fixnum)))
          (u32vector-set! u32 i (if (fx>= v 0) v 0)))
        (lp (fx+ i 1))))
    u32))

(def (%full-domain-key (scope-key : :string))
  => :string
  (string-append *disk-engine-prefix* scope-key))

;; Persistent-pool True-SMP parallel Tier-3 block persist: derives the `n_full`
;; 32-byte Merkle chain keys once, then executes FIPS 180-4 SHA-256 + atomic
;; temp-file write + POSIX rename across disjoint `[lo, hi)` block ranges.
(def (smp-parallel-disk-persist-prefix! ds
                                        (seq : :t)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := -1))
  => :fixnum
  (let ((seq-blks (emmu-seq-block-count seq)))
    (if (or (not ds) (fx<= n-tokens 0) (fx<= seq-blks 0))
      0
      (let* ((keys-u8 (make-u8vector (fx* seq-blks 32) 0))
             (n-full  (emmu-disk-store-derive-chain-keys! ds tok-u32 n-tokens dom-key keys-u8 seq-blks)))
        (if (fx<= n-full 0)
          0
          (let* ((rc-s32 (make-s32vector n-full 0))
                 (ran-p? (smp-exec-parallel-range!
                           'disk-io n-full
                           (lambda (_tid _sbuf lo hi)
                             (let lp ((b lo))
                               (when (fx< b hi)
                                 (s32vector-set! rc-s32 b
                                   (emmu-disk-store-put-block-keyed! ds seq b keys-u8 (fx* b 32)))
                                 (lp (fx+ b 1)))))
                           min-parallel workers)))
            (when ran-p? (fx-counter-add! *disk-smp-persist-waves* 1))
            (let lp ((b 0) (written 0) (err? #f))
              (if (fx>= b n-full)
                (if err? -1 written)
                (let ((rc (s32vector-ref rc-s32 b)))
                  (lp (fx+ b 1)
                      (if (fx> rc 0) (fx+ written 1) written)
                      (or err? (fx< rc 0))))))))))))

;; Persistent-pool True-SMP parallel Tier-3 block hydrate: derives the `n_full`
;; 32-byte Merkle chain keys once, concurrently verifies `O_NOFOLLOW` + header +
;; FIPS 180-4 SHA-256 into disjoint `bids-s32[b]` slabs across `W` workers, then
;; assembles ONLY the contiguous verified prefix `[0..k-1]` and releases all
;; trailing speculative blocks `[k..n_full-1]` fail-closed with zero HBM leaks.
(def (smp-parallel-disk-hydrate-prefix! ds
                                        (arena : :t)
                                        (max-blocks : :fixnum)
                                        (tok-u32 : :u32vector)
                                        (n-tokens : :fixnum)
                                        (dom-key : :string)
                                        (min-parallel : :fixnum := 4)
                                        (workers : :fixnum := -1))
  (if (or (not ds) (fx<= n-tokens 0) (fx<= max-blocks 0))
    (values #f 0)
    (let* ((keys-u8 (make-u8vector (fx* max-blocks 32) 0))
           (n-full  (emmu-disk-store-derive-chain-keys! ds tok-u32 n-tokens dom-key keys-u8 max-blocks)))
      (if (fx<= n-full 0)
        (values #f 0)
        (let* ((bids-s32 (make-s32vector n-full -1))
               (ran-p?   (smp-exec-parallel-range!
                           'disk-io n-full
                           (lambda (_tid _sbuf lo hi)
                             (let lp ((b lo))
                               (when (fx< b hi)
                                 (s32vector-set! bids-s32 b
                                   (emmu-disk-store-load-block-keyed! ds arena keys-u8 (fx* b 32)))
                                 (lp (fx+ b 1)))))
                           min-parallel workers)))
          (when ran-p? (fx-counter-add! *disk-smp-hydrate-waves* 1))
          (let ((seq (emmu-seq-assemble-from-blocks arena max-blocks bids-s32 n-full)))
            (if seq
              (values seq (emmu-seq-block-count seq))
              (values #f 0))))))))

(def (%persist-u32-with-optional-ssm! (seq : :t) (u32 : :u32vector)
                                      (lim : :fixnum) (dom : :string) (workers : :fixnum))
  => :fixnum
  (let ((n (smp-parallel-disk-persist-prefix! *disk-store* seq u32 lim dom 4 workers)))
    (if (fx< n 0)
      -1
      (if (and *disk-ssm-decoupled?*
               (fx> *disk-tokens-per-block* 0)
               (fx= (fxmodulo lim *disk-tokens-per-block*) 0))
        (let ((s (emmu-disk-store-put-seq-prefix! *disk-store* seq u32 lim dom)))
          (if (fx< s 0) -1 (fx+ n s)))
        n))))

(def (%hydrate-u32-with-optional-ssm! (arena : :t) (max-blocks : :fixnum)
                                      (u32 : :u32vector) (lim : :fixnum)
                                      (dom : :string) (workers : :fixnum))
  (if *disk-ssm-decoupled?*
    (let* ((out (make-u32vector 1 0))
           (seq (emmu-disk-store-load-prefix! *disk-store* arena max-blocks u32 lim dom out))
           (cnt (u32vector-ref out 0)))
      (if (and seq (fx> cnt 0))
        (values seq cnt)
        (values #f 0)))
    (smp-parallel-disk-hydrate-prefix! *disk-store* arena max-blocks u32 lim dom 4 workers)))

(def (kv-disk-persist-prefix! (seq : :t)
                              (pvec : :vector)
                              (n-tokens : :fixnum)
                              (scope-key : :string))
  => :fixnum
  (if (or (not *disk-store*) (fx<= n-tokens 0))
    0
    (let* ((lim (fxmin n-tokens (vector-length pvec)))
           (u32 (%pvec->u32vector pvec lim))
           (dom (%full-domain-key scope-key))
           (n   (%persist-u32-with-optional-ssm! seq u32 lim dom 4)))
      (when (fx>= n 0)
        (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
      (if (fx> n 0) n 0))))

;; O(1) wait-free no-op when empty; otherwise releases completed COW snapshot
;; `kont_seq_t*` handles strictly single-owner on the scheduler thread.
(def (kv-disk-drain-completed-snaps!)
  (if (lf-queue-empty? *disk-ready-snaps*)
    0
    (let lp ((n 0))
      (let-values (((ok? snap) (lf-queue-try-dequeue! *disk-ready-snaps*)))
        (if (not ok?)
          n
          (begin
            (when snap
              (emmu-seq-release-all! snap)
              (atomic-fxbox-fetch-add! *disk-async-released* 1 (memory-order relaxed)))
            (lp (fx+ n 1))))))))

;; Submit non-blocking COW Tier-3 NVMe prefix persist onto Lane B (`T_bubble` hiding).
;; Forks an immutable COW snapshot (`refcount >= 2` on shared full prefix slabs),
;; executes SHA-256 + atomic temp-file write + POSIX rename concurrently behind GPU
;; decode waves, and returns `#t` if queued asynchronously (`#f` if skipped/inline).
(def (kv-disk-persist-prefix-async! (req-id : :string)
                                    (seq : :t)
                                    (pvec : :vector)
                                    (n-tokens : :fixnum)
                                    (scope-key : :string)
                                    (cartridge? : :boolean := #f))
  => :boolean
  (let ((ds *disk-store*))
    (if (or (not ds) *disk-ssm-decoupled?*
            (fx<= n-tokens 0)
            (fx< n-tokens *disk-tokens-per-block*))
      #f
      (let ((snap (emmu-seq-fork seq)))
        (if (not snap)
          (let ((w (kv-disk-persist-prefix! seq pvec n-tokens scope-key)))
            (when (and cartridge? (fx> w 0)) (record-disk-cartridge-persist!))
            #f)
          (let* ((lim (fxmin n-tokens (vector-length pvec)))
                 (u32 (%pvec->u32vector pvec lim))
                 (dom (%full-domain-key scope-key))
                 (done-b (make-atomic-fxbox 0))
                 (comp (make-completion 'kont-disk-persist-async))
                 (rec (vector comp done-b req-id)))
            ;; RT-117: Serialize per-request list append under owned mutex (zero dropped persists!).
            (with-owned-mutex-wait %disk-ct-mu
              (let ((prev (concurrent-table-ref *disk-req-inflight* req-id '())))
                (concurrent-table-set! *disk-req-inflight* req-id (cons rec (if (list? prev) prev '())))))
            (lf-queue-enqueue! *disk-all-inflight* rec)
            (atomic-fxbox-fetch-add! *disk-async-sub* 1 (memory-order relaxed))
            (smp-exec-io-submit!
              'tier3-persist
              (lambda ()
                (let ((t0 (now-s)))
                  (dynamic-wind
                    void
                    (lambda ()
                      (let ((n (smp-parallel-disk-persist-prefix! ds snap u32 lim dom 4 4)))
                        (when (fx>= n 0)
                          (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
                        (when (and cartridge? (fx> n 0))
                          (record-disk-cartridge-persist!))
                        n))
                    (lambda ()
                      (let ((us (inexact->exact (round (* (- (now-s) t0) 1000000.0)))))
                        (atomic-fxbox-fetch-add! *disk-async-bg-us* (fxmax 0 us) (memory-order relaxed)))
                      (lf-queue-enqueue! *disk-ready-snaps* snap)
                      (atomic-fxbox-set! done-b 1 (memory-order release))))))
              comp)
            #t))))))

;; Await any in-flight async Tier-3 persists belonging to `req-id` and release
;; completed COW snapshots on the scheduler thread (`0 ms` when already overlapped).
(def (kv-disk-await-req-persists! (req-id : :string))
  => :void
  (let ((recs (with-owned-mutex-wait %disk-ct-mu
                (let ((r (concurrent-table-ref *disk-req-inflight* req-id #f)))
                  (when (pair? r)
                    (concurrent-table-delete! *disk-req-inflight* req-id))
                  r))))
    (when (pair? recs)
      (for-each
        (lambda (rec)
          (let ((comp (:- (vector-ref rec 0) Completion))
                (done-b (vector-ref rec 1)))
            (if (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 1)
              (atomic-fxbox-fetch-add! *disk-async-zero-wt* 1 (memory-order relaxed))
              (let ((t0 (now-s)))
                (with-catch void (lambda () (completion-wait! comp)))
                (let ((us (inexact->exact (round (* (- (now-s) t0) 1000000.0)))))
                  (atomic-fxbox-fetch-add! *disk-async-wait-us* (fxmax 0 us) (memory-order relaxed)))
                (atomic-fxbox-fetch-add! *disk-async-waited* 1 (memory-order relaxed))))))
        (:- recs :list))
      (kv-disk-drain-completed-snaps!)))
  (void))

;; Shutdown/teardown barrier: awaits every outstanding Lane-B persist and releases all COW snaps.
(def (kv-disk-drain-all-persists!)
  => :void
  (let lp ()
    (let-values (((ok? rec) (lf-queue-try-dequeue! *disk-all-inflight*)))
      (when ok?
        (when (vector? rec)
          (let ((comp (:- (vector-ref rec 0) Completion))
                (done-b (vector-ref rec 1))
                (rid (vector-ref rec 2)))
            (when (string? rid)
              (concurrent-table-delete! *disk-req-inflight* (:- rid :string)))
            (unless (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 1)
              (with-catch void (lambda () (completion-wait! comp))))))
        (lp))))
  (kv-disk-drain-completed-snaps!)
  (void))

;; Launch non-blocking Tier-3 NVMe prefix hydration onto Lane B while GPU executes
;; active waves (`kont_slab_alloc` is C11 lock-free CAS). Exact one-shot ownership
;; via `claimed-b` (`0 -> 1` swap) guarantees zero double-free and zero slab leaks.
(def (kv-disk-prefetch-prefix-async! (req-id : :string)
                                     (arena : :t)
                                     (max-blocks : :fixnum)
                                     (pvec : :vector)
                                     (n-tokens : :fixnum)
                                     (scope-key : :string))
  => :boolean
  (let* ((ds *disk-store*)
         (eff-n (fxmin (fxmax 0 (fx- n-tokens 1)) (vector-length pvec))))
    (cond
      ((or (not ds) *disk-ssm-decoupled?*
           (fx<= max-blocks 0)
           (fx< eff-n *disk-tokens-per-block*)
           (fx= (emmu-disk-store-entry-count ds) 0)
           (concurrent-table-ref *disk-hydrate-ct* req-id #f))
       #f)
      ;; RT-154: Fail closed before spawning async NVMe->HBM hydrate under floor pressure >= 2!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       #f)
      (else
      (let* ((u32 (%pvec->u32vector pvec eff-n))
             (dom (%full-domain-key scope-key))
             (done-b (make-atomic-fxbox 0))
             (claimed-b (make-atomic-fxbox 0))
             (res-box (box (cons #f 0)))
             (comp (make-completion 'kont-disk-hydrate-async))
             (rec (vector comp done-b claimed-b res-box req-id))
             ;; RT-117: Atomic check-and-insert preventing duplicate hydrate TOCTOU overwrite!
             (inserted?
              (with-owned-mutex-wait %disk-ct-mu
                (if (concurrent-table-ref *disk-hydrate-ct* req-id #f)
                  #f
                  (begin
                    (concurrent-table-set! *disk-hydrate-ct* req-id rec)
                    #t)))))
        (if (not inserted?)
          (begin
            (atomic-fxbox-fetch-add! *disk-dup-hyd-skips* 1 (memory-order relaxed))
            #f)
          (begin
            (lf-queue-enqueue! *disk-all-hydrates* rec)
            (atomic-fxbox-fetch-add! *disk-hyd-sub* 1 (memory-order relaxed))
            (smp-exec-io-submit!
              'tier3-hydrate
              (lambda ()
                (let ((t0 (now-s)))
                  (dynamic-wind void
                    (lambda ()
                      (let-values (((seq loaded)
                                    (smp-parallel-disk-hydrate-prefix! ds arena max-blocks u32 eff-n dom 4 4)))
                        (set-box! res-box (cons seq loaded))
                        loaded))
                    (lambda ()
                      (let ((us (inexact->exact (round (* (- (now-s) t0) 1000000.0)))))
                        (atomic-fxbox-fetch-add! *disk-hyd-bg-us* (fxmax 0 us) (memory-order relaxed)))
                      (atomic-fxbox-set! done-b 1 (memory-order release))))))
              comp)
            #t)))))))

;; Claim a prefetched Tier-3 prefix once (`(values seq loaded wait-ms kind)`).
;; `kind` is `'none`, `'zero-wait` (0 ms GPU stall!), or `'partial-wait`.
(def (kv-disk-take-prefetched-prefix! (req-id : :string))
  (let ((raw (concurrent-table-ref *disk-hydrate-ct* req-id #f)))
    (if (not (vector? raw))
      (values #f 0 0.0 'none)
      (let* ((rec (:- raw :vector))
             (claimed-b (vector-ref rec 2)))
        (if (not (fx= (atomic-fxbox-swap! claimed-b 1 (memory-order acquire-release)) 0))
          (values #f 0 0.0 'none)
          (let ((comp (:- (vector-ref rec 0) Completion))
                (done-b (vector-ref rec 1))
                (res-box (vector-ref rec 3)))
            (concurrent-table-delete! *disk-hydrate-ct* req-id)
            (let-values (((ms kind)
                          (if (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 1)
                            (begin
                              (atomic-fxbox-fetch-add! *disk-hyd-zero-wt* 1 (memory-order relaxed))
                              (values 0.0 'zero-wait))
                            (let ((t0 (now-s)))
                              (with-catch void (lambda () (completion-wait! comp)))
                              (let* ((dt (* (- (now-s) t0) 1000.0))
                                     (us (inexact->exact (round (* dt 1000.0)))))
                                (atomic-fxbox-fetch-add! *disk-hyd-wait-us* (fxmax 0 us) (memory-order relaxed))
                                (atomic-fxbox-fetch-add! *disk-hyd-waited* 1 (memory-order relaxed))
                                (values dt 'partial-wait))))))
              (let* ((pr (unbox res-box))
                     (seq (car pr))
                     (loaded (:- (cdr pr) :fixnum)))
                (set-box! res-box (cons #f 0))
                (when (and seq (fx> loaded 0))
                  (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                  (atom-swap! *disk-restore-ms* (lambda ((cur :- :flonum)) (fl+ cur ms))))
                (values seq loaded ms kind)))))))))

(def (%release-unclaimed-hydrate-rec! (rec : :vector)) => :void
  (let ((claimed-b (vector-ref rec 2)))
    (when (fx= (atomic-fxbox-swap! claimed-b 1 (memory-order acquire-release)) 0)
      (let ((comp (:- (vector-ref rec 0) Completion))
            (done-b (vector-ref rec 1))
            (res-box (vector-ref rec 3))
            (rid (vector-ref rec 4)))
        (when (string? rid)
          (concurrent-table-delete! *disk-hydrate-ct* (:- rid :string)))
        (unless (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 1)
          (with-catch void (lambda () (completion-wait! comp))))
        (let ((seq (car (unbox res-box))))
          (set-box! res-box (cons #f 0))
          (when seq
            (emmu-seq-release-all! seq)
            (atomic-fxbox-fetch-add! *disk-hyd-discarded* 1 (memory-order relaxed))))))))

;; Immediately release an unused speculative prefetch (e.g. HBM hit, cancel, or timeout).
(def (kv-disk-discard-prefetched-prefix! (req-id : :string)) => :void
  (let ((raw (concurrent-table-ref *disk-hydrate-ct* req-id #f)))
    (when (vector? raw)
      (%release-unclaimed-hydrate-rec! (:- raw :vector))))
  (void))

;; Shutdown barrier: awaits & releases all unclaimed speculative Tier-3 hydrates (`0` leaks!).
(def (kv-disk-drain-all-prefetches!) => :void
  (let lp ()
    (let-values (((ok? raw) (lf-queue-try-dequeue! *disk-all-hydrates*)))
      (when ok?
        (when (vector? raw) (%release-unclaimed-hydrate-rec! (:- raw :vector)))
        (lp))))
  (void))

;; Shadow-window helper: kick Lane-B async Tier-3 hydrate for queued requests (at most 2/wave)
;; only when generous free arena headroom exists (> 25% arena free).
(def (kv-disk-prefetch-pending-reqs! (st : server-state) (scope-key-fn : :procedure)) => :fixnum
  (let ((ds *disk-store*))
    (cond
      ((or (not ds) *disk-ssm-decoupled?*
           (fx= (emmu-disk-store-entry-count ds) 0))
       0)
      ;; RT-117/RT-154: Never bypass MemoryFloorGovernor/DRAM pressure into monolithic HBM hydration!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       0)
      (else
       (using (s st :- server-state)
         (let ((pend s.pending-reqs)
               (max-kick (dispatch-residency-disk-prefetch-limit #t (%disk-live-floor-pressure-level))))
           (if (or (null? pend) (fx<= max-kick 0))
             0
             (let* ((tpb (fxmax 1 s.tokens-per-block))
                    (max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2))
                    (free-blks (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))))
                    (min-headroom (fxmax 4 (fxquotient s.arena-blocks 4))))
               (if (fx< free-blks min-headroom)
                 0
                 (let lp ((xs pend) (kicked 0))
                   (if (or (null? xs) (fx>= kicked max-kick))
                     kicked
                     (using (r (car xs) :- gen-req)
                       (if (and (not r.disable-sharing?) (fx> r.plen tpb)
                                (kv-disk-prefetch-prefix-async!
                                  r.id s.arena max-blks r.pvec r.plen (scope-key-fn r.gov)))
                         (lp (cdr xs) (fx+ kicked 1))
                         (lp (cdr xs) kicked))))))))))))))

(def (kv-disk-restore-prefix! (arena : :t)
                              (max-blocks : :fixnum)
                              (pvec : :vector)
                              (n-tokens : :fixnum)
                              (scope-key : :string))
  ;; Keep at least 1 trailing prompt token un-cached so final-step logits execute.
  (let ((eff-n (fxmin (fxmax 0 (fx- n-tokens 1)) (vector-length pvec))))
    (cond
      ((or (not *disk-store*) (fx<= eff-n 0))
       (values #f 0 0.0))
      ;; RT-154: Enforce floor-pressure gate on synchronous Tier-3 NVMe->HBM restore!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       (values #f 0 0.0))
      (else
      (let* ((t0 (now-s))
             (u32 (%pvec->u32vector pvec eff-n))
             (dom (%full-domain-key scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! arena max-blocks u32 eff-n dom 4)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (begin
                (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                (atom-swap! *disk-restore-ms* (lambda ((cur :- :flonum)) (fl+ cur ms)))
                (values seq loaded ms))
              (values #f 0 ms)))))))))

;; AOT Tier-3 SHA-256 KV-Cartridge Spine Pin (Charter Bench 2 / SGLang #53151):
;; persists ALL `floor(n-spine-tokens / tpb)` full immutable Stratum-0/1 Spine
;; blocks (plus matching `.kssm` snapshot on decoupled SSM pools) under a
;; 4-tuple scope-fenced domain key via True-SMP parallel SHA-256 persistence.
(def (kv-disk-pin-cartridge! (seq : :t)
                             (tok-u32 : :u32vector)
                             (n-spine-tokens : :fixnum)
                             (scope-key : :string)
                             (workers : :fixnum := 4))
  => :fixnum
  (if (or (not *disk-store*) (fx<= n-spine-tokens 0))
    0
    (let* ((lim (fxmin n-spine-tokens (u32vector-length tok-u32)))
           (dom (%full-domain-key scope-key))
           (n   (%persist-u32-with-optional-ssm! seq tok-u32 lim dom workers)))
      (when (fx>= n 0)
        (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
      (if (fx> n 0) n 0))))

;; AOT Tier-3 SHA-256 KV-Cartridge Cold-Restart Spine Hydration (Charter Bench 2):
;; hydrates ALL `floor(n-spine-tokens / tpb)` full Spine blocks (plus verified
;; `.kssm` snapshot on decoupled SSM pools) directly into a fresh arena with
;; FIPS 180-4 SHA-256 integrity verification and zero last-block drop.
(def (kv-disk-hydrate-cartridge! (arena : :t)
                                 (max-blocks : :fixnum)
                                 (tok-u32 : :u32vector)
                                 (n-spine-tokens : :fixnum)
                                 (scope-key : :string)
                                 (workers : :fixnum := 4))
  (let ((lim (fxmin n-spine-tokens (u32vector-length tok-u32))))
    (cond
      ((or (not *disk-store*) (fx<= lim 0))
       (values #f 0 0.0))
      ;; RT-154: Enforce floor-pressure gate on AOT Tier-3 Cartridge HBM hydration!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       (values #f 0 0.0))
      (else
      (let* ((t0  (now-s))
             (dom (%full-domain-key scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! arena max-blocks tok-u32 lim dom workers)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (begin
                (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                (atom-swap! *disk-restore-ms* (lambda ((cur :- :flonum)) (fl+ cur ms)))
                (values seq loaded ms))
              (values #f 0 ms)))))))))

(def (kv-disk-store-metrics)
  (let ((ds *disk-store*))
    (if (not ds)
      (hash ("enabled" #f)
            ("ssm_decoupled_cartridge" #f)
            ("used_bytes" 0)
            ("max_bytes" 0)
            ("entries" 0)
            ("put_blocks" 0)
            ("hit_blocks" 0)
            ("miss_lookups" 0)
            ("dedup_skips" 0)
            ("evictions" 0)
            ("corrupt_rejects" 0)
            ("restore_hits" 0)
            ("persist_calls" 0)
            ("cartridge_hits" 0)
            ("cartridge_tokens" 0)
            ("cartridge_persists" 0)
            ("smp_persist_waves" 0)
            ("smp_hydrate_waves" 0)
            ("async_persists_submitted" 0)
            ("async_persists_overlapped_zero_wait" 0)
            ("async_persists_waited" 0)
            ("async_snaps_released" 0)
            ("async_persist_bg_ms" 0.0)
            ("async_persist_wait_ms" 0.0)
            ("async_hydrates_submitted" 0)
            ("async_hydrates_zero_wait" 0)
            ("async_hydrates_partial_wait" 0)
            ("async_hydrates_discarded" 0)
            ("async_hydrate_bg_ms" 0.0)
            ("async_hydrate_wait_ms" 0.0)
            ("floor_pressure_skips" 0)
            ("dup_hydrate_skips" 0)
            ("restore_ms_total" 0.0))
      (hash ("enabled" #t)
            ("ssm_decoupled_cartridge" *disk-ssm-decoupled?*)
            ("used_bytes" (emmu-disk-store-used-bytes ds))
            ("max_bytes" (emmu-disk-store-max-bytes ds))
            ("entries" (emmu-disk-store-entry-count ds))
            ("put_blocks" (emmu-disk-store-put-blocks ds))
            ("hit_blocks" (emmu-disk-store-hit-blocks ds))
            ("miss_lookups" (emmu-disk-store-miss-lookups ds))
            ("dedup_skips" (emmu-disk-store-dedup-skips ds))
            ("evictions" (emmu-disk-store-evictions ds))
            ("corrupt_rejects" (emmu-disk-store-corrupt-rejects ds))
            ("restore_hits" (atomic-fxbox-ref *disk-restore-hits* (memory-order acquire)))
            ("persist_calls" (atomic-fxbox-ref *disk-persist-calls* (memory-order acquire)))
            ("cartridge_hits" (atomic-fxbox-ref *disk-cartridge-hits* (memory-order acquire)))
            ("cartridge_tokens" (atomic-fxbox-ref *disk-cartridge-tokens* (memory-order acquire)))
            ("cartridge_persists" (atomic-fxbox-ref *disk-cartridge-persists* (memory-order acquire)))
            ("smp_persist_waves" (smp-disk-persist-waves-count))
            ("smp_hydrate_waves" (smp-disk-hydrate-waves-count))
            ("async_persists_submitted" (atomic-fxbox-ref *disk-async-sub* (memory-order acquire)))
            ("async_persists_overlapped_zero_wait" (atomic-fxbox-ref *disk-async-zero-wt* (memory-order acquire)))
            ("async_persists_waited" (atomic-fxbox-ref *disk-async-waited* (memory-order acquire)))
            ("async_snaps_released" (atomic-fxbox-ref *disk-async-released* (memory-order acquire)))
            ("async_persist_bg_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-async-bg-us* (memory-order acquire))) 1000.0))
            ("async_persist_wait_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-async-wait-us* (memory-order acquire))) 1000.0))
            ("async_hydrates_submitted" (atomic-fxbox-ref *disk-hyd-sub* (memory-order acquire)))
            ("async_hydrates_zero_wait" (atomic-fxbox-ref *disk-hyd-zero-wt* (memory-order acquire)))
            ("async_hydrates_partial_wait" (atomic-fxbox-ref *disk-hyd-waited* (memory-order acquire)))
            ("async_hydrates_discarded" (atomic-fxbox-ref *disk-hyd-discarded* (memory-order acquire)))
            ("async_hydrate_bg_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-hyd-bg-us* (memory-order acquire))) 1000.0))
            ("async_hydrate_wait_ms" (/ (exact->inexact (atomic-fxbox-ref *disk-hyd-wait-us* (memory-order acquire))) 1000.0))
            ("floor_pressure_skips" (atomic-fxbox-ref *disk-floor-skips* (memory-order acquire)))
            ("dup_hydrate_skips" (atomic-fxbox-ref *disk-dup-hyd-skips* (memory-order acquire)))
            ("restore_ms_total" (atom-deref *disk-restore-ms*))))))
