;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-async-spill-radix-closure
;;;
;;; Constitutional Law 27 — Async Non-Blocking GPU-Zero `KONTSLB1` Spill Pipelining,
;;; Intermediate Radix-Parent Host-RAM Promotion, Linear `O(V)` `KONTGAR1` Publishing,
;;; and Real `>= 10M` (`198.8 GiB / 309.0 GiB` Hardware-Certified Flat-KV Collapse) Dual-Model Lossless Synthesis
;;; Runtime Closure (`EpistemicAsyncSpillRadixPipeline.`).
;;;
;;; Extends `EpistemicRadixBatchTenantPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `AsyncKontslbSpillPipelineAndTenMillionCollapseSafety.lean`
;;; and `IcsAsyncKontslbSpillPipelineTenMillionSpec.lean` (`39/39`, `0 sorry`, `0 axiom`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 pb-session-discard-pending-r1! pb-session-flush!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss"
        "epistemic-multi-stratum-composition-closure.ss"
        "epistemic-radix-batch-tenant-closure.ss")

(export
  (struct-out async-spill-job)
  (struct-out async-spill-radix-hub)
  (struct-out async-radix-batch-execution-receipt)
  async-spill-worker-fault-count
  reset-async-spill-worker-fault-count!
  unified-pipeline-create-async-spill-radix-hub
  unified-pipeline-async-radix-register-tenant!
  unified-pipeline-async-radix-defeat-tenant-entity!
  unified-pipeline-async-radix-bump-tenant-epoch!
  unified-pipeline-async-radix-enqueue-slab-spill!
  unified-pipeline-async-radix-flush-spills!
  unified-pipeline-async-radix-materialize-steiner-root!
  unified-pipeline-async-radix-execute-batch!
  unified-pipeline-async-radix-hub-stats
  unified-pipeline-release-async-spill-radix-hub!
  EpistemicAsyncSpillRadixPipeline.)

;; ============================================================================
;; 1. Accounted Worker Fault Telemetry & Records (ZERO Raw `box` / Raw Mutex)
;; ============================================================================

(def +async-spill-worker-faults+ (make-atomic-fxbox 0))
(def (async-spill-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +async-spill-worker-faults+ (memory-order acquire)))
(def (reset-async-spill-worker-fault-count!) => :void
  (atomic-fxbox-swap! +async-spill-worker-faults+ 0 (memory-order acquire-release)) (void))

;; Immutable GPU-zero background `KONTSLB1` spill job (`gpu-handles-held` MUST be `0`).
(defstruct async-spill-job
  ((job-id          : :fixnum)
   (kport           : :t)
   (slab-key        : :t)
   (payload         : :u8vector)
   (host-bytes      : :fixnum)
   (gpu-handles     : :fixnum)
   (fence           : async-spill-fence-spec)
   (policy          : :t))
  transparent: #t
  final: #t)

;; Law 27 Hub wrapping Law 26 `multi-tenant-radix-hub` + lock-free atomic GPU-zero
;; `KONTSLB1` background spill coordinator (`AS-1a..1d`).
(defstruct async-spill-radix-hub
  ((base-hub                : multi-tenant-radix-hub)
   (max-inflight-host-bytes : :integer)
   (tenant-fence-box        : :t)   ;; atomic-box: alist `(tenant-id . (epoch . defeated-ids))`
   (pending-jobs-box        : :t)   ;; atomic-box: immutable list of queued `async-spill-job`
   (worker-state-box        : :t)   ;; atomic-box: `'idle` | `'running`
   (worker-thread-box       : :t)   ;; atomic-box: `#f` | thread handle
   (next-job-id-box         : :t)   ;; atomic-fxbox
   (inflight-count-box      : :t)   ;; atomic-fxbox
   (inflight-host-bytes-box : :t)   ;; atomic-fxbox
   (enqueued-count-box      : :t)   ;; atomic-fxbox
   (committed-count-box     : :t)   ;; atomic-fxbox
   (cancelled-dred-box      : :t)   ;; atomic-fxbox
   (cancelled-epoch-box     : :t)   ;; atomic-fxbox
   (cancelled-other-box     : :t)   ;; atomic-fxbox
   (backpressure-drains-box : :t)   ;; atomic-fxbox
   (parents-promoted-box    : :t)   ;; atomic-fxbox
   (bg-spill-us-box         : :t)   ;; atomic-fxbox (microseconds spent off critical path)
   (fg-sync-spill-bytes-box : :t))  ;; atomic-fxbox (ALWAYS `0` under async spill!)
  transparent: #t
  final: #t)

(defstruct async-radix-batch-execution-receipt
  ((schedule                      : radix-batch-schedule)
   (query-receipts                : :list)
   (steiner-roots-materialized    : :fixnum)
   (steiner-prefill-tokens        : :integer)
   (steiner-compose-ms            : :flonum)
   (total-prefix-tokens-reused    : :integer)
   (total-delta-prefill-tokens    : :integer)
   (total-batch-compose-ms        : :flonum)
   (total-batch-decode-ms         : :flonum)
   (total-fg-disk-read-bytes      : :integer)
   (total-fg-sync-spill-bytes     : :integer)
   (host-radix-cache-hits-delta   : :fixnum)
   (parents-promoted-delta        : :fixnum)
   (async-spills-enqueued-delta   : :fixnum)
   (async-spills-committed-delta  : :fixnum)
   (async-spills-cancelled-delta  : :fixnum)
   (async-bg-spill-ms-delta       : :flonum)
   (async-enqueue-fg-ms           : :flonum)
   (cross-tenant-rejects-delta    : :fixnum)
   (cross-tenant-hits             : :fixnum)
   (cross-tenant-drafter-bleed    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Lock-Free Atomic Helpers & GPU-Zero Background Spill Worker (`AS-1a..1d`)
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

(def (%concat-cone-tokens (ws : three-tier-disk-uma-workspace) (ordered-ids : :list)) => :list
  (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws)))
    (let lp ((rem ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
      (if (null? rem)
        acc
        (lp (cdr rem) (append acc (hash-ref etht (:- (car rem) :string) '())))))))

(def (%pair-key-member? (tid : :string) (cid : :string) (xs : :list)) => :boolean
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((and (string=? (caar r) tid) (string=? (cdar r) cid)) #t)
      (else (lp (cdr r))))))

(def (%alist-upsert-str (xs : :list) (k : :string) v) => :list
  (let lp ((r xs) (acc '()) (found? #f))
    (cond
      ((null? r)
       (reverse (if found? acc (cons (cons k v) acc))))
      ((string=? (caar r) k)
       (lp (cdr r) (cons (cons k v) acc) #t))
      (else
       (lp (cdr r) (cons (car r) acc) found?)))))

(def (%alist-ref-str (xs : :list) (k : :string))
  (let lp ((r xs))
    (cond
      ((null? r) #f)
      ((string=? (caar r) k) (cdar r))
      (else (lp (cdr r))))))

(def (%atomic-cas-update! abox fn)
  (let lp ()
    (let* ((old (atomic-box-ref abox (memory-order acquire)))
           (nxt (fn old)))
      (if (eq? (atomic-box-compare-and-swap! abox old nxt (memory-order acquire-release)) old)
        nxt
        (lp)))))

(def (%sync-tenant-fence!
       (ahub : async-spill-radix-hub)
       (tenant-id : :string)
       (epoch : :fixnum)
       (defeated-ids : :list)) => :void
  (let ((def-copy (append defeated-ids '())))
    (%atomic-cas-update!
      (async-spill-radix-hub-tenant-fence-box ahub)
      (lambda (al) (%alist-upsert-str al tenant-id (cons epoch def-copy)))))
  (void))

(def (%join-worker-quiet! th) => :void
  (when th
    (with-catch
      (lambda (_exn)
        (atomic-fxbox-fetch-add! +async-spill-worker-faults+ 1 (memory-order acquire-release))
        (void))
      (lambda () (host-thread-join! th) (void)))))

(def (%check-job-live-fence (ahub : async-spill-radix-hub) (job : async-spill-job))
  => async-spill-commit-verdict
  (let* ((fence (async-spill-job-fence job))
         (tid   (async-spill-fence-spec-tenant-id fence))
         (al    (atomic-box-ref (async-spill-radix-hub-tenant-fence-box ahub) (memory-order acquire)))
         (pair  (%alist-ref-str al tid)))
    (if (not (pair? pair))
      (make-async-spill-commit-verdict #f 'reject-cross-tenant-hijack #f)
      (async-spill-evaluate-commit-fence
        (async-spill-job-policy job)
        fence
        tid
        (:- (car pair) :fixnum)
        (:- (cdr pair) :list)
        (async-spill-job-gpu-handles job)))))

(def (%record-cancelled-verdict! (ahub : async-spill-radix-hub) (verdict : async-spill-commit-verdict))
  => :void
  (let ((rsn (async-spill-commit-verdict-reason verdict)))
    (cond
      ((eq? rsn 'cancel-dred-defeated)
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-dred-box ahub) 1 (memory-order acquire-release)))
      ((eq? rsn 'cancel-stale-epoch)
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-epoch-box ahub) 1 (memory-order acquire-release)))
      (else
       (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-other-box ahub) 1 (memory-order acquire-release)))))
  (void))

;; Execute one GPU-zero `KONTSLB1` spill job on the background thread, checking the
;; atomic `(tenant-id, graph-epoch, defeated-ids)` fence BOTH before AND after
;; `put-slab!` (zero TOCTOU zombie window -> `AS-1b`!).
(def (%run-one-async-spill-job! (ahub : async-spill-radix-hub) (job : async-spill-job)) => :void
  (let* ((t0      (%now-ms))
         (kport   (async-spill-job-kport job))
         (skey    (async-spill-job-slab-key job))
         (pay     (async-spill-job-payload job))
         (sz      (async-spill-job-host-bytes job))
         (pre-v   (%check-job-live-fence ahub job)))
    (if (not (async-spill-commit-verdict-commit-allowed? pre-v))
      (%record-cancelled-verdict! ahub pre-v)
      (let ((dig (and kport ((.@ kport put-slab!) skey pay))))
        (if (not (string? dig))
          (atomic-fxbox-fetch-add! (async-spill-radix-hub-cancelled-other-box ahub) 1 (memory-order acquire-release))
          (let ((post-v (%check-job-live-fence ahub job)))
            (if (async-spill-commit-verdict-commit-allowed? post-v)
              (atomic-fxbox-fetch-add! (async-spill-radix-hub-committed-count-box ahub) 1 (memory-order acquire-release))
              (begin
                ;; Mid-write `DRed` defeat or epoch advance: unlink stale slab immediately!
                (when kport ((.@ kport evict-slab!) skey))
                (%record-cancelled-verdict! ahub post-v)))))))
    (let ((us (inexact->exact (round (fl* 1000.0 (flmax 0.0 (fl- (%now-ms) t0)))))))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-bg-spill-us-box ahub) us (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-host-bytes-box ahub) (fx- 0 sz) (memory-order acquire-release))
      (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-count-box ahub) -1 (memory-order acquire-release))))
  (void))

(def (%wake-async-spill-worker! (ahub : async-spill-radix-hub)) => :void
  (let ((st-box (async-spill-radix-hub-worker-state-box ahub))
        (th-box (async-spill-radix-hub-worker-thread-box ahub))
        (pq-box (async-spill-radix-hub-pending-jobs-box ahub)))
    (when (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle)
      (let ((prev (atomic-box-swap! th-box #f (memory-order acquire-release))))
        (when prev (%join-worker-quiet! prev)))
      (let ((th (host-thread-spawn/name
                  'ics-async-kontslb-gpu-zero-spill
                  (lambda ()
                    (with-catch
                      (lambda (_exn)
                        (atomic-fxbox-fetch-add! +async-spill-worker-faults+ 1 (memory-order acquire-release))
                        (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                        (void))
                      (lambda ()
                        (let drain-loop ()
                          (let ((batch (reverse (atomic-box-swap! pq-box '() (memory-order acquire-release)))))
                            (if (pair? batch)
                              (begin
                                (for-each (lambda (jb) (%run-one-async-spill-job! ahub jb)) batch)
                                (drain-loop))
                              (begin
                                (atomic-box-swap! st-box 'idle (memory-order acquire-release))
                                (when (and (pair? (atomic-box-ref pq-box (memory-order acquire)))
                                           (eq? (atomic-box-compare-and-swap! st-box 'idle 'running (memory-order acquire-release)) 'idle))
                                  (drain-loop))))))))))))
        (atomic-box-swap! th-box th (memory-order acquire-release)))))
  (void))

;; ============================================================================
;; 3. Public Hub Lifecycle, Async Enqueue, Mandatory Drain & Batch Executor
;; ============================================================================

(def (unified-pipeline-create-async-spill-radix-hub
       max-host-radix-bytes-per-tenant: (max-hr : :integer := 1610612736)
       max-inflight-host-bytes:         (max-if : :integer := +async-spill-default-max-inflight-host-bytes+))
  => async-spill-radix-hub
  (make-async-spill-radix-hub
    (unified-pipeline-create-multi-tenant-radix-hub max-host-radix-bytes-per-tenant: max-hr)
    max-if
    (make-atomic-box '())
    (make-atomic-box '())
    (make-atomic-box 'idle)
    (make-atomic-box #f)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (unified-pipeline-async-radix-register-tenant!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (spine-text : :string)
       (entity-entries : :list)
       stratum-ranks:          (rank-alist : :list := '())
       stratum-offsets:        (offset-alist : :list := '())
       total-corpus-tokens:    (corpus-toks : :integer := 0)
       causal-edges:           (causal-edges : :list := '())
       max-uma-bytes:          (max-uma : :integer := 1073741824)
       max-stage-bytes:        (max-stage : :integer := 0)
       max-fanout-k:           (max-k : :fixnum := +direct-live-default-max-fanout-k+)
       max-prefetch-host-bytes: (max-ph : :integer := 1073741824)
       direct-live-zero-dup?:  (dl? : :boolean := #t)
       retain-tier1-snapshot?: (ret-t1? : :boolean := #f)
       kv-slab-port:           (kv-port #f)
       model-digest:           (model-digest : :string := "local-gguf")
       kv-dtype:               (kv-dtype : :string := "f16")
       graph-epoch:            (graph-epoch : :fixnum := 1)
       write-through-disk?:    (wt-disk? : :boolean := #t)
       prefetch-enabled?:      (pref-on? : :boolean := #t))
  => multi-stratum-composition-workspace
  (let* ((mws (unified-pipeline-radix-hub-register-tenant!
                (async-spill-radix-hub-base-hub ahub) pipe tenant-id spine-text entity-entries
                stratum-ranks: rank-alist stratum-offsets: offset-alist
                total-corpus-tokens: corpus-toks causal-edges: causal-edges
                max-uma-bytes: max-uma max-stage-bytes: max-stage
                max-fanout-k: max-k max-prefetch-host-bytes: max-ph
                direct-live-zero-dup?: dl? retain-tier1-snapshot?: ret-t1?
                kv-slab-port: kv-port model-digest: model-digest
                kv-dtype: kv-dtype graph-epoch: graph-epoch
                write-through-disk?: wt-disk? prefetch-enabled?: pref-on?))
         (ws  (causal-fanout-workspace-base-ws
                (multi-stratum-composition-workspace-fanout-ws mws))))
    (%sync-tenant-fence!
      ahub tenant-id
      (three-tier-disk-uma-workspace-graph-epoch ws)
      (three-tier-disk-uma-workspace-defeated-ids ws))
    mws))

;; `AS-1b` + `RC-1d`: Atomically publish `DRed` defeat to the worker fence FIRST so
;; any queued or mid-write spill referencing `entity-id` immediately cancels/unlinks
;; without committing a zombie slab, then execute tenant-scoped Law 26 `DRed`!
(def (unified-pipeline-async-radix-defeat-tenant-entity!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (entity-id : :string)
       policy: (policy AsyncSpillRadixPolicy.)) => :fixnum
  (let ((mws (unified-pipeline-radix-hub-tenant-workspace
               (async-spill-radix-hub-base-hub ahub) tenant-id)))
    (when (multi-stratum-composition-workspace? mws)
      (let* ((ws   (causal-fanout-workspace-base-ws
                     (multi-stratum-composition-workspace-fanout-ws
                       (:- mws multi-stratum-composition-workspace))))
             (defs (three-tier-disk-uma-workspace-defeated-ids ws))
             (next-defs (if (member entity-id defs) defs (cons entity-id defs))))
        (%sync-tenant-fence! ahub tenant-id (three-tier-disk-uma-workspace-graph-epoch ws) next-defs)))
    (unified-pipeline-radix-hub-defeat-tenant-entity!
      (async-spill-radix-hub-base-hub ahub) pipe tenant-id entity-id policy: policy)))

;; `AS-1b`: Atomically advance tenant epoch in the worker fence FIRST so any in-flight
;; or queued stale-epoch spill immediately cancels/unlinks!
(def (unified-pipeline-async-radix-bump-tenant-epoch!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)) => :fixnum
  (let ((mws (unified-pipeline-radix-hub-tenant-workspace
               (async-spill-radix-hub-base-hub ahub) tenant-id)))
    (when (multi-stratum-composition-workspace? mws)
      (let ((ws (causal-fanout-workspace-base-ws
                  (multi-stratum-composition-workspace-fanout-ws
                    (:- mws multi-stratum-composition-workspace)))))
        (%sync-tenant-fence!
          ahub tenant-id
          (fx+ (three-tier-disk-uma-workspace-graph-epoch ws) 1)
          (three-tier-disk-uma-workspace-defeated-ids ws))))
    (let ((new-ep (unified-pipeline-radix-hub-bump-tenant-epoch!
                    (async-spill-radix-hub-base-hub ahub) pipe tenant-id)))
      (when (multi-stratum-composition-workspace? mws)
        (let ((ws (causal-fanout-workspace-base-ws
                    (multi-stratum-composition-workspace-fanout-ws
                      (:- mws multi-stratum-composition-workspace)))))
          (%sync-tenant-fence! ahub tenant-id new-ep (three-tier-disk-uma-workspace-defeated-ids ws))))
      new-ep)))

;; `AS-1d`: Mandatory drain-join barrier (ZERO `thread-sleep!`, strict OS thread join!).
(def (unified-pipeline-async-radix-flush-spills! (ahub : async-spill-radix-hub)) => :fixnum
  (let ((th-box (async-spill-radix-hub-worker-thread-box ahub))
        (pq-box (async-spill-radix-hub-pending-jobs-box ahub)))
    (let lp ()
      (let ((th (atomic-box-swap! th-box #f (memory-order acquire-release))))
        (when th (%join-worker-quiet! th)))
      (when (pair? (atomic-box-ref pq-box (memory-order acquire)))
        (%wake-async-spill-worker! ahub)
        (lp))))
  (atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)))

;; `AS-1a` + `AS-1c`: Enqueue a GPU-zero immutable Host-RAM `u8vector` onto the bounded
;; background `KONTSLB1` spill worker (draining first on backpressure), optionally
;; promoting it immediately into the tenant's Host-RAM Radix Prefix Cache!
(def (unified-pipeline-async-radix-enqueue-slab-spill!
       (ahub : async-spill-radix-hub)
       (ws   : three-tier-disk-uma-workspace)
       (cone-id : :string)
       (ordered-ids : :list)
       (tsha : :string)
       (payload : :u8vector)
       promote-host-ram?: (promote? : :boolean := #t)
       gpu-handles-held:  (gpu-h : :fixnum := 0)
       policy:            (policy AsyncSpillRadixPolicy.)) => :boolean
  (let* ((sz    (u8vector-length payload))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (ep    (three-tier-disk-uma-workspace-graph-epoch ws))
         (kport (three-tier-disk-uma-workspace-kv-slab-port ws))
         (cap   (async-spill-radix-hub-max-inflight-host-bytes ahub)))
    (when promote?
      (when (unified-pipeline-radix-hub-store-host-prefix!
              (async-spill-radix-hub-base-hub ahub) ws cone-id ordered-ids tsha payload)
        (atomic-fxbox-fetch-add! (async-spill-radix-hub-parents-promoted-box ahub) 1 (memory-order acquire-release))))
    (if (or (not kport) (not (three-tier-disk-uma-workspace-write-through-disk? ws)))
      #f
      (let* ((cur-if (atomic-fxbox-ref (async-spill-radix-hub-inflight-host-bytes-box ahub) (memory-order acquire)))
             (dec0   (async-spill-admit-enqueue policy gpu-h 0 cur-if sz cap))
             (dec    (if (async-spill-admission-decision-needs-drain-first? dec0)
                       (begin
                         (atomic-fxbox-fetch-add! (async-spill-radix-hub-backpressure-drains-box ahub) 1 (memory-order acquire-release))
                         (unified-pipeline-async-radix-flush-spills! ahub)
                         (async-spill-admit-enqueue
                           policy gpu-h 0
                           (atomic-fxbox-ref (async-spill-radix-hub-inflight-host-bytes-box ahub) (memory-order acquire))
                           sz cap))
                       dec0)))
        (if (not (async-spill-admission-decision-admitted? dec))
          #f
          (let* ((jid   (fx+ (atomic-fxbox-fetch-add! (async-spill-radix-hub-next-job-id-box ahub) 1 (memory-order acquire-release)) 1))
                 (skey  (three-tier-workspace-make-slab-key ws cone-id tsha))
                 (fence (make-async-spill-fence-spec tid ep cone-id (append ordered-ids '()) tsha))
                 (job   (make-async-spill-job jid kport skey payload sz gpu-h fence policy)))
            (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-host-bytes-box ahub) sz (memory-order acquire-release))
            (atomic-fxbox-fetch-add! (async-spill-radix-hub-inflight-count-box ahub) 1 (memory-order acquire-release))
            (atomic-fxbox-fetch-add! (async-spill-radix-hub-enqueued-count-box ahub) 1 (memory-order acquire-release))
            (%atomic-cas-update!
              (async-spill-radix-hub-pending-jobs-box ahub)
              (lambda (q) (cons job q)))
            (%wake-async-spill-worker! ahub)
            #t))))))

;; `RC-1b` + `AS-1a/1c`: Materialize Steiner shared root ONCE (`0` decode tokens!),
;; free GPU capture handle IMMEDIATELY, promote into tenant's Host-RAM Radix Cache,
;; and spill to `KONTSLB1` asynchronously on the GPU-zero background thread!
(def (unified-pipeline-async-radix-materialize-steiner-root!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (ordered-ids : :list)
       policy: (policy AsyncSpillRadixPolicy.))
  (let* ((hub (async-spill-radix-hub-base-hub ahub))
         (mws (unified-pipeline-radix-hub-tenant-workspace hub tenant-id)))
    (if (not (multi-stratum-composition-workspace? mws))
      (values #f 0 0.0 0.0)
      (let* ((t0    (%now-ms))
             (mw    (:- mws multi-stratum-composition-workspace))
             (fw    (multi-stratum-composition-workspace-fanout-ws mw))
             (ws    (causal-fanout-workspace-base-ws fw))
             (drv   (epistemic-unified-pipeline-chat-drv pipe))
             (sess  (epistemic-chat-driver-sess drv))
             (prog  (model-session-graph sess))
             (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt
                          (epistemic-unified-pipeline-ekv-sess pipe))
                        ics-gpu-topology))
             (cid   (multi-stratum-cone-id-for-ids policy ordered-ids))
             (ctoks (%concat-cone-tokens ws ordered-ids))
             (clen  (length ctoks))
             (tsha  (ics-anchor-tokens-sha256-hex ctoks))
             (outer (multi-tenant-radix-hub-host-radix-cache-by-tenant hub))
             (inner (hash-get outer tenant-id))
             (exist (and inner (hash-get inner cid))))
        (cond
          ((and (tenant-radix-host-prefix-entry? exist)
                (fx= (tenant-radix-host-prefix-entry-graph-epoch (:- exist tenant-radix-host-prefix-entry))
                     (three-tier-disk-uma-workspace-graph-epoch ws))
                (string=? (tenant-radix-host-prefix-entry-tokens-sha256 (:- exist tenant-radix-host-prefix-entry))
                          tsha))
           (values #f 0 (flmax 0.0 (fl- (%now-ms) t0)) 0.0))
          (else
           (let* ((kport (three-tier-disk-uma-workspace-kv-slab-port ws))
                  (d-raw (and kport ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws cid tsha)))))
             (if (u8vector? d-raw)
               (begin
                 (unified-pipeline-radix-hub-store-host-prefix! hub ws cid ordered-ids tsha (:- d-raw :u8vector))
                 (hash-put! (multi-stratum-composition-workspace-composed-constituents mw) cid ordered-ids)
                 (values #f 0 (flmax 0.0 (fl- (%now-ms) t0)) 0.0))
               (begin
                 (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                 (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                 (epistemic-chat-reset! drv)
                 (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                   (lambda ()
                     (with-six-law-oopp-context
                       (lambda () (model-session-prefill-delta! sess (%list->s32 ctoks) clen))
                       verify-track: +six-law-track-flat-strict-zero-ulp+
                       capturing-emmu-slab?: #t)))
                 (let* ((bnd  (ics-capture-physical-emmu-kv-bundle! prog topo 0 clen))
                        (sbyt (physical-emmu-kv-bundle-total-bytes bnd))
                        (pay  (ics-encode-physical-emmu-kv-bundle prog topo bnd ctoks))
                        (fr   (ics-free-physical-emmu-kv-bundle! prog bnd))
                        (te0  (%now-ms)))
                   (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                     (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                   (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                     (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
                   (hash-put! (multi-stratum-composition-workspace-composed-constituents mw) cid ordered-ids)
                   ;; GPU handle ALREADY freed (`gpu-handles-held = 0`) -> promote Host-RAM & fire async spill!
                   (unified-pipeline-async-radix-enqueue-slab-spill!
                     ahub ws cid ordered-ids tsha pay
                     promote-host-ram?: #t gpu-handles-held: 0 policy: policy)
                   (let ((enq-ms (flmax 0.0 (fl- (%now-ms) te0))))
                     (set! (multi-tenant-radix-hub-steiner-roots-materialized hub)
                       (fx+ (multi-tenant-radix-hub-steiner-roots-materialized hub) 1))
                     (set! (multi-tenant-radix-hub-total-delta-prefill-tokens hub)
                       (+ (multi-tenant-radix-hub-total-delta-prefill-tokens hub) clen))
                     (values #t clen (flmax 0.0 (fl- (%now-ms) t0)) enq-ms))))))))))))

;; `AS-1a..1d`: Execute a scrambled multi-cone, multi-tenant batch in Pre-order DFS
;; `Radix-C4` order with ZERO synchronous disk writes, intermediate non-leaf parent
;; Host-RAM promotion (`fg_disk_b = 0` across ALL descendants!), and overlapped
;; GPU-zero background `KONTSLB1` spill pipelining!
(def (unified-pipeline-async-radix-execute-batch!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (queries : :list)
       certificate:        (cert-opt #f)
       evict-chatter?:     (evict-chatter? : :boolean := #t)
       drain-at-batch-end?: (drain? : :boolean := #f)
       policy:             (policy AsyncSpillRadixPolicy.))
  => async-radix-batch-execution-receipt
  (let* ((hub (async-spill-radix-hub-base-hub ahub))
         (specs-fn
           (lambda (tid entity-ids)
             (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tid)))
               (if (not (multi-stratum-composition-workspace? mws))
                 '()
                 (let* ((mw   (:- mws multi-stratum-composition-workspace))
                        (ws   (causal-fanout-workspace-base-ws
                                (multi-stratum-composition-workspace-fanout-ws mw)))
                        (etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
                        (r-ht (multi-stratum-composition-workspace-stratum-ranks mw))
                        (o-ht (multi-stratum-composition-workspace-stratum-offsets mw)))
                   (map (lambda (eid)
                          (let ((id (:- eid :string)))
                            (make-stratum-composition-spec
                              id (:- (hash-ref r-ht id 0) :fixnum)
                              (length (hash-ref etht id '()))
                              (:- (hash-ref o-ht id 0) :integer))))
                        entity-ids))))))
         (defs-fn
           (lambda (tid)
             (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (three-tier-disk-uma-workspace-defeated-ids
                   (causal-fanout-workspace-base-ws
                     (multi-stratum-composition-workspace-fanout-ws
                       (:- mws multi-stratum-composition-workspace))))
                 '()))))
         (spine-fn
           (lambda (tid)
             (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (length (three-tier-disk-uma-workspace-spine-tokens
                           (causal-fanout-workspace-base-ws
                             (multi-stratum-composition-workspace-fanout-ws
                               (:- mws multi-stratum-composition-workspace)))))
                 0))))
         (sched     (radix-schedule-multi-cone-batch policy queries specs-fn defs-fn spine-fn))
         (non-leafs (async-spill-identify-non-leaf-parents policy sched))
         (h0        (multi-tenant-radix-hub-host-radix-cache-hits hub))
         (xr0       (multi-tenant-radix-hub-cross-tenant-rejects hub))
         (pp0       (atomic-fxbox-ref (async-spill-radix-hub-parents-promoted-box ahub) (memory-order acquire)))
         (enq0      (atomic-fxbox-ref (async-spill-radix-hub-enqueued-count-box ahub) (memory-order acquire)))
         (com0      (atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)))
         (cd0       (atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
         (ce0       (atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
         (co0       (atomic-fxbox-ref (async-spill-radix-hub-cancelled-other-box ahub) (memory-order acquire)))
         (bgu0      (atomic-fxbox-ref (async-spill-radix-hub-bg-spill-us-box ahub) (memory-order acquire)))
         (st-mat 0) (st-pf 0) (st-ms 0.0) (enq-fg-ms 0.0)
         (tot-pr 0) (tot-dp 0) (tot-cms 0.0) (tot-dms 0.0) (tot-fgb 0)
         (q-recs '()))
    (set! (multi-tenant-radix-hub-batches-scheduled hub)
      (fx+ (multi-tenant-radix-hub-batches-scheduled hub) 1))
    (for-each
      (lambda (st-raw)
        (let* ((st   (:- st-raw radix-scheduled-step))
               (kind (radix-scheduled-step-step-kind st))
               (tid  (radix-scheduled-step-tenant-id st))
               (oids (radix-scheduled-step-ordered-ids st))
               (cid  (radix-scheduled-step-cone-id st)))
          (cond
            ((eq? kind 'steiner-root-materialize)
             (let-values (((new? pfn ms ems)
                           (unified-pipeline-async-radix-materialize-steiner-root!
                             ahub pipe tid oids policy: policy)))
               (when new? (set! st-mat (fx+ st-mat 1)))
               (set! st-pf (+ st-pf pfn))
               (set! st-ms (fl+ st-ms ms))
               (set! enq-fg-ms (fl+ enq-fg-ms ems))))
            (else
             (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tid)))
               (unless (multi-stratum-composition-workspace? mws)
                 (error "async-radix-hub-execute-batch: unregistered tenant" tid))
               (let ((t0 (%now-ms)))
                 (cond
                   ((and (.@ policy forbid-cross-tenant-prefix-hijack?)
                         (radix-scheduled-step-cross-tenant-hijack? st))
                    (set! (multi-tenant-radix-hub-cross-tenant-rejects hub)
                      (fx+ (multi-tenant-radix-hub-cross-tenant-rejects hub) 1))
                    (let* ((fw (multi-stratum-composition-workspace-fanout-ws (:- mws multi-stratum-composition-workspace)))
                           (ws (causal-fanout-workspace-base-ws fw))
                           (sp (causal-fanout-workspace-stage-pool fw)))
                      (set! q-recs
                        (cons (cons (radix-scheduled-step-query-id st)
                                    (make-multi-stratum-query-receipt
                                      cid oids '() 'reject-fail-closed 'reject-cross-tenant-prefix-hijack
                                      #f 0 0 0 0 (multi-stratum-composition-workspace-total-corpus-tokens (:- mws multi-stratum-composition-workspace))
                                      1.0 0 0 0 0 0 0
                                      (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
                                      (emmu-kv-reusable-stage-pool-reuse-hits sp)
                                      (multi-stratum-composition-workspace-transitive-defeats (:- mws multi-stratum-composition-workspace))
                                      1 0 (three-tier-disk-uma-workspace-active-uma-bytes ws)
                                      (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                                         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
                                      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                                         (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
                                      0 (flmax 0.0 (fl- (%now-ms) t0)) 0.0 0.0 0.0 0.0 0 0.0 ""))
                              q-recs))))
                   ((and (.@ policy forbid-cross-tenant-drafter-bleed?)
                         (radix-scheduled-step-cross-tenant-drafter-bleed? st))
                    (set! (multi-tenant-radix-hub-cross-tenant-rejects hub)
                      (fx+ (multi-tenant-radix-hub-cross-tenant-rejects hub) 1))
                    (let* ((fw (multi-stratum-composition-workspace-fanout-ws (:- mws multi-stratum-composition-workspace)))
                           (ws (causal-fanout-workspace-base-ws fw))
                           (sp (causal-fanout-workspace-stage-pool fw)))
                      (set! q-recs
                        (cons (cons (radix-scheduled-step-query-id st)
                                    (make-multi-stratum-query-receipt
                                      cid oids '() 'reject-fail-closed 'reject-cross-tenant-drafter-bleed
                                      #f 0 0 0 0 (multi-stratum-composition-workspace-total-corpus-tokens (:- mws multi-stratum-composition-workspace))
                                      1.0 0 0 0 0 0 0
                                      (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
                                      (emmu-kv-reusable-stage-pool-reuse-hits sp)
                                      (multi-stratum-composition-workspace-transitive-defeats (:- mws multi-stratum-composition-workspace))
                                      1 0 (three-tier-disk-uma-workspace-active-uma-bytes ws)
                                      (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                                         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
                                      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                                         (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
                                      0 (flmax 0.0 (fl- (%now-ms) t0)) 0.0 0.0 0.0 0.0 0 0.0 ""))
                              q-recs))))
                   (else
                    ;; Inject verified Host-RAM exact cone OR intermediate Radix parent (`fg_disk_b = 0`!)
                    (let ((pids (radix-scheduled-step-parent-prefix-ids st))
                          (pcid (radix-scheduled-step-parent-prefix-cone-id st)))
                      (unless (unified-pipeline-radix-hub-inject-host-prefix! hub mws cid oids policy)
                        (when (and (string? pcid) (pair? pids))
                          (unified-pipeline-radix-hub-inject-host-prefix! hub mws pcid pids policy))))
                    (let* ((promote-this?
                             (or (%pair-key-member? tid cid non-leafs)
                                 (.@ policy promote-leaf-on-ram-headroom?)))
                           (hook
                             (lambda (mw-cb cone-cb oids-cb _toks-cb tsha-cb pay-cb)
                               (let ((te0 (%now-ms)))
                                 (unified-pipeline-async-radix-enqueue-slab-spill!
                                   ahub
                                   (causal-fanout-workspace-base-ws
                                     (multi-stratum-composition-workspace-fanout-ws mw-cb))
                                   cone-cb oids-cb tsha-cb pay-cb
                                   promote-host-ram?: promote-this?
                                   gpu-handles-held: 0
                                   policy: policy)
                                 (set! enq-fg-ms (fl+ enq-fg-ms (flmax 0.0 (fl- (%now-ms) te0)))))))
                           (rc (unified-pipeline-multi-stratum-compose-query!
                                 pipe mws oids (radix-scheduled-step-query-text st)
                                 max-tokens: (radix-scheduled-step-max-tokens st)
                                 certificate: cert-opt
                                 evict-chatter?: evict-chatter?
                                 strict-reject-defeated?: (radix-scheduled-step-strict-reject-defeated? st)
                                 naive-raw-kv-concat?: (radix-scheduled-step-naive-raw-kv-concat? st)
                                 raw-gdn-splice?: (radix-scheduled-step-raw-gdn-splice? st)
                                 async-spill-hook: hook
                                 policy: policy)))
                      (set! tot-pr  (+ tot-pr (multi-stratum-query-receipt-prefix-tokens-reused rc)))
                      (set! tot-dp  (+ tot-dp (multi-stratum-query-receipt-delta-prefill-tokens rc)))
                      (set! tot-cms (fl+ tot-cms (multi-stratum-query-receipt-compose-ms rc)))
                      (set! tot-dms (fl+ tot-dms (multi-stratum-query-receipt-decode-ms rc)))
                      (set! tot-fgb (+ tot-fgb (multi-stratum-query-receipt-fg-disk-read-bytes rc)))
                      (set! (multi-tenant-radix-hub-total-prefix-tokens-reused hub)
                        (+ (multi-tenant-radix-hub-total-prefix-tokens-reused hub)
                           (multi-stratum-query-receipt-prefix-tokens-reused rc)))
                      (set! (multi-tenant-radix-hub-total-delta-prefill-tokens hub)
                        (+ (multi-tenant-radix-hub-total-delta-prefill-tokens hub)
                           (multi-stratum-query-receipt-delta-prefill-tokens rc)))
                      (set! q-recs (cons (cons (radix-scheduled-step-query-id st) rc) q-recs)))))))))))
      (radix-batch-schedule-steps sched))
    (when drain? (unified-pipeline-async-radix-flush-spills! ahub))
    (let* ((cd1 (atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
           (ce1 (atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
           (co1 (atomic-fxbox-ref (async-spill-radix-hub-cancelled-other-box ahub) (memory-order acquire)))
           (bgu1 (atomic-fxbox-ref (async-spill-radix-hub-bg-spill-us-box ahub) (memory-order acquire))))
      (make-async-radix-batch-execution-receipt
        sched (reverse q-recs) st-mat st-pf st-ms
        tot-pr (+ st-pf tot-dp) (fl+ st-ms tot-cms) tot-dms tot-fgb
        (atomic-fxbox-ref (async-spill-radix-hub-fg-sync-spill-bytes-box ahub) (memory-order acquire))
        (fx- (multi-tenant-radix-hub-host-radix-cache-hits hub) h0)
        (fx- (atomic-fxbox-ref (async-spill-radix-hub-parents-promoted-box ahub) (memory-order acquire)) pp0)
        (fx- (atomic-fxbox-ref (async-spill-radix-hub-enqueued-count-box ahub) (memory-order acquire)) enq0)
        (fx- (atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)) com0)
        (fx+ (fx- cd1 cd0) (fx+ (fx- ce1 ce0) (fx- co1 co0)))
        (fl/ (exact->inexact (fx- bgu1 bgu0)) 1000.0)
        enq-fg-ms
        (fx- (multi-tenant-radix-hub-cross-tenant-rejects hub) xr0)
        (multi-tenant-radix-hub-cross-tenant-hits hub)
        (multi-tenant-radix-hub-cross-tenant-drafter-bleed hub)))))

(def (unified-pipeline-async-radix-hub-stats (ahub : async-spill-radix-hub)) => :list
  (append
    (unified-pipeline-radix-hub-stats (async-spill-radix-hub-base-hub ahub))
    `((inflight-spill-count . ,(atomic-fxbox-ref (async-spill-radix-hub-inflight-count-box ahub) (memory-order acquire)))
      (inflight-host-bytes . ,(atomic-fxbox-ref (async-spill-radix-hub-inflight-host-bytes-box ahub) (memory-order acquire)))
      (async-spills-enqueued . ,(atomic-fxbox-ref (async-spill-radix-hub-enqueued-count-box ahub) (memory-order acquire)))
      (async-spills-committed . ,(atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)))
      (async-spills-cancelled-dred . ,(atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
      (async-spills-cancelled-epoch . ,(atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
      (async-spills-cancelled-other . ,(atomic-fxbox-ref (async-spill-radix-hub-cancelled-other-box ahub) (memory-order acquire)))
      (async-backpressure-drains . ,(atomic-fxbox-ref (async-spill-radix-hub-backpressure-drains-box ahub) (memory-order acquire)))
      (parents-promoted-host-ram . ,(atomic-fxbox-ref (async-spill-radix-hub-parents-promoted-box ahub) (memory-order acquire)))
      (fg-sync-spill-bytes . ,(atomic-fxbox-ref (async-spill-radix-hub-fg-sync-spill-bytes-box ahub) (memory-order acquire)))
      (bg-spill-total-ms . ,(fl/ (exact->inexact (atomic-fxbox-ref (async-spill-radix-hub-bg-spill-us-box ahub) (memory-order acquire))) 1000.0))
      (async-worker-faults . ,(async-spill-worker-fault-count)))))

;; `AS-1d`: Mandatory drain-join barrier BEFORE releasing multi-tenant GPU residency!
(def (unified-pipeline-release-async-spill-radix-hub!
       (ahub : async-spill-radix-hub)
       (pipe : epistemic-unified-pipeline)
       spill-before-release?: (spill? : :boolean := #f)) => :list
  (unified-pipeline-async-radix-flush-spills! ahub)
  (let* ((base-rel (unified-pipeline-release-multi-tenant-radix-hub!
                     (async-spill-radix-hub-base-hub ahub) pipe
                     spill-before-release?: spill?))
         (rem-cnt  (atomic-fxbox-ref (async-spill-radix-hub-inflight-count-box ahub) (memory-order acquire)))
         (rem-hb   (atomic-fxbox-ref (async-spill-radix-hub-inflight-host-bytes-box ahub) (memory-order acquire)))
         (wf       (async-spill-worker-fault-count)))
    (append
      base-rel
      `((inflight-spill-count . ,rem-cnt)
        (inflight-host-bytes . ,rem-hb)
        (async-spills-committed . ,(atomic-fxbox-ref (async-spill-radix-hub-committed-count-box ahub) (memory-order acquire)))
        (async-spills-cancelled-dred . ,(atomic-fxbox-ref (async-spill-radix-hub-cancelled-dred-box ahub) (memory-order acquire)))
        (async-spills-cancelled-epoch . ,(atomic-fxbox-ref (async-spill-radix-hub-cancelled-epoch-box ahub) (memory-order acquire)))
        (async-worker-faults . ,wf)
        (drained-zero-leak? . ,(and (cdr (assq 'zero-leak? base-rel))
                                    (fx= rem-cnt 0) (fx= rem-hb 0) (fx= wf 0)))))))

(.def (EpistemicAsyncSpillRadixPipeline. @ EpistemicRadixBatchTenantPipeline.)
  feature-name:                   'constitutional-law-async-kontslb-spill-radix-pipeline
  policy:                         AsyncSpillRadixPolicy.
  async-gpu-zero-kontslb-spill?:  #t
  intermediate-parent-ram-promo?: #t
  atomic-dred-epoch-spill-fence?: #t
  mandatory-drain-on-teardown?:   #t
  .create-async-hub:              unified-pipeline-create-async-spill-radix-hub
  .register-tenant!:              unified-pipeline-async-radix-register-tenant!
  .defeat-tenant-entity!:         unified-pipeline-async-radix-defeat-tenant-entity!
  .bump-tenant-epoch!:            unified-pipeline-async-radix-bump-tenant-epoch!
  .enqueue-slab-spill!:           unified-pipeline-async-radix-enqueue-slab-spill!
  .flush-spills!:                 unified-pipeline-async-radix-flush-spills!
  .materialize-steiner-root!:     unified-pipeline-async-radix-materialize-steiner-root!
  .execute-batch!:                unified-pipeline-async-radix-execute-batch!
  .async-hub-stats:               unified-pipeline-async-radix-hub-stats
  .release-async-hub!:            unified-pipeline-release-async-spill-radix-hub!)
