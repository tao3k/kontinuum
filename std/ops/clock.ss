;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority monotonic/epoch clock primitives for `Std.Ops`
;;; (`std/ops/clock.ss`).
;;;
;;; Zero C/FFI, zero server dependencies, zero heap-allocating time structs:
;;; delegates strictly through the Tier-1 POO CLOS-MOP `HostClockCap.` port
;;; (`std/contracts/host-io-clock-port-capability.ss`) so every caller in
;;; `std/*`, `compiler/*`, `kernel/*`, `reasoning/*`, `runtime/*`, and
;;; `server/*` automatically supports deterministic virtual clocks.

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s
                 host-clock-now-ms
                 host-clock-now-epoch-s
                 host-clock-cpu-s))

(export now-s
        now-ms
        now-epoch-s
        now-cpu-s)

(def (now-s)
  => :flonum
  (host-clock-now-s))

(def (now-ms)
  => :integer
  (host-clock-now-ms))

(def (now-epoch-s)
  => :integer
  (host-clock-now-epoch-s))

(def (now-cpu-s)
  => :flonum
  (host-clock-cpu-s))
