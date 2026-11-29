;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Multi-window Yuanxu root declaration for Kontinuum.
;;; Sub-domains mount cleanly by architectural plane with orthogonal dotted
;;; tags and 3-axis Profiles (exec.*, tiering.*, assurance.*).
(import :tao3k/yuanxu/module-system/selection/init-syntax)

(yuanxu!
  ;; ── 3-Axis Orthogonal Profile Registry (exec.*, tiering.*, assurance.*) ──
  :load-modules "./profiles"
    mode: auto
    mount: Profiles
    export: ProfilesSource
    :test-dir "./t"

  ;; ── Continuation-Native True-SMP Execution Plane ──
  :load-modules "./runtime"
    mode: auto
    mount: Runtime
    export: RuntimeSource
    :profiles (exec.phase0-sim tiering.eta-predictive assurance.contract-verified)
    :test-dir "./t"

  ;; ── Typed Structural Parser, POO Contracts & Ascent Incremental Planner ──
  :load-modules "./compiler"
    mode: auto
    mount: Compiler
    export: CompilerSource
    :profiles (exec.phase0-sim assurance.contract-verified)
    :test-dir "./t"

  ;; ── Two-Tier Execution & Kernel Moat Co-Design Plane ──
  :load-modules "./kernel"
    mode: auto
    mount: Kernel
    export: KernelSource
    :profiles (exec.tier2-persistent-megakernel assurance.batch-invariant)
    :test-dir "./t"

  ;; ── Native HTTP/SSE & Continuation-Aware Joint Serving Plane ──
  :load-modules "./server"
    mode: auto
    mount: Server
    export: ServerSource
    :profiles (exec.phase0-sim assurance.contract-verified)
    :test-dir "./t"

  ;; ── Executable RFC Phase-0 Verification Scenarios ──
  :load-modules "./scenarios"
    mode: auto
    mount: Scenarios
    export: ScenariosSource
    :test-dir "./t"

  ;; ── Co-located Formal Verification Models (Quint / Lean) ──
  :load-modules "./dev/proofs/quint"
    mode: auto
    mount: Proofs.Quint
    export: ProofsQuintSource
    :profiles (assurance.formal-bounded)
    :test-dir "./t")
