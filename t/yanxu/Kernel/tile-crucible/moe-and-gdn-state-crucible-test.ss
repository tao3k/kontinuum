;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & Property-Based Verification Suite for Sparse-Routed MoE & Stateful
;;; Copy-on-Write (CoW) `RecurrentGdnTileOp.` Crucibles
;;; (`t/yanxu/Kernel/tile-crucible/moe-and-gdn-state-crucible-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call .mix .cc)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/kernel/tile-crucible/objects
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap)

(export moe-and-gdn-state-crucible-test)

(def moe-and-gdn-state-crucible-test
  (test-suite "Sparse-Routed MoE & Recurrent GDN CoW State-Evolution Crucibles"

    (test-case "1. FusedSparseMoeGateUpCrucible.: warm-uma idx-map residency edge, 5-backend bijection & MSL staging"
      (reset-tile-invariant-l1-cache!)
      (let* ((cands (.call FusedSparseMoeGateUpCrucible. .candidates))
             (rep   (.call FusedSparseMoeGateUpCrucible. .run!)))
        (check (element? TileCrucibleReportContract rep) => #t)
        (check (.@ rep admitted?) => #t)
        (check (.@ rep all-invariants-ok?) => #t)
        (check (fx> (.@ rep candidate-count) 0) => #t)
        (check (pair? (.@ rep pareto-winners)) => #t)
        ;; Verify SparseIndexGatherPrologue candidates carry warm-uma idx-map with explicit EMMU migration
        (let ((sparse-ops (filter (lambda (op) (eq? (.@ op prologue-id) 'sparse-index-gather)) cands)))
          (check (pair? sparse-ops) => #t)
          (for-each
            (lambda (op)
              (let ((tier-bytes (tile-op-slot-bytes-by-tier op))
                    (msl        (stage-tile-op-metal-msl op)))
                (check (fx> (cdr (assq 'warm-uma tier-bytes)) 0) => #t)
                (check (verify-multi-tier-residency-edges? op) => #t)
                (check (string? msl) => #t)
                (check (fx> (string-length msl) 64) => #t)))
            sparse-ops))))

    (test-case "2. FusedMoeMegaPrefillCrucible.: BM=64 PairedKMegaMatrixOp sweep & Pareto self-crystallization"
      (reset-tile-invariant-l1-cache!)
      (let* ((rep      (.call FusedMoeMegaPrefillCrucible. .run!))
             (artifact (crystallize-crucible-pareto-module FusedMoeMegaPrefillCrucible. rep)))
        (check (element? TileCrucibleReportContract rep) => #t)
        (check (.@ rep admitted?) => #t)
        (check (.@ rep all-invariants-ok?) => #t)
        (check (element? CrystallizedModuleArtifactContract artifact) => #t)
        (check (fx> (.@ artifact unique-op-count) 0) => #t)
        ;; Round-trip every crystallized MoE mega-prefill JSON spec via dsl/tile-op-spec-v1
        (for-each
          (lambda (ent)
            (let ((syn (synthesize-tile-op-from-json
                         (.@ ent dsl-spec-json)
                         (crucible-hardware-from-machine 'macos-apple-pro))))
              (check (.@ syn admitted?) => #t)
              (check (.@ syn content-key) => (.@ ent content-key))))
          (.@ artifact entries))))

    (test-case "3. RecurrentGdnCowStateCrucible.: #xA5 CoW canary, 2-branch 0-ULP fork/rollback & fusion guard"
      (reset-tile-invariant-l1-cache!)
      (let* ((hw    (crucible-hardware-from-machine 'macos-apple-pro))
             (cands (.call RecurrentGdnCowStateCrucible. .candidates))
             (rep   (.call RecurrentGdnCowStateCrucible. .run!)))
        (check (element? TileCrucibleReportContract rep) => #t)
        (check (.@ rep admitted?) => #t)
        (check (.@ rep all-invariants-ok?) => #t)
        (check (pair? (.@ rep pareto-winners)) => #t)
        ;; Every GDN candidate carries a non-exclusive cow-state recurrent-state slot and forbids stateful-into-stateful fusion
        (for-each
          (lambda (op)
            (let ((st-slots (tile-op-state-slots op)))
              (check (fx= (length st-slots) 1) => #t)
              (check (verify-cow-state-evolution-invariants? op hw) => #t)
              (check (op-fusion-admissible? op op hw) => #f)
              (check (fuse-op-pair op op) => #f)))
          cands)
        ;; Round-trip crystallized GDN CoW winners (including overrides bn=128, bk=128, warps=4)
        (let ((artifact (crystallize-crucible-pareto-module RecurrentGdnCowStateCrucible. rep)))
          (check (element? CrystallizedModuleArtifactContract artifact) => #t)
          (for-each
            (lambda (ent)
              (let ((syn (synthesize-tile-op-from-json (.@ ent dsl-spec-json) hw)))
                (check (.@ syn admitted?) => #t)
                (check (.@ syn content-key) => (.@ ent content-key))))
            (.@ artifact entries)))))

    (test-case "4. End-to-end MoE + GDN CoW turn-quiescent platform adaptation without mid-turn tears"
      (let* ((coord   (make-quiescent-catalog-coordinator
                        initial-machine:       AppleSiliconProMachine.
                        publish-process-wide?: #f))
             (mock    (make-deterministic-mock-tape-actuator))
             (pinned  (quiescent-coord-open-turn! coord))
             (moe-hs  (run-and-hotswap-crucible-platform!
                        coord FusedSparseMoeGateUpCrucible.
                        actuator:     mock
                        warmup-iters: 0
                        timed-iters:  1)))
        (check (.@ moe-hs admitted?) => #t)
        (check (.@ moe-hs outcome) => 'staged-for-quiescent-boundary)
        (check (eq? (quiescent-coord-active-machine coord) (.@ pinned machine-profile)) => #t)
        (quiescent-coord-close-think! coord)
        (let ((after-moe (quiescent-coord-close-turn! coord)))
          (check (fx> (.@ after-moe epoch-id) (.@ pinned epoch-id)) => #t)
          ;; Follow immediately with quiescent RecurrentGdnCowStateCrucible adaptation
          (let ((gdn-hs (run-and-hotswap-crucible-platform!
                          coord RecurrentGdnCowStateCrucible.
                          actuator:     mock
                          warmup-iters: 0
                          timed-iters:  1)))
            (check (.@ gdn-hs admitted?) => #t)
            (check (.@ gdn-hs outcome) => 'committed-quiescent)
            (let ((tel (quiescent-coord-telemetry coord)))
              (check (.@ tel weight-reloads) => 0)
              (check (.@ tel torn-reads) => 0)
              (check (.@ tel fence-safe?) => #t))))))))
