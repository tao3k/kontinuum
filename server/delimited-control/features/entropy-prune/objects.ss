;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'entropy-prune)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-31")
      (summary := "Per-branch abort-current-continuation early pruning saving Metal AMX compute")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (entropy-prune := FeatureExports)))
