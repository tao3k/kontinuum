;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +jacobi-lookahead)`.
;;; Exposes zero-extra-pass disjoint parallel Jacobi lookahead planning,
;;; hardware zero-blit capacity conservation, zero-extra-expert-DRAM MoE
;;; confinement, online break-even ROI gating, and pluggable sub-ms draft
;;; lookahead slots so serving layers invoke DecodeEngine strictly as leaf callers.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "engine.ss"
        "device-driver.ss"
        "suffix-tree-drafter.ss"
        "tree-grammar-driver.ss")

(export DecodeJacobiLookaheadExports
        EnableDecodeJacobiLookahead)

(def DecodeJacobiLookaheadExports
  (.o (feature := 'decode-disjoint-parallel-jacobi-lookahead)
      (implementation := 'decode-zero-extra-pass-jacobi-roi-and-moe-reuse-engine)
      (library := 'tao3k/kontinuum/runtime/decode/features/jacobi-lookahead/interface)
      (jacobi-lookahead-engine := DisjointJacobiLookaheadEngine.)
      (serial-self-draft-dominated? := serial-self-draft-dominated?)
      (tree-beats-baseline? := zero-extra-pass-tree-beats-baseline?)
      (hardware-zero-blit-cap := jacobi-hardware-zero-blit-cap)
      (slot-committable? := jacobi-slot-committable?)
      (apply-disjoint-commit! := apply-disjoint-wave-commit!)
      (verify-plan-invariants := verify-disjoint-plan-invariants)
      (dedup-experts := dedup-expert-ids)
      (confine-lookahead-experts := confine-lookahead-experts-to-verification-union)
      (moe-wave-beats-baseline? := jacobi-moe-wave-beats-baseline?)
      (make-ngram-pool := make-jacobi-ngram-pool-empty)
      (ngram-pool-insert! := jacobi-ngram-pool-insert!)
      (ngram-pool-probe! := jacobi-ngram-pool-probe!)
      (ngram-pool-reset! := jacobi-ngram-pool-reset!)
      (make-sub-ms-slot := make-closure-sub-ms-draft-slot-iface)
      (create-planner := create-jacobi-lookahead-planner)
      (make-planner-iface := make-jacobi-lookahead-planner-iface)
      (plan-disjoint-wave! := jacobi-plan-disjoint-wave!)
      (observe-wave-outcome! := jacobi-observe-wave-outcome!)
      (roi-snapshot := jacobi-planner-roi-snapshot)
      (reset-planner! := jacobi-planner-reset!)
      (attach-sub-ms-slot! := jacobi-planner-attach-sub-ms-slot!)
      (telemetry-snapshot := jacobi-planner-telemetry-snapshot)
      (jacobi-device-driver := JacobiDeviceDriver.)
      (create-device-driver := create-jacobi-device-driver)
      (device-seed-tokens! := jacobi-device-seed-tokens!)
      (device-observe-external! := jacobi-device-observe-external-tokens!)
      (device-draft-v! := jacobi-device-draft-v!)
      (device-exec-wave! := jacobi-device-exec-wave!)
      (device-driver-stats := jacobi-device-driver-stats)
      (jacobi-metal-driver := JacobiMetalDriver.)
      (create-metal-driver := create-jacobi-metal-driver)
      (make-shadow-draft-slot := make-shadow-draft-sub-ms-slot-adapter)
      (metal-seed-tokens! := jacobi-metal-seed-tokens!)
      (metal-observe-external! := jacobi-metal-observe-external-tokens!)
      (metal-draft-v! := jacobi-metal-draft-v!)
      (metal-exec-wave! := jacobi-metal-exec-wave!)
      (metal-driver-stats := jacobi-metal-driver-stats)
      (epistemic-wave-driver := EpistemicWaveDriver.)
      (create-multibranch-pool := create-multi-branch-draft-pool)
      (build-multibranch-tree-v! := jacobi-build-multibranch-tree-v!)
      (create-epistemic-session := create-epistemic-wave-session)
      (pb-seed-tokens! := pb-session-seed-tokens!)
      (pb-attach-grammar! := pb-session-attach-grammar!)
      (pb-try-r0-cst-reuse! := pb-session-try-r0-cst-reuse!)
      (pb-step! := pb-session-step!)
      (pb-flush! := pb-session-flush!)
      (pb-stats := pb-session-stats)
      (suffix-window-drafter := SuffixWindowTreeDrafter.)
      (create-suffix-drafter := create-suffix-window-drafter)
      (build-fused-r1-tree! := build-fused-r1-suffix-tree!)))

(def (EnableDecodeJacobiLookahead (inherited :~ object?))
  (.o (:: self inherited)
      (jacobi-lookahead := DecodeJacobiLookaheadExports)))
