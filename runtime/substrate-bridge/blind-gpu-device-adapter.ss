;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sole Physical Blind GPU Hardware FFI Adapter
;;; (`runtime/substrate-bridge/blind-gpu-device-adapter.ss`).
;;;
;;; This is the ONLY production module outside `csrc/` permitted to import
;;; `:tao3k/kontinuum/csrc/ffi-gpu-device` (enforced mechanically by
;;; `dev/check-actuator-boundary.ss` and `dev/check-engineering-checklist.py`,
;;; proven in `dev/proofs/lean/PhysicalWorldPortDecouplingSafety.lean`).
;;;
;;; Docks the 13 blind GPU hardware primitives onto Tier-1 POO CLOS-MOP
;;; `BlindGpuDeviceCap.` (`std/contracts/blind-gpu-device-capability.ss`) so
;;; the entire pure-Scheme control plane (`runtime/decode/`,
;;; `runtime/inference-engine/`, `runtime/residency/`, `server/`) has ZERO
;;; direct FFI coupling and runs hermetically under virtual GPU mocks.

(import :tao3k/kontinuum/csrc/ffi-gpu-device
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 make-blind-gpu-device-capability
                 active-blind-gpu-device-capability
                 register-blind-gpu-device-capability!)
        ;; Lazily dock native host-os-probe onto Tier-1 `HostOsProbePortCap.`
        ;; (zero OS forks at module load; overridden hermetically by
        ;; `with-host-os-probe-port-capability` / `with-total-hermetic-world`).
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
                 dock-native-host-os-probe-port-capability!))

(export NativeBlindGpuDeviceCap.
        dock-native-blind-gpu-device-capability!)

(def NativeBlindGpuDeviceCap.
  (make-blind-gpu-device-capability
    'native-c-blind-gpu-device
    c-kont-gpu-dev-create
    c-kont-gpu-dev-close
    c-kont-gpu-dev-alloc-buf
    c-kont-gpu-dev-bind-file-range
    c-kont-gpu-dev-write-buf
    c-kont-gpu-dev-read-buf
    c-kont-gpu-dev-copy-buf
    c-kont-gpu-dev-load-library
    c-kont-gpu-dev-resolve-pso
    c-kont-gpu-dev-submit-tape
    c-kont-gpu-dev-poll-ticket
    c-kont-gpu-dev-wait-ticket
    c-kont-gpu-dev-release-tickets))

;; Idempotent docking: installs the native hardware actuator onto the wait-free
;; `device.blind-gpu` capability slice if no provider (or force?: #t) is active.
(def (dock-native-blind-gpu-device-capability! (force? : :boolean := #f)) => :void
  (when (or force? (not (active-blind-gpu-device-capability)))
    (register-blind-gpu-device-capability! NativeBlindGpuDeviceCap.))
  (dock-native-host-os-probe-port-capability! force?)
  (void))

;; Auto-dock once at substrate-edge module load so direct runtime callers work
;; seamlessly while tests can freely override via `with-blind-gpu-device-capability`.
(dock-native-blind-gpu-device-capability!)
