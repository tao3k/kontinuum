;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT: Double-Buffered `stage-slot = 0/1` Dyadic Prefill `ind-cache` Closure &
;;; Wide-Output-Tile `Q4_K` Amortization (`BN=32, BK=128` Linear & `BN=64` SwiGLU).

(import :std/test
        (prefix-in :tao3k/kontinuum/std/decoding/objects dec.)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-cost-model
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/profiles/platforms/objects
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree c-tree->string)
        (only-in :clan/poo/object .@ .call))

(export stage-slot-closure-and-wide-tile-amortization-pbt-test)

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

(def stage-slot-closure-and-wide-tile-amortization-pbt-test
  (test-suite "Stage-Slot Closure & Wide-Output-Tile Q4_K Amortization PBT"

    (test-case "In-RAM dyadic prefill stage slots cover both ping-pong buffers {0, 1}"
      (check (dec.inram-ind-cache-prefill-stage-slots #t) => '(0 1))
      (check (dec.inram-ind-cache-prefill-stage-slots #f) => '(0))
      (check (dec.inram-prefill-slot-closure-complete? #t #t #t) => #t)
      (check (dec.inram-prefill-slot-closure-complete? #t #t #f) => #f)
      (check (dec.inram-prefill-slot-closure-complete? #t #f #t) => #f)
      (check (dec.inram-prefill-slot-closure-complete? #f #t #f) => #t)
      (let ((slots (dec.inram-ind-cache-prefill-stage-slots #t)))
        (do ((n 1 (fx+ n 1))) ((fx> n 31))
          (let ((chunks (dec.dyadic-small-delta-prefill-chunks #t n)))
            (let lp ((cs chunks) (idx 0))
              (when (pair? cs)
                (let ((sl (dec.inram-prefill-chunk-stage-slot idx)))
                  (check (if (memv sl slots) #t #f) => #t)
                  (check (dec.inram-ind-cache-prefill-width? #t (car cs)) => #t))
                (lp (cdr cs) (fx+ idx 1))))))))

    (test-case "BN=32 BK=128 4-warp Q4_K linear verify tile fits 3 TGs/core and lowers cleanly on all 5 backends"
      (check (tile-solver-q4k-bk128-bn32-sram-bytes 8 32 128 4) => 10560)
      (check (fxquotient 32768 (tile-solver-q4k-bk128-bn32-sram-bytes 8 32 128 4)) => 3)
      (check (tile-solver-q4k-bk128-bn32-admissible? 8 32 128 4 2560) => #t)
      (check (tile-solver-q4k-bk128-bn32-admissible? 8 32 128 4 2816) => #t)
      (check (tile-solver-q4k-bk128-bn32-admissible? 8 16 128 4 2560) => #f)
      (check (tile-solver-q4k-bk128-bn32-admissible? 8 32 128 4 704)  => #f)
      (let ((ops (filter (lambda (op)
                           (string=? (.@ op pso-name) "mg_qmm_pk_v8_f32_q4_k_bk128_bn32"))
                         +paired-k-verify-op-catalog+))
            (backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "vulkan" VulkanTileLowering.)
                            (cons "ascend" AscendTileLowering.))))
        (check (length ops) => 1)
        (for-each
          (lambda (op)
            (check (.@ op bn) => 32)
            (check (.@ op bk) => 128)
            (check (.@ op warps) => 4)
            (check (.@ op accum-prec) => 'fp32-zero-ulp)
            (check (.@ op split-k-warps?) => #f)
            (check (.@ op sram-bytes) => 10560)
            (for-each
              (lambda (bp)
                (let* ((bid (car bp))
                       (L   (cdr bp))
                       (src (c-tree->string (tile-kernel-ast->c-tree bid (.call op .emit-ast L)))))
                  (check (%str-contains? src (.@ op pso-name)) => #t)
                  (check (%str-contains? src "sub_r") => #f)))
              backends))
          ops)))

    (test-case "Narrow BN=16 TG penalty selects BN=32 BK=128 for Q4_K LINEAR and BN=64 for Q4_K SwiGLU"
      (check (tile-solver-narrow-bn16-tg-penalty #t 16 1 2560) => 1.20)
      (check (tile-solver-narrow-bn16-tg-penalty #t 16 2 2048) => 1.50)
      (check (tile-solver-narrow-bn16-tg-penalty #t 32 1 2560) => 1.0)
      (check (tile-solver-narrow-bn16-tg-penalty #t 64 2 2048) => 1.0)
      (check (tile-solver-narrow-bn16-tg-penalty #t 16 1 512)  => 1.0)
      (check (tile-solver-narrow-bn16-tg-penalty #f 16 2 2048) => 1.0)
      (let* ((prof (.@ (active-machine-profile) hardware))
             (p8-lin (solve-tile-dispatch-plan prof 'linear 'q4_k 8 2560 2560 #t #f))
             (p8-glu (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 8 2048 2560 #t #f))
             (p4-glu (solve-tile-dispatch-plan prof 'gated-linear-unit 'q4_k 4 2048 2560 #t #f))
             (p8-q6k (solve-tile-dispatch-plan prof 'linear 'q6_k 8 2560 2560 #t #f)))
        (check (and p8-lin (tile-dispatch-plan-pso-name p8-lin)) => "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")
        (check (and p8-glu (tile-dispatch-plan-pso-name p8-glu)) => "mg_glu_pk_v8_f32_q4_k")
        (check (and p4-glu (not (string=? (tile-dispatch-plan-pso-name p4-glu) "mg_glu_pk_v8_f16_q4_k_bk128"))) => #t)
        (check (and p8-q6k (tile-dispatch-plan-pso-name p8-q6k)) => "mg_qmm_pk_v8_f16_q6_k_bk128")))))
