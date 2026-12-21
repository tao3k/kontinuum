;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+context-prefix-feed`).

(import (only-in :clan/poo/object .def .o .mix)
        "./prefix-feed.ss")

(export
  (import: "./prefix-feed.ss")
  ContextPrefixFeedEngine.
  context-prefix-feed-feature
  EnableContextPrefixFeed)

(.def ContextPrefixFeedEngine.
  prefix-stable-append-only?: #t
  orgize-ast-verified?:       #t
  render-stratum0:            ics-prefix-feed-render-stratum0
  render-stratum1-delta:      ics-prefix-feed-render-stratum1-delta
  optimizer-mixin:            IcsContextPrefixFeedMixin.
  superwave-optimizer:        IcsPrefixFeedSuperwaveOptimizer.
  make-superwave-optimizer:   make-ics-prefix-feed-superwave-optimizer
  sealed?:                    ics-context-prefix-feed-sealed?)

(.def context-prefix-feed-feature
  feature:        'context-prefix-feed
  implementation: 'prefix-stable-org-gql-causal-feed-for-evolution
  prefix-feed:    ContextPrefixFeedEngine.)

(def (EnableContextPrefixFeed scope)
  (.mix (.o context-prefix-feed: context-prefix-feed-feature)
        scope))
