;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +epistemic-frame-scheduler)`.

(import (only-in :clan/poo/object .o object?)
        "./scheduler.ss")

(export DecodeEpistemicFrameSchedulerExports
        EnableDecodeEpistemicFrameScheduler)

(def DecodeEpistemicFrameSchedulerExports
  (.o (feature := 'decode-epistemic-frame-scheduler)
      (implementation := 'decode-epistemic-request-and-frame-quantum-scheduler)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/interface)
      (epistemic-frame-scheduler-iface := (make-epistemic-frame-scheduler-iface))
      (create-scheduler := epistemic-frame-scheduler-create)
      (begin-vsync-frame! := epistemic-scheduler-begin-vsync-frame!)
      (install-morphism! := epistemic-scheduler-install-morphism!)
      (invalidate-cone! := epistemic-scheduler-invalidate-cone!)
      (admit-request! := epistemic-scheduler-admit-request!)
      (admit-bg-work! := epistemic-scheduler-admit-bg-work!)
      (elevator-tick! := epistemic-scheduler-elevator-tick!)
      (evolve-policy! := epistemic-scheduler-evolve-policy!)
      (slc-admitted? := epistemic-scheduler-slc-admitted?)
      (telemetry := epistemic-scheduler-telemetry)))

(def (EnableDecodeEpistemicFrameScheduler (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-frame-scheduler := DecodeEpistemicFrameSchedulerExports)))
