;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-causal-lookahead-disk-closure
;;;
;;; Constitutional Law 23 — Zero-Copy Streaming `KONTSLB1` Framing & Causal-Graph
;;; (`Org/GQL` `:AFTER:` / `:DEPENDS_ON:`) GPU-Zero Asynchronous Lookahead Tier-2
;;; Prefetch Closure (`EpistemicCausalLookaheadDiskPipeline.`).
;;; Extends `EpistemicPrefixFloorDiskTierPipeline.` via pure POO/CLOS-MOP;
;;; formally verified in `StreamingKontslbAndCausalLookaheadPrefetchSafety.lean`
;;; and `IcsStreamingKontslbCausalLookaheadSpec.lean` (`0 sorry`, `0 axiom`).
;;; Pure Gerbil Scheme + sanctioned Tier-1 ports: `speculative_gpu_bytes = 0`,
;;; ZERO C/FFI, ZERO raw I/O, ZERO `eval`, ZERO raw `box`, ZERO silent catches.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name
                 host-thread-join!)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-dyadic-tiered-uma-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-prefix-floor-tiered-disk-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-lookahead-prefetch-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+)
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
                 epistemic-context-wave-bridge?
                 epistemic-context-bridge-seed-grounded-nodes!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/suffix-tree-drafter
                 mb-pool-reset!
                 suffix-drafter-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
                 epistemic-wave-session-mb-pool
                 epistemic-wave-session-suffix-drv
                 epistemic-wave-session-epistemic-ctx-opt
                 epistemic-wave-session-entropy-gov
                 pb-session-discard-pending-r1!
                 pb-session-flush!
                 pb-session-seed-tokens!)
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-emmu-kv-slab-codec.ss"
        "epistemic-prefix-floor-disk-tier-closure.ss")

(export
  (struct-out causal-prefetch-slot)
  (struct-out causal-lookahead-workspace)
  (struct-out causal-lookahead-switch-receipt)
  causal-lookahead-worker-fault-count
  reset-causal-lookahead-worker-fault-count!
  unified-pipeline-mount-causal-lookahead-workspace!
  unified-pipeline-causal-lookahead-defeat-entity!
  unified-pipeline-causal-lookahead-bump-epoch!
  unified-pipeline-causal-lookahead-await-prefetch!
  unified-pipeline-causal-lookahead-focal-switch-query!
  unified-pipeline-release-causal-lookahead-workspace!
  unified-pipeline-causal-lookahead-workspace-stats
  EpistemicCausalLookaheadDiskPipeline.)

(def *causal-lookahead-worker-faults* (make-atomic-fxbox 0))

(def (causal-lookahead-worker-fault-count) => :fixnum
  (atomic-fxbox-ref *causal-lookahead-worker-faults* (memory-order acquire)))

(def (reset-causal-lookahead-worker-fault-count!) => :void
  (atomic-fxbox-set! *causal-lookahead-worker-faults* 0 (memory-order release))
  (void))

(def (%record-worker-fault! _e) => :boolean
  (atomic-fxbox-fetch-add! *causal-lookahead-worker-faults* 1 (memory-order relaxed))
  #f)

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n) (s32vector-set! v i (:- (car cur) :fixnum)) (lp (cdr cur) (fx+ i 1))))
    v))

(def (%take-first (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur)) (reverse acc) (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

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

;; ============================================================================
;; 1. GPU-Zero Lock-Free Causal Prefetch Slot & Workspace Structs
;; ============================================================================

;; Immutable snapshot published into `prefetch-slot-box` via CAS / swap (`CP-2b`).
(defstruct causal-prefetch-slot
  ((stage       : :symbol)   ;; 'in-flight | 'ready | 'failed | 'cancelled
   (slot-gen    : :fixnum)
   (entity-id   : :string)
   (worker-th   : :t)        ;; sanctioned `host-thread-spawn/name` handle
   (fence       : causal-prefetch-fence-record)
   (payload-opt : :t)        ;; `#f` or verified `:u8vector` (`0 B` GPU memory!)
   (bg-io-ms    : :flonum))
  transparent: #t
  final: #t)

(defstruct causal-lookahead-workspace
  ((base-ws                 : three-tier-disk-uma-workspace)
   (cpu-topo-spec           : emkv-cpu-topology-spec)
   (causal-edges            : :list)      ;; `Org/GQL` `:AFTER:` / `:DEPENDS_ON:` `(src . dst)` list
   (entity-size-alist       : :list)      ;; `(entity-id . est-slab-bytes)`
   (max-prefetch-host-bytes : :integer)
   (prefetch-enabled?       : :boolean)
   (prefetch-gen-box        : :t)         ;; `atomic-fxbox` generation fence
   (prefetch-slot-box       : :t)         ;; `atomic-box` holding `#f` or `causal-prefetch-slot`
   (prefetch-launched       : :fixnum)
   (prefetch-hits           : :fixnum)
   (prefetch-mispredicts    : :fixnum)
   (prefetch-stale-rejects  : :fixnum)
   (prefetch-cancelled      : :fixnum)
   (fg-disk-bytes-avoided   : :integer)
   (last-bg-disk-io-ms      : :flonum))
  transparent: #t)

(defstruct causal-lookahead-switch-receipt
  ((admitted?                  : :boolean)
   (mode                       : :symbol) ;; 'tier1-uma-hit | 'causal-lookahead-hit-zero-fg-io | 'tier2-disk-warm-reload | 'tier2-rejected-fallback-ssot
   (reason                     : :symbol)
   (focal-entity-id            : :string)
   (next-prefetch-entity-id    : :string)
   (prefetch-launched?         : :boolean)
   (prefetch-hit?              : :boolean)
   (cut-reprefill-tokens       : :fixnum)
   (slab-bytes                 : :integer)
   (evictions-triggered        : :fixnum)
   (disk-spills-delta          : :fixnum)
   (disk-rejects-delta         : :fixnum)
   (prefetch-stale-rejects-d   : :fixnum)
   (prefetch-mispredicts-d     : :fixnum)
   (fg-disk-read-bytes         : :integer)
   (fg-disk-bytes-avoided-d    : :integer)
   (speculative-gpu-bytes      : :integer)
   (full-env-delta             : :fixnum)
   (incr-env-delta             : :fixnum)
   (active-uma-bytes           : :integer)
   (allocated-gpu-bytes        : :integer)
   (freed-gpu-bytes            : :integer)
   (switch-ms                  : :flonum)
   (fg-disk-io-ms              : :flonum)
   (bg-disk-io-ms              : :flonum)
   (fg-gpu-upload-ms           : :flonum)
   (query-prefill-ms           : :flonum)
   (decode-ms                  : :flonum)
   (gen-tokens                 : :fixnum)
   (tok-per-sec                : :flonum)
   (bpat-stats                 : :t)
   (reply-text                 : :string))
  transparent: #t
  final: #t)

(def (%kport-kv-root-opt kport)
  (and kport
       (let* ((st-f (.@ kport slab-stats))
              (st   (and (procedure? st-f) (st-f)))
              (pr   (and (list? st) (assq 'kv-root st))))
         (and pr (string? (cdr pr)) (cdr pr)))))

(def (%ws-resident-ids (ws : three-tier-disk-uma-workspace)) => :list
  (let ((out '()))
    (hash-for-each
      (lambda (eid _ent) (set! out (cons eid out)))
      (three-tier-disk-uma-workspace-lru-entries-by-id ws))
    out))

(def (%ws-lru-tuples (ws : three-tier-disk-uma-workspace)) => :list
  (let ((out '()))
    (hash-for-each
      (lambda (eid ent)
        (set! out (cons (list eid
                              (:- (three-tier-uma-entry-slab-bytes ent) :fixnum)
                              (three-tier-uma-entry-last-access-seq ent))
                        out)))
      (three-tier-disk-uma-workspace-lru-entries-by-id ws))
    out))

(def (%join-worker-quiet! th) => :void
  (when th
    (with-catch %record-worker-fault!
      (lambda () (host-thread-join! th) #t)))
  (void))

;; Cancel and cleanly drain any in-flight or ready speculative prefetch (`CP-2b`).
(def (%cancel-and-drain-prefetch! (cws : causal-lookahead-workspace) (count-cancel? : :boolean)) => :void
  (atomic-fxbox-fetch-add! (causal-lookahead-workspace-prefetch-gen-box cws) 1 (memory-order acquire-release))
  (let ((old (atomic-box-swap! (causal-lookahead-workspace-prefetch-slot-box cws) #f (memory-order acquire-release))))
    (when (causal-prefetch-slot? old)
      (let ((sl (:- old causal-prefetch-slot)))
        (when (and count-cancel? (eq? (causal-prefetch-slot-stage sl) 'in-flight))
          (set! (causal-lookahead-workspace-prefetch-cancelled cws)
            (fx+ (causal-lookahead-workspace-prefetch-cancelled cws) 1)))
        (%join-worker-quiet! (causal-prefetch-slot-worker-th sl)))))
  (void))

;; Spawn ONE GPU-zero background `host-thread-spawn/name` streaming `KONTSLB1` + SHA-256 +
;; CPU `"EMKV2"` verifier worker (`CP-2a`, `CP-2b`, `ZP-1a`, `ZP-1b`).
(def (%maybe-launch-causal-prefetch!
       (cws : causal-lookahead-workspace)
       (current-entity-id : :string)
       (policy : :t))
  (using (cw cws :- causal-lookahead-workspace)
    (let* ((ws    cw.base-ws)
           (kport (three-tier-disk-uma-workspace-kv-slab-port ws)))
      (if (or (not cw.prefetch-enabled?)
              (not kport)
              (causal-prefetch-slot? (atomic-box-ref cw.prefetch-slot-box (memory-order acquire))))
        (values #f "")
        (let ((cplan (causal-lookahead-pick-candidate
                       policy
                       current-entity-id
                       cw.causal-edges
                       (%ws-resident-ids ws)
                       (three-tier-disk-uma-workspace-defeated-ids ws)
                       cw.entity-size-alist
                       (three-tier-disk-uma-workspace-max-uma-bytes ws)
                       cw.max-prefetch-host-bytes
                       0)))
          (if (not (causal-lookahead-candidate-plan-launch? cplan))
            (values #f "")
            (let* ((cand-id  (causal-lookahead-candidate-plan-candidate-entity-id cplan))
                   (est-b    (causal-lookahead-candidate-plan-est-slab-bytes cplan))
                   (etoks    (append (three-tier-disk-uma-workspace-spine-tokens ws)
                                     (hash-ref (three-tier-disk-uma-workspace-entity-tokens-by-id ws)
                                               cand-id '())))
                   (tsha     (ics-anchor-tokens-sha256-hex etoks))
                   (key      (three-tier-workspace-make-slab-key ws cand-id tsha))
                   (my-gen   (atomic-fxbox-ref cw.prefetch-gen-box (memory-order acquire)))
                   (mdig     (three-tier-disk-uma-workspace-model-digest ws))
                   (afp      (three-tier-disk-uma-workspace-arch-fp ws))
                   (kvdt     (three-tier-disk-uma-workspace-kv-dtype ws))
                   (ten      (three-tier-disk-uma-workspace-tenant-id ws))
                   (gep      (three-tier-disk-uma-workspace-graph-epoch ws))
                   (spec     cw.cpu-topo-spec)
                   (kv-root  (%kport-kv-root-opt kport))
                   (gen-box  cw.prefetch-gen-box)
                   (slot-box cw.prefetch-slot-box)
                   (init-f   (make-causal-prefetch-fence-record
                               my-gen mdig afp kvdt ten gep cand-id tsha
                               #f #f 0 est-b 0))
                   (cancel?  (lambda ()
                               (not (fx= (atomic-fxbox-ref gen-box (memory-order acquire)) my-gen))))
                   (th       (host-thread-spawn/name
                               'kont-causal-lookahead-prefetch
                               (lambda ()
                                 (with-catch
                                   %record-worker-fault!
                                   (lambda ()
                                     (let* ((t0  (%now-ms))
                                            (raw (if kv-root
                                                   (emmu-kv-disk-accelerator-read-verified-cancellable
                                                     kv-root key cancel?
                                                     yield-between-chunks?: #t)
                                                   ((.@ kport get-slab) key)))
                                            (dt  (flmax 0.0 (fl- (%now-ms) t0)))
                                            (cur (atomic-box-ref slot-box (memory-order acquire))))
                                       (cond
                                         ((or (eq? raw 'cancelled) (cancel?))
                                          (when (and (causal-prefetch-slot? cur)
                                                     (fx= (causal-prefetch-slot-slot-gen (:- cur causal-prefetch-slot)) my-gen))
                                            (atomic-box-compare-and-swap!
                                              slot-box cur
                                              (make-causal-prefetch-slot
                                                'cancelled my-gen cand-id (causal-prefetch-slot-worker-th (:- cur causal-prefetch-slot))
                                                init-f #f dt)
                                              (memory-order acquire-release))))
                                         ((u8vector? raw)
                                          (let-values (((ok? nrec _tb) (ics-verify-emkv2-payload-cpu spec raw etoks)))
                                            (let* ((rf (make-causal-prefetch-fence-record
                                                         my-gen mdig afp kvdt ten gep cand-id tsha
                                                         #t ok? nrec (u8vector-length raw) 0))
                                                   (nxt (make-causal-prefetch-slot
                                                          (if ok? 'ready 'failed)
                                                          my-gen cand-id
                                                          (if (causal-prefetch-slot? cur)
                                                            (causal-prefetch-slot-worker-th (:- cur causal-prefetch-slot))
                                                            #f)
                                                          rf (if ok? raw #f) dt)))
                                              (when (and (not (cancel?))
                                                         (causal-prefetch-slot? cur)
                                                         (fx= (causal-prefetch-slot-slot-gen (:- cur causal-prefetch-slot)) my-gen))
                                                (atomic-box-compare-and-swap!
                                                  slot-box cur nxt (memory-order acquire-release))))))
                                         (else
                                          (when (and (causal-prefetch-slot? cur)
                                                     (fx= (causal-prefetch-slot-slot-gen (:- cur causal-prefetch-slot)) my-gen))
                                            (atomic-box-compare-and-swap!
                                              slot-box cur
                                              (make-causal-prefetch-slot
                                                'failed my-gen cand-id (causal-prefetch-slot-worker-th (:- cur causal-prefetch-slot))
                                                init-f #f dt)
                                              (memory-order acquire-release)))))))))))
                   (in-slot  (make-causal-prefetch-slot 'in-flight my-gen cand-id th init-f #f 0.0)))
              (atomic-box-compare-and-swap! slot-box #f in-slot (memory-order acquire-release))
              (set! cw.prefetch-launched (fx+ cw.prefetch-launched 1))
              (values #t cand-id))))))))

;; ============================================================================
;; 2. Public Lifecycle & Dynamic Epistemic Invalidators (`CP-2b`, `CP-2c`)
;; ============================================================================

(def (unified-pipeline-mount-causal-lookahead-workspace!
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
       max-prefetch-host-bytes: (max-prefetch-host-bytes : :integer := 134217728)
       write-through-disk?:     (write-through? : :boolean := #t)
       prefetch-enabled?:       (prefetch-enabled? : :boolean := #t)
       defeated-ids:            (defeated-ids : :list := '()))
  => causal-lookahead-workspace
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((base  (unified-pipeline-mount-three-tier-workspace!
                    pipe spine-text entity-text-alist
                    kv-slab-port: kv-slab-port
                    model-digest: model-digest
                    kv-dtype: kv-dtype
                    tenant-id: tenant-id
                    graph-epoch: graph-epoch
                    max-uma-bytes: max-uma-bytes
                    write-through-disk?: write-through?
                    defeated-ids: defeated-ids))
           (prog  (model-session-graph (epistemic-chat-driver-sess p.chat-drv)))
           (topo  (:- (epistemic-chat-ics-emmu-kv-topology-opt p.ekv-sess) ics-gpu-topology))
           (spec  (ics-capture-emkv-cpu-topology-spec prog topo))
           (slen  (length (three-tier-disk-uma-workspace-spine-tokens base)))
           (etht  (three-tier-disk-uma-workspace-entity-tokens-by-id base))
           (sizes (map (lambda (pr)
                         (let* ((eid  (car pr))
                                (elen (fx+ slen (length (hash-ref etht eid '())))))
                           (cons eid (ics-physical-emmu-kv-bundle-byte-size prog topo elen))))
                       entity-text-alist)))
      (make-causal-lookahead-workspace
        base spec causal-edges sizes max-prefetch-host-bytes prefetch-enabled?
        (make-atomic-fxbox 1) (make-atomic-box #f)
        0 0 0 0 0 0 0.0))))

;; Dynamically record a `DRed` defeat (`DefeatClosure`), immediately invalidating any
;; matching in-flight or ready prefetch slot (`[RED-NEG-CL-4]`)!
(def (unified-pipeline-causal-lookahead-defeat-entity!
       (cws : causal-lookahead-workspace) (entity-id : :string)
       bump-gen?: (bump-gen? : :boolean := #f)) => :void
  (let* ((ws   (causal-lookahead-workspace-base-ws cws))
         (defs (three-tier-disk-uma-workspace-defeated-ids ws)))
    (unless (member entity-id defs)
      (set! (three-tier-disk-uma-workspace-defeated-ids ws) (cons entity-id defs)))
    (when bump-gen?
      (atomic-fxbox-fetch-add! (causal-lookahead-workspace-prefetch-gen-box cws) 1 (memory-order acquire-release))))
  (void))

;; Dynamically bump `graph-epoch`, invalidating any prior-epoch prefetch at commit (`[RED-NEG-CL-3]`).
(def (unified-pipeline-causal-lookahead-bump-epoch!
       (cws : causal-lookahead-workspace)
       bump-gen?: (bump-gen? : :boolean := #f)) => :fixnum
  (let* ((ws  (causal-lookahead-workspace-base-ws cws))
         (nxt (fx+ (three-tier-disk-uma-workspace-graph-epoch ws) 1)))
    (set! (three-tier-disk-uma-workspace-graph-epoch ws) nxt)
    (when bump-gen?
      (atomic-fxbox-fetch-add! (causal-lookahead-workspace-prefetch-gen-box cws) 1 (memory-order acquire-release)))
    nxt))

;; Explicitly wait for the current background prefetch worker to finish (for deterministic tests).
(def (unified-pipeline-causal-lookahead-await-prefetch! (cws : causal-lookahead-workspace)) => :boolean
  (let ((cur (atomic-box-ref (causal-lookahead-workspace-prefetch-slot-box cws) (memory-order acquire))))
    (if (causal-prefetch-slot? cur)
      (begin
        (%join-worker-quiet! (causal-prefetch-slot-worker-th (:- cur causal-prefetch-slot)))
        #t)
      #f)))

;; Explicit zero-leak teardown: cancels & joins any background worker, frees 100% of GPU slabs!
(def (unified-pipeline-release-causal-lookahead-workspace!
       (pipe : epistemic-unified-pipeline)
       (cws  : causal-lookahead-workspace)
       spill-before-release?: (spill? : :boolean := #t)) => :integer
  (%cancel-and-drain-prefetch! cws #t)
  (unified-pipeline-release-three-tier-workspace!
    pipe (causal-lookahead-workspace-base-ws cws) spill-before-release?: spill?))

(def (unified-pipeline-causal-lookahead-workspace-stats (cws : causal-lookahead-workspace)) => :list
  (let* ((base-st (unified-pipeline-three-tier-workspace-stats (causal-lookahead-workspace-base-ws cws)))
         (cur     (atomic-box-ref (causal-lookahead-workspace-prefetch-slot-box cws) (memory-order acquire)))
         (host-b  (if (and (causal-prefetch-slot? cur)
                           (memq (causal-prefetch-slot-stage (:- cur causal-prefetch-slot)) '(in-flight ready)))
                    (causal-prefetch-fence-record-host-bytes
                      (causal-prefetch-slot-fence (:- cur causal-prefetch-slot)))
                    0)))
    (append
      base-st
      `((prefetch-launched          . ,(causal-lookahead-workspace-prefetch-launched cws))
        (prefetch-hits              . ,(causal-lookahead-workspace-prefetch-hits cws))
        (prefetch-mispredicts       . ,(causal-lookahead-workspace-prefetch-mispredicts cws))
        (prefetch-stale-rejects     . ,(causal-lookahead-workspace-prefetch-stale-rejects cws))
        (prefetch-cancelled         . ,(causal-lookahead-workspace-prefetch-cancelled cws))
        (fg-disk-bytes-avoided      . ,(causal-lookahead-workspace-fg-disk-bytes-avoided cws))
        (active-prefetch-host-bytes . ,host-b)
        (max-prefetch-host-bytes    . ,(causal-lookahead-workspace-max-prefetch-host-bytes cws))
        (speculative-gpu-bytes      . 0)
        (last-bg-disk-io-ms         . ,(causal-lookahead-workspace-last-bg-disk-io-ms cws))))))

;; ============================================================================
;; 3. Causal-Lookahead Focal Switch Query (`CP-2a..2e`, `ZP-1a..1b`, `PF-1a..1c`)
;; ============================================================================

(def (unified-pipeline-causal-lookahead-focal-switch-query!
       (pipe : epistemic-unified-pipeline)
       (cws  : causal-lookahead-workspace)
       (focal-entity-id : :string)
       (query-text      : :string)
       max-tokens:     (max-tokens : :fixnum := 24)
       certificate:    (cert-opt #f)
       evict-chatter?: (evict-chatter? : :boolean := #t)
       policy:         (policy CausalLookaheadPrefetchPolicy.))
  => causal-lookahead-switch-receipt
  (using ((p  pipe :- epistemic-unified-pipeline)
          (cw cws  :- causal-lookahead-workspace))
    (let* ((ws      cw.base-ws)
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
           (fg-dio-ms 0.0)
           (bg-dio-ms 0.0)
           (gpu-up-ms 0.0)
           (fg-read-b 0)
           (avoid-b   0)
           (pref-hit? #f)
           (stale-d   0)
           (misp-d    0)
           (ev-n      0)
           (sp-d      0)
           (rj-d      0)
           (cut-pf    0)
           (pmode     'tier2-rejected-fallback-ssot)
           (preason   'tier2-disk-slab-miss)
           (entry     #f)
           (pref-pay  #f))
      ;; 1. Resolve any pending/ready GPU-zero causal lookahead slot (`CP-2b..2d`)!
      (let ((cur-slot (atomic-box-ref cw.prefetch-slot-box (memory-order acquire))))
        (when (causal-prefetch-slot? cur-slot)
          (let* ((sl0 (:- cur-slot causal-prefetch-slot))
                 (lgen (atomic-fxbox-ref cw.prefetch-gen-box (memory-order acquire))))
            (if (not (string=? (causal-prefetch-slot-entity-id sl0) focal-entity-id))
              ;; Misprediction (`[RED-NEG-CL-6]`): cancel early, drain, reclaim 100% host bytes!
              (begin
                (%cancel-and-drain-prefetch! cw #t)
                (set! misp-d 1)
                (set! cw.prefetch-mispredicts (fx+ cw.prefetch-mispredicts 1)))
              ;; Matching target entity: join worker if still in-flight, detach slot atomically!
              (begin
                (%join-worker-quiet! (causal-prefetch-slot-worker-th sl0))
                (let* ((done-raw (atomic-box-swap! cw.prefetch-slot-box #f (memory-order acquire-release)))
                       (sl       (if (causal-prefetch-slot? done-raw) (:- done-raw causal-prefetch-slot) sl0))
                       (stage    (causal-prefetch-slot-stage sl))
                       (fence    (causal-prefetch-slot-fence sl))
                       (pplan    (causal-lookahead-evaluate-promote
                                   policy stage fence lgen live-q def?)))
                  (set! bg-dio-ms (causal-prefetch-slot-bg-io-ms sl))
                  (set! cw.last-bg-disk-io-ms bg-dio-ms)
                  (cond
                    ((and (eq? (causal-prefetch-promotion-plan-decision pplan) 'promote-zero-fg-io)
                          (u8vector? (causal-prefetch-slot-payload-opt sl)))
                     (set! pref-pay (causal-prefetch-slot-payload-opt sl)))
                    ((eq? (causal-prefetch-promotion-plan-decision pplan) 'reject-stale-or-defeated)
                     (set! stale-d 1)
                     (set! cw.prefetch-stale-rejects (fx+ cw.prefetch-stale-rejects 1))
                     (set! preason (causal-prefetch-promotion-plan-reason pplan)))
                    (else (void)))))))))
      ;; 2. Select & execute Tier-1 / Causal-Lookahead-Zero-FG-IO / Sync-Tier-2 / SSOT fallback!
      (set! (three-tier-disk-uma-workspace-lru-clock ws)
        (fx+ (three-tier-disk-uma-workspace-lru-clock ws) 1))
      (let ((clk (three-tier-disk-uma-workspace-lru-clock ws)))
        (cond
          ;; Case A: Tier-1 GPU UMA hit (`cut_pf = 0`, `fg_disk_read = 0`)
          (t1-hit?
           (let ((le (:- hit-e three-tier-uma-entry)))
             (set! pmode 'tier1-uma-hit)
             (set! preason 'tier1-uma-slab-resident-hit)
             (set! (three-tier-uma-entry-last-access-seq le) clk)
             (set! (three-tier-disk-uma-workspace-tier1-hits ws)
               (fx+ (three-tier-disk-uma-workspace-tier1-hits ws) 1))
             (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
             (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
             (epistemic-chat-reset! drv)
             (unless (ics-mount-physical-emmu-kv-bundle!
                       prog topo (three-tier-uma-entry-bundle le) 0 (fxmax 1 (fx+ elen q-pf-n)))
               (error "causal-lookahead-switch: Tier-1 bundle mount failed" focal-entity-id))
             (gpu-prog-set-pos! prog elen)
             (set! entry le)))
          ;; Case B: Verified Causal Lookahead Hit (`fg_disk_read_bytes = 0`, `fg_disk_io_ms = 0.0`!)
          ((u8vector? pref-pay)
           (let* ((frec (make-tier-disk-slab-fence
                          (three-tier-disk-uma-workspace-model-digest ws)
                          (three-tier-disk-uma-workspace-arch-fp ws)
                          (three-tier-disk-uma-workspace-kv-dtype ws)
                          (three-tier-disk-uma-workspace-tenant-id ws)
                          (three-tier-disk-uma-workspace-graph-epoch ws)
                          focal-entity-id tsha #t def?
                          (three-tier-disk-uma-workspace-expected-recur-bufs ws)))
                  (plan (three-tier-evaluate-slab-switch
                          policy focal-entity-id #f frec live-q elen
                          (:- est-b :fixnum)
                          (:- (three-tier-disk-uma-workspace-active-uma-bytes ws) :fixnum)
                          (:- (three-tier-disk-uma-workspace-max-uma-bytes ws) :fixnum)
                          (%ws-lru-tuples ws) nglob has-gdn (cert-strictness-rank eff-c)))
                  (evpl (three-tier-slab-switch-plan-eviction-plan-opt plan))
                  (vids (if (uma-slab-lru-eviction-plan? evpl)
                          (uma-slab-lru-eviction-plan-victim-ids (:- evpl uma-slab-lru-eviction-plan))
                          '())))
             (set! ev-n (length vids))
             (set! sp-d (three-tier-workspace-spill-and-evict-victims! prog topo ws vids))
             (let* ((tu0 (%now-ms))
                    (bnd (ics-decode-and-upload-physical-emmu-kv-bundle! prog topo pref-pay f-etoks)))
               (set! gpu-up-ms (flmax 0.0 (fl- (%now-ms) tu0)))
               (when (physical-emmu-kv-bundle? bnd)
                 (let* ((b    (:- bnd physical-emmu-kv-bundle))
                        (sbyt (physical-emmu-kv-bundle-total-bytes b))
                        (ne   (make-three-tier-uma-entry focal-entity-id b f-etoks tsha sbyt clk #t)))
                   (hash-put! lru-ht focal-entity-id ne)
                   (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                     (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                   (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                     (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                   (set! (three-tier-disk-uma-workspace-tier2-disk-hits ws)
                     (fx+ (three-tier-disk-uma-workspace-tier2-disk-hits ws) 1))
                   (when cold-ws?
                     (set! (three-tier-disk-uma-workspace-tier2-cold-reloads ws)
                       (fx+ (three-tier-disk-uma-workspace-tier2-cold-reloads ws) 1)))
                   (set! cw.prefetch-hits (fx+ cw.prefetch-hits 1))
                   (set! avoid-b (u8vector-length pref-pay))
                   (set! cw.fg-disk-bytes-avoided (+ cw.fg-disk-bytes-avoided avoid-b))
                   (set! pref-hit? #t)
                   (set! pmode 'causal-lookahead-hit-zero-fg-io)
                   (set! preason 'causal-lookahead-hit-zero-fg-io)
                   (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                   (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                   (epistemic-chat-reset! drv)
                   (unless (ics-mount-physical-emmu-kv-bundle! prog topo b 0 (fxmax 1 (fx+ elen q-pf-n)))
                     (error "causal-lookahead-switch: promoted bundle mount failed" focal-entity-id))
                   (gpu-prog-set-pos! prog elen)
                   (set! entry ne))))))
          ;; Case C: Synchronous streaming Tier-2 `KONTSLB1` reload (or SSOT dyadic fallback)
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
                            policy focal-entity-id #f fence-o live-q elen
                            (:- est-b :fixnum)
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
               (set! ev-n (length vids))
               (set! sp-d (three-tier-workspace-spill-and-evict-victims! prog topo ws vids))
               (cond
                 ((and (eq? pmode 'tier2-disk-warm-reload) (u8vector? disk-raw))
                  (let* ((tu0 (%now-ms))
                         (bnd (ics-decode-and-upload-physical-emmu-kv-bundle! prog topo disk-raw f-etoks)))
                    (set! gpu-up-ms (flmax 0.0 (fl- (%now-ms) tu0)))
                    (if (physical-emmu-kv-bundle? bnd)
                      (let* ((b    (:- bnd physical-emmu-kv-bundle))
                             (sbyt (physical-emmu-kv-bundle-total-bytes b))
                             (ne   (make-three-tier-uma-entry focal-entity-id b f-etoks tsha sbyt clk #t)))
                        (hash-put! lru-ht focal-entity-id ne)
                        (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
                          (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
                        (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                          (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
                        (set! (three-tier-disk-uma-workspace-tier2-disk-hits ws)
                          (fx+ (three-tier-disk-uma-workspace-tier2-disk-hits ws) 1))
                        (when cold-ws?
                          (set! (three-tier-disk-uma-workspace-tier2-cold-reloads ws)
                            (fx+ (three-tier-disk-uma-workspace-tier2-cold-reloads ws) 1)))
                        (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                        (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                        (epistemic-chat-reset! drv)
                        (unless (ics-mount-physical-emmu-kv-bundle! prog topo b 0 (fxmax 1 (fx+ elen q-pf-n)))
                          (error "causal-lookahead-switch: Tier-2 bundle mount failed" focal-entity-id))
                        (gpu-prog-set-pos! prog elen)
                        (set! entry ne))
                      (begin
                        (set! pmode 'tier2-rejected-fallback-ssot)
                        (set! preason 'tier2-emkv2-codec-verification-failed)
                        (set! rj-d 1)
                        (set! (three-tier-disk-uma-workspace-tier2-disk-rejects ws)
                          (fx+ (three-tier-disk-uma-workspace-tier2-disk-rejects ws) 1))))))
                 (else
                  (when (not (eq? (three-tier-slab-switch-plan-reason plan) 'tier2-disk-slab-miss))
                    (set! rj-d 1)
                    (set! (three-tier-disk-uma-workspace-tier2-disk-rejects ws)
                      (fx+ (three-tier-disk-uma-workspace-tier2-disk-rejects ws) 1)))))))))
        ;; Fallback: semantic Org SSOT dyadic prefill (`<= 64`) + bounded capture + optional spill!
        (unless (three-tier-uma-entry? entry)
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
            (hash-put! lru-ht focal-entity-id ne)
            (set! (three-tier-disk-uma-workspace-active-uma-bytes ws)
              (+ (three-tier-disk-uma-workspace-active-uma-bytes ws) sbyt))
            (set! (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
              (+ (three-tier-disk-uma-workspace-allocated-gpu-bytes ws) sbyt))
            (set! (three-tier-disk-uma-workspace-tier1-misses ws)
              (fx+ (three-tier-disk-uma-workspace-tier1-misses ws) 1))
            (when (and (three-tier-disk-uma-workspace-write-through-disk? ws) (not def?))
              (let ((ts0 (%now-ms)))
                (when (three-tier-workspace-spill-entry-to-disk! prog topo ws ne)
                  (set! sp-d (fx+ sp-d 1)))
                (set! fg-dio-ms (fl+ fg-dio-ms (flmax 0.0 (fl- (%now-ms) ts0))))))
            (set! cut-pf elen)
            (set! entry ne))))
      ;; 3. Prefill query delta, sync Super32 once, LAUNCH GPU-ZERO CAUSAL LOOKAHEAD PREFETCH
      ;;    FOR NEXT HOP, then decode on Metal 3 GPU overlapping NVMe I/O behind GPU decode!
      (let* ((le       (:- entry three-tier-uma-entry))
             (ctx-toks (three-tier-uma-entry-anchor-tokens le))
             (cut-pos  (length ctx-toks))
             (tot-pos  (fx+ cut-pos q-pf-n))
             (sw-ms    (flmax 0.0 (fl- (%now-ms) tsw0)))
             (tp0      (%now-ms)))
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
        (let-values (((fb0 iu0) (%super32-full-and-incr-counts bk))
                     ((pref-launched? pref-cand-id) (%maybe-launch-causal-prefetch! cw focal-entity-id policy)))
          (let* ((qpf-ms   (flmax 0.0 (fl- (%now-ms) tp0)))
                 (last-tok (if (fx> q-len 0) (list-ref q-toks q-pf-n) 0))
                 (ftape    (append ctx-toks q-toks)))
            (set! (epistemic-chat-driver-cur-tok drv) last-tok)
            (set! (epistemic-chat-driver-tape-ids drv) ftape)
            (%seed-focal-only-drafters! drv (three-tier-disk-uma-workspace-tenant-id ws) ctx-toks ftape)
            (let-values (((rtxt rids dms _nanc) (epistemic-chat-generate-turn! drv max-tokens)))
              (let-values (((fb1 iu1) (%super32-full-and-incr-counts bk)))
                (let* ((ntoks  (length rids))
                       (tps    (if (fl> dms 0.0) (fl/ (fl* (exact->inexact ntoks) 1000.0) dms) 0.0))
                       (wstats (cdr (assq 'wave (epistemic-chat-stats drv))))
                       (tpw    (let ((pr (assq 'tok-per-wave wstats))) (if pr (cdr pr) 1.0)))
                       (b1b    (entropy-tree-governor-b1-bytes
                                 (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess drv))))
                       (bpat   (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
                  (when evict-chatter?
                    (pb-session-discard-pending-r1! (epistemic-chat-driver-wave-sess drv))
                    (pb-session-flush! (epistemic-chat-driver-wave-sess drv) #t)
                    (gpu-prog-set-pos! prog cut-pos))
                  (set! p.total-queries (fx+ p.total-queries 1))
                  (unified-pipeline-sync-hologram-from-tap! p)
                  (make-causal-lookahead-switch-receipt
                    #t pmode preason focal-entity-id pref-cand-id pref-launched? pref-hit?
                    cut-pf (three-tier-uma-entry-slab-bytes le)
                    ev-n sp-d rj-d stale-d misp-d fg-read-b avoid-b 0
                    (fx- fb1 fb0) (fx- iu1 iu0)
                    (three-tier-disk-uma-workspace-active-uma-bytes ws)
                    (three-tier-disk-uma-workspace-allocated-gpu-bytes ws)
                    (three-tier-disk-uma-workspace-freed-gpu-bytes ws)
                    sw-ms fg-dio-ms bg-dio-ms gpu-up-ms qpf-ms dms ntoks tps bpat rtxt))))))))))

(.def (EpistemicCausalLookaheadDiskPipeline. @ [EpistemicPrefixFloorDiskTierPipeline.])
  feature-name:                         'constitutional-law-streaming-kontslb-causal-lookahead-pipeline
  streaming-kontslb-codec-policy:       StreamingKontslbCodecPolicy.
  causal-lookahead-prefetch-policy:     CausalLookaheadPrefetchPolicy.
  gpu-zero-speculative-prefetch?:       #t
  .mount-causal-lookahead-workspace!:   unified-pipeline-mount-causal-lookahead-workspace!
  .defeat-causal-lookahead-entity!:     unified-pipeline-causal-lookahead-defeat-entity!
  .bump-causal-lookahead-epoch!:        unified-pipeline-causal-lookahead-bump-epoch!
  .await-causal-lookahead-prefetch!:    unified-pipeline-causal-lookahead-await-prefetch!
  .causal-lookahead-focal-switch!:      unified-pipeline-causal-lookahead-focal-switch-query!
  .release-causal-lookahead-workspace!: unified-pipeline-release-causal-lookahead-workspace!
  .causal-lookahead-workspace-stats:    unified-pipeline-causal-lookahead-workspace-stats)
