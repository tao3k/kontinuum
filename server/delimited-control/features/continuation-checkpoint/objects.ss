;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'continuation-checkpoint)
      (owner-module := 'delimited-control)
      (requirement-id := "REQ-IDWR-32")
      (summary := "FNV-1a-sealed portable continuation cut, 0-MiB worker hibernation & cold-boot replay")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (continuation-checkpoint := FeatureExports)))
