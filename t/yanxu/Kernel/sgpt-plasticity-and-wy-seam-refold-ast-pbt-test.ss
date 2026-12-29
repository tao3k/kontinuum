;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` AST & Metal Compilation PBT Suite for:
;;;   - `mg_sgpt_gramian_outward_fault_gate`
;;;   - `mg_si_plasticity_lora_wy_epilogue`
;;;   - `mg_quaternary_wy_seam_refold`
;;; and mounting inside `lib_slot 1` (`emit-graph-hc-ssm-ast`).

(import :std/test
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects
                 MetalTileLowering. CudaTileLowering. RocmTileLowering.
                 AscendTileLowering. VulkanTileLowering.
                 tile-kernel-ast->c-tree c-tree-validate! c-tree->string)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sgpt-plasticity-tiles
                 emit-sgpt-plasticity-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-hc-ssm-algebra
                 emit-graph-hc-ssm-ast))

(export sgpt-plasticity-and-wy-seam-refold-ast-pbt-test)

(def (%str-has? hay needle)
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (> nl 0) (<= nl hl)
         (let lp ((i 0))
           (cond ((> (+ i nl) hl) #f)
                 ((string=? (substring hay i (+ i nl)) needle) #t)
                 (else (lp (+ i 1))))))))

(def sgpt-plasticity-and-wy-seam-refold-ast-pbt-test
  (test-suite "5-Backend S-Tile-Lang SGPT, SI-Plasticity & Chunked-WY Seam Refold"

    (test-case "1. All 3 kernels validate & emit cleanly across Metal / CUDA / ROCm / Ascend / Vulkan"
      (let ((backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "ascend" AscendTileLowering.)
                            (cons "vulkan" VulkanTileLowering.))))
        (for-each
          (lambda (be)
            (let* ((bid (car be))
                   (L   (cdr be))
                   (ks  (emit-sgpt-plasticity-tiles-ast L)))
              (check (length ks) => 3)
              (for-each
                (lambda (k)
                  (let* ((ct (tile-kernel-ast->c-tree bid k))
                         (_v (c-tree-validate! ct))
                         (src (c-tree->string ct)))
                    (check (string? src) => #t)
                    (check (> (string-length src) 80) => #t)))
                ks)))
          backends)))

    (test-case "2. Standalone Metal msl-unit rendering contains all 3 kernels with canonical C operators"
      (let ((msl (render-msl-ast
                   (cons 'msl-unit
                         (append '((include "<metal_stdlib>") (using metal))
                                 (emit-sgpt-plasticity-tiles-ast MetalTileLowering.))))))
        (check (%str-has? msl "mg_sgpt_gramian_outward_fault_gate") => #t)
        (check (%str-has? msl "mg_si_plasticity_lora_wy_epilogue")  => #t)
        (check (%str-has? msl "mg_quaternary_wy_seam_refold")       => #t)
        (check (%str-has? msl "bit-and") => #f)))

    (test-case "3. All 3 kernels are mounted directly into lib_slot 1 emit-graph-hc-ssm-ast"
      (let* ((all-ks (emit-graph-hc-ssm-ast))
             (names  (map (lambda (k) (and (pair? k) (pair? (cdr k)) (cadr k))) all-ks)))
        (check (if (memq 'mg_sgpt_gramian_outward_fault_gate names) #t #f) => #t)
        (check (if (memq 'mg_si_plasticity_lora_wy_epilogue names)  #t #f) => #t)
        (check (if (memq 'mg_quaternary_wy_seam_refold names)       #t #f) => #t)))))
