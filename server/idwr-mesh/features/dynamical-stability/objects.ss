;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: DynamicalStability (`ADS-1..ADS-9`)
;;; Thin server-plane composition binding `Runtime.DynamicalStability` into
;;; `Server.IdwrMesh` (`mesh-gateway`, `plas-stream-decode`, `worker-process`).
;;; Zero duplicated algorithms; zero `std/` domain leakage.

(import (only-in :clan/poo/object .def .o object?)
        :tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/novelty-conservation/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/wavefront-bridge/objects)

(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'dynamical-stability)
      (owner-module := 'idwr-mesh)
      (requirement-id := "ADS-1..9")
      (summary := "Opt-in phase-space dynamical stability, causal SSE egress frontier, anti-loop speculative veto, and open-world N-stratum novelty conservation for IDWR Mesh serving")
      (budget-prototype := DynamicStabilityBudget.)
      (wavefront-bridge := WavefrontBridgeExports)
      (novelty-policy := StratifiedNoveltyPolicy.)
      (anti-loop-drafter := AntiLoopSuffixDrafter.)
      (create-bridge := create-stability-wavefront-bridge)
      (sync-config-desc! := stability-bridge-sync-config-desc!)
      (advance-egress! := stability-bridge-advance-egress!)
      (step-wave! := stability-bridge-step-wave!)
      (detect-periodic-tail? := detect-periodic-token-tail?)
      (stats := stability-bridge-stats)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (dynamical-stability := FeatureExports)))
