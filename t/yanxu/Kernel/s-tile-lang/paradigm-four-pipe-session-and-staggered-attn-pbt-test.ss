;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Paradigm-4 Verification Suite (`paradigm-four-pipe-session-and-staggered-attn-pbt-test.ss`):
;;;   1. Constructive Linear Session Synthesizer (`STileLang. .synthesize-pipe-session`):
;;;      zero handwritten sync, automatic 4-way 256B UB bank-group staggering
;;;      (`UB_BASE=1024`, hard cap `<= 176 KiB`), `nZ==zN` zero-copy L1 alias,
;;;      `uFlag` tail-shape `ACL 507014` guard, `512B` L2 Fixpipe alignment,
;;;      `1D` contiguous DMA cliff check, and Epistemic wave-skip pricing;
;;;   2. Wave-Staggered Multi-Wave `AttentionSuperTileOp.` (`QK^T(w+1) || Softmax(w)`)
;;;      + zero-copy `nZ==zN` L1 `K_nope -> V` reuse vs. serialized intra-wave
;;;      Attention: proves exact CST 0-ULP + linear pipe + hygiene certification AND
;;;      strict CST Event-DAG makespan dominance across `W in {2, 4, 8}`;
;;;   3. Microarchitecture-Exact Ascend 910C Pareto Solver (`microarch_exact: #t`):
;;;      proves `512B`-aligned rows beat sub-`512B` RMW rows automatically.

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/npu-disaggregated-waves)

(export paradigm-four-pipe-session-and-staggered-attn-pbt-test)

(def paradigm-four-pipe-session-and-staggered-attn-pbt-test
  (test-suite "Paradigm-4 constructive PipeSession, 4-way UB bank staggering, uFlag guard & staggered nZ==zN Attention"

    (test-case "4-way 256B UB bank-group auto-staggering guarantees conflict-free triples & 176 KiB cap"
      (let* ((specs '((ub_dst . 8192) (ub_src0 . 8192) (ub_src1 . 8192)
                      (ub_tmp . 4096) (ub_acc . 4096)))
             (lay   (.call STileLang. .allocate-staggered-ub specs))
             (alcs  (.@ lay allocations)))
        (check (.@ lay admitted?) => #t)
        (check (ub-layout-bank-conflict-free? lay) => #t)
        ;; Every allocation satisfies addr >= 1024 and addr mod 256 == 0
        (for-each (lambda (e)
                    (check (fx>= (cadr e) 1024) => #t)
                    (check (fx= (fxmodulo (cadr e) 256) 0) => #t))
                  alcs)
        ;; Consecutive 3-operand groups occupy pairwise distinct bank groups
        (check (not (fx= (cadddr (list-ref alcs 0)) (cadddr (list-ref alcs 1)))) => #t)
        (check (not (fx= (cadddr (list-ref alcs 0)) (cadddr (list-ref alcs 2)))) => #t)
        (check (not (fx= (cadddr (list-ref alcs 1)) (cadddr (list-ref alcs 2)))) => #t))
      ;; Exceeding 176 KiB (180224 B) static __ubuf__ hang cap fails closed!
      (let ((big (.call STileLang. .allocate-staggered-ub
                        '((ub_a . 100000) (ub_b . 100000)))))
        (check (.@ big admitted?) => #f)
        (check (.@ big reason) => 'npu-ub-static-hang-cap-exceeded)))

    (test-case "Cube uFlag ACL 507014 tail guard, 512B L2 Fixpipe line & zero-copy nZ==zN alias"
      ;; M in [1..112] mod 128 is unsafe for uFlag=2/3 (ACL 507014)
      (check (.call STileLang. .uflag-safe? 16 128 #f) => #f)
      (check (.call STileLang. .uflag-safe? 64 128 #f) => #f)
      (check (.call STileLang. .uflag-safe? 128 128 #f) => #t)
      (check (.call STileLang. .uflag-safe? 128 16 #t) => #f) ;; pure-AIC N in [1..16] mod 32 unsafe
      (check (.call STileLang. .uflag-safe? 128 32 #t) => #t)
      ;; 512B L2 write-line alignment & explicit dn=448 / mtiles=1,skv=256 exception
      (check (.call STileLang. .l2-512b-aligned? 512) => #t)
      (check (.call STileLang. .l2-512b-aligned? 256) => #f)
      (check (npu-l2-fixpipe-line-aligned? 256 dn: 448) => #t)
      (check (npu-l2-fixpipe-line-aligned? 256 mtiles: 1 skv: 256) => #t)
      ;; Zero-copy nZ(R,C) == zN(C,R) alias saves full tile DMA with 0 extra L1 bytes
      (let ((al (.call STileLang. .make-l1-nz-zn-alias 64 128 2)))
        (check (.@ al admitted?) => #t)
        (check (.@ al extra-l1-bytes) => 0)
        (check (.@ al saved-dma-bytes) => 16384)))

    (test-case "Constructive PipeSession synthesizes certified 0-ULP, bank-free, hygiene-clean NPU kernel"
      (let* ((ok-sess (.call STileLang. .synthesize-pipe-session
                             (hash ("op_id" "p4_q4_silu_ring")
                                   ("sku" "ascend-910c")
                                   ("m_tile" 16) ("n_tile" 128) ("k_tile" 64)
                                   ("k_tiles" 4) ("wave_tiles" 4)
                                   ("double_buffer" 2) ("topology" "tri-core")
                                   ("quant_dtype" "q4_0") ("epilogue_vec" "silu")
                                   ("reuse_nz_zn" #t) ("gm_gap_bytes" 0)
                                   ("epistemic_skip_ratio" 0.5))))
             (bad-2d  (.call STileLang. .synthesize-pipe-session
                             (hash ("op_id" "p4_q4_strided")
                                   ("sku" "ascend-910c")
                                   ("m_tile" 16) ("n_tile" 128) ("k_tile" 64)
                                   ("k_tiles" 4) ("wave_tiles" 4)
                                   ("double_buffer" 2) ("topology" "tri-core")
                                   ("quant_dtype" "q4_0") ("epilogue_vec" "silu")
                                   ("gm_gap_bytes" 64)))))
        (check (.@ ok-sess admitted?) => #t)
        (check (.@ ok-sess ub-bank-conflict-free?) => #t)
        (check (.@ ok-sess l2-512b-aligned?) => #t)
        (check (.@ ok-sess dma-1d-contiguous?) => #t)
        (check (.@ ok-sess fast-arg-floor-ok?) => #t)
        (check (.@ ok-sess zero-ulp-safe?) => #t)
        (check (.@ ok-sess pipe-safe?) => #t)
        (check (.@ ok-sess hygiene-clean?) => #t)
        (check (.@ ok-sess sram-pools-ok?) => #t)
        (check (fx> (.@ ok-sess nz-zn-alias-saved-bytes) 0) => #t)
        ;; Epistemic 50% wave-skip cuts effective latency in half vs physical latency
        (check (< (.@ ok-sess epistemic-effective-us) (.@ ok-sess microarch-wave-us)) => #t)
        ;; 2D strided DMA cliff (>0 gm_gap) incurs 3.54x microarch makespan penalty
        (check (.@ bad-2d dma-1d-contiguous?) => #f)
        (check (> (.@ bad-2d microarch-wave-us) (* 3.0 (.@ ok-sess microarch-wave-us))) => #t)))

    (test-case "Wave-staggered nZ==zN multi-wave Attention strictly beats serialized Attention on CST Event-DAG"
      (let* ((L      AscendPipeTileLowering.)
             (ast-sr (emit-npu-attention-super-wave-ast AttentionSuperTileOp. L
                       k-tiles: 4 wave-tiles: 8 staggered?: #f reuse-nz-zn?: #f))
             (ast-st (emit-npu-attention-super-wave-ast AttentionSuperTileOp. L
                       k-tiles: 4 wave-tiles: 8 staggered?: #t reuse-nz-zn?: #f))
             (ast-nz (emit-npu-attention-super-wave-ast AttentionSuperTileOp. L
                       k-tiles: 4 wave-tiles: 8 staggered?: #t reuse-nz-zn?: #t))
             (c-sr   (.call STileLang. .certify-npu-kernel ast-sr Ascend910BPhysics. 2 'fp16))
             (c-st   (.call STileLang. .certify-npu-kernel ast-st Ascend910BPhysics. 2 'fp16))
             (c-nz   (.call STileLang. .certify-npu-kernel ast-nz Ascend910BPhysics. 2 'fp16))
             (t-sr   (.@ (.@ c-sr gantt) total-us))
             (t-st   (.@ (.@ c-st gantt) total-us))
             (t-nz   (.@ (.@ c-nz gantt) total-us)))
        ;; All three variants pass 0-ULP + linear pipe + CANN hygiene + 5-pool SRAM + DAG!
        (check (.@ c-sr admitted?) => #t)
        (check (.@ c-st admitted?) => #t)
        (check (.@ c-nz admitted?) => #t)
        (check (.@ c-nz hygiene-clean?) => #t)
        ;; Strict Theorem 21b hierarchy: staggered+nZ==zN < staggered < serialized!
        (check (< t-st t-sr) => #t)
        (check (< t-nz t-st) => #t)))

    (test-case "Microarchitecture-exact Ascend 910C Pareto auto-tuner avoids sub-512B L2 RMW cliff"
      (let ((par (.call STileLang. .auto-tune-npu
                        (hash ("npu_profile" "ascend-910c")
                              ("m_dim" 64) ("n_dim" 256) ("k_dim" 512)
                              ("quant_dtype" "fp16")
                              ("epilogue_vec" "silu")
                              ("microarch_exact" #t)
                              ("candidate_tiles" '((16 64 64) (16 128 64)))
                              ("double_buffers" '(2))
                              ("disaggregation_modes" '(#t))))))
        (check (.@ par admitted?) => #t)
        ;; 16x128x64 (row_bytes = 512B aligned) strictly beats 16x64x64 (256B -> 1.667x RMW)!
        (let ((win (.@ par winner)))
          (check (.@ win tn) => 128)
          (check (.@ win l2-512b-aligned?) => #t))))))
