;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-topology-kv-tiered-eviction-closure
;;;
;;; Constitutional Law 28 — Hardware-Topology-Certified Exact `EMUU-KV` Accounting,
;;; Shannon Causal-Sparsity Conservation Boundary, & Autonomous Multi-Turn Bounded
;;; Host-RAM <-> NVMe `KONTSLB1` Spill-Before-Evict LRU Governance
;;; Runtime Closure (`EpistemicTopologyKvTieredEvictionPipeline.`).
;;;
;;; Extends `EpistemicAsyncSpillRadixPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `TopologyCertifiedKvAccountingAndTieredHostEvictionSafety.lean`
;;; and `IcsTopologyCertifiedKvAndTieredHostEvictionSpec.lean` (`40/40`, `0 sorry`, `0 axiom`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-async-spill-radix-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-topology-kv-tiered-eviction-policy
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss"
        "epistemic-multi-stratum-composition-closure.ss"
        "epistemic-radix-batch-tenant-closure.ss"
        "epistemic-async-spill-radix-closure.ss")

(export
  (struct-out tiered-host-eviction-hub)
  (struct-out tiered-host-batch-receipt)
  unified-pipeline-extract-topology-kv-profile
  unified-pipeline-certify-topology-kv-accounting
  unified-pipeline-create-tiered-host-eviction-hub
  unified-pipeline-tiered-host-register-tenant!
  unified-pipeline-tiered-host-promote-bounded!
  unified-pipeline-tiered-host-try-cold-reload!
  unified-pipeline-tiered-host-execute-batch!
  unified-pipeline-tiered-host-defeat-tenant-entity!
  unified-pipeline-tiered-host-bump-tenant-epoch!
  unified-pipeline-tiered-host-hub-stats
  unified-pipeline-release-tiered-host-eviction-hub!
  EpistemicTopologyKvTieredEvictionPipeline.)

;; ============================================================================
;; 1. Live Metal 3 Hardware-Topology KV Profile & Exact Certification (`TC-1a..1b`)
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

;; Extract exact per-layer descriptors + recurrent fixed bytes directly from live
;; compiled Metal 3 `gpu-program` + `ics-gpu-topology` (`0` hardcoded head counts!).
(def (unified-pipeline-extract-topology-kv-profile
       (pipe : epistemic-unified-pipeline)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.))
  => topology-kv-profile
  (let* ((drv    (epistemic-unified-pipeline-chat-drv pipe))
         (sess   (epistemic-chat-driver-sess drv))
         (prog   (model-session-graph sess))
         (ekv    (epistemic-unified-pipeline-ekv-sess pipe))
         (topo   (:- (epistemic-chat-ics-emmu-kv-topology-opt ekv) ics-gpu-topology))
         (layers (ics-gpu-topology-attn-layers topo))
         (nl     (vector-length layers))
         (seen   (make-hash-table))
         (descs  '())
         (r-ents (gpu-program-recur-entries prog))
         (rec-b  0))
    (do ((i 0 (fx+ i 1))) ((fx>= i nl))
      (using (ly (vector-ref layers i) :- ics-gpu-attn-layer-info)
        (unless (hash-key? seen ly.k-bid)
          (hash-put! seen ly.k-bid #t)
          (let ((dt-b (if (eq? ly.dtype 'f16) 2 4)))
            (set! descs
              (cons (make-topology-attn-layer-descriptor ly.h-kv ly.head-dim dt-b ly.swa-win)
                    descs))))))
    (for-each
      (lambda (e)
        (let ((bid (:- (vector-ref e 0) :fixnum)))
          (set! rec-b (+ rec-b (:- (gpu-prog-buf-byte-size prog bid) :fixnum)))))
      r-ents)
    (topology-kv-build-profile policy (reverse descs) rec-b)))

;; Cross-certify exact hardware-topology flat/virtual KV bytes against live
;; `ics-physical-emmu-kv-bundle-byte-size` (`0`-byte drift mandatory!).
(def (unified-pipeline-certify-topology-kv-accounting
       (pipe : epistemic-unified-pipeline)
       (total-corpus-tokens : :integer)
       (cone-tokens : :integer)
       claimed-global-bpt: (claimed-gbpt : :t := #f)
       claimed-flat-bytes: (claimed-flat : :t := #f)
       claimed-cone-bytes: (claimed-cone : :t := #f)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.))
  => topology-kv-accounting-certificate
  (let* ((drv   (epistemic-unified-pipeline-chat-drv pipe))
         (sess  (epistemic-chat-driver-sess drv))
         (prog  (model-session-graph sess))
         (ekv   (epistemic-unified-pipeline-ekv-sess pipe))
         (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt ekv) ics-gpu-topology))
         (prof  (unified-pipeline-extract-topology-kv-profile pipe policy: policy))
         (obs-b (ics-physical-emmu-kv-bundle-byte-size prog topo (:- cone-tokens :fixnum))))
    (topology-kv-certify-accounting
      policy prof total-corpus-tokens cone-tokens obs-b
      claimed-gbpt claimed-flat claimed-cone)))

;; ============================================================================
;; 2. Bounded Host-RAM <-> NVMe `KONTSLB1` Tiered Eviction Hub (`TC-1c..1d`)
;; ============================================================================

(defstruct tiered-host-eviction-hub
  ((async-hub               : async-spill-radix-hub)
   (max-host-bytes-per-ten  : :integer)
   (lru-seq-by-tenant       : :t)   ;; hash `tenant-id -> hash(cone-id -> fixnum access-seq)`
   (access-clock            : :fixnum)
   (host-evictions-total    : :fixnum)
   (spill-flushes-for-evict : :fixnum)
   (cold-disk-reloads       : :fixnum)
   (cold-disk-reload-bytes  : :integer)
   (cold-reload-rejects     : :fixnum)
   (peak-host-bytes-by-ten  : :t)   ;; hash `tenant-id -> integer peak host bytes`
   (cross-tenant-evict-bleed : :fixnum))
  transparent: #t
  final: #t)

(defstruct tiered-host-batch-receipt
  ((async-receipt           : async-radix-batch-execution-receipt)
   (host-evictions-delta    : :fixnum)
   (spill-flushes-delta     : :fixnum)
   (cold-disk-reloads-delta : :fixnum)
   (cold-reload-bytes-delta : :integer)
   (tenant-host-bytes-after : :list)  ;; alist `(tenant-id . bytes)`
   (tenant-peak-bytes       : :list)  ;; alist `(tenant-id . peak-bytes)`
   (all-tenants-within-cap? : :boolean))
  transparent: #t
  final: #t)

(def (unified-pipeline-create-tiered-host-eviction-hub
       max-host-radix-bytes-per-tenant: (max-host : :integer := +tiered-host-default-max-radix-bytes+)
       max-inflight-host-bytes: (max-inf : :integer := +async-spill-default-max-inflight-host-bytes+))
  => tiered-host-eviction-hub
  (let ((ahub (unified-pipeline-create-async-spill-radix-hub
                max-host-radix-bytes-per-tenant: max-host
                max-inflight-host-bytes: max-inf)))
    (make-tiered-host-eviction-hub
      ahub max-host (make-hash-table) 0 0 0 0 0 0 (make-hash-table) 0)))

(def (unified-pipeline-tiered-host-register-tenant!
       (thub : tiered-host-eviction-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (spine-text : :string)
       (entity-entries : :list)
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
       policy:                 (policy : :t := TopologyKvTieredEvictionPolicy.))
  => multi-stratum-composition-workspace
  (hash-put! (tiered-host-eviction-hub-lru-seq-by-tenant thub) tenant-id (make-hash-table))
  (hash-put! (tiered-host-eviction-hub-peak-host-bytes-by-ten thub) tenant-id 0)
  (unified-pipeline-async-radix-register-tenant!
    (tiered-host-eviction-hub-async-hub thub) pipe tenant-id spine-text entity-entries
    stratum-ranks: rank-alist stratum-offsets: offset-alist
    total-corpus-tokens: corpus-toks kv-slab-port: kport
    model-digest: mdig kv-dtype: kdt graph-epoch: gep
    max-uma-bytes: max-uma max-prefetch-host-bytes: max-ph
    direct-live-zero-dup?: dl? retain-tier1-snapshot?: ret?
    write-through-disk?: wt?))

(def (%next-lru-seq! (thub : tiered-host-eviction-hub)) => :fixnum
  (let ((n (fx+ (tiered-host-eviction-hub-access-clock thub) 1)))
    (set! (tiered-host-eviction-hub-access-clock thub) n)
    n))

(def (%tenant-lru-table (thub : tiered-host-eviction-hub) (tid : :string))
  (let ((outer (tiered-host-eviction-hub-lru-seq-by-tenant thub)))
    (or (hash-get outer tid)
        (let ((inner (make-hash-table)))
          (hash-put! outer tid inner)
          inner))))

(def (%touch-tenant-cone-lru! (thub : tiered-host-eviction-hub) (tid : :string) (cid : :string)) => :void
  (hash-put! (%tenant-lru-table thub tid) cid (%next-lru-seq! thub))
  (void))

(def (%tenant-current-host-bytes (thub : tiered-host-eviction-hub) (tid : :string)) => :integer
  (let* ((bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (outer (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub))
         (inner (hash-get outer tid))
         (tot   0))
    (when inner
      (hash-for-each
        (lambda (_k v)
          (set! tot (+ tot (tenant-radix-host-prefix-entry-host-bytes
                             (:- v tenant-radix-host-prefix-entry)))))
        inner))
    tot))

(def (%record-tenant-peak! (thub : tiered-host-eviction-hub) (tid : :string)) => :integer
  (let* ((cur  (%tenant-current-host-bytes thub tid))
         (pkht (tiered-host-eviction-hub-peak-host-bytes-by-ten thub))
         (prev (hash-ref pkht tid 0)))
    (when (> cur prev) (hash-put! pkht tid cur))
    cur))

(def (%collect-all-host-candidates
       (thub : tiered-host-eviction-hub)
       (ws-by-tenant : :t)) => :list
  ;; Collect candidates across ALL tenants so the pure policy proves strict isolation
  ;; (`[RED-NEG-TC-5]`), checking live NVMe `KONTSLB1` durability for each entry (`TC-1c`)!
  (let* ((bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (outer (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub))
         (acc   '()))
    (hash-for-each
      (lambda (tid inner)
        (let* ((mws   (hash-get ws-by-tenant tid))
               (ws    (and (multi-stratum-composition-workspace? mws)
                           (causal-fanout-workspace-base-ws
                             (multi-stratum-composition-workspace-fanout-ws
                               (:- mws multi-stratum-composition-workspace)))))
               (kport (and ws (three-tier-disk-uma-workspace-kv-slab-port ws)))
               (lru-t (%tenant-lru-table thub tid)))
          (hash-for-each
            (lambda (cid ent)
              (let* ((e    (:- ent tenant-radix-host-prefix-entry))
                     (seq  (hash-ref lru-t cid 0))
                     (on-d (and ws kport
                                (u8vector?
                                  ((.@ kport get-slab)
                                   (three-tier-workspace-make-slab-key
                                     ws cid (tenant-radix-host-prefix-entry-tokens-sha256 e)))))))
                (set! acc
                  (cons (make-host-radix-eviction-candidate
                          tid cid (tenant-radix-host-prefix-entry-host-bytes e) seq on-d)
                        acc))))
            inner)))
      outer)
    acc))

;; `TC-1c..1d`: Autonomous Spill-Before-Evict bounded Host-RAM promotion for `tenant-id`!
(def (unified-pipeline-tiered-host-promote-bounded!
       (thub : tiered-host-eviction-hub)
       (ws : three-tier-disk-uma-workspace)
       (cone-id : :string)
       (ordered-ids : :list)
       (tsha : :string)
       (raw : :u8vector)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.))
  => :boolean
  (let* ((ahub  (tiered-host-eviction-hub-async-hub thub))
         (bhub  (async-spill-radix-hub-base-hub ahub))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (cap   (tiered-host-eviction-hub-max-host-bytes-per-ten thub))
         (sz    (u8vector-length raw)))
    (let attempt ((flushed? #f))
      (let* ((cands (%collect-all-host-candidates thub ws-ht))
             (plan  (tiered-host-plan-lru-eviction policy tid cone-id sz cap cands)))
        (cond
          ((and (not (host-radix-eviction-plan-admitted? plan))
                (host-radix-eviction-plan-needs-spill-flush? plan)
                (not flushed?))
           ;; Spill-Before-Evict barrier (`TC-1c`): flush in-flight async spills to NVMe FIRST,
           ;; then re-evaluate durability-backed LRU eviction!
           (unified-pipeline-async-radix-flush-spills! ahub)
           (set! (tiered-host-eviction-hub-spill-flushes-for-evict thub)
             (fx+ (tiered-host-eviction-hub-spill-flushes-for-evict thub) 1))
           (attempt #t))
          ((not (host-radix-eviction-plan-admitted? plan))
           #f)
          (else
           (let* ((inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
                  (lru-t (%tenant-lru-table thub tid))
                  (mws   (hash-get ws-ht tid))
                  (vics  (host-radix-eviction-plan-victim-cone-ids plan)))
             (when (pair? vics)
               (when inner
                 (for-each
                   (lambda (vcid)
                     (when (hash-get inner vcid)
                       (hash-remove! inner vcid)
                       (hash-remove! lru-t vcid)
                       (set! (tiered-host-eviction-hub-host-evictions-total thub)
                         (fx+ (tiered-host-eviction-hub-host-evictions-total thub) 1))))
                   vics))
               ;; Evict victims from `tid`'s fanout pool too so subsequent revisits
               ;; cleanly exercise NVMe `KONTSLB1` cold reload (`0` hidden host copies!).
               (when (multi-stratum-composition-workspace? mws)
                 (let ((fw (multi-stratum-composition-workspace-fanout-ws
                             (:- mws multi-stratum-composition-workspace))))
                   (fanout-pool-evict-ids! (causal-fanout-workspace-pool-box fw) vics)))))
           (let ((ok? (unified-pipeline-radix-hub-store-host-prefix! bhub ws cone-id ordered-ids tsha raw)))
             (when ok?
               (%touch-tenant-cone-lru! thub tid cone-id)
               (%record-tenant-peak! thub tid))
             ok?)))))))

;; `TC-1d`: Transparent Cold NVMe `KONTSLB1` Reload (when evicted from Host-RAM) with strict
;; `(tenant, epoch, DRed, tokens_sha256)` fence verification + bounded Host-RAM re-promotion!
(def (unified-pipeline-tiered-host-try-cold-reload!
       (thub : tiered-host-eviction-hub)
       (mws : multi-stratum-composition-workspace)
       (cone-id : :string)
       (ordered-ids : :list)
       repromote?: (repromote? : :boolean := #t)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.))
  => :boolean
  (let* ((ahub  (tiered-host-eviction-hub-async-hub thub))
         (bhub  (async-spill-radix-hub-base-hub ahub))
         (fw    (multi-stratum-composition-workspace-fanout-ws mws))
         (ws    (causal-fanout-workspace-base-ws fw))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (ep    (three-tier-disk-uma-workspace-graph-epoch ws))
         (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
         (kport (three-tier-disk-uma-workspace-kv-slab-port ws))
         (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid)))
    (cond
      ((and inner (hash-get inner cone-id))
       ;; Already hot in Host-RAM — touch LRU and return `#f` (not a cold disk reload).
       (%touch-tenant-cone-lru! thub tid cone-id)
       #f)
      ((not kport) #f)
      ((not (tiered-host-allow-cold-disk-reload?
              policy tid cone-id ep defs tid cone-id ep ordered-ids))
       (set! (tiered-host-eviction-hub-cold-reload-rejects thub)
         (fx+ (tiered-host-eviction-hub-cold-reload-rejects thub) 1))
       #f)
      (else
       (let* ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
              (ctoks (let lp ((r ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
                       (if (null? r) acc
                         (lp (cdr r) (append acc (hash-ref etht (:- (car r) :string) '()))))))
              (tsha  (ics-anchor-tokens-sha256-hex ctoks))
              (skey  (three-tier-workspace-make-slab-key ws cone-id tsha))
              (raw   ((.@ kport get-slab) skey)))
         (if (not (u8vector? raw))
           #f
           (let ((sz (u8vector-length raw)))
             (set! (tiered-host-eviction-hub-cold-disk-reloads thub)
               (fx+ (tiered-host-eviction-hub-cold-disk-reloads thub) 1))
             (set! (tiered-host-eviction-hub-cold-disk-reload-bytes thub)
               (+ (tiered-host-eviction-hub-cold-disk-reload-bytes thub) sz))
             (when repromote?
               (unified-pipeline-tiered-host-promote-bounded!
                 thub ws cone-id ordered-ids tsha raw policy: policy))
             #t)))))))

(def (unified-pipeline-tiered-host-defeat-tenant-entity!
       (thub : tiered-host-eviction-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (entity-id : :string)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.)) => :fixnum
  (let* ((ahub (tiered-host-eviction-hub-async-hub thub))
         (ev   (unified-pipeline-async-radix-defeat-tenant-entity!
                 ahub pipe tenant-id entity-id policy: policy))
         (bhub (async-spill-radix-hub-base-hub ahub))
         (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tenant-id))
         (lru-t (%tenant-lru-table thub tenant-id))
         (stale '()))
    (hash-for-each
      (lambda (cid _seq)
        (unless (and inner (hash-get inner cid))
          (set! stale (cons cid stale))))
      lru-t)
    (for-each (lambda (cid) (hash-remove! lru-t cid)) stale)
    ev))

(def (unified-pipeline-tiered-host-bump-tenant-epoch!
       (thub : tiered-host-eviction-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.)) => :fixnum
  (hash-put! (tiered-host-eviction-hub-lru-seq-by-tenant thub) tenant-id (make-hash-table))
  (unified-pipeline-async-radix-bump-tenant-epoch!
    (tiered-host-eviction-hub-async-hub thub) pipe tenant-id))

;; Execute a multi-turn multi-tenant batch under strict bounded Host-RAM spill-before-evict
;; LRU + transparent cold NVMe `KONTSLB1` reload!
(def (unified-pipeline-tiered-host-execute-batch!
       (thub : tiered-host-eviction-hub)
       (pipe : epistemic-unified-pipeline)
       (query-specs : :list)
       certificate: (cert-opt : :t := #f)
       evict-chatter?: (evict-chatter? : :boolean := #f)
       drain-at-batch-end?: (drain? : :boolean := #t)
       policy: (policy : :t := TopologyKvTieredEvictionPolicy.))
  => tiered-host-batch-receipt
  (let* ((ahub  (tiered-host-eviction-hub-async-hub thub))
         (bhub  (async-spill-radix-hub-base-hub ahub))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (ev0   (tiered-host-eviction-hub-host-evictions-total thub))
         (fl0   (tiered-host-eviction-hub-spill-flushes-for-evict thub))
         (cr0   (tiered-host-eviction-hub-cold-disk-reloads thub))
         (cb0   (tiered-host-eviction-hub-cold-disk-reload-bytes thub))
         (specs-fn
           (lambda (tid entity-ids)
             (let ((mws (hash-get ws-ht tid)))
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
             (let ((mws (hash-get ws-ht tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (three-tier-disk-uma-workspace-defeated-ids
                   (causal-fanout-workspace-base-ws
                     (multi-stratum-composition-workspace-fanout-ws
                       (:- mws multi-stratum-composition-workspace))))
                 '()))))
         (spine-fn
           (lambda (tid)
             (let ((mws (hash-get ws-ht tid)))
               (if (multi-stratum-composition-workspace? mws)
                 (length (three-tier-disk-uma-workspace-spine-tokens
                           (causal-fanout-workspace-base-ws
                             (multi-stratum-composition-workspace-fanout-ws
                               (:- mws multi-stratum-composition-workspace)))))
                 0))))
         (sched (radix-schedule-multi-cone-batch policy query-specs specs-fn defs-fn spine-fn)))
    ;; Transparent cold reload check for scheduled steps before Law 27 async execution.
    (for-each
      (lambda (st)
        (when (and (eq? (radix-scheduled-step-step-kind st) 'query-execute)
                   (not (radix-scheduled-step-cross-tenant-hijack? st))
                   (not (radix-scheduled-step-cross-tenant-drafter-bleed? st)))
          (let* ((tid  (radix-scheduled-step-tenant-id st))
                 (cid  (radix-scheduled-step-cone-id st))
                 (oids (radix-scheduled-step-ordered-ids st))
                 (mws  (hash-get ws-ht tid)))
            (when (multi-stratum-composition-workspace? mws)
              (let ((mw (:- mws multi-stratum-composition-workspace)))
                (unless (unified-pipeline-tiered-host-try-cold-reload!
                          thub mw cid oids repromote?: #t policy: policy)
                  ;; Also check parent prefix if evicted from Host-RAM!
                  (let ((pcid (radix-scheduled-step-parent-prefix-cone-id st))
                        (pids (radix-scheduled-step-parent-prefix-ids st)))
                    (when (and (string? pcid) (pair? pids))
                      (unified-pipeline-tiered-host-try-cold-reload!
                        thub mw pcid pids repromote?: #t policy: policy)))))))))
      (radix-batch-schedule-steps sched))
    ;; Execute via inherited Law 27 async pipeline!
    (let ((arec (unified-pipeline-async-radix-execute-batch!
                  ahub pipe query-specs
                  certificate: cert-opt evict-chatter?: evict-chatter?
                  drain-at-batch-end?: drain? policy: policy)))
      ;; Post-step autonomous bounded Host-RAM enforcement: touch LRU for any hot entries,
      ;; AND promote any newly computed query cone that overflowed `cap` during the batch via
      ;; spill-before-evict LRU eviction strictly scoped per tenant (`TC-1c..1d`)!
      (hash-for-each
        (lambda (tid _mws)
          (let ((inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
                (lru-t (%tenant-lru-table thub tid)))
            (when inner
              (hash-for-each
                (lambda (cid _ent)
                  (unless (hash-key? lru-t cid) (%touch-tenant-cone-lru! thub tid cid)))
                inner))))
        ws-ht)
      (for-each
        (lambda (st)
          (when (and (eq? (radix-scheduled-step-step-kind st) 'query-execute)
                     (not (radix-scheduled-step-cross-tenant-hijack? st))
                     (not (radix-scheduled-step-cross-tenant-drafter-bleed? st)))
            (let* ((tid   (radix-scheduled-step-tenant-id st))
                   (cid   (radix-scheduled-step-cone-id st))
                   (oids  (radix-scheduled-step-ordered-ids st))
                   (mws   (hash-get ws-ht tid))
                   (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid)))
              (when (and (multi-stratum-composition-workspace? mws)
                         (not (and inner (hash-get inner cid))))
                (let* ((mw    (:- mws multi-stratum-composition-workspace))
                       (ws    (causal-fanout-workspace-base-ws
                                (multi-stratum-composition-workspace-fanout-ws mw)))
                       (kport (three-tier-disk-uma-workspace-kv-slab-port ws))
                       (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
                       (ep    (three-tier-disk-uma-workspace-graph-epoch ws)))
                  (when (and kport
                             (tiered-host-allow-cold-disk-reload?
                               policy tid cid ep defs tid cid ep oids))
                    ;; Ensure its async spill finished committing to NVMe before promoting.
                    (let* ((etht  (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
                           (ctoks (let lp ((r oids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
                                    (if (null? r) acc
                                      (lp (cdr r) (append acc (hash-ref etht (:- (car r) :string) '()))))))
                           (tsha  (ics-anchor-tokens-sha256-hex ctoks))
                           (skey  (three-tier-workspace-make-slab-key ws cid tsha))
                           (raw   (or ((.@ kport get-slab) skey)
                                      (begin (unified-pipeline-async-radix-flush-spills! ahub)
                                             ((.@ kport get-slab) skey)))))
                      (when (u8vector? raw)
                        (unified-pipeline-tiered-host-promote-bounded!
                          thub ws cid oids tsha raw policy: policy)))))))))
        (radix-batch-schedule-steps sched))
      (hash-for-each
        (lambda (tid mws)
          (let* ((mw    (:- mws multi-stratum-composition-workspace))
                 (ws    (causal-fanout-workspace-base-ws
                          (multi-stratum-composition-workspace-fanout-ws mw)))
                 (inner (hash-get (multi-tenant-radix-hub-host-radix-cache-by-tenant bhub) tid))
                 (lru-t (%tenant-lru-table thub tid)))
            (%record-tenant-peak! thub tid)
            (when (and inner
                       (> (%tenant-current-host-bytes thub tid)
                          (tiered-host-eviction-hub-max-host-bytes-per-ten thub)))
              (unified-pipeline-tiered-host-promote-bounded!
                thub ws "__rebalance_noop__" '() "" (make-u8vector 0) policy: policy)
              (hash-remove! inner "__rebalance_noop__")
              (hash-remove! lru-t "__rebalance_noop__"))))
        ws-ht)
      (let ((cur-al '())
            (pk-al  '())
            (all-ok? #t)
            (cap    (tiered-host-eviction-hub-max-host-bytes-per-ten thub)))
        (hash-for-each
          (lambda (tid _mws)
            (let ((cb (%tenant-current-host-bytes thub tid))
                  (pb (hash-ref (tiered-host-eviction-hub-peak-host-bytes-by-ten thub) tid 0)))
              (when (> cb cap) (set! all-ok? #f))
              (set! cur-al (cons (cons tid cb) cur-al))
              (set! pk-al  (cons (cons tid pb) pk-al))))
          ws-ht)
        (make-tiered-host-batch-receipt
          arec
          (fx- (tiered-host-eviction-hub-host-evictions-total thub) ev0)
          (fx- (tiered-host-eviction-hub-spill-flushes-for-evict thub) fl0)
          (fx- (tiered-host-eviction-hub-cold-disk-reloads thub) cr0)
          (- (tiered-host-eviction-hub-cold-disk-reload-bytes thub) cb0)
          cur-al pk-al all-ok?)))))

(def (unified-pipeline-tiered-host-hub-stats (thub : tiered-host-eviction-hub)) => :list
  (let* ((base  (unified-pipeline-async-radix-hub-stats (tiered-host-eviction-hub-async-hub thub)))
         (bhub  (async-spill-radix-hub-base-hub (tiered-host-eviction-hub-async-hub thub)))
         (ws-ht (multi-tenant-radix-hub-tenants-by-id bhub))
         (cur-al '())
         (pk-al  '()))
    (hash-for-each
      (lambda (tid _mws)
        (set! cur-al (cons (cons tid (%tenant-current-host-bytes thub tid)) cur-al))
        (set! pk-al  (cons (cons tid (hash-ref (tiered-host-eviction-hub-peak-host-bytes-by-ten thub) tid 0)) pk-al)))
      ws-ht)
    (append
      base
      `((max-host-bytes-per-tenant . ,(tiered-host-eviction-hub-max-host-bytes-per-ten thub))
        (host-evictions-total . ,(tiered-host-eviction-hub-host-evictions-total thub))
        (spill-flushes-for-evict . ,(tiered-host-eviction-hub-spill-flushes-for-evict thub))
        (cold-disk-reloads . ,(tiered-host-eviction-hub-cold-disk-reloads thub))
        (cold-disk-reload-bytes . ,(tiered-host-eviction-hub-cold-disk-reload-bytes thub))
        (cold-reload-rejects . ,(tiered-host-eviction-hub-cold-reload-rejects thub))
        (cross-tenant-evict-bleed . ,(tiered-host-eviction-hub-cross-tenant-evict-bleed thub))
        (tenant-host-bytes . ,cur-al)
        (tenant-peak-host-bytes . ,pk-al)))))

(def (unified-pipeline-release-tiered-host-eviction-hub!
       (thub : tiered-host-eviction-hub)
       (pipe : epistemic-unified-pipeline)
       spill-before-release?: (spill? : :boolean := #f)) => :list
  (let* ((rel (unified-pipeline-release-async-spill-radix-hub!
                (tiered-host-eviction-hub-async-hub thub) pipe
                spill-before-release?: spill?)))
    (hash-clear! (tiered-host-eviction-hub-lru-seq-by-tenant thub))
    (append
      rel
      `((host-evictions-total . ,(tiered-host-eviction-hub-host-evictions-total thub))
        (spill-flushes-for-evict . ,(tiered-host-eviction-hub-spill-flushes-for-evict thub))
        (cold-disk-reloads . ,(tiered-host-eviction-hub-cold-disk-reloads thub))
        (cold-disk-reload-bytes . ,(tiered-host-eviction-hub-cold-disk-reload-bytes thub))
        (cold-reload-rejects . ,(tiered-host-eviction-hub-cold-reload-rejects thub))
        (cross-tenant-evict-bleed . ,(tiered-host-eviction-hub-cross-tenant-evict-bleed thub))))))

(.def (EpistemicTopologyKvTieredEvictionPipeline. @ EpistemicAsyncSpillRadixPipeline.)
  feature-name:                    'constitutional-law-topology-kv-tiered-host-eviction
  policy:                          TopologyKvTieredEvictionPolicy.
  hardware-topology-certified-kv?: #t
  shannon-dense-lower-bound?:      #t
  bounded-host-ram-lru-eviction?:  #t
  spill-before-evict-durability?:  #t
  .extract-topology-kv-profile:    unified-pipeline-extract-topology-kv-profile
  .certify-topology-kv:            unified-pipeline-certify-topology-kv-accounting
  .create-tiered-host-hub:         unified-pipeline-create-tiered-host-eviction-hub
  .register-tiered-tenant!:        unified-pipeline-tiered-host-register-tenant!
  .promote-host-bounded!:          unified-pipeline-tiered-host-promote-bounded!
  .try-cold-disk-reload!:          unified-pipeline-tiered-host-try-cold-reload!
  .execute-tiered-batch!:          unified-pipeline-tiered-host-execute-batch!
  .tiered-hub-stats:               unified-pipeline-tiered-host-hub-stats
  .release-tiered-hub!:            unified-pipeline-release-tiered-host-eviction-hub!)
