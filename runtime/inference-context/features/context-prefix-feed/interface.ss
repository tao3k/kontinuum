;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `Runtime.InferenceContext` `+context-prefix-feed`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ContextPrefixFeedFeatureContract)
        (only-in "./objects.ss" EnableContextPrefixFeed))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableContextPrefixFeed
  contract: ContextPrefixFeedFeatureContract)
