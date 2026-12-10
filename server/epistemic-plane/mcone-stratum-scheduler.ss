;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/mcone-stratum-scheduler
;;; Feature:   Thin Server Leaf Adapter over `(decode +mcone-stratum)`
;;;            (`:tao3k/kontinuum/runtime/decode/features/mcone-stratum/{types,scheduler}`).
;;;
;;; All core Structural-DAG topological hole-stratum scheduling, independence
;;; certification, policy firewalling, hardware width partitioning, canonical
;;; reconcile barrier enforcement, and 128B `still` telemetry live in the single
;;; authoritative runtime Yuanxu Feature `(decode +mcone-stratum)`.
;;; This leaf adapter keeps only `parse-stratified-hole-template`, which pairs
;;; runtime dependency extraction (`extract-stratified-hole-template-deps`) with
;;; server template lowering (`parse-template-into-hole-dag`).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :tao3k/kontinuum/runtime/decode/features/mcone-stratum/types
        :tao3k/kontinuum/runtime/decode/features/mcone-stratum/scheduler
        (only-in :tao3k/kontinuum/runtime/decode/features/mcone-hole-mop/engine parse-template-into-hole-dag))

(export
  (import: :tao3k/kontinuum/runtime/decode/features/mcone-stratum/types)
  (import: :tao3k/kontinuum/runtime/decode/features/mcone-stratum/scheduler)
  parse-stratified-hole-template)

;; Parses a template with optional dependency annotations:
;;   `{{HOLE:name:contract}}` or `{{HOLE:name:contract:deps=h0,h1}}`
;; Delegates dependency extraction to runtime `(decode +mcone-stratum)` and
;; lowers the cleaned template via `parse-template-into-hole-dag`.
;; Returns `(values mcone-hole-dag dep-edges-list)`.
(def (parse-stratified-hole-template (template : :string)
                                     (regime-name : :symbol := 'coding-edit)
                                     (dred-epoch : :fixnum := 1)
                                     (max-hole-toks : :fixnum := 64))
  (let-values (((clean-tpl edges) (extract-stratified-hole-template-deps template)))
    (values (parse-template-into-hole-dag clean-tpl regime-name dred-epoch max-hole-toks)
            edges)))
