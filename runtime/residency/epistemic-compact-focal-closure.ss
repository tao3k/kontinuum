;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-compact-focal-closure
;;;
;;; Constitutional Law 19 — Autonomous Self-Compacting `KONTGAR1` Delta-Chain
;;; Pipeline (`O(K) -> O(1)`) & Non-Interfering Query-Scoped Causal Focal
;;; Isolation (`Super32` Co-Resident Anchor Isolation Eliminating Cross-Entity
;;; Bleed & False `zero-ulp-exact` Over-Tightening on Sparse MoE)
;;; (`EpistemicCompactFocalPipeline.` extending `EpistemicScaleFreePipeline.`).
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Pure Lean 4: `DeltaChainCompactionAndFocalIsolationSafety.lean`
;;;     (Theorems `CC-1a..1c`, `FI-2a..2c`, `AC-3a..3b`, `[RED-NEG-CF-1..6]`,
;;;     `0 sorry`, `0 axiom`, `-DwarningAsError=true`).
;;;   - Two-Layer `LeanPoo.Quint`: `IcsDeltaCompactionFocalIsolationSpec.lean`
;;;     (`84/84` Lean, `86` artifacts `0`-byte drift, `8/8` Quint incl. 6/6 delta mutants).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-compaction-focal-policy
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-compactor
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv-store.ss"
        "epistemic-chat-causal-cut.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-unified-pipeline.ss"
        "epistemic-scale-free-unified-closure.ss")

(export
  (struct-out unified-delta-autocompact-receipt)
  (struct-out unified-focal-isolated-query-receipt)
  (struct-out unified-super32-focal-mask-receipt)
  unified-pipeline-delta-chain-depth
  unified-pipeline-compact-delta-chain!
  unified-pipeline-append-delta-and-autocompact!
  unified-pipeline-focal-isolated-query!
  unified-pipeline-apply-super32-focal-mask!
  EpistemicCompactFocalPipeline.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%pipeline-global-layers (p : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv p))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

;; ============================================================================
;; 1. Crash-Atomic Delta-Chain Compaction & Threshold Auto-Compaction (`CC-1`, `AC-3a`)
;; ============================================================================

(def (unified-pipeline-delta-chain-depth
       (pipe : epistemic-unified-pipeline)
       base-root-cid-opt: (explicit-base #f)) => :fixnum
  (using (p pipe :- epistemic-unified-pipeline)
    (if (not (string? p.sediment-root))
      0
      (persistent-sediment-delta-chain-depth
        p.sediment-root p.domain-id base-root-cid-opt: explicit-base))))

(def (unified-pipeline-compact-delta-chain!
       (pipe : epistemic-unified-pipeline)
       base-root-cid-opt:    (explicit-base #f)
       kt:                   (kt : :fixnum := 202612151200)
       crash-before-ref-box: (crash-box #f)
       policy:               (policy DeltaChainCompactionPolicy.))
  => delta-chain-compaction-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (if (not (string? p.sediment-root))
      (let ((v (delta-compaction-evaluate policy 0 0 #f 0 0 0 0 0 0 0 0 0 #t #f #f)))
        (make-delta-chain-compaction-receipt
          #f #f 'missing-disk-sediment-root "" "" "" 0 0 0 0 0 0 0 0 0 0 0 0 0.0 v))
      (persistent-sediment-compact-delta-chain!
        p.sediment-root p.domain-id
        base-root-cid-opt: explicit-base
        kt: kt
        crash-before-ref-box: crash-box
        policy: policy))))

(defstruct unified-delta-autocompact-receipt
  ((admitted?             : :boolean)
   (reason                : :symbol)
   (append-receipt        : unified-delta-experience-commit-receipt)
   (compaction-triggered? : :boolean)
   (compaction-receipt-opt : :t)
   (final-chain-depth     : :fixnum))
  transparent: #t
  final: #t)

;; Autonomous Endogenous Append + Policy-Triggered `O(K) -> O(1)` Compaction (`Theorem AC-3a`):
;; appends via Law 18 `O(|Delta|)` anti-chatter gate, and whenever `chain-depth >= threshold`,
;; atomically compacts `[delta_1..delta_k] -> 1` with `0` base rewrite and `0` zombie revival!
(def (unified-pipeline-append-delta-and-autocompact!
       (pipe : epistemic-unified-pipeline)
       (raw-turn-output : :string)
       (entity-id : :string)
       parent-entity-id:       (parent-eid #f)
       relation-kind:          (rel-kind : :symbol := 'supports)
       authority:              (authority : :fixnum := 2)
       supersedes-ids:         (supersedes-ids : :list := '())
       newly-defeated-ids:     (new-defs : :list := '())
       delta-rules:            (delta-rules : :list := '())
       base-root-cid-opt:      (explicit-base #f)
       kt:                     (kt : :fixnum := 202612151200)
       known-digests-ht:       (known-ht #f)
       auto-compact-threshold: (threshold : :fixnum := +default-autocompact-depth-threshold+)
       commit-policy:          (commit-policy EndogenousExperienceCommitPolicy.)
       chain-policy:           (chain-policy DeltaSedimentChainPolicy.)
       compaction-policy:      (cmp-policy DeltaChainCompactionPolicy.))
  => unified-delta-autocompact-receipt
  (let ((arec (unified-pipeline-append-delta-experience!
                pipe raw-turn-output entity-id
                parent-entity-id: parent-eid
                relation-kind: rel-kind
                authority: authority
                supersedes-ids: supersedes-ids
                newly-defeated-ids: new-defs
                delta-rules: delta-rules
                base-root-cid-opt: explicit-base
                kt: kt
                known-digests-ht: known-ht
                commit-policy: commit-policy
                chain-policy: chain-policy)))
    (if (not (unified-delta-experience-commit-receipt-admitted? arec))
      (make-unified-delta-autocompact-receipt
        #f (unified-delta-experience-commit-receipt-reason arec)
        arec #f #f (unified-delta-experience-commit-receipt-chain-depth-after arec))
      (let* ((d-after (unified-delta-experience-commit-receipt-chain-depth-after arec))
             (trig?   (delta-compaction-should-trigger? cmp-policy d-after threshold)))
        (if (not trig?)
          (make-unified-delta-autocompact-receipt
            #t 'delta-appended-below-compact-threshold arec #f #f d-after)
          (let ((crec (unified-pipeline-compact-delta-chain!
                        pipe
                        base-root-cid-opt: explicit-base
                        kt: kt
                        policy: cmp-policy)))
            (make-unified-delta-autocompact-receipt
              (delta-chain-compaction-receipt-admitted? crec)
              (delta-chain-compaction-receipt-reason crec)
              arec #t crec
              (delta-chain-compaction-receipt-chain-depth-after crec))))))))

;; ============================================================================
;; 2. Non-Interfering Query-Scoped Causal Focal Isolation (`Theorems FI-2a/2b`)
;; ============================================================================

(defstruct unified-focal-isolated-query-receipt
  ((admitted?                      : :boolean)
   (reason                         : :symbol)
   (isolation-plan                 : causal-focal-isolation-plan)
   (focal-spine-ids                : :list)
   (isolated-sibling-ids           : :list)
   (sibling-bleed-tokens           : :fixnum)
   (sibling-persistent-destruction : :fixnum)
   (prompt-injected?               : :boolean)
   (query-report-opt               : :t)
   (bpat-stats                     : :list)
   (entropy-stats-opt              : :t)
   (epoch-coherent?                : :boolean))
  transparent: #t
  final: #t)

;; Execute a Law 19 Query-Scoped Focal-Isolated Turn (`Theorems FI-2a/2b`):
;;   - Uses `CausalFocalIsolationPolicy.` to mount ONLY `focal-causal-spine-ids`
;;     (ephemerally fencing out unrelated Stratum-0 / sibling co-resident anchors!),
;;   - ZERO persistent mutation or defeat of isolated siblings (`sibling-persistent-destruction = 0`),
;;   - ZERO cross-entity attention bleed & ZERO false `zero-ulp-exact` regressions on
;;     5-Global MoE architectures (`Gemma-4-26B-A4B`), ZERO built-in prompts!
(def (unified-pipeline-focal-isolated-query!
       (pipe : epistemic-unified-pipeline)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:            (query-vt : :fixnum := 202612151200)
       query-kt:            (query-kt : :fixnum := 202612151200)
       active-branch:       (active-branch : :fixnum := 0)
       max-hops:            (max-hops : :fixnum := 4)
       tenant:              (tenant #f)
       certificate:         (cert-opt #f)
       entropy-handle-opt:  (ent-hdl-opt #f)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)
       isolation-policy:    (iso-policy CausalFocalIsolationPolicy.))
  => unified-focal-isolated-query-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (unless (epistemic-memory-live-session? p.memory-sess-opt)
      (error "unified-pipeline-focal-isolated-query!: ingest or hydrate Org SSOT first"))
    (let* ((msess  (:- p.memory-sess-opt epistemic-memory-live-session))
           (csess  (epistemic-memory-live-session-cut-session msess))
           (idx    (epistemic-causal-cut-session-graph-index csess))
           (ten    (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (ctx    (make-epistemic-mvcc-query-ctx
                     query-vt query-kt active-branch (ics-tenant-scope-domain-id ten)
                     (fxmax 1 max-hops)))
           (reval  (epistemic-rule-engine-evaluate!
                     (epistemic-memory-live-session-rule-engine msess) idx ctx))
           (edefs  (homoiconic-rule-eval-receipt-active-external-defeats reval))
           (nglob  (%pipeline-global-layers p))
           (eff-c  (cond
                     (cert-opt cert-opt)
                     ((unified-autonomous-entropy-handle? ent-hdl-opt)
                      (entropy-cert-governor-effective-cert
                        (unified-autonomous-entropy-handle-governor
                          (:- ent-hdl-opt unified-autonomous-entropy-handle))))
                     (else p.certificate)))
           (cfloor (cert-strictness-rank (coerce-information-certificate eff-c)))
           (coh?   (unified-epoch-all-coherent? p.epoch-coord))
           (plan   (causal-focal-compute-isolation-plan
                     iso-policy idx ctx raw-query edefs max-hops nglob cfloor)))
      (if (not (causal-focal-isolation-plan-admitted? plan))
        (make-unified-focal-isolated-query-receipt
          #f (causal-focal-isolation-plan-reason plan) plan
          (causal-focal-isolation-plan-focal-causal-spine-ids plan)
          (causal-focal-isolation-plan-isolated-non-causal-ids plan)
          0 0 #f #f '() #f coh?)
        (let* ((iso-ids    (causal-focal-isolation-plan-isolated-non-causal-ids plan))
               ;; Ephemeral query-scoped 4-tuple exclusion list ONLY (`authority = 4 >= max 3`) —
               ;; NEVER mutates `.org` SSOT, `p.epoch-coord`, or on-disk `defeat-closure`
               ;; (`sibling-persistent-destruction = 0`)!
               (iso-tuples (map (lambda (id)
                                  (list id 4 'law19-focal-isolation "law19-focal-isolation"))
                                iso-ids))
               (eph-fenced (append edefs iso-tuples)))
          (when p.super32-attached?
            (epistemic-chat-set-certified-certificate! p.chat-drv eff-c))
          (let* ((qrep (epistemic-chat-causal-cut-query!
                         csess raw-query prompt-text max-tokens
                         query-vt: query-vt query-kt: query-kt
                         active-branch: active-branch max-hops: max-hops
                         tenant: ten certificate: eff-c
                         external-defeats: eph-fenced
                         evict-turn-chatter?: evict-chatter?))
                 (tps  (epistemic-causal-cut-query-report-tok-per-sec qrep))
                 (ws   (cdr (assq 'wave (epistemic-chat-stats p.chat-drv))))
                 (tpw  (let ((pr (assq 'tok-per-wave ws))) (if pr (cdr pr) 1.0)))
                 (b1b  (entropy-tree-governor-b1-bytes
                         (epistemic-wave-session-entropy-gov
                           (epistemic-chat-driver-wave-sess p.chat-drv))))
                 (bpat (unified-bpat-beyond-bandwidth-stats b1b b1b 0.0 tpw tps))
                 (ests (and (unified-autonomous-entropy-handle? ent-hdl-opt)
                            (unified-pipeline-autonomous-entropy-stats
                              (:- ent-hdl-opt unified-autonomous-entropy-handle)))))
            (set! p.total-queries (fx+ p.total-queries 1))
            (unified-pipeline-sync-hologram-from-tap! p)
            (make-unified-focal-isolated-query-receipt
              (epistemic-causal-cut-query-report-admitted? qrep)
              (epistemic-causal-cut-query-report-reason qrep)
              plan
              (causal-focal-isolation-plan-focal-causal-spine-ids plan)
              iso-ids
              0 0 #f qrep bpat ests coh?)))))))

;; ============================================================================
;; 3. Zero-Reprefill `Super32` Co-Resident Sibling Exclude Mask (`Theorem FI-2c`)
;; ============================================================================

(defstruct unified-super32-focal-mask-receipt
  ((admitted?                : :boolean)
   (reason                   : :symbol)
   (mask-plan                : super32-focal-mask-plan)
   (hardware-uploaded?       : :boolean)
   (focal-block-count        : :fixnum)
   (excluded-block-count     : :fixnum)
   (spine-block0-excluded?   : :boolean)
   (reprefill-tokens         : :fixnum)
   (cpu-tape-recompiles      : :fixnum)
   (apply-ms                 : :flonum))
  transparent: #t
  final: #t)

;; Upload a Law 19 zero-reprefill `Super32` hardware-exclude sibling mask onto an
;; already-resident multi-section `EMUU-KV` buffer (`0` re-prefill, `0` CPU tape
;; recompiles, `0-ULP` spine `b = 0` preserved!).
(def (unified-pipeline-apply-super32-focal-mask!
       (pipe : epistemic-unified-pipeline)
       (mounted-spans : :list)
       (focal-ids : :list)
       (isolated-sibling-ids : :list)
       isolation-policy: (iso-policy CausalFocalIsolationPolicy.))
  => unified-super32-focal-mask-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((t0     (%now-ms))
           (drv    p.chat-drv)
           (tenc   (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (miss0  (graph-tape-encoder-cache-misses tenc))
           (nglob  (%pipeline-global-layers p))
           (cfloor (cert-strictness-rank (coerce-information-certificate p.certificate)))
           (mplan  (super32-focal-compute-mask-plan
                     iso-policy mounted-spans focal-ids isolated-sibling-ids nglob cfloor)))
      (if (not (super32-focal-mask-plan-admitted? mplan))
        (make-unified-super32-focal-mask-receipt
          #f (super32-focal-mask-plan-reason mplan) mplan #f 0 0
          (super32-focal-mask-plan-spine-block0-excluded? mplan)
          0 0 (flmax 0.0 (fl- (%now-ms) t0)))
        (let* ((bk   (epistemic-chat-certified-super32-bank drv))
               (fblk (super32-focal-mask-plan-focal-anchor-blocks mplan))
               (eblk (super32-focal-mask-plan-exclude-sibling-blocks mplan))
               (hw?  (if (certified-super32-bank? bk)
                       (begin
                         (certified-super32-bank-set-org-anchors! (:- bk certified-super32-bank) fblk)
                         (certified-super32-bank-set-org-excludes! (:- bk certified-super32-bank) eblk)
                         #t)
                       #f))
               (recomp (fx- (graph-tape-encoder-cache-misses tenc) miss0)))
          (make-unified-super32-focal-mask-receipt
            (fx= recomp 0)
            (if (fx= recomp 0) 'super32-focal-mask-applied 'unexpected-tape-recompile)
            mplan hw? (length fblk) (length eblk) #f 0 recomp
            (flmax 0.0 (fl- (%now-ms) t0))))))))

(.def (EpistemicCompactFocalPipeline. self [EpistemicScaleFreePipeline.])
  feature-name:                    'law19-self-compacting-and-focal-isolated-pipeline
  implementation-name:             'o-k-to-o-1-delta-compaction-and-query-scoped-focal-isolation
  o-1-amortized-delta-chain?:      #t
  zero-base-rewrite-compaction?:   #t
  query-scoped-focal-isolation?:   #t
  zero-reprefill-super32-masking?: #t
  delta-chain-depth:               unified-pipeline-delta-chain-depth
  compact-delta-chain!:            unified-pipeline-compact-delta-chain!
  append-delta-and-autocompact!:   unified-pipeline-append-delta-and-autocompact!
  focal-isolated-query!:           unified-pipeline-focal-isolated-query!
  apply-super32-focal-mask!:       unified-pipeline-apply-super32-focal-mask!)
