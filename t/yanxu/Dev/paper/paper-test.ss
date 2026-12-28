;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Verification Suite for the Unified Beyond-Transformer EDVM Paper Evidence Plane
;;; (`t/yanxu/Dev/paper/paper-test.ss`).

(import :std/test
        :clan/poo/object
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/dev/paper/types
        :tao3k/kontinuum/dev/paper/interface)

(export paper-test)

(def (as-list x)
  (if (list? x) x [x]))

(def (paper-exports)
  (.@ (.@ Paper core) exports))

(def paper-test
  (test-suite "Dev.paper Beyond-Transformer EDVM Four-Plane and Live Empirical Evidence"

    (test-case "zero legacy GraphKV mental-model residue remains in Dev.paper or dev/paper directory"
      (def paper (paper-exports))
      (check (element? PaperScopeType paper) => #t)
      (def entries (.@ paper ideas))
      (for-each
        (lambda (item)
          (let ((id-str (symbol->string (.@ item id)))
                (mono   (.@ item monograph)))
            (check (string-contains id-str "graph-kv") => #f)
            (check (string-contains mono "graph-kv") => #f)
            (check (file-exists? mono) => #t)))
        entries)
      (for-each
        (lambda (fname)
          (check (string-prefix? "graph-kv-" fname) => #f))
        (directory-files "dev/paper")))

    (test-case "each Beyond-Transformer EDVM study verifies SysML, Lean, Quint, CBMC, and live implemented crucible"
      (def paper (paper-exports))
      (def entries (.@ paper ideas))
      (def ids (map (lambda (item) (.@ item id)) entries))
      (def expected-studies
        '(edvm-causal-manifold-and-cone-plasticity
          edvm-virtual-memory-and-progressive-bitplanes
          edvm-concept-quotient-and-bellman-spacetime
          edvm-micro-quantum-and-holographic-evolution
          edvm-byzantine-federation-and-shannon-channel))
      (check ids => expected-studies)
      (for-each
        (lambda (id)
          (check ((.@ paper verify-idea) id) => 'implemented)
          (let ((rcpt ((.@ paper run-crucible) id)))
            (check (.@ rcpt id) => id)
            (check (.@ rcpt zero-ulp-parity?) => #t)
            (check (.@ rcpt strict-dominance?) => #t)
            (check (.@ rcpt zero-counter-violations) => 0)
            (check (<= (.@ rcpt conformal-risk-mnats) (.@ rcpt tau-cert-mnats)) => #t)
            (check (.@ rcpt proof-cert-mask) => (.@ rcpt required-cert-mask))))
        expected-studies)
      (check-exception ((.@ paper verify-idea) 'missing-edvm-study) exception?))

    (test-case "public paper report and empirical receipt synthesizer emit complete reproducible artifacts"
      (def paper (paper-exports))
      (def catalog-out ((.@ paper report) ""))
      (def empirical-out ((.@ paper report) "--empirical"))
      (for-each
        (lambda (item)
          (for-each
            (lambda (s)
              (check (and (string-contains catalog-out s) #t) => #t))
            (append
              [(.@ item title) (.@ item monograph) (.@ item source)
               (.@ item claim) (.@ item coverage) (.@ item next)
               (.@ (.@ item sysml) path)]
              (map (lambda (r) (.@ r path)) (as-list (.@ item lean)))
              (map (lambda (r) (.@ r path)) (as-list (.@ item quint)))
              (map (lambda (r) (.@ r path)) (as-list (.@ item cbmc)))))
          (check (and (string-contains empirical-out (symbol->string (.@ item id))) #t) => #t))
        (.@ paper ideas))
      (def ablation ((.@ paper run-shannon-ablation)))
      (check (.@ ablation strict-pareto-chain?) => #t)
      (check (.@ ablation roofline-subsumed-all-3?) => #t)
      (check (.@ ablation envelope-selective-recert-ok?) => #t)
      (check (.@ ablation zero-ulp-spine-all-tiers?) => #t)
      (check (.@ ablation live-neural-cfms-0ulp?) => #t)
      (check (.@ ablation live-split-merkle-0ulp?) => #t)
      (check (.@ ablation live-two-sided-spacetime-ok?) => #t)
      (check (.@ ablation live-heterogeneous-cartridge?) => #t)
      (check (.@ ablation live-jepa-neural-quotient-0ulp?) => #t)
      (check (.@ ablation live-jepa-multi-horizon-ok?) => #t)
      (check (.@ ablation live-jepa-cfms-quotient-ok?) => #t)
      (check (> (.@ ablation live-jepa-quotient-layer-gain) 1.5) => #t)
      (check (> (.@ ablation live-jepa-cem-dram-gain) 100.0) => #t)
      (check (.@ ablation live-conformal-spacetime-ok?) => #t)
      (check (.@ ablation live-actor-nm-mesh-0ulp?) => #t)
      (check (.@ ablation live-duplex-director-ok?) => #t)
      (check (.@ ablation live-self-accelerating-ok?) => #t)
      (check (.@ ablation live-federated-refinement-ok?) => #t)
      (check (.@ ablation live-hjepa-plastic-world-ok?) => #t)
      (check (.@ ablation live-jepa-actor-mesh-0ulp?) => #t)
      (check (.@ ablation live-jepa-spec-cascade-ok?) => #t)
      (check (.@ ablation live-jepa-crystal-federation-ok?) => #t)
      (check (.@ ablation live-speculative-tree-0ulp?) => #t)
      (check (.@ ablation live-weave-router-ok?) => #t)
      (check (.@ ablation live-online-jepa-plasticity-ok?) => #t)
      (check (.@ ablation live-jepa-causal-rollout-ok?) => #t)
      (check (.@ ablation live-jepa-pyramidal-dred-ok?) => #t)
      (check (.@ ablation live-closed-loop-spec-0ulp?) => #t)
      (check (.@ ablation live-weave-jepa-epoch-router-ok?) => #t)
      (check (.@ ablation live-atomic-dred-4store-ok?) => #t)
      (check (.@ ablation live-router-kernel-superwave-ok?) => #t)
      (check (.@ ablation live-weave-epistemic-gateway-ok?) => #t)
      (check (.@ ablation live-hoisted-batch-smp-tree-ok?) => #t)
      (check (> (.@ ablation live-cfms-shannon-gain) 1.0) => #t)
      (check (> (.@ ablation live-split-merkle-wire-gain) 1.0) => #t)
      (check (> (.@ ablation live-conformal-engine-gain) 2.5) => #t)
      (check (>= (.@ ablation live-actor-canonical-gain) 12.0) => #t)
      (check (> (.@ ablation live-duplex-director-gain) 4.0) => #t)
      (check (> (.@ ablation live-self-accelerating-gain) 100.0) => #t)
      (check (> (.@ ablation live-eora-mse-reduction-pct) 5.0) => #t)
      (check (> (.@ ablation live-hjepa-hierarchy-gain) 3.5) => #t)
      (check (> (.@ ablation live-jepa-actor-layer-gain) 2.0) => #t)
      (check (>= (.@ ablation live-jepa-spec-verify-gain) 6.0) => #t)
      (check (> (.@ ablation live-speculative-tree-gain) 2.5) => #t)
      (check (> (.@ ablation live-weave-router-gain) 3.0) => #t)
      (check (> (.@ ablation live-online-jepa-mse-drop-pct) 70.0) => #t)
      (check (>= (.@ ablation live-jepa-causal-rollout-gain) 3.0) => #t)
      (check (> (.@ ablation live-closed-loop-spec-gain) 3.0) => #t)
      (check (> (.@ ablation live-weave-jepa-epoch-gain) 3.0) => #t)
      (check (> (.@ ablation live-closed-loop-mse-drop-pct) 50.0) => #t)
      (check (> (.@ ablation live-router-kernel-superwave-gain) 50.0) => #t)
      (check (> (.@ ablation live-weave-gateway-l0-gain) 100.0) => #t)
      (check (> (.@ ablation live-hoisted-batch-tree-gain) 4.0) => #t)
      (check (> (.@ ablation peak-shannon-coding-gain) 1.0) => #t)
      (check (<= (.@ ablation conformal-risk-mnats) (.@ ablation tau-cert-mnats)) => #t)
      (def ablation-out ((.@ paper report) "--shannon-ablation"))
      (check (and (string-contains ablation-out "SHANNON_FIRST_LAW_PARETO_CHAIN") #t) => #t)
      (check (and (string-contains ablation-out "LIVE_CFMS_NEURAL_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "SPLIT_MERKLE_EMUU_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "TWO_SIDED_NEURAL_SPACETIME_OK") #t) => #t)
      (check (and (string-contains ablation-out "HETEROGENEOUS_CARTRIDGE_0WAVE") #t) => #t)
      (check (and (string-contains ablation-out "CONFORMAL_SPACETIME_ELASTIC_MOE_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "ACTOR_NM_EPISTEMIC_MESH_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_MULTI_HORIZON_CEM_OK") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_CFMS_QUOTIENT_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "HJEPA_CONE_PLASTIC_WORLD_OK") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_ACTOR_NM_QUOTIENT_MESH_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_SPECULATIVE_CASCADE_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_CRYSTAL_FEDERATION_0WAVE") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_CAUSAL_MONOID_ROLLOUT_OK") #t) => #t)
      (check (and (string-contains ablation-out "JEPA_PYRAMIDAL_DRED_MEMORY_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "FULL_DUPLEX_EPISTEMIC_DIRECTOR_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "SELF_ACCELERATING_0WAVE_OK") #t) => #t)
      (check (and (string-contains ablation-out "FEDERATED_ASYNC_EORA_BYZANTINE_OK") #t) => #t)
      (check (and (string-contains ablation-out "ZERO_COPY_SPECULATIVE_TREE_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "STANDALONE_WEAVE_ENDOGENOUS_ROUTER_OK") #t) => #t)
      (check (and (string-contains ablation-out "ONLINE_JEPA_EPISTEMIC_PLASTICITY_OK") #t) => #t)
      (check (and (string-contains ablation-out "CLOSED_LOOP_SPEC_PLASTICITY_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "WEAVE_JEPA_DRED_EPOCH_ROUTER_OK") #t) => #t)
      (check (and (string-contains ablation-out "ATOMIC_FOUR_STORE_DRED_OK") #t) => #t)
      (check (and (string-contains ablation-out "ROUTER_KERNEL_STILE_SUPERWAVE_OK") #t) => #t)
      (check (and (string-contains ablation-out "WEAVE_SERVER_CLOSED_LOOP_GATEWAY_OK") #t) => #t)
      (check (and (string-contains ablation-out "HOISTED_BATCH_SMP_SPEC_TREE_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "UNIFIED_BATCHED_SPEC_TREE_0ULP") #t) => #t)
      (check (and (string-contains ablation-out "DEGENERATE_ROOFLINE_REFUTED") #t) => #t))))
