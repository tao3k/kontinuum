;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published feature object for `(decode +serving-regime-mop)`.

(import (only-in :clan/poo/object .o)
        "engine.ss")

(export (import: "engine.ss")
        ServingRegimeMopFeatureExports.)

(def ServingRegimeMopFeatureExports.
  (.o (feature := 'serving-regime-mop)
      (make-serving-regime-engine-iface := make-serving-regime-engine-iface)
      (classify-serving-regime-fast := classify-serving-regime-fast)
      (admit-serving-wave?-fast := admit-serving-wave?-fast)
      (compile-turn-span-plan := compile-turn-span-plan)
      (default-engine := DefaultSpanServingEngine.)
      (telemetry-collector := ServingRegimeTelemetryCollector.)))
