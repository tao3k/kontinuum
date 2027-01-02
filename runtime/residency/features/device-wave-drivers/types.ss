;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +device-wave-drivers)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out DeviceWaveDriversIface)
  ResidencyDeviceWaveDriversFeatureContract)

(interface DeviceWaveDriversIface
  (make-stratum-actuator prog backend)
  (reconcile-canonical-span! prog tenc toks-s32 n-toks fg-opt track-id))

(def ResidencyDeviceWaveDriversFeatureContract
  (make-feature-scope-contract
    'residency/device-wave-drivers-feature
    'device-wave-drivers
    'residency-device-wave-drivers
    'residency-device-stratum-actuator-and-mcone-wave-driver))
