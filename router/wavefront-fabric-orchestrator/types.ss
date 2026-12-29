;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and sealed Yuanxu `ScopeType` for `Router.wavefront-fabric-orchestrator`
;;; (`router/wavefront-fabric-orchestrator/types.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterWavefrontFabricOrchestratorScopeType
  (struct-out thermal-pressure-telemetry)
  (struct-out wavefront-fabric-orchestration-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterWavefrontFabricOrchestratorScopeType
  (.cc (Record RouterWavefrontFabricOrchestratorProto.:             [Object]
               router-wavefront-fabric-orchestrator-metrics:        [ProcedureType]
               reset-router-wavefront-fabric-orchestrator-metrics!: [ProcedureType]
               router-orchestrate-wavefront-fabric!:                [ProcedureType]
               router-recertify-wavefront-orchestrator-policy!:     [ProcedureType])
       identity: 'router/wavefront-fabric-orchestrator/scope
       sealed: #t))

(defstruct thermal-pressure-telemetry
  ((node-temp-c            : :fixnum)
   (thermal-throttle-c     : :fixnum)
   (hbm-used-pct           : :fixnum)
   (pressure-s1-pct        : :fixnum)
   (pressure-s0-pct        : :fixnum)
   (inflight-waves         : :fixnum)
   (current-champion-id    : :symbol)
   (candidate-champion-id  : :symbol)
   (candidate-quarantined? : :boolean)
   (current-energy-uj      : :fixnum)
   (candidate-energy-uj    : :fixnum))
  transparent: #t final: #t)

(defstruct wavefront-fabric-orchestration-receipt
  ((admitted?                  : :boolean)
   (verdict-tag                : :symbol)
   (backend                    : :symbol)
   (tenant-id                  : :string)
   (wave-domain                : :fixnum)
   (min-dred-epoch             : :fixnum)
   (effective-tier             : :symbol)   ;; 'S2 | 'S1 | 'S0
   (tier-downgraded?           : :boolean)
   (zone0-local-pin-preserved? : :boolean)
   (quiescent-swap-executed?   : :boolean)
   (midwave-torn-reads         : :fixnum)
   (active-champion-id         : :symbol)
   (wavefront-frame-verified?  : :boolean)
   (interstage-hbm-spill-bytes : :fixnum)
   (tb5-active-uc-qps          : :fixnum)
   (tb5-deflected-qps          : :fixnum)
   (tb5-qp-cap-respected?      : :boolean)
   (honest-false-slashes       : :fixnum)
   (orchestrated-wire-bytes    : :fixnum)
   (dense-baseline-bytes       : :fixnum)
   (shannon-orchestrator-gain  : :flonum)
   (wavefront-frame            : :t)
   (fabric-receipt             : :t))
  transparent: #t final: #t)
