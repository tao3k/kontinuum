;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-4 Crucible Facade for the Four-Dimensional Zero-ULP Inference Laws:
;;;   - Dim I-B (Idempotent Canonical Quotient Verification) owned by
;;;     `:tao3k/kontinuum/std/algorithms/entropy-tree-governor`
;;;   - Dim I-A / II / III / IV (Directed-Affine Annihilation, Ordered-Spine
;;;     `0-ULP` E-Graph, CPS Persistent Megakernel VM, Phase-Split Masked MIMO
;;;     `8x8` Dark-Slot Scheduler, Byzantine Trace-JIT Gate) owned by
;;;     `:tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo`
;;;
;;; Zero duplicated implementation, strictly respecting the 4-layer acyclic
;;; Kernel DAG (`tile-lang -> tile-pipeline -> tile-schedule -> tile-crucible`).

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo)

(export
  QuotientSyscallModeSymbol
  MimoOperatorPhaseSymbol
  EGraphRewriteRuleSymbol
  FourDimHardwareLimits.
  EGraphCpsMimoCrucible.
  f32-round
  witness-ieee-f32-non-associativity
  compute-directed-affine-vs-isotropic-upper
  evaluate-super-affine-ieee-annihilation
  execute-super-affine-attention-step
  fnv1a-token-chain-digest
  verify-idempotent-quotient-wave
  make-ordered-tile-egraph
  egraph-find!
  egraph-add-expr!
  egraph-merge!
  egraph-propose-rewrite!
  egraph-saturate-ordered-zero-ulp!
  egraph-extract-best
  compile-egraph-to-cps-megakernel
  verify-agx-ticketed-ring-handoff
  schedule-phase-split-mimo-wave
  admit-epistemic-trace-cartridge)

(.def (EGraphCpsMimoCrucible. self [])
  limits:             FourDimHardwareLimits.
  annihilation-eval:  evaluate-super-affine-ieee-annihilation
  quotient-verify:    verify-idempotent-quotient-wave
  make-egraph:        make-ordered-tile-egraph
  saturate-egraph!:   egraph-saturate-ordered-zero-ulp!
  compile-megakernel: compile-egraph-to-cps-megakernel
  schedule-mimo:      schedule-phase-split-mimo-wave
  admit-cartridge:    admit-epistemic-trace-cartridge)
