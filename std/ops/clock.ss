;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority monotonic/epoch clock primitives for `Std.Ops`
;;; (`std/ops/clock.ss`).
;;;
;;; Zero C/FFI, zero server dependencies, zero heap-allocating time structs:
;;; directly wraps Gambit's `##current-time-point` with compiler-verified
;;; return types so `runtime/*` and `server/*` share one canonical clock.

(export now-s
        now-ms
        now-epoch-s)

(def (now-s)
  => :flonum
  (:- (##current-time-point) :flonum))

(def (now-ms)
  => :integer
  (:- (inexact->exact (floor (* (now-s) 1000.0))) :integer))

(def (now-epoch-s)
  => :integer
  (:- (inexact->exact (floor (now-s))) :integer))
