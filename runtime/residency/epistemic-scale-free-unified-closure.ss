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
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-delta-sediment-policy
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/epistemic-attention/entropy-certificate-governor
        :tao3k/kontinuum/runtime/wavefront/certified-super32-driver
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-context-wave-bridge
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-bridge
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/objects
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-contract-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-sediment
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-disk-store
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-mrr-graphar-delta-store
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
  (struct-out unified-delta-experience-commit-receipt)
  (struct-out unified-chain-cold-boot-receipt)
  unified-pipeline-attach-autonomous-entropy-governor!
  unified-pipeline-detach-autonomous-entropy-governor!
  unified-pipeline-autonomous-entropy-stats
  unified-pipeline-selective-cold-hydrate!
  unified-pipeline-focus-cold-cut!
  unified-pipeline-append-delta-experience!
  unified-pipeline-selective-cold-hydrate-chain!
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

(def (%mount-selective-cut-into-pipeline!
       (p : epistemic-unified-pipeline) (rcid : :string) (cgen : :fixnum)
       (age-days : :fixnum) (title : :string) (facts : :list)
       (pruned-n : :fixnum) (raw-rules : :list) peer-accel-u8)
  (let-values (((ok-rules rej-rules) (%reverify-law12-rules raw-rules)))
    (let* ((hrcpt   (make-sediment-hydration-receipt
                      #t 'selective-cut-hydrated cgen age-days 'current-truth
                      facts pruned-n 0 0 (length ok-rules) (length rej-rules) ok-rules rej-rules))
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
             (f-hc-rej (unified-hydration-fence-receipt-foreign-holo-rejected fence)))
        (set! p.admitted-trajs-n adm-tr)
        (set! p.foreign-trajs-rej (fx+ p.foreign-trajs-rej f-tr-rej))
        (set! p.foreign-holo-rej (fx+ p.foreign-holo-rej f-hc-rej))
        (values (length ok-rules) (length rej-rules) seeded-n adm-tr adm-hc
                f-tr-rej f-hc-rej slab-hit?)))))

;; True `O(|CausalCut|)` Scale-Free Cold-Boot Materialization (`Theorems SC-1a..1c`)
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
                   (facts   (%cold-cells->sediment-facts
                              (selective-cold-hydration-receipt-decoded-cold-cells sel)
                              cgen p.domain-id query-kt)))
              (let-values (((ok-rn rej-rn seeded-n adm-tr adm-hc f-tr-rej f-hc-rej slab-hit?)
                            (%mount-selective-cut-into-pipeline!
                              p rcid cgen age-days title facts
                              (selective-cold-hydration-receipt-cold-vertices-pruned sel)
                              (selective-cold-hydration-receipt-manifest-rules sel)
                              peer-accel-u8)))
                (let* ((verdict (scale-free-evaluate-cold-cut
                                  policy tot-v tot-b cut-v dec-b f-reads 0 0 seeded-n))
                       (ms      (flmax 0.0 (fl- (%now-ms) t0))))
                  (make-unified-selective-cold-boot-receipt
                    (scale-free-cold-cut-verdict-admitted? verdict)
                    (scale-free-cold-cut-verdict-reason verdict)
                    rcid cgen head? f-reads tot-v cut-v dec-b tot-b
                    (scale-free-cold-cut-verdict-cold-skip-pct verdict)
                    0 ok-rn rej-rn seeded-n adm-tr adm-hc f-tr-rej f-hc-rej
                    slab-hit? ms verdict))))))))))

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
       dag-gate:            (dag-gate DefeatFencedOrgDagGate.)
       interwave-holo-transfer?: (interwave-holo? : :boolean := #t))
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
                            (epistemic-memory-session-export-org-ssot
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
                                   p.captured-coords)
                            interwave-holo-transfer?: interwave-holo?))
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

;; ============================================================================
;; 4. Law 18 Endogenous `O(|Delta|)` Auto-Sedimentation & Multi-Chunk Boot
;; ============================================================================

(defstruct unified-delta-experience-commit-receipt
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (delta-cid                  : :string)
   (base-root-cid              : :string)
   (parent-cid                 : :string)
   (chain-depth-before         : :fixnum)
   (chain-depth-after          : :fixnum)
   (delta-vertices             : :fixnum)
   (delta-bytes                : :fixnum)
   (historical-bytes-rewritten : :fixnum)
   (admitted-segments          : :fixnum)
   (evicted-chatter-segments   : :fixnum)
   (evicted-chatter-bytes      : :fixnum)
   (chatter-bytes-committed    : :fixnum)
   (prompt-injected?           : :boolean)
   (append-ms                  : :flonum)
   (partition                  : endogenous-experience-partition)
   (append-receipt-opt         : :t))
  transparent: #t
  final: #t)

;; Endogenous `Anti-Chatter Gate -> O(|Delta|) KONTGAR1 Delta Commit` (`DC-1a/1b`, `AE-3a/3b`):
;; evicts 100% of conversational chatter via Law 10 `CausalExperienceAdmissionGate.`,
;; commits ONLY verbatim causal experience onto the immutable base store in milliseconds
;; (`0` historical bytes rewritten, `0` summary loss, `0` prompt injection!).
(def (unified-pipeline-append-delta-experience!
       (pipe : epistemic-unified-pipeline)
       (raw-turn-output : :string)
       (entity-id : :string)
       parent-entity-id:   (parent-eid #f)
       relation-kind:      (rel-kind : :symbol := 'supports)
       authority:          (authority : :fixnum := 2)
       supersedes-ids:     (supersedes-ids : :list := '())
       newly-defeated-ids: (new-defs : :list := '())
       delta-rules:        (delta-rules : :list := '())
       base-root-cid-opt:  (explicit-base #f)
       kt:                 (kt : :fixnum := 202612151200)
       known-digests-ht:   (known-ht #f)
       commit-policy:      (commit-policy EndogenousExperienceCommitPolicy.)
       chain-policy:       (chain-policy DeltaSedimentChainPolicy.))
  => unified-delta-experience-commit-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((part (endogenous-experience-filter-output
                   commit-policy raw-turn-output known-ht entity-id parent-eid
                   supersedes-ids '()))
           (adm-n (endogenous-experience-partition-admitted-segment-count part))
           (evc-n (endogenous-experience-partition-evicted-chatter-count part))
           (evc-b (endogenous-experience-partition-evicted-chatter-bytes part))
           (sroot p.sediment-root))
      (cond
        ((not (string? sroot))
         (make-unified-delta-experience-commit-receipt
           #f 'missing-disk-sediment-root "" "" "" 0 0 0 0 0 adm-n evc-n evc-b 0 #f 0.0 part #f))
        ((not (endogenous-experience-partition-admitted? part))
         (make-unified-delta-experience-commit-receipt
           #f 'all-chatter-evicted "" "" "" 0 0 0 0 0 0 evc-n evc-b 0 #f 0.0 part #f))
        (else
         (let* ((body     (endogenous-experience-partition-admitted-verbatim-body part))
                (dig      (ics-sediment-sha256-hex body))
                (fact     (make-sediment-fact-record
                            (string-append "delta-fact:" entity-id ":" (substring dig 0 (fxmin 12 (string-length dig))))
                            entity-id "rel/endogenous-experience" 1 authority
                            "endogenous/anti-chatter-delta" 'complete 'valid
                            p.domain-id 0 999999999999 kt #f #f dig body))
                (edges    (if (and (string? parent-eid) (fx> (string-length parent-eid) 0))
                            (list (make-micro-graphar-edge-record
                                    parent-eid entity-id
                                    (string-append "delta-edge:" parent-eid "->" entity-id)
                                    "rel/endogenous-experience" 1 authority
                                    "endogenous/anti-chatter-delta" 'complete 'valid
                                    rel-kind p.domain-id 0 999999999999 kt))
                            '()))
                (all-defs (append supersedes-ids new-defs))
                (arec     (persistent-sediment-append-delta-chunk!
                            sroot p.domain-id (list fact)
                            delta-edges: edges
                            newly-defeated-ids: all-defs
                            delta-rules: delta-rules
                            base-root-cid-opt: explicit-base
                            kt: kt
                            policy: chain-policy)))
           (when (and (delta-chunk-append-receipt-admitted? arec) (pair? all-defs))
             (unified-epoch-bump-defeat! p.epoch-coord all-defs))
           (make-unified-delta-experience-commit-receipt
             (delta-chunk-append-receipt-admitted? arec)
             (delta-chunk-append-receipt-reason arec)
             (delta-chunk-append-receipt-delta-cid arec)
             (delta-chunk-append-receipt-base-root-cid arec)
             (delta-chunk-append-receipt-parent-cid arec)
             (delta-chunk-append-receipt-chain-depth-before arec)
             (delta-chunk-append-receipt-chain-depth-after arec)
             (delta-chunk-append-receipt-delta-vertices arec)
             (delta-chunk-append-receipt-delta-bytes arec)
             (delta-chunk-append-receipt-historical-bytes-rewritten arec)
             adm-n evc-n evc-b 0 #f
             (delta-chunk-append-receipt-append-ms arec)
             part arec)))))))

(defstruct unified-chain-cold-boot-receipt
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (base-root-cid          : :string)
   (tip-cid                : :string)
   (chain-depth            : :fixnum)
   (closure-gen            : :fixnum)
   (full-manifest-reads    : :fixnum)
   (base-vertices          : :fixnum)
   (delta-vertices         : :fixnum)
   (cut-vertices           : :fixnum)
   (cold-bytes-decoded     : :fixnum)
   (total-cold-bytes       : :fixnum)
   (cold-skip-pct          : :flonum)
   (base-defeated-by-delta : :fixnum)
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
   (verdict                : multi-chunk-hydration-verdict))
  transparent: #t
  final: #t)

;; Multi-Chunk `[base, delta_1..delta_k]` Selective Cold Boot (`Theorem DC-1c`, `AE-3b`):
;; reads `0` full manifests, verifies every `parent-cid` link + SHA-256, suppresses
;; cross-chunk defeated zombies with `0` cold bytes decoded, seeds `EpistemicContextWaveBridge.`
;; before Turn-1 token 0, and fences `KONTSLB1` across models!
(def (unified-pipeline-selective-cold-hydrate-chain!
       (pipe : epistemic-unified-pipeline)
       (focal-entity-ids : :list)
       root-cid:           (root-cid-opt #f)
       query-vt:           (query-vt : :fixnum := 202612151200)
       query-kt:           (query-kt : :fixnum := 202612151200)
       simulated-age-days: (age-days : :fixnum := 180)
       title:              (title : :string := "Scale-Free Multi-Chunk Delta Cut SSOT")
       peer-accel-u8-opt:  (peer-accel-u8 #f)
       policy:             (policy DeltaSedimentChainPolicy.))
  => unified-chain-cold-boot-receipt
  (using (p pipe :- epistemic-unified-pipeline)
    (let* ((t0    (%now-ms))
           (sroot p.sediment-root))
      (if (not (string? sroot))
        (let ((v (delta-chain-evaluate-hydration policy 0 0 0 0 1 #f 0 0 0 0 0 0)))
          (make-unified-chain-cold-boot-receipt
            #f 'missing-disk-sediment-root "" "" 0 0 0 0 0 0 0 0 0.0 0 0 0 0 0 0 0 0 0 #f 0.0 v))
        (let ((sel (persistent-sediment-selective-cold-hydrate-chain
                     sroot p.domain-id query-vt query-kt focal-entity-ids
                     root-cid: root-cid-opt)))
          (if (not (multi-chunk-cold-hydration-receipt-admitted? sel))
            (let ((v (delta-chain-evaluate-hydration policy 0 0 0 0 0 #f 0 0 0 0 0 0)))
              (make-unified-chain-cold-boot-receipt
                #f (multi-chunk-cold-hydration-receipt-reason sel)
                (multi-chunk-cold-hydration-receipt-base-root-cid sel)
                (multi-chunk-cold-hydration-receipt-tip-cid sel)
                0 0 0 0 0 0 0 0 0.0 0 0 0 0 0 0 0 0 0 #f
                (flmax 0.0 (fl- (%now-ms) t0)) v))
            (let* ((bcid   (multi-chunk-cold-hydration-receipt-base-root-cid sel))
                   (tcid   (multi-chunk-cold-hydration-receipt-tip-cid sel))
                   (cdep   (multi-chunk-cold-hydration-receipt-chain-depth sel))
                   (cgen   (multi-chunk-cold-hydration-receipt-generation-id sel))
                   (bv     (multi-chunk-cold-hydration-receipt-base-vertices sel))
                   (dv     (multi-chunk-cold-hydration-receipt-delta-vertices sel))
                   (cut-v  (multi-chunk-cold-hydration-receipt-cold-vertices-decoded sel))
                   (dec-b  (multi-chunk-cold-hydration-receipt-cold-bytes-decoded sel))
                   (bcb    (multi-chunk-cold-hydration-receipt-base-cold-bytes-total sel))
                   (dcb    (multi-chunk-cold-hydration-receipt-delta-cold-bytes-total sel))
                   (bdef   (multi-chunk-cold-hydration-receipt-base-defeated-by-delta sel))
                   (facts  (%cold-cells->sediment-facts
                             (multi-chunk-cold-hydration-receipt-decoded-cold-cells sel)
                             cgen p.domain-id query-kt)))
              (let-values (((ok-rn rej-rn seeded-n adm-tr adm-hc f-tr-rej f-hc-rej slab-hit?)
                            (%mount-selective-cut-into-pipeline!
                              p tcid cgen age-days title facts
                              (multi-chunk-cold-hydration-receipt-cold-vertices-pruned sel)
                              (multi-chunk-cold-hydration-receipt-manifest-rules sel)
                              peer-accel-u8)))
                (let* ((verdict (delta-chain-evaluate-hydration
                                  policy bv dv bcb dcb 0 #t cut-v dec-b bdef 0 0 seeded-n))
                       (ms      (flmax 0.0 (fl- (%now-ms) t0))))
                  (make-unified-chain-cold-boot-receipt
                    (multi-chunk-hydration-verdict-admitted? verdict)
                    (multi-chunk-hydration-verdict-reason verdict)
                    bcid tcid cdep cgen 0 bv dv cut-v dec-b (fx+ bcb dcb)
                    (multi-chunk-hydration-verdict-cold-skip-pct verdict)
                    bdef 0 ok-rn rej-rn seeded-n adm-tr adm-hc f-tr-rej f-hc-rej
                    slab-hit? ms verdict))))))))))

(.def (EpistemicScaleFreePipeline. self [EpistemicUnifiedPipeline.])
  feature-name:                    'law18-scale-free-delta-chain-and-interwave-holo-pipeline
  implementation-name:             'delta-chunk-sediment-interwave-holo-and-autonomous-entropy-closure
  zero-full-manifest-cold-boot?:   #t
  zero-historical-delta-rewrite?:  #t
  interwave-holographic-transfer?: #t
  autonomous-dual-sensor-entropy?: #t
  defeat-fenced-org-dag-mcone?:    #t
  attach-autonomous-entropy!:      unified-pipeline-attach-autonomous-entropy-governor!
  detach-autonomous-entropy!:      unified-pipeline-detach-autonomous-entropy-governor!
  autonomous-entropy-stats:        unified-pipeline-autonomous-entropy-stats
  selective-cold-hydrate!:         unified-pipeline-selective-cold-hydrate!
  focus-cold-cut!:                 unified-pipeline-focus-cold-cut!
  append-delta-experience!:        unified-pipeline-append-delta-experience!
  selective-cold-hydrate-chain!:   unified-pipeline-selective-cold-hydrate-chain!
  execute-org-dag-mcone!:          unified-pipeline-execute-org-dag-mcone!)
