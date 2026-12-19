;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-multi-stratum-composition-closure
;;;
;;; Constitutional Law 25 — Multi-Stratum Virtual `EMUU-KV` Compositional Stitching,
;;; Shared-Root Prefix Reuse, Cross-Stratum `Super32` Multi-Anchor Protection, &
;;; Transitive `DRed` Composed-Cone Invalidation Over Real `> 1M` (`2M–4M+`) Contexts
;;; (`EpistemicMultiStratumCompositionPipeline.`).
;;;
;;; Extends `EpistemicDirectMountFanoutPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `MultiStratumVirtualEmmuKvCompositionSafety.lean` and
;;; `IcsMultiStratumVirtualEmmuKvCompositionSpec.lean` (`37/37`, `0 sorry`, `0 axiom`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-direct-mount-fanout-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multi-stratum-composition-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge? epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset! suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt pb-session-discard-pending-r1!
                 pb-session-flush! pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-direct-mount-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss"
        "epistemic-direct-mount-fanout-closure.ss")

(export
  (struct-out multi-stratum-composition-workspace)
  (struct-out multi-stratum-query-receipt)
  multi-stratum-worker-fault-count
  reset-multi-stratum-worker-fault-count!
  unified-pipeline-mount-multi-stratum-workspace!
  unified-pipeline-multi-stratum-defeat-entity!
  unified-pipeline-multi-stratum-bump-epoch!
  unified-pipeline-multi-stratum-prefetch-cone!
  unified-pipeline-multi-stratum-await-prefetch!
  unified-pipeline-multi-stratum-compose-query!
  unified-pipeline-release-multi-stratum-workspace!
  unified-pipeline-multi-stratum-workspace-stats
  EpistemicMultiStratumCompositionPipeline.)

;; ============================================================================
;; 1. Workspace & Receipt Records + Accounted Fault Telemetry (ZERO raw `box`)
;; ============================================================================

(def +multi-stratum-worker-faults+ (make-atomic-fxbox 0))
(def (multi-stratum-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +multi-stratum-worker-faults+ (memory-order acquire)))
(def (reset-multi-stratum-worker-fault-count!) => :void
  (atomic-fxbox-swap! +multi-stratum-worker-faults+ 0 (memory-order acquire-release)) (void))

(defstruct multi-stratum-composition-workspace
  ((fanout-ws             : causal-fanout-workspace)
   (stratum-ranks         : :t)
   (stratum-offsets       : :t)
   (composed-constituents : :t)
   (total-corpus-tokens   : :integer)
   (cone-worker-box       : :t)
   (exact-composed-hits   : :fixnum)
   (shared-prefix-stitches : :fixnum)
   (cold-cone-compositions : :fixnum)
   (prefix-tokens-saved   : :integer)
   (transitive-defeats    : :fixnum)
   (composed-disk-spills  : :fixnum)
   (super32-anchor-pins   : :fixnum)
   (stale-or-defeated-rejects : :fixnum))
  transparent: #t final: #t)

(defstruct multi-stratum-query-receipt
  ((cone-id                : :string)
   (ordered-constituent-ids : :list)
   (excluded-defeated-ids  : :list)
   (strategy               : :symbol)
   (reason                 : :symbol)
   (prefix-cone-id         : :t)
   (prefix-tokens-reused   : :fixnum)
   (delta-prefill-tokens   : :fixnum)
   (query-prefill-tokens   : :fixnum)
   (total-cone-tokens      : :fixnum)
   (total-corpus-tokens    : :integer)
   (kv-collapse-ratio      : :flonum)
   (pinned-stratum-anchors : :fixnum)
   (anchor-block-count     : :fixnum)
   (rope-phase-error       : :fixnum)
   (gdn-splice-error       : :fixnum)
   (fg-disk-read-bytes     : :integer)
   (extra-private-gpu-bytes : :integer)
   (stage-cap-bytes        : :integer)
   (stage-reuse-hits       : :fixnum)
   (transitive-defeats-total : :fixnum)
   (stale-rejects-delta    : :fixnum)
   (full-envelope-delta    : :fixnum)
   (active-uma-bytes       : :integer)
   (allocated-gpu-bytes    : :integer)
   (freed-gpu-bytes        : :integer)
   (speculative-gpu-bytes  : :integer)
   (compose-ms             : :flonum)
   (fg-disk-io-ms          : :flonum)
   (gpu-upload-ms          : :flonum)
   (delta-prefill-ms       : :flonum)
   (decode-ms              : :flonum)
   (generated-tokens       : :fixnum)
   (tok-per-sec            : :flonum)
   (reply-text             : :string))
  transparent: #t final: #t)

;; ============================================================================
;; 2. Pure Internal Helpers (Sanctioned Ports Only)
;; ============================================================================

(def (%now-ms) => :flonum (* 1000.0 (host-clock-now-s)))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? r)) (reverse acc) (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%drop-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n))
    (if (or (fx<= k 0) (null? r)) r (lp (cdr r) (fx- k 1)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

(def (%super32-full-count bk-opt) => :fixnum
  (if (not (certified-super32-bank? bk-opt))
    0
    (let* ((layers (certified-super32-bank-layers (:- bk-opt certified-super32-bank)))
           (n      (vector-length layers)))
      (let lp ((i 0) (fb 0))
        (if (fx>= i n)
          fb
          (lp (fx+ i 1)
              (fx+ fb (certified-super32-layer-slot-full-env-builds
                        (:- (vector-ref layers i) certified-super32-layer-slot)))))))))

(def (%seed-composed-drafters!
       (drv : epistemic-chat-driver) (tenant-id : :string)
       (cone-toks : :list) (full-tape : :list)) => :void
  (let* ((wsess (epistemic-chat-driver-wave-sess drv))
         (mb    (epistemic-wave-session-mb-pool wsess))
         (sd    (epistemic-wave-session-suffix-drv wsess))
         (ec    (epistemic-wave-session-epistemic-ctx-opt wsess))
         (s32   (%list->s32 full-tape)))
    (when (epistemic-context-wave-bridge? ec)
      (epistemic-context-bridge-seed-grounded-nodes!
        ec tenant-id (list (vector tenant-id #f #f cone-toks)) clear-prev?: #t))
    (when mb (mb-pool-reset! mb))
    (when sd (suffix-drafter-reset! sd))
    (pb-session-seed-tokens! wsess s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t)
    (void)))

(def (%kport-kv-root-opt kport)
  (and kport
       (let* ((st-f (.@ kport slab-stats))
              (st   (and (procedure? st-f) (st-f)))
              (pr   (and (list? st) (assq 'kv-root st))))
         (and pr (string? (cdr pr)) (cdr pr)))))

(def (%concat-cone-tokens (ws : three-tier-disk-uma-workspace) (ordered-ids : :list)) => :list
  (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id ws)))
    (let lp ((rem ordered-ids) (acc (three-tier-disk-uma-workspace-spine-tokens ws)))
      (if (null? rem)
        acc
        (lp (cdr rem) (append acc (hash-ref etht (:- (car rem) :string) '())))))))

(def (%make-cone-identity
       (ws : three-tier-disk-uma-workspace) (cone-id : :string)
       (ordered-ids : :list) (cone-toks : :list)) => composed-cone-identity
  (make-composed-cone-identity
    cone-id
    (three-tier-disk-uma-workspace-model-digest ws)
    (three-tier-disk-uma-workspace-arch-fp ws)
    (three-tier-disk-uma-workspace-kv-dtype ws)
    (three-tier-disk-uma-workspace-tenant-id ws)
    (three-tier-disk-uma-workspace-graph-epoch ws)
    ordered-ids
    (ics-anchor-tokens-sha256-hex cone-toks)
    (three-tier-disk-uma-workspace-has-gdn? ws)
    (three-tier-disk-uma-workspace-expected-recur-bufs ws)))

(def (%build-stratum-specs
       (mws : multi-stratum-composition-workspace) (entity-ids : :list)) => :list
  (using (mw mws :- multi-stratum-composition-workspace)
    (let ((etht (three-tier-disk-uma-workspace-entity-tokens-by-id
                  (causal-fanout-workspace-base-ws mw.fanout-ws))))
      (map (lambda (eid)
             (let ((id (:- eid :string)))
               (make-stratum-composition-spec
                 id
                 (:- (hash-ref mw.stratum-ranks id 0) :fixnum)
                 (length (hash-ref etht id '()))
                 (:- (hash-ref mw.stratum-offsets id 0) :integer))))
           entity-ids))))

(def (%join-cone-worker! (mws : multi-stratum-composition-workspace)) => :void
  (using (mw mws :- multi-stratum-composition-workspace)
    (let ((th (atomic-box-swap! mw.cone-worker-box #f (memory-order acquire-release))))
      (when th
        (with-catch
          (lambda (_exn)
            (atomic-fxbox-fetch-add! +multi-stratum-worker-faults+ 1 (memory-order acquire-release))
            (void))
          (lambda () (host-thread-join! th) (void)))))
    (void)))

(def (%lookup-tier-slab-source
       (fw : causal-fanout-workspace) (cone-id : :string)
       (ordered-ids : :list) (cone-toks : :list))
  ;; Returns `(values src-kind payload-or-entry fg-io-ms ident-or-#f)` where
  ;; `src-kind` is `'tier1-uma | 'pool-host | 'tier2-disk | #f`.
  (let* ((ws    (causal-fanout-workspace-base-ws fw))
         (lru   (three-tier-disk-uma-workspace-lru-entries-by-id ws))
         (tsha  (ics-anchor-tokens-sha256-hex cone-toks))
         (ident (%make-cone-identity ws cone-id ordered-ids cone-toks))
         (t1    (hash-get lru cone-id)))
    (cond
      ((and (three-tier-uma-entry? t1)
            (string=? (three-tier-uma-entry-tokens-sha256 (:- t1 three-tier-uma-entry)) tsha))
       (values 'tier1-uma t1 0.0 ident))
      (else
       (let ((pe (fanout-pool-pop-entity! (causal-fanout-workspace-pool-box fw) cone-id)))
         (if (and (causal-fanout-pool-entry? pe)
                  (let ((f (causal-fanout-pool-entry-fence (:- pe causal-fanout-pool-entry))))
                    (and (fx= (causal-prefetch-fence-record-graph-epoch f)
                              (three-tier-disk-uma-workspace-graph-epoch ws))
                         (string=? (causal-prefetch-fence-record-tenant-id f)
                                   (three-tier-disk-uma-workspace-tenant-id ws))
                         (string=? (causal-prefetch-fence-record-tokens-sha256 f) tsha))))
           (values 'pool-host pe 0.0 ident)
           (let ((kport (three-tier-disk-uma-workspace-kv-slab-port ws)))
             (if (not kport)
               (values #f #f 0.0 #f)
               (let* ((td0 (%now-ms))
                      (raw ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws cone-id tsha)))
                      (dio (flmax 0.0 (fl- (%now-ms) td0))))
                 (if (u8vector? raw)
                   (values 'tier2-disk raw dio ident)
                   (values #f #f dio #f)))))))))))

(def (%mount-verified-source!
       prog (topo : ics-gpu-topology) (drv : epistemic-chat-driver)
       (fw : causal-fanout-workspace) (src-kind : :symbol)
       src-obj (toks : :list) (tot-len-hint : :fixnum))
  ;; Mounts a verified Tier-1 / Pool / Tier-2 slab directly into Live EMUU-KV + GDN
  ;; (`PF-1c` invalidate 0, `0 B` Private dup on Direct-to-Live 1-CB!).
  ;; Returns `(values ok? upload-ms)`.
  (let ((len (length toks))
        (t0  (%now-ms)))
    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
    (epistemic-chat-reset! drv)
    (cond
      ((eq? src-kind 'tier1-uma)
       (let* ((le  (:- src-obj three-tier-uma-entry))
              (ok? (ics-mount-physical-emmu-kv-bundle!
                     prog topo (three-tier-uma-entry-bundle le) 0 (fxmax 1 tot-len-hint))))
         (when ok?
           (gpu-prog-invalidate-emuu-kv-from! prog 0)
           (gpu-prog-set-pos! prog len))
         (values ok? (flmax 0.0 (fl- (%now-ms) t0)))))
      (else
       (let ((raw (if (eq? src-kind 'pool-host)
                    (causal-fanout-pool-entry-payload (:- src-obj causal-fanout-pool-entry))
                    (:- src-obj :u8vector))))
         (let-values (((ok? _tb)
                       (ics-direct-live-mount-emkv-single-cb!
                         prog topo (causal-fanout-workspace-stage-pool fw) raw toks)))
           (when ok?
             (set! (causal-fanout-workspace-direct-live-mounts-1cb fw)
               (fx+ (causal-fanout-workspace-direct-live-mounts-1cb fw) 1))
             (gpu-prog-set-pos! prog len))
           (values ok? (flmax 0.0 (fl- (%now-ms) t0)))))))))

(def (%memoize-composed-cone!
       prog (topo : ics-gpu-topology) (mws : multi-stratum-composition-workspace)
       (cone-id : :string) (ordered-ids : :list) (cone-toks : :list)
       (has-defeated? : :boolean)
       async-spill-hook: (async-spill-hook #f)) => :integer
  (using (mw mws :- multi-stratum-composition-workspace)
    (let* ((fw mw.fanout-ws) (ws (causal-fanout-workspace-base-ws fw))
           (elen (length cone-toks)) (tsha (ics-anchor-tokens-sha256-hex cone-toks))
           (clk (fx+ (three-tier-disk-uma-workspace-lru-clock ws) 1)))
      (set! (three-tier-disk-uma-workspace-lru-clock ws) clk)
      (let* ((bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 elen))
             (sbyt (physical-emmu-kv-bundle-total-bytes bnd)))
        (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
          (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
        (if (and (procedure? async-spill-hook) (not has-defeated?))
          (let* ((pay (ics-encode-physical-emmu-kv-bundle prog topo bnd cone-toks))
                 (fr  (ics-free-physical-emmu-kv-bundle! prog bnd)))
            (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
              (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
            (hash-put! mw.composed-constituents cone-id ordered-ids)
            (async-spill-hook mw cone-id ordered-ids cone-toks tsha pay)
            0)
          (let ((ne (make-three-tier-uma-entry cone-id bnd cone-toks tsha sbyt clk #f)))
            (when (and (three-tier-disk-uma-workspace-write-through-disk? ws) (not has-defeated?))
              (when (three-tier-workspace-spill-entry-to-disk! prog topo ws ne)
                (set! mw.composed-disk-spills (fx+ mw.composed-disk-spills 1))))
            (hash-put! mw.composed-constituents cone-id ordered-ids)
            (if (and (causal-fanout-workspace-direct-live-zero-dup? fw)
                     (not (causal-fanout-workspace-retain-tier1-snapshot? fw))
                     (three-tier-uma-entry-spilled-disk? ne))
              (let ((fr (ics-free-physical-emmu-kv-bundle! prog bnd)))
                (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
                0)
              (begin
                (hash-put! (three-tier-disk-uma-workspace-lru-entries-by-id ws) cone-id ne)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                sbyt))))))))

;; ============================================================================
;; 3. Lifecycle: Mount, Transitive DRed Defeat, Epoch Fence, Prefetch, Release
;; ============================================================================

(def (unified-pipeline-mount-multi-stratum-workspace!
       (pipe : epistemic-unified-pipeline)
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
       tenant-id:              (tenant-id : :string := "default")
       graph-epoch:            (graph-epoch : :fixnum := 1)
       write-through-disk?:    (wt-disk? : :boolean := #t)
       prefetch-enabled?:      (pref-on? : :boolean := #t))
  => multi-stratum-composition-workspace
  (let* ((fw    (unified-pipeline-mount-causal-fanout-workspace!
                  pipe spine-text entity-entries causal-edges
                  kv-slab-port: kv-port model-digest: model-digest
                  kv-dtype: kv-dtype tenant-id: tenant-id graph-epoch: graph-epoch
                  max-uma-bytes: max-uma max-fanout-k: max-k
                  max-prefetch-host-bytes: max-ph write-through-disk?: wt-disk?
                  prefetch-enabled?: pref-on? direct-live-zero-dup?: dl?
                  retain-tier1-snapshot?: ret-t1?))
         (ws    (causal-fanout-workspace-base-ws fw))
         (prog  (model-session-graph (epistemic-chat-driver-sess (epistemic-unified-pipeline-chat-drv pipe))))
         (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess pipe))
                    ics-gpu-topology))
         (etht  (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
         (slen  (length (three-tier-disk-uma-workspace-spine-tokens ws)))
         (sum-l (let lp ((rem entity-entries) (acc slen))
                  (if (null? rem) acc (lp (cdr rem) (fx+ acc (length (hash-ref etht (caar rem) '())))))))
         (c-cap (+ (ics-physical-emmu-kv-bundle-byte-size prog topo sum-l) 131072))
         (sp    (causal-fanout-workspace-stage-pool fw))
         (r-ht  (make-hash-table))
         (o-ht  (make-hash-table))
         (c-ht  (make-hash-table)))
    (set! (emmu-kv-reusable-stage-pool-max-stage-bytes sp)
      (max (emmu-kv-reusable-stage-pool-max-stage-bytes sp) max-stage c-cap))
    (let lp ((rem entity-entries) (idx 0))
      (when (pair? rem)
        (let* ((eid (:- (caar rem) :string))
               (rp  (assoc eid rank-alist))
               (op  (assoc eid offset-alist)))
          (hash-put! r-ht eid (if rp (:- (cdr rp) :fixnum) idx))
          (hash-put! o-ht eid (if op (:- (cdr op) :integer) 0))
          (lp (cdr rem) (fx+ idx 1)))))
    (make-multi-stratum-composition-workspace
      fw r-ht o-ht c-ht corpus-toks (make-atomic-box #f)
      0 0 0 0 0 0 0 0)))

;; `CS-1d`: Transitive `DRed` defeat invalidation across ALL composed cones!
(def (unified-pipeline-multi-stratum-defeat-entity!
       (pipe : epistemic-unified-pipeline)
       (mws  : multi-stratum-composition-workspace)
       (entity-id : :string)
       policy: (policy MultiStratumCompositionPolicy.)) => :fixnum
  (using ((p  pipe :- epistemic-unified-pipeline)
          (mw mws  :- multi-stratum-composition-workspace))
    (%join-cone-worker! mw)
    (let* ((fw    mw.fanout-ws)
           (ws    (causal-fanout-workspace-base-ws fw))
           (prog  (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (lru   (three-tier-disk-uma-workspace-lru-entries-by-id ws))
           (base-ev (unified-pipeline-causal-fanout-defeat-entity! fw entity-id))
           (alist '()))
      (hash-for-each (lambda (cid mems) (set! alist (cons (cons cid mems) alist)))
                     mw.composed-constituents)
      (let-values (((evict-cids _keep-cids)
                    (multi-stratum-transitive-defeat-ids policy entity-id alist)))
        (when (pair? evict-cids)
          (fanout-pool-evict-ids! (causal-fanout-workspace-pool-box fw) evict-cids)
          (for-each
            (lambda (cid)
              (hash-remove! mw.composed-constituents cid)
              (let ((ent (hash-get lru cid)))
                (when (three-tier-uma-entry? ent)
                  (let* ((e  (:- ent three-tier-uma-entry))
                         (fr (ics-free-physical-emmu-kv-bundle! prog (three-tier-uma-entry-bundle e))))
                    (hash-remove! lru cid)
                    (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                      (max 0 (- (three-tier-disk-uma-workspace-active-uma-bytes ws)
                                (three-tier-uma-entry-slab-bytes e))))
                    (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))))))
            evict-cids)
          (set! mw.transitive-defeats (fx+ mw.transitive-defeats (length evict-cids))))
        (fx+ base-ev (length evict-cids))))))

(def (unified-pipeline-multi-stratum-bump-epoch!
       (pipe : epistemic-unified-pipeline)
       (mws  : multi-stratum-composition-workspace)) => :fixnum
  (using ((p  pipe :- epistemic-unified-pipeline)
          (mw mws  :- multi-stratum-composition-workspace))
    (%join-cone-worker! mw)
    (let* ((fw   mw.fanout-ws)
           (ws   (causal-fanout-workspace-base-ws fw))
           (prog (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (lru  (three-tier-disk-uma-workspace-lru-entries-by-id ws))
           (cids '()))
      (hash-for-each (lambda (cid _m) (set! cids (cons cid cids))) mw.composed-constituents)
      (for-each
        (lambda (cid)
          (hash-remove! mw.composed-constituents cid)
          (let ((ent (hash-get lru cid)))
            (when (three-tier-uma-entry? ent)
              (let* ((e  (:- ent three-tier-uma-entry))
                     (fr (ics-free-physical-emmu-kv-bundle! prog (three-tier-uma-entry-bundle e))))
                (hash-remove! lru cid)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (max 0 (- (three-tier-disk-uma-workspace-active-uma-bytes ws)
                            (three-tier-uma-entry-slab-bytes e))))
                (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))))))
        cids)
      (unified-pipeline-causal-fanout-bump-epoch! fw))))

;; Pre-stage a composed cone into the GPU-zero host pool (`speculative_gpu_bytes = 0`).
(def (unified-pipeline-multi-stratum-prefetch-cone!
       (mws : multi-stratum-composition-workspace)
       (target-entity-ids : :list)
       policy: (policy MultiStratumCompositionPolicy.)) => :t
  (using (mw mws :- multi-stratum-composition-workspace)
    (%join-cone-worker! mw)
    (let* ((fw    mw.fanout-ws)
           (ws    (causal-fanout-workspace-base-ws fw))
           (kport (three-tier-disk-uma-workspace-kv-slab-port ws))
           (defs  (three-tier-disk-uma-workspace-defeated-ids ws))
           (ord   (multi-stratum-canonicalize-strata policy (%build-stratum-specs mw target-entity-ids) defs))
           (oids  (map stratum-composition-spec-stratum-id ord)))
      (if (or (not kport) (null? oids))
        #f
        (let* ((cid     (multi-stratum-cone-id-for-ids policy oids))
               (ctoks   (%concat-cone-tokens ws oids))
               (tsha    (ics-anchor-tokens-sha256-hex ctoks))
               (skey    (three-tier-workspace-make-slab-key ws cid tsha))
               (kv-root (%kport-kv-root-opt kport))
               (spec    (causal-fanout-workspace-cpu-spec fw))
               (pbox    (causal-fanout-workspace-pool-box fw))
               (sbox    (causal-fanout-workspace-ready-seq-box fw))
               (max-k   (causal-fanout-workspace-max-fanout-k fw))
               (max-h   (causal-fanout-workspace-max-prefetch-host-bytes fw))
               (md      (three-tier-disk-uma-workspace-model-digest ws))
               (afp     (three-tier-disk-uma-workspace-arch-fp ws))
               (kdt     (three-tier-disk-uma-workspace-kv-dtype ws))
               (tid     (three-tier-disk-uma-workspace-tenant-id ws))
               (gep     (three-tier-disk-uma-workspace-graph-epoch ws))
               (has-gdn (three-tier-disk-uma-workspace-has-gdn? ws))
               (exp-rec (three-tier-disk-uma-workspace-expected-recur-bufs ws))
               (th      (host-thread-spawn/name
                          'ics-multi-stratum-gpu-zero-prefetch
                          (lambda ()
                            (with-catch
                              (lambda (_exn)
                                (atomic-fxbox-fetch-add! +multi-stratum-worker-faults+ 1
                                                         (memory-order acquire-release))
                                (void))
                              (lambda ()
                                (let* ((t0  (%now-ms))
                                       (raw (if kv-root
                                              (emmu-kv-disk-accelerator-read-verified-cancellable
                                                kv-root skey (lambda () #f) yield-between-chunks?: #t)
                                              ((.@ kport get-slab) skey)))
                                       (dt  (flmax 0.0 (fl- (%now-ms) t0))))
                                  (when (u8vector? raw)
                                    (let-values (((ok? nrec _tb) (ics-verify-emkv2-payload-cpu spec raw ctoks)))
                                      (when (and ok? (or (not has-gdn) (fx= nrec exp-rec)))
                                        (let* ((rlen  (u8vector-length raw))
                                               (rseq  (fx+ (atomic-fxbox-fetch-add!
                                                             sbox 1 (memory-order acquire-release)) 1))
                                               (fence (make-causal-prefetch-fence-record
                                                        0 md afp kdt tid gep cid tsha
                                                        #t #t nrec rlen 0)))
                                          (fanout-pool-insert-bounded!
                                            pbox
                                            (make-causal-fanout-pool-entry cid raw fence rlen dt rseq #t)
                                            max-k max-h))))))))))))
          (let ((old (atomic-box-swap! mw.cone-worker-box th (memory-order acquire-release))))
            (when old (host-thread-join! old)))
          cid)))))

(def (unified-pipeline-multi-stratum-await-prefetch!
       (mws : multi-stratum-composition-workspace)) => :void
  (%join-cone-worker! mws)
  (unified-pipeline-causal-fanout-await-prefetch!
    (multi-stratum-composition-workspace-fanout-ws mws))
  (void))

(def (unified-pipeline-release-multi-stratum-workspace!
       (pipe : epistemic-unified-pipeline)
       (mws  : multi-stratum-composition-workspace)
       spill-before-release?: (spill? : :boolean := #t)) => :integer
  (using (mw mws :- multi-stratum-composition-workspace)
    (%join-cone-worker! mw)
    (hash-clear! mw.composed-constituents)
    (unified-pipeline-release-causal-fanout-workspace!
      pipe mw.fanout-ws spill-before-release?: spill?)))

(def (unified-pipeline-multi-stratum-workspace-stats
       (mws : multi-stratum-composition-workspace)) => :list
  (using (mw mws :- multi-stratum-composition-workspace)
    (append
      (unified-pipeline-causal-fanout-workspace-stats mw.fanout-ws)
      `((total-corpus-tokens       . ,mw.total-corpus-tokens)
        (exact-composed-hits       . ,mw.exact-composed-hits)
        (shared-prefix-stitches    . ,mw.shared-prefix-stitches)
        (cold-cone-compositions    . ,mw.cold-cone-compositions)
        (prefix-tokens-saved       . ,mw.prefix-tokens-saved)
        (transitive-defeat-evicts  . ,mw.transitive-defeats)
        (composed-disk-spills      . ,mw.composed-disk-spills)
        (super32-anchor-pins       . ,mw.super32-anchor-pins)
        (stale-or-defeated-rejects . ,mw.stale-or-defeated-rejects)
        (multi-stratum-worker-faults . ,(multi-stratum-worker-fault-count))))))

;; ============================================================================
;; 4. Multi-Stratum Compositional Synthesis Query (`CS-1a..1e`)
;; ============================================================================

(def (unified-pipeline-multi-stratum-compose-query!
       (pipe : epistemic-unified-pipeline)
       (mws  : multi-stratum-composition-workspace)
       (target-entity-ids : :list)
       (query-text        : :string)
       max-tokens:              (max-tokens : :fixnum := 48)
       certificate:             (cert-opt #f)
       evict-chatter?:          (evict-chatter? : :boolean := #t)
       strict-reject-defeated?: (strict-defeat? : :boolean := #f)
       naive-raw-kv-concat?:    (naive-concat? : :boolean := #f)
       raw-gdn-splice?:         (raw-gdn? : :boolean := #f)
       async-spill-hook:        (async-spill-hook #f)
       policy:                  (policy MultiStratumCompositionPolicy.))
  => multi-stratum-query-receipt
  (using ((p  pipe :- epistemic-unified-pipeline)
          (mw mws  :- multi-stratum-composition-workspace))
    (%join-cone-worker! mw)
    (let* ((fw       mw.fanout-ws)
           (ws       (causal-fanout-workspace-base-ws fw))
           (drv      p.chat-drv)
           (sess     (epistemic-chat-driver-sess drv))
           (prog     (model-session-graph sess))
           (topo     (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (bk       (epistemic-chat-certified-super32-bank drv))
           (nglob    (%pipeline-global-layers p))
           (req-c    (coerce-information-certificate (or cert-opt p.certificate)))
           (eff-r    (fxmax (cert-strictness-rank req-c) (model-global-union-bound-floor-rank nglob)))
           (eff-c    (if (fx> eff-r (cert-strictness-rank req-c)) ArgmaxInvariantCert. req-c))
           (defs     (three-tier-disk-uma-workspace-defeated-ids ws))
           (spine-n  (length (three-tier-disk-uma-workspace-spine-tokens ws)))
           (excl-def (let lp ((r target-entity-ids) (acc '()))
                       (cond ((null? r) (reverse acc))
                             ((member (car r) defs) (lp (cdr r) (cons (car r) acc)))
                             (else (lp (cdr r) acc)))))
           (raw-sp   (%build-stratum-specs mw target-entity-ids))
           (ord-sp   (if strict-defeat?
                       (multi-stratum-canonicalize-strata policy raw-sp '())
                       (multi-stratum-canonicalize-strata policy raw-sp defs)))
           (oids     (map stratum-composition-spec-stratum-id ord-sp))
           (cid      (multi-stratum-cone-id-for-ids policy oids))
           (ctoks    (%concat-cone-tokens ws oids))
           (clen     (length ctoks))
           (exp-id   (%make-cone-identity ws cid oids ctoks))
           (tc0      (%now-ms))
           (fg-dio   0.0) (gpu-up 0.0) (dpf-ms 0.0)
           (fg-read  0) (extra-priv 0) (stale-d 0)
           (ex-src #f) (ex-obj #f) (ex-id #f)
           (pf-src #f) (pf-obj #f) (pf-id #f) (pf-toks '()) (pf-bytes 0))
      ;; 1. Probe exact composed cone OR longest non-defeated shared prefix `[S_1..S_m]`
      ;;    (Skip disk I/O completely when fail-closed red-team flags are set!)
      (when (and (pair? oids)
                 (not naive-concat?)
                 (not (and raw-gdn? (three-tier-disk-uma-workspace-has-gdn? ws)))
                 (not (and strict-defeat? (pair? excl-def))))
        (let-values (((sk obj dio id-o) (%lookup-tier-slab-source fw cid oids ctoks)))
          (set! fg-dio (fl+ fg-dio dio))
          (if sk
            (begin
              (set! ex-src sk) (set! ex-obj obj) (set! ex-id id-o)
              (when (eq? sk 'tier2-disk) (set! fg-read (u8vector-length (:- obj :u8vector)))))
            (let lp ((m (fx- (length oids) 1)))
              (when (and (fx>= m 1) (not pf-src))
                (let* ((pids  (%take-first oids m))
                       (pcid  (multi-stratum-cone-id-for-ids policy pids))
                       (ptoks (%concat-cone-tokens ws pids)))
                  (let-values (((psk pobj pdio pid-o) (%lookup-tier-slab-source fw pcid pids ptoks)))
                    (set! fg-dio (fl+ fg-dio pdio))
                    (if psk
                      (begin
                        (set! pf-src psk) (set! pf-obj pobj) (set! pf-id pid-o) (set! pf-toks ptoks)
                        (set! pf-bytes (cond
                                         ((eq? psk 'tier2-disk) (u8vector-length (:- pobj :u8vector)))
                                         ((eq? psk 'pool-host)  0)
                                         (else 0)))
                        (set! fg-read (+ fg-read pf-bytes)))
                      (lp (fx- m 1))))))))))
      ;; 2. Evaluate pure POO Law 25 policy (`CS-1a..1d`, `[RED-NEG-CS-1..6]`)
      (let* ((plan (multi-stratum-evaluate-stitch-plan
                     policy ord-sp exp-id spine-n defs
                     ex-id (eq? ex-src 'pool-host) fg-read
                     pf-id (length pf-toks) pf-bytes
                     naive-concat? raw-gdn? #t #t))
             (strat (multi-stratum-stitch-plan-strategy plan))
             (sp    (causal-fanout-workspace-stage-pool fw))
             (c-rat (if (and (> mw.total-corpus-tokens 0) (fx> clen 0))
                      (fl/ (exact->inexact mw.total-corpus-tokens) (exact->inexact clen))
                      1.0)))
        (if (eq? strat 'reject-fail-closed)
          (begin
            (set! stale-d 1)
            (set! mw.stale-or-defeated-rejects (fx+ mw.stale-or-defeated-rejects 1))
            (make-multi-stratum-query-receipt
              cid oids excl-def strat (multi-stratum-stitch-plan-reason plan)
              #f 0 0 0 clen mw.total-corpus-tokens c-rat 0 0 0 0
              fg-read 0 (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
              (emmu-kv-reusable-stage-pool-reuse-hits sp)
              mw.transitive-defeats stale-d 0
              (three-tier-disk-uma-workspace-active-uma-bytes ws)
              (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                 (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
              (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                 (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
              0 (flmax 0.0 (fl- (%now-ms) tc0)) fg-dio 0.0 0.0 0.0 0 0.0 ""))
          (let* ((q-toks  (model-session-encode-text sess query-text))
                 (q-len   (length q-toks))
                 (q-pf-n  (fxmax 0 (fx- q-len 1)))
                 (q-pfx   (%take-first q-toks q-pf-n))
                 (tot-pos (fx+ clen q-pf-n))
                 (ablks   (multi-stratum-stitch-plan-anchor-blocks plan))
                 (p-reused (multi-stratum-stitch-plan-prefix-tokens-reused plan))
                 (d-pf-n   (multi-stratum-stitch-plan-delta-prefill-tokens plan)))
            ;; 3. Execute exact RoPE/GDN-sound composition (`CS-1b`)
            (cond
              ((eq? strat 'exact-composed-direct-1cb)
               (let-values (((ok? up-ms) (%mount-verified-source! prog topo drv fw ex-src ex-obj ctoks tot-pos)))
                 (unless ok? (error "multi-stratum-compose: exact composed mount failed" cid))
                 (set! gpu-up up-ms)
                 (set! mw.exact-composed-hits (fx+ mw.exact-composed-hits 1))
                 (set! mw.prefix-tokens-saved (+ mw.prefix-tokens-saved clen))
                 (hash-put! mw.composed-constituents cid oids)))
              ((eq? strat 'shared-prefix-plus-delta-suffix)
               (let-values (((ok? up-ms) (%mount-verified-source! prog topo drv fw pf-src pf-obj pf-toks tot-pos)))
                 (unless ok? (error "multi-stratum-compose: shared prefix mount failed" cid))
                 (set! gpu-up up-ms)
                 (let* ((suf-toks (%drop-first ctoks p-reused))
                        (tdp0     (%now-ms)))
                   (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                     (lambda ()
                       (with-six-law-oopp-context
                         (lambda () (model-session-prefill-delta! sess (%list->s32 suf-toks) clen))
                         verify-track: +six-law-track-flat-strict-zero-ulp+
                         capturing-emmu-slab?: #t)))
                   (set! dpf-ms (flmax 0.0 (fl- (%now-ms) tdp0)))
                   (set! extra-priv (%memoize-composed-cone! prog topo mw cid oids ctoks #f async-spill-hook: async-spill-hook))
                   (set! mw.shared-prefix-stitches (fx+ mw.shared-prefix-stitches 1))
                   (set! mw.prefix-tokens-saved (+ mw.prefix-tokens-saved p-reused)))))
              (else
               (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
               (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
               (epistemic-chat-reset! drv)
               (let ((tdp0 (%now-ms)))
                 (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                   (lambda ()
                     (with-six-law-oopp-context
                       (lambda () (model-session-prefill-delta! sess (%list->s32 ctoks) clen))
                       verify-track: +six-law-track-flat-strict-zero-ulp+
                       capturing-emmu-slab?: #t)))
                 (set! dpf-ms (flmax 0.0 (fl- (%now-ms) tdp0)))
                 (set! extra-priv (%memoize-composed-cone! prog topo mw cid oids ctoks #f async-spill-hook: async-spill-hook))
                 (set! mw.cold-cone-compositions (fx+ mw.cold-cone-compositions 1)))))
            (set! (causal-fanout-workspace-live-mounted-entity-id fw) cid)
            (set! (causal-fanout-workspace-live-dirty? fw) #f)
            ;; 4. Query delta prefill + Cross-Stratum `Super32` Multi-Anchor Pinning (`CS-1c`) + Decode
            (let ((comp-ms (flmax 0.0 (fl- (%now-ms) tc0))))
              (when (fx> q-pf-n 0)
                (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
                  (lambda ()
                    (with-six-law-oopp-context
                      (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                      verify-track: +six-law-track-flat-strict-zero-ulp+
                      capturing-emmu-slab?: #t))))
              (when (certified-super32-bank? bk)
                (let ((b (:- bk certified-super32-bank)))
                  (certified-super32-bank-clear-org-excludes! b)
                  (certified-super32-bank-set-org-anchors! b ablks)
                  (certified-super32-bank-set-certificate! b eff-c)
                  (certified-super32-bank-sync-full! b tot-pos)
                  (set! mw.super32-anchor-pins (fx+ mw.super32-anchor-pins (length oids)))))
              (let* ((fb0      (%super32-full-count bk))
                     (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                     (ftape    (append ctoks q-toks)))
                (set! (epistemic-chat-driver-cur-tok drv) last-tok)
                (set! (epistemic-chat-driver-tape-ids drv) ftape)
                (%seed-composed-drafters! drv (three-tier-disk-uma-workspace-tenant-id ws) ctoks ftape)
                (let-values (((reply rids dec-ms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
                  (let* ((fb1   (%super32-full-count bk))
                         (ng    (length rids))
                         (tok-s (if (and (fx> ng 0) (fl> dec-ms 0.0))
                                  (fl/ (fl* 1000.0 (exact->inexact ng)) dec-ms)
                                  0.0)))
                    (set! (causal-fanout-workspace-live-dirty? fw) #t)
                    (when evict-chatter?
                      (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                      (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                      (gpu-prog-set-pos! prog clen))
                    (make-multi-stratum-query-receipt
                      cid oids excl-def strat (multi-stratum-stitch-plan-reason plan)
                      (multi-stratum-stitch-plan-prefix-cone-id plan)
                      p-reused d-pf-n q-pf-n clen mw.total-corpus-tokens c-rat
                      (multi-stratum-stitch-plan-pinned-stratum-anchors plan)
                      (length ablks) 0 0 fg-read extra-priv
                      (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
                      (emmu-kv-reusable-stage-pool-reuse-hits sp)
                      mw.transitive-defeats stale-d (fx- fb1 fb0)
                      (three-tier-disk-uma-workspace-active-uma-bytes ws)
                      (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                         (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp))
                      (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                         (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp))
                      0 comp-ms fg-dio gpu-up dpf-ms dec-ms ng tok-s reply)))))))))))

(.def (EpistemicMultiStratumCompositionPipeline. @ EpistemicDirectMountFanoutPipeline.)
  feature-name:                    'constitutional-law-multi-stratum-virtual-composition
  policy:                          MultiStratumCompositionPolicy.
  shared-prefix-delta-stitch?:     #t
  zero-rope-phase-error?:          #t
  zero-gdn-splice-error?:          #t
  cross-stratum-super32-pinning?:  #t
  transitive-dred-invalidation?:   #t
  composed-cone-kontslb-memoize?:  #t
  .mount-workspace!:               unified-pipeline-mount-multi-stratum-workspace!
  .defeat-entity!:                 unified-pipeline-multi-stratum-defeat-entity!
  .bump-epoch!:                    unified-pipeline-multi-stratum-bump-epoch!
  .prefetch-cone!:                 unified-pipeline-multi-stratum-prefetch-cone!
  .await-prefetch!:                unified-pipeline-multi-stratum-await-prefetch!
  .compose-query!:                 unified-pipeline-multi-stratum-compose-query!
  .release-workspace!:             unified-pipeline-release-multi-stratum-workspace!
  .workspace-stats:                unified-pipeline-multi-stratum-workspace-stats)
