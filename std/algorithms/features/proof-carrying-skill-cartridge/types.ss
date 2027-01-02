;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Feature Scope Contract for `+proof-carrying-skill-cartridge`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly)
        "../../proof-carrying-skill-cartridge.ss")

(export ProofCarryingSkillCartridgeFeatureRecord
        ProofCarryingSkillCartridgeFeatureScopeType)

(define-type ProofCarryingSkillCartridgeFeatureRecord
  (.cc (Record feature: [(Exactly 'proof-carrying-skill-cartridge)]
               implementation: [(Exactly 'zero-trust-o1-revocation-cartridge-bank-and-collapse-bridge)]
               ProofCarryingSkillCartridgeEngine.: [ProofCarryingSkillCartridgeEngineContract])
       identity: 'std/algorithms/proof-carrying-skill-cartridge-feature-record
       sealed: #t))

(define-type ProofCarryingSkillCartridgeFeatureScopeType
  (.cc (Record proof-carrying-skill-cartridge: [ProofCarryingSkillCartridgeFeatureRecord])
       identity: 'std/algorithms/proof-carrying-skill-cartridge-feature-scope))
