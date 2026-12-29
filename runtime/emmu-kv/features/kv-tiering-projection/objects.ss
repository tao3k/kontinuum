;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(emmu-kv +kv-tiering-projection)`.

(import (only-in :clan/poo/object .o object? force-object)
        "./emmu-kv-server-plane.ss")

(export KvTieringProjectionExports
        FeatureExports
        EnableKvTieringProjection
        EnableFeature)

(def KvTieringProjectionExports
  (force-object
    (.o (feature := 'kv-tiering-projection)
        (implementation := 'delc-merkle-strata-tiering-poo-projection)
        (kv-authority := 'emmu-kv)
        (emmu-kv-features := '(kv-planner
                               strata-residency
                               fabric-session
                               mesh-serving-sync-governor
                               dram-residency))
        (plane-proto := ServerEmmuKvPlane.)
        (plane-with-policy := server-emmu-kv-plane-with-policy)
        (plane-valid? := server-emmu-kv-plane-valid?))))

(def FeatureExports KvTieringProjectionExports)

(def (EnableKvTieringProjection (inherited :~ object?))
  (.o (:: self inherited)
                 (kv-tiering-projection := KvTieringProjectionExports)
                 (emmu-kv-projection := KvTieringProjectionExports)))

(def EnableFeature EnableKvTieringProjection)
