;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: DynamicConfigAdmin
;;; Thin server-plane HTTP adapter feature binding `/v1/admin/config/*` into
;;; `Server.IdwrMesh` while keeping HTTP server core pure.

(import (only-in :clan/poo/object .def .o object?)
        "adapter.ss")

(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'dynamic-config-admin)
      (owner-module := 'idwr-mesh)
      (summary := "Admin-gated /v1/admin/config/* HTTP adapter composing RuntimeGraphAdmin and Runtime.Config")
      (handle-route! := dynamic-config-admin-handle-route!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (dynamic-config-admin := FeatureExports)))
