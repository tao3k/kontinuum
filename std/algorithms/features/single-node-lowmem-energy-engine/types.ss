;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import "../../../contracts/types.ss")
(export SingleNodeLowmemEnergyEngineFeatureScopeType)

(def SingleNodeLowmemEnergyEngineFeatureScopeType
  (make-feature-scope-contract
    'std/algorithms/single-node-lowmem-energy-engine-feature-scope
    'single-node-lowmem-energy-engine
    'single-node-lowmem-energy-engine
    'pure-gambit-zero-ffi-ceilings-16-to-18-single-node-engine
    required-export-slot: 'SingleNodeLowmemEnergyEngine.))
