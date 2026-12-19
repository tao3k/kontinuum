;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Server.IdwrMesh Feature: RuntimeGraphAdmin
;;; Thin server-plane HTTP adapter feature binding `Runtime.Residency.RuntimeModuleGraph`
;;; into `Server.IdwrMesh` and `Server.DelimitedControl` without polluting HTTP server core.

(import (only-in :clan/poo/object .def .o object?)
        "adapter.ss")

(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'runtime-graph-admin)
      (owner-module := 'idwr-mesh)
      (summary := "Adaptive Four-Stratum runtime module graph HTTP admin adapter (status, dry-run plan, hot-reload-check, remote-worker mirror)")
      (try-http-route! := runtime-graph-admin-try-http-route!)
      (status-response := coordinator-runtime-graph-status-response)
      (verdict->http := runtime-graph-hot-reload-verdict->http)
      (plan->wire-hash := runtime-graph-plan->wire-hash)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (runtime-graph-admin := FeatureExports)))
