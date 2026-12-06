;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'epoch-burst)
      (owner-module := 'idwr-mesh)
      (requirement-id := "REQ-IDWR-28")
      (summary := "OpenJev-4B epoch-amortized 71.5 tok/s multi-token burst decoding")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (epoch-burst := FeatureExports)))
