;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'streaming-emit)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-34")
      (summary := "Delimited-continuation per-token streaming emit with early stop-abort")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (streaming-emit := FeatureExports)))
