;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Thin Yuanxu Entrypoint for `Server.HttpPlane` OpenAI HTTP/SSE
;;; Server (`server/http-plane/kontinuum-serve.ss`, `< 40 LOC`).
;;; Delegates request routing & dual-epoch `+l0-morphism-gateway` interception
;;; to `serve-request-dispatch.ss` and engine lifecycle to `serve-runtime-boot.ss`.

(import (prefix-in "./serve-request-dispatch.ss" disp.)
        (prefix-in "./serve-runtime-boot.ss" boot.))

(export
  main
  serve-shutdown-fault-count
  reset-serve-shutdown-fault-count!
  kontinuum-serve-fault-count
  reset-kontinuum-serve-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))

(def (serve-shutdown-fault-count) => :fixnum
  (boot.serve-shutdown-fault-count))

(def (reset-serve-shutdown-fault-count!) => :void
  (boot.reset-serve-shutdown-fault-count!))

(def (kontinuum-serve-fault-count) => :fixnum
  (disp.kontinuum-serve-fault-count))

(def (reset-kontinuum-serve-fault-count!) => :void
  (disp.reset-kontinuum-serve-fault-count!))

(def (main . args)
  (apply boot.run-kontinuum-serve-main! args))
