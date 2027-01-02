;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix Store Bridge
;;; (`runtime/residency/features/kv-disk-store/store.ss`, ADR-0017; Quint Spec #25; Lean Thms 83--86).
;;; Wraps `csrc/core/arena_disk.c` with model/backend/dtype-fenced domain keys,
;;; strictly typed u32 token marshalling, and atomic metrics counters.

(import :std/interface
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
        :std/sync/atomic
        :std/sync/atom
        :std/sync/completion
        :std/sync/concurrent
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/lease/dispatch-residency-governor
        (only-in :clan/poo/object .o .call)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/types
                 register-server-emmu-kv-disk-driver!)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        (only-in :tao3k/kontinuum/std/ops/clock now-s)
        "./types.ss"
        "./cot-span-sidecar.ss"
        "./store-state.ss"
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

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
        fanout-disk-persist-prefix!
        fanout-disk-hydrate-prefix!
        fanout-disk-persist-waves-count
        fanout-disk-hydrate-waves-count
        record-disk-cartridge-hit!
        record-disk-cartridge-persist!
        kv-disk-store-metrics
        kv-disk-set-floor-pressure-fn!
        reset-kv-disk-store-stats!
        kv-disk-completion-wait-fault-count
        reset-kv-disk-completion-wait-fault-count!
        make-kv-disk-store-iface)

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
          (let ((eng-prefix
                 (string-append s.model-name "|"
                                (c-kont-engine-backend-name s.engine) "|"
                                (dtype-name (c-kont-model-weight-dtype s.model)) "|"
                                (dtype-name kv-dt) "|"
                                s.linear-mode "|"
                                (if s.linear-0ulp? "0ulp" "non0ulp") "|"
                                (if ssm-dec?
                                  (string-append "ssmd:" (number->string ssm-sb) "|")
                                  ""))))
            (atomic-box-set! %disk-config-box
              (make-kv-disk-config ds root-dir eng-prefix ssm-dec? s.tokens-per-block)
              (memory-order release))
            #t)
          #f)))))

(def (shutdown-kv-disk-store!)
  => :void
  ;; Unpublish BEFORE draining & destroying so zero new async jobs start on dying handle.
  (let ((old-cfg (atomic-box-swap! %disk-config-box #f (memory-order acquire-release))))
    (kv-disk-drain-all-persists!)
    (kv-disk-drain-all-prefetches!)
    (when (and (kv-disk-config? old-cfg) (kv-disk-config-store old-cfg))
      (emmu-disk-store-destroy! (kv-disk-config-store old-cfg))))
  (void))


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
  (let ((cfg (%current-disk-config)))
    (if (or (not (kv-disk-config? cfg))
            (kv-disk-config-ssm-decoupled? cfg)
            (fx<= n-tokens 0)
            (fx< n-tokens (:- (kv-disk-config-tokens-per-block cfg) :fixnum)))
      #f
      (let ((ds (kv-disk-config-store cfg))
            (snap (emmu-seq-fork seq)))
        (if (not snap)
          (let ((w (kv-disk-persist-prefix! seq pvec n-tokens scope-key)))
            (when (and cartridge? (fx> w 0)) (record-disk-cartridge-persist!))
            #f)
          (let* ((lim (fxmin n-tokens (vector-length pvec)))
                 (u32 (%pvec->u32vector pvec lim))
                 (dom (%full-domain-key cfg scope-key))
                 (spans (%seq-retracted-cot-spans seq))
                 (done-b (make-atomic-fxbox 0))
                 (comp (make-completion 'kont-disk-persist-async))
                 (rec (vector comp done-b req-id)))
            ;; Lock-free atomic per-request list append via `concurrent-table-update!` (0 mutexes).
            (concurrent-table-update! *disk-req-inflight* req-id
              (lambda (existed? prev)
                (cons rec (if (and existed? (list? prev)) prev '()))))
            (lf-queue-enqueue! *disk-all-inflight* rec)
            (atomic-fxbox-fetch-add! *disk-async-sub* 1 (memory-order relaxed))
            (actor-exec-io-submit!
              'tier3-persist
              (lambda ()
                (let ((t0 (now-s)))
                  (dynamic-wind
                    void
                    (lambda ()
                      (let ((n (fanout-disk-persist-prefix! ds snap u32 lim dom 4 4)))
                        (when (fx>= n 0)
                          (%persist-cot-spans-sidecar! cfg spans u32 lim dom)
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
  (let ((recs '()))
    (concurrent-table-update! *disk-req-inflight* req-id
      (lambda (existed? r)
        (if (and existed? (pair? r))
          (begin (set! recs r) '())
          (begin (set! recs '()) '()))))
    (when (pair? recs)
      (for-each
        (lambda (rec)
          (let ((comp (:- (vector-ref rec 0) Completion))
                (done-b (vector-ref rec 1)))
            (if (fx= (atomic-fxbox-ref done-b (memory-order acquire)) 1)
              (atomic-fxbox-fetch-add! *disk-async-zero-wt* 1 (memory-order relaxed))
              (let ((t0 (now-s)))
                (%disk-await-comp! comp)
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
              (%disk-await-comp! comp))))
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
  (let* ((cfg (%current-disk-config))
         (ds (and (kv-disk-config? cfg) (kv-disk-config-store cfg)))
         (eff-n (fxmin (fxmax 0 (fx- n-tokens 1)) (vector-length pvec))))
    (cond
      ((or (not (kv-disk-config? cfg)) (not ds) (kv-disk-config-ssm-decoupled? cfg)
           (fx<= max-blocks 0)
           (fx< eff-n (:- (kv-disk-config-tokens-per-block cfg) :fixnum))
           (fx= (emmu-disk-store-entry-count ds) 0)
           (concurrent-table-ref *disk-hydrate-ct* req-id #f))
       #f)
      ;; Fail closed before spawning async NVMe->HBM hydrate under floor pressure >= 2!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       #f)
      (else
      (let* ((u32 (%pvec->u32vector pvec eff-n))
             (dom (%full-domain-key cfg scope-key))
             (done-b (make-atomic-fxbox 0))
             (claimed-b (make-atomic-fxbox 0))
             (res-box (make-atomic-box (cons #f 0)))
             (comp (make-completion 'kont-disk-hydrate-async))
             (rec (vector comp done-b claimed-b res-box req-id))
             ;; Lock-free atomic check-and-insert preventing duplicate hydrate TOCTOU overwrite (0 mutexes).
             (inserted?
              (let ((won? #f))
                (concurrent-table-update! *disk-hydrate-ct* req-id
                  (lambda (existed? old)
                    (if (and existed? old)
                      (begin (set! won? #f) old)
                      (begin (set! won? #t) rec))))
                won?)))
        (if (not inserted?)
          (begin
            (atomic-fxbox-fetch-add! *disk-dup-hyd-skips* 1 (memory-order relaxed))
            #f)
          (begin
            (lf-queue-enqueue! *disk-all-hydrates* rec)
            (atomic-fxbox-fetch-add! *disk-hyd-sub* 1 (memory-order relaxed))
            (actor-exec-io-submit!
              'tier3-hydrate
              (lambda ()
                (let ((t0 (now-s)))
                  (dynamic-wind void
                    (lambda ()
                      (let-values (((seq loaded)
                                    (fanout-disk-hydrate-prefix! ds arena max-blocks u32 eff-n dom 4 4)))
                        (if (and seq (fx> loaded 0)
                                 (not (%attach-hydrated-cot-spans! cfg seq u32 loaded dom)))
                          (begin
                            (atomic-box-set! res-box (cons #f 0) (memory-order release))
                            0)
                          (begin
                            (atomic-box-set! res-box (cons seq loaded) (memory-order release))
                            loaded))))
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
                              (%disk-await-comp! comp)
                              (let* ((dt (* (- (now-s) t0) 1000.0))
                                     (us (inexact->exact (round (* dt 1000.0)))))
                                (atomic-fxbox-fetch-add! *disk-hyd-wait-us* (fxmax 0 us) (memory-order relaxed))
                                (atomic-fxbox-fetch-add! *disk-hyd-waited* 1 (memory-order relaxed))
                                (values dt 'partial-wait))))))
              (let* ((pr (atomic-box-swap! res-box (cons #f 0) (memory-order acquire-release)))
                     (seq (car pr))
                     (loaded (:- (cdr pr) :fixnum)))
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
          (%disk-await-comp! comp))
        (let ((seq (car (atomic-box-swap! res-box (cons #f 0) (memory-order acquire-release)))))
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
  (let* ((cfg (%current-disk-config))
         (ds (and (kv-disk-config? cfg) (kv-disk-config-store cfg))))
    (cond
      ((or (not (kv-disk-config? cfg)) (not ds) (kv-disk-config-ssm-decoupled? cfg)
           (fx= (emmu-disk-store-entry-count ds) 0))
       0)
      ;; Never bypass MemoryFloorGovernor/DRAM pressure into monolithic HBM hydration!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       0)
      (else
       (using (s st :- server-state)
         (let ((pend s.pending-reqs)
               (max-kick (dispatch-residency-disk-prefetch-limit #t (%disk-floor-pressure-level))))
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
  (let ((cfg (%current-disk-config))
        (eff-n (fxmin (fxmax 0 (fx- n-tokens 1)) (vector-length pvec))))
    (cond
      ((or (not (kv-disk-config? cfg)) (fx<= eff-n 0))
       (values #f 0 0.0))
      ;; Enforce floor-pressure gate on synchronous Tier-3 NVMe->HBM restore!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       (values #f 0 0.0))
      (else
      (let* ((t0 (now-s))
             (u32 (%pvec->u32vector pvec eff-n))
             (dom (%full-domain-key cfg scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! cfg arena max-blocks u32 eff-n dom 4)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (if (%attach-hydrated-cot-spans! cfg seq u32 loaded dom)
                (begin
                  (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                  (atom-swap! *disk-restore-ms* (lambda ((cur :- :flonum)) (fl+ cur ms)))
                  (values seq loaded ms))
                (values #f 0 ms))
              (values #f 0 ms)))))))))

;; AOT Tier-3 SHA-256 KV-Cartridge Spine Pin (Charter Bench 2 / SGLang #53151):
;; persists ALL `floor(n-spine-tokens / tpb)` full immutable Stratum-0/1 Spine
;; blocks (plus matching `.kssm` snapshot on decoupled SSM pools) under a
;; 4-tuple scope-fenced domain key via Actor-Fanout parallel SHA-256 persistence.
(def (kv-disk-pin-cartridge! (seq : :t)
                             (tok-u32 : :u32vector)
                             (n-spine-tokens : :fixnum)
                             (scope-key : :string)
                             (workers : :fixnum := 4))
  => :fixnum
  (let ((cfg (%current-disk-config)))
    (if (or (not (kv-disk-config? cfg)) (fx<= n-spine-tokens 0))
      0
      (let* ((lim (fxmin n-spine-tokens (u32vector-length tok-u32)))
             (dom (%full-domain-key cfg scope-key))
             (n   (%persist-u32-with-optional-ssm! cfg seq tok-u32 lim dom workers)))
        (when (fx>= n 0)
          (atomic-fxbox-fetch-add! *disk-persist-calls* 1 (memory-order relaxed)))
        (if (fx> n 0) n 0)))))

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
  (let ((cfg (%current-disk-config))
        (lim (fxmin n-spine-tokens (u32vector-length tok-u32))))
    (cond
      ((or (not (kv-disk-config? cfg)) (fx<= lim 0))
       (values #f 0 0.0))
      ;; Enforce floor-pressure gate on AOT Tier-3 Cartridge HBM hydration!
      ((not (%disk-floor-allows-hbm-hydrate?))
       (atomic-fxbox-fetch-add! *disk-floor-skips* 1 (memory-order relaxed))
       (.call (default-dispatch-residency-governor) record-disk-hydrate-skip!)
       (values #f 0 0.0))
      (else
      (let* ((t0  (now-s))
             (dom (%full-domain-key cfg scope-key)))
        (let-values (((seq loaded)
                      (%hydrate-u32-with-optional-ssm! cfg arena max-blocks tok-u32 lim dom workers)))
          (let ((ms (* (- (now-s) t0) 1000.0)))
            (if (and seq (fx> loaded 0))
              (if (%attach-hydrated-cot-spans! cfg seq tok-u32 loaded dom)
                (begin
                  (atomic-fxbox-fetch-add! *disk-restore-hits* 1 (memory-order relaxed))
                  (atom-swap! *disk-restore-ms* (lambda ((cur :- :flonum)) (fl+ cur ms)))
                  (values seq loaded ms))
                (values #f 0 ms))
              (values #f 0 ms)))))))))


(defstruct kv-disk-store-adapter () final: #t)
(defmethod {enabled? kv-disk-store-adapter} (lambda (_self) (kv-disk-store-enabled?)))
(defmethod {shutdown! kv-disk-store-adapter} (lambda (_self) (shutdown-kv-disk-store!)))
(defmethod {set-floor-pressure-fn! kv-disk-store-adapter} (lambda (_self fn) (kv-disk-set-floor-pressure-fn! fn)))
(defmethod {metrics kv-disk-store-adapter} (lambda (_self) (kv-disk-store-metrics)))
(defmethod {reset-stats! kv-disk-store-adapter} (lambda (_self) (reset-kv-disk-store-stats!)))

(def (make-kv-disk-store-iface)
  (KvDiskStoreIface (make-kv-disk-store-adapter)))

(register-server-emmu-kv-disk-driver!
  (.o disk-metrics: kv-disk-store-metrics))
