;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types for `Runtime.InferenceContext` Feature (`+org-gql-jump-materializer`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type Record Exactly Object))

(export
  +org-gql-jump-materializer-feature-id+
  OrgGqlJumpMaterializerFeatureRecord
  OrgGqlJumpMaterializerFeatureScopeType)

(def +org-gql-jump-materializer-feature-id+ 'org-gql-jump-materializer)

(def OrgGqlJumpMaterializerFeatureRecord
  (.cc (Record feature: [(Exactly 'org-gql-jump-materializer)]
               implementation: [(Exactly 'scale-free-dual-channel-org-gql-jump-materializer)]
               materializer: [Object]
               allocator: [Object]
               resonance: [Object]
               holographic: [Object])
       identity: 'runtime/inference-context/org-gql-jump-materializer-feature-record))

(def OrgGqlJumpMaterializerFeatureScopeType
  (.cc (Record org-gql-jump-materializer: [OrgGqlJumpMaterializerFeatureRecord])
       identity: 'runtime/inference-context/org-gql-jump-materializer-feature-scope))
