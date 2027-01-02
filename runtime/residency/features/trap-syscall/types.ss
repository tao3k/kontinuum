;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +trap-syscall)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out TrapSyscallIface)
  ResidencyTrapSyscallFeatureContract)

(interface TrapSyscallIface
  (make-table initial-tick)
  (telemetry tbl)
  (advance-tick! tbl delta)
  (detach-epoch-pin! tbl trap-id)
  (invalidate! tbl trap-id)
  (abort! tbl trap-id)
  (reap-expired! tbl now-tick))

(def ResidencyTrapSyscallFeatureContract
  (make-feature-scope-contract
    'residency/trap-syscall-feature
    'trap-syscall
    'residency-trap-syscall
    'residency-continuation-trap-syscall-and-latent-grafting-engine))
