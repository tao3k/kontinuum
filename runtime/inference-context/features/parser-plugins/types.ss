;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Runtime.InferenceContext` Feature (`+dynamic-parser-plugins`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly Object))

(export
  +dynamic-parser-plugins-feature-id+
  DynamicParserPluginsFeatureRecord
  DynamicParserPluginsFeatureScopeType)

(def +dynamic-parser-plugins-feature-id+ 'dynamic-parser-plugins)

(def DynamicParserPluginsFeatureRecord
  (.cc (Record feature: [(Exactly 'dynamic-parser-plugins)]
               implementation: [(Exactly 'open-poo-dynamic-structural-parsers)]
               engine: [Object])
       identity: 'runtime/inference-context/dynamic-parser-plugins-feature-record))

(def DynamicParserPluginsFeatureScopeType
  (.cc (Record dynamic-parser-plugins: [DynamicParserPluginsFeatureRecord])
       identity: 'runtime/inference-context/dynamic-parser-plugins-feature-scope))
