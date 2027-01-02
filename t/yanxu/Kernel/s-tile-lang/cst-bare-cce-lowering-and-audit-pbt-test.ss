;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Direction A Red/Blue & Real-CST Verification Suite:
;;;   1. Real cross-backend CST emitters (`emit-chunked-vec` with repeat<=240 &
;;;      tail mask restore, `emit-softmax-exp2-poly`, `emit-silu-vrec-nr`,
;;;      `emit-vnchwconv-pingpong` VA0..3/VA4..7, single-source `emit-staggered-ub-decls`)
;;;   2. Real CST static verifier adversarial rejections in `compiler/abi/c/npu-audit.ss`
;;;      (`npu-repeat-counter-wraparound`, `npu-tail-mask-leak`,
;;;       `npu-dma-bounds-exceeded`, `npu-va-register-burst-race`)
;;;   3. Real CST-instruction-derived Unfused vs. Fused benchmark + `PIPE_S` metrics

(export cst-bare-cce-lowering-and-audit-pbt-test)

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(def (%has-str? hay needle)
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nlen) hlen) #f)
            ((string=? (substring hay i (fx+ i nlen)) needle) #t)
            (else (lp (fx+ i 1)))))))

(def (%has-violation? rep kind)
  (let lp ((xs rep))
    (and (pair? xs) (or (eq? (caar xs) kind) (lp (cdr xs))))))

(def cst-bare-cce-lowering-and-audit-pbt-test
  (test-suite "S-Tile-Lang Direction A: Real CST Lowering, Static Audits & CST Event-DAG Benchmark"

    (test-case "1. Real Cross-Backend CST Emitters (Chunked Repeat<=240, exp2_poly, vrec+NR, VA Ping-Pong, UB Decls)"
      (let* ((La AscendPipeTileLowering.)
             (Lm MetalTileLowering.)
             (Lc CudaTileLowering.)
             ;; 20000 elems = 312 full repeats (chunks: 240 + 72) + 32 tail elems!
             (ub-lay (.call STileLang. .allocate-staggered-ub
                            '((ub_in . 4096) (ub_out . 4096) (ub_tmp . 4096) (ub_rec . 4096))))
             (ub-decls (.call STileLang. .emit-staggered-ub-decls ub-lay))
             (npu-body
               (append
                 ub-decls
                 (.call STileLang. .emit-chunked-vec La 'vadd 'ub_out 'ub_in 'ub_tmp 20000)
                 (.call STileLang. .emit-softmax-exp2-poly La 'ub_out 'ub_in 'ub_tmp 'ub_rec 512)
                 (.call STileLang. .emit-silu-vrec-nr La 'ub_out 'ub_in 'ub_rec 512)
                 (.call STileLang. .emit-vnchwconv-pingpong La 'va_d 'va_s 1 0 0 0 drain-prev?: #f)
                 (.call STileLang. .emit-vnchwconv-pingpong La 'va_d 'va_s 1 0 0 1 drain-prev?: #f)
                 (.call STileLang. .emit-vnchwconv-pingpong La 'va_d 'va_s 1 0 0 2 drain-prev?: #t)
                 (.call STileLang. .emit-vnchwconv-pingpong La 'va_d 'va_s 1 0 0 3 drain-prev?: #t)
                 (list (.call La .pipe-flag-wait 'PIPE_V 'PIPE_S 0)
                       (.call La .pipe-flag-wait 'PIPE_V 'PIPE_S 1))))
             (npu-ast (.call La .kernel-npu-bulk 'real_bare_cce_primitives
                             (tile-args La ((ro float X 0) (rw float Y 1)))
                             npu-body))
             (npu-cst (.call STileLang. .lower-cst "ascend" npu-ast))
             (npu-src (.call STileLang. .render-cst npu-cst))
             ;; Same exp2_poly & silu primitives lowered to Metal & CUDA SIMT!
             (msl-ast (.call Lm .kernel-1d 'real_simt_exp2_silu
                             (tile-args Lm ((ro float X 0) (rw float Y 1)))
                             (append (.call STileLang. .emit-softmax-exp2-poly Lm 'Y 'X 'X 'Y 256)
                                     (.call STileLang. .emit-silu-vrec-nr Lm 'Y 'X 'Y 256))))
             (msl-cst (.call STileLang. .lower-cst "metal" msl-ast))
             (msl-src (.call STileLang. .render-cst msl-cst))
             (cu-ast  (.call Lc .kernel-1d 'real_cuda_exp2_silu
                             (tile-args Lc ((ro float X 0) (rw float Y 1)))
                             (append (.call STileLang. .emit-softmax-exp2-poly Lc 'Y 'X 'X 'Y 256)
                                     (.call STileLang. .emit-silu-vrec-nr Lc 'Y 'X 'Y 256))))
             (cu-cst  (.call STileLang. .lower-cst "cuda" cu-ast))
             (cu-src  (.call STileLang. .render-cst cu-cst)))
        ;; Certify ALL 3 generated CSTs cleanly
        (.call STileLang. .validate-cst! npu-cst)
        (.call STileLang. .validate-cst! msl-cst)
        (.call STileLang. .validate-cst! cu-cst)
        (check (.call STileLang. .audit-0ulp? npu-cst) => #t)
        (check (.call STileLang. .audit-npu-hygiene? npu-cst) => #t)
        (check (.call STileLang. .audit-npu-pipe? npu-cst) => #t)
        ;; Verify real emitted AscendC code contains auto-chunked 240u, 72u, mask restore,
        ;; exp2_poly (vconv_f322s32r/vshl), vrec, VA0/VA4 ping-pong, and >=1024 UB base!
        (check (%has-str? npu-src "240u") => #t)
        (check (%has-str? npu-src "72u") => #t)
        (check (%has-str? npu-src "set_vector_mask") => #t)
        (check (%has-str? npu-src "vconv_f322s32r") => #t)
        (check (%has-str? npu-src "vshl") => #t)
        (check (%has-str? npu-src "vrec") => #t)
        (check (%has-str? npu-src "scatter_vnchwconv_b16(VA0") => #t)
        (check (%has-str? npu-src "scatter_vnchwconv_b16(VA4") => #t)
        (check (%has-str? npu-src "1024ul") => #t)
        ;; Verify SIMT Metal (`exp2` + `exp`) & CUDA (`exp2f` + `expf`) emission
        (check (%has-str? msl-src "exp2(") => #t)
        (check (%has-str? msl-src "exp(") => #t)
        (check (%has-str? msl-src "exp2f(") => #f)
        (check (%has-str? cu-src  "exp2f(") => #t)
        (check (%has-str? cu-src  "expf(") => #t)))

    (test-case "2. Red-Team Adversarial CST Audits in compiler/abi/c/npu-audit.ss (4 Bug Classes)"
      (let* ((La AscendPipeTileLowering.)
             (mk-cst
               (lambda (nm stmts)
                 (.call STileLang. .lower-cst "ascend"
                        (.call La .kernel-npu-bulk nm
                               (tile-args La ((ro float X 0) (rw float Y 1)))
                               stmts))))
             ;; Red 1: (uint8_t)256 repeat counter wraparound
             (c-wrap (mk-cst 'bad_repeat_wrap
                             (list `(call-stmt vadd ub_o ub_a ub_b (u 256) (u 1) (u 1) (u 1) (u 8) (u 8) (u 8)))))
             ;; Red 2: tail set_vector_mask leak without ~0ULL restore
             (c-mask (mk-cst 'bad_mask_leak
                             (list `(call-stmt set_vector_mask (ul 0) (ul 15))
                                   `(call-stmt vadd ub_o ub_a ub_b (u 1) (u 1) (u 1) (u 1) (u 8) (u 8) (u 8)))))
             ;; Red 3: DMA len > 32768 B & rightPad > 31
             (c-dma  (mk-cst 'bad_dma_bounds
                             (list `(call-stmt copy_gm_to_ubuf_align_b32 ub_a X (u 0) (u 1) (u 65536) (u 0) (u 40) (u 0) (u 0)))))
             ;; Red 4: Consecutive scatter_vnchwconv_b16 on VA0 without PIPE_V->PIPE_S WaitFlag drain
             (c-va   (mk-cst 'bad_va_race
                             (list `(call-stmt scatter_vnchwconv_b16 VA0 VA2 (u 1) (u 0) (u 0))
                                   `(call-stmt scatter_vnchwconv_b16 VA0 VA2 (u 1) (u 0) (u 0))
                                   (.call La .pipe-flag-set 'PIPE_V 'PIPE_S 0)
                                   (.call La .pipe-flag-wait 'PIPE_V 'PIPE_S 0)))))
        (check (%has-violation? (c-tree-audit-npu-hygiene-report c-wrap) 'npu-repeat-counter-wraparound) => #t)
        (check (%has-violation? (c-tree-audit-npu-hygiene-report c-mask) 'npu-tail-mask-leak) => #t)
        (check (%has-violation? (c-tree-audit-npu-hygiene-report c-dma)  'npu-dma-bounds-exceeded) => #t)
        (check (%has-violation? (c-tree-audit-npu-hygiene-report c-va)   'npu-va-register-burst-race) => #t)))

    (test-case "3. Real CST-Instruction-Derived Unfused vs. Fused Benchmark + PIPE_S Metrics"
      (let* ((r910b (.call STileLang. .benchmark-cst-fused physics: Ascend910BPhysics.))
             (r910c (.call STileLang. .benchmark-cst-fused physics: Ascend910CPhysics.)))
        (for-each
          (lambda (r)
            ;; Every single emitted CST (4 unfused + 2 fused) passed ALL static audits!
            (check (.@ r admitted?) => #t)
            (check (.@ r reason) => 'all-csts-certified)
            ;; Strict real CST instruction & byte reductions (zero magic multipliers!)
            (check (< (.@ r fused-hbm-bytes) (.@ r unfused-hbm-bytes)) => #t)
            (check (< (.@ r fused-launches) (.@ r unfused-launches)) => #t)
            (check (< (.@ r fused-vec-trans-ops) (.@ r unfused-vec-trans-ops)) => #t)
            (check (< (.@ r fused-total-us) (.@ r unfused-total-us)) => #t)
            (check (> (.@ r cst-verified-speedup) 1.5) => #t))
          (list r910b r910c))))))
