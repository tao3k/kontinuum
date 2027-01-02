;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record String))

(export FeatureContract)

(define-type OntologyDredConeFeatureRecord
  (.cc (Record requirement-id: [String])
       identity: 'http-plane/delimited-gateway/ontology-dred-cone-record))

(define-type FeatureContract
  (.cc (Record ontology-dred-cone: [OntologyDredConeFeatureRecord])
       identity: 'http-plane/delimited-gateway/ontology-dred-cone-feature))
