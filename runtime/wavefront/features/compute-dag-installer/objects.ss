;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +compute-dag-installer)`.

(import (only-in :clan/poo/object .o object?)
        "./installer.ss")

(export DecodeComputeDagInstallerExports
        EnableDecodeComputeDagInstaller)

(def DecodeComputeDagInstallerExports
  (.o (feature := 'decode-compute-dag-installer)
      (implementation := 'scheme-compute-dag-and-plan-bytecode-atomic-installer)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/compute-dag-installer/interface)
      (compute-dag-installer-iface := (make-compute-dag-installer-iface))
      (model->dag-arch-kind := model->dag-arch-kind)
      (install-lowered-dag-on-engine! := install-lowered-dag-on-engine!)
      (install-compiled-plan-on-engine! := install-compiled-plan-on-engine!)
      (install-engine-dag! := install-engine-dag!)
      (hotswap-engine-dag! := hotswap-engine-dag!)
      (sync-engine-dag-regime! := sync-engine-dag-regime!)
      (reset-controller! := reset-server-dag-controller!)
      (scheme-dag-health-payload := scheme-dag-health-payload)))

(def (EnableDecodeComputeDagInstaller (inherited :~ object?))
  (.o (:: self inherited)
      (compute-dag-installer := DecodeComputeDagInstallerExports)))
