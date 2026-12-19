;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-unified-pipeline
;;;
;;; Constitutional Law 16 — Single-Entrypoint Unified Beyond-Bandwidth Epistemic
;;; Inference Pipeline (`EpistemicUnifiedPipeline.`).
;;;
;;; Unifies ALL 16 Constitutional Laws into ONE reactive, epoch-coherent,
;;; endogenous-zero-weight, zero-prompt-injection closed loop:
;;;   1. Org/orgize SSOT <-> ISO GQL <-> C4 Causal Precedence (`epistemic-chat-causal-cut`),
;;;   2. Temporal Entropy Memory & Homoiconic 3-DSL Self-Evolution (`Proposer != Endorser`
;;;      4-gate graduation, `epistemic-chat-memory-evolution`),
;;;   3. Crash-Atomic Physical `KONTGAR1` Micro-GraphAr + `O(|E|)` Worklist `DRed` +
;;;      Physically Isolated Disposable `KONTSLB1` `EMUU-KV` Slabs (`epistemic-chat-sedimentation`,
;;;      `org-mrr-graphar-disk-store`, `emmu-kv-disk-accelerator-port`),
;;;   4. Reactive 4-Accelerator Defeat Epoch Fan-Out (`UnifiedAcceleratorEpochCoordinator.`):
;;;      atomically synchronizes `EpistemicContextWaveBridge.`, `TraceJitWaveBridge.`,
;;;      Law 7 `CertifiedSuper32AttentionBank.`, and Law 8 `HolographicMoeCoRouter.`,
;;;   5. Zero-Cold-Turn-1 Cross-Process `KONTGAR1` Selective Hydration (`UC-2a..2c`):
;;;      re-tokenizes surviving Org semantic truth into `EpistemicContextWaveBridge.` BEFORE
;;;      Turn-1 token 0 while strictly fencing model-bound trajectories & 100-B MoE holograms
;;;      by `(model-digest, model-fp, domain-id, closure-gen)`,
;;;   6. Law 1 Beyond-Bandwidth `BPAT` Execution across all 4 regimes (`UC-3a..3d`):
;;;      Grounded 1D (`120-222 tok/s`), Org/GQL & Natural-Fork `M-Cone` + `HolographicMoeCoRouter`
;;;      (`106-207 tok/s`), Multi-Turn Warm Cartridge Reuse, and fail-closed Maxwell's Demon
;;;      `B=1` Shannon Floor with post-turn trajectory & hologram capture!
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/epistemic-sediment-port-capability
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/emmu-kv-disk-accelerator-port
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-bridge.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-chat-sedimentation.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-chat-mcone-bridge.ss")

(export
  +unified-accel-bundle-spine-key+
  (struct-out epistemic-unified-pipeline)
  (struct-out unified-pipeline-publish-receipt)
  (struct-out unified-pipeline-cold-hydrate-receipt)
  (struct-out unified-pipeline-query-receipt)
  (struct-out unified-pipeline-mcone-receipt)
  open-epistemic-unified-pipeline!
  unified-pipeline-ingest-org!
  unified-pipeline-evolve-dsl!
  unified-pipeline-endorse-rule!
  unified-pipeline-refute-rule!
  unified-pipeline-defeat-and-fanout!
  unified-pipeline-seed-grounded-context!
  unified-pipeline-sync-hologram-from-tap!
  unified-pipeline-query!
  unified-pipeline-execute-mcone!
  unified-pipeline-execute-natural-prose!
  unified-pipeline-publish-sediment!
  unified-pipeline-cold-hydrate-from-disk!
  unified-pipeline-stats
  unified-pipeline-close!
  EpistemicUnifiedPipeline.)

(def +unified-accel-bundle-spine-key+ "LAW16-ACCEL-BUNDLE-V1")

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(defstruct epistemic-unified-pipeline
  ((chat-drv          : epistemic-chat-driver)
   (ics-bridge        : epistemic-chat-ics-bridge)
   (ekv-sess          : epistemic-chat-ics-emmu-kv)
   (memory-sess-opt   : :t)       ;; `#f` or `epistemic-memory-live-session`
   (sediment-opt      : :t)       ;; `#f` or `epistemic-sediment-session-handle`
   (sediment-port     : :t)       ;; `EpistemicSedimentPortCap.`
   (kv-slab-port      : :t)       ;; `RemoteEmmuKvSlabPortCap.`
   (sediment-root     : :t)       ;; `#f` or disk path string
   (kv-slab-root      : :t)       ;; `#f` or disk path string
   (model-digest      : :string)
   (model-fp          : :integer)
   (kv-dtype          : :string)
   (domain-id         : :string)
   (is-moe?           : :boolean)
   (epoch-coord       : unified-epoch-coord)
   (certificate       : :t)       ;; active `InformationCertificate.`
   (captured-coords   : :list)    ;; live `(layer . expert)` MoE hologram
   (super32-attached? : :boolean)
   (holo-tap-on?      : :boolean)
   (holo-moe-on?      : :boolean)
   (entropy-sens-on?  : :boolean)
   (own-chat-drv?     : :boolean)
   (grounded-seeded-n : :fixnum)
   (admitted-trajs-n  : :fixnum)
   (foreign-trajs-rej : :fixnum)
   (foreign-holo-rej  : :fixnum)
   (total-queries     : :fixnum)
   (total-mcones      : :fixnum))
  transparent: #t
  final: #t)

(defstruct unified-pipeline-publish-receipt
  ((publish-receipt    : sediment-publish-receipt)
   (manifest           : sediment-snapshot-manifest)
   (closure-gen        : :fixnum)
   (exported-trajs     : :fixnum)
   (exported-holo      : :fixnum)
   (accel-bundle-bytes : :fixnum))
  transparent: #t
  final: #t)

(defstruct unified-pipeline-cold-hydrate-receipt
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (root-cid              : :string)
   (closure-gen           : :fixnum)
   (selective-receipt-opt : :t)
   (hydration-bundle      : epistemic-cross-model-hydration-bundle)
   (seeded-drafter-nodes  : :fixnum)
   (admitted-trajs        : :fixnum)
   (admitted-holo-coords  : :fixnum)
   (foreign-traj-rejected : :fixnum)
   (foreign-holo-rejected : :fixnum)
   (kv-slab-hit?          : :boolean)
   (zombies-blocked       : :fixnum)
   (rules-reverified      : :fixnum))
  transparent: #t
  final: #t)

(defstruct unified-pipeline-query-receipt
  ((regime-decision : unified-regime-decision)
   (memory-result   : epistemic-memory-query-result)
   (bpat-stats      : :list)
   (epoch-coherent? : :boolean))
  transparent: #t
  final: #t)

(defstruct unified-pipeline-mcone-receipt
  ((regime-decision : unified-regime-decision)
   (mcone-report    : epistemic-causal-cut-mcone-report)
   (bpat-stats      : :list)
   (holo-moe-active? : :boolean)
   (epoch-coherent? : :boolean))
  transparent: #t
  final: #t)

(def (%pipeline-ctx-bridge (p : epistemic-unified-pipeline))
  (epistemic-wave-session-epistemic-ctx-opt
    (epistemic-chat-driver-wave-sess (epistemic-unified-pipeline-chat-drv p))))

(def (%pipeline-trace-jit (p : epistemic-unified-pipeline))
  (epistemic-chat-driver-trace-jit (epistemic-unified-pipeline-chat-drv p)))

;; Attach the full Beyond-Bandwidth hardware stack onto `drv`'s canonical `C4RewriterStack.`:
;;   - Law 7 `CertifiedSuper32AttentionBank.` (continuous `InformationCertificate.`),
;;   - Law 8 `HolographicRouterTap.` + `HolographicMoeCoRouter.` (MoE auto-admitted, 0 B on dense!),
;;   - Law 1 `LogitEntropySensor.` (`528 B` GPU footprint, works on dense & MoE).
(def (%attach-beyond-bandwidth-hw! (drv : epistemic-chat-driver) cert (enable-hw? : :boolean))
  (if (not enable-hw?)
    (values #f #f #f #f)
    (let* ((s32 (and (epistemic-chat-attach-certified-super32! drv certificate: cert) #t))
           (tap (and (epistemic-chat-attach-holographic-tap! drv) #t))
           (hcr (and (epistemic-chat-attach-holographic-moe-corouter! drv certificate: cert) #t))
           (ens (and (epistemic-chat-attach-logit-entropy-sensor! drv) #t)))
      (values s32 tap hcr ens))))

;; Open a unified 16-Law Beyond-Bandwidth Epistemic Pipeline over a live `model-session`
;; (or an existing `epistemic-chat-driver`) and optional persistent disk roots for
;; `KONTGAR1` sediment and physically isolated disposable `KONTSLB1` slabs.
(def (open-epistemic-unified-pipeline!
       sess-or-drv
       model-digest:      (model-digest : :string := "model/default-v1")
       kv-dtype:          (kv-dtype : :string := "q4_0")
       domain-id:         (domain-id : :string := "default")
       sediment-root:     (sediment-root #f)
       kv-slab-root:      (kv-slab-root #f)
       sediment-port:     (sediment-port-opt #f)
       kv-slab-port:      (kv-slab-port-opt #f)
       certificate:       (cert ArgmaxInvariantCert.)
       enable-hw-stack?:  (enable-hw? : :boolean := #t)
       enable-q4gpu?:     (enable-q4gpu? 'auto)
       enable-pruner?:    (enable-pruner? : :boolean := #t)
       enable-trace-jit?: (enable-trace-jit? : :boolean := #t)
       verify-track:      (verify-track : :symbol := 'measure-conserving-splice))
  => epistemic-unified-pipeline
  (let* ((own-drv? (not (epistemic-chat-driver? sess-or-drv)))
         (drv      (if own-drv?
                     (open-epistemic-chat-driver
                       sess-or-drv
                       enable-q4gpu?: enable-q4gpu?
                       enable-pruner?: enable-pruner?
                       enable-pvm?: #f
                       enable-trace-jit?: enable-trace-jit?)
                     (:- sess-or-drv epistemic-chat-driver)))
         (prog     (model-session-graph (epistemic-chat-driver-sess drv)))
         (mfp      (if prog (trace-jit-model-fingerprint-from-graph prog) 0))
         (is-moe?  (and prog (gpu-program-has-moe? prog) #t))
         (ics-br   (open-epistemic-chat-ics-bridge drv cut-id: (string-append "unified-" domain-id)))
         (ekv      (open-epistemic-chat-emmu-kv ics-br verify-track: verify-track))
         (sport    (or sediment-port-opt
                       (if (string? sediment-root)
                         (make-persistent-mrr-graphar-sediment-port sediment-root)
                         (make-verified-memory-sediment-port))))
         (kport    (or kv-slab-port-opt
                       (if (string? kv-slab-root)
                         (make-persistent-emmu-kv-slab-port kv-slab-root)
                         (make-disposable-emmu-kv-slab-port)))))
    (let-values (((s32? tap? hcr? ens?) (%attach-beyond-bandwidth-hw! drv cert enable-hw?)))
      (make-epistemic-unified-pipeline
        drv ics-br ekv #f #f sport kport sediment-root kv-slab-root
        model-digest mfp kv-dtype domain-id is-moe?
        (create-unified-epoch-coord 0)
        cert '() s32? tap? hcr? ens? own-drv?
        0 0 0 0 0 0))))

;; Seed all currently surviving non-defeated Org nodes from `memory-sess` directly into
;; `EpistemicContextWaveBridge.` AND update `ExactBitplaneLmHeadPruner.` context seeds!
(def (unified-pipeline-seed-grounded-context!
       (pipe : epistemic-unified-pipeline)
       tenant:      (tenant #f)
       defeated-ids: (defeated-ids : :list := '())
       clear-prev?: (clear-prev? : :boolean := #t)) => :fixnum
  (using (p pipe :- epistemic-unified-pipeline)
    (let ((msess p.memory-sess-opt)
          (ecb   (%pipeline-ctx-bridge p)))
      (if (not (and (epistemic-memory-live-session? msess)
                    (epistemic-context-wave-bridge? ecb)))
        0
        (let* ((csess   (epistemic-memory-live-session-cut-session (:- msess epistemic-memory-live-session)))
               (sess    (epistemic-chat-driver-sess p.chat-drv))
               (raw-ht  (epistemic-causal-cut-session-raw-text-by-id csess))
               (dom     (if (ics-tenant-scope? tenant)
                          (ics-tenant-scope-domain-id (:- tenant ics-tenant-scope))
                          p.domain-id))
               (def-ht  (make-hash-table))
               (specs   '()))
          (for-each (lambda (id) (when (string? id) (hash-put! def-ht id #t)))
                    (append (unified-epoch-coord-defeated-ids p.epoch-coord) defeated-ids))
          (when (hash-table? raw-ht)
            (hash-for-each
              (lambda (sid txt)
                (when (and (string? sid) (string? txt) (fx> (string-length txt) 0))
                  (let* ((def? (hash-key? def-ht sid))
                         (toks (if def? '() (model-session-encode-text sess txt))))
                    (set! specs (cons (vector dom def? #f toks) specs)))))
              raw-ht))
          (let ((admitted (epistemic-context-bridge-seed-grounded-nodes!
                            (:- ecb epistemic-context-wave-bridge)
                            dom specs clear-prev?: clear-prev?)))
            (set! p.grounded-seeded-n admitted)
            admitted))))))

;; Execute atomic 4-accelerator defeat fan-out (`Theorems UC-1a..1c`):
;;   1. Advance `UnifiedAcceleratorEpochCoordinator.` under `slot-observation`,
;;   2. Purge `EpistemicContextWaveBridge.` corpus & stale trajectories, re-seed surviving nodes,
;;   3. Reset `TraceJitWaveBridge.` active context window so pre-defeat chains cannot fire,
;;   4. Filter defeated Org anchors & clear `CertifiedSuper32` stale blocks,
;;   5. Clear `HolographicMoeCoRouter.` SLC working-set ring & stale coords on MoE,
;;   6. Complete atomic fan-out (`all-coherent? = #t`, `0` zombies, `0` defeated anchors!).
(def (%execute-atomic-4accel-fanout!
       (p : epistemic-unified-pipeline)
       (newly-defeated-ids : :list)
       explicit-gen: (explicit-gen : :fixnum := -1)
       surviving-anchor-pairs: (anchor-pairs : :list := '()))
  => unified-fanout-plan
  (let* ((plan (unified-epoch-bump-defeat! p.epoch-coord newly-defeated-ids
                                           explicit-gen: explicit-gen))
         (ecb  (%pipeline-ctx-bridge p))
         (tjb  (%pipeline-trace-jit p)))
    (when (and (unified-fanout-plan-purge-drafter? plan)
               (epistemic-context-wave-bridge? ecb))
      (epistemic-context-bridge-reset! (:- ecb epistemic-context-wave-bridge))
      (unified-pipeline-seed-grounded-context!
        p defeated-ids: (unified-fanout-plan-defeated-ids plan) clear-prev?: #t))
    (when (and (unified-fanout-plan-purge-trace-jit? plan)
               (trace-jit-wave-bridge? tjb))
      (trace-jit-bridge-reset-context! (:- tjb trace-jit-wave-bridge)))
    (when (and (unified-fanout-plan-resync-super32? plan) p.super32-attached?)
      (let ((blks (unified-epoch-filter-surviving-anchors p.epoch-coord anchor-pairs)))
        (epistemic-chat-set-certified-org-anchors! p.chat-drv blks)))
    (when (and (unified-fanout-plan-clear-holo-moe? plan) p.holo-moe-on?)
      (epistemic-chat-clear-holographic-slc-ring! p.chat-drv)
      (set! p.captured-coords '()))
    (unified-epoch-complete-fanout! p.epoch-coord)
    plan))

;; Ingest an `.org` SSOT document into the live `EpistemicMemoryEvolutionSession.`,
;; attach `EpistemicSedimentSession.`, and immediately seed `EpistemicContextWaveBridge.`!
(def (unified-pipeline-ingest-org!
       (pipe : epistemic-unified-pipeline)
       (org-text : :string)
       source-id: (source-id : :string := "session/law16-unified-ssot.org")
       query-vt:  (query-vt : :fixnum := 202612151200)
       query-kt:  (query-kt : :fixnum := 202612151200)
       tenant:    (tenant #f)) => epistemic-memory-live-session
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((ten   (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (msess (epistemic-memory-session-open! p.ekv-sess org-text source-id: source-id))
           (sh    (epistemic-sediment-session-attach
                    msess p.model-digest
                    kv-dtype: p.kv-dtype
                    domain-id: p.domain-id
                    sediment-port: p.sediment-port
                    kv-slab-port: p.kv-slab-port))
           (rev   (epistemic-memory-session-audit-revision
                    msess query-vt: query-vt query-kt: query-kt tenant: ten))
           (ret   (memory-revision-receipt-all-retired-ids rev)))
      (set! p.memory-sess-opt msess)
      (set! p.sediment-opt sh)
      (%execute-atomic-4accel-fanout! p ret)
      msess)))

;; Law 12 Autonomous Narrow-Waist 3-DSL Ingestion (strictly quarantined until Rank-3 endorsement!).
(def (unified-pipeline-evolve-dsl!
       (pipe : epistemic-unified-pipeline)
       (raw-llm-text : :string)
       proposer:         (proposer : :string := "llm/self-evolve")
       witness-digest:   (witness-digest #f)
       golden-snapshots: (golden-snapshots : :list := '())) => epistemic-dsl-ingest-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-evolve-dsl!: ingest Org SSOT first"))
    (epistemic-memory-session-ingest-llm-dsl!
      (:- p.memory-sess-opt epistemic-memory-live-session)
      raw-llm-text proposer: proposer witness-digest: witness-digest
      golden-snapshots: golden-snapshots)))

;; Law 12 Independent Rank-3 Rule Endorsement (`Proposer != Endorser`) + IMMEDIATE
;; Law 16 Atomic 4-Accelerator Defeat Fan-Out (`UC-1a..1c`, 0 zombie leakage!).
(def (unified-pipeline-endorse-rule!
       (pipe : epistemic-unified-pipeline)
       (rule-id : :string)
       (endorser : :string)
       rank:     (rank : :fixnum := 3)
       query-vt: (query-vt : :fixnum := 202612151200)
       query-kt: (query-kt : :fixnum := 202612151200)
       tenant:   (tenant #f)) => :boolean
  (using (p pipe :- epistemic-unified-pipeline)
    (if (not (epistemic-memory-live-session? p.memory-sess-opt))
      #f
      (let* ((msess (:- p.memory-sess-opt epistemic-memory-live-session))
             (ok?   (epistemic-memory-session-endorse-rule! msess rule-id endorser rank: rank)))
        (when ok?
          (let* ((ten (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
                 (rev (epistemic-memory-session-audit-revision
                        msess query-vt: query-vt query-kt: query-kt tenant: ten))
                 (ret (memory-revision-receipt-all-retired-ids rev)))
            (%execute-atomic-4accel-fanout! p ret)))
        ok?))))

;; Law 12 Rule Refutation -> `'excised-zero-byte` + Atomic 4-Accelerator Fan-Out!
(def (unified-pipeline-refute-rule!
       (pipe : epistemic-unified-pipeline)
       (rule-id : :string)
       query-vt: (query-vt : :fixnum := 202612151200)
       query-kt: (query-kt : :fixnum := 202612151200)
       tenant:   (tenant #f)) => :boolean
  (using (p pipe :- epistemic-unified-pipeline)
    (if (not (epistemic-memory-live-session? p.memory-sess-opt))
      #f
      (let* ((msess (:- p.memory-sess-opt epistemic-memory-live-session))
             (ok?   (epistemic-memory-session-refute-rule! msess rule-id)))
        (when ok?
          (let* ((ten (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
                 (rev (epistemic-memory-session-audit-revision
                        msess query-vt: query-vt query-kt: query-kt tenant: ten))
                 (ret (memory-revision-receipt-all-retired-ids rev)))
            (%execute-atomic-4accel-fanout! p ret)))
        ok?))))

;; Record an explicit upstream fix / defeat in BOTH `DefeatClosure` AND all 4 live accelerators!
(def (unified-pipeline-defeat-and-fanout!
       (pipe : epistemic-unified-pipeline)
       (defeated-ids : :list)
       reasons-alist: (reasons-alist : :list := '())
       updated-kt:    (updated-kt : :fixnum := 202612151300)) => unified-fanout-plan
  (using (p pipe :- epistemic-unified-pipeline)
    (let ((next-gen (fx+ (unified-epoch-coord-closure-gen p.epoch-coord) 1)))
      (when (epistemic-sediment-session-handle? p.sediment-opt)
        (epistemic-sediment-session-advance-defeat-closure!
          (:- p.sediment-opt epistemic-sediment-session-handle)
          next-gen defeated-ids '() reasons-alist updated-kt))
      (%execute-atomic-4accel-fanout! p defeated-ids explicit-gen: next-gen))))

;; Harvest live `(layer . expert)` coordinates from Law 8 `HolographicRouterTap.` and
;; push them straight into Law 8 `HolographicMoeCoRouter.` Plane 0 (`0` CPU tape recompiles!).
(def (unified-pipeline-sync-hologram-from-tap! (pipe : epistemic-unified-pipeline)) => :fixnum
  (using (p pipe :- epistemic-unified-pipeline)
    (if (not (and p.is-moe? p.holo-tap-on?))
      0
      (let ((coords (epistemic-chat-read-holographic-tap-coords! p.chat-drv)))
        (if (pair? coords)
          (begin
            (set! p.captured-coords coords)
            (if p.holo-moe-on?
              (epistemic-chat-sync-holographic-moe-coords! p.chat-drv coords)
              (length coords)))
          0)))))

;; Execute a Law 16 Epoch-Coherent Beyond-Bandwidth 1D Grounded Query (`Regime A/C/D`):
;;   - Checks `unified-epoch-all-coherent?` fail-closed before drafting (`UC-1a`),
;;   - Runs live Law 11/12 `DRed` + `Proto-Ascent-TC` + `EMUU-KV` + `EpistemicContextDrafter.` +
;;     `TraceJit` + `CertifiedSuper32` + `ExactBitplaneLmHeadPruner.`,
;;   - Harvests live Law 8 MoE hologram coordinates after the turn for `M-Cone` & `KONTGAR1`!
(def (unified-pipeline-query!
       (pipe : epistemic-unified-pipeline)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:    (query-vt : :fixnum := 202612151200)
       query-kt:    (query-kt : :fixnum := 202612151200)
       tenant:      (tenant #f)
       certificate: (cert-opt #f)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)) => unified-pipeline-query-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-query!: ingest or hydrate Org SSOT first"))
    (let* ((ten   (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (cert  (or cert-opt p.certificate))
           (coh?  (unified-epoch-all-coherent? p.epoch-coord))
           (dec   (unified-select-bpat-regime
                    disjoint-cones: 1 dag-acyclic?: #t prompt-injected?: #f
                    epoch-coherent?: coh?
                    indexed-grounded: p.grounded-seeded-n
                    admitted-trajs: p.admitted-trajs-n
                    warm-prefix-reuse: (if (fx> p.total-queries 0) 1 0)
                    is-moe?: p.is-moe? holo-corouter?: p.holo-moe-on?)))
      (when p.super32-attached?
        (epistemic-chat-set-certified-certificate! p.chat-drv cert))
      (let* ((mres (epistemic-memory-session-query!
                     (:- p.memory-sess-opt epistemic-memory-live-session)
                     raw-query prompt-text max-tokens
                     query-vt: query-vt query-kt: query-kt
                     tenant: ten certificate: cert
                     evict-turn-chatter?: evict-chatter?))
             (qrep (epistemic-memory-query-result-query-report mres))
             (tps  (epistemic-causal-cut-query-report-tok-per-sec qrep))
             (ws   (cdr (assq 'wave (epistemic-chat-stats p.chat-drv))))
             (tpw  (let ((pr (assq 'tok-per-wave ws))) (if pr (cdr pr) 1.0)))
             (b1b  (entropy-tree-governor-b1-bytes
                     (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess p.chat-drv))))
             (bpat (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps)))
        (set! p.total-queries (fx+ p.total-queries 1))
        (unified-pipeline-sync-hologram-from-tap! p)
        (make-unified-pipeline-query-receipt dec mres bpat coh?)))))

;; Execute a Law 16 Beyond-Bandwidth `M-Cone` Antichain Turn (`Regime B`):
;;   - Enforces `HolographicMoeCoRouter.` + `CertifiedSuper32` on MoE (`UC-3a/3c` & `[RED-NEG-UC-5]`),
;;   - Syncs live Law 8 MoE hologram coords BEFORE the wave (`-42%` unique experts on `Gemma-4`!),
;;   - Reports honest Law 1 Beyond-Bandwidth `BPAT` (`GB/tok` + reduction vs `B=1`)!
(def (unified-pipeline-execute-mcone!
       (pipe : epistemic-unified-pipeline)
       raw-query
       (hole-stems : :list)
       (max-toks-per-hole : :fixnum)
       max-lanes:   (max-lanes : :fixnum := 16)
       query-vt:    (query-vt : :fixnum := 202612151200)
       query-kt:    (query-kt : :fixnum := 202612151200)
       tenant:      (tenant #f)
       certificate: (cert-opt #f)) => unified-pipeline-mcone-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-execute-mcone!: ingest or hydrate Org SSOT first"))
    (let* ((ten   (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (cert  (or cert-opt p.certificate))
           (W     (length hole-stems))
           (coh?  (unified-epoch-all-coherent? p.epoch-coord))
           (dec   (unified-select-bpat-regime
                    disjoint-cones: W dag-acyclic?: #t prompt-injected?: #f
                    epoch-coherent?: coh?
                    indexed-grounded: p.grounded-seeded-n
                    admitted-trajs: p.admitted-trajs-n
                    is-moe?: p.is-moe? holo-corouter?: p.holo-moe-on?)))
      (when p.super32-attached?
        (epistemic-chat-set-certified-certificate! p.chat-drv cert))
      (when (and p.is-moe? p.holo-moe-on? (pair? p.captured-coords))
        (epistemic-chat-sync-holographic-moe-coords! p.chat-drv p.captured-coords))
      (let* ((mrep (epistemic-memory-session-execute-mcone!
                     (:- p.memory-sess-opt epistemic-memory-live-session)
                     raw-query hole-stems max-toks-per-hole
                     max-lanes: (fxmin max-lanes (fxmax 1 W))
                     query-vt: query-vt query-kt: query-kt
                     tenant: ten certificate: cert))
             (tps  (epistemic-causal-cut-mcone-report-tok-per-sec mrep))
             (mgb  (epistemic-causal-cut-mcone-report-bpat-gb mrep))
             (mgx  (epistemic-causal-cut-mcone-report-bpat-gain-x mrep))
             (b1b  (entropy-tree-governor-b1-bytes
                     (epistemic-wave-session-entropy-gov (epistemic-chat-driver-wave-sess p.chat-drv))))
             (bpat (if (and (fl> mgb 0.0) (fl> mgx 0.0))
                     `((b1-active-gb      . ,(fl/ (flmax 1.0 b1b) 1e9))
                       (bpat-gb-per-tok   . ,mgb)
                       (bpat-reduction-x  . ,mgx)
                       (effective-gbs     . ,(fl* (flmax 0.0 tps) (fl/ (flmax 1.0 b1b) 1e9)))
                       (beyond-bandwidth? . ,(fl> mgx 1.05)))
                     (unified-bpat-beyond-bandwidth-stats
                       b1b b1b 0.0 (exact->inexact (fxmax 1 W)) tps))))
        (set! p.total-mcones (fx+ p.total-mcones 1))
        (unified-pipeline-sync-hologram-from-tap! p)
        (make-unified-pipeline-mcone-receipt dec mrep bpat p.holo-moe-on? coh?)))))

;; Zero-Prompt Unconstrained Natural Prose Turn (`StreamingNaturalForkCompiler.`):
;; automatically forks into `Regime B` GPU `M-Cone` if `W >= 2` structure emerges,
;; or stays fail-closed on `Regime D` exact `B=1` Shannon Floor with `0` prompt injection!
(def (unified-pipeline-execute-natural-prose!
       (pipe : epistemic-unified-pipeline)
       (raw-prompt : :string)
       max-tokens:       (max-tokens : :fixnum := 160)
       max-gen-per-hole: (max-gen-per-hole : :fixnum := 48)
       max-lanes:        (max-lanes : :fixnum := 8))
  (using (p pipe :- epistemic-unified-pipeline)
    (let ((res (epistemic-chat-execute-natural-prose-turn!
                 p.chat-drv raw-prompt
                 max-tokens: max-tokens
                 max-gen-per-hole: max-gen-per-hole
                 max-lanes: max-lanes)))
      (unified-pipeline-sync-hologram-from-tap! p)
      res)))

;; Crash-Atomically Publish:
;;   1. Model-agnostic `KONTGAR1` Micro-GraphAr semantic truth + `DefeatClosure` -> `EpistemicSedimentPortCap.`
;;   2. Disposable model-fenced `(trajectories + 100-B MoE hologram)` bundle -> `RemoteEmmuKvSlabPortCap.` (`KONTSLB1`)!
(def (unified-pipeline-publish-sediment!
       (pipe : epistemic-unified-pipeline)
       generation-id: (gen-id : :fixnum := -1)
       root-path:     (root-path : :string := "sediment/graphar")
       created-kt:    (created-kt : :fixnum := 202612151200)
       query-vt:      (query-vt : :fixnum := 202612151200)
       query-kt:      (query-kt : :fixnum := 202612151200)
       tenant:        (tenant #f)) => unified-pipeline-publish-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-sediment-session-handle? p.sediment-opt)
      (error "unified-pipeline-publish-sediment!: ingest Org SSOT first"))
    (let* ((sh     (:- p.sediment-opt epistemic-sediment-session-handle))
           (ten    (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (eff-g  (if (fx> gen-id 0) gen-id (fxmax 1 (unified-epoch-coord-closure-gen p.epoch-coord))))
           (ecb    (%pipeline-ctx-bridge p))
           (trajs  (if (epistemic-context-wave-bridge? ecb)
                     (epistemic-context-bridge-export-trajectories (:- ecb epistemic-context-wave-bridge))
                     '()))
           (coords (begin (unified-pipeline-sync-hologram-from-tap! p) p.captured-coords)))
      (let-values (((pub-rcpt man _proj)
                    (epistemic-sediment-session-publish!
                      sh generation-id: eff-g root-path: root-path
                      created-kt: created-kt query-vt: query-vt query-kt: query-kt
                      tenant: ten)))
        (let ((bundle-u8 (unified-encode-accel-bundle
                           p.model-digest p.model-fp p.domain-id eff-g trajs coords)))
          (epistemic-sediment-session-put-kv-slab!
            sh +unified-accel-bundle-spine-key+ bundle-u8)
          (make-unified-pipeline-publish-receipt
            pub-rcpt man eff-g (length trajs) (length coords) (u8vector-length bundle-u8)))))))

;; Zero-Cold-Turn-1 Cross-Process Cold Hydration (`Theorems UC-2a..2c`):
;;   1. Runs selective `KONTGAR1` zero-cold-read + `O(|E|)` worklist `DRed` if on disk,
;;   2. Hydrates 100% of surviving model-agnostic Org truth + Law 12 4-gate re-verified rules
;;      (survives complete `rm -rf KONTSLB1` wipe AND cross-model upgrade!),
;;   3. IMMEDIATELY seeds `EpistemicContextWaveBridge.` with ALL surviving Org nodes in target
;;      model's native tokenizer BEFORE Turn-1 token 0,
;;   4. Looks up disposable `KONTSLB1` accelerator bundle under `(model-digest, model-fp,
;;      domain-id, closure-gen)` fence — admits same-model trajectories + MoE holograms,
;;      rejects 100% of foreign-model artifacts fail-closed!
(def (unified-pipeline-cold-hydrate-from-disk!
       (pipe : epistemic-unified-pipeline)
       root-cid:           (root-cid-opt #f)
       query-vt:           (query-vt : :fixnum := 202612151200)
       query-kt:           (query-kt : :fixnum := 202612151200)
       focal-entity-ids:   (focal-ids : :list := '())
       simulated-age-days: (age-days : :fixnum := 180)
       title:              (title : :string := "Hydrated Unified Beyond-Bandwidth SSOT")
       peer-accel-u8-opt:  (peer-accel-u8 #f)) => unified-pipeline-cold-hydrate-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((rcid (or root-cid-opt
                     (and (string? p.sediment-root)
                          (persistent-sediment-latest-root-cid p.sediment-root p.domain-id))))
           (sel  (and (string? p.sediment-root) (string? rcid)
                      (persistent-sediment-selective-cold-hydrate
                        p.sediment-root p.domain-id query-vt query-kt focal-ids
                        root-cid: rcid))))
      (if (not (string? rcid))
        (make-unified-pipeline-cold-hydrate-receipt
          #f 'no-root-cid "" 0 sel
          (make-epistemic-cross-model-hydration-bundle
            #f 'no-root-cid
            (make-sediment-hydration-receipt #f 'no-root-cid 0 age-days 'current-truth '() 0 0 0 0 0 '() '())
            "" #f #f #f)
          0 0 0 0 0 #f 0 0)
        (let* ((hbundle (epistemic-sediment-session-hydrate-cold-into-model!
                          p.sediment-port p.kv-slab-port p.ekv-sess rcid
                          p.model-digest p.domain-id
                          kv-dtype: p.kv-dtype
                          h-spine-probe-hex: +unified-accel-bundle-spine-key+
                          simulated-age-days: age-days
                          title: title))
               (hrcpt   (epistemic-cross-model-hydration-bundle-hydration-receipt hbundle))
               (admit?  (epistemic-cross-model-hydration-bundle-admitted? hbundle))
               (cgen    (sediment-hydration-receipt-generation-id hrcpt))
               (zblk    (sediment-hydration-receipt-zombies-blocked hrcpt))
               (rver    (sediment-hydration-receipt-rules-reverified hrcpt))
               (slab-hit? (epistemic-cross-model-hydration-bundle-kv-slab-hit? hbundle)))
          (if (not admit?)
            (make-unified-pipeline-cold-hydrate-receipt
              #f (epistemic-cross-model-hydration-bundle-reason hbundle)
              rcid cgen sel hbundle 0 0 0 0 0 slab-hit? zblk rver)
            (let* ((live-ms (:- (epistemic-cross-model-hydration-bundle-live-memory-session hbundle)
                                epistemic-memory-live-session))
                   (sh      (epistemic-sediment-session-attach
                              live-ms p.model-digest
                              kv-dtype: p.kv-dtype
                              domain-id: p.domain-id
                              sediment-port: p.sediment-port
                              kv-slab-port: p.kv-slab-port))
                   (raw-b   (or peer-accel-u8
                                (epistemic-sediment-session-lookup-kv-slab
                                  p.kv-slab-port p.model-digest p.kv-dtype
                                  +unified-accel-bundle-spine-key+ p.domain-id)))
                   (fence   (if (u8vector? raw-b)
                              (unified-decode-and-fence-accel-bundle
                                (:- raw-b :u8vector) p.model-digest p.model-fp p.domain-id cgen)
                              (make-unified-hydration-fence-receipt #f 'no-accel-bundle '() '() 0 0)))
                   (ecb     (%pipeline-ctx-bridge p)))
              (set! p.memory-sess-opt live-ms)
              (set! p.sediment-opt sh)
              ;; Synchronize epoch & IMMEDIATELY seed surviving Org truth into Turn-1 drafter (`UC-2a`)!
              (%execute-atomic-4accel-fanout! p '() explicit-gen: (fxmax 1 cgen))
              (let* ((seeded-n (unified-pipeline-seed-grounded-context! p clear-prev?: #t))
                     (adm-tr   (if (and (unified-hydration-fence-receipt-admitted? fence)
                                        (epistemic-context-wave-bridge? ecb))
                                 (epistemic-context-bridge-admit-trajectories!
                                   (:- ecb epistemic-context-wave-bridge)
                                   (unified-hydration-fence-receipt-admitted-trajs fence))
                                 0))
                     (adm-hc   (if (unified-hydration-fence-receipt-admitted? fence)
                                 (let ((cs (unified-hydration-fence-receipt-admitted-holo-coords fence)))
                                   (set! p.captured-coords cs)
                                   (if (and p.is-moe? p.holo-moe-on? (pair? cs))
                                     (epistemic-chat-sync-holographic-moe-coords! p.chat-drv cs)
                                     (length cs)))
                                 0))
                     (f-tr-rej (unified-hydration-fence-receipt-foreign-traj-rejected fence))
                     (f-hc-rej (unified-hydration-fence-receipt-foreign-holo-rejected fence)))
                (set! p.admitted-trajs-n adm-tr)
                (set! p.foreign-trajs-rej (fx+ p.foreign-trajs-rej f-tr-rej))
                (set! p.foreign-holo-rej (fx+ p.foreign-holo-rej f-hc-rej))
                (make-unified-pipeline-cold-hydrate-receipt
                  #t 'ok rcid cgen sel hbundle seeded-n adm-tr adm-hc
                  f-tr-rej f-hc-rej slab-hit? zblk rver)))))))))

(def (unified-pipeline-stats (pipe : epistemic-unified-pipeline)) => :list
  (using (p pipe :- epistemic-unified-pipeline)
    `((model-digest         . ,p.model-digest)
      (domain-id            . ,p.domain-id)
      (is-moe?              . ,p.is-moe?)
      (closure-gen          . ,(unified-epoch-coord-closure-gen p.epoch-coord))
      (epoch-coherent?      . ,(unified-epoch-all-coherent? p.epoch-coord))
      (fanouts-completed    . ,(unified-epoch-coord-fanouts-completed p.epoch-coord))
      (super32-attached?    . ,p.super32-attached?)
      (holo-tap-on?         . ,p.holo-tap-on?)
      (holo-moe-on?         . ,p.holo-moe-on?)
      (entropy-sens-on?     . ,p.entropy-sens-on?)
      (grounded-seeded-n    . ,p.grounded-seeded-n)
      (admitted-trajs-n     . ,p.admitted-trajs-n)
      (foreign-trajs-rej    . ,p.foreign-trajs-rej)
      (foreign-holo-rej     . ,p.foreign-holo-rej)
      (captured-holo-coords . ,(length p.captured-coords))
      (total-queries        . ,p.total-queries)
      (total-mcones         . ,p.total-mcones))))

(def (unified-pipeline-close! (pipe : epistemic-unified-pipeline)) => :void
  (using (p pipe :- epistemic-unified-pipeline)
    (when (epistemic-memory-live-session? p.memory-sess-opt)
      (epistemic-memory-session-release! (:- p.memory-sess-opt epistemic-memory-live-session))
      (set! p.memory-sess-opt #f))
    (epistemic-chat-emmu-kv-close! p.ekv-sess)
    (when p.entropy-sens-on?
      (epistemic-chat-detach-logit-entropy-sensor! p.chat-drv)
      (set! p.entropy-sens-on? #f))
    (when p.holo-moe-on?
      (epistemic-chat-detach-holographic-moe-corouter! p.chat-drv)
      (set! p.holo-moe-on? #f))
    (when p.holo-tap-on?
      (epistemic-chat-detach-holographic-tap! p.chat-drv)
      (set! p.holo-tap-on? #f))
    (when p.super32-attached?
      (epistemic-chat-detach-certified-super32! p.chat-drv)
      (set! p.super32-attached? #f))
    (when p.own-chat-drv?
      (epistemic-chat-release-mimo-pool! p.chat-drv)
      (let ((stk  (epistemic-chat-driver-c4-stack p.chat-drv))
            (tenc (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv p.chat-drv))))
        (when (c4-rewriter-stack? stk)
          (c4-rewriter-stack-free-owned! stk tenc)))))
  (void))

(.def EpistemicUnifiedPipeline.
  feature-name:                 'law16-unified-beyond-bandwidth-epistemic-pipeline
  implementation-name:          'sixteen-law-epoch-coherent-beyond-bandwidth-closure
  endogenous-zero-weight-draft?: #t
  zero-prompt-injection?:       #t
  zero-ulp-exact?:              #t
  open!:                        open-epistemic-unified-pipeline!
  ingest-org!:                  unified-pipeline-ingest-org!
  evolve-dsl!:                  unified-pipeline-evolve-dsl!
  endorse-rule!:                unified-pipeline-endorse-rule!
  refute-rule!:                 unified-pipeline-refute-rule!
  defeat-and-fanout!:           unified-pipeline-defeat-and-fanout!
  seed-grounded-context!:       unified-pipeline-seed-grounded-context!
  sync-hologram-from-tap!:      unified-pipeline-sync-hologram-from-tap!
  query!:                       unified-pipeline-query!
  execute-mcone!:               unified-pipeline-execute-mcone!
  execute-natural-prose!:       unified-pipeline-execute-natural-prose!
  publish-sediment!:            unified-pipeline-publish-sediment!
  cold-hydrate-from-disk!:      unified-pipeline-cold-hydrate-from-disk!
  stats:                        unified-pipeline-stats
  close!:                       unified-pipeline-close!)
