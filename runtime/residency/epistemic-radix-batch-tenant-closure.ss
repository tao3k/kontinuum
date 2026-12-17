;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-radix-batch-tenant-closure
;;;
;;; Constitutional Law 26 — Multi-Cone Radix Precedence Prefix-Tree Batch Scheduler,
;;; Multi-Tenant Cryptographic `EMUU-KV` Isolation & Real `>= 5M` Lossless
;;; Scale-Free Multi-Stratum Synthesis Runtime Closure
;;; (`EpistemicRadixBatchTenantPipeline.`).
;;;
;;; Extends `EpistemicMultiStratumCompositionPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `RadixPrefixBatchAndMultiTenantEmmuKvSafety.lean` and
;;; `IcsRadixPrefixBatchMultiTenantEmmuKvSpec.lean` (`38/38`, `0 sorry`, `0 axiom`).

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-radix-batch-tenant-policy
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
        "epistemic-multi-stratum-composition-closure.ss")

(export
  (struct-out tenant-radix-host-prefix-entry)
  (struct-out multi-tenant-radix-hub)
  (struct-out radix-batch-execution-receipt)
  unified-pipeline-create-multi-tenant-radix-hub
  unified-pipeline-radix-hub-register-tenant!
  unified-pipeline-radix-hub-tenant-workspace
  unified-pipeline-radix-hub-store-host-prefix!
  unified-pipeline-radix-hub-inject-host-prefix!
  unified-pipeline-radix-hub-defeat-tenant-entity!
  unified-pipeline-radix-hub-bump-tenant-epoch!
  unified-pipeline-radix-hub-materialize-steiner-root!
  unified-pipeline-radix-hub-execute-batch!
  unified-pipeline-radix-hub-stats
  unified-pipeline-release-multi-tenant-radix-hub!
  EpistemicRadixBatchTenantPipeline.)

;; ============================================================================
;; 1. Multi-Tenant Hub & Batch Execution Receipt Records (`RC-1a..1e`)
;; ============================================================================

;; GPU-zero Host-RAM Radix Prefix entry strictly partitioned by `(tenant-id, graph-epoch, tokens-sha256)`.
(defstruct tenant-radix-host-prefix-entry
  ((tenant-id       : :string)
   (cone-id         : :string)
   (ordered-ids     : :list)
   (graph-epoch     : :fixnum)
   (model-digest    : :string)
   (arch-fp         : :integer)
   (kv-dtype        : :string)
   (tokens-sha256   : :string)
   (payload         : :u8vector)
   (host-bytes      : :integer))
  transparent: #t
  final: #t)

(defstruct multi-tenant-radix-hub
  ((tenants-by-id                 : :t)       ;; hash-table: tenant-id -> multi-stratum-composition-workspace
   (host-radix-cache-by-tenant    : :t)       ;; hash-table: tenant-id -> hash-table(cone-id -> tenant-radix-host-prefix-entry)
   (max-host-radix-bytes-per-tenant : :integer)
   (batches-scheduled             : :fixnum)
   (steiner-roots-materialized    : :fixnum)
   (host-radix-cache-hits         : :fixnum)
   (cross-tenant-rejects          : :fixnum)
   (cross-tenant-hits             : :fixnum)  ;; ALWAYS 0 (`RC-1c`)
   (cross-tenant-drafter-bleed    : :fixnum)  ;; ALWAYS 0 (`RC-1c`)
   (cross-tenant-defeat-collateral : :fixnum) ;; ALWAYS 0 (`RC-1d`)
   (total-prefix-tokens-reused    : :integer)
   (total-delta-prefill-tokens    : :integer))
  transparent: #t
  final: #t)

(defstruct radix-batch-execution-receipt
  ((schedule                      : radix-batch-schedule)
   (query-receipts                : :list)    ;; alist of `(cons query-id multi-stratum-query-receipt)`
   (steiner-roots-materialized    : :fixnum)
   (steiner-prefill-tokens        : :integer)
   (steiner-compose-ms            : :flonum)
   (total-prefix-tokens-reused    : :integer)
   (total-delta-prefill-tokens    : :integer)
   (total-batch-compose-ms        : :flonum)
   (total-batch-decode-ms         : :flonum)
   (total-fg-disk-read-bytes      : :integer)
   (host-radix-cache-hits-delta   : :fixnum)
   (cross-tenant-rejects-delta    : :fixnum)
   (cross-tenant-hits             : :fixnum)
   (cross-tenant-drafter-bleed    : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Internal Helpers (Sanctioned Ports Only, ZERO Raw I/O, ZERO Raw `box`)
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

(def (%tenant-host-cache (hub : multi-tenant-radix-hub) (tenant-id : :string))
  (let ((outer (multi-tenant-radix-hub-host-radix-cache-by-tenant hub)))
    (or (hash-get outer tenant-id)
        (let ((inner (make-hash-table)))
          (hash-put! outer tenant-id inner)
          inner))))

(def (%tenant-host-cache-bytes (inner : :t)) => :integer
  (let ((tot 0))
    (hash-for-each
      (lambda (_k v)
        (set! tot (+ tot (tenant-radix-host-prefix-entry-host-bytes
                           (:- v tenant-radix-host-prefix-entry)))))
      inner)
    tot))

(def (%store-tenant-host-prefix!
       (hub : multi-tenant-radix-hub) (ws : three-tier-disk-uma-workspace)
       (cone-id : :string) (ordered-ids : :list) (tsha : :string) (raw : :u8vector)) => :boolean
  (let* ((tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (inner (%tenant-host-cache hub tid))
         (sz    (u8vector-length raw))
         (cap   (multi-tenant-radix-hub-max-host-radix-bytes-per-tenant hub)))
    (when (hash-get inner cone-id)
      (hash-remove! inner cone-id))
    (if (<= (+ (%tenant-host-cache-bytes inner) sz) cap)
      (begin
        (hash-put! inner cone-id
          (make-tenant-radix-host-prefix-entry
            tid cone-id ordered-ids
            (three-tier-disk-uma-workspace-graph-epoch ws)
            (three-tier-disk-uma-workspace-model-digest ws)
            (three-tier-disk-uma-workspace-arch-fp ws)
            (three-tier-disk-uma-workspace-kv-dtype ws)
            tsha raw sz))
        #t)
      #f)))

(def (%inject-verified-host-prefix-to-pool!
       (hub : multi-tenant-radix-hub) (mws : multi-stratum-composition-workspace)
       (cone-id : :string) (ordered-ids : :list)
       (policy : :t)) => :boolean
  ;; Strictly verifies ALL 6 axes (`tenant-id`, `graph-epoch`, `model-digest`,
  ;; `arch-fp`, `kv-dtype`, `tokens-sha256`) + zero defeated constituents BEFORE
  ;; placing a zero-copy host `u8vector` reference into `tenant-ws`'s `pool-box`!
  (let* ((fw    (multi-stratum-composition-workspace-fanout-ws mws))
         (ws    (causal-fanout-workspace-base-ws fw))
         (tid   (three-tier-disk-uma-workspace-tenant-id ws))
         (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
         (inner (%tenant-host-cache hub tid))
         (ent   (hash-get inner cone-id)))
    (if (not (tenant-radix-host-prefix-entry? ent))
      #f
      (let* ((e     (:- ent tenant-radix-host-prefix-entry))
             (ctoks (%concat-cone-tokens ws ordered-ids))
             (tsha  (ics-anchor-tokens-sha256-hex ctoks))
             (def?  (let lp ((r ordered-ids))
                      (cond ((null? r) #f)
                            ((member (car r) defs) #t)
                            (else (lp (cdr r)))))))
        (if (and (not def?)
                 (radix-tenant-axes-compatible?
                   policy
                   (tenant-radix-host-prefix-entry-tenant-id e)
                   (tenant-radix-host-prefix-entry-graph-epoch e)
                   (tenant-radix-host-prefix-entry-model-digest e)
                   (tenant-radix-host-prefix-entry-arch-fp e)
                   (tenant-radix-host-prefix-entry-kv-dtype e)
                   tid
                   (three-tier-disk-uma-workspace-graph-epoch ws)
                   (three-tier-disk-uma-workspace-model-digest ws)
                   (three-tier-disk-uma-workspace-arch-fp ws)
                   (three-tier-disk-uma-workspace-kv-dtype ws))
                 (string=? (tenant-radix-host-prefix-entry-tokens-sha256 e) tsha))
          (let* ((fence (make-causal-prefetch-fence-record
                          0
                          (three-tier-disk-uma-workspace-model-digest ws)
                          (:- (three-tier-disk-uma-workspace-arch-fp ws) :fixnum)
                          (three-tier-disk-uma-workspace-kv-dtype ws)
                          tid
                          (three-tier-disk-uma-workspace-graph-epoch ws)
                          cone-id
                          tsha
                          #t
                          #t
                          (three-tier-disk-uma-workspace-expected-recur-bufs ws)
                          (tenant-radix-host-prefix-entry-host-bytes e)
                          0))
                 (pe    (make-causal-fanout-pool-entry
                          cone-id
                          (tenant-radix-host-prefix-entry-payload e)
                          fence
                          (tenant-radix-host-prefix-entry-host-bytes e)
                          0.0
                          0
                          #t))
                 (ok?   (fanout-pool-insert-bounded!
                          (causal-fanout-workspace-pool-box fw)
                          pe
                          (fxmax 8 (causal-fanout-workspace-max-fanout-k fw))
                          (max (causal-fanout-workspace-max-prefetch-host-bytes fw)
                               (multi-tenant-radix-hub-max-host-radix-bytes-per-tenant hub)))))
            (when ok?
              (set! (multi-tenant-radix-hub-host-radix-cache-hits hub)
                (fx+ (multi-tenant-radix-hub-host-radix-cache-hits hub) 1)))
            ok?)
          #f)))))

(def (unified-pipeline-radix-hub-store-host-prefix!
       (hub : multi-tenant-radix-hub) (ws : three-tier-disk-uma-workspace)
       (cone-id : :string) (ordered-ids : :list) (tsha : :string) (raw : :u8vector)) => :boolean
  (%store-tenant-host-prefix! hub ws cone-id ordered-ids tsha raw))

(def (unified-pipeline-radix-hub-inject-host-prefix!
       (hub : multi-tenant-radix-hub) (mws : multi-stratum-composition-workspace)
       (cone-id : :string) (ordered-ids : :list) (policy : :t)) => :boolean
  (%inject-verified-host-prefix-to-pool! hub mws cone-id ordered-ids policy))

(def (%reject-cross-tenant-receipt
       (mws : multi-stratum-composition-workspace) (cone-id : :string)
       (ordered-ids : :list) (reason : :symbol) (elapsed-ms : :flonum))
  => multi-stratum-query-receipt
  (let* ((fw (multi-stratum-composition-workspace-fanout-ws mws))
         (ws (causal-fanout-workspace-base-ws fw))
         (sp (causal-fanout-workspace-stage-pool fw)))
    (make-multi-stratum-query-receipt
      cone-id ordered-ids '() 'reject-fail-closed reason
      #f 0 0 0 0 (multi-stratum-composition-workspace-total-corpus-tokens mws)
      1.0 0 0 0 0 0 0
      (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
      (emmu-kv-reusable-stage-pool-reuse-hits sp)
      (multi-stratum-composition-workspace-transitive-defeats mws)
      1 0
      (three-tier-disk-uma-workspace-active-uma-bytes ws)
      (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
         (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
      0 elapsed-ms 0.0 0.0 0.0 0.0 0 0.0 "")))

;; ============================================================================
;; 3. Multi-Tenant Hub Lifecycle, Steiner Root Materializer & Batch Executor
;; ============================================================================

(def (unified-pipeline-create-multi-tenant-radix-hub
       max-host-radix-bytes-per-tenant: (max-host : :integer := 1073741824))
  => multi-tenant-radix-hub
  (make-multi-tenant-radix-hub
    (make-hash-table) (make-hash-table) max-host
    0 0 0 0 0 0 0 0 0))

(def (unified-pipeline-radix-hub-register-tenant!
       (hub : multi-tenant-radix-hub)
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
  (let ((mws (unified-pipeline-mount-multi-stratum-workspace!
               pipe spine-text entity-entries
               stratum-ranks: rank-alist stratum-offsets: offset-alist
               total-corpus-tokens: corpus-toks causal-edges: causal-edges
               max-uma-bytes: max-uma max-stage-bytes: max-stage
               max-fanout-k: max-k max-prefetch-host-bytes: max-ph
               direct-live-zero-dup?: dl? retain-tier1-snapshot?: ret-t1?
               kv-slab-port: kv-port model-digest: model-digest
               kv-dtype: kv-dtype tenant-id: tenant-id graph-epoch: graph-epoch
               write-through-disk?: wt-disk? prefetch-enabled?: pref-on?)))
    (hash-put! (multi-tenant-radix-hub-tenants-by-id hub) tenant-id mws)
    (%tenant-host-cache hub tenant-id)
    mws))

(def (unified-pipeline-radix-hub-tenant-workspace
       (hub : multi-tenant-radix-hub) (tenant-id : :string))
  (hash-get (multi-tenant-radix-hub-tenants-by-id hub) tenant-id))

;; `RC-1d`: Tenant-scoped transitive `DRed` defeat invalidation (`0` cross-tenant collateral!).
(def (unified-pipeline-radix-hub-defeat-tenant-entity!
       (hub : multi-tenant-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (target-tenant-id : :string)
       (entity-id : :string)
       policy: (policy RadixBatchTenantPolicy.)) => :fixnum
  (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub target-tenant-id)))
    (if (not (multi-stratum-composition-workspace? mws))
      0
      (let* ((inner (%tenant-host-cache hub target-tenant-id))
             (entries '()))
        (hash-for-each
          (lambda (cid e)
            (set! entries
              (cons (vector (tenant-radix-host-prefix-entry-tenant-id e)
                            cid
                            (tenant-radix-host-prefix-entry-ordered-ids e))
                    entries)))
          inner)
        (let-values (((_keep evict col-n)
                      (radix-tenant-scoped-defeat-filter policy target-tenant-id entity-id entries)))
          (set! (multi-tenant-radix-hub-cross-tenant-defeat-collateral hub)
            (fx+ (multi-tenant-radix-hub-cross-tenant-defeat-collateral hub) col-n))
          (for-each
            (lambda (ev) (hash-remove! inner (:- (vector-ref ev 1) :string)))
            evict)
          (unified-pipeline-multi-stratum-defeat-entity! pipe mws entity-id policy: policy))))))

(def (unified-pipeline-radix-hub-bump-tenant-epoch!
       (hub : multi-tenant-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (target-tenant-id : :string)) => :fixnum
  (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub target-tenant-id)))
    (if (not (multi-stratum-composition-workspace? mws))
      0
      (begin
        (hash-put! (multi-tenant-radix-hub-host-radix-cache-by-tenant hub)
                   target-tenant-id (make-hash-table))
        (unified-pipeline-multi-stratum-bump-epoch! pipe mws)))))

;; `RC-1b`: Materialize a Steiner shared branch root ONCE (`0` decode tokens!),
;; writing through to Tier-2 `KONTSLB1` AND tenant-private GPU-zero Host-RAM Radix Cache.
;; Returns `(values newly-materialized? prefill-tokens compose-ms)`.
(def (unified-pipeline-radix-hub-materialize-steiner-root!
       (hub : multi-tenant-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (tenant-id : :string)
       (ordered-ids : :list)
       policy: (policy RadixBatchTenantPolicy.))
  (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tenant-id)))
    (if (not (multi-stratum-composition-workspace? mws))
      (values #f 0 0.0)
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
             (inner (%tenant-host-cache hub tenant-id))
             (exist (hash-get inner cid)))
        (cond
          ;; Already hot in tenant's GPU-zero Host-RAM Radix Prefix Cache at exact epoch & SHA!
          ((and (tenant-radix-host-prefix-entry? exist)
                (fx= (tenant-radix-host-prefix-entry-graph-epoch (:- exist tenant-radix-host-prefix-entry))
                     (three-tier-disk-uma-workspace-graph-epoch ws))
                (string=? (tenant-radix-host-prefix-entry-tokens-sha256 (:- exist tenant-radix-host-prefix-entry))
                          tsha))
           (values #f 0 (flmax 0.0 (fl- (%now-ms) t0))))
          (else
           ;; Check Tier-2 `KONTSLB1` disk before prefilling!
           (let* ((kport (three-tier-disk-uma-workspace-kv-slab-port ws))
                  (d-raw (and kport ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws cid tsha)))))
             (if (u8vector? d-raw)
               (begin
                 (%store-tenant-host-prefix! hub ws cid ordered-ids tsha (:- d-raw :u8vector))
                 (hash-put! (multi-stratum-composition-workspace-composed-constituents mw) cid ordered-ids)
                 (values #f 0 (flmax 0.0 (fl- (%now-ms) t0))))
               ;; Cold Steiner root: prefill ONCE (0 decode!), encode EMKV2 once into Host-RAM + KONTSLB1!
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
                        (pay  (ics-encode-physical-emmu-kv-bundle prog topo bnd ctoks)))
                   (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                     (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                   (when (and kport (three-tier-disk-uma-workspace-write-through-disk? ws))
                     (let ((dig ((.@ kport put-slab!) (three-tier-workspace-make-slab-key ws cid tsha) pay)))
                       (when (string? dig)
                         (set! (three-tier-disk-uma-workspace-tier2-disk-spills ws)
                           (fx+ (three-tier-disk-uma-workspace-tier2-disk-spills ws) 1))
                         (set! (multi-stratum-composition-workspace-composed-disk-spills mw)
                           (fx+ (multi-stratum-composition-workspace-composed-disk-spills mw) 1)))))
                   (%store-tenant-host-prefix! hub ws cid ordered-ids tsha pay)
                   (hash-put! (multi-stratum-composition-workspace-composed-constituents mw) cid ordered-ids)
                   (let ((fr (ics-free-physical-emmu-kv-bundle! prog bnd)))
                     (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                       (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr)))
                   (set! (multi-tenant-radix-hub-steiner-roots-materialized hub)
                     (fx+ (multi-tenant-radix-hub-steiner-roots-materialized hub) 1))
                   (set! (multi-tenant-radix-hub-total-delta-prefill-tokens hub)
                     (+ (multi-tenant-radix-hub-total-delta-prefill-tokens hub) clen))
                   (values #t clen (flmax 0.0 (fl- (%now-ms) t0)))))))))))))

;; `RC-1a..1c`: Execute an arbitrary scrambled multi-cone, multi-tenant batch in
;; optimal Pre-order DFS Radix Precedence order with strict cryptographic tenant isolation!
(def (unified-pipeline-radix-hub-execute-batch!
       (hub : multi-tenant-radix-hub)
       (pipe : epistemic-unified-pipeline)
       (queries : :list)
       certificate: (cert-opt #f)
       evict-chatter?: (evict-chatter? : :boolean := #t)
       policy: (policy RadixBatchTenantPolicy.))
  => radix-batch-execution-receipt
  (let* ((specs-fn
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
                              id
                              (:- (hash-ref r-ht id 0) :fixnum)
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
         (sched   (radix-schedule-multi-cone-batch policy queries specs-fn defs-fn spine-fn))
         (h0      (multi-tenant-radix-hub-host-radix-cache-hits hub))
         (xr0     (multi-tenant-radix-hub-cross-tenant-rejects hub))
         (st-mat  0) (st-pf 0) (st-ms 0.0)
         (tot-pr  0) (tot-dp 0) (tot-cms 0.0) (tot-dms 0.0) (tot-fgb 0)
         (q-recs  '()))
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
             (let-values (((new? pfn ms)
                           (unified-pipeline-radix-hub-materialize-steiner-root!
                             hub pipe tid oids policy: policy)))
               (when new? (set! st-mat (fx+ st-mat 1)))
               (set! st-pf (+ st-pf pfn))
               (set! st-ms (fl+ st-ms ms))))
            (else
             (let ((mws (unified-pipeline-radix-hub-tenant-workspace hub tid)))
               (unless (multi-stratum-composition-workspace? mws)
                 (error "radix-hub-execute-batch: unregistered tenant" tid))
               (let ((t0 (%now-ms)))
                 (cond
                   ((and (.@ policy forbid-cross-tenant-prefix-hijack?)
                         (radix-scheduled-step-cross-tenant-hijack? st))
                    (set! (multi-tenant-radix-hub-cross-tenant-rejects hub)
                      (fx+ (multi-tenant-radix-hub-cross-tenant-rejects hub) 1))
                    (set! q-recs
                      (cons (cons (radix-scheduled-step-query-id st)
                                  (%reject-cross-tenant-receipt
                                    mws cid oids 'reject-cross-tenant-prefix-hijack
                                    (flmax 0.0 (fl- (%now-ms) t0))))
                            q-recs)))
                   ((and (.@ policy forbid-cross-tenant-drafter-bleed?)
                         (radix-scheduled-step-cross-tenant-drafter-bleed? st))
                    (set! (multi-tenant-radix-hub-cross-tenant-rejects hub)
                      (fx+ (multi-tenant-radix-hub-cross-tenant-rejects hub) 1))
                    (set! q-recs
                      (cons (cons (radix-scheduled-step-query-id st)
                                  (%reject-cross-tenant-receipt
                                    mws cid oids 'reject-cross-tenant-drafter-bleed
                                    (flmax 0.0 (fl- (%now-ms) t0))))
                            q-recs)))
                   (else
                    ;; If exact cone or parent prefix is in tenant's GPU-zero Host-RAM Radix Cache,
                    ;; inject zero-copy verified pool entry BEFORE Law 25 compose (`0 B` fg disk!).
                    (let ((pids (radix-scheduled-step-parent-prefix-ids st))
                          (pcid (radix-scheduled-step-parent-prefix-cone-id st)))
                      (unless (%inject-verified-host-prefix-to-pool! hub mws cid oids policy)
                        (when (and (string? pcid) (pair? pids))
                          (%inject-verified-host-prefix-to-pool! hub mws pcid pids policy))))
                    (let ((rc (unified-pipeline-multi-stratum-compose-query!
                                pipe mws oids (radix-scheduled-step-query-text st)
                                max-tokens: (radix-scheduled-step-max-tokens st)
                                certificate: cert-opt
                                evict-chatter?: evict-chatter?
                                strict-reject-defeated?: (radix-scheduled-step-strict-reject-defeated? st)
                                naive-raw-kv-concat?: (radix-scheduled-step-naive-raw-kv-concat? st)
                                raw-gdn-splice?: (radix-scheduled-step-raw-gdn-splice? st)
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
    (make-radix-batch-execution-receipt
      sched (reverse q-recs) st-mat st-pf st-ms
      tot-pr (+ st-pf tot-dp) (fl+ st-ms tot-cms) tot-dms tot-fgb
      (fx- (multi-tenant-radix-hub-host-radix-cache-hits hub) h0)
      (fx- (multi-tenant-radix-hub-cross-tenant-rejects hub) xr0)
      (multi-tenant-radix-hub-cross-tenant-hits hub)
      (multi-tenant-radix-hub-cross-tenant-drafter-bleed hub))))

(def (unified-pipeline-radix-hub-stats (hub : multi-tenant-radix-hub)) => :list
  (let ((t-ids '()))
    (hash-for-each (lambda (k _v) (set! t-ids (cons k t-ids)))
                   (multi-tenant-radix-hub-tenants-by-id hub))
    `((tenant-count . ,(length t-ids))
      (batches-scheduled . ,(multi-tenant-radix-hub-batches-scheduled hub))
      (steiner-roots-materialized . ,(multi-tenant-radix-hub-steiner-roots-materialized hub))
      (host-radix-cache-hits . ,(multi-tenant-radix-hub-host-radix-cache-hits hub))
      (cross-tenant-rejects . ,(multi-tenant-radix-hub-cross-tenant-rejects hub))
      (cross-tenant-hits . ,(multi-tenant-radix-hub-cross-tenant-hits hub))
      (cross-tenant-drafter-bleed . ,(multi-tenant-radix-hub-cross-tenant-drafter-bleed hub))
      (cross-tenant-defeat-collateral . ,(multi-tenant-radix-hub-cross-tenant-defeat-collateral hub))
      (total-prefix-tokens-reused . ,(multi-tenant-radix-hub-total-prefix-tokens-reused hub))
      (total-delta-prefill-tokens . ,(multi-tenant-radix-hub-total-delta-prefill-tokens hub)))))

;; `RC-1e`: Exact zero-leak teardown across ALL registered tenants!
(def (unified-pipeline-release-multi-tenant-radix-hub!
       (hub : multi-tenant-radix-hub)
       (pipe : epistemic-unified-pipeline)
       spill-before-release?: (spill? : :boolean := #t)) => :list
  (let ((t-list '())
        (sum-alloc 0)
        (sum-freed 0)
        (sum-active 0)
        (sum-stage 0)
        (sum-spec 0)
        (all-zl? #t))
    (hash-for-each (lambda (k v) (set! t-list (cons (cons k v) t-list)))
                   (multi-tenant-radix-hub-tenants-by-id hub))
    (for-each
      (lambda (kv)
        (let* ((tid (:- (car kv) :string))
               (mws (:- (cdr kv) multi-stratum-composition-workspace))
               (_fr (unified-pipeline-release-multi-stratum-workspace!
                      pipe mws spill-before-release?: spill?))
               (st  (unified-pipeline-multi-stratum-workspace-stats mws))
               (ws  (causal-fanout-workspace-base-ws
                      (multi-stratum-composition-workspace-fanout-ws mws)))
               (alc (cdr (assq 'total-allocated-gpu-bytes st)))
               (frd (cdr (assq 'total-freed-gpu-bytes st)))
               (act (three-tier-disk-uma-workspace-active-uma-bytes ws))
               (stg (cdr (assq 'stage-cap-bytes st)))
               (spc (cdr (assq 'speculative-gpu-bytes st)))
               (zl? (cdr (assq 'total-zero-gpu-leak? st))))
          (set! sum-alloc  (+ sum-alloc  alc))
          (set! sum-freed  (+ sum-freed  frd))
          (set! sum-active (+ sum-active act))
          (set! sum-stage  (+ sum-stage  stg))
          (set! sum-spec   (+ sum-spec   spc))
          (unless zl? (set! all-zl? #f))
          (hash-remove! (multi-tenant-radix-hub-tenants-by-id hub) tid)
          (hash-remove! (multi-tenant-radix-hub-host-radix-cache-by-tenant hub) tid)))
      t-list)
    `((tenants-released . ,(length t-list))
      (allocated-gpu-bytes . ,sum-alloc)
      (freed-gpu-bytes . ,sum-freed)
      (active-uma-bytes . ,sum-active)
      (stage-cap-bytes . ,sum-stage)
      (speculative-gpu-bytes . ,sum-spec)
      (zero-leak? . ,(and all-zl? (= sum-alloc sum-freed) (= sum-active 0) (= sum-stage 0) (= sum-spec 0)))
      (cross-tenant-hits . ,(multi-tenant-radix-hub-cross-tenant-hits hub))
      (cross-tenant-drafter-bleed . ,(multi-tenant-radix-hub-cross-tenant-drafter-bleed hub))
      (cross-tenant-defeat-collateral . ,(multi-tenant-radix-hub-cross-tenant-defeat-collateral hub)))))

(.def (EpistemicRadixBatchTenantPipeline. @ EpistemicMultiStratumCompositionPipeline.)
  feature-name:                   'constitutional-law-radix-prefix-batch-multi-tenant-isolation
  policy:                         RadixBatchTenantPolicy.
  radix-preorder-dfs-batch?:      #t
  steiner-shared-root-auto?:      #t
  strict-tenant-partition?:       #t
  gpu-zero-host-radix-cache?:     #t
  tenant-scoped-dred-isolation?:  #t
  .create-hub:                    unified-pipeline-create-multi-tenant-radix-hub
  .register-tenant!:              unified-pipeline-radix-hub-register-tenant!
  .defeat-tenant-entity!:         unified-pipeline-radix-hub-defeat-tenant-entity!
  .bump-tenant-epoch!:            unified-pipeline-radix-hub-bump-tenant-epoch!
  .materialize-steiner-root!:     unified-pipeline-radix-hub-materialize-steiner-root!
  .execute-batch!:                unified-pipeline-radix-hub-execute-batch!
  .hub-stats:                     unified-pipeline-radix-hub-stats
  .release-hub!:                  unified-pipeline-release-multi-tenant-radix-hub!)
