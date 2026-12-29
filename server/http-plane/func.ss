;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Helpers for `Server.HttpPlane` (`server/http-plane/func.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim))

(export
  http-plane-route-matches-prefix?
  http-plane-nonempty-env?)

(declare (block) (standard-bindings) (extended-bindings))

(def (http-plane-route-matches-prefix? (path : :string) (prefix : :string)) => :boolean
  (string-prefix? prefix path))

(def (http-plane-nonempty-env? val) => :boolean
  (and (string? val) (fx> (string-length (str-trim val)) 0)))
