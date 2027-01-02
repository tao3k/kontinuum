;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +structural-grammar)`.
;;; Exposes the single authoritative `gerbil-parser` grammar catalog registry,
;;; bounded compilation sandbox, two-stage promotion firewall, turn-pinned
;;; immutable snapshot store, persistent `lr-checkpoint` streaming oracle,
;;; 6-guard unified incremental CST R0 verifier, canonical flush sequencer,
;;; `:gerbil-parser`-native `ThoughtGraphAST` public surface, zero-CST
;;; `fold-graph` / `defregion-plan` / actor projector, 60-bit Conformal
;;; `ThoughtGraphAST <-> ASCENT` CEGAR closed-loop bridge, `M-Cone x Super32 x
;;; Ascend DaVinci Ping-Pong UB-Cube` hardware co-scheduler, Cross-Model
;;; `<= 2 KB` Proof-Carrying Certified Lemma Capsule codec, A/B Superblock
;;; `PackStore` + `L0` Warm-Boot engine, Per-Step Epistemic Decode Transducer,
;;; and Epistemic Speculative Draft-Verify (`4B -> 26B`) Batch Scheduler.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "registry.ss"
        "engine.ss"
        "grammar-frontends.ss"
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-mcone-actor.ss"
        "thought-graph-ascend-super32.ss"
        "thought-graph-lemma-capsule.ss"
        "thought-graph-capsule-packstore.ss"
        "thought-graph-decode-hook.ss"
        "thought-graph-speculative-scheduler.ss"
        "thought-graph-frame-batch-driver.ss"
        "thought-graph-byzantine-capsule-mesh.ss"
        "thought-graph-e2e-decode-harness.ss"
        "thought-graph-cxl-rdma-ring.ss"
        "thought-graph-mcone-engine.ss"
        "thought-graph-schema-mcone-compiler.ss"
        "thought-graph-cone-frontends.ss")

(export DecodeStructuralGrammarExports
        EnableDecodeStructuralGrammar)

(def DecodeStructuralGrammarExports
  (.o (feature := 'decode-single-authority-structural-grammar)
      (implementation := 'decode-gerbil-parser-lr-structural-zero-dram-engine)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/interface)
      (grammar-registry := GrammarCatalogRegistry.)
      (lr-engine := LrStructuralZeroDramEngine.)
      (create-registry := create-grammar-catalog-registry)
      (default-registry := default-grammar-catalog-registry)
      (reset-registry! := reset-grammar-catalog-registry!)
      (registry-epoch := grammar-registry-current-epoch)
      (registry-lookup := grammar-registry-lookup)
      (registry-list-ids := grammar-registry-list-ids)
      (registry-stats := grammar-registry-stats)
      (compile-sandboxed := compile-grammar-ir-sandboxed)
      (synthesis-roi-admissible? := grammar-synthesis-roi-admissible?)
      (record-format-observation! := record-grammar-format-observation!)
      (register-synthesized! := register-synthesized-grammar!)
      (register-operator! := register-operator-grammar!)
      (promote-to-r1-hard! := promote-grammar-to-r1-hard!)
      (pin-turn-snapshot := pin-turn-grammar-snapshot)
      (make-bpe-codec := make-closure-bpe-codec-iface)
      (make-asp-marlin-overlay := make-asp-marlin-turn-overlay-iface)
      (verify-bpe-roundtrip := verify-bpe-roundtrip-forced-chain)
      (make-lr-oracle := make-lr-structural-oracle-iface)
      (fork-lr-oracle := lr-structural-oracle-fork)
      (pass0-seeds := lr-structural-oracle-pass0-seeds)
      (verify-six-guard-r0 := verify-six-guard-cst-r0-reuse)
      (compute-flush-plan := compute-canonical-flush-plan)
      (verify-flush-order := verify-canonical-flush-order)
      (registry-telemetry := grammar-catalog-telemetry-snapshot)
      (engine-telemetry := lr-structural-telemetry-snapshot)
      (parser-frontends := GerbilParserR1R0Frontends.)
      (compile-antlr4! := compile-antlr4-r1-grammar!)
      (compile-iso-bnf! := compile-iso-bnf-r1-grammar!)
      (compile-json-schema! := compile-json-schema-r1-grammar!)
      (compile-json-template! := compile-json-template-r1-grammar!)
      (derive-r0-receipt := derive-incremental-r0-cst-receipt)
      (derive-r0-spans := derive-incremental-r0-cst-spans)
      ;; `:gerbil-parser` Native `ThoughtGraphAST` Public Surface
      (thought-graph-language := thought-graph-language)
      (parse-thought-graph := parse-thought-graph)
      (thought-graph-fixtures := thought-graph-fixtures)
      (thought-graph-ast-iso-bnf := +thought-graph-ast-iso-bnf+)
      (thought-graph-unparser-policy := ThoughtGraphUnparserPolicy.)
      (verify-thought-roundtrip! := verify-thought-graph-roundtrip!)
      (parse-thought-holes := parse-thought-graph->holes)
      (render-thought-graph-ast := render-thought-graph-ast-document)
      (thought-graph-projection := ThoughtGraphProjection)
      (thought-graph-projection-digest := +thought-graph-projection-digest+)
      (build-thought-query-context := build-thought-graph-query-context)
      (thought-depends-transitively? := thought-hole-depends-transitively?)
      (select-culprit-descendants := select-thought-culprit-descendants)
      (culprit-cone-query-source := thought-culprit-cone-query-source)
      (compile-thought-graph-ast! := compile-thought-graph-ast-r1-grammar!)
      (partition-thought-mcone-waves := partition-thought-ast-mcone-waves)
      (apply-thought-edit/verified := apply-thought-ast-culprit-edit/verified)
      (repair-thought-culprit-r0 := repair-thought-ast-culprit-r0)
      ;; Zero-CST `fold-graph`, `defregion-plan` & Parser Actor Lane
      (thought-region-plan := thought-graph-region-plan)
      (scan-thought-regions-fast := scan-thought-clause-regions-fast)
      (project-thought-fold-graph := project-thought-artifact->fold-graph)
      (fold-thought-holes := fold-thought-source->holes)
      (spawn-thought-parser-actor := spawn-thought-graph-parser-actor)
      (thought-actor-parse := thought-graph-actor-parse)
      (stop-thought-parser-actor! := stop-thought-graph-parser-actor!)
      ;; 60-Bit Conformal `ThoughtGraphAST <-> ASCENT` Closed-Loop CEGAR Bridge
      (thought-holes->conformal-facts := thought-holes->conformal-facts)
      (fold-thought->conformal-facts := fold-thought-source->conformal-facts)
      (locate-culprit-hole-by-cut := locate-culprit-thought-hole-by-cut)
      (apply-culprit-cone-invalidation! := apply-thought-culprit-cone-invalidation/verified)
      (execute-thought-ascent-cegar! := execute-thought-graph-ascent-cegar-step!)
      ;; Ternary `WY-Fold` Subgoal Condensation, `think-trap` Governor & `L2 -> L0` Gate
      (compute-post-softcap-mu2 := compute-post-softcap-boltzmann-mu2)
      (make-ternary-cut-root := make-thought-ternary-cut-root)
      (snapshot-ternary-cut := snapshot-thought-ternary-cut)
      (step-ternary-cut! := step-thought-ternary-cut!)
      (condense-subgoal-wy-fold! := condense-certified-subgoal-wy-fold!)
      (govern-thought-trap-step! := govern-thought-graph-trap-step!)
      (promote-thought-to-emmu-l0! := promote-certified-thought-to-emmu-l0!)
      ;; Multi-Wave `M-Cone` Supervised Actor Parallel Coarse-to-Fine Engine
      (apply-mcone-wave-edits! := apply-thought-mcone-wave-edits/verified)
      (run-mcone-coarse-to-fine! := run-thought-graph-mcone-coarse-to-fine!)
      (benchmark-mcone-topologies := benchmark-thought-graph-mcone-topologies)
      ;; `M-Cone x Super32 x Ascend DaVinci Ping-Pong UB-Cube` Co-Scheduler
      (audit-super32-antithetic := audit-super32-vs-mean-pool-antithetic)
      (prune-super32-mcone-wave := prune-super32-mcone-wave-union)
      (schedule-mcone-super32-ascend := schedule-mcone-wave-super32-ascend)
      (benchmark-mcone-super32-ascend := benchmark-mcone-super32-ascend-topologies)
      ;; Cross-Model `<= 2 KB` Certified Lemma Capsule Codec & Zero-Re-Reasoning Mount
      (compute-ascent-spec-digest := compute-ascent-spec-digest-u60)
      (export-lemma-capsule := export-certified-thought-lemma-capsule)
      (verify-lemma-capsule-firewall := verify-thought-lemma-capsule-firewall)
      (mount-lemma-capsule-into-target! := mount-certified-lemma-capsule-into-target!)
      (benchmark-lemma-capsule-migration := benchmark-cross-model-lemma-capsule-migration)
      ;; Crash-Atomic A/B Superblock Capsule `PackStore` & `L0` Warm-Boot
      (make-capsule-cache := create-thought-capsule-cache)
      (capsule-cache-put! := thought-capsule-cache-put!)
      (capsule-cache-lookup := thought-capsule-cache-lookup)
      (commit-capsule-packstore! := commit-thought-capsule-packstore!)
      (hydrate-capsule-packstore! := hydrate-thought-capsule-packstore!)
      ;; Per-Step Streaming Epistemic Decode Transducer
      (make-epistemic-transducer := create-epistemic-decode-transducer)
      (transducer-begin-turn! := epistemic-decode-transducer-begin-turn!)
      (transducer-step! := epistemic-decode-transducer-step!)
      ;; Epistemic Speculative Draft-Verify (`4B -> 26B`) Coalesced Batch Scheduler
      (schedule-epistemic-speculative-batch! := schedule-epistemic-speculative-verify-batch!)
      (benchmark-epistemic-speculative-batches := benchmark-epistemic-speculative-batch-regimes)
      ;; 120Hz FrameQuantumBank Preemptive ContinuationBatch, Two-Tier WY/CoW & 5-Lane FWHT Shared Capsule Pool
      (make-two-tier-slab-governor := create-thought-two-tier-slab-governor)
      (two-tier-step-explore! := two-tier-slab-step-explore!)
      (two-tier-fold-or-rewind! := two-tier-slab-fold-or-rewind!)
      (compute-thought-fwht-256 := compute-thought-fwht-signature-256)
      (make-fwht-capsule-pool := create-thought-fwht-shared-capsule-pool)
      (fwht-pool-publish! := fwht-capsule-pool-publish!)
      (fwht-pool-probe! := fwht-capsule-pool-probe!)
      (fwht-pool-record-counterexample! := fwht-capsule-pool-record-counterexample!)
      (fwht-pool-invalidate-cone! := fwht-capsule-pool-invalidate-cone!)
      (make-vsync-epistemic-task := create-vsync-epistemic-slot-task)
      (run-vsync-epistemic-tick! := run-vsync-frame-epistemic-continuation-tick!)
      (benchmark-vsync-continuation-regimes := benchmark-vsync-frame-continuation-regimes)
      ;; Super-Byzantine Cross-Silicon Tier-C Capsule CRDT Mesh
      (make-byzantine-capsule-node := create-byzantine-capsule-mesh-node)
      (begin-capsule-mesh-frame! := begin-capsule-mesh-vsync-frame!)
      (pack-capsule-gossip-envelope := pack-byzantine-capsule-gossip-envelope)
      (reconcile-tier-c-capsule-witness := reconcile-cross-silicon-capsule-witness)
      (admit-gossip-capsule! := admit-gossip-capsule-into-mesh-node!)
      (gossip-sync-capsule-nodes! := gossip-sync-capsule-mesh-nodes!)
      (revoke-capsule-mesh-epoch-cone! := revoke-capsule-mesh-epoch-and-cone!)
      (benchmark-byzantine-capsule-mesh := benchmark-heterogeneous-capsule-mesh-regimes)
      ;; Unified End-to-End `DecodeEngine` (`EpistemicDecodeOrchestrator.`) Harness & 5-Regime Benchmark
      (make-thought-char-bpe-codec := make-thought-graph-char-bpe-codec)
      (make-deterministic-thought-backend := make-deterministic-thought-decode-backend)
      (run-unified-epistemic-turn! := run-unified-epistemic-decode-turn!)
      (execute-e2e-decode-lifecycle! := execute-e2e-decode-cluster-lifecycle!)
      (benchmark-e2e-decode-regimes := benchmark-decode-engine-e2e-regimes)
      ;; Zero-Copy CXL Shared-Memory & RoCEv2 Credit-Gated `376 B` Capsule Descriptor Ring
      (connect-cxl-capsule-ring-pair := connect-cxl-coherent-capsule-ring-pair)
      (connect-rocev2-capsule-ring-pair := connect-rocev2-rdma-capsule-ring-pair)
      (cxl-rdma-expected-phase-bit := cxl-rdma-expected-phase-bit)
      (cxl-rdma-publish-capsule! := cxl-rdma-publish-capsule!)
      (cxl-rdma-inject-corruption! := cxl-rdma-inject-raw-corruption!)
      (cxl-rdma-poll-admit-capsule! := cxl-rdma-poll-admit-capsule!)
      (cxl-rdma-close-quiescent! := cxl-rdma-close-ring-quiescent!)
      (benchmark-cxl-rdma-capsule-rings := benchmark-cxl-rdma-capsule-ring-regimes)
      ;; Zero-Prompt POO/CLOS-MOP Algebraic Schema & Reactive `slot-observation` `M-Cone` Compiler
      (mcone-live-engine := MconeSubgoalEngine.)
      (schema-field-type-base := SchemaFieldType.)
      (schema-field-type-registry := SchemaFieldTypeRegistry.)
      (structural-cone-compiler := StructuralConeCompiler.)
      (json-schema-mcone-compiler := JsonSchemaMconeCompiler.)
      (poo-reactive-schema-compiler := PooReactiveSchemaCompiler.)
      (natural-stream-fork-compiler := NaturalStreamForkCompiler.)
      (tool-call-mcone-compiler := ToolCallMconeCompiler.)
      (antlr4-product-mcone-compiler := Antlr4ProductMconeCompiler.)
      (streaming-natural-fork-compiler := StreamingNaturalForkCompiler.)
      (reactive-stream-fork-observer := ReactiveStreamForkObserver.)
      (cone-compile-spec := cone-compile-spec)
      (cone-assemble-output := cone-assemble-output)
      (cone-execute-request! := cone-execute-request!)
      (execute-streaming-natural-fork! := execute-streaming-natural-fork!)
      (observe-poo-schema-slot-deps := observe-poo-schema-slot-deps)))

(def (EnableDecodeStructuralGrammar (inherited :~ object?))
  (.o (:: self inherited)
      (structural-grammar := DecodeStructuralGrammarExports)))
