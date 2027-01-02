;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +device-wave-drivers)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./stratum-actuator.ss"
        "./mcone-wave-driver.ss")

(export make-device-wave-drivers-iface
        ResidencyDeviceWaveDriversExports
        EnableResidencyDeviceWaveDrivers)

(defstruct device-wave-drivers-adapter () final: #t)
(defmethod {make-stratum-actuator device-wave-drivers-adapter}
  (lambda (_self prog backend) (make-device-stratum-actuator-iface prog backend)))
(defmethod {reconcile-canonical-span! device-wave-drivers-adapter}
  (lambda (_self prog tenc toks n fg-opt track-id)
    (device-reconcile-canonical-span! prog tenc toks n fg-opt track-id)))

(def (make-device-wave-drivers-iface)
  (DeviceWaveDriversIface (make-device-wave-drivers-adapter)))

(def ResidencyDeviceWaveDriversExports
  (.o (feature := 'residency-device-wave-drivers)
      (implementation := 'residency-device-stratum-actuator-and-mcone-wave-driver)
      (library := 'tao3k/kontinuum/runtime/residency/features/device-wave-drivers/interface)
      (device-wave-drivers-iface := (make-device-wave-drivers-iface))
      (make-device-stratum-actuator-iface := make-device-stratum-actuator-iface)
      (device-reconcile-canonical-span! := device-reconcile-canonical-span!)
      (device-exec-parallel-mcone-wave! := device-exec-parallel-mcone-wave!)))

(def (EnableResidencyDeviceWaveDrivers (inherited :~ object?))
  (.o (:: self inherited)
      (device-wave-drivers := ResidencyDeviceWaveDriversExports)))
