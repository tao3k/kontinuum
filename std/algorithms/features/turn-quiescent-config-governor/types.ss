;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Exactly Object)
        "../../turn-quiescent-config-governor.ss")

(export TurnQuiescentConfigFeatureScopeType)

(define-type TurnQuiescentConfigFeatureRecord
  (.cc (Record feature: [(Exactly 'turn-quiescent-config-governor)]
               implementation: [(Exactly 'single-still-slab-turn-quiescent-config-fence)]
               TurnQuiescentConfigEngine.: [Object])
       identity: 'std/algorithms/turn-quiescent-config-feature-record
       sealed: #t))

(define-type TurnQuiescentConfigFeatureScopeType
  (.cc (Record turn-quiescent-config-governor: [TurnQuiescentConfigFeatureRecord])
       identity: 'std/algorithms/turn-quiescent-config-feature-scope))
