;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published feature object for `(decode +mcone-hole-mop)`.

(import (only-in :clan/poo/object .o)
        "engine.ss")

(export (import: "engine.ss")
        MconeHoleMopFeatureExports.)

(def MconeHoleMopFeatureExports.
  (.o (feature := 'mcone-hole-mop)
      (make-mcone-hole-regime-iface := make-mcone-hole-regime-iface)
      (parse-template-into-hole-dag := parse-template-into-hole-dag)
      (certify-mcone-non-interference? := certify-mcone-non-interference?)
      (verify-hole-type-contract-fast := verify-hole-type-contract-fast)
      (admit-mcone-parallel-batch?-fast := admit-mcone-parallel-batch?-fast)
      (default-engine := MConeHoleEngine.)
      (telemetry-collector := MConeHoleMopTelemetryCollector.)))
