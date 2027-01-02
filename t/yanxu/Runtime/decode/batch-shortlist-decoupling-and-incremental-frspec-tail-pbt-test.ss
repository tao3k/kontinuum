;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT: Batch-Decoupled Coverage-Exact Target LM-Head Shortlist Admission
;;; & Incremental 5-Backend `tn_base` Tile-Sliced FR-Spec Tail Repack.

(import :std/test
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-frspec-and-topk-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree c-tree->string)
        (only-in :clan/poo/object .call))

(export batch-shortlist-decoupling-and-incremental-frspec-tail-pbt-test)

(def (%str-contains? hay needle) => :boolean
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (fx> nl hl)
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nl) hl) #f)
          ((string=? (substring hay i (fx+ i nl)) needle) #t)
          (else (lp (fx+ i 1))))))))

(def batch-shortlist-decoupling-and-incremental-frspec-tail-pbt-test
  (test-suite "Batch-Decoupled Target Shortlist & Incremental tn_base FR-Spec Tail PBT"

    (test-case "B<=1 ALWAYS rejects target shortlist while B>=2 admits coverage-exact shortlist"
      (for-each
        (lambda (b)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 0 #f #f #t #f 88064 262144) => #f)
          (check (dflash-target-lmhead-batch-shortlist-admissible? b 0 #f #f #t #t 49152 262144) => #f))
        '(0 1))
      (for-each
        (lambda (b)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 0 #f #f #t #f 88064 262144) => #t)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 1 #f #f #t #f 88064 262144) => #t)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 2 #f #f #t #f 88064 262144) => #f)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 0 #t #f #t #f 88064 262144) => #f)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 0 #f #t #t #f 88064 262144) => #f)
          (check (dec.target-lmhead-batch-shortlist-admissible? b 0 #f #f #t #f 49152 262144) => #f))
        '(2 4 8 16)))

    (test-case "Incremental tn_base slice plan preserves head immutability and full tail coverage"
      (let* ((k-fr   88064)
             (k-head (dec.frspec-dynamic-head-size k-fr)))
        (check k-head => 86016)
        (let-values (((tb gx) (dec.frspec-pack-slice-plan k-fr k-head #t)))
          (check tb => 2688)
          (check gx => 64)
          (check (fx* tb 32) => k-head)
          (check (>= (fx* (fx+ tb gx) 32) k-fr) => #t)
          (check (fx* 43 gx) => (fxquotient (fx+ k-fr 31) 32)))
        (let-values (((tb0 gx0) (dflash-frspec-pack-slice-plan k-fr k-head #f)))
          (check tb0 => 0)
          (check gx0 => 2752)))
      ;; Unaligned k-head falls back cleanly to full pack
      (let-values (((tb gx) (dec.frspec-pack-slice-plan 88064 86000 #t)))
        (check tb => 0)
        (check gx => 2752)))

    (test-case "Both FR-Spec tile-pack kernels lower with tn_base across all 5 GPU/NPU backends"
      (let ((backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "vulkan" VulkanTileLowering.)
                            (cons "ascend" AscendTileLowering.))))
        (for-each
          (lambda (bp)
            (let* ((bid (car bp))
                   (L   (cdr bp))
                   (c4  (c-tree->string (tile-kernel-ast->c-tree bid (.call DFlashFrSpecPackQ4GpuOp. .emit-ast L))))
                   (c6  (c-tree->string (tile-kernel-ast->c-tree bid (.call DFlashFrSpecPackQ6KToQ4GpuOp. .emit-ast L)))))
              (check (%str-contains? c4 "mg_dflash_pack_frspec_q4gpu") => #t)
              (check (%str-contains? c4 "tn_base") => #t)
              (check (%str-contains? c6 "mg_dflash_pack_frspec_q6k_q4gpu") => #t)
              (check (%str-contains? c6 "tn_base") => #t)))
          backends)))))
