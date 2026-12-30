;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests (`REQ-EDVM-81..84`):
;;;   - Hard Anti-C-Escape Contract (`STileLangNoCEscapeContract.`),
;;;   - Portable `s-tile-lang` INT8 Tensor Core `m16n8k32` `Q8_0 x Q8_1` &
;;;     `EMMU` FP16-Store / FP32-Acc `GDN` tiles (0 raw vendor/C tokens!),
;;;   - Zero-duplication `CudaTileLowering.` lowering of existing 5-backend
;;;     `holographic-moe-corouter-ast`, `logit-entropy-sensor-ast`, &
;;;     `super-block-certified-attn-ast` (`OOPP Super32`, ZERO FlashAttention),
;;;   - `Q8_0WeightFormat.` CLOS-MOP dispatch + `InformationCertificate.` live
;;;     16B morph + `M-Cone` / `MCDE` `prefix-in` wiring (`spec-drafter.ss`).
;;; (`t/yanxu/Runtime/inference-engine/cuda/stile-no-cescape-tc-oopp-holo-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast sexpr->c-tree)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/holographic-moe-corouter-ast holo-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/logit-entropy-sensor-ast ent-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-batch-ast s32b-ast.)
        (prefix-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast s32-ast.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate cert.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/nvrtc-certify nvrtc.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/multisess-ffn-emit ffn.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter dr.))

(export stile-no-cescape-tc-oopp-holo-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def stile-no-cescape-tc-oopp-holo-pbt-test
  (test-suite "s-tile-lang Anti-C-Escape, INT8 TC m16n8k32, FP16-GDN, OOPP Super32 & Holo MoE PBT"

    (test-case "Anti-C-Escape Contract freezes 17 legacy CUDA ASTs & blocks vendor/C escapes"
      (let* ((r-ratchet (stl.audit-cuda-ast-legacy-ratchet))
             (r-rt      (stl.audit-runtime-no-new-gpu-dsl-escape))
             (r-src     (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-simt-tiles.ss"))
             (r-ffn     (stl.certify-source-no-c-escape "runtime/inference-engine/features/cuda/multisess-ffn-emit.ss"))
             (r-drf     (stl.certify-source-no-c-escape "runtime/inference-engine/features/cuda/spec-drafter.ss")))
        (check (stl.no-c-escape-receipt-admitted? r-ratchet) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-rt) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-src) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ffn) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-drf) => #t)
        (check (fx= (length stl.+stile-frozen-legacy-cuda-ast-files+) 17) => #t)
        ;; Red-team mutants MUST fail closed
        (let ((bad-ir (stl.certify-portable-tile-ir-no-c-escape
                        '(tile-kernel bad_escape () (tg-array float s 64) (tg-barrier)))))
          (check (stl.no-c-escape-receipt-admitted? bad-ir) => #f)
          (check (pair? (stl.no-c-escape-receipt-violations bad-ir)) => #t))
        (let ((bad-ptx (stl.certify-portable-tile-ir-no-c-escape
                         '(tile-kernel bad_ptx () (tc-mma-m16n8k32-s8 d0 d1 d2 d3 a0 a1 a2 a3 b0 b1 c0 c1 c2 c3)))))
          (check (stl.no-c-escape-receipt-admitted? bad-ptx) => #f))))

    (test-case "Portable INT8 TC m16n8k32 Q8_0 & EMMU FP16-GDN tiles pass firewall (<= 6 KiB, 0-ULP)"
      (let* ((L      stl-cuda.CudaTileLowering.)
             (phys   (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (cst-tc (sexpr->c-tree (stl.emit-portable-q80-tc-int8-unit L) #t))
             (cst-g  (sexpr->c-tree (stl.emit-portable-emmu-fp16-gdn-unit L) #t))
             (rec-tc (stl-cuda.certify-cuda-kernel-cst cst-tc physics: phys sram-tier: 'high-occ-cta max-barriers: 10))
             (rec-g  (stl-cuda.certify-cuda-kernel-cst cst-g  physics: phys sram-tier: 'high-occ-cta max-barriers: 4))
             (src-tc (c-tree->string cst-tc))
             (src-g  (c-tree->string cst-g)))
        (check (.@ rec-tc admitted?) => #t)
        (check (.@ rec-tc zero-ulp-ok?) => #t)
        (check (.@ rec-tc smem-hazards) => '())
        (check (fx<= (.@ rec-tc sram-bytes) 6144) => #t)
        (check (.@ rec-g admitted?) => #t)
        (check (.@ rec-g zero-ulp-ok?) => #t)
        (check (.@ rec-g smem-hazards) => '())
        ;; Verify exact Ada INT8 Tensor Core PTX instruction emitted by backend lowering (NEVER in portable IR!)
        (check (%str-has? src-tc "mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32") => #t)
        (check (%str-has? src-tc "kont_stile_tc_int8_q8_0_fused4_f32") => #t)
        (check (%str-has? src-tc "kont_stile_tc_int8_q8_0_gemm_f32") => #t)
        (check (%str-has? src-tc "kont_stile_tc_int8_shexp_gu_f32") => #t)
        (check (%str-has? src-tc "kont_stile_tc_int8_shexp_down_f32") => #t)
        (check (%str-has? src-g  "kont_stile_gdn_f32_to_f16_slot") => #t)
        (check (%str-has? src-g  "kont_stile_gdn_state_multisess_f16store_f32") => #t)
        ;; Verify CLOS-MOP Q8_0WeightFormat. dispatch picks INT8 TC on M in [5..24]
        (let ((p8  (stl.resolve-linear-dispatch-plan/cached L stl.Q8_0WeightFormat. stl.BatchSmallM8Regime.  2048 2048 8  #f 0))
              (p16 (stl.resolve-linear-dispatch-plan/cached L stl.Q8_0WeightFormat. stl.BatchMediumM16Regime. 2048 2048 12 #f 0))
              (p24 (stl.resolve-linear-dispatch-plan/cached L stl.Q8_0WeightFormat. stl.BatchWideM24Regime.   2048 2048 24 #f 0)))
          (check (stl.tile-linear-dispatch-plan-strategy p8)  => 'tc-int8-m16n8k32)
          (check (stl.tile-linear-dispatch-plan-strategy p16) => 'tc-int8-m16n8k32)
          (check (stl.tile-linear-dispatch-plan-strategy p24) => 'tc-int8-m16n8k32))
        ;; Verify EMMU FP16-Store GDN physics triggers dynamically from live free VRAM bytes (0 SKU hardcoding!)
        (check (stl-cuda.cuda-gdn-state-storage-mode (* 1000 1048576) 24 65863680) => 'fp16-emmu-store)
        (check (stl-cuda.cuda-gdn-state-storage-mode (* 1000 1048576) 16 65863680) => 'fp16-emmu-store)
        (check (stl-cuda.cuda-gdn-state-storage-mode (* 40000 1048576) 8 65863680) => 'fp32-store)))

    (test-case "Reused 5-backend Holo MoE, Logit Entropy & OOPP Super32 lower cleanly on CUDA (0 ITS deadlock)"
      (let* ((L        stl-cuda.CudaTileLowering.)
             (phys     (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (cst-holo (sexpr->c-tree
                         (cons 'cuda-unit
                               (append (stl-cuda.emit-cuda-portable-compat-prelude)
                                       (list (s32b-ast.emit-gqa-certified-plan-struct))
                                       (holo-ast.emit-holographic-moe-corouter-kernels L)))
                         #t))
             (cst-ent  (sexpr->c-tree (cons 'cuda-unit (ent-ast.emit-logit-entropy-sensor-kernels L)) #t))
             (s32-all  (s32-ast.emit-gqa-certified-super32-f16-items L include-mimo?: #f include-d512?: #f))
             (s32-sub  (filter (lambda (it)
                                 (or (and (pair? it) (eq? (car it) 'inline-fn)
                                          (memq (caddr it) '(cs32_sig cs32_is_org cs32_is_excluded)))
                                     (and (pair? it) (eq? (car it) 'kernel)
                                          (memq (cadr it) '(kont_gqa_certified_env_range_f16
                                                            kont_gqa_certified_super32_f16_d256
                                                            kont_gqa_certified_super32_batch_f16_d256)))))
                               s32-all))
             (cst-s32  (sexpr->c-tree (cons 'cuda-unit s32-sub) #t)))
        (let-values (((src recs)
                      (nvrtc.cuda-certify-and-render-nvrtc-bundle!
                        phys
                        (list (list 'stile-holo-moe  'high-occ-cta 10 cst-holo)
                              (list 'stile-logit-ent 'high-occ-cta 8  cst-ent)
                              (list 'stile-oopp-s32  'high-occ-cta 20 cst-s32)))))
          (check (length recs) => 3)
          (check (%str-has? src "kont_holo_moe_coroute_b") => #t)
          (check (%str-has? src "kont_logit_entropy_b") => #t)
          (check (%str-has? src "kont_gqa_certified_env_range_f16") => #t)
          (check (%str-has? src "kont_gqa_certified_super32_f16_d256") => #t)
          ;; Regression guard against Volta/Ada ITS warp-divergence deadlock in simd_min:
          ;; MUST never emit ternary double-evaluation of __shfl_xor_sync!
          (check (%str-has? src "? v : __shfl_xor_sync") => #f)
          ;; ZERO FlashAttention contamination!
          (check (%str-has? src "FlashAttention") => #f)
          (check (%str-has? src "flashinfer") => #f))))

    (test-case "InformationCertificate. monotonicity & prefix-in M-Cone / MCDE drafter wiring"
      (let* ((a-ex (cert.cert-moe-corouting-alpha-q16 cert.ZeroUlpExactCert.))
             (a-am (cert.cert-moe-corouting-alpha-q16 cert.ArgmaxInvariantCert.))
             (a-kl (cert.cert-moe-corouting-alpha-q16 (cert.make-bounded-kl-cert delta: 0.05)))
             (m-ex (cert.cert-moe-corouting-mass-floor-q16 cert.ZeroUlpExactCert.))
             (m-am (cert.cert-moe-corouting-mass-floor-q16 cert.ArgmaxInvariantCert.))
             (m-kl (cert.cert-moe-corouting-mass-floor-q16 (cert.make-bounded-kl-cert delta: 0.05))))
        ;; Exact certificate keeps alpha=0 (strict 0-ULP bypass); relaxed certificates tighten budget monotonically!
        (check a-ex => 0)
        (check (fx> a-am 0) => #t)
        (check (fx> a-kl 0) => #t)
        (check (fx<= a-kl a-am) => #t)
        (check (fx>= m-ex m-am) => #t)
        (check (fx>= m-am m-kl) => #t))
      ;; Verify M-Cone & MCDE prefix-in integration in cuda-autonomous-drafter
      (let ((d (dr.create-cuda-autonomous-drafter max-m: 8 allow-m8?: #t zero-replay?: #t)))
        (dr.cuda-autonomous-drafter-ingest-list! d '(10 20 30 40 10 20 30 40 10 20 30 40))
        (let ((r-hi (dr.cuda-autonomous-mcde-probe-layer d 36 24000 16000 10 100))
              (r-lo (dr.cuda-autonomous-mcde-probe-layer d 36 16050 16000 10 100)))
          (check (fixnum? r-hi) => #t)
          (check (fixnum? r-lo) => #t)
          (check (fx>= r-hi r-lo) => #t))))))
