;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +trap-syscall)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./table.ss")

(export make-trap-syscall-iface
        ResidencyTrapSyscallExports
        EnableResidencyTrapSyscall)

(defstruct trap-syscall-adapter () final: #t)
(defmethod {make-table trap-syscall-adapter}
  (lambda (_self initial-tick)
    (make-empty-trap-syscall-table initial-tick: initial-tick)))
(defmethod {telemetry trap-syscall-adapter}
  (lambda (_self tbl)
    (trap-table-telemetry tbl)))
(defmethod {advance-tick! trap-syscall-adapter}
  (lambda (_self tbl delta)
    (trap-advance-tick! tbl delta)))
(defmethod {detach-epoch-pin! trap-syscall-adapter}
  (lambda (_self tbl trap-id)
    (trap-detach-epoch-pin! tbl trap-id)))
(defmethod {invalidate! trap-syscall-adapter}
  (lambda (_self tbl trap-id)
    (trap-invalidate! tbl trap-id)))
(defmethod {abort! trap-syscall-adapter}
  (lambda (_self tbl trap-id)
    (trap-abort! tbl trap-id)))
(defmethod {reap-expired! trap-syscall-adapter}
  (lambda (_self tbl now-tick)
    (trap-table-reap-expired! tbl now-tick: now-tick)))

(def (make-trap-syscall-iface)
  (TrapSyscallIface (make-trap-syscall-adapter)))

(def ResidencyTrapSyscallExports
  (.o (feature := 'residency-trap-syscall)
      (implementation := 'residency-continuation-trap-syscall-and-latent-grafting-engine)
      (library := 'tao3k/kontinuum/runtime/residency/features/trap-syscall/interface)
      (trap-syscall-iface := (make-trap-syscall-iface))
      (emmu-effect-trap-suspend := +emmu-effect-trap-suspend+)
      (emmu-effect-graft-latent := +emmu-effect-graft-latent+)
      (trap-pin-detach-threshold-ms := +trap-pin-detach-threshold-ms+)
      (make-empty-trap-syscall-table := make-empty-trap-syscall-table)
      (trap-table-telemetry := trap-table-telemetry)
      (trap-advance-tick! := trap-advance-tick!)
      (trap-detach-epoch-pin! := trap-detach-epoch-pin!)
      (trap-invalidate! := trap-invalidate!)
      (trap-abort! := trap-abort!)
      (trap-table-reap-expired! := trap-table-reap-expired!)
      (make-trap-suspend-effect-handler := make-trap-suspend-effect-handler)
      (make-latent-graft-effect-handler := make-latent-graft-effect-handler)
      (trap-run-or-suspend! := trap-run-or-suspend!)
      (trap-resume-with-capsule! := trap-resume-with-capsule!)
      (execute-trapped-latent-handoff-gdn! := execute-trapped-latent-handoff-gdn!)))

(def (EnableResidencyTrapSyscall (inherited :~ object?))
  (.o (:: self inherited)
      (trap-syscall := ResidencyTrapSyscallExports)))
