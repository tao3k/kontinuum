;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature
;;; (`+structural-context-feed`).

(import (only-in :clan/poo/object .def .o .mix)
        "./context-feed.ss")

(export
  (import: "./context-feed.ss")
  StructuralContextFeedEngine.
  structural-context-feed-feature
  EnableStructuralContextFeed)

(.def StructuralContextFeedEngine.
  multimode-c4-org-native?: #t
  orgize-ast-verified?:     #t
  render-stratum0:          ics-structural-feed-render-stratum0
  render-stratum1-delta:    ics-structural-feed-render-stratum1-delta
  extract-org-sections:     ics-structural-feed-extract-org-sections
  optimizer-mixin:          IcsStructuralContextFeedMixin.
  superwave-optimizer:      IcsStructuralContextSuperwaveOptimizer.
  make-superwave-optimizer: make-ics-structural-context-superwave-optimizer
  sealed?:                  ics-structural-context-feed-sealed?)

(.def structural-context-feed-feature
  feature:        'structural-context-feed
  implementation: 'multimode-org-c4-emmu-kv-structural-context-feed
  context-feed:   StructuralContextFeedEngine.)

(def (EnableStructuralContextFeed scope)
  (.mix (.o structural-context-feed: structural-context-feed-feature)
        scope))
