;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'oopp-hybrid-wave)
      (owner-module := 'scheduler-plane)
      (requirement-id := "REQ-OOPP-1")
      (summary := "Policy-blind SRFI-226 algebraic-effect wave uniting Chunked-WY GDN, Super32, Q4_K_M ExFold & sparse Q6_K vocab LoRA")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (oopp-hybrid-wave := FeatureExports)))
