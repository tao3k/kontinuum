;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +resumable-silicon-bank)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/resumable-silicon-bank)

(export EmmuResumableSiliconBankExports
        EnableEmmuResumableSiliconBank)

(def EmmuResumableSiliconBankExports
  (.o (feature := 'resumable-silicon-bank)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/resumable-silicon-bank/interface)
      (resumable-silicon-bank-caps := resumable-silicon-bank-caps)
      (emmu-has-resumable-silicon-bank? := emmu-has-resumable-silicon-bank?)
      (rsb-valid-tenant-domain? := rsb-valid-tenant-domain?)
      (rsb-bank-conservation-ok? := rsb-bank-conservation-ok?)
      (plan-pressure-eviction := plan-pressure-eviction)
      (plan-wave-lifecycle := plan-wave-lifecycle)
      (plan-resume-decision := plan-resume-decision)
      (make-dual-silicon-bank := make-dual-silicon-bank)
      (dual-silicon-bank-acquire! := dual-silicon-bank-acquire!)
      (dual-silicon-bank-release! := dual-silicon-bank-release!)
      (dual-silicon-bank-evict-under-pressure! := dual-silicon-bank-evict-under-pressure!)
      (dual-silicon-bank-drain! := dual-silicon-bank-drain!)
      (dual-silicon-bank-telemetry := dual-silicon-bank-telemetry)
      (make-resumable-wave-registry := make-resumable-wave-registry)
      (park-pressure-wave! := park-pressure-wave!)
      (reap-expired-checkpoints! := reap-expired-checkpoints!)
      (resumable-wave-registry-telemetry := resumable-wave-registry-telemetry)
      (execute-resident-resumable-wave! := execute-resident-resumable-wave!)
      (resume-parked-silicon-wave! := resume-parked-silicon-wave!)))

(def (EnableEmmuResumableSiliconBank (inherited :~ object?))
  (.o (:: self inherited)
      (resumable-silicon-bank := EmmuResumableSiliconBankExports)))
