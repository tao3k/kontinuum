;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +lookahead-prefetch)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./coordinator.ss")

(export make-lookahead-prefetch-iface
        ResidencyLookaheadPrefetchExports
        EnableResidencyLookaheadPrefetch)

(defstruct lookahead-prefetch-adapter () final: #t)
(defmethod {make-coordinator lookahead-prefetch-adapter}
  (lambda (_self n-layers max-warm-slots domain-tag policy-seal model-id)
    (new-lookahead-prefetch-coordinator
      n-layers max-warm-slots domain-tag policy-seal model-id)))
(defmethod {register-cold-slab! lookahead-prefetch-adapter}
  (lambda (_self coord slab)
    (lookahead-register-cold-slab! coord slab)))
(defmethod {start-next-wave! lookahead-prefetch-adapter}
  (lambda (_self coord)
    (lookahead-start-next-wave! coord)))
(defmethod {reset-cooldown! lookahead-prefetch-adapter}
  (lambda (_self coord)
    (lookahead-reset-cooldown! coord)))
(defmethod {telemetry lookahead-prefetch-adapter}
  (lambda (_self coord)
    (lookahead-coordinator-telemetry coord)))

(def (make-lookahead-prefetch-iface)
  (LookaheadPrefetchIface (make-lookahead-prefetch-adapter)))

(def ResidencyLookaheadPrefetchExports
  (.o (feature := 'residency-lookahead-prefetch)
      (implementation := 'residency-speculative-lookahead-moe-prefetch-coordinator)
      (library := 'tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/interface)
      (lookahead-prefetch-iface := (make-lookahead-prefetch-iface))
      (emmu-effect-lookahead-predict := +emmu-effect-lookahead-predict+)
      (emmu-effect-lookahead-dispatch := +emmu-effect-lookahead-dispatch+)
      (new-lookahead-prefetch-coordinator := new-lookahead-prefetch-coordinator)
      (lookahead-register-cold-slab! := lookahead-register-cold-slab!)
      (lookahead-submit-predictions! := lookahead-submit-predictions!)
      (lookahead-await-inflight! := lookahead-await-inflight!)
      (lookahead-lookup-warm-slot := lookahead-lookup-warm-slot)
      (lookahead-reconcile-exact-route! := lookahead-reconcile-exact-route!)
      (lookahead-record-wave-drift! := lookahead-record-wave-drift!)
      (lookahead-start-next-wave! := lookahead-start-next-wave!)
      (lookahead-reset-cooldown! := lookahead-reset-cooldown!)
      (lookahead-coordinator-telemetry := lookahead-coordinator-telemetry)
      (make-lookahead-predict-effect-handler := make-lookahead-predict-effect-handler)
      (make-lookahead-dispatch-effect-handler := make-lookahead-dispatch-effect-handler)
      (run-wave-with-lookahead-effects := run-wave-with-lookahead-effects)))

(def (EnableResidencyLookaheadPrefetch (inherited :~ object?))
  (.o (:: self inherited)
      (lookahead-prefetch := ResidencyLookaheadPrefetchExports)))
