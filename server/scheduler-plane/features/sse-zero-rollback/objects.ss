;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'sse-zero-rollback)
      (owner-module := 'scheduler-plane)
      (requirement-id := "REQ-EOS-1")
      (summary := "Stage-ordered SSE disconnect 1-shot delimited abort preserving 0-ULP GDN S_0 with zero COW rollback")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (sse-zero-rollback := FeatureExports)))
