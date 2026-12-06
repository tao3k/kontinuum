;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'preemption)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-29")
      (summary := "One-shot mid-burst Darwin pressure preemption & lossless continuation handoff")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (preemption := FeatureExports)))
