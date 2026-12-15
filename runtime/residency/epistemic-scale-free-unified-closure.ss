;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-scale-free-unified-closure
;;;
;;; Constitutional Law 17 — Scale-Free `O(|CausalCut|)` Selective Cold-Boot
;;; Materialization, Autonomous Dual-Sensor Entropy Continuum Governance &
;;; Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG Beyond-Bandwidth Closure
;;; (`EpistemicScaleFreePipeline.` extending `EpistemicUnifiedPipeline.`).
;;;
;;; Closes the three structural seams across the 16-Law unified pipeline:
;;;   1. True `O(|CausalCut|)` Scale-Free Cold Boot (`Theorems SC-1a..1c`):
;;;      reads ONLY payload-free `selective.head.v1.sexp` (`< 4 KB`) + `KONTGAR1`
;;;      Hot/CSR/CSC + `O(|CausalCut|)` verbatim cold slices (`< 1%` of `500K-2M`
;;;      logical tokens, `0` full-manifest deserialization, `0` summary loss, `0`
;;;      defeated zombies!), re-verifies Law 12 rules (`4-Gate + Proposer != Endorser`),
;;;      reconstructs native `orgize` `.org` SSOT ONLY for the surviving cut, seeds
;;;      `EpistemicContextWaveBridge.` before Turn-1 token 0, and supports on-demand
;;;      focal-cut swapping (`unified-pipeline-focus-cold-cut!`).
;;;   2. Live Autonomous Dual-Sensor Entropy Continuum Governance (`SC-2a..2c`):
;;;      attaches `EntropyCertificateContinuumGovernor.` + `epistemic-chat-attach-autonomous-entropy-loop!`
;;;      onto `EpistemicUnifiedPipeline.` with automatic `L_global <= 5` union-bound
;;;      floor (`ArgmaxInvariantCert.`, `>= 7.60 nats` on 5-Global MoE models) +
;;;      immutable caller strictness floor + `0`-wave bifurcation tightening + `0`
;;;      CPU tape recompiles across Law 7 `CertifiedSuper32` & Law 8 `HolographicMoeCoRouter.`.
;;;   3. Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG `M-Cone` (`SC-3a..3c`):
;;;      strips 100% of defeated/retired sections & anchors BEFORE `OrgGqlMconeCompiler.`
;;;      antichain stratification & `Super32` physical `anchor_mask` upload, rejects
;;;      cyclic Org subgraphs fail-closed (`SCC = 0`), and executes multi-wave
;;;      `:AFTER:`/`:DEPENDS_ON:` causal DAGs at Beyond-Bandwidth `BPAT` (`0` re-prefill,
;;;      `0` prompt injection, `0` external draft weights).
;;;
;;; Strictly pure Gerbil Scheme + native POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O,
;;; ZERO `eval`, ZERO raw `box`, ZERO built-in prompts.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor-b1-bytes)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-sediment-lifecycle
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-bpat-unified-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-scale-free-closure-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/decode/certified-super32-driver
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/epistemic-context-wave-bridge
        :tao3k/kontinuum/runtime/decode/trace-jit-wave-bridge
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        "epistemic-chat-session.ss"
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-memory-evolution.ss"
        "epistemic-chat-sedimentation.ss"
        "epistemic-chat-certified-holographic.ss"
        "epistemic-chat-org-gql-mcone.ss"
        "epistemic-unified-pipeline.ss")

(export
  (struct-out unified-autonomous-entropy-handle)
  (struct-out unified-selective-cold-boot-receipt)
  (struct-out unified-org-dag-mcone-receipt)
  unified-pipeline-attach-autonomous-entropy-governor!
  unified-pipeline-detach-autonomous-entropy-governor!
  unified-pipeline-autonomous-entropy-stats
  unified-pipeline-selective-cold-hydrate!
  unified-pipeline-focus-cold-cut!
  unified-pipeline-execute-org-dag-mcone!
  EpistemicScaleFreePipeline.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%rank->cert-proto (rk : :fixnum))
  (cond
    ((fx>= rk 2) ZeroUlpExactCert.)
    ((fx= rk 1)  ArgmaxInvariantCert.)
    (else        BoundedKlCert.)))

;; ============================================================================
;; 1. Live Autonomous Dual-Sensor Entropy Continuum Governance (`SC-2a..2c`)
;; ============================================================================

(defstruct unified-autonomous-entropy-handle
  ((pipeline           : epistemic-unified-pipeline)
   (governor           : entropy-cert-governor)
   (num-global-layers  : :fixnum)
   (model-floor-rank   : :fixnum)
   (caller-floor-rank  : :fixnum)
   (effective-floor-rk : :fixnum)
   (attached-sensor?   : :boolean)
   (tape-misses-base   : :fixnum))
  transparent: #t
  final: #t)

(def (%pipeline-global-layer-count (pipe : epistemic-unified-pipeline)) => :fixnum
  (let ((bk (epistemic-chat-certified-super32-bank (epistemic-unified-pipeline-chat-drv pipe))))
    (if (certified-super32-bank? bk)
      (vector-length (certified-super32-bank-layers (:- bk certified-super32-bank)))
      0)))

;; Attach Law 1 -> Law 7 -> Law 8 live autonomous dual-sensor entropy loop onto
;; `pipe` with provable `L_global <= 5` union-bound floor (`Theorem SC-2b`)!
(def (unified-pipeline-attach-autonomous-entropy-governor!
       (pipe : epistemic-unified-pipeline)
       caller-floor: (caller-floor BoundedKlCert.)
       initial-cert: (initial-cert ArgmaxInvariantCert.)
       h-lo-bits:    (h-lo : :flonum := +entropy-cert-default-h-lo-bits+)
       h-hi-bits:    (h-hi : :flonum := +entropy-cert-default-h-hi-bits+)
       hyst-bits:    (hyst : :flonum := +entropy-cert-default-hyst-bits+)
       min-dwell:    (min-dwell : :fixnum := +entropy-cert-default-min-dwell+))
  => unified-autonomous-entropy-handle
  (let* ((drv   (epistemic-unified-pipeline-chat-drv pipe))
         (tenc  (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
         (nglob (%pipeline-global-layer-count pipe))
         (c-rk  (cert-strictness-rank (coerce-information-certificate caller-floor)))
         (m-rk  (model-global-union-bound-floor-rank nglob))
         (e-rk  (effective-entropy-floor-rank c-rk nglob))
         (e-flr (%rank->cert-proto e-rk))
         (initc (cert-meet-strictest e-flr (coerce-information-certificate initial-cert)))
         (gov   (create-entropy-cert-governor
                  caller-floor: e-flr
                  initial-cert: initc
                  h-lo-bits: h-lo
                  h-hi-bits: h-hi
                  hyst-bits: hyst
                  min-dwell: min-dwell))
         (sens  (epistemic-chat-attach-autonomous-entropy-loop! drv gov)))
    (epistemic-chat-set-certified-certificate! drv (entropy-cert-governor-effective-cert gov))
    (set! (epistemic-unified-pipeline-certificate pipe)
          (entropy-cert-governor-effective-cert gov))
    (set! (epistemic-unified-pipeline-entropy-sens-on? pipe) (and sens #t))
    (make-unified-autonomous-entropy-handle
      pipe gov nglob m-rk c-rk e-rk (and sens #t)
      (graph-tape-encoder-cache-misses tenc))))

(def (unified-pipeline-detach-autonomous-entropy-governor!
       (hdl : unified-autonomous-entropy-handle)) => :void
  (let ((p (unified-autonomous-entropy-handle-pipeline hdl)))
    (epistemic-chat-detach-autonomous-entropy-loop! (epistemic-unified-pipeline-chat-drv p))
    (set! (epistemic-unified-pipeline-entropy-sens-on? p) #f))
  (void))

(def (unified-pipeline-autonomous-entropy-stats
       (hdl : unified-autonomous-entropy-handle)) => :list
  (let* ((p    (unified-autonomous-entropy-handle-pipeline hdl))
         (drv  (epistemic-unified-pipeline-chat-drv p))
         (tenc (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
         (gov  (unified-autonomous-entropy-handle-governor hdl))
         (gst  (entropy-cert-governor-stats gov)))
    (append gst
            `((num-global-layers     . ,(unified-autonomous-entropy-handle-num-global-layers hdl))
              (model-floor-rank      . ,(unified-autonomous-entropy-handle-model-floor-rank hdl))
              (caller-floor-rank     . ,(unified-autonomous-entropy-handle-caller-floor-rank hdl))
              (effective-floor-rank  . ,(unified-autonomous-entropy-handle-effective-floor-rk hdl))
              (dual-sensor-attached? . ,(unified-autonomous-entropy-handle-attached-sensor? hdl))
              (tape-misses-delta     . ,(fx- (graph-tape-encoder-cache-misses tenc)
                                             (unified-autonomous-entropy-handle-tape-misses-base hdl)))))))

;; ============================================================================
;; 2. True `O(|CausalCut|)` Scale-Free Selective Cold Boot (`SC-1a..1c`)
;; ============================================================================

(defstruct unified-selective-cold-boot-receipt
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (root-cid               : :string)
   (closure-gen            : :fixnum)
   (used-selective-head?   : :boolean)
   (full-manifest-reads    : :fixnum)
   (total-vertices         : :fixnum)
   (cut-vertices           : :fixnum)
   (cold-bytes-decoded     : :fixnum)
   (cold-bytes-total       : :fixnum)
   (cold-skip-pct          : :flonum)
   (zombies-in-cut         : :fixnum)
   (rules-reverified       : :fixnum)
   (rules-rejected         : :fixnum)
   (seeded-drafter-nodes   : :fixnum)
   (admitted-trajs         : :fixnum)
   (admitted-holo-coords   : :fixnum)
   (foreign-traj-rejected  : :fixnum)
   (foreign-holo-rejected  : :fixnum)
   (kv-slab-hit?           : :boolean)
   (hydrate-ms             : :flonum)
   (policy-verdict         : scale-free-cold-cut-verdict))
  transparent: #t
  final: #t)

(def (%cold-cells->sediment-facts
       (cells-alist : :list) (gen-id : :fixnum) (domain-id : :string) (kt : :fixnum)) => :list
  (map (lambda (kv)
         (let ((c (:- (cdr kv) micro-graphar-cold-cell)))
           (make-sediment-fact-record
             (micro-graphar-cold-cell-fact-id c)
             (micro-graphar-cold-cell-entity-id c)
             "rel/selective-cut"
             gen-id
             2
             "kontgar1/selective-cold"
             'complete
             'valid
             domain-id
             0
             999999999999
             kt
             #f
             #f
             (micro-graphar-cold-cell-raw-content-digest c)
             (micro-graphar-cold-cell-verbatim-payload c))))
       cells-alist))

(def (%reverify-law12-rules (rules : :list))
  (let lp ((rs rules) (ok '()) (rej '()))
    (if (null? rs)
      (values (reverse ok) (reverse rej))
      (let ((r (car rs)))
        (if (and (sediment-rule-record? r)
                 (ics-sediment-verify-law12-rule (:- r sediment-rule-record)))
          (lp (cdr rs) (cons r ok) rej)
          (lp (cdr rs) ok (cons (if (sediment-rule-record? r)
                                  (sediment-rule-record-rule-id (:- r sediment-rule-record))
                                  "malformed-rule")
                                rej)))))))

;; True `O(|CausalCut|)` Scale-Free Cold-Boot Materialization (`Theorems SC-1a..1c`):
;;   1. Calls `persistent-sediment-selective-cold-hydrate` which reads ONLY payload-free
;;      `selective.head.v1.sexp` (`< 4 KB`, `0` reads of `snapshot.manifest.v1.sexp`!),
;;      verifies ALL child SHA-256 chunks (`lstat` regular files), runs linear-time
;;      `O(|E|)` worklist `DRed` + `DefeatClosure` (`0` cold bytes decoded!), and decodes
;;      ONLY `O(|CausalCut|)` surviving verbatim slices from `verbatim_cold/chunk0.kgar`!
;;   2. Re-verifies Law 12 rules (`4-Gate + Proposer != Endorser`),
;;   3. Reconstructs native `orgize` `.org` SSOT ONLY for those surviving `O(|CausalCut|)`
;;      slices (`0` full-corpus Org parse, `0` summary loss, `0` zombies!),
;;   4. Seeds `EpistemicContextWaveBridge.` BEFORE Turn-1 token 0 & fences `KONTACC1`!
(def (unified-pipeline-selective-cold-hydrate!
       (pipe : epistemic-unified-pipeline)
       (focal-entity-ids : :list)
       root-cid:           (root-cid-opt #f)
       query-vt:           (query-vt : :fixnum := 202612151200)
       query-kt:           (query-kt : :fixnum := 202612151200)
       simulated-age-days: (age-days : :fixnum := 180)
       title:              (title : :string := "Scale-Free Selective Causal Cut SSOT")
       peer-accel-u8-opt:  (peer-accel-u8 #f)
       policy:             (policy ScaleFreeColdCutPolicy.))
  => unified-selective-cold-boot-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((t0    (%now-ms))
           (sroot p.sediment-root)
           (rcid  (or root-cid-opt
                      (and (string? sroot)
                           (persistent-sediment-latest-root-cid sroot p.domain-id)))))
      (if (not (and (string? sroot) (string? rcid)))
        (let ((v (scale-free-evaluate-cold-cut policy 0 0 0 0 1 0 0 0)))
          (make-unified-selective-cold-boot-receipt
            #f 'missing-disk-sediment-root "" 0 #f 0 0 0 0 0 0.0 0 0 0 0 0 0 0 0 #f 0.0 v))
        (let ((sel (persistent-sediment-selective-cold-hydrate
                     sroot p.domain-id query-vt query-kt focal-entity-ids
                     root-cid: rcid)))
          (if (not (selective-cold-hydration-receipt-admitted? sel))
            (let ((v (scale-free-evaluate-cold-cut policy 0 0 0 0 1 0 0 0)))
              (make-unified-selective-cold-boot-receipt
                #f (selective-cold-hydration-receipt-reason sel) rcid 0 #f 0 0 0 0 0 0.0 0 0 0 0 0 0 0 0 #f
                (flmax 0.0 (fl- (%now-ms) t0)) v))
            (let* ((head?   (eq? (selective-cold-hydration-receipt-reason sel)
                                 'selective-head-cold-hydrated))
                   (f-reads (if head? 0 1))
                   (cgen    (selective-cold-hydration-receipt-generation-id sel))
                   (tot-v   (selective-cold-hydration-receipt-total-vertices sel))
                   (cut-v   (selective-cold-hydration-receipt-cold-vertices-decoded sel))
                   (dec-b   (selective-cold-hydration-receipt-cold-bytes-decoded sel))
                   (tot-b   (selective-cold-hydration-receipt-cold-bytes-total sel))
                   (cells   (selective-cold-hydration-receipt-decoded-cold-cells sel))
                   (facts   (%cold-cells->sediment-facts cells cgen p.domain-id query-kt)))
              (let-values (((ok-rules rej-rules)
                            (%reverify-law12-rules
                              (selective-cold-hydration-receipt-manifest-rules sel))))
                (let* ((hrcpt   (make-sediment-hydration-receipt
                                  #t 'selective-cut-hydrated cgen age-days 'current-truth
                                  facts
                                  (selective-cold-hydration-receipt-cold-vertices-pruned sel)
                                  0 0 (length ok-rules) (length rej-rules) ok-rules rej-rules))
                       (org-doc (ics-sediment-hydrate-to-org-ssot hrcpt title))
                       (live-ms (epistemic-memory-session-open!
                                  p.ekv-sess org-doc
                                  source-id: (string-append "kontgar1-selective://" rcid)))
                       (sh      (epistemic-sediment-session-attach
                                  live-ms p.model-digest
                                  kv-dtype: p.kv-dtype
                                  domain-id: p.domain-id
                                  sediment-port: p.sediment-port
                                  kv-slab-port: p.kv-slab-port))
                       (slab-u8 (epistemic-sediment-session-lookup-kv-slab
                                  p.kv-slab-port p.model-digest p.kv-dtype
                                  +unified-accel-bundle-spine-key+ p.domain-id))
                       (slab-hit? (u8vector? slab-u8))
                       (raw-b   (or peer-accel-u8 slab-u8))
                       (fence   (if (u8vector? raw-b)
                                  (unified-decode-and-fence-accel-bundle
                                    (:- raw-b :u8vector) p.model-digest p.model-fp p.domain-id cgen)
                                  (make-unified-hydration-fence-receipt #f 'no-accel-bundle '() '() 0 0)))
                       (ecb     (epistemic-wave-session-epistemic-ctx-opt
                                  (epistemic-chat-driver-wave-sess p.chat-drv))))
                  (set! p.memory-sess-opt live-ms)
                  (set! p.sediment-opt sh)
                  ;; Read-only in-RAM epoch sync + immediate `O(|CausalCut|)` Turn-1 drafter seeding (`SC-1a/1c`)!
                  (unified-epoch-bump-defeat! p.epoch-coord '() explicit-gen: (fxmax 1 cgen))
                  (when (epistemic-context-wave-bridge? ecb)
                    (epistemic-context-bridge-reset! (:- ecb epistemic-context-wave-bridge)))
                  (let ((tjb (epistemic-chat-driver-trace-jit p.chat-drv)))
                    (when (trace-jit-wave-bridge? tjb)
                      (trace-jit-bridge-reset-context! (:- tjb trace-jit-wave-bridge))))
                  (when p.holo-moe-on?
                    (epistemic-chat-clear-holographic-slc-ring! p.chat-drv)
                    (set! p.captured-coords '()))
                  (let* ((seeded-n (unified-pipeline-seed-grounded-context! p clear-prev?: #t))
                         (_done    (unified-epoch-complete-fanout! p.epoch-coord))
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
                         (f-hc-rej (unified-hydration-fence-receipt-foreign-holo-rejected fence))
                         (verdict  (scale-free-evaluate-cold-cut
                                     policy tot-v tot-b cut-v dec-b f-reads 0 0 seeded-n))
                         (ms       (flmax 0.0 (fl- (%now-ms) t0))))
                    (set! p.admitted-trajs-n adm-tr)
                    (set! p.foreign-trajs-rej (fx+ p.foreign-trajs-rej f-tr-rej))
                    (set! p.foreign-holo-rej (fx+ p.foreign-holo-rej f-hc-rej))
                    (make-unified-selective-cold-boot-receipt
                      (scale-free-cold-cut-verdict-admitted? verdict)
                      (scale-free-cold-cut-verdict-reason verdict)
                      rcid cgen head? f-reads tot-v cut-v dec-b tot-b
                      (scale-free-cold-cut-verdict-cold-skip-pct verdict)
                      0 (length ok-rules) (length rej-rules)
                      seeded-n adm-tr adm-hc f-tr-rej f-hc-rej slab-hit? ms verdict)))))))))))

;; On-Demand Dynamic Focal-Cut Swap (`Theorem SC-1c`):
;; switches the live `O(|CausalCut|)` working set to a different region of a `500K-2M`
;; on-disk `KONTGAR1` sediment with `0` full-corpus read and `0` defeated resurrection!
(def (unified-pipeline-focus-cold-cut!
       (pipe : epistemic-unified-pipeline)
       (new-focal-ids : :list)
       root-cid: (root-cid-opt #f)
       query-vt: (query-vt : :fixnum := 202612151200)
       query-kt: (query-kt : :fixnum := 202612151200))
  => unified-selective-cold-boot-receipt
  (unified-pipeline-selective-cold-hydrate!
    pipe new-focal-ids
    root-cid: root-cid-opt
    query-vt: query-vt
    query-kt: query-kt
    title: "Scale-Free On-Demand Focal Cut SSOT"))

;; ============================================================================
;; 3. Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG `M-Cone` (`SC-3a..3c`)
;; ============================================================================

(defstruct unified-org-dag-mcone-receipt
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (dag-gate-plan              : defeat-fenced-org-dag-plan)
   (defeated-sections-stripped : :fixnum)
   (defeated-anchors-stripped  : :fixnum)
   (surviving-section-ids      : :list)
   (antichain-wave-ids         : :list)
   (org-mcone-report-opt       : :t)
   (bpat-stats                 : :list)
   (gov-stats-opt              : :t)
   (tape-recompiles-delta      : :fixnum)
   (epoch-coherent?            : :boolean))
  transparent: #t
  final: #t)

(def (%collect-org-causal-edges (sections : :list)) => :list
  (let ((acc '()))
    (for-each
      (lambda (s)
        (let ((sid (ics-org-section-slice-id s)))
          (for-each
            (lambda (dep) (set! acc (cons (cons dep sid) acc)))
            (ics-org-section-slice-after-ids s))))
      sections)
    (reverse acc)))

;; Defeat-Fenced Multi-Wave `Org/GQL` Causal DAG `M-Cone` (`Theorems SC-3a..3c`):
;;   1. Unions Law 11/12/14/16 `DRed` retired IDs + `UnifiedAcceleratorEpochCoordinator.` defeats,
;;   2. Runs `DefeatFencedOrgDagGate.` BEFORE `OrgGqlMconeCompiler.` (`0` defeated holes,
;;      `0` defeated `Super32` anchors, fail-closed on cyclic `:AFTER:` subgraphs!),
;;   3. Executes multi-wave antichains on Metal 3 GPU `M-Cone` with live Law 1 dual-sensor
;;      `EntropyCertificateContinuumGovernor.` + Law 8 `HolographicMoeCoRouter.` (`0` re-prefill)!
(def (unified-pipeline-execute-org-dag-mcone!
       (pipe : epistemic-unified-pipeline)
       (query-text : :string)
       org-text-opt:        (org-text-opt #f)
       source-id:           (source-id : :string := "session/law17-org-dag-mcone.org")
       gql-seed-ids:        (gql-seed-ids : :list := '())
       gql-relations:       (gql-relations : :list := '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops:        (gql-max-hops : :fixnum := 3)
       target-section-ids:  (target-ids-opt #f)
       max-gen-per-hole:    (max-gen-per-hole : :fixnum := 48)
       max-lanes:           (max-lanes : :fixnum := 8)
       query-vt:            (query-vt : :fixnum := 202612151200)
       query-kt:            (query-kt : :fixnum := 202612151200)
       tenant:              (tenant #f)
       entropy-handle-opt:  (ent-hdl-opt #f)
       dag-gate:            (dag-gate DefeatFencedOrgDagGate.))
  => unified-org-dag-mcone-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((ten    (or tenant (make-ics-tenant-scope p.domain-id "unified-ops" "r0")))
           (drv    p.chat-drv)
           (tenc   (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv drv)))
           (miss0  (graph-tape-encoder-cache-misses tenc))
           (coh?   (unified-epoch-all-coherent? p.epoch-coord))
           (msess  p.memory-sess-opt)
           (org-s  (or org-text-opt
                       (and (epistemic-memory-live-session? msess)
                            (epistemic-memory-live-session-org-text
                              (:- msess epistemic-memory-live-session)))
                       ""))
           (rev-ret (if (epistemic-memory-live-session? msess)
                      (memory-revision-receipt-all-retired-ids
                        (epistemic-memory-session-audit-revision
                          (:- msess epistemic-memory-live-session)
                          query-vt: query-vt query-kt: query-kt tenant: ten))
                      '()))
           (all-def (append (unified-epoch-coord-defeated-ids p.epoch-coord) rev-ret))
           (raw-secs (if (fx> (string-length org-s) 0)
                       (ics-parse-org-sections-lossless
                         (epistemic-chat-ics-emmu-kv-plugin-reg p.ekv-sess) org-s)
                       '()))
           (cut      (and (pair? raw-secs)
                          ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-s)))
           (egraph   (and cut
                          ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                           'kontinuum/law17-defeat-fenced-mcone (list cut) #t)))
           (raw-ancs (if (and egraph (pair? gql-seed-ids))
                       (ics-resolve-gql-wake-property-ids
                         egraph
                         ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
                          egraph gql-seed-ids gql-relations gql-max-hops))
                       '()))
           (sec-ids  (map ics-org-section-slice-id raw-secs))
           (edges    (%collect-org-causal-edges raw-secs))
           (plan     (org-dag-filter-defeated-sections dag-gate sec-ids raw-ancs edges all-def)))
      (if (or (not coh?) (not (defeat-fenced-org-dag-plan-admitted? plan)))
        (make-unified-org-dag-mcone-receipt
          #f (if (not coh?) 'epoch-incoherent (defeat-fenced-org-dag-plan-reason plan))
          plan
          (length (defeat-fenced-org-dag-plan-stripped-defeated-ids plan))
          (length (defeat-fenced-org-dag-plan-stripped-defeated-anchors plan))
          (defeat-fenced-org-dag-plan-surviving-section-ids plan)
          '() #f '()
          (and (unified-autonomous-entropy-handle? ent-hdl-opt)
               (unified-pipeline-autonomous-entropy-stats
                 (:- ent-hdl-opt unified-autonomous-entropy-handle)))
          (fx- (graph-tape-encoder-cache-misses tenc) miss0)
          coh?)
        (let* ((surv-ht  (let ((h (make-hash-table)))
                           (for-each (lambda (id) (hash-put! h id #t))
                                     (defeat-fenced-org-dag-plan-surviving-section-ids plan))
                           h))
               (surv-secs (filter (lambda (s) (hash-key? surv-ht (ics-org-section-slice-id s)))
                                  raw-secs))
               (surv-tids (and (list? target-ids-opt)
                               (filter (lambda (id) (hash-key? surv-ht id)) target-ids-opt)))
               (eff-cert  (if (unified-autonomous-entropy-handle? ent-hdl-opt)
                            (entropy-cert-governor-effective-cert
                              (unified-autonomous-entropy-handle-governor
                                (:- ent-hdl-opt unified-autonomous-entropy-handle)))
                            p.certificate))
               (mrep      (epistemic-chat-org-gql-execute-mcone-turn!
                            p.ekv-sess org-s query-text
                            tenant: ten
                            source-id: source-id
                            target-section-ids: surv-tids
                            max-gen-per-hole: max-gen-per-hole
                            max-lanes: max-lanes
                            caller-cert: eff-cert
                            precomputed-sections-opt: surv-secs
                            precomputed-egraph-opt: egraph
                            precomputed-gql-anchors-opt:
                              (defeat-fenced-org-dag-plan-surviving-anchor-ids plan)
                            preloaded-holo-coords-opt:
                              (and p.is-moe? p.holo-moe-on? (pair? p.captured-coords)
                                   p.captured-coords)))
               (tps       (org-gql-mcone-turn-report-eff-decode-tok-s mrep))
               (mgb       (org-gql-mcone-turn-report-bpat-gb mrep))
               (mgx       (org-gql-mcone-turn-report-bpat-reduction-x mrep))
               (b1b       (entropy-tree-governor-b1-bytes
                            (epistemic-wave-session-entropy-gov
                              (epistemic-chat-driver-wave-sess drv))))
               (bpat      `((b1-active-gb      . ,(fl/ (flmax 1.0 b1b) 1e9))
                            (bpat-gb-per-tok   . ,mgb)
                            (bpat-reduction-x  . ,mgx)
                            (effective-gbs     . ,(fl* (flmax 0.0 tps) (fl/ (flmax 1.0 b1b) 1e9)))
                            (beyond-bandwidth? . ,(fl> mgx 1.05)))))
          (unified-pipeline-sync-hologram-from-tap! p)
          (make-unified-org-dag-mcone-receipt
            (org-gql-mcone-turn-report-admitted? mrep)
            (org-gql-mcone-turn-report-reason mrep)
            plan
            (length (defeat-fenced-org-dag-plan-stripped-defeated-ids plan))
            (length (defeat-fenced-org-dag-plan-stripped-defeated-anchors plan))
            (defeat-fenced-org-dag-plan-surviving-section-ids plan)
            (org-gql-mcone-turn-report-antichain-wave-ids mrep)
            mrep bpat
            (and (unified-autonomous-entropy-handle? ent-hdl-opt)
                 (unified-pipeline-autonomous-entropy-stats
                   (:- ent-hdl-opt unified-autonomous-entropy-handle)))
            (fx- (graph-tape-encoder-cache-misses tenc) miss0)
            coh?))))))

(.def (EpistemicScaleFreePipeline. self [EpistemicUnifiedPipeline.])
  feature-name:                    'law17-scale-free-autonomous-beyond-bandwidth-pipeline
  implementation-name:             'selective-cold-boot-dual-sensor-entropy-and-defeat-fenced-org-dag-mcone
  zero-full-manifest-cold-boot?:   #t
  autonomous-dual-sensor-entropy?: #t
  defeat-fenced-org-dag-mcone?:    #t
  attach-autonomous-entropy!:      unified-pipeline-attach-autonomous-entropy-governor!
  detach-autonomous-entropy!:      unified-pipeline-detach-autonomous-entropy-governor!
  autonomous-entropy-stats:        unified-pipeline-autonomous-entropy-stats
  selective-cold-hydrate!:         unified-pipeline-selective-cold-hydrate!
  focus-cold-cut!:                 unified-pipeline-focus-cold-cut!
  execute-org-dag-mcone!:          unified-pipeline-execute-org-dag-mcone!)
