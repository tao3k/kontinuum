;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for `S-Tile-Lang` SRAM Lifetime Planner (`sram-lifetime.ss`),
;;; Automatic Non-16 Fractal Tail-Split (`tail-split.ss`), and Arbitrary-Shape
;;; Pareto Auto-Tuner (`npu-pareto.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export sram-lifetime-and-tail-split-pbt-test)

(def sram-lifetime-and-tail-split-pbt-test
  (test-suite "s-tile-lang-sram-lifetime-and-tail-split-pbt"

    (test-case "SRAM lifetime planner reuses disjoint UB intervals below 176 KiB ceiling"
      ;; Static sum = 1024 + 65536 + 65536 + 65536 = 197632 B (> 180224 B UB cap!),
      ;; but Prologue [0,1], Mainloop [2,3], Epilogue [4,5] are pairwise disjoint,
      ;; so lifetime reuse fits cleanly inside ~67 KiB!
      (let* ((bufs (list (make-checked-sram-live-buf 'ub_prologue 'ub 65536 0 1)
                         (make-checked-sram-live-buf 'ub_mainloop 'ub 65536 2 3)
                         (make-checked-sram-live-buf 'ub_epilogue 'ub 65536 4 5)
                         (make-checked-sram-live-buf 'l1_a        'l1 32768 1 3 double-buffer: 2)
                         (make-checked-sram-live-buf 'l0c_acc     'l0c 16384 1 4)))
             (plan (.call STileLang. .plan-sram-lifetimes bufs))
             (h    (sram-lifetime-receipt->hash plan)))
        (check (.@ plan admitted?) => #t)
        (check (sram-lifetime-plan-valid? plan) => #t)
        (check (> (.@ plan total-saved-bytes) 120000) => #t)
        (check (< (.@ plan total-peak-bytes) (.@ plan total-static-bytes)) => #t)
        (check (> (.@ plan compression-ratio) 1.5) => #t)
        (check (hash-ref h "admitted") => #t)
        ;; Verify single-source NPU CST decl emission
        (let ((decls (.call STileLang. .emit-sram-lifetime-decls plan)))
          (check (length decls) => 5))))

    (test-case "SRAM lifetime planner keeps overlapping live intervals strictly disjoint and rejects overflow"
      ;; Concurrent live UB buffers [0, 3] cannot share offsets
      (let* ((live-bufs (list (make-checked-sram-live-buf 'ub_a 'ub 16384 0 3)
                              (make-checked-sram-live-buf 'ub_b 'ub 16384 1 4)
                              (make-checked-sram-live-buf 'ub_c 'ub 16384 2 5)))
             (plan      (plan-sram-lifetimes live-bufs))
             (allocs    (.@ plan allocations))
             (a0        (list-ref allocs 0))
             (a1        (list-ref allocs 1))
             (a2        (list-ref allocs 2)))
        (check (.@ plan admitted?) => #t)
        (check (sram-lifetime-plan-valid? plan) => #t)
        (check (sram-bytes-overlap? (sram-placed-buf-offset a0) (sram-placed-buf-eff-bytes a0)
                                    (sram-placed-buf-offset a1) (sram-placed-buf-eff-bytes a1)) => #f)
        (check (sram-bytes-overlap? (sram-placed-buf-offset a1) (sram-placed-buf-eff-bytes a1)
                                    (sram-placed-buf-offset a2) (sram-placed-buf-eff-bytes a2)) => #f)
        ;; Distinct 256B UB bank groups for consecutive live triples
        (check (not (fx= (sram-placed-buf-bank-group a0) (sram-placed-buf-bank-group a1))) => #t)
        (check (not (fx= (sram-placed-buf-bank-group a1) (sram-placed-buf-bank-group a2))) => #t))
      ;; GPU shared pool reuse + arena decl emission
      (let* ((gbufs (list (make-checked-sram-live-buf 'smem_q 'shared 8192 0 1)
                          (make-checked-sram-live-buf 'smem_o 'shared 8192 2 3)))
             (gplan (plan-sram-lifetimes gbufs))
             (decls (emit-sram-lifetime-decls gplan lowering: MetalTileLowering.)))
        (check (.@ gplan admitted?) => #t)
        (check (.@ gplan total-peak-bytes) => 8192)
        (check (.@ gplan total-saved-bytes) => 8192)
        (check (length decls) => 3))
      ;; Hard overflow rejection (> 176 KiB simultaneous UB)
      (let* ((ov-bufs (list (make-checked-sram-live-buf 'ub_big1 'ub 100000 0 2)
                            (make-checked-sram-live-buf 'ub_big2 'ub 100000 0 2)))
             (ov-plan (plan-sram-lifetimes ov-bufs)))
        (check (.@ ov-plan admitted?) => #f)
        (check (.@ ov-plan reason) => 'sram-lifetime-pool-overflow)
        (check (memq 'ub (.@ ov-plan overflow-pools)) ? pair?)))

    (test-case "Non-16 fractal tail-split decomposes decode M=1,7, MoE M=37, and prefill S=1000 cleanly"
      (let ((p1    (.call STileLang. .plan-dim-tail-split 1 64))
            (p7    (.call STileLang. .plan-dim-tail-split 7 64))
            (p37   (.call STileLang. .plan-dim-tail-split 37 64))
            (p1000 (.call STileLang. .plan-dim-tail-split 1000 64))
            (p128  (.call STileLang. .plan-dim-tail-split 128 64)))
        (check (dim-tail-plan-main-tiles p1) => 0)
        (check (dim-tail-plan-tail-valid p1) => 1)
        (check (dim-tail-plan-tail-padded p1) => 16)
        (check (dim-tail-plan-pad-zeros p1) => 15)
        (check (dim-tail-plan-uflag-disable-required? p1) => #t)
        (check (dim-tail-plan-tail-padded p7) => 16)
        (check (dim-tail-plan-tail-padded p37) => 48)
        (check (dim-tail-plan-main-tiles p1000) => 15)
        (check (dim-tail-plan-tail-valid p1000) => 40)
        (check (dim-tail-plan-tail-padded p1000) => 48)
        (check (dim-tail-plan-pad-zeros p1000) => 8)
        (check (dim-tail-plan-has-tail? p128) => #f)
        (check (dim-tail-plan-tail-padded p128) => 0)
        (check (dim-tail-plan-uflag-disable-required? p128) => #f))
      (let* ((g3d (.call STileLang. .plan-gemm-tail-split 37 103 51 64 64 64))
             (gh  (tail-split-receipt->hash g3d)))
        (check (.@ g3d admitted?) => #t)
        (check (.@ g3d has-any-tail?) => #t)
        (check (.@ g3d zero-pad-0ulp-exact?) => #t)
        (check (.@ g3d uflag-disable-required?) => #t)
        (check (.@ g3d effective-m) => 48)
        (check (.@ g3d effective-n) => 112)
        (check (.@ g3d effective-k) => 64)
        (check (hash-ref gh "has_any_tail") => #t)))

    (test-case "Single-source non-16 GEMM (37x103x51) compiles & passes audits across all 5 backends"
      (let* ((asc-ast (.call STileLang. .emit-tail-split-gemm
                             AscendPipeTileLowering. 'kont_tail_gemm_37 37 103 51 64 64 64))
             (asc-cst (tile-kernel-ast->c-tree "ascend" asc-ast))
             (asc-src (c-tree->string asc-cst))
             (sram-r  (c-tree-audit-sram-pools asc-cst)))
        (check (c-tree-validate! asc-cst) => #t)
        (check (c-tree-audit-0ulp-clean? asc-cst) => #t)
        (check (c-tree-audit-npu-pipe-deadlock-free? asc-cst forbid-pipe-all?: #t) => #t)
        (check (c-tree-audit-npu-hygiene-clean? asc-cst) => #t)
        (check (npu-sram-pool-report-admitted? sram-r) => #t)
        (check (string-contains asc-src "DataCopyPad") ? number?)
        (check (string-contains asc-src "Mmad") ? number?)
        (check (string-contains asc-src "Fixpipe") ? number?)
        (check (string-contains asc-src "kont_uflag_mode = 0u") ? number?))
      (for-each
        (lambda (L)
          (let* ((ast (.call STileLang. .emit-tail-split-gemm L 'kont_tail_gemm_37 37 103 51 64 64 64))
                 (cst (tile-kernel-ast->c-tree (.@ L backend-id) ast)))
            (check (c-tree-validate! cst) => #t)
            (check (c-tree-audit-0ulp-clean? cst) => #t)))
        (list MetalTileLowering. CudaTileLowering. RocmTileLowering. VulkanTileLowering.)))

    (test-case "Pareto auto-tuner handles arbitrary decode M=1 & non-16 prefill S=1000 with SRAM lifetime reuse"
      (let* ((dec-rcpt (.call STileLang. .auto-tune-npu
                              (.o m-dim: 1 n-dim: 128 k-dim: 256
                                  quant-dtype: 'q4_0
                                  epilogue-vec: 'silu)))
             (dec-win  (.@ dec-rcpt winner))
             (pre-rcpt (.call STileLang. .auto-tune-npu
                              (.o m-dim: 1000 n-dim: 128 k-dim: 256
                                  quant-dtype: 'q4_0
                                  epilogue-vec: 'silu)))
             (pre-win  (.@ pre-rcpt winner)))
        (check (.@ dec-rcpt admitted?) => #t)
        (check (.@ dec-win has-tail?) => #t)
        (check (> (.@ dec-win sram-lifetime-saved-bytes) 0) => #t)
        (check (.@ pre-rcpt admitted?) => #t)
        (check (.@ pre-win has-tail?) => #t)
        (check (> (.@ pre-win mac-efficiency-pct) 95.0) => #t)
        (check (> (.@ pre-win sram-lifetime-saved-bytes) 0) => #t)))))
