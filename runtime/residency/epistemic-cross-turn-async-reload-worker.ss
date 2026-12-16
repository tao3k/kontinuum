;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-cross-turn-async-reload-worker
;;;
;;; Constitutional Law 29 — GPU-Zero Async `KONTSLB1` Cold-Reload Lookahead Worker,
;;; Scan-Resistant Protected/Probationary Bounded Host-RAM Promotion, & Cross-Turn
;;; Global Longest-Prefix Discovery (`K..1`) Core (`CT-1a..1d`).

(import :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        (only-in :tao3k/kontinuum/std/lease/host-uma-process-lease
                 host-uma-bg-reload-pressure-safe?)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-cross-turn-prefix-reload-policy
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss"
        "epistemic-multi-stratum-composition-closure.ss"
        "epistemic-radix-batch-tenant-closure.ss"
        "epistemic-async-spill-radix-closure.ss"
        "epistemic-topology-kv-tiered-eviction-closure.ss")

(export
  (struct-out cross-turn-host-entry-meta)
  (struct-out async-cold-reload-job)
  (struct-out async-cold-reload-ready)
  (struct-out cross-turn-prefix-reload-hub)
  cross-turn-reload-worker-fault-count
  reset-cross-turn-reload-worker-fault-count!
  cross-turn-sync-reload-tenant-fence!
  cross-turn-tenant-meta-table
  cross-turn-mark-disk-committed!
  cross-turn-clear-tenant-disk-committed!
  cross-turn-touch-meta!
  cross-turn-tenant-host-bytes
  cross-turn-pair-key-member?
  unified-pipeline-create-cross-turn-reload-hub
  unified-pipeline-cross-turn-register-tenant!
  unified-pipeline-cross-turn-promote-bounded!
  unified-pipeline-cross-turn-enqueue-async-reload!
  unified-pipeline-cross-turn-await-reloads!
  unified-pipeline-cross-turn-drain-ready-reloads!
  unified-pipeline-cross-turn-discover-and-inject-prefix!)

;; ============================================================================
;; 1. Accounted Atomic Worker Fault Telemetry & Hub Records (ZERO raw `box`)
;; ============================================================================

(def +cross-turn-reload-worker-faults+ (make-atomic-fxbox 0))

(def (cross-turn-reload-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +cross-turn-reload-worker-faults+ (memory-order acquire)))

(def (reset-cross-turn-reload-worker-fault-count!) => :void
  (atomic-fxbox-swap! +cross-turn-reload-worker-faults+ 0 (memory-order acquire-release))
  (void))

(defstruct cross-turn-host-entry-meta
  ((last-access-seq  : :fixnum)
   (reuse-count      : :fixnum)
   (non-leaf-parent? : :boolean)
   (from-bg-reload?  : :boolean))
  transparent: #t final: #t)

(defstruct async-cold-reload-job
  ((fence            : async-cold-reload-fence-spec)
   (kport            : :t)
   (slab-key         : :t)
   (gpu-handles-held : :fixnum)
   (spec-gpu-bytes   : :integer)
   (policy           : :t))
  transparent: #t final: #t)

(defstruct async-cold-reload-ready
  ((tenant-id     : :string)
   (cone-id       : :string)
   (ordered-ids   : :list)
   (epoch         : :fixnum)
   (tokens-sha256 : :string)
   (payload       : :u8vector)
   (host-bytes    : :integer))
  transparent: #t final: #t)

(defstruct cross-turn-prefix-reload-hub
  ((tiered-hub             : tiered-host-eviction-hub)
   (max-inflight-reload-b  : :integer)
   (meta-by-tenant         : :t)
   (disk-commit-by-tenant  : :t)
   (access-clock           : :fixnum)
   (tenant-fence-box       : :t)
   (pending-reloads-box    : :t)
   (ready-reloads-box      : :t)
   (inflight-keys-box      : :t)
   (worker-state-box       : :t)
   (worker-thread-box      : :t)
   (enqueued-reloads-box   : :t)
   (committed-reloads-box  : :t)
   (cancelled-dred-box     : :t)
   (cancelled-epoch-box    : :t)
   (cancelled-other-box    : :t)
   (inflight-reloads-box   : :t)
   (inflight-bytes-box     : :t)
   (bg-reload-us-box       : :t)
   (cross-turn-prefix-hits : :fixnum)
   (longer-than-intra-hits : :fixnum)
   (bg-reload-hits         : :fixnum)
   (probationary-evicts    : :fixnum)
   (protected-evicts       : :fixnum)
   (sync-cold-reloads      : :fixnum)
   (sync-cold-reload-bytes : :integer)
   (reload-fence-rejects   : :fixnum))
  transparent: #t final: #t)

;; ============================================================================
;; 2. Lock-Free Atomic Primitives & Per-Tenant Metadata Helpers
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(def (%alist-upsert-str (xs : :list) (k : :string) v) => :list
  (let lp ((r xs) (acc '()) (found? #f))
    (cond
      ((null? r) (reverse (if found? acc (cons (cons k v) acc))))
      ((string=? (caar r) k) (lp (cdr r) (cons (cons k v) acc) #t))
      (else (lp (cdr r) (cons (car r) acc) found?)))))

(def (%alist-ref-str (xs : :list) (k : :string))
  (let lp ((r xs))
    (cond ((null? r) #f)
          ((string=? (caar r) k) (cdar r))
          (else (lp (cdr r))))))

(def (cross-turn-pair-key-member? (tid : :string) (cid : :string) (xs : :list)) => :boolean
  (let lp ((r xs))
    (cond ((null? r) #f)
          ((and (string=? (caar r) tid) (string=? (cdar r) cid)) #t)
          (else (lp (cdr r))))))

(def (%pair-key-remove (tid : :string) (cid : :string) (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (cond ((null? r) (reverse acc))
          ((and (string=? (caar r) tid) (string=? (cdar r) cid)) (lp (cdr r) acc))
          (else (lp (cdr r) (cons (car r) acc))))))

(def (%atomic-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (cross-turn-sync-reload-tenant-fence!
       (chub : cross-turn-prefix-reload-hub) (tid : :string)
       (epoch : :fixnum) (defeated-ids : :list)) => :void
  (let ((def-copy (append defeated-ids '())))
    (%atomic-cas-update!
      (cross-turn-prefix-reload-hub-tenant-fence-box chub)
      (lambda (al) (%alist-upsert-str al tid (cons epoch def-copy)))))
  (void))

(def (%join-reload-worker-quiet! th) => :void
  (when th
    (with-catch
      (lambda (_exn)
        (atomic-fxbox-fetch-add! +cross-turn-reload-worker-faults+ 1 (memory-order acquire-release))
        (void))
      (lambda () (host-thread-join! th) (void)))))

(def (%concat-cone-tokens (ws : three-tier-disk-uma-workspace) (ordered-ids : :list)) => :list
  (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws)))
    (let lp ((r ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
      (if (null? r) acc
        (lp (cdr r) (append acc (hash-ref etht (:- (car r) :string) '())))))))

(def (%next-access-seq! (chub : cross-turn-prefix-reload-hub)) => :fixnum
  (let ((n (fx+ (cross-turn-prefix-reload-hub-access-clock chub) 1)))
    (set! (cross-turn-prefix-reload-hub-access-clock chub) n)
    n))

(def (cross-turn-tenant-meta-table (chub : cross-turn-prefix-reload-hub) (tid : :string))
  (let ((outer (cross-turn-prefix-reload-hub-meta-by-tenant chub)))
    (or (hash-get outer tid)
        (let ((inner (make-hash-table))) (hash-put! outer tid inner) inner))))

(def (%tenant-disk-commit-table (chub : cross-turn-prefix-reload-hub) (tid : :string))
  (let ((outer (cross-turn-prefix-reload-hub-disk-commit-by-tenant chub)))
    (or (hash-get outer tid)
        (let ((inner (make-hash-table))) (hash-put! outer tid inner) inner))))

(def (cross-turn-mark-disk-committed! (chub : cross-turn-prefix-reload-hub) (tid : :string) (cid : :string)) => :void
  (hash-put! (%tenant-disk-commit-table chub tid) cid #t)
  (void))

(def (cross-turn-clear-tenant-disk-committed! (chub : cross-turn-prefix-reload-hub) (tid : :string)) => :void
  (hash-put! (cross-turn-prefix-reload-hub-disk-commit-by-tenant chub) tid (make-hash-table))
  (void))

(def (cross-turn-touch-meta!
       (chub : cross-turn-prefix-reload-hub) (tid : :string) (cid : :string)
       bump-reuse?: (bump? : :boolean := #f)
       mark-non-leaf?: (nl? : :boolean := #f)
       from-bg-reload?: (bg? : :boolean := #f)) => cross-turn-host-entry-meta
  (let* ((mt   (cross-turn-tenant-meta-table chub tid))
         (prev (hash-get mt cid))
         (seq  (%next-access-seq! chub))
         (nxt  (if (cross-turn-host-entry-meta? prev)
                 (let ((pm (:- prev cross-turn-host-entry-meta)))
                   (make-cross-turn-host-entry-meta
                     seq
                     (if bump? (fx+ (cross-turn-host-entry-meta-reuse-count pm) 1)
                               (cross-turn-host-entry-meta-reuse-count pm))
                     (or nl? (cross-turn-host-entry-meta-non-leaf-parent? pm))
                     (or bg? (cross-turn-host-entry-meta-from-bg-reload? pm))))
                 (make-cross-turn-host-entry-meta seq (if bump? 2 1) nl? bg?))))
    (hash-put! mt cid nxt)
    nxt))

(def (cross-turn-tenant-host-bytes (chub : cross-turn-prefix-reload-hub) (tid : :string)) => :integer
  (let* ((bhub  (async-spill-radix-hub-base-hub
                  (tiered-host-eviction-hub-async-hub
                    (cross-turn-prefix-reload-hub-tiered-hub chub))))
         (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
         (tot   0))
    (when inner
      (hash-for-each
        (lambda (_k v)
          (set! tot (+ tot (tenant-radix-host-prefix-entry-host-bytes
                             (:- v tenant-radix-host-prefix-entry)))))
        inner))
    tot))

(def (%record-peak! (chub : cross-turn-prefix-reload-hub) (tid : :string)) => :integer
  (let* ((thub (cross-turn-prefix-reload-hub-tiered-hub chub))
         (cur  (cross-turn-tenant-host-bytes chub tid))
         (pkht (tiered-host-eviction-hub-peak-host-bytes-by-ten thub))
         (prev (hash-ref pkht tid 0)))
    (when (> cur prev) (hash-put! pkht tid cur))
    cur))

;; ============================================================================
;; 3. GPU-Zero Background Async Cold-Reload Worker (`CT-1b`)
;; ============================================================================

(def (%check-reload-job-fence
       (chub : cross-turn-prefix-reload-hub) (job : async-cold-reload-job)
       (actual-tsha : :string)) => async-cold-reload-verdict
  (let* ((f    (async-cold-reload-job-fence job))
         (tid  (async-cold-reload-fence-spec-tenant-id f))
         (al   (atomic-box-ref (cross-turn-prefix-reload-hub-tenant-fence-box chub) (memory-order acquire)))
         (pair (%alist-ref-str al tid)))
    (if (not (pair? pair))
      (make-async-cold-reload-verdict #f 'reject-cross-tenant-reload-bleed)
      (async-cold-reload-evaluate-fence
        (async-cold-reload-job-policy job) f tid
        (:- (car pair) :fixnum) (:- (cdr pair) :list) actual-tsha
        (async-cold-reload-job-gpu-handles-held job)
        (async-cold-reload-job-spec-gpu-bytes job)))))

(def (%record-reload-cancel!
       (chub : cross-turn-prefix-reload-hub) (verdict : async-cold-reload-verdict)) => :void
  (let ((rsn (async-cold-reload-verdict-reason verdict)))
    (cond
      ((eq? rsn 'reject-dred-defeated-async-reload)
       (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-cancelled-dred-box chub) 1 (memory-order acquire-release)))
      ((eq? rsn 'reject-stale-epoch-async-reload)
       (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-cancelled-epoch-box chub) 1 (memory-order acquire-release)))
      (else
       (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-cancelled-other-box chub) 1 (memory-order acquire-release)))))
  (void))

(def (%run-one-async-reload-job!
       (chub : cross-turn-prefix-reload-hub) (job : async-cold-reload-job)) => :void
  (let* ((t0    (%now-ms))
         (f     (async-cold-reload-job-fence job))
         (tid   (async-cold-reload-fence-spec-tenant-id f))
         (cid   (async-cold-reload-fence-spec-cone-id f))
         (tsha  (async-cold-reload-fence-spec-expected-tokens-sha256 f))
         (sz    (async-cold-reload-fence-spec-host-bytes f))
         (kport (async-cold-reload-job-kport job))
         (skey  (async-cold-reload-job-slab-key job))
         (pre-v (%check-reload-job-fence chub job tsha)))
    (if (not (async-cold-reload-verdict-commit-allowed? pre-v))
      (%record-reload-cancel! chub pre-v)
      (let ((raw (and kport ((.@ kport get-slab) skey))))
        (if (not (u8vector? raw))
          (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-cancelled-other-box chub) 1 (memory-order acquire-release))
          (let ((post-v (%check-reload-job-fence chub job tsha)))
            (if (not (async-cold-reload-verdict-commit-allowed? post-v))
              (%record-reload-cancel! chub post-v)
              (let ((ready (make-async-cold-reload-ready
                             tid cid (async-cold-reload-fence-spec-ordered-ids f)
                             (async-cold-reload-fence-spec-expected-epoch f)
                             tsha (:- raw :u8vector) (u8vector-length (:- raw :u8vector)))))
                (%atomic-cas-update!
                  (cross-turn-prefix-reload-hub-ready-reloads-box chub)
                  (lambda (xs) (cons ready xs)))
                (atomic-fxbox-fetch-add!
                  (cross-turn-prefix-reload-hub-committed-reloads-box chub) 1
                  (memory-order acquire-release))))))))
    (let ((us (inexact->exact (round (fl* 1000.0 (flmax 0.0 (fl- (%now-ms) t0)))))))
      (%atomic-cas-update!
        (cross-turn-prefix-reload-hub-inflight-keys-box chub)
        (lambda (xs) (%pair-key-remove tid cid xs)))
      (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-bg-reload-us-box chub) us (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-inflight-bytes-box chub) (fx- 0 sz) (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-inflight-reloads-box chub) -1 (memory-order acquire-release))))
  (void))

(def (%wake-async-reload-worker! (chub : cross-turn-prefix-reload-hub)) => :void
  (let ((st-box (cross-turn-prefix-reload-hub-worker-state-box chub))
        (th-box (cross-turn-prefix-reload-hub-worker-thread-box chub))
        (pq-box (cross-turn-prefix-reload-hub-pending-reloads-box chub)))
    (when (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle)
      (let ((prev (atomic-box-swap! th-box #f (memory-order acquire-release))))
        (when prev (%join-reload-worker-quiet! prev)))
      (let ((th (host-thread-spawn/name
                  'ics-async-kontslb-gpu-zero-reload
                  (lambda ()
                    (with-catch
                      (lambda (_exn)
                        (atomic-fxbox-fetch-add! +cross-turn-reload-worker-faults+ 1 (memory-order acquire-release))
                        (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                        (void))
                      (lambda ()
                        (let drain-loop ()
                          (let ((batch (reverse (atomic-box-swap! pq-box '() (memory-order acquire-release)))))
                            (if (pair? batch)
                              (begin
                                (for-each (lambda (jb) (%run-one-async-reload-job! chub jb)) batch)
                                (drain-loop))
                              (begin
                                (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                                (when (and (pair? (atomic-box-ref pq-box (memory-order acquire)))
                                           (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle))
                                  (drain-loop))))))))))))
        (atomic-box-swap! th-box th (memory-order acquire-release)))))
  (void))

;; ============================================================================
;; 4. Hub Creation, Scan-Resistant Promotion, Async Reload & K..1 Discovery
;; ============================================================================

(def (unified-pipeline-create-cross-turn-reload-hub
       max-host-radix-bytes-per-tenant: (max-host : :integer := +tiered-host-default-max-radix-bytes+)
       max-inflight-host-bytes:         (max-inf  : :integer := +async-spill-default-max-inflight-host-bytes+)
       max-inflight-reload-bytes:       (max-rel  : :integer := +cross-turn-default-max-inflight-reload-bytes+))
  => cross-turn-prefix-reload-hub
  (let ((thub (unified-pipeline-create-tiered-host-eviction-hub
                max-host-radix-bytes-per-tenant: max-host
                max-inflight-host-bytes: max-inf)))
    (make-cross-turn-prefix-reload-hub
      thub max-rel (make-hash-table) (make-hash-table) 0
      (make-atomic-box '()) (make-atomic-box '()) (make-atomic-box '()) (make-atomic-box '())
      (make-atomic-box 'idle) (make-atomic-box #f)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      0 0 0 0 0 0 0 0)))

(def (unified-pipeline-cross-turn-register-tenant!
       (chub : cross-turn-prefix-reload-hub) (pipe : epistemic-unified-pipeline)
       (tenant-id : :string) (spine-text : :string) (entity-entries : :list)
       stratum-ranks:          (rank-alist : :list := '())
       stratum-offsets:        (offset-alist : :list := '())
       total-corpus-tokens:    (corpus-toks : :integer := 0)
       kv-slab-port:           (kport : :t := #f)
       model-digest:           (mdig : :string := "model-default")
       kv-dtype:               (kdt : :string := "f16")
       graph-epoch:            (gep : :fixnum := 1)
       max-uma-bytes:          (max-uma : :integer := 536870912)
       max-prefetch-host-bytes: (max-ph : :integer := 536870912)
       direct-live-zero-dup?:  (dl? : :boolean := #t)
       retain-tier1-snapshot?: (ret? : :boolean := #f)
       write-through-disk?:    (wt? : :boolean := #t)
       policy:                 (policy : :t := CrossTurnPrefixReloadPolicy.))
  => multi-stratum-composition-workspace
  (hash-put! (cross-turn-prefix-reload-hub-meta-by-tenant chub) tenant-id (make-hash-table))
  (hash-put! (cross-turn-prefix-reload-hub-disk-commit-by-tenant chub) tenant-id (make-hash-table))
  (cross-turn-sync-reload-tenant-fence! chub tenant-id gep '())
  (unified-pipeline-tiered-host-register-tenant!
    (cross-turn-prefix-reload-hub-tiered-hub chub) pipe tenant-id spine-text entity-entries
    stratum-ranks: rank-alist stratum-offsets: offset-alist
    total-corpus-tokens: corpus-toks kv-slab-port: kport
    model-digest: mdig kv-dtype: kdt graph-epoch: gep
    max-uma-bytes: max-uma max-prefetch-host-bytes: max-ph
    direct-live-zero-dup?: dl? retain-tier1-snapshot?: ret?
    write-through-disk?: wt? policy: policy))

(def (%collect-scan-resistant-candidates
       (chub : cross-turn-prefix-reload-hub) (pinned-cone-ids : :list)) => :list
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (outer (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub))
         (acc   '()))
    (hash-for-each
      (lambda (tid inner)
        (let* ((mws   (hash-get ws-ht tid))
               (ws    (and (multi-stratum-composition-workspace? mws)
                           (causal-fanout-workspace-base-ws
                             (multi-stratum-composition-workspace-fanout-ws
                               (:- mws multi-stratum-composition-workspace)))))
               (kport (and ws (three-tier-disk-uma-workspace-kv-slab-port ws)))
               (mt    (cross-turn-tenant-meta-table chub tid))
               (dct   (%tenant-disk-commit-table chub tid))
               (ahub  (tiered-host-eviction-hub-async-hub thub))
               (inf0? (fx= (atomic-fxbox-ref (async-spill-radix-hub-inflight-count-box ahub) (memory-order acquire)) 0)))
          (hash-for-each
            (lambda (cid ent)
              (let* ((e    (:- ent tenant-radix-host-prefix-entry))
                     (meta (hash-get mt cid))
                     (seq  (if (cross-turn-host-entry-meta? meta)
                             (cross-turn-host-entry-meta-last-access-seq (:- meta cross-turn-host-entry-meta)) 0))
                     (rcnt (if (cross-turn-host-entry-meta? meta)
                             (cross-turn-host-entry-meta-reuse-count (:- meta cross-turn-host-entry-meta)) 1))
                     (nl?  (if (cross-turn-host-entry-meta? meta)
                             (cross-turn-host-entry-meta-non-leaf-parent? (:- meta cross-turn-host-entry-meta)) #f))
                     (pin? (and (member cid pinned-cone-ids) #t))
                     (eff-seq (if pin? (fx+ (cross-turn-prefix-reload-hub-access-clock chub) 1000000) seq))
                     (on-d (cond
                             ((hash-get dct cid) #t)
                             ((and ws kport inf0?
                                   (u8vector?
                                     ((.@ kport get-slab)
                                      (three-tier-workspace-make-slab-key
                                        ws cid (tenant-radix-host-prefix-entry-tokens-sha256 e)))))
                              (hash-put! dct cid #t)
                              #t)
                             (else #f))))
                (set! acc
                  (cons (make-scan-resistant-eviction-candidate
                          tid cid (tenant-radix-host-prefix-entry-host-bytes e)
                          eff-seq rcnt (or nl? pin?) on-d)
                        acc))))
            inner)))
      outer)
    acc))

(def (unified-pipeline-cross-turn-promote-bounded!
       (chub : cross-turn-prefix-reload-hub) (ws : three-tier-disk-uma-workspace)
       (cone-id : :string) (ordered-ids : :list) (tsha : :string) (raw : :u8vector)
       non-leaf-parent?: (nl? : :boolean := #f)
       from-bg-reload?:  (bg? : :boolean := #f)
       pinned-cone-ids:  (pinned : :list := '())
       policy:           (policy : :t := CrossTurnPrefixReloadPolicy.)) => :boolean
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (ahub  (tiered-host-eviction-hub-async-hub thub))
         (bhub  (async-spill-radix-hub-base-hub ahub))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (cap   (tiered-host-eviction-hub-max-host-bytes-per-ten thub))
         (sz    (u8vector-length raw)))
    (let attempt ((flushed? #f))
      (let* ((cands (%collect-scan-resistant-candidates chub pinned))
             (plan  (scan-resistant-plan-eviction policy tid cone-id sz cap cands)))
        (cond
          ((and (not flushed?)
                (or (and (not (scan-resistant-eviction-plan-admitted? plan))
                         (scan-resistant-eviction-plan-needs-spill-flush? plan))
                    (and (scan-resistant-eviction-plan-admitted? plan)
                         (fx> (scan-resistant-eviction-plan-protected-evicted plan) 0)
                         (fx> (atomic-fxbox-ref (async-spill-radix-hub-inflight-count-box ahub) (memory-order acquire)) 0))))
           (unified-pipeline-async-radix-flush-spills! ahub)
           (let ((inner-f (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid)))
             (when inner-f
               (hash-for-each (lambda (k _e) (cross-turn-mark-disk-committed! chub tid k)) inner-f)))
           (set! (tiered-host-eviction-hub-spill-flushes-for-evict thub)
             (fx+ (tiered-host-eviction-hub-spill-flushes-for-evict thub) 1))
           (attempt #t))
          ((not (scan-resistant-eviction-plan-admitted? plan)) #f)
          (else
           (let* ((inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
                  (mt    (cross-turn-tenant-meta-table chub tid))
                  (mws   (hash-get ws-ht tid))
                  (vics  (scan-resistant-eviction-plan-victim-cone-ids plan)))
             (when (pair? vics)
               (when inner
                 (for-each
                   (lambda (vcid)
                     (when (hash-get inner vcid)
                       (hash-remove! inner vcid)
                       (hash-remove! mt vcid)
                       (set! (tiered-host-eviction-hub-host-evictions-total thub)
                         (fx+ (tiered-host-eviction-hub-host-evictions-total thub) 1))))
                   vics))
               (set! (cross-turn-prefix-reload-hub-probationary-evicts chub)
                 (fx+ (cross-turn-prefix-reload-hub-probationary-evicts chub)
                      (scan-resistant-eviction-plan-probationary-evicted plan)))
               (set! (cross-turn-prefix-reload-hub-protected-evicts chub)
                 (fx+ (cross-turn-prefix-reload-hub-protected-evicts chub)
                      (scan-resistant-eviction-plan-protected-evicted plan)))
               (when (multi-stratum-composition-workspace? mws)
                 (let ((fw (multi-stratum-composition-workspace-fanout-ws
                             (:- mws multi-stratum-composition-workspace))))
                   (fanout-pool-evict-ids! (causal-fanout-workspace-pool-box fw) vics)))))
           (let ((ok? (unified-pipeline-radix-hub-store-host-prefix! bhub ws cone-id ordered-ids tsha raw)))
             (when ok?
               (cross-turn-touch-meta! chub tid cone-id mark-non-leaf?: nl? from-bg-reload?: bg?)
               (%record-peak! chub tid))
             ok?)))))))

(def (unified-pipeline-cross-turn-enqueue-async-reload!
       (chub : cross-turn-prefix-reload-hub) (tenant-id : :string) (ordered-ids : :list)
       gpu-handles-held: (gpu-h : :fixnum := 0)
       spec-gpu-bytes:   (spec-g : :integer := 0)
       expected-epoch:   (exp-ep-opt : :t := #f)
       policy:           (policy : :t := CrossTurnPrefixReloadPolicy.)) => :boolean
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (mws   (hash-get (multi-tenant-radix-hub-tenants-by-id bhub) tenant-id)))
    (if (or (not (multi-stratum-composition-workspace? mws)) (null? ordered-ids))
      (begin
        (set! (cross-turn-prefix-reload-hub-reload-fence-rejects chub)
          (fx+ (cross-turn-prefix-reload-hub-reload-fence-rejects chub) 1))
        #f)
      (let* ((mw    (:- mws multi-stratum-composition-workspace))
             (ws    (causal-fanout-workspace-base-ws (multi-stratum-composition-workspace-fanout-ws mw)))
             (kport (three-tier-disk-uma-workspace-kv-slab-port ws))
             (ep    (if (fixnum? exp-ep-opt) (:- exp-ep-opt :fixnum)
                        (three-tier-disk-uma-workspace-graph-epoch ws)))
             (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
             (cid   (multi-stratum-cone-id-for-ids policy ordered-ids))
             (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tenant-id)))
        (cond
          ((not kport) #f)
          ;; `UM-1c` / `[RED-NEG-UM-7]`: Defer background Host-RAM reload if macOS
          ;; kernel pressure >= warn or swapout > 0 or below WindowServer reserve!
          ((not (host-uma-bg-reload-pressure-safe?)) #f)
          ((and inner (hash-get inner cid)) #f)
          ((cross-turn-pair-key-member?
             tenant-id cid
             (atomic-box-ref (cross-turn-prefix-reload-hub-inflight-keys-box chub) (memory-order acquire)))
           #t)
          (else
           (let* ((ctoks (%concat-cone-tokens ws ordered-ids))
                  (tsha  (ics-anchor-tokens-sha256-hex ctoks))
                  (skey  (three-tier-workspace-make-slab-key ws cid tsha))
                  (fence (make-async-cold-reload-fence-spec tenant-id cid ordered-ids ep tsha 1))
                  (verd  (async-cold-reload-evaluate-fence
                           policy fence tenant-id
                           (three-tier-disk-uma-workspace-graph-epoch ws)
                           defs tsha gpu-h spec-g)))
             (if (not (async-cold-reload-verdict-commit-allowed? verd))
               (begin
                 (set! (cross-turn-prefix-reload-hub-reload-fence-rejects chub)
                   (fx+ (cross-turn-prefix-reload-hub-reload-fence-rejects chub) 1))
                 (%record-reload-cancel! chub verd)
                 #f)
               (let ((job (make-async-cold-reload-job fence kport skey gpu-h spec-g policy)))
                 (cross-turn-sync-reload-tenant-fence!
                   chub tenant-id (three-tier-disk-uma-workspace-graph-epoch ws) defs)
                 (%atomic-cas-update!
                   (cross-turn-prefix-reload-hub-inflight-keys-box chub)
                   (lambda (xs) (cons (cons tenant-id cid) xs)))
                 (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-enqueued-reloads-box chub) 1 (memory-order acquire-release))
                 (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-inflight-reloads-box chub) 1 (memory-order acquire-release))
                 (atomic-fxbox-fetch-add! (cross-turn-prefix-reload-hub-inflight-bytes-box chub) 1 (memory-order acquire-release))
                 (%atomic-cas-update!
                   (cross-turn-prefix-reload-hub-pending-reloads-box chub)
                   (lambda (xs) (cons job xs)))
                 (%wake-async-reload-worker! chub)
                 #t)))))))))

(def (unified-pipeline-cross-turn-await-reloads! (chub : cross-turn-prefix-reload-hub)) => :fixnum
  (let drain ()
    (let ((th (atomic-box-swap! (cross-turn-prefix-reload-hub-worker-thread-box chub) #f (memory-order acquire-release))))
      (when th (%join-reload-worker-quiet! th)))
    (when (pair? (atomic-box-ref (cross-turn-prefix-reload-hub-pending-reloads-box chub) (memory-order acquire)))
      (%wake-async-reload-worker! chub)
      (drain)))
  (atomic-fxbox-ref (cross-turn-prefix-reload-hub-committed-reloads-box chub) (memory-order acquire)))

(def (unified-pipeline-cross-turn-drain-ready-reloads!
       (chub : cross-turn-prefix-reload-hub)
       pinned-cone-ids: (pinned : :list := '())
       only-for-keys:   (filter-keys : :t := #f)
       policy:          (policy : :t := CrossTurnPrefixReloadPolicy.)) => :fixnum
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (items (reverse (atomic-box-swap!
                           (cross-turn-prefix-reload-hub-ready-reloads-box chub)
                           '() (memory-order acquire-release))))
         (keep  '())
         (admitted 0))
    (for-each
      (lambda (it-raw)
        (let* ((it  (:- it-raw async-cold-reload-ready))
               (tid (async-cold-reload-ready-tenant-id it))
               (cid (async-cold-reload-ready-cone-id it)))
          (if (and (list? filter-keys)
                   (not (cross-turn-pair-key-member? tid cid (:- filter-keys :list))))
            (set! keep (cons it keep))
            (let ((mws (hash-get ws-ht tid)))
              (when (multi-stratum-composition-workspace? mws)
                (let* ((ws   (causal-fanout-workspace-base-ws
                               (multi-stratum-composition-workspace-fanout-ws
                                 (:- mws multi-stratum-composition-workspace))))
                       (ep   (three-tier-disk-uma-workspace-graph-epoch ws))
                       (defs (three-tier-disk-uma-workspace-defeated-ids ws))
                       (f    (make-async-cold-reload-fence-spec
                               tid cid (async-cold-reload-ready-ordered-ids it)
                               (async-cold-reload-ready-epoch it)
                               (async-cold-reload-ready-tokens-sha256 it)
                               (async-cold-reload-ready-host-bytes it)))
                       (verd (async-cold-reload-evaluate-fence
                               policy f tid ep defs (async-cold-reload-ready-tokens-sha256 it) 0 0)))
                  (if (async-cold-reload-verdict-commit-allowed? verd)
                    (begin
                      (cross-turn-mark-disk-committed! chub tid cid)
                      (when (unified-pipeline-cross-turn-promote-bounded!
                              chub ws cid (async-cold-reload-ready-ordered-ids it)
                              (async-cold-reload-ready-tokens-sha256 it)
                              (async-cold-reload-ready-payload it)
                              non-leaf-parent?: #f from-bg-reload?: #t
                              pinned-cone-ids: pinned policy: policy)
                        (set! admitted (fx+ admitted 1))))
                    (begin
                      (set! (cross-turn-prefix-reload-hub-reload-fence-rejects chub)
                        (fx+ (cross-turn-prefix-reload-hub-reload-fence-rejects chub) 1))
                      (%record-reload-cancel! chub verd)))))))))
      items)
    (when (pair? keep)
      (%atomic-cas-update!
        (cross-turn-prefix-reload-hub-ready-reloads-box chub)
        (lambda (xs) (append keep xs))))
    admitted))

(def (unified-pipeline-cross-turn-discover-and-inject-prefix!
       (chub : cross-turn-prefix-reload-hub) (mws : multi-stratum-composition-workspace)
       (ordered-ids : :list)
       intra-parent-len: (intra-len : :fixnum := 0)
       pinned-cone-ids:  (pinned : :list := '())
       policy:           (policy : :t := CrossTurnPrefixReloadPolicy.))
  => cross-turn-prefix-resolution
  (let* ((thub  (cross-turn-prefix-reload-hub-tiered-hub chub))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (ws    (causal-fanout-workspace-base-ws (multi-stratum-composition-workspace-fanout-ws mws)))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (ep    (three-tier-disk-uma-workspace-graph-epoch ws))
         (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
         (k-tot (length ordered-ids))
         (descs (cross-turn-enumerate-descending-prefixes policy ordered-ids))
         (want  (map (lambda (pr) (cons tid (:- (car pr) :string))) descs)))
    (unified-pipeline-cross-turn-drain-ready-reloads!
      chub pinned-cone-ids: pinned only-for-keys: want policy: policy)
    (let ((infl (atomic-box-ref (cross-turn-prefix-reload-hub-inflight-keys-box chub) (memory-order acquire))))
      (when (let lp ((r descs))
              (and (pair? r) (or (cross-turn-pair-key-member? tid (caar r) infl) (lp (cdr r)))))
        (unified-pipeline-cross-turn-await-reloads! chub)
        (unified-pipeline-cross-turn-drain-ready-reloads!
          chub pinned-cone-ids: pinned only-for-keys: want policy: policy)))
    (let* ((inner  (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
           (mt     (cross-turn-tenant-meta-table chub tid))
           (probes
             (map
               (lambda (pr-pair)
                 (let* ((pcid  (:- (car pr-pair) :string))
                        (pids  (cdr pr-pair))
                        (plen  (length pids))
                        (ent   (and inner (hash-get inner pcid)))
                        (tsha  (ics-anchor-tokens-sha256-hex (%concat-cone-tokens ws pids)))
                        (def?  (let lp ((r pids))
                                 (cond ((null? r) #f)
                                       ((member (car r) defs) #t)
                                       (else (lp (cdr r))))))
                        (hot?  (tenant-radix-host-prefix-entry? ent))
                        (meta  (and hot? (hash-get mt pcid)))
                        (bg?   (and (cross-turn-host-entry-meta? meta)
                                    (cross-turn-host-entry-meta-from-bg-reload?
                                      (:- meta cross-turn-host-entry-meta))))
                        (ep-ok (if hot? (fx= (tenant-radix-host-prefix-entry-graph-epoch
                                               (:- ent tenant-radix-host-prefix-entry)) ep) #t))
                        (sh-ok (if hot? (string=? (tenant-radix-host-prefix-entry-tokens-sha256
                                                    (:- ent tenant-radix-host-prefix-entry)) tsha) #t))
                        (hb    (if hot? (tenant-radix-host-prefix-entry-host-bytes
                                          (:- ent tenant-radix-host-prefix-entry)) 0)))
                   (make-cross-turn-prefix-probe
                     tid pcid pids plen (and hot? (not bg?)) (and hot? bg?) #f ep-ok (not def?) sh-ok hb)))
               descs))
           (res (cross-turn-select-longest-prefix policy tid probes)))
      (when (and (cross-turn-prefix-resolution-found? res)
                 (or (eq? (cross-turn-prefix-resolution-source res) 'host-ram)
                     (eq? (cross-turn-prefix-resolution-source res) 'async-reload-ready)))
        (let* ((rcid  (:- (cross-turn-prefix-resolution-cone-id res) :string))
               (rpids (cross-turn-prefix-resolution-prefix-ids res))
               (rlen  (cross-turn-prefix-resolution-prefix-len res))
               (src   (cross-turn-prefix-resolution-source res)))
          (let ((inj? (or (unified-pipeline-radix-hub-inject-host-prefix! bhub mws rcid rpids policy)
                          ;; If `pool-box` hit its byte cap with prior turns' entries, clear
                          ;; transient pool staging (entries remain safely in Host-RAM/NVMe) & retry!
                          (begin
                            (atomic-box-swap!
                              (causal-fanout-workspace-pool-box
                                (multi-stratum-composition-workspace-fanout-ws mws))
                              '() (memory-order acquire-release))
                            (unified-pipeline-radix-hub-inject-host-prefix! bhub mws rcid rpids policy)))))
          (when inj?
            (set! (cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub)
              (fx+ (cross-turn-prefix-reload-hub-cross-turn-prefix-hits chub) 1))
            (when (and (fx< rlen k-tot) (fx> rlen intra-len))
              (set! (cross-turn-prefix-reload-hub-longer-than-intra-hits chub)
                (fx+ (cross-turn-prefix-reload-hub-longer-than-intra-hits chub) 1)))
            (when (eq? src 'async-reload-ready)
              (set! (cross-turn-prefix-reload-hub-bg-reload-hits chub)
                (fx+ (cross-turn-prefix-reload-hub-bg-reload-hits chub) 1)))
            (let* ((prev (hash-get mt rcid))
                   (rcnt (if (cross-turn-host-entry-meta? prev)
                           (fx+ (cross-turn-host-entry-meta-reuse-count (:- prev cross-turn-host-entry-meta)) 1) 2))
                   (nl?  (or (fx< rlen k-tot)
                             (and (cross-turn-host-entry-meta? prev)
                                  (cross-turn-host-entry-meta-non-leaf-parent?
                                    (:- prev cross-turn-host-entry-meta))))))
              (hash-put! mt rcid (make-cross-turn-host-entry-meta (%next-access-seq! chub) rcnt nl? #f)))))))
      res)))
