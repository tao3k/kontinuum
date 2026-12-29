;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Functional Helpers for `Server.Wire` (`server/wire/func.ss`, `< 60 LOC`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-trim))

(export
  wire-status-admitted?
  wire-clamp-content-length
  wire-header-key-normalize)

(declare (block) (standard-bindings) (extended-bindings))

(def (wire-status-admitted? (code : :fixnum)) => :boolean
  (and (fx>= code 100) (fx<= code 599)))

(def (wire-clamp-content-length (raw : :fixnum) (cap : :fixnum)) => :fixnum
  (if (fx< raw 0) 0 (if (fx> raw cap) cap raw)))

(def (wire-header-key-normalize (s : :string)) => :string
  (string-downcase (str-trim s)))
