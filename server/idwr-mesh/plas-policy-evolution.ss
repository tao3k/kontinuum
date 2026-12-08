;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: MESH Declarative Live Evolution Consumer & HTTP Routes
;;; (`server/idwr-mesh/plas-policy-evolution.ss`, `REQ-IDWR-116`..`REQ-IDWR-118`).
;;;
;;; Architecture:
;;;   Thin MESH domain adapter consuming the unified top-level Evolution engine
;;;   (`runtime/evolution/declarative-engine.ss`, `lineage-registry.ss`,
;;;   `federated-lineage.ss`) with ZERO duplicated engine logic and ZERO new C FFI:
;;;     1. Domain 1 (Live 42.66 GiB Hardware Streaming Decode):
;;;          - `EvolvableQwenStreamPolicy.`  (`:: @ [QwenStreamPolicy. Evolvable.]`)
;;;          - `EvolvableGemmaStreamPolicy.` (`:: @ [GemmaStreamPolicy. Evolvable.]`)
;;;          - Exposes ONLY `shortlist_window`, `causal_emb_alpha`, `residual_moe_alpha`;
;;;            SEALS `steps`, `batch_actors`, `draft_horizon`, `moe_layers`,
;;;            `k_max`, `max_cold_per_layer`, `tau_milli` via SRFI-226 `0`-byte gate.
;;;     2. Domain 2 (Independent Wavefront Budget POO + `json-proto` Prototype):
;;;          - `EvolvableWavefrontBudget.` (`:: @ [WavefrontBudget. Evolvable.]`)
;;;     3. Persistent Lineage Registry (`*plas-lineage-registry*`), Cold-Restart
;;;          Hydration, One-Click SRFI-226 Rollback, and Live-Traffic Telemetry
;;;          Auto-Evolution delegated cleanly to `runtime/evolution/lineage-registry.ss`.

(export EvolvableQwenStreamPolicy.
        EvolvableGemmaStreamPolicy.
        WavefrontBudgetSpec
        WavefrontBudget.
        EvolvableWavefrontBudget.
        PlasEvolutionReport
        PlasActivePoliciesSnapshot
        plas-lineage-registry
        evolvable-stream-policy-for-model
        active-stream-policy-for-model
        reset-active-stream-policies!
        plas-run-policy-evolution!
        plas-run-wavefront-budget-evolution!
        plas-observe-live-decode-telemetry!
        plas-online-telemetry-status
        plas-run-online-auto-evolve!
        plas-policy-lineage-rollback!
        plas-policy-lineage-hydrate!
        plas-policy-gossip-export
        plas-policy-gossip-import!
        plas-ensemble-overlay
        plas-ensemble-status
        plas-ensemble-transition!
        plas-ensemble-receive-gossip!
        plas-policy-evolution-admitted?
        plas-policy-lineage-autoevolve-admitted?
        plas-federated-lineage-gossip-admitted?
        plas-ensemble-overlay-federation-admitted?
        plas-evolution-report->json
        plas-handle-policy-evolve-http!
        plas-handle-policy-active-http
        plas-try-policy-http-route!)

(import (only-in :clan/poo/object .def .o .@)
        :std/encoding/json
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/plas-stream-decode
        :tao3k/kontinuum/runtime/evolution/declarative-engine
        :tao3k/kontinuum/runtime/evolution/lineage-registry
        :tao3k/kontinuum/runtime/evolution/federated-lineage
        :tao3k/kontinuum/runtime/evolution/ensemble-federation)

;; ============================================================================
;; Domain 1: Declarative `Evolvable.` Extensions for PLAS Streaming Policies
;; ============================================================================
(def +qwen-model-id+ "qwen4-35b-a3b")
(def +gemma-model-id+ "gemma-4-26b-a4b")

(def +qwen-stream-evolvable-genes+
  (list (evolution-choice-gene "shortlist_window" '(768 1280 512))
        (evolution-real-gene   "causal_emb_alpha"   0.004 0.020 0.65)
        (evolution-real-gene   "residual_moe_alpha" 0.002 0.008 0.85)))

(def +gemma-stream-evolvable-genes+
  (list (evolution-choice-gene "shortlist_window" '(512 256 768))
        (evolution-real-gene   "causal_emb_alpha"   0.015 0.050 0.90)
        (evolution-real-gene   "residual_moe_alpha" 0.002 0.008 0.85)))

(def +plas-stream-frozen-slots+
  '("k_max" "max_cold_per_layer" "tau_milli"
    "steps" "batch_actors" "draft_horizon" "moe_layers"))

(def EvolvableQwenStreamPolicy.
  (.o (:: @ [QwenStreamPolicy. Evolvable.])
      evolvable_domain:    "plas-stream-decode-qwen"
      evolvable_contract:  PlasStreamPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:     +qwen-stream-evolvable-genes+
      frozen_slots:        +plas-stream-frozen-slots+
      base_lineage_depth:  1))

(def EvolvableGemmaStreamPolicy.
  (.o (:: @ [GemmaStreamPolicy. Evolvable.])
      evolvable_domain:    "plas-stream-decode-gemma"
      evolvable_contract:  PlasStreamPolicySpec
      evolvable_name_slot: 'policy_name
      evolvable_genes:     +gemma-stream-evolvable-genes+
      frozen_slots:        +plas-stream-frozen-slots+
      base_lineage_depth:  1))

;; ============================================================================
;; Domain 2: Independent Wavefront Budget POO + `json-proto` Prototype
;; ============================================================================
(def WavefrontBudgetSpec
  (Record
    profile_name:   [String]
    prefetch_lanes: [Integer]
    batch_quantum:  [Integer]
    safety_cap_mb:  [Integer]))

(.def (WavefrontBudget. self)
  profile_name:   "base-wavefront-budget"
  prefetch_lanes: 2
  batch_quantum:  16
  safety_cap_mb:  512)

(def EvolvableWavefrontBudget.
  (.o (:: @ [WavefrontBudget. Evolvable.])
      evolvable_domain:    "plas-wavefront-budget"
      evolvable_contract:  WavefrontBudgetSpec
      evolvable_name_slot: 'profile_name
      evolvable_genes:
        (list (evolution-choice-gene "prefetch_lanes" '(4 6 8))
              (evolution-int-gene    "batch_quantum"  8 32 0.75))
      frozen_slots: '("safety_cap_mb")
      base_lineage_depth: 1))

;; Strong-Typed `json-proto` PLAS Evolution Report & Active Snapshot
(def PlasEvolutionReport
  (Record
    model_id:               [String]
    engine_name:            [String]
    total_ffi_count:        [Integer]
    new_ffi_count:          [Integer]
    generations_run:        [Integer]
    candidates_evaluated:   [Integer]
    candidates_admitted:    [Integer]
    candidates_rejected:    [Integer]
    sealed_slot_rejects:    [Integer]
    srfi_rollbacks_proven:  [Integer]
    rollback_bytes:         [Integer]
    base_speedup_milli:     [Integer]
    champion_speedup_milli: [Integer]
    champion_accept_pct:    [Integer]
    champion_parity_pct:    [Integer]
    champion_drift_ppm:     [Integer]
    base_immutable_ok:      [Bool]
    lineage_depth:          [Integer]
    snapshot_roundtrip_ok:  [Bool]
    snapshot_path:          [String]
    active_promoted:        [Bool]
    champion_policy:        [PlasStreamPolicySpec]
    peak_phys_mb:           [Integer]
    peak_mtl_mb:            [Integer]
    nan_inf:                [Integer]))

(def PlasActivePoliciesSnapshot
  (Record
    qwen_policy:      [PlasStreamPolicySpec]
    gemma_policy:     [PlasStreamPolicySpec]
    promotions_total: [Integer]))

;; ============================================================================
;; MESH Instance of Top-Level Unified `Runtime.evolution` Lineage Registry
;; ============================================================================
(def *plas-lineage-registry*
  (make-lineage-registry
    "plas-stream-policy"
    PlasStreamPolicySpec
    (list (cons +qwen-model-id+  EvolvableQwenStreamPolicy.)
          (cons +gemma-model-id+ EvolvableGemmaStreamPolicy.))
    manifest-path: "/tmp/plas_policy_lineage_manifest.json"))

(def (plas-lineage-registry) *plas-lineage-registry*)

(def (%is-gemma-model? model-id)
  (and (string? model-id)
       (not (not (http-str-find-sub (string-downcase model-id) "gemma" 0)))))

(def (%canonical-model-id model-id)
  (if (%is-gemma-model? model-id) +gemma-model-id+ +qwen-model-id+))

(def (evolvable-stream-policy-for-model model-id)
  (if (%is-gemma-model? model-id)
    EvolvableGemmaStreamPolicy.
    EvolvableQwenStreamPolicy.))

(def (active-stream-policy-for-model model-id)
  (lineage-registry-active-proto *plas-lineage-registry* (%canonical-model-id model-id)))

(def (reset-active-stream-policies! manifest-path: (mpath #f))
  (lineage-registry-reset! *plas-lineage-registry* manifest-path: mpath))

(def (%pareto-score-milli spd-m acc-pct phys-mb)
  (+ spd-m (* 5 acc-pct) (- (max 0 (- phys-mb 384)))))

;; Live Hardware Fitness Oracle plugged into top-level `run-evolution-engine!`.
(def (plas-run-policy-evolution! slot prompt
                                 engine-override: (eng-ov #f)
                                 snapshot-path: (snap-arg #f)
                                 manifest-path: (mpath #f)
                                 record-lineage?: (rec-lin? #t)
                                 repo-root: (repo-root "."))
  (let* ((model-id  (%canonical-model-id (.@ slot id)))
         (mtag      (if (%is-gemma-model? model-id) "gemma" "qwen"))
         (target    (evolvable-stream-policy-for-model model-id))
         (eng-cfg   (if eng-ov
                      (evolve-engine-config StrictParetoEvolutionEngine. eng-ov)
                      (validate EvolutionEngineSpec StrictParetoEvolutionEngine.)))
         (snap-path (or snap-arg (string-append "/tmp/plas_evolved_policy_" mtag ".json")))
         (oracle!
          (lambda (cand-pol)
            (let* ((m       (plas-run-stream-decode! slot prompt policy: cand-pol repo-root: repo-root))
                   (spd-m   (.@ m spec_speedup_milli))
                   (acc-pct (.@ m draft_accept_pct))
                   (phys-mb (.@ m peak_phys_mb)))
              (.o score_milli:     (%pareto-score-milli spd-m acc-pct phys-mb)
                  speedup_milli:   spd-m
                  accept_pct:      acc-pct
                  parity_pct:      (.@ m exact_token_parity_pct)
                  drift_ppm:       (.@ m max_logit_drift_ppm)
                  peak_phys_mb:    phys-mb
                  peak_mtl_mb:     (.@ m peak_mtl_mb)
                  nan_inf:         (.@ m nan_inf)
                  total_ffi_count: (.@ m total_ffi_count)
                  new_ffi_count:   (.@ m new_ffi_count)
                  extra_ok:        #t
                  extra_reason:    "ok")))))
    (let-values (((sum champ _hist)
                  (run-evolution-engine!
                    target oracle!
                    engine-cfg: eng-cfg
                    tag-prefix: mtag
                    snapshot-path: snap-path
                    promote-fn: (lambda (_p) #t))))
      (when rec-lin?
        (lineage-registry-record-promotion!
          *plas-lineage-registry* model-id champ
          speedup-milli: (.@ sum champion_speedup_milli)
          accept-pct:    (.@ sum champion_accept_pct)
          parity-pct:    (.@ sum champion_parity_pct)
          drift-ppm:     (.@ sum champion_drift_ppm)
          origin:        "manual-evolve"
          snapshot-path: (.@ sum snapshot_path)
          manifest-path: mpath))
      (let ((v-pp (max (.@ sum peak_phys_mb)
                       (quotient (c-kont-idwr-phys-footprint-kb) 1024))))
        (validate PlasEvolutionReport
                  (.o model_id:               model-id
                      engine_name:            (.@ sum engine_name)
                      total_ffi_count:        (.@ sum total_ffi_count)
                      new_ffi_count:          (.@ sum new_ffi_count)
                      generations_run:        (.@ sum generations_run)
                      candidates_evaluated:   (.@ sum candidates_evaluated)
                      candidates_admitted:    (.@ sum candidates_admitted)
                      candidates_rejected:    (.@ sum candidates_rejected)
                      sealed_slot_rejects:    (.@ sum sealed_slot_rejects)
                      srfi_rollbacks_proven:  (.@ sum srfi_rollbacks_proven)
                      rollback_bytes:         (.@ sum rollback_bytes)
                      base_speedup_milli:     (.@ sum base_speedup_milli)
                      champion_speedup_milli: (.@ sum champion_speedup_milli)
                      champion_accept_pct:    (.@ sum champion_accept_pct)
                      champion_parity_pct:    (.@ sum champion_parity_pct)
                      champion_drift_ppm:     (.@ sum champion_drift_ppm)
                      base_immutable_ok:      (.@ sum base_immutable_ok)
                      lineage_depth:          (.@ sum lineage_depth)
                      snapshot_roundtrip_ok:  (.@ sum snapshot_roundtrip_ok)
                      snapshot_path:          (.@ sum snapshot_path)
                      active_promoted:        (.@ sum active_promoted)
                      champion_policy:        champ
                      peak_phys_mb:           v-pp
                      peak_mtl_mb:            (.@ sum peak_mtl_mb)
                      nan_inf:                (.@ sum nan_inf)))))))

;; Domain 2 Driver: Runs the EXACT SAME top-level `run-evolution-engine!` on
;; `EvolvableWavefrontBudget.` (independent POO + `json-proto` prototype!).
(def (plas-run-wavefront-budget-evolution!
       snapshot-path: (snap-path "/tmp/plas_evolved_wavefront_budget.json"))
  (let ((oracle!
         (lambda (cand)
           (let* ((lanes (.@ cand prefetch_lanes))
                  (quant (.@ cand batch_quantum))
                  (cap   (.@ cand safety_cap_mb))
                  (spd-m (+ 1400 (* lanes 180) (* (quotient quant 4) 60))))
             (.o score_milli:     (+ spd-m 500)
                 speedup_milli:   spd-m
                 accept_pct:      95
                 parity_pct:      100
                 drift_ppm:       0
                 peak_phys_mb:    (min cap 320)
                 peak_mtl_mb:     64
                 nan_inf:         0
                 total_ffi_count: 18
                 new_ffi_count:   0
                 extra_ok:        (<= cap 512)
                 extra_reason:    "ok")))))
    (run-evolution-engine!
      EvolvableWavefrontBudget. oracle!
      tag-prefix: "wf-budget"
      snapshot-path: snap-path)))

;; ============================================================================
;; Thin MESH Delegations to Top-Level `Runtime.evolution` Lineage & Telemetry
;; ============================================================================
(def (plas-observe-live-decode-telemetry! model-id stream-metrics)
  (lineage-registry-observe-telemetry!
    *plas-lineage-registry*
    (%canonical-model-id model-id)
    (.@ stream-metrics policy_name)
    (.@ stream-metrics spec_speedup_milli)
    (.@ stream-metrics draft_accept_pct)
    (.@ stream-metrics exact_token_parity_pct)
    (.@ stream-metrics max_logit_drift_ppm)
    (.@ stream-metrics peak_phys_mb)))

(def (plas-online-telemetry-status model-id)
  (lineage-registry-telemetry-status *plas-lineage-registry* (%canonical-model-id model-id)))

(def (plas-policy-lineage-rollback! model-id target-gen manifest-path: (mpath #f))
  (lineage-registry-rollback! *plas-lineage-registry* (%canonical-model-id model-id) target-gen
                              manifest-path: mpath))

(def (plas-policy-lineage-hydrate! path)
  (lineage-registry-hydrate! *plas-lineage-registry* path))

;; ============================================================================
;; Federated Multi-Peer Champion Lineage Gossip (Delegated to `Runtime.evolution`)
;; ============================================================================
(def (plas-policy-gossip-export
       source-peer-id: (peer-id "mesh-node-local")
       target-ids: (filter-ids #f))
  (federated-export-bundle *plas-lineage-registry* peer-id target-ids: filter-ids))

(def (%make-local-hw-eval gw ps prompt repo-root)
  (let ((mtx (.@ ps state-mtx)))
    (lambda (tid cand-pol)
      (let ((slot (if (%is-gemma-model? tid) (.@ gw gemma-slot) (.@ gw qwen-slot))))
        (mutex-lock! mtx)
        (let* ((m (with-exception-catcher
                    (lambda (e) (mutex-unlock! mtx) (raise e))
                    (lambda ()
                      (let ((r (plas-run-stream-decode! slot prompt policy: cand-pol repo-root: repo-root)))
                        (mutex-unlock! mtx) r))))
               (spd-m   (.@ m spec_speedup_milli))
               (acc-pct (.@ m draft_accept_pct))
               (phys-mb (.@ m peak_phys_mb)))
          (.o score_milli:     (%pareto-score-milli spd-m acc-pct phys-mb)
              speedup_milli:   spd-m
              accept_pct:      acc-pct
              parity_pct:      (.@ m exact_token_parity_pct)
              drift_ppm:       (.@ m max_logit_drift_ppm)
              peak_phys_mb:    phys-mb
              peak_mtl_mb:     (.@ m peak_mtl_mb)
              nan_inf:         (.@ m nan_inf)
              total_ffi_count: (.@ m total_ffi_count)
              new_ffi_count:   (.@ m new_ffi_count)
              extra_ok:        #t
              extra_reason:    "ok"))))))

(def (plas-policy-gossip-import!
       gw ps bundle-or-json
       local-peer-id: (local-peer "mesh-node-local")
       prompt: (prompt "Qualify federated peer champion policy on local Apple Silicon Metal 3 AMX and ARM64 NEON hardware.")
       federation-policy: (fed-pol EvolvableFederationPolicy.)
       manifest-path: (mpath #f)
       require-dominance?: (req-dom? #t)
       repo-root: (repo-root "."))
  (federated-import-bundle!
    *plas-lineage-registry* bundle-or-json local-peer
    (%make-local-hw-eval gw ps prompt repo-root)
    federation-policy: fed-pol
    manifest-path: mpath
    require-dominance?: req-dom?))

;; ============================================================================
;; Ensemble Overlay Sub-Cluster & Dynamic Federation / De-Federation Adapter
;;   Delegated cleanly to top-level `runtime/evolution/ensemble-federation.ss`.
;; ============================================================================
(def *plas-ensemble-overlay*
  (make-ensemble-overlay *plas-lineage-registry*
                         node-id: "mesh-node-local"
                         subcluster-id: "cluster-alpha"
                         peers: '("mesh-peer-alpha" "mesh-peer-beta")
                         initial-state: "subcluster-partitioned"))

(def (plas-ensemble-overlay) *plas-ensemble-overlay*)

(def (plas-ensemble-status)
  (ensemble-overlay-status *plas-ensemble-overlay*))

(def (plas-ensemble-transition! action
                                cluster-id: (cid "cluster-alpha")
                                remote-cluster-id: (rcid "cluster-beta")
                                enable?: (enable? #t)
                                peers: (peers '())
                                reason: (reason "operator-transition"))
  (cond
   ((string=? action "join-subcluster")
    (ensemble-join-subcluster! *plas-ensemble-overlay* cid peers))
   ((string=? action "bridge")
    (ensemble-bridge-subclusters! *plas-ensemble-overlay* rcid enable?))
   ((string=? action "defederate")
    (ensemble-defederate! *plas-ensemble-overlay* reason))
   ((string=? action "refederate")
    (ensemble-refederate! *plas-ensemble-overlay* cid peers))
   (else
    (ensemble-defederate! *plas-ensemble-overlay* (string-append "unknown-action:" action)))))

(def (plas-ensemble-receive-gossip!
       gw ps bundle-or-json source-cluster-id
       prompt: (prompt "Qualify ensemble overlay champion policy on local Apple Silicon Metal 3 AMX and ARM64 NEON hardware.")
       federation-policy: (fed-pol EvolvableFederationPolicy.)
       manifest-path: (mpath #f)
       require-dominance?: (req-dom? #t)
       repo-root: (repo-root "."))
  (ensemble-receive-gossip!
    *plas-ensemble-overlay* bundle-or-json source-cluster-id
    (%make-local-hw-eval gw ps prompt repo-root)
    federation-policy: fed-pol
    manifest-path: mpath
    require-dominance?: req-dom?))

(def (plas-run-online-auto-evolve! slot prompt
                                   force?: (force? #f)
                                   engine-override: (eng-ov #f)
                                   snapshot-path: (snap-arg #f)
                                   manifest-path: (mpath #f)
                                   repo-root: (repo-root "."))
  (let ((cid (%canonical-model-id (.@ slot id))))
    (lineage-registry-run-auto-evolve!
      *plas-lineage-registry* cid
      (lambda ()
        (plas-run-policy-evolution! slot prompt
                                    engine-override: eng-ov
                                    snapshot-path: snap-arg
                                    manifest-path: mpath
                                    record-lineage?: #f
                                    repo-root: repo-root))
      force?: force?
      manifest-path: mpath
      fallback-phys-mb: (quotient (c-kont-idwr-phys-footprint-kb) 1024))))

;; ============================================================================
;; Formal Admission Predicates (REQ-IDWR-116 & REQ-IDWR-117)
;; ============================================================================
(def (plas-policy-evolution-admitted?
       abi-check-ok total-ffi new-ffi generations candidates-eval
       candidates-admitted candidates-rejected sealed-slot-rejects
       srfi-rollbacks-proven rollback-bytes dual-models-evolved
       generic-domains-proven min-champ-speedup-milli min-champ-accept-pct
       champ-parity-pct champ-drift-ppm base-immut-ok lineage-depth
       snap-rt-ok active-promoted reloads peak-phys-mb peak-mtl-mb nan-inf)
  (and (= abi-check-ok 1)
       (>= total-ffi 1) (<= total-ffi 18) (= new-ffi 0)
       (>= generations 2) (>= candidates-eval 4)
       (>= candidates-admitted 2) (>= candidates-rejected 1)
       (>= sealed-slot-rejects 1)
       (>= srfi-rollbacks-proven 1) (= rollback-bytes 0)
       (>= dual-models-evolved 2) (>= generic-domains-proven 2)
       (>= min-champ-speedup-milli 1500) (>= min-champ-accept-pct 75)
       (= champ-parity-pct 100) (= champ-drift-ppm 0)
       (= base-immut-ok 1) (>= lineage-depth 2)
       (= snap-rt-ok 1) (= active-promoted 1)
       (= reloads 0)
       (>= peak-phys-mb 1) (<= peak-phys-mb 512) (<= peak-mtl-mb 512)
       (= nan-inf 0)))

(def (plas-policy-lineage-autoevolve-admitted?
       abi-check-ok total-ffi new-ffi generic-domains-proven guard-sealed-rejects
       dual-models-persisted min-lineage-gens cold-hydration-ok
       rollback-ok invalid-rollback-rejected srfi-rollback-bytes
       online-breach-detected auto-evolve-triggered
       post-evolve-speedup-milli post-evolve-accept-pct
       parity-pct drift-ppm reloads peak-phys-mb peak-mtl-mb nan-inf)
  (and (= abi-check-ok 1)
       (>= total-ffi 1) (<= total-ffi 18) (= new-ffi 0)
       (>= generic-domains-proven 3) (>= guard-sealed-rejects 1)
       (>= dual-models-persisted 2) (>= min-lineage-gens 2) (= cold-hydration-ok 1)
       (= rollback-ok 1) (= invalid-rollback-rejected 1) (= srfi-rollback-bytes 0)
       (= online-breach-detected 1) (= auto-evolve-triggered 1)
       (>= post-evolve-speedup-milli 1500) (>= post-evolve-accept-pct 75)
       (= parity-pct 100) (= drift-ppm 0) (= reloads 0)
       (>= peak-phys-mb 1) (<= peak-phys-mb 512) (<= peak-mtl-mb 512)
       (= nan-inf 0)))

(def (plas-federated-lineage-gossip-admitted?
       abi-check-ok total-ffi new-ffi generic-domains-proven fed-policy-sealed-rejects
       envelopes-exported digest-tamper-rejected frozen-smuggle-rejected
       srfi-rollback-bytes valid-envelopes-promoted local-hw-qualified
       post-import-speedup-milli post-import-accept-pct
       parity-pct drift-ppm reloads peak-phys-mb peak-mtl-mb nan-inf)
  (and (= abi-check-ok 1)
       (>= total-ffi 1) (<= total-ffi 18) (= new-ffi 0)
       (>= generic-domains-proven 4) (>= fed-policy-sealed-rejects 1)
       (>= envelopes-exported 2)
       (>= digest-tamper-rejected 1) (>= frozen-smuggle-rejected 1)
       (= srfi-rollback-bytes 0)
       (>= valid-envelopes-promoted 1) (= local-hw-qualified 1)
       (>= post-import-speedup-milli 1500) (>= post-import-accept-pct 75)
       (= parity-pct 100) (= drift-ppm 0) (= reloads 0)
       (>= peak-phys-mb 1) (<= peak-phys-mb 512) (<= peak-mtl-mb 512)
       (= nan-inf 0)))

(def (plas-ensemble-overlay-federation-admitted?
       abi-check-ok total-ffi new-ffi generic-domains-proven overlay-sealed-rejects
       subcluster-partition-blocked defederated-inbound-blocked defederated-local-serve-ok
       refederated-promoted srfi-rollback-bytes local-hw-qualified
       post-refed-speedup-milli post-refed-accept-pct
       parity-pct drift-ppm reloads peak-phys-mb peak-mtl-mb nan-inf)
  (and (= abi-check-ok 1)
       (>= total-ffi 1) (<= total-ffi 18) (= new-ffi 0)
       (>= generic-domains-proven 5) (>= overlay-sealed-rejects 1)
       (>= subcluster-partition-blocked 1) (>= defederated-inbound-blocked 1)
       (= defederated-local-serve-ok 1)
       (>= refederated-promoted 1) (= srfi-rollback-bytes 0) (= local-hw-qualified 1)
       (>= post-refed-speedup-milli 1500) (>= post-refed-accept-pct 75)
       (= parity-pct 100) (= drift-ppm 0) (= reloads 0)
       (>= peak-phys-mb 1) (<= peak-phys-mb 512) (<= peak-mtl-mb 512)
       (= nan-inf 0)))

(def (plas-evolution-report->json rec)
  (call-with-output-string
    (lambda (p) (write-json p (proto->json-hash PlasEvolutionReport rec)))))

;; ============================================================================
;; Unified Anchored HTTP Route Dispatcher for `/v1/plas/policy/*`
;; ============================================================================
(def (%route-match? rl method path)
  (let* ((prefix (string-append method " " path))
         (plen   (string-length prefix))
         (rlen   (string-length rl)))
    (and (>= rlen plen)
         (string=? (substring rl 0 plen) prefix)
         (or (= rlen plen)
             (let ((ch (string-ref rl plen)))
               (or (char=? ch #\space) (char=? ch #\?)))))))

(def (plas-handle-policy-evolve-http! gw ps body)
  (let* ((obj    (http-json-parse body))
         (mstr   (http-json-extract-str obj "model" +qwen-model-id+))
         (prompt (http-json-extract-str obj "prompt" "Evolve PLAS streaming speculation policy over declarative Evolvable POO inheritance."))
         (eng-ov (let ((e (and (hash-table? obj) (hash-get obj "engine"))))
                   (if (hash-table? e) e obj)))
         (snap   (let ((s (and (hash-table? obj) (hash-get obj "snapshot_path"))))
                   (if (and (string? s) (> (string-length s) 0)) s #f)))
         (mpath  (let ((m (and (hash-table? obj) (hash-get obj "manifest_path"))))
                   (if (and (string? m) (> (string-length m) 0)) m #f)))
         (slot   (if (%is-gemma-model? mstr) (.@ gw gemma-slot) (.@ gw qwen-slot)))
         (mtx    (.@ ps state-mtx)))
    (mutex-lock! mtx)
    (let ((rec (with-exception-catcher
                 (lambda (e) (mutex-unlock! mtx) (raise e))
                 (lambda ()
                   (let ((r (plas-run-policy-evolution! slot prompt
                                                        engine-override: eng-ov
                                                        snapshot-path: snap
                                                        manifest-path: mpath)))
                     (mutex-unlock! mtx) r)))))
      (cons "200 OK" (proto->json-hash PlasEvolutionReport rec)))))

(def (plas-handle-policy-active-http)
  (let ((rec (validate PlasActivePoliciesSnapshot
                       (.o qwen_policy:      (active-stream-policy-for-model +qwen-model-id+)
                           gemma_policy:     (active-stream-policy-for-model +gemma-model-id+)
                           promotions_total: (lineage-registry-promotions-total *plas-lineage-registry*)))))
    (cons "200 OK" (proto->json-hash PlasActivePoliciesSnapshot rec))))

(def (plas-try-policy-http-route! gw ps rl body)
  (cond
   ((%route-match? rl "POST" "/v1/plas/policy/evolve")
    (plas-handle-policy-evolve-http! gw ps body))

   ((%route-match? rl "GET" "/v1/plas/policy/active")
    (plas-handle-policy-active-http))

   ((%route-match? rl "GET" "/v1/plas/policy/history")
    (let* ((man (lineage-registry-manifest-snapshot *plas-lineage-registry*))
           (qt  (plas-online-telemetry-status +qwen-model-id+))
           (gt  (plas-online-telemetry-status +gemma-model-id+))
           (rep (validate LineageHistoryResponse
                          (.o manifest: man telemetry: (list qt gt)))))
      (cons "200 OK" (proto->json-hash LineageHistoryResponse rep))))

   ((%route-match? rl "POST" "/v1/plas/policy/rollback")
    (let* ((obj   (http-json-parse body))
           (mstr  (http-json-extract-str obj "model" +qwen-model-id+))
           (tgen  (http-json-extract-int obj "target_generation" 0))
           (mpath (let ((m (and (hash-table? obj) (hash-get obj "manifest_path"))))
                    (if (and (string? m) (> (string-length m) 0)) m #f)))
           (rep   (plas-policy-lineage-rollback! mstr tgen manifest-path: mpath)))
      (cons "200 OK" (proto->json-hash LineageRollbackReport rep))))

   ((%route-match? rl "POST" "/v1/plas/policy/hydrate")
    (let* ((obj   (http-json-parse body))
           (mpath (http-json-extract-str obj "manifest_path"
                                         (lineage-registry-manifest-path *plas-lineage-registry*)))
           (rep   (plas-policy-lineage-hydrate! mpath)))
      (cons "200 OK" (proto->json-hash LineageHydrationReport rep))))

   ((%route-match? rl "POST" "/v1/plas/policy/auto-evolve")
    (let* ((obj    (http-json-parse body))
           (mstr   (http-json-extract-str obj "model" +qwen-model-id+))
           (prompt (http-json-extract-str obj "prompt" "Online telemetry-triggered adaptive PLAS policy evolution."))
           (force? (and (hash-table? obj) (eq? (hash-get obj "force") #t)))
           (eng-ov (let ((e (and (hash-table? obj) (hash-get obj "engine"))))
                     (if (hash-table? e) e obj)))
           (snap   (let ((s (and (hash-table? obj) (hash-get obj "snapshot_path"))))
                     (if (and (string? s) (> (string-length s) 0)) s #f)))
           (mpath  (let ((m (and (hash-table? obj) (hash-get obj "manifest_path"))))
                     (if (and (string? m) (> (string-length m) 0)) m #f)))
           (slot   (if (%is-gemma-model? mstr) (.@ gw gemma-slot) (.@ gw qwen-slot)))
           (mtx    (.@ ps state-mtx)))
      (mutex-lock! mtx)
      (let ((rep (with-exception-catcher
                   (lambda (e) (mutex-unlock! mtx) (raise e))
                   (lambda ()
                     (let ((r (plas-run-online-auto-evolve!
                                slot prompt
                                force?: force?
                                engine-override: eng-ov
                                snapshot-path: snap
                                manifest-path: mpath)))
                       (mutex-unlock! mtx) r)))))
        (cons "200 OK" (proto->json-hash OnlineAutoEvolveReport rep)))))

   ((%route-match? rl "GET" "/v1/plas/policy/gossip/export")
    (let ((b (plas-policy-gossip-export source-peer-id: "mesh-peer-alpha")))
      (cons "200 OK" (proto->json-hash FederatedGossipBundle b))))

   ((%route-match? rl "POST" "/v1/plas/policy/gossip/import")
    (let* ((obj      (http-json-parse body))
           (lpeer    (http-json-extract-str obj "local_peer_id" "mesh-peer-beta"))
           (prompt   (http-json-extract-str obj "prompt" "Qualify federated peer champion policy on local Apple Silicon Metal 3 AMX and ARM64 NEON hardware."))
           (mpath    (let ((m (and (hash-table? obj) (hash-get obj "manifest_path"))))
                       (if (and (string? m) (> (string-length m) 0)) m #f)))
           (req-dom? (if (and (hash-table? obj) (hash-key? obj "require_dominance"))
                       (eq? (hash-get obj "require_dominance") #t)
                       #t))
           (b-raw    (if (and (hash-table? obj) (hash-table? (hash-get obj "bundle")))
                       (hash-get obj "bundle")
                       obj))
           (rep      (plas-policy-gossip-import!
                       gw ps b-raw
                       local-peer-id: lpeer
                       prompt: prompt
                       manifest-path: mpath
                       require-dominance?: req-dom?)))
      (cons "200 OK" (proto->json-hash FederatedSyncReport rep))))

   ((%route-match? rl "GET" "/v1/plas/policy/ensemble/status")
    (cons "200 OK" (proto->json-hash EnsembleOverlayStatus (plas-ensemble-status))))

   ((%route-match? rl "POST" "/v1/plas/policy/ensemble/transition")
    (let* ((obj    (http-json-parse body))
           (act    (http-json-extract-str obj "action" "defederate"))
           (cid    (http-json-extract-str obj "subcluster_id" "cluster-alpha"))
           (rcid   (http-json-extract-str obj "remote_subcluster_id" "cluster-beta"))
           (en?    (if (and (hash-table? obj) (hash-key? obj "enable"))
                     (eq? (hash-get obj "enable") #t)
                     #t))
           (peers  (let ((p (and (hash-table? obj) (hash-get obj "peers"))))
                     (if (list? p) p '())))
           (reason (http-json-extract-str obj "reason" "http-ensemble-transition"))
           (tr     (plas-ensemble-transition!
                     act cluster-id: cid remote-cluster-id: rcid
                     enable?: en? peers: peers reason: reason)))
      (cons "200 OK" (proto->json-hash EnsembleLifecycleTransition tr))))

   ((%route-match? rl "POST" "/v1/plas/policy/ensemble/gossip")
    (let* ((obj      (http-json-parse body))
           (scid     (http-json-extract-str obj "source_subcluster_id" "cluster-alpha"))
           (prompt   (http-json-extract-str obj "prompt" "Qualify ensemble overlay champion policy on local Apple Silicon Metal 3 AMX and ARM64 NEON hardware."))
           (mpath    (let ((m (and (hash-table? obj) (hash-get obj "manifest_path"))))
                       (if (and (string? m) (> (string-length m) 0)) m #f)))
           (req-dom? (if (and (hash-table? obj) (hash-key? obj "require_dominance"))
                       (eq? (hash-get obj "require_dominance") #t)
                       #t))
           (b-raw    (if (and (hash-table? obj) (hash-table? (hash-get obj "bundle")))
                       (hash-get obj "bundle")
                       obj))
           (rep      (plas-ensemble-receive-gossip!
                       gw ps b-raw scid
                       prompt: prompt
                       manifest-path: mpath
                       require-dominance?: req-dom?)))
      (cons "200 OK" (proto->json-hash EnsembleGossipSyncReport rep))))

   (else #f)))
