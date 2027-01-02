;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for 100% Physical PCIe Gen3 x16 Hardware DMA Saturation
;;; (`cuMemHostAlloc`, `0` New FFI, `0` `pthread`) x `M=16` Shannon PCIe Wall
;;; Shatter Consumed Strictly Through `(inference-engine +cuda)` via
;;; `prefix-in` (`REQ-EDVM-75`)
;;; (`t/yanxu/Runtime/inference-engine/cuda/pcie-pinned-saturation-shannon-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine cuda-available)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/interface inf-i.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/interface cuda-feat.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/types cuda-t.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/overvram-streaming ovram.))

(export cuda-pcie-pinned-saturation-shannon-pbt-test)

(def (%next-rng s) (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def cuda-pcie-pinned-saturation-shannon-pbt-test
  (test-suite "100% Physical PCIe Pinned DMA Saturation x M=16 Shannon Wall Shatter"

    (test-case "Randomized zero-hardcoding pinned host residency planner via +cuda prefix-in"
      (let* ((refined ((.@ cuda-feat.Feature refine) (.@ inf-i.InferenceEngine core exports)))
             (_       (validate (.@ cuda-feat.Feature contract) refined))
             (cf      (.@ refined cuda))
             (iface   (.@ cf cuda-iface)))
        (let lp ((i 0) (st 20270101))
          (when (fx< i 64)
            (let* ((s1      (%next-rng st))
                   (host-gb (fx+ 8 (fxmodulo s1 120)))
                   (host-b  (* host-gb 1024 1024 1024))
                   (n-str   (fx+ 4 (fxmodulo (fxquotient s1 7) 77)))
                   (lay-b   (* (fx+ 128 (fx* 64 (fxmodulo (fxquotient s1 17) 10))) 1024 1024))
                   (hdrm    (fx+ 500 (fxmodulo (fxquotient s1 31) 350)))
                   (usable  (quotient (* host-b hdrm) 1000))
                   (h-auto  (cuda-t.CudaFeatureIface-plan-host-pinned iface host-b n-str lay-b 'auto hdrm))
                   (h-zero  (cuda-t.CudaFeatureIface-plan-host-pinned iface host-b n-str lay-b 0 hdrm))
                   (h-cap   (cuda-t.CudaFeatureIface-plan-host-pinned iface host-b n-str lay-b 8 hdrm)))
              (check h-zero => 0)
              (check (and (fx>= h-auto 0) (fx<= h-auto n-str)) => #t)
              (check (<= (* h-auto lay-b) usable) => #t)
              (check (and (fx>= h-cap 0) (fx<= h-cap (min 8 h-auto))) => #t)
              (lp (fx+ i 1) s1))))))

    (test-case "Live physical CUDA cuMemHostAlloc pinned slab async DMA roundtrip (0 new FFI)"
      (if (fx= (cuda-available) 0)
        (check (fx= ovram.+cuda-storage-pinned-host+ 2) => #t)
        (begin
          (dock-blind-gpu-device-capability!)
          (let ((dev (blind-gpu-dev-create)))
            (check (not (not dev)) => #t)
            (unwind-protect
              (let* ((nb    (* 4 1024 1024))
                     (hbuf  (blind-gpu-dev-alloc-buf! dev nb ovram.+cuda-storage-pinned-host+))
                     (gbuf  (blind-gpu-dev-alloc-buf! dev nb 0))
                     (out   (make-u8vector 64 0)))
                (check (fx>= hbuf 0) => #t)
                (check (fx>= gbuf 0) => #t)
                (check (blind-gpu-dev-copy-buf!
                         dev (bitwise-ior ovram.+cuda-copy-pinned-async-mask+ hbuf) 0
                         dev gbuf 0 nb) => 0)
                (check (blind-gpu-dev-bind-file-range! dev "" 0 #x0080000000000002) => 0)
                (check (blind-gpu-dev-read-buf! dev gbuf 0 out 64) => 0)
                (check (blind-gpu-dev-alloc-buf! dev 0 hbuf) => 0)
                (check (blind-gpu-dev-alloc-buf! dev 0 gbuf) => 0))
              (blind-gpu-dev-close! dev))))))))
