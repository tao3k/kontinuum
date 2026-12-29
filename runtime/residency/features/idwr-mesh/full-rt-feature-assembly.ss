;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Yuanxu Feature Assembly for `full-rt-rpc` / IDWR Live Serving
;;; (`runtime/residency/features/idwr-mesh/full-rt-feature-assembly.ss`).
;;;
;;; Single-glance NixOS-style declaration of EVERY canonical Yuanxu `Feature`
;;; (imported strictly from each feature's `interface.ss`) enabled onto the
;;; live IDWR worker / HTTP serving runtime prototype.
;;;
;;; Strictly pure declarative assembly: ZERO engine logic, ZERO flat internal
;;; module imports, ZERO second feature system.

(import (only-in :clan/poo/object .o .@)
        (only-in :tao3k/kontinuum/std/protocols/syntax
                 def-feature-assembly
                 feature-assembly-enabled-list
                 feature-assembly-enabled?)
        (rename-in "../idwr-context-folding/interface.ss"   (Feature IdwrContextFoldingFeature))
        (rename-in "../idwr-tape-prewarm/interface.ss"      (Feature IdwrTapePrewarmFeature))
        (rename-in "../idwr-natural-fork/interface.ss"      (Feature IdwrNaturalForkFeature))
        (rename-in "../idwr-nodecode-collapse/interface.ss" (Feature IdwrNodecodeCollapseFeature))
        (rename-in "../idwr-span-stream/interface.ss"       (Feature IdwrSpanStreamFeature))
        (rename-in "../bpat-wave-solver/interface.ss"       (Feature BpatWaveSolverFeature))
        (rename-in "../silence-warm/interface.ss"           (Feature SilenceWarmFeature))
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/interface
                   (Feature ThinkOoppFeature))
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/interface
                   (Feature JacobiLookaheadFeature))
        (rename-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-interface
                   (Feature StructuredIrCoreFeature))
        (rename-in :tao3k/kontinuum/reasoning/causal-stability/features/wavefront-stability/interface
                   (Feature DynamicalStabilityFeature))
        (rename-in :tao3k/kontinuum/reasoning/causal-stability/features/cjk-stability/interface
                   (Feature CjkStabilityFeature))
        (rename-in :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/interface
                   (Feature CausalAntiCollapseFeature))
        "runtime-module-graph.ss")

(export
  FullRtWorkerFeatures.
  IdwrRuntimeModuleGraph.
  full-rt-enabled-features
  full-rt-feature-enabled?)

(def-feature-assembly FullRtWorkerFeatures.
  base: (.o (role := 'idwr-full-rt-worker)
            (module-graph := IdwrRuntimeModuleGraph.))
  enable:
    ((idwr-context-folding   IdwrContextFoldingFeature   #t)
     (idwr-tape-prewarm      IdwrTapePrewarmFeature      #t)
     (idwr-natural-fork      IdwrNaturalForkFeature      #t)
     (idwr-nodecode-collapse IdwrNodecodeCollapseFeature #t)
     (idwr-span-stream       IdwrSpanStreamFeature       #t)
     (bpat-wave-solver       BpatWaveSolverFeature       #t)
     (silence-warm           SilenceWarmFeature          #t)
     (think-oopp             ThinkOoppFeature            #t)
     (jacobi-lookahead       JacobiLookaheadFeature      #t)
     (structured-ir-core     StructuredIrCoreFeature     #t)
     (dynamical-stability    DynamicalStabilityFeature   #t)
     (cjk-stability          CjkStabilityFeature         #t)
     (causal-anti-collapse   CausalAntiCollapseFeature   #t)))

(def (full-rt-enabled-features) => :list
  (feature-assembly-enabled-list FullRtWorkerFeatures.))

(def (full-rt-feature-enabled? (slot-name : :symbol)) => :boolean
  (feature-assembly-enabled? FullRtWorkerFeatures. slot-name))
