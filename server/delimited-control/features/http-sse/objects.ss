;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'http-sse)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-35")
      (summary := "OpenAI-compatible HTTP/1.1 + SSE streaming gateway backed by delimited continuations")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (http-sse := FeatureExports)))
