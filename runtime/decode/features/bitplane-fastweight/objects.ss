;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Published feature object for `(decode +bitplane-fastweight)`.

(import (only-in :clan/poo/object .o)
        "store.ss")

(export (import: "store.ss")
        BitplaneFastweightFeatureExports.)

(def BitplaneFastweightFeatureExports.
  (.o (feature := 'bitplane-fastweight)
      (make-bitplane-fastweight-regime-iface := make-bitplane-fastweight-regime-iface)
      (make-live-symbolic-fastweight-store-iface := make-live-symbolic-fastweight-store-iface)
      (select-bitplane-precision-fast := select-bitplane-precision-fast)
      (admit-moe-expert-prune?-fast := admit-moe-expert-prune?-fast)
      (anti-unify-prompt-pair := anti-unify-prompt-pair)
      (default-engine := BitPlaneFastWeightEngine.)
      (telemetry-collector := BitPlaneFastWeightMopCollector.)))
