;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +lineage-session)`.

(import (only-in :clan/poo/object .o object?)
        "./session.ss")

(export EmmuKvLineageSessionExports
        EnableEmmuKvLineageSession)

(def EmmuKvLineageSessionExports
  (.o (feature := 'emmu-kv-lineage-session)
      (implementation := 'emmu-kv-residency-gated-lineage-session-ledger)
      (library := 'tao3k/kontinuum/runtime/residency/features/lineage-session/interface)
      (lineage-session-iface := (make-lineage-session-iface))
      (lineage-pool-session-ledger := lineage-pool-session-ledger)
      (parse-spec-options := parse-spec-options)
      (req-lineage-key := req-lineage-key)
      (publish-req-trajectory! := publish-req-trajectory!)
      (lineage-pool-metrics := lineage-pool-metrics)))

(def (EnableEmmuKvLineageSession (inherited :~ object?))
  (.o (:: self inherited)
      (lineage-session := EmmuKvLineageSessionExports)))
