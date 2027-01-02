;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `:std/interface` runtime adapter for `(continuation +effect-handlers)`.

(import :std/interface
        "./types.ss"
        "./handlers.ss")

(export (struct-out runtime-effect-handlers-adapter)
        make-effect-handlers-iface)

(defstruct runtime-effect-handlers-adapter () final: #t)

(defmethod {make-table runtime-effect-handlers-adapter}
  (lambda (_self pairs)
    (apply make-effect-handler-table pairs)))

(defmethod {handler-installed? runtime-effect-handlers-adapter}
  (lambda (_self tag)
    (effect-handler-installed? tag)))

(defmethod {with-handlers runtime-effect-handlers-adapter}
  (lambda (_self table thunk)
    (with-effect-handlers table thunk)))

(defmethod {perform! runtime-effect-handlers-adapter}
  (lambda (_self tag payload)
    (perform! tag payload)))

(defmethod {try-perform! runtime-effect-handlers-adapter}
  (lambda (_self tag payload default-val)
    (try-perform! tag payload default-val)))

(defmethod {metrics runtime-effect-handlers-adapter}
  (lambda (_self)
    (effect-handler-metrics)))

(defmethod {reset-metrics! runtime-effect-handlers-adapter}
  (lambda (_self)
    (reset-effect-handler-metrics!)))

(defmethod {current-epoch runtime-effect-handlers-adapter}
  (lambda (_self)
    (current-continuation-epoch)))

(defmethod {with-epoch runtime-effect-handlers-adapter}
  (lambda (_self epoch thunk)
    (with-continuation-epoch epoch thunk)))

(def (make-effect-handlers-iface)
  (EffectHandlersIface (make-runtime-effect-handlers-adapter)))
