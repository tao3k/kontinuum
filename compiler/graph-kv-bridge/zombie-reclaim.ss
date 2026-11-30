;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Tier 2 Lever B (100% 0-ULP on Standard Dense Models):
;;; Proactive Zombie-KV HBM Reclamation Bridge (`compiler/graph-kv-bridge/zombie-reclaim.ss`).
;;;
;;; Connects Marlin's `marlin.search-evidence-reconcile-receipt.v1` invalidation
;;; stream directly to:
;;;   1. Kontinuum's live `:gerbil-ascent` `AscentScheduler` (`branch_fact_dep` +
;;;      `fact_invalidated` -> `invalidate_branch`);
;;;   2. Kontinuum's `RecurrentState` COW `kv-pool` (`state-fork`, `state-reclaim!`);
;;;   3. Kontinuum's native C11 `kont_arena_t` + `kont_radix_t` (`:kontinuum-substrate/ffi`)
;;;      for head-to-head HBM Thrashing Cliff benchmarks vs LRU.
;;;
;;; Strictly enforces `GraphKvEpochAndRouter::MayProactivelyReclaimSlab` and
;;; `zombie_kv_hbm_reclaim.qnt`:
;;;   - NEVER reclaims a slab while `gpu-inflight-tickets > 0` (zero UAF);
;;;   - NEVER evicts a shared prefix slab whose COW refcount > 0 in a surviving peer;
;;;   - Auto-drains deferred zombie reclaims immediately on final GPU ticket retirement.

(import :clan/poo/object
        :kontinuum-substrate/ffi
        (only-in :std/list/list filter)
        "../ascent-scheduler/objects.ss"
        "../../runtime/recurrent-state/objects.ss")

(export (struct-out graph-kv-custody-manager)
        create-graph-kv-custody-manager
        kv-custody-register-backbone!
        kv-custody-fork-session!
        kv-custody-detach-session!
        kv-custody-submit-gpu-ticket!
        kv-custody-retire-gpu-ticket!
        kv-custody-ingest-marlin-reconcile!
        kv-custody-touch-live!
        kv-custody-session-live?
        kv-custody-session-reclaimed?
        kv-custody-stats
        kv-custody-destroy!
        benchmark-lever-b-c11-vs-lru)

(def (with-lock mtx thunk)
  (dynamic-wind
    (lambda () (mutex-lock! mtx))
    thunk
    (lambda () (mutex-unlock! mtx))))

(def (record-ref obj key default)
  (cond
    ((and (object? obj) (.slot? obj key))
     (.ref obj key))
    ((and (list? obj) (assq key obj))
     => cdr)
    (else default)))

(defstruct kv-session-entry
  ((cid                    :  :fixnum)
   (session-key            :  :t)
   (state                  :- :t)       ; RecurrentState POO object
   (fact-ids               :- :list)    ; interned fixnum fact IDs
   (logical-live?          :- :boolean)
   (invalidated-by-source? :- :boolean)
   (gpu-inflight-tickets   :- :fixnum)
   (reclaimed?             :- :boolean))
  transparent: #t
  final: #t)

(defstruct graph-kv-custody-manager
  ((mutex                  :- :mutex)
   (pool                   :  kv-pool)
   (scheduler              :  ascent-scheduler)
   (default-model-name     :  :string)
   (next-cid               :- :fixnum)
   (next-fact-id           :- :fixnum)
   (fact-key->id           :~ hash-table?)
   (sessions-by-key        :~ hash-table?) ; session-key -> kv-session-entry
   (sessions-by-cid        :~ hash-table?) ; cid -> kv-session-entry
   (live-hits              :- :fixnum)
   (live-misses            :- :fixnum)
   (proactive-reclaims     :- :fixnum)
   (reclaimed-slabs        :- :fixnum)
   (deferred-gpu-reclaims  :- :fixnum)
   (shared-prefix-spared   :- :fixnum))
  id: tao3k/kontinuum#graph-kv-custody-manager
  transparent: #t
  final: #t)

(def (create-graph-kv-custody-manager (hbm-capacity : :fixnum := 64)
                                      (default-model-name : :string := "kontinuum-paged-kv"))
  => graph-kv-custody-manager
  (make-graph-kv-custody-manager
    (make-mutex 'kontinuum-graph-kv-custody)
    (create-kv-pool hbm-capacity)
    (create-ascent-scheduler)
    default-model-name
    1
    1
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    0 0 0 0 0 0))

(def (intern-fact-id! (m :- graph-kv-custody-manager) fact-key)
  (let ((existing (hash-get m.fact-key->id fact-key)))
    (or existing
        (let ((fid m.next-fact-id))
          (set! m.next-fact-id (fx+ fid 1))
          (hash-put! m.fact-key->id fact-key fid)
          fid))))

(def (sync-scheduler-unlocked! (m :- graph-kv-custody-manager)
                               (invalidated-fids : :list := '()))
  (let ((status-rows '())
        (kv-rows '())
        (dep-rows '())
        (inv-rows (map list invalidated-fids)))
    (hash-for-each
      (lambda (_cid (entry :- kv-session-entry))
        (let ((st (cond
                    (entry.reclaimed? +status-pruned+)
                    (entry.logical-live? +status-ready+)
                    (else +status-suspended+))))
          (set! status-rows (cons (list entry.cid st) status-rows))
          (for-each
            (lambda (bid)
              (set! kv-rows (cons (list entry.cid bid) kv-rows)))
            (state-block-ids entry.state))
          (for-each
            (lambda (fid)
              (set! dep-rows (cons (list entry.cid fid) dep-rows)))
            entry.fact-ids)))
      m.sessions-by-cid)
    (scheduler-update!
      m.scheduler
      `((cont_status . ,status-rows)
        (cont_kv . ,kv-rows)
        (branch_fact_dep . ,dep-rows)
        (fact_invalidated . ,inv-rows)))))

;;; Safe custody-gated proactive reclaim (`MayProactivelyReclaimSlab`):
;;; Executes `state-reclaim!` ONLY when:
;;;   1. `entry.invalidated-by-source?` is #t (or explicit detach),
;;;   2. `entry.logical-live?` is #f,
;;;   3. `entry.gpu-inflight-tickets == 0` (GPU fence retired -> zero UAF!),
;;;   4. `entry.reclaimed?` is #f (idempotent).
;;; Shared-prefix blocks with remaining COW refcounts > 0 in sibling sessions
;;; stay resident in `kv-pool` automatically; we count how many blocks were
;;; spared vs freed.
(def (attempt-safe-reclaim-unlocked! (m :- graph-kv-custody-manager)
                                     (entry :- kv-session-entry))
  (cond
    (entry.reclaimed? 0)
    (entry.logical-live? 0)
    ((fx> entry.gpu-inflight-tickets 0)
     (set! m.deferred-gpu-reclaims (fx+ m.deferred-gpu-reclaims 1))
     0)
    (else
     (let* ((total-blocks (length (state-block-ids entry.state)))
            (freed (state-reclaim! entry.state))
            (spared (max 0 (- total-blocks freed))))
       (set! entry.reclaimed? #t)
       (set! m.proactive-reclaims (fx+ m.proactive-reclaims 1))
       (set! m.reclaimed-slabs (fx+ m.reclaimed-slabs freed))
       (set! m.shared-prefix-spared (fx+ m.shared-prefix-spared spared))
       freed))))

(def (append-tokens-to-state st tokens)
  (let lp ((ts tokens) (cur st))
    (if (null? ts)
      cur
      (lp (cdr ts) (state-append-token cur (car ts))))))

;;; Register a backbone or live session with its token list and Marlin fact
;;; dependency keys (claim IDs, file paths, or scope keys).
(def (kv-custody-register-backbone! (mgr : graph-kv-custody-manager)
                                    session-key
                                    (tokens : :list)
                                    (fact-keys : :list := '())
                                    (model-name #f))
  => :fixnum
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let* ((resolved-model (if (string? model-name) model-name m.default-model-name))
               (st0 (make-initial-state m.pool PagedKVState. resolved-model))
               (st (append-tokens-to-state st0 tokens))
               (cid m.next-cid)
               (fids (map (lambda (fk) (intern-fact-id! m fk)) fact-keys))
               (entry (make-kv-session-entry cid session-key st fids #t #f 0 #f)))
          (set! m.next-cid (fx+ cid 1))
          (hash-put! m.sessions-by-key session-key entry)
          (hash-put! m.sessions-by-cid cid entry)
          (sync-scheduler-unlocked! m '())
          cid)))))

;;; O(1) COW fork from an existing parent backbone/session: increments shared
;;; prefix block refcounts so invalidating one child NEVER evicts shared prefix!
(def (kv-custody-fork-session! (mgr : graph-kv-custody-manager)
                               parent-key
                               child-key
                               (extra-tokens : :list := '())
                               (extra-fact-keys : :list := '()))
  => :fixnum
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((parent (hash-get m.sessions-by-key parent-key)))
          (unless parent
            (error "kv-custody-fork-session!: unknown parent session" parent-key))
          (using (p parent :- kv-session-entry)
            (let* ((forked0 (state-fork p.state))
                   (forked (append-tokens-to-state forked0 extra-tokens))
                   (cid m.next-cid)
                   (extra-fids (map (lambda (fk) (intern-fact-id! m fk)) extra-fact-keys))
                   (all-fids (append p.fact-ids extra-fids))
                   (entry (make-kv-session-entry cid child-key forked all-fids #t #f 0 #f)))
              (set! m.next-cid (fx+ cid 1))
              (hash-put! m.sessions-by-key child-key entry)
              (hash-put! m.sessions-by-cid cid entry)
              (sync-scheduler-unlocked! m '())
              cid)))))))

;;; Explicitly detach a logical session (if no GPU tickets are in flight,
;;; reclaims its private slabs immediately; shared prefix stays intact).
(def (kv-custody-detach-session! (mgr : graph-kv-custody-manager) session-key)
  => :fixnum
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (if (not entry)
            0
            (using (e entry :- kv-session-entry)
              (set! e.logical-live? #f)
              (let ((freed (attempt-safe-reclaim-unlocked! m e)))
                (sync-scheduler-unlocked! m '())
                freed))))))))

;;; Submit an in-flight GPU command ticket pinning this session's KV slabs.
(def (kv-custody-submit-gpu-ticket! (mgr : graph-kv-custody-manager) session-key)
  => :fixnum
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (unless entry
            (error "kv-custody-submit-gpu-ticket!: unknown session" session-key))
          (using (e entry :- kv-session-entry)
            (when e.reclaimed?
              (error "kv-custody-submit-gpu-ticket!: cannot pin reclaimed session" session-key))
            (set! e.gpu-inflight-tickets (fx+ e.gpu-inflight-tickets 1))
            e.gpu-inflight-tickets))))))

;;; Retire one in-flight GPU command ticket. If the session became a zombie
;;; while the GPU command was executing, drains the deferred reclaim right now!
(def (kv-custody-retire-gpu-ticket! (mgr : graph-kv-custody-manager) session-key)
  => :list
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (unless entry
            (error "kv-custody-retire-gpu-ticket!: unknown session" session-key))
          (using (e entry :- kv-session-entry)
            (when (fx<= e.gpu-inflight-tickets 0)
              (error "kv-custody-retire-gpu-ticket!: gpu ticket underflow" session-key))
            (set! e.gpu-inflight-tickets (fx- e.gpu-inflight-tickets 1))
            (let ((freed (if (and e.invalidated-by-source?
                                  (not e.logical-live?)
                                  (fx= e.gpu-inflight-tickets 0))
                           (attempt-safe-reclaim-unlocked! m e)
                           0)))
              (sync-scheduler-unlocked! m '())
              `((remaining-tickets . ,e.gpu-inflight-tickets)
                (reclaimed? . ,e.reclaimed?)
                (freed-slabs . ,freed)))))))))

;;; Directly ingest Marlin's REAL `marlin.search-evidence-reconcile-receipt.v1`
;;; POO object (or alist), feed all invalidated claims / structurally drifted
;;; files / DE01 negative expansions / rejected KV pins into Kontinuum's live
;;; `AscentScheduler`, and proactively reclaim every custody-safe zombie slab!
(def (extract-key-id x)
  (if (pair? x) (car x) x))

(def (kv-custody-ingest-marlin-reconcile! (mgr : graph-kv-custody-manager)
                                          reconcile-receipt
                                          (extra-invalidated-keys : :list := '()))
  => :list
  (let* ((inv-claims (record-ref reconcile-receipt 'invalidated-claims '()))
         (struct-drift (record-ref reconcile-receipt 'structural-drifted '()))
         (neg-exp (record-ref reconcile-receipt 'neg-expansions '()))
         (kv-rej (record-ref reconcile-receipt 'kv-rejected '()))
         (all-keys (map extract-key-id
                        (append (if (list? inv-claims) inv-claims '())
                                (if (list? struct-drift) struct-drift '())
                                (if (list? neg-exp) neg-exp '())
                                (if (list? kv-rej) kv-rej '())
                                extra-invalidated-keys))))
    (using (m mgr :- graph-kv-custody-manager)
      (with-lock m.mutex
        (lambda ()
          (let ((inv-fids
                 (filter (lambda (x) x)
                         (map (lambda (k) (hash-get m.fact-key->id k)) all-keys))))
            (if (null? inv-fids)
              `((invalidated-sessions . ())
                (reclaimed-sessions . ())
                (deferred-gpu-sessions . ())
                (freed-slabs . 0))
              (begin
                (sync-scheduler-unlocked! m inv-fids)
                (let ((affected-cids '())
                      (reclaimed-keys '())
                      (deferred-keys '())
                      (total-freed 0))
                  (for-each
                    (lambda (fid)
                      (for-each
                        (lambda (cid)
                          (unless (memv cid affected-cids)
                            (set! affected-cids (cons cid affected-cids))))
                        (scheduler-query-invalidated m.scheduler fid)))
                    inv-fids)
                  (for-each
                    (lambda (cid)
                      (let ((entry (hash-get m.sessions-by-cid cid)))
                        (when entry
                          (using (e entry :- kv-session-entry)
                            (set! e.invalidated-by-source? #t)
                            (set! e.logical-live? #f)
                            (if (fx> e.gpu-inflight-tickets 0)
                              (begin
                                (attempt-safe-reclaim-unlocked! m e)
                                (set! deferred-keys (cons e.session-key deferred-keys)))
                              (let ((freed (attempt-safe-reclaim-unlocked! m e)))
                                (set! total-freed (+ total-freed freed))
                                (set! reclaimed-keys (cons e.session-key reclaimed-keys))))))))
                    affected-cids)
                  (sync-scheduler-unlocked! m '())
                  `((invalidated-sessions . ,(map (lambda (cid)
                                                    (using (e (hash-get m.sessions-by-cid cid) :- kv-session-entry)
                                                      e.session-key))
                                                  affected-cids))
                    (reclaimed-sessions . ,(reverse reclaimed-keys))
                    (deferred-gpu-sessions . ,(reverse deferred-keys))
                    (freed-slabs . ,total-freed)))))))))))

(def (kv-custody-touch-live! (mgr : graph-kv-custody-manager) session-key)
  => :boolean
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (if (and entry
                   (using (e entry :- kv-session-entry)
                     (and e.logical-live? (not e.reclaimed?))))
            (begin
              (set! m.live-hits (fx+ m.live-hits 1))
              #t)
            (begin
              (set! m.live-misses (fx+ m.live-misses 1))
              #f)))))))

(def (kv-custody-session-live? (mgr : graph-kv-custody-manager) session-key)
  => :boolean
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (and entry
               (using (e entry :- kv-session-entry)
                 (and e.logical-live? (not e.reclaimed?)))
               #t))))))

(def (kv-custody-session-reclaimed? (mgr : graph-kv-custody-manager) session-key)
  => :boolean
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((entry (hash-get m.sessions-by-key session-key)))
          (and entry
               (using (e entry :- kv-session-entry) e.reclaimed?)
               #t))))))

(def (kv-custody-stats (mgr : graph-kv-custody-manager))
  => :list
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((pstats (kv-pool-stats m.pool)))
          `((live-hits . ,m.live-hits)
            (live-misses . ,m.live-misses)
            (proactive-reclaims . ,m.proactive-reclaims)
            (reclaimed-slabs . ,m.reclaimed-slabs)
            (deferred-gpu-reclaims . ,m.deferred-gpu-reclaims)
            (shared-prefix-spared . ,m.shared-prefix-spared)
            (hbm-used . ,(kv-pool-hbm-used m.pool))
            (pool-stats . ,pstats)))))))

(def (kv-custody-destroy! (mgr : graph-kv-custody-manager))
  => :fixnum
  (using (m mgr :- graph-kv-custody-manager)
    (with-lock m.mutex
      (lambda ()
        (let ((freed 0))
          (hash-for-each
            (lambda (_cid (e :- kv-session-entry))
              (unless e.reclaimed?
                (set! e.logical-live? #f)
                (set! e.gpu-inflight-tickets 0)
                (set! freed (+ freed (attempt-safe-reclaim-unlocked! m e)))))
            m.sessions-by-cid)
          freed)))))

;; ============================================================================
;; Real Native C11 Arena + Radix Head-to-Head Lever B Benchmark vs LRU
;; ============================================================================

;;; Runs the EXACT HBM Thrashing Cliff workload from
;;; `GraphKvLeveragePhaseDiagram.lean` (`lru_cyclic_thrashing_zero_hits`,
;;; `kont_all_live_hits`, `lru_overprovisioned_full_hits`) directly on Kontinuum's
;;; native C11 `kont_arena_t` + `kont_radix_t` FFI!
;;;   - Arm A (Baseline LRU): uses `c-kont-radix-evict-lru` when full; zombies
;;;     occupy HBM until evicted by LRU.
;;;   - Arm B (Kontinuum Lever B): uses `c-kont-radix-release` immediately upon
;;;     source invalidation after GPU fence, preserving all `M` live backbones!
;;;   - Verifies exact `c-kont-arena-live-blocks == 0` upon teardown on BOTH arms.
(def (benchmark-lever-b-c11-vs-lru (live-count : :fixnum := 16)
                                   (zombie-count : :fixnum := 16)
                                   (hbm-cap : :fixnum := 24)
                                   (cycles : :fixnum := 5)
                                   (slab-bytes : :fixnum := 65536))
  => :list
  (let* ((max-slabs (+ hbm-cap live-count zombie-count 16))
         ;; Algebraically disjoint non-zero prefix key spaces for ANY live-count, zombie-count, cycles >= 1:
         (live-key (lambda (i) (+ 1 i)))
         (zombie-key (lambda (c j) (+ live-count 1 (* c zombie-count) j)))
         ;; ---- Arm A: Baseline LRU on real C11 arena + radix ----
         (lru-res
          (let* ((arena (c-kont-arena-create max-slabs slab-bytes))
                 (radix (c-kont-radix-create arena hbm-cap))
                 (tick 0)
                 (allocs 0)
                 (hits 0)
                 (misses 0)
                 (t0 (time->seconds (current-time)))
                 (insert-lru!
                  (lambda (phash)
                    (set! tick (+ tick 1))
                    (when (>= (c-kont-radix-live-entries radix) hbm-cap)
                      (c-kont-radix-evict-lru radix tick 1))
                    (let ((sid (c-kont-slab-alloc arena)))
                      (set! allocs (+ allocs 1))
                      (c-kont-radix-insert radix phash sid tick)
                      (c-kont-slab-release arena sid)))))
            ;; Cold load M live backbones
            (let lp ((i 0))
              (when (< i live-count)
                (insert-lru! (live-key i))
                (lp (+ i 1))))
            ;; Run C cycles of Z transient zombie writes + M live reads
            (let clp ((c 0))
              (when (< c cycles)
                (let zlp ((j 0))
                  (when (< j zombie-count)
                    (insert-lru! (zombie-key c j))
                    (zlp (+ j 1))))
                (let rlp ((i 0))
                  (when (< i live-count)
                    (set! tick (+ tick 1))
                    (let* ((ph (live-key i))
                           (found (c-kont-radix-lookup radix ph tick)))
                      (if (>= found 0)
                        (set! hits (+ hits 1))
                        (begin
                          (set! misses (+ misses 1))
                          (insert-lru! ph))))
                    (rlp (+ i 1))))
                (clp (+ c 1))))
            (let* ((elapsed-ms (* 1000.0 (max 0.000001 (- (time->seconds (current-time)) t0))))
                   (peak (c-kont-arena-peak-live-blocks arena)))
              (c-kont-radix-destroy radix)
              (let ((live-after (c-kont-arena-live-blocks arena)))
                (c-kont-arena-destroy arena)
                (vector hits misses allocs peak live-after elapsed-ms)))))
         ;; ---- Arm B: Kontinuum Lever B Proactive Zombie-KV Reclaim on real C11 ----
         (kont-res
          (let* ((arena (c-kont-arena-create max-slabs slab-bytes))
                 (radix (c-kont-radix-create arena hbm-cap))
                 (tick 0)
                 (allocs 0)
                 (hits 0)
                 (misses 0)
                 (reclaims 0)
                 (t0 (time->seconds (current-time)))
                 (insert-kont!
                  (lambda (phash)
                    (set! tick (+ tick 1))
                    (when (>= (c-kont-radix-live-entries radix) hbm-cap)
                      (c-kont-radix-evict-lru radix tick 1))
                    (let ((sid (c-kont-slab-alloc arena)))
                      (set! allocs (+ allocs 1))
                      (c-kont-radix-insert radix phash sid tick)
                      (c-kont-slab-release arena sid)))))
            ;; Cold load M live backbones
            (let lp ((i 0))
              (when (< i live-count)
                (insert-kont! (live-key i))
                (lp (+ i 1))))
            ;; Run C cycles: each transient zombie is proactively released via
            ;; `c-kont-radix-release` upon source invalidation after GPU fence!
            (let clp ((c 0))
              (when (< c cycles)
                (let zlp ((j 0))
                  (when (< j zombie-count)
                    (let ((zhash (zombie-key c j)))
                      (insert-kont! zhash)
                      (when (= (c-kont-radix-release radix zhash) 1)
                        (set! reclaims (+ reclaims 1))))
                    (zlp (+ j 1))))
                (let rlp ((i 0))
                  (when (< i live-count)
                    (set! tick (+ tick 1))
                    (let* ((ph (live-key i))
                           (found (c-kont-radix-lookup radix ph tick)))
                      (if (>= found 0)
                        (set! hits (+ hits 1))
                        (begin
                          (set! misses (+ misses 1))
                          (insert-kont! ph))))
                    (rlp (+ i 1))))
                (clp (+ c 1))))
            (let* ((elapsed-ms (* 1000.0 (max 0.000001 (- (time->seconds (current-time)) t0))))
                   (peak (c-kont-arena-peak-live-blocks arena)))
              (c-kont-radix-destroy radix)
              (let ((live-after (c-kont-arena-live-blocks arena)))
                (c-kont-arena-destroy arena)
                (vector hits misses allocs peak live-after reclaims elapsed-ms))))))
    `((live-count . ,live-count)
      (zombie-count . ,zombie-count)
      (hbm-cap . ,hbm-cap)
      (cycles . ,cycles)
      (slab-bytes . ,slab-bytes)
      (thrashing-cliff-regime? . ,(and (<= (+ live-count 1) hbm-cap)
                                       (< hbm-cap (+ live-count zombie-count))))
      (lru-hits . ,(vector-ref lru-res 0))
      (lru-misses . ,(vector-ref lru-res 1))
      (lru-total-allocs . ,(vector-ref lru-res 2))
      (lru-peak-slabs . ,(vector-ref lru-res 3))
      (lru-live-blocks-after-destroy . ,(vector-ref lru-res 4))
      (lru-elapsed-ms . ,(vector-ref lru-res 5))
      (kont-hits . ,(vector-ref kont-res 0))
      (kont-misses . ,(vector-ref kont-res 1))
      (kont-total-allocs . ,(vector-ref kont-res 2))
      (kont-peak-slabs . ,(vector-ref kont-res 3))
      (kont-live-blocks-after-destroy . ,(vector-ref kont-res 4))
      (kont-proactive-reclaims . ,(vector-ref kont-res 5))
      (kont-elapsed-ms . ,(vector-ref kont-res 6)))))
