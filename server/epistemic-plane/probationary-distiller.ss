;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
;;; Feature:   Thin Server Leaf Adapter over `(evolution +probationary-distiller)`
;;;            (`:tao3k/kontinuum/runtime/evolution/features/probationary-distiller/{types,distiller}`).
;;;
;;; All core probationary upward distillation, single coherent invalidation
;;; fencing, and semantic parameter extraction live in `(evolution +probationary-distiller)`.
;;; This thin adapter keeps only `serving-config-proto->bridge-params` for
;;; translating `Profiles.Config` `ServingConfigDomain.` prototypes into live
;;; bridge parameters.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .@ .slot? object?)
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types
        :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller)

(export
  (import: :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/types)
  (import: :tao3k/kontinuum/runtime/evolution/features/probationary-distiller/distiller)
  serving-config-proto->bridge-params)

(def (serving-config-proto->bridge-params proto)
  (if (not (object? proto))
    (values 28000 #t 1200 +distiller-default-k+ 'dfa-constrained)
    (let* ((cap-pct (if (.slot? proto 'bandwidth-cap-pct) (.@ proto bandwidth-cap-pct) 100))
           (sl-us   (if (.slot? proto 'slice-us) (.@ proto slice-us) 1200))
           (fmode   (if (.slot? proto 'fact-projection-mode) (.@ proto fact-projection-mode) 'dfa-constrained))
           (k-raw   (if (.slot? proto 'k-max) (.@ proto k-max) +distiller-default-k+))
           (cl-cap  (fxmax 10 (fxmin 100 (if (fixnum? cap-pct) cap-pct 100))))
           (mw      (fx+ 6000 (fx* cl-cap 220)))
           (en?     (not (eq? fmode 'disabled)))
           (cl-sl   (fxmax 100 (fxmin 1500 (if (fixnum? sl-us) sl-us 1200))))
           (cl-k    (fxmax 1 (fxmin 16 (if (fixnum? k-raw) k-raw +distiller-default-k+)))))
      (values mw en? cl-sl cl-k fmode))))
