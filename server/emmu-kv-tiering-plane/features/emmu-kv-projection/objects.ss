;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/features/emmu-kv-projection/objects
;;; Feature:   ServerEmmuKvProjection

(import (only-in :clan/poo/object .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'emmu-kv-projection)
      (owner-module := 'emmu-kv-tiering-plane)
      (kv-authority := 'emmu-kv)
      (library := 'tao3k/kontinuum/server/emmu-kv-tiering-plane/emmu-kv-server-plane)
      (requirement-id := "REQ-SCPZMC-2")
      (emmu-kv-features := '(kv-planner
                             strata-residency
                             fabric-session
                             mesh-serving-sync-governor
                             dram-residency))
      (summary := "Zero-mutex POO projection of runtime/emmu-kv into server/emmu-kv-tiering-plane")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (emmu-kv-projection := FeatureExports)))
