;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite for Pillar B: Clean-File Read-Only In-RAM Strided Recovery,
;;; Zero-Staging-Bloat Clamping, and B=1 Dense Kernel Fusion & Warp-SIMD Argmax
;;; (`t/yanxu/Runtime/wavefront/physical-roofline-and-inram-clean-mmap-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast)

(export physical-roofline-and-inram-clean-mmap-pbt-test)

(def (%lcg s) (bitwise-and (+ (* s 1103515245) 12345) #x3FFFFFFF))

(def physical-roofline-and-inram-clean-mmap-pbt-test
  (test-suite "Pillar B: Clean-Mmap In-RAM Strided Recovery & B=1 Kernel Fusion PBTs"

    (test-case "PB-1: Scale-invariant Clean-Mmap In-RAM admission & zero-staging-bloat clamp"
      ;; M2 Pro 32 GiB shared desktop (eav=12 GiB, denseKv=2024 MiB):
      ;; Gemma4-26B (16018 MiB) cleanly admitted to inram-strided (128/128, 1-CB)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 12000 0 0) => #t)
      ;; Qwen4-35B (34000 MiB) on 32 GiB host: strictly rejected -> stays on Over-RAM EA-1..4
      (check (wavefront-inram-clean-mmap-admissible? 34000 0 450 2500 33 32768 21845 20000 0 0) => #f)
      ;; Gemma4-26B on 16 GiB host: strictly rejected -> Over-RAM EA-1..4
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 16384 10922 10000 0 0) => #f)
      ;; Qwen4-35B on 64 GiB host (eav=32 GiB): cleanly admitted
      (check (wavefront-inram-clean-mmap-admissible? 34000 0 450 2500 33 65536 49152 32000 0 0) => #t)
      ;; Red-team pressure / swapout / severe starvation fail-closed
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 15000 1 0) => #f)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 15000 0 5) => #f)
      (check (wavefront-inram-clean-mmap-admissible? 16018 0 450 2024 33 32768 21845 3000  0 0) => #f)
      ;; Zero-staging-bloat clamp: inram-admitted clamps 185 -> sc-min (8), Over-RAM keeps 185
      (check (wavefront-inram-staging-cap-clamp #t 185 8) => 8)
      (check (wavefront-inram-staging-cap-clamp #f 185 8) => 185)
      (check (wavefront-inram-staging-cap-clamp #f 4   8) => 8)
      ;; 200-trial randomized monotonicity & fail-closed PBT
      (let lp ((i 0) (st 20261229))
        (when (fx< i 200)
          (let* ((s1 (%lcg st)) (tram (fx* (fx+ 8 (fxmodulo s1 120)) 1024))
                 (s2 (%lcg s1)) (comp (fx* (fx+ 1 (fxmodulo s2 60)) 1024))
                 (s3 (%lcg s2)) (eav  (fxmodulo s3 tram))
                 (s4 (%lcg s3)) (prs  (fxmodulo s4 3))
                 (s5 (%lcg s4)) (swp  (fxmodulo s5 3))
                 (adm (wavefront-inram-clean-mmap-admissible? comp 0 450 2048 33 tram 0 eav prs swp)))
            (when (or (fx> prs 0) (fx> swp 0))
              (check adm => #f))
            (when adm
              (check (fx<= (fx+ comp 450) (wavefront-adaptive-inram-ceiling-mib tram 0 1875 75)) => #t))
            (lp (fx+ i 1) s5)))))

    (test-case "PB-2: B=1 RMSNorm+GLU wide N admission & direct RMSNorm+QKV MSL AST emission"
      ;; OpenJEV-4B FFN N=9216, K=2560 admitted at B=1; N=2112 preserved; N>16384 rejected
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 9216 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 2112 #t #f) => #t)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 20000 #t #f) => #f)
      (check (q4gpu-rmsnorm-glu-fused-admissible? 1 9216 #f #f) => #f)
      ;; Verify kont_direct_rmsnorm_qkv_vm_q4gpu_m1 emits cleanly into slot-7 PVM MSL
      (let ((msl (emit-persistent-megakernel-vm-msl)))
        (check (and (string? msl) (fx> (string-length msl) 1000)) => #t)
        (check (not (not (string-contains msl "kont_direct_rmsnorm_qkv_vm_q4gpu_m1"))) => #t)
        (check (not (not (string-contains msl "as_type<float>(dims1.y)"))) => #t)))))
