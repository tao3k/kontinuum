;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'tool-park)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-30")
      (summary := "One-shot zero-slab tool-call suspension (swap 0 -> munmap RAM to macOS)")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (tool-park := FeatureExports)))
