;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-direct-mount-fanout-closure
;;;
;;; Constitutional Law 24 — Direct-to-Live 1-CB Zero-Duplicate-Snapshot Mount &
;;; Bounded Top-K Multi-Branch `Org/GQL` Causal Diamond Fan-Out GPU-Zero Pool
;;; (`EpistemicDirectMountFanoutPipeline.`).
;;; Extends `EpistemicCausalLookaheadDiskPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `DirectLiveFusedMountAndCausalFanoutPoolSafety.lean`
;;; and `IcsDirectLiveFusedMountCausalFanoutSpec.lean` (`0 sorry`, `0 axiom`).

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
        "epistemic-causal-lookahead-disk-closure.ss")

(export
  (struct-out causal-fanout-pool-entry)
  (struct-out causal-fanout-workspace)
  (struct-out causal-fanout-switch-receipt)
  causal-fanout-worker-fault-count
  reset-causal-fanout-worker-fault-count!
  unified-pipeline-mount-causal-fanout-workspace!
  unified-pipeline-causal-fanout-defeat-entity!
  unified-pipeline-causal-fanout-bump-epoch!
  unified-pipeline-causal-fanout-await-prefetch!
  unified-pipeline-causal-fanout-pooled-ids
  unified-pipeline-causal-fanout-focal-switch-query!
  unified-pipeline-release-causal-fanout-workspace!
  unified-pipeline-causal-fanout-workspace-stats
  EpistemicDirectMountFanoutPipeline.)

;; ============================================================================
;; 1. Workspace & Receipt Records + Accounted Fault Telemetry (ZERO raw `box`)
;; ============================================================================
(def +causal-fanout-worker-faults+ (make-atomic-fxbox 0))
(def (causal-fanout-worker-fault-count) => :fixnum
  (atomic-fxbox-ref +causal-fanout-worker-faults+ (memory-order acquire)))
(def (reset-causal-fanout-worker-fault-count!) => :void
  (atomic-fxbox-swap! +causal-fanout-worker-faults+ 0 (memory-order acquire-release)) (void))

(defstruct causal-fanout-workspace
  ((base-ws : three-tier-disk-uma-workspace) (cpu-spec : emkv-cpu-topology-spec)
   (stage-pool : emmu-kv-reusable-stage-pool) (causal-edges : :list) (entity-byte-sizes : :list)
   (max-fanout-k : :fixnum) (max-prefetch-host-bytes : :integer)
   (prefetch-enabled? : :boolean) (direct-live-zero-dup? : :boolean) (retain-tier1-snapshot? : :boolean)
   (prefetch-gen-box : :t) (ready-seq-box : :t) (pool-box : :t) (worker-box : :t)
   (live-mounted-entity-id : :t) (live-dirty? : :boolean)
   (prefetch-launched : :fixnum) (prefetch-hits : :fixnum) (diamond-sibling-hits : :fixnum)
   (direct-live-mounts-1cb : :fixnum) (dual-target-mounts-1cb : :fixnum) (surgical-defeat-evicts : :fixnum)
   (prefetch-mispredicts : :fixnum) (prefetch-stale-rejects : :fixnum) (prefetch-cancelled : :fixnum)
   (fg-disk-bytes-avoided : :integer) (last-bg-disk-io-ms : :flonum))
  transparent: #t final: #t)

(defstruct causal-fanout-switch-receipt
  ((focal-entity-id : :string) (persistence-mode : :symbol) (persistence-reason : :symbol)
   (mount-strategy : :symbol) (fanout-pool-hit? : :boolean) (diamond-sibling-kept-n : :fixnum)
   (pooled-after-launch : :list) (fg-disk-read-bytes : :integer) (fg-disk-bytes-avoided : :integer)
   (extra-private-gpu-bytes : :integer) (stage-cap-bytes : :integer) (stage-reuse-hits : :fixnum)
   (cut-reprefill-tokens : :fixnum) (query-prefill-tokens : :fixnum) (evictions-count : :fixnum)
   (spills-delta : :fixnum) (stale-rejects-delta : :fixnum) (mispredicts-delta : :fixnum)
   (full-envelope-delta : :fixnum) (active-uma-bytes : :integer) (allocated-gpu-bytes : :integer)
   (freed-gpu-bytes : :integer) (active-prefetch-host-b : :integer) (speculative-gpu-bytes : :integer)
   (switch-ms : :flonum) (fg-disk-io-ms : :flonum) (bg-disk-io-ms : :flonum)
   (fg-gpu-upload-ms : :flonum) (decode-ms : :flonum) (generated-tokens : :fixnum)
   (tok-per-sec : :flonum) (reply-text : :string))
  transparent: #t final: #t)

;; ============================================================================
;; 2. GPU-Zero Sequential Fan-Out Worker & Single-CB Mount Executor (`CF-2a..2d`)
;; ============================================================================

(def (%now-ms) => :flonum (fl* 1000.0 (host-clock-now-s)))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((r xs) (i 0))
      (when (pair? r) (s32vector-set! v i (:- (car r) :fixnum)) (lp (cdr r) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n) (acc '()))
    (if (or (null? r) (fx<= k 0)) (reverse acc) (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%pipeline-global-layers (pipe : epistemic-unified-pipeline)) => :fixnum
  (let ((topo (epistemic-chat-ics-emmu-kv-topology-opt (epistemic-unified-pipeline-ekv-sess pipe))))
    (if (ics-gpu-topology? topo) (ics-gpu-topology-n-global-layers (:- topo ics-gpu-topology)) 8)))

(def (%ws-lru-tuples (ws : three-tier-disk-uma-workspace)) => :list
  (let ((acc '()))
    (hash-for-each
      (lambda (eid ent)
        (set! acc (cons (list eid
                              (:- (three-tier-uma-entry-slab-bytes ent) :fixnum)
                              (three-tier-uma-entry-last-access-seq ent))
                        acc)))
      (three-tier-disk-uma-workspace-lru-entries-by-id ws))
    acc))

(def (%kport-kv-root-opt kport)
  (and kport
       (let* ((st-f (.@ kport slab-stats))
              (st   (and (procedure? st-f) (st-f)))
              (pr   (and (list? st) (assq 'kv-root st))))
         (and pr (string? (cdr pr)) (cdr pr)))))

(def (%super32-full-and-incr-counts bk)
  (if (certified-super32-bank? bk)
    (let ((st (certified-super32-bank-stats (:- bk certified-super32-bank))))
      (values (:- (cdr (assq 'full-env-builds st)) :fixnum)
              (:- (cdr (assq 'incr-env-updates st)) :fixnum)))
    (values 0 0)))

(def (%seed-focal-only-drafters!
       (drv : epistemic-chat-driver) (domain-id : :string)
       (focal-ground-toks : :list) (full-focal-tape : :list)) => :void
  (let* ((ws  (epistemic-chat-driver-wave-sess drv))
         (ecb (epistemic-wave-session-epistemic-ctx-opt ws))
         (s32 (%list->s32 full-focal-tape)))
    (when (epistemic-context-wave-bridge? ecb)
      (epistemic-context-bridge-seed-grounded-nodes!
        ecb domain-id (list (vector domain-id #f #f focal-ground-toks)) clear-prev?: #t))
    (mb-pool-reset! (epistemic-wave-session-mb-pool ws))
    (suffix-drafter-reset! (epistemic-wave-session-suffix-drv ws))
    (pb-session-seed-tokens! ws s32)
    (set! (epistemic-chat-driver-drafter-seeded? drv) #t))
  (void))

(def (%ws-resident-ids (ws : three-tier-disk-uma-workspace)) => :list
  (let ((acc '()))
    (hash-for-each (lambda (eid _ent) (set! acc (cons eid acc)))
                   (three-tier-disk-uma-workspace-lru-entries-by-id ws))
    acc))

(def (%join-worker-quiet! th) => :void
  (when th
    (with-catch
      (lambda (_exn)
        (atomic-fxbox-fetch-add! +causal-fanout-worker-faults+ 1 (memory-order acquire-release))
        (void))
      (lambda () (host-thread-join! th) (void)))))

(def (%cancel-and-drain-worker! (fws : causal-fanout-workspace) (count-cancel? : :boolean)) => :void
  (using (fw fws :- causal-fanout-workspace)
    (atomic-fxbox-fetch-add! fw.prefetch-gen-box 1 (memory-order acquire-release))
    (let ((wh (atomic-box-swap! fw.worker-box #f (memory-order acquire-release))))
      (when (vector? wh)
        (%join-worker-quiet! (vector-ref wh 0))
        (when count-cancel? (set! fw.prefetch-cancelled (fx+ fw.prefetch-cancelled 1))))))
  (void))

(def (%launch-causal-fanout-batch!
       (fws : causal-fanout-workspace) (focal-entity-id : :string)
       (policy CausalDiamondFanoutPolicy.)) => :list
  (using (fw fws :- causal-fanout-workspace)
    (let* ((ws    fw.base-ws)
           (kport (three-tier-disk-uma-workspace-kv-slab-port ws)))
      (if (or (not fw.prefetch-enabled?) (not kport))
        (map causal-fanout-pool-entry-entity-id (atomic-box-ref fw.pool-box (memory-order acquire)))
        (let* ((cur-pool (atomic-box-ref fw.pool-box (memory-order acquire)))
               (plan     (causal-fanout-plan-batch
                           policy focal-entity-id fw.causal-edges (%ws-resident-ids ws)
                           (three-tier-disk-uma-workspace-defeated-ids ws)
                           (fanout-pool-descs cur-pool) fw.entity-byte-sizes
                           fw.max-fanout-k fw.max-prefetch-host-bytes))
               (ev-ids   (causal-fanout-batch-plan-evict-pool-ids plan))
               (targets  (causal-fanout-batch-plan-selected-targets plan)))
          (when (pair? ev-ids) (fanout-pool-evict-ids! fw.pool-box ev-ids))
          (if (null? targets)
            (map causal-fanout-pool-entry-entity-id (atomic-box-ref fw.pool-box (memory-order acquire)))
            (let* ((gen-box  fw.prefetch-gen-box)
                   (seq-box  fw.ready-seq-box)
                   (pool-box fw.pool-box)
                   (spec     fw.cpu-spec)
                   (max-k    fw.max-fanout-k)
                   (max-host fw.max-prefetch-host-bytes)
                   (kv-root  (%kport-kv-root-opt kport))
                   (md       (three-tier-disk-uma-workspace-model-digest ws))
                   (afp      (three-tier-disk-uma-workspace-arch-fp ws))
                   (kdt      (three-tier-disk-uma-workspace-kv-dtype ws))
                   (tid      (three-tier-disk-uma-workspace-tenant-id ws))
                   (gep      (three-tier-disk-uma-workspace-graph-epoch ws))
                   (has-gdn  (three-tier-disk-uma-workspace-has-gdn? ws))
                   (exp-rec  (three-tier-disk-uma-workspace-expected-recur-bufs ws))
                   (stoks    (three-tier-disk-uma-workspace-spine-tokens ws))
                   (etht     (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
                   (jobs     (map (lambda (pr)
                                    (let* ((cid  (:- (car pr) :string))
                                           (etks (append stoks (hash-ref etht cid '())))
                                           (tsha (ics-anchor-tokens-sha256-hex etks))
                                           (skey (three-tier-workspace-make-slab-key ws cid tsha)))
                                      (vector cid skey etks tsha)))
                                  targets))
                   (tids     (map car targets))
                   (lgen     (fx+ (atomic-fxbox-fetch-add! gen-box 1 (memory-order acquire-release)) 1)))
              (let ((th (host-thread-spawn/name
                          'ics-causal-fanout-gpu-zero-prefetch
                          (lambda ()
                            (with-catch
                              (lambda (_exn)
                                (atomic-fxbox-fetch-add! +causal-fanout-worker-faults+ 1
                                                         (memory-order acquire-release))
                                (void))
                              (lambda ()
                                (let ((cancel? (lambda ()
                                                 (not (fx= (atomic-fxbox-ref gen-box (memory-order acquire)) lgen)))))
                                  (let lp ((rem jobs))
                                    (when (and (pair? rem) (not (cancel?)))
                                      (let* ((jb   (car rem))
                                             (cid  (:- (vector-ref jb 0) :string))
                                             (skey (:- (vector-ref jb 1) :string))
                                             (etks (vector-ref jb 2))
                                             (tsha (:- (vector-ref jb 3) :string))
                                             (t0   (%now-ms))
                                             (raw  (if kv-root
                                                     (emmu-kv-disk-accelerator-read-verified-cancellable
                                                       kv-root skey cancel? yield-between-chunks?: #t)
                                                     ((.@ kport get-slab) skey)))
                                             (dt   (flmax 0.0 (fl- (%now-ms) t0))))
                                        (when (and (not (cancel?)) (u8vector? raw))
                                          (let-values (((ok? nrec _tb) (ics-verify-emkv2-payload-cpu spec raw etks)))
                                            (when (and ok? (not (cancel?)) (or (not has-gdn) (fx= nrec exp-rec)))
                                              (let* ((rlen  (u8vector-length raw))
                                                     (rseq  (fx+ (atomic-fxbox-fetch-add!
                                                                   seq-box 1 (memory-order acquire-release)) 1))
                                                     (fence (make-causal-prefetch-fence-record
                                                              lgen md afp kdt tid gep cid tsha
                                                              #t #t nrec rlen 0)))
                                                (fanout-pool-insert-bounded!
                                                  pool-box
                                                  (make-causal-fanout-pool-entry cid raw fence rlen dt rseq #t)
                                                  max-k max-host)))))
                                        (lp (cdr rem))))))))))))
                (let ((old-wh (atomic-box-swap! fw.worker-box (vector th tids lgen)
                                                (memory-order acquire-release))))
                  (when (vector? old-wh) (%join-worker-quiet! (vector-ref old-wh 0))))
                (set! fw.prefetch-launched (fx+ fw.prefetch-launched (length targets)))
                (append (map causal-fanout-pool-entry-entity-id
                             (atomic-box-ref fw.pool-box (memory-order acquire)))
                        tids)))))))))

(def (%execute-single-cb-mount!
       prog (topo : ics-gpu-topology) drv (fw : causal-fanout-workspace)
       (focal-entity-id : :string) (raw : :u8vector) (f-etoks : :list)
       (tsha : :string) (clk : :fixnum) (cold-ws? : :boolean)
       (use-direct-live? : :boolean))
  (let ((ws   (causal-fanout-workspace-base-ws fw))
        (elen (length f-etoks)))
    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
    (epistemic-chat-reset! drv)
    (if use-direct-live?
      (let ((tu0 (%now-ms)))
        (let-values (((ok? _tb)
                      (ics-direct-live-mount-emkv-single-cb!
                        prog topo (causal-fanout-workspace-stage-pool fw) raw f-etoks)))
          (let ((up-ms (flmax 0.0 (fl- (%now-ms) tu0))))
            (if ok?
              (begin
                (gpu-prog-set-pos! prog elen)
                (set! (causal-fanout-workspace-live-mounted-entity-id fw) focal-entity-id)
                (set! (causal-fanout-workspace-live-dirty? fw) #f)
                (set! (causal-fanout-workspace-direct-live-mounts-1cb fw)
                  (fx+ (causal-fanout-workspace-direct-live-mounts-1cb fw) 1))
                (set! (three-tier-disk-uma-workspace-tier2-disk-hits ws)
                  (fx+ (three-tier-disk-uma-workspace-tier2-disk-hits ws) 1))
                (when cold-ws?
                  (set! (three-tier-disk-uma-workspace-tier2-cold-reloads ws)
                    (fx+ (three-tier-disk-uma-workspace-tier2-cold-reloads ws) 1)))
                (values #t 'direct-live-zero-dup 0 up-ms))
              (values #f 'reject-fail-closed 0 up-ms)))))
      (let* ((tu0   (%now-ms))
             (bnd   (ics-dual-target-mount-emkv-single-cb!
                      prog topo (causal-fanout-workspace-stage-pool fw) raw f-etoks))
             (up-ms (flmax 0.0 (fl- (%now-ms) tu0))))
        (if (physical-emmu-kv-bundle? bnd)
          (let* ((b    (:- bnd physical-emmu-kv-bundle))
                 (sbyt (physical-emmu-kv-bundle-total-bytes b))
                 (ne   (make-three-tier-uma-entry focal-entity-id b f-etoks tsha sbyt clk #t)))
            (hash-put! (three-tier-disk-uma-workspace-lru-entries-by-id ws) focal-entity-id ne)
            (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
              (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
            (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
              (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
            (gpu-prog-set-pos! prog elen)
            (set! (causal-fanout-workspace-live-mounted-entity-id fw) focal-entity-id)
            (set! (causal-fanout-workspace-live-dirty? fw) #f)
            (set! (causal-fanout-workspace-dual-target-mounts-1cb fw)
              (fx+ (causal-fanout-workspace-dual-target-mounts-1cb fw) 1))
            (set! (three-tier-disk-uma-workspace-tier2-disk-hits ws)
              (fx+ (three-tier-disk-uma-workspace-tier2-disk-hits ws) 1))
            (when cold-ws?
              (set! (three-tier-disk-uma-workspace-tier2-cold-reloads ws)
                (fx+ (three-tier-disk-uma-workspace-tier2-cold-reloads ws) 1)))
            (values #t 'dual-target-fused-1cb sbyt up-ms))
          (values #f 'reject-fail-closed 0 up-ms))))))

;; ============================================================================
;; 3. Workspace Lifecycle, Surgical `DRed` Defeat & Epoch Fence (`DL-1a`, `CF-2c..2f`)
;; ============================================================================

(def (unified-pipeline-mount-causal-fanout-workspace!
       (pipe : epistemic-unified-pipeline)
       (spine-text : :string)
       (entity-text-alist : :list)
       (causal-edges : :list)
       kv-slab-port:            (kv-slab-port #f)
       model-digest:            (model-digest : :string := "")
       kv-dtype:                (kv-dtype : :string := "f16")
       tenant-id:               (tenant-id : :string := "default")
       graph-epoch:             (graph-epoch : :fixnum := 1)
       max-uma-bytes:           (max-uma-bytes : :integer := 83886080)
       max-fanout-k:            (max-fanout-k : :fixnum := +direct-live-default-max-fanout-k+)
       max-prefetch-host-bytes: (max-prefetch-host-bytes : :integer := 536870912)
       write-through-disk?:     (write-through? : :boolean := #t)
       prefetch-enabled?:       (prefetch-enabled? : :boolean := #t)
       direct-live-zero-dup?:   (direct-live-zero-dup? : :boolean := #t)
       retain-tier1-snapshot?:  (retain-tier1-snapshot? : :boolean := #f)
       defeated-ids:            (defeated-ids : :list := '()))
  => causal-fanout-workspace
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((base  (unified-pipeline-mount-three-tier-workspace!
                    pipe spine-text entity-text-alist
                    kv-slab-port: kv-slab-port model-digest: model-digest
                    kv-dtype: kv-dtype tenant-id: tenant-id graph-epoch: graph-epoch
                    max-uma-bytes: max-uma-bytes write-through-disk?: write-through?
                    defeated-ids: defeated-ids))
           (prog  (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (spec  (ics-capture-emkv-cpu-topology-spec prog topo))
           (slen  (length (three-tier-disk-uma-workspace-spine-tokens base)))
           (etht  (three-tier-disk-uma-workspace-entity-tokens-by-id base))
           (sizes (map (lambda (pr)
                         (let* ((eid  (car pr))
                                (elen (fx+ slen (length (hash-ref etht eid '())))))
                           (cons eid (+ (ics-physical-emmu-kv-bundle-byte-size prog topo elen) 65536))))
                       entity-text-alist))
           (max-s (if (null? sizes) 65536 (apply max (map cdr sizes))))
           (spool (make-emmu-kv-reusable-stage-pool-empty (+ max-s 65536))))
      (make-causal-fanout-workspace
        base spec spool causal-edges sizes (fxmax 1 max-fanout-k) max-prefetch-host-bytes
        prefetch-enabled? direct-live-zero-dup? retain-tier1-snapshot?
        (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-box '()) (make-atomic-box #f)
        #f #f 0 0 0 0 0 0 0 0 0 0 0.0))))

(def (unified-pipeline-causal-fanout-defeat-entity!
       (fws : causal-fanout-workspace) (entity-id : :string)
       evict-pool?: (evict-pool? : :boolean := #t)) => :fixnum
  (using (fw fws :- causal-fanout-workspace)
    (let* ((ws   fw.base-ws)
           (defs (three-tier-disk-uma-workspace-defeated-ids ws)))
      (unless (member entity-id defs)
        (set! (three-tier-disk-uma-workspace-defeated-ids ws) (cons entity-id defs)))
      (let ((wh (atomic-box-ref fw.worker-box (memory-order acquire))))
        (when (and (vector? wh) (member entity-id (vector-ref wh 1)))
          (%cancel-and-drain-worker! fw #f)))
      (if evict-pool?
        (let ((ev (fanout-pool-evict-ids! fw.pool-box (list entity-id))))
          (set! fw.surgical-defeat-evicts (fx+ fw.surgical-defeat-evicts ev))
          ev)
        0))))

(def (unified-pipeline-causal-fanout-bump-epoch!
       (fws : causal-fanout-workspace)
       purge-pool?: (purge-pool? : :boolean := #t)) => :fixnum
  (using (fw fws :- causal-fanout-workspace)
    (let* ((ws  fw.base-ws)
           (nxt (fx+ (three-tier-disk-uma-workspace-graph-epoch ws) 1)))
      (set! (three-tier-disk-uma-workspace-graph-epoch ws) nxt)
      (%cancel-and-drain-worker! fw #f)
      (when purge-pool?
        (atomic-box-swap! fw.pool-box '() (memory-order acquire-release)))
      nxt)))

(def (unified-pipeline-causal-fanout-await-prefetch! (fws : causal-fanout-workspace)) => :boolean
  (let ((wh (atomic-box-swap! (causal-fanout-workspace-worker-box fws) #f (memory-order acquire-release))))
    (if (vector? wh) (begin (%join-worker-quiet! (vector-ref wh 0)) #t) #f)))

(def (unified-pipeline-causal-fanout-pooled-ids (fws : causal-fanout-workspace)) => :list
  (map causal-fanout-pool-entry-entity-id
       (atomic-box-ref (causal-fanout-workspace-pool-box fws) (memory-order acquire))))

(def (unified-pipeline-release-causal-fanout-workspace!
       (pipe : epistemic-unified-pipeline)
       (fws  : causal-fanout-workspace)
       spill-before-release?: (spill? : :boolean := #t)) => :integer
  (using ((p  pipe :- epistemic-unified-pipeline)
          (fw fws  :- causal-fanout-workspace))
    (%cancel-and-drain-worker! fw #t)
    (atomic-box-swap! fw.pool-box '() (memory-order acquire-release))
    (set! fw.live-mounted-entity-id #f)
    (set! fw.live-dirty? #f)
    (let* ((prog     (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (freed-st (emmu-kv-stage-pool-free! prog fw.stage-pool))
           (freed-t1 (unified-pipeline-release-three-tier-workspace!
                       pipe fw.base-ws spill-before-release?: spill?)))
      (+ freed-st freed-t1))))

(def (unified-pipeline-causal-fanout-workspace-stats (fws : causal-fanout-workspace)) => :list
  (using (fw fws :- causal-fanout-workspace)
    (let* ((base-st (unified-pipeline-three-tier-workspace-stats fw.base-ws))
           (sp      fw.stage-pool)
           (pool    (atomic-box-ref fw.pool-box (memory-order acquire)))
           (host-b  (fanout-pool-host-bytes pool))
           (t1-act  (three-tier-disk-uma-workspace-active-uma-bytes fw.base-ws))
           (st-cap  (emmu-kv-reusable-stage-pool-stage-cap-bytes sp))
           (tot-alc (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes fw.base-ws)
                       (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp)))
           (tot-frd (+ (three-tier-disk-uma-workspace-freed-gpu-bytes fw.base-ws)
                       (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp)))
           (zleak?  (and (= t1-act 0) (= st-cap 0) (= tot-alc tot-frd) (= host-b 0))))
      (append
        base-st
        `((total-allocated-gpu-bytes  . ,tot-alc)
          (total-freed-gpu-bytes      . ,tot-frd)
          (stage-cap-bytes            . ,st-cap)
          (stage-reuse-hits           . ,(emmu-kv-reusable-stage-pool-reuse-hits sp))
          (stage-realloc-count        . ,(emmu-kv-reusable-stage-pool-realloc-count sp))
          (total-zero-gpu-leak?       . ,zleak?)
          (fanout-pool-count          . ,(length pool))
          (max-fanout-k               . ,fw.max-fanout-k)
          (prefetch-launched          . ,fw.prefetch-launched)
          (prefetch-hits              . ,fw.prefetch-hits)
          (diamond-sibling-hits       . ,fw.diamond-sibling-hits)
          (direct-live-mounts-1cb     . ,fw.direct-live-mounts-1cb)
          (dual-target-mounts-1cb     . ,fw.dual-target-mounts-1cb)
          (surgical-defeat-evicts     . ,fw.surgical-defeat-evicts)
          (prefetch-mispredicts       . ,fw.prefetch-mispredicts)
          (prefetch-stale-rejects     . ,fw.prefetch-stale-rejects)
          (prefetch-cancelled         . ,fw.prefetch-cancelled)
          (fg-disk-bytes-avoided      . ,fw.fg-disk-bytes-avoided)
          (active-prefetch-host-bytes . ,host-b)
          (max-prefetch-host-bytes    . ,fw.max-prefetch-host-bytes)
          (speculative-gpu-bytes      . 0)
          (last-bg-disk-io-ms         . ,fw.last-bg-disk-io-ms))))))

;; ============================================================================
;; 4. Direct-to-Live 1-CB + Causal Diamond Fan-Out Switch Query (`DL-1a..1e`, `CF-2a..2f`)
;; ============================================================================

(def (unified-pipeline-causal-fanout-focal-switch-query!
       (pipe : epistemic-unified-pipeline)
       (fws  : causal-fanout-workspace)
       (focal-entity-id : :string)
       (query-text      : :string)
       max-tokens:     (max-tokens : :fixnum := 24)
       certificate:    (cert-opt #f)
       evict-chatter?: (evict-chatter? : :boolean := #t)
       policy:         (policy CausalDiamondFanoutPolicy.))
  => causal-fanout-switch-receipt
  (using ((p  pipe :- epistemic-unified-pipeline)
          (fw fws  :- causal-fanout-workspace))
    (let* ((ws      fw.base-ws)
           (drv     p.chat-drv)
           (sess    (epistemic-chat-driver-sess drv))
           (prog    (model-session-graph sess))
           (topo    (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (bk      (epistemic-chat-certified-super32-bank drv))
           (nglob   (%pipeline-global-layers p))
           (has-gdn (three-tier-disk-uma-workspace-has-gdn? ws))
           (req-c   (coerce-information-certificate (or cert-opt p.certificate)))
           (eff-r   (fxmax (cert-strictness-rank req-c) (model-global-union-bound-floor-rank nglob)))
           (eff-c   (if (fx> eff-r (cert-strictness-rank req-c)) ArgmaxInvariantCert. req-c))
           (lru-ht  (three-tier-disk-uma-workspace-lru-entries-by-id ws))
           (etok-ht (three-tier-disk-uma-workspace-entity-tokens-by-id ws))
           (f-etoks (append (three-tier-disk-uma-workspace-spine-tokens ws)
                            (hash-ref etok-ht focal-entity-id '())))
           (elen    (length f-etoks))
           (tsha    (ics-anchor-tokens-sha256-hex f-etoks))
           (est-b   (ics-physical-emmu-kv-bundle-byte-size prog topo elen))
           (hit-e   (hash-get lru-ht focal-entity-id))
           (t1-hit? (three-tier-uma-entry? hit-e))
           (def?    (and (member focal-entity-id (three-tier-disk-uma-workspace-defeated-ids ws)) #t))
           (kport   (three-tier-disk-uma-workspace-kv-slab-port ws))
           (live-q  (make-tier-disk-live-query
                      (three-tier-disk-uma-workspace-model-digest ws)
                      (three-tier-disk-uma-workspace-arch-fp ws)
                      (three-tier-disk-uma-workspace-kv-dtype ws)
                      (three-tier-disk-uma-workspace-tenant-id ws)
                      (three-tier-disk-uma-workspace-graph-epoch ws)
                      focal-entity-id tsha has-gdn
                      (three-tier-disk-uma-workspace-expected-recur-bufs ws)))
           (q-toks  (model-session-encode-text sess query-text))
           (q-len   (length q-toks))
           (q-pf-n  (fxmax 0 (fx- q-len 1)))
           (q-pfx   (%take-first q-toks q-pf-n))
           (cold-ws? (fx= (hash-length lru-ht) 0))
           (tsw0    (%now-ms))
           (fg-dio-ms 0.0) (bg-dio-ms 0.0) (gpu-up-ms 0.0)
           (fg-read-b 0) (avoid-b 0) (extra-priv-b 0)
           (pref-hit? #f) (mounted? #f) (sib-kept-n 0)
           (stale-d 0) (misp-d 0) (ev-n 0) (sp-d 0) (cut-pf 0)
           (pmode   'tier2-rejected-fallback-ssot)
           (preason 'tier2-disk-slab-miss)
           (mstrat  'cold-ssot-dyadic-prefill)
           (popped  #f) (pplan #f))
      ;; 1. Resolve GPU-zero multi-branch causal diamond pool (`CF-2a..2e`)
      (let ((in-pool-now (fanout-pool-find (atomic-box-ref fw.pool-box (memory-order acquire)) focal-entity-id)))
        (cond
          (in-pool-now
           (%cancel-and-drain-worker! fw #f)
           (set! popped (fanout-pool-pop-entity! fw.pool-box focal-entity-id)))
          (else
           (let ((wh (atomic-box-ref fw.worker-box (memory-order acquire))))
             (cond
               ((and (vector? wh) (member focal-entity-id (vector-ref wh 1)))
                (unified-pipeline-causal-fanout-await-prefetch! fw)
                (set! popped (fanout-pool-pop-entity! fw.pool-box focal-entity-id)))
               ((vector? wh)
                (%cancel-and-drain-worker! fw #t)
                (set! popped (fanout-pool-pop-entity! fw.pool-box focal-entity-id))
                (unless (causal-fanout-pool-entry? popped)
                  (set! misp-d 1)
                  (set! fw.prefetch-mispredicts (fx+ fw.prefetch-mispredicts 1))))
               (else
                (set! popped (fanout-pool-pop-entity! fw.pool-box focal-entity-id))))))))
      (set! sib-kept-n (length (atomic-box-ref fw.pool-box (memory-order acquire))))
      (when (causal-fanout-pool-entry? popped)
        (using (pe (:- popped causal-fanout-pool-entry) :- causal-fanout-pool-entry)
          (set! bg-dio-ms pe.bg-io-ms)
          (set! fw.last-bg-disk-io-ms bg-dio-ms)
          (set! pplan (causal-fanout-evaluate-pool-promote
                        policy pe.fence live-q def? #t pe.disk-backed? fw.retain-tier1-snapshot?
                        (three-tier-disk-uma-workspace-active-uma-bytes ws)
                        est-b (three-tier-disk-uma-workspace-max-uma-bytes ws)))
          (when (eq? (causal-fanout-pool-promote-plan-decision pplan) 'reject-stale-or-defeated)
            (set! stale-d 1)
            (set! fw.prefetch-stale-rejects (fx+ fw.prefetch-stale-rejects 1))
            (set! preason (causal-fanout-pool-promote-plan-reason pplan))
            (set! popped #f))))
      ;; 2. Mount via Tier-1 / Causal Fan-Out Direct-Live 1-CB / Sync Direct-Live 1-CB / Cold SSOT
      (set! (three-tier-disk-uma-workspace-lru-clock ws)
        (fx+ (three-tier-disk-uma-workspace-lru-clock ws) 1))
      (let ((clk (three-tier-disk-uma-workspace-lru-clock ws)))
        (cond
          (t1-hit?
           (let ((le (:- hit-e three-tier-uma-entry)))
             (set! pmode 'tier1-uma-hit) (set! preason 'tier1-uma-slab-resident-hit)
             (set! mstrat 'tier1-uma-mount-1cb)
             (set! (three-tier-uma-entry-last-access-seq le) clk)
             (set! (three-tier-disk-uma-workspace-tier1-hits ws)
               (fx+ (three-tier-disk-uma-workspace-tier1-hits ws) 1))
             (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
             (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
             (epistemic-chat-reset! drv)
             (unless (ics-mount-physical-emmu-kv-bundle!
                       prog topo (three-tier-uma-entry-bundle le) 0 (fxmax 1 (fx+ elen q-pf-n)))
               (error "causal-fanout-switch: Tier-1 bundle mount failed" focal-entity-id))
             (gpu-prog-set-pos! prog elen)
             (set! fw.live-mounted-entity-id focal-entity-id) (set! fw.live-dirty? #f)
             (set! mounted? #t)))
          ((and (causal-fanout-pool-entry? popped)
                (causal-fanout-pool-promote-plan? pplan)
                (memq (causal-fanout-pool-promote-plan-decision pplan)
                      '(promote-direct-live-zero-fg-io promote-dual-target-zero-fg-io)))
           (using (pe (:- popped causal-fanout-pool-entry) :- causal-fanout-pool-entry)
             (let ((dl? (eq? (causal-fanout-pool-promote-plan-decision pplan) 'promote-direct-live-zero-fg-io)))
               (let-values (((ok? strat priv-b up-ms)
                             (%execute-single-cb-mount!
                               prog topo drv fw focal-entity-id pe.payload f-etoks tsha clk cold-ws? dl?)))
                 (set! gpu-up-ms up-ms)
                 (when ok?
                   (set! fw.prefetch-hits (fx+ fw.prefetch-hits 1))
                   (when (fx> sib-kept-n 0)
                     (set! fw.diamond-sibling-hits (fx+ fw.diamond-sibling-hits 1)))
                   (set! avoid-b (u8vector-length pe.payload))
                   (set! fw.fg-disk-bytes-avoided (+ fw.fg-disk-bytes-avoided avoid-b))
                   (set! pref-hit? #t)
                   (set! pmode (if dl? 'causal-fanout-direct-live-zero-fg-io 'causal-fanout-dual-target-zero-fg-io))
                   (set! preason pmode)
                   (set! mstrat strat) (set! extra-priv-b priv-b) (set! mounted? #t))))))
          (else
           (let* ((td0      (%now-ms))
                  (disk-raw (and kport ((.@ kport get-slab) (three-tier-workspace-make-slab-key ws focal-entity-id tsha))))
                  (fence-o  (and (u8vector? disk-raw)
                                 (make-tier-disk-slab-fence
                                   (three-tier-disk-uma-workspace-model-digest ws)
                                   (three-tier-disk-uma-workspace-arch-fp ws)
                                   (three-tier-disk-uma-workspace-kv-dtype ws)
                                   (three-tier-disk-uma-workspace-tenant-id ws)
                                   (three-tier-disk-uma-workspace-graph-epoch ws)
                                   focal-entity-id tsha #t def?
                                   (three-tier-disk-uma-workspace-expected-recur-bufs ws)))))
             (when kport
               (set! fg-dio-ms (flmax 0.0 (fl- (%now-ms) td0)))
               (when (u8vector? disk-raw) (set! fg-read-b (u8vector-length disk-raw))))
             (let* ((plan (three-tier-evaluate-slab-switch
                            policy focal-entity-id #f fence-o live-q elen (:- est-b :fixnum)
                            (:- (three-tier-disk-uma-workspace-active-uma-bytes ws) :fixnum)
                            (:- (three-tier-disk-uma-workspace-max-uma-bytes ws) :fixnum)
                            (%ws-lru-tuples ws) nglob has-gdn (cert-strictness-rank eff-c)))
                    (evpl (three-tier-slab-switch-plan-eviction-plan-opt plan))
                    (vids (if (uma-slab-lru-eviction-plan? evpl)
                            (uma-slab-lru-eviction-plan-victim-ids (:- evpl uma-slab-lru-eviction-plan))
                            '())))
               (set! pmode (three-tier-slab-switch-plan-mode plan))
               (when (eq? preason 'tier2-disk-slab-miss)
                 (set! preason (three-tier-slab-switch-plan-reason plan)))
               (when (and (eq? pmode 'tier2-disk-warm-reload) (u8vector? disk-raw))
                 (let* ((md  (direct-live-choose-mount-plan
                               policy #t #t fw.retain-tier1-snapshot?
                               (three-tier-disk-uma-workspace-active-uma-bytes ws)
                               est-b (three-tier-disk-uma-workspace-max-uma-bytes ws)))
                        (dl? (and fw.direct-live-zero-dup?
                                  (eq? (direct-live-mount-decision-strategy md) 'direct-live-zero-dup))))
                   (unless dl?
                     (set! ev-n (length vids))
                     (set! sp-d (three-tier-workspace-spill-and-evict-victims! prog topo ws vids)))
                   (let-values (((ok? strat priv-b up-ms)
                                 (%execute-single-cb-mount!
                                   prog topo drv fw focal-entity-id disk-raw f-etoks tsha clk cold-ws? dl?)))
                     (set! gpu-up-ms up-ms)
                     (when ok?
                       (set! pmode (if dl? 'tier2-sync-direct-live-1cb 'tier2-sync-dual-target-1cb))
                       (set! preason pmode)
                       (set! mstrat strat) (set! extra-priv-b priv-b) (set! mounted? #t)))))))))
        (unless mounted?
          (let* ((plan (three-tier-evaluate-slab-switch
                         policy focal-entity-id #f #f live-q elen (:- est-b :fixnum)
                         (:- (three-tier-disk-uma-workspace-active-uma-bytes ws) :fixnum)
                         (:- (three-tier-disk-uma-workspace-max-uma-bytes ws) :fixnum)
                         (%ws-lru-tuples ws) nglob has-gdn (cert-strictness-rank eff-c)))
                 (evpl (three-tier-slab-switch-plan-eviction-plan-opt plan))
                 (vids (if (uma-slab-lru-eviction-plan? evpl)
                         (uma-slab-lru-eviction-plan-victim-ids (:- evpl uma-slab-lru-eviction-plan))
                         '())))
            (set! ev-n (length vids))
            (set! sp-d (three-tier-workspace-spill-and-evict-victims! prog topo ws vids)))
          (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
          (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
          (epistemic-chat-reset! drv)
          (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
            (lambda ()
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess (%list->s32 f-etoks) elen))
                verify-track: +six-law-track-flat-strict-zero-ulp+
                capturing-emmu-slab?: #t)))
          (let* ((bnd  (ics-capture-physical-emmu-kv-bundle! prog topo 0 elen))
                 (sbyt (physical-emmu-kv-bundle-total-bytes bnd))
                 (ne   (make-three-tier-uma-entry focal-entity-id bnd f-etoks tsha sbyt clk #f)))
            (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
              (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
            (set! (three-tier-disk-uma-workspace-tier1-misses ws)
              (fx+ (three-tier-disk-uma-workspace-tier1-misses ws) 1))
            (when (and (three-tier-disk-uma-workspace-write-through-disk? ws) (not def?))
              (let ((ts0 (%now-ms)))
                (when (three-tier-workspace-spill-entry-to-disk! prog topo ws ne)
                  (set! sp-d (fx+ sp-d 1)))
                (set! fg-dio-ms (fl+ fg-dio-ms (flmax 0.0 (fl- (%now-ms) ts0))))))
            (if (and fw.direct-live-zero-dup?
                     (not fw.retain-tier1-snapshot?)
                     (three-tier-uma-entry-spilled-disk? ne))
              (let ((fr (ics-free-physical-emmu-kv-bundle! prog bnd)))
                (set! (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                  (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws) fr))
                (set! extra-priv-b 0))
              (begin
                (hash-put! lru-ht focal-entity-id ne)
                (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                  (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                (set! extra-priv-b sbyt)))
            (set! fw.live-mounted-entity-id focal-entity-id) (set! fw.live-dirty? #f)
            (set! cut-pf elen) (set! mstrat 'cold-ssot-dyadic-prefill))))
      ;; 3. Prefill query delta, sync Super32 once, launch Top-K Causal Diamond Fan-Out, decode!
      (let* ((tot-pos  (fx+ elen q-pf-n))
             (sw-ms    (flmax 0.0 (fl- (%now-ms) tsw0))))
        (when (fx> q-pf-n 0)
          (with-prefill-chunk-cap +dyadic-prefill-max-chunk+
            (lambda ()
              (with-six-law-oopp-context
                (lambda () (model-session-prefill-delta! sess (%list->s32 q-pfx) tot-pos))
                verify-track: +six-law-track-flat-strict-zero-ulp+
                capturing-emmu-slab?: #t))))
        (when (certified-super32-bank? bk)
          (let ((b (:- bk certified-super32-bank)))
            (certified-super32-bank-clear-org-anchors! b)
            (certified-super32-bank-clear-org-excludes! b)
            (certified-super32-bank-set-certificate! b eff-c)
            (certified-super32-bank-sync-full! b tot-pos)))
        (let-values (((fb0 _iu0) (%super32-full-and-incr-counts bk)))
          (let* ((pooled-after (%launch-causal-fanout-batch! fw focal-entity-id policy))
                 (last-tok     (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                 (ftape        (append f-etoks q-toks)))
            (set! (epistemic-chat-driver-cur-tok drv) last-tok)
            (set! (epistemic-chat-driver-tape-ids drv) ftape)
            (%seed-focal-only-drafters! drv (three-tier-disk-uma-workspace-tenant-id ws) f-etoks ftape)
            (let-values (((reply rids dec-ms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
              (let-values (((fb1 _iu1) (%super32-full-and-incr-counts bk)))
                (let* ((ng      (length rids))
                       (tok-s   (if (and (fx> ng 0) (fl> dec-ms 0.0)) (fl/ (fl* 1000.0 (exact->inexact ng)) dec-ms) 0.0))
                       (full-d  (fx- fb1 fb0))
                       (sp      fw.stage-pool)
                       (tot-alc (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                                   (emmu-kv-reusable-stage-pool-allocated-gpu-bytes sp)))
                       (tot-frd (+ (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                                   (emmu-kv-reusable-stage-pool-freed-gpu-bytes sp)))
                       (host-b  (fanout-pool-host-bytes (atomic-box-ref fw.pool-box (memory-order acquire)))))
                  (set! fw.live-dirty? #t)
                  (when evict-chatter?
                    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                    (gpu-prog-set-pos! prog elen))
                  (make-causal-fanout-switch-receipt
                    focal-entity-id pmode preason mstrat pref-hit? sib-kept-n pooled-after
                    fg-read-b avoid-b extra-priv-b
                    (emmu-kv-reusable-stage-pool-stage-cap-bytes sp)
                    (emmu-kv-reusable-stage-pool-reuse-hits sp)
                    cut-pf q-pf-n ev-n sp-d stale-d misp-d full-d
                    (three-tier-disk-uma-workspace-active-uma-bytes ws)
                    tot-alc tot-frd host-b 0
                    sw-ms fg-dio-ms bg-dio-ms gpu-up-ms dec-ms ng tok-s reply))))))))))

(.def (EpistemicDirectMountFanoutPipeline. @ EpistemicCausalLookaheadDiskPipeline.)
  feature-name:                    'constitutional-law-direct-live-1cb-causal-diamond-fanout
  policy:                          CausalDiamondFanoutPolicy.
  direct-live-zero-dup-1cb?:       #t
  dual-target-fused-1cb?:          #t
  reusable-shared-stage?:          #t
  multi-branch-causal-fanout?:     #t
  gpu-zero-speculative-isolation?: #t
  surgical-dred-branch-eviction?:  #t
  .mount-workspace!:               unified-pipeline-mount-causal-fanout-workspace!
  .defeat-entity!:                 unified-pipeline-causal-fanout-defeat-entity!
  .bump-epoch!:                    unified-pipeline-causal-fanout-bump-epoch!
  .await-prefetch!:                unified-pipeline-causal-fanout-await-prefetch!
  .pooled-ids:                     unified-pipeline-causal-fanout-pooled-ids
  .focal-switch-query!:            unified-pipeline-causal-fanout-focal-switch-query!
  .release-workspace!:             unified-pipeline-release-causal-fanout-workspace!
  .workspace-stats:                unified-pipeline-causal-fanout-workspace-stats)
