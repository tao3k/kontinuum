;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'delta-strata)
      (owner-module := 'scheduler-plane)
      (requirement-id := "REQ-DELTA-1")
      (summary := "Zero-C BF16/F16/F32 whole-PEFT Delta-Strata registry, REST hot-load/swap/QSBR & FNV-64 hibernation seal")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (delta-strata := FeatureExports)))
