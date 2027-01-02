;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Six-Layer Property-Based Test Suite:
;;;   Models.Spec x Profiles.Platforms
;;;     -> Kernel.tile-pipeline (POO Five-Axis Blueprint + CLOS-MOP Multi-Dispatch)
;;;     -> Runtime.emmu-kv (`EmmuBlueprintAdmissionIface` fail-closed tier budget)
;;;     -> Runtime.decode (`DecodeBlueprintDriverIface` O(1) Zero-POO/Zero-MOP vector)

(import :std/test
        (only-in :clan/poo/object .cc)
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/profiles/platforms/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-ports-and-prologue
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-clos-dispatch
        :tao3k/kontinuum/runtime/emmu-kv/blueprint-residency-admission
        :tao3k/kontinuum/runtime/wavefront/blueprint-plan-driver)

(export runtime-blueprint-emmu-driver-pbt-test)

(def (%lcg-next (s : :fixnum)) => :fixnum
  (modulo (+ (* s 1103515245) 12345) 1073741824))

(def runtime-blueprint-emmu-driver-pbt-test
  (test-suite "End-to-End Runtime EMMU Admission & Zero-POO Decode Blueprint Driver PBT"

    (test-case "1. EMMU-KV EmmuBlueprintAdmissionIface randomized 100-trial tier budget & migration whitelist PBT"
      (let* ((budget (make-emmu-tier-budget 8192 8192 8192 8192))
             (iface  (make-emmu-blueprint-admission-iface budget)))
        (check (EmmuBlueprintAdmissionIface? iface) => #t)
        (let lp ((i 0) (st 20261211))
          (when (fx< i 100)
            (let* ((st1 (%lcg-next st))
                   (h   (fxmodulo st1 12000))
                   (st2 (%lcg-next st1))
                   (w   (fxmodulo st2 12000))
                   (st3 (%lcg-next st2))
                   (c   (fxmodulo st3 4096))
                   (p   512)
                   (tot (fx+ h (fx+ w (fx+ c p))))
                   (al  `((hot-gpu . ,h) (warm-uma . ,w) (cold-bitplane . ,c) (packstore . ,p) (total . ,tot)))
                   (r   (EmmuBlueprintAdmissionIface-admit-plan iface al '(emmu/zero-copy-uma-map))))
              (check (emmu-blueprint-admission-receipt-admitted? r)
                     => (and (fx<= h 8192) (fx<= w 8192)))
              (lp (fx+ i 1) st3))))
        ;; Fail-closed checks: tier partition mismatch & unknown migration effect
        (let ((r-bad-sum (EmmuBlueprintAdmissionIface-admit-plan
                           iface '((hot-gpu . 100) (warm-uma . 0) (cold-bitplane . 0) (packstore . 0) (total . 999)) '()))
              (r-bad-eff (EmmuBlueprintAdmissionIface-admit-plan
                           iface '((hot-gpu . 100) (warm-uma . 0) (cold-bitplane . 0) (packstore . 0) (total . 100))
                           '(emmu/silent-copy-hack))))
          (check (emmu-blueprint-admission-receipt-admitted? r-bad-sum) => #f)
          (check (emmu-blueprint-admission-receipt-reason r-bad-sum) => 'tier-partition-mismatch)
          (check (emmu-blueprint-admission-receipt-admitted? r-bad-eff) => #f)
          (check (emmu-blueprint-admission-receipt-reason r-bad-eff) => 'unknown-migration-effect)
          (check (pair? (EmmuBlueprintAdmissionIface-stats iface)) => #t))))

    (test-case "2. End-to-end ModelSpec x AppleSilicon & CudaSm90 -> Zero-POO DecodeBlueprintDriverIface"
      (let* ((spec   (.cc TransformerSpec. name: "kont-e2e-hybrid" n-layers: 2 state-kind: 'hybrid-gdn))
             (drv-m  (prepare-admitted-decode-blueprint-driver
                       spec MetalBackendTarget. MacOSAppleSiliconHardwareProfile.
                       (make-default-emmu-tier-budget) 'q4_0 8))
             (if-m   (make-decode-blueprint-driver-iface drv-m))
             (drv-c  (prepare-admitted-decode-blueprint-driver
                       spec CudaBackendTarget. CudaSm90HardwareProfile.
                       (make-default-emmu-tier-budget) 'fp16 16))
             (if-c   (make-decode-blueprint-driver-iface drv-c)))
        (check (DecodeBlueprintDriverIface? if-m) => #t)
        (check (DecodeBlueprintDriverIface-admitted? if-m) => #t)
        (check (DecodeBlueprintDriverIface-reason if-m) => 'admitted)
        (check (DecodeBlueprintDriverIface-model-name if-m) => "kont-e2e-hybrid")
        (check (DecodeBlueprintDriverIface-backend-id if-m) => 'metal)
        (check (fx> (DecodeBlueprintDriverIface-op-count if-m) 0) => #t)
        (check (fx> (DecodeBlueprintDriverIface-saved-dispatches if-m) 0) => #t)
        (check (DecodeBlueprintDriverIface-verify-all-dps-bindings? if-m) => #t)
        (check (compiled-tile-op-plan? (DecodeBlueprintDriverIface-op-at if-m 0)) => #t)
        ;; Discrete CUDA FP16 driver routes dense linear ops to vendor-blas-primitive
        (check (DecodeBlueprintDriverIface-admitted? if-c) => #t)
        (check (fx> (DecodeBlueprintDriverIface-vendor-blas-ops if-c) 0) => #t)))

    (test-case "3. Fail-closed runtime rejection when EMMU-KV hot-gpu budget is exceeded"
      (let* ((spec  (.cc TransformerSpec. name: "kont-tight-budget" n-layers: 2))
             (tight (make-emmu-tier-budget 64 64 64 64))
             (drv   (prepare-admitted-decode-blueprint-driver
                      spec MetalBackendTarget. MacOSAppleSiliconHardwareProfile. tight 'q4_0 8))
             (iface (make-decode-blueprint-driver-iface drv)))
        (check (DecodeBlueprintDriverIface-admitted? iface) => #f)
        (check (DecodeBlueprintDriverIface-reason iface) => 'hot-gpu-budget-exceeded)
        (check (DecodeBlueprintDriverIface-op-count iface) => 0)))))
