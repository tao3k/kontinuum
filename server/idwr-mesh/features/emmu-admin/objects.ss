;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: EmmuAdmin
;;; Thin server-plane HTTP adapter feature binding `Runtime.EmmuKv` cache/feedback
;;; operations into `Server.IdwrMesh` without polluting HTTP server core.

(import (only-in :clan/poo/object .def .o object?)
        "adapter.ss")

(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'emmu-admin)
      (owner-module := 'idwr-mesh)
      (summary := "EMMU cache/feedback HTTP admin route adapter (/v1/8d/emmu/{fork,park,recall,compact,feedback,super32-prune})")
      (handle-route! := emmu-admin-handle-route!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (emmu-admin := FeatureExports)))
