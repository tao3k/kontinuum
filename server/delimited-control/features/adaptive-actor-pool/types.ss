;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record String))

(export FeatureContract)

(define-type AdaptiveActorPoolFeatureRecord
  (.cc (Record requirement-id: [String])
       identity: 'delimited-control/adaptive-actor-pool-record))

(define-type FeatureContract
  (.cc (Record adaptive-actor-pool: [AdaptiveActorPoolFeatureRecord])
       identity: 'delimited-control/adaptive-actor-pool-feature))
