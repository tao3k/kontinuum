;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & AST Regression Guards for `PrefillRooflineAndDecodeVelocitySafety.lean`:
;;;   1. `mg_moe_coalesce_wave_buckets` parallel 128-thread broadcast-SRAM + `16384` sentinel + `BN=32` grid
;;;   2. `mg_moe_gu*_camx_wave_*` single-pass `BN=32` (0 `gb/ub` register spill, 0 double K-loop)
;;;   3. `ple-host-gather` 0-ULP `f16` LUT exactness + `ple-parallel-batch-admissible?`
;;;   4. `oopp-hc-gdn-moe-pyramid-admissible?` for 4-stream HC + GDN + MoE
;;;   5. `dflash-chunk-ground-plan` multi-chunk continuity & misaligned-OOPP-tap refusal

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-grouped-gemm-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/batch-router-select
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/compact-hc-amx-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-pre
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-wy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-block-diffusion-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/dflash-ast/dflash-real-ckpt-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/base-reduce-and-mtp-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/oopp-pyramid-conv-tiles
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/compiler
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
        :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        :tao3k/kontinuum/runtime/wavefront/pre-wired-grouped-gemm-dispatch
        :tao3k/kontinuum/runtime/wavefront/ple-host-gather
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/lease/hybrid-compute-offload-router
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-tape-prewarm/tape-prewarm
        :tao3k/kontinuum/runtime/residency/features/idwr-context-folding/context-folding
        :tao3k/kontinuum/runtime/residency/features/idwr-natural-fork/natural-fork
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-routes
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config)

(export prefill-roofline-and-decode-velocity-pbt-test)

(def (%sexp-contains? expr target)
  (cond
    ((equal? expr target) #t)
    ((pair? expr) (or (%sexp-contains? (car expr) target) (%sexp-contains? (cdr expr) target)))
    (else #f)))

(def (%ref-f16-u16->f32 u16)
  (let* ((sign (if (= (bitwise-and u16 #x8000) 0) 1.0 -1.0))
         (exp  (bitwise-and (arithmetic-shift u16 -10) #x1F))
         (mant (bitwise-and u16 #x3FF)))
    (cond
      ((= exp 0) (if (= mant 0) (fl* sign 0.0) (fl* sign (fl* (exact->inexact mant) (flexpt 2.0 -24.0)))))
      ((= exp 31) (if (= mant 0) (fl* sign +inf.0) +nan.0))
      (else (fl* sign (fl* (fl+ 1.0 (fl/ (exact->inexact mant) 1024.0)) (flexpt 2.0 (exact->inexact (- exp 15)))))))))

(def prefill-roofline-and-decode-velocity-pbt-test
  (test-suite "Prefill Roofline & Decode Velocity Formal Guards"
    (test-case "AST: parallel bucket coalesce (0 tid!=0 early return, 16384 sentinel, BN=32 GU grid)"
      (let* ((ast    (emit-per-expert-sliced-moe-grouped-gemm-tiles-ast MetalTileLowering.))
             (coal   (find (lambda (k) (and (pair? k) (eq? (cadr k) 'mg_moe_coalesce_wave_buckets))) ast))
             (gu-q4k (find (lambda (k) (and (pair? k) (eq? (cadr k) 'mg_moe_gu_camx_wave_q4_k))) ast))
             (gu-iq4 (find (lambda (k) (and (pair? k) (eq? (cadr k) 'mg_moe_gu_split_camx_wave_iq4xs))) ast)))
        ;; Must NOT contain serial early-return `(if (!= tid (u 0)) ((return)))`
        (check (%sexp-contains? coal '(if (!= tid (u 0)) ((return)))) => #f)
        ;; Must use broadcast-SRAM `s_ids` & sentinel `16384`
        (check (%sexp-contains? coal '(u 16384)) => #t)
        (check (%sexp-contains? coal 's_ids) => #t)
        ;; Must emit `BN=32` indirect GU grid `(+ ff_e (u 31))`
        (check (%sexp-contains? coal '(+ ff_e (u 31))) => #t)
        ;; GU kernels must use `(* (field tgid x) (u 32))` and NEVER allocate 4-grid `gb`/`ub` or double-K `st`
        (check (%sexp-contains? gu-q4k '(* (field tgid x) (u 32))) => #t)
        (check (%sexp-contains? gu-q4k '(* (field tgid x) (u 64))) => #f)
        (check (%sexp-contains? gu-q4k 'gb00) => #f)
        (check (%sexp-contains? gu-q4k 'has_st1) => #f)
        (check (%sexp-contains? gu-iq4 '(* (field tgid x) (u 32))) => #t)
        (check (%sexp-contains? gu-iq4 '(* (field tgid x) (u 64))) => #f)
        (check (%sexp-contains? gu-iq4 'has_st1) => #f)))

    (test-case "PBT: PLE f16 LUT 0-ULP exactness & parallel batch admission"
      (let ((samples '(0 #x8000 1 #x03FF #x0400 #x3C00 #xBC00 #x7BFF #xFBFF #x7C00 #xFC00 #x7E00)))
        (for-each
          (lambda (u)
            (let ((got (f16-u16->f32 u)) (ref (%ref-f16-u16->f32 u)))
              (if (flnan? ref)
                (check (flnan? got) => #t)
                (check (f32->u32-bits got) => (f32->u32-bits ref)))))
          samples))
      ;; Strided sweep across all 65536 f16 patterns
      (do ((u 0 (+ u 257))) ((>= u 65536))
        (let ((got (f16-u16->f32 u)) (ref (%ref-f16-u16->f32 u)))
          (unless (flnan? ref)
            (check (f32->u32-bits got) => (f32->u32-bits ref)))))
      ;; Admission refutations (`RED-NEG-PRDV-3A`)
      (check (ple-parallel-batch-admissible? 1 8 16 80 #t) => #f)
      (check (ple-parallel-batch-admissible? 1024 8 16 80 #f) => #f)
      (check (ple-parallel-batch-admissible? 1024 9 16 80 #t) => #f)
      (check (ple-parallel-batch-admissible? 1024 8 16 80 #t) => #t))

    (test-case "PBT: 4-stream HC+GDN+MoE OOPP pyramid admission"
      (check (oopp-hc-gdn-moe-pyramid-admissible? 4 2048 40 3 4 #t) => #t)
      (check (oopp-hc-gdn-moe-pyramid-admissible? 4 2048 40 3 3 #t) => #f)
      (check (oopp-hc-gdn-moe-pyramid-admissible? 4 2048 40 3 4 #f) => #f)
      (check (oopp-hc-gdn-moe-pyramid-admissible? 3 20 40 3 4 #t) => #f)
      (check (oopp-hc-gdn-moe-pyramid-admissible? 1 2048 40 3 4 #t) => #f))

    (test-case "PBT: DFlash multi-chunk prefill continuity & misaligned-tap refusal"
      ;; 1024 + 53 aligned multi-chunk -> contiguous ctx=501 (refutes tail-only ctx=49!)
      (let-values (((b1 c1 rs1 g1 r1?) (dflash-chunk-ground-plan 0 0 0 1024 1077 448 448 16 2048)))
        (check b1 => 576) (check c1 => 448) (check rs1 => 0) (check g1 => 448) (check r1? => #t)
        (let-values (((b2 c2 rs2 g2 r2?) (dflash-chunk-ground-plan b1 c1 1024 53 1077 53 53 16 2048)))
          (check b2 => 576) (check c2 => 501) (check rs2 => 0) (check g2 => 53) (check r2? => #f)
          (check (+ b2 c2) => 1077)))
      ;; Misaligned compacted OOPP taps (256 != 448) MUST be refused (`g = 0`)
      (let-values (((_b _c _rs g _r?) (dflash-chunk-ground-plan 0 0 0 1024 1077 256 448 16 2048)))
        (check g => 0))
      ;; Early 4K bulk chunk [0, 2048) outside trailing window [2064, 4096) skipped (`g = 0`)
      (let-values (((_b _c _rs g _r?) (dflash-chunk-ground-plan 0 0 0 2048 4096 448 448 16 2048)))
        (check g => 0)))

    (test-case "AST + PBT: Round-2 AMX router, Q8_0 HC-up, parallel PLE FIR, and tail-aligned DFlash tap"
      ;; 1. AMX router kernel exists in batch-router-select AST
      (let* ((rast (emit-batch-router-select-ast))
             (rker (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_router_proj_amx_b))) rast)))
        (check (and rker #t) => #t)
        (check (%sexp-contains? rker 'simdgroup_float8x8) => #t))
      ;; 2. Q8_0 HC_UP_MIX compact AMX kernel exists and tile solver selects it at B=1024 (no legacy fallback!)
      (let* ((hast (emit-compact-hc-amx-tiles-ast))
             (hker (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_hc_up_camx_m32_q8_0))) hast))
             (plan (spec-hc-up-plan 8 1024 #t 2048 256)))
        (check (and hker #t) => #t)
        (check (and plan (string=? (car plan) "mg_hc_up_camx_m32_q8_0")) => #t))
      ;; 3. Parallel 3-pass PLE_GATE_CONV kernels exist in hc-ssm-pre AST
      (let ((past (emit-hc-ssm-pre-ast)))
        (check (and (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_ple_gate_prep_b))) past) #t) => #t)
        (check (and (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_ple_conv_fir_b))) past) #t) => #t)
        (check (and (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_ple_conv_hist_commit_b))) past) #t) => #t))
      ;; 4. Tail-aligned DFlash tap scatter AST + pure Scheme tail-cap & source-row guards
      (let* ((dast (emit-dflash-real-ckpt-tiles-ast))
             (dker (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_dflash_tap_scatter_f16_b))) dast)))
        (check (and dker #t) => #t)
        (check (%sexp-contains? dker '(+ (- B rows) r)) => #t))
      (check (dflash-effective-tap-cap 448 256) => 256)
      (check (dflash-effective-tap-cap 448 0) => 448)
      (check (dflash-effective-tap-cap 448 512) => 448)
      (check (dflash-tail-aligned-tap-source-row 1024 448 0) => 576)
      (check (dflash-tail-aligned-tap-source-row 1024 448 447) => 1023)
      (check (dflash-tail-aligned-tap-source-row 448 256 0) => 192)
      (check (dflash-tail-aligned-tap-source-row 256 256 0) => 0))

    (test-case "AST + PBT: Round-3 Q6_K B=1 hoisted LM-head, DFlash AMX bidir, GDN c16, and diffusion calibration"
      ;; 1. Hoisted Q6_K B=1 LM-head exists and tile solver picks it at B=1 while staying AMX at B=8!
      (let* ((zast (emit-zero-shift-hoisted-tiles-ast MetalTileLowering.))
             (q6lm (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_lmhead_zshift_q6_k_m1))) zast))
             (p1   (spec-lmhead-q6k-plan 14 1 #t 262144 2816))
             (p8   (spec-lmhead-q6k-plan 14 8 #t 262144 2816)))
        (check (and q6lm #t) => #t)
        (check (and p1 (string=? (car p1) "mg_lmhead_zshift_q6_k_m1")) => #t)
        (check (and p8 (string=? (car p8) "mg_lmhead_pk_v8_f16_q6_k")) => #t))
      ;; 2. Portable DFlash Q-tiled AMX & Split-K hd=128 AMX bidirectional attention exist
      (let* ((dast (emit-dflash-real-ckpt-tiles-ast MetalTileLowering.))
             (amxk (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_dflash_bidir_attn_sw_amx_f16_b))) dast))
             (skk  (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_dflash_bidir_attn_sw_amx_sk_f16_b))) dast))
             (redk (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_dflash_bidir_attn_sw_sk_reduce_f16_b))) dast)))
        (check (and amxk #t) => #t)
        (check (and skk #t) => #t)
        (check (and redk #t) => #t))
      ;; 3. Upgraded 14.19 KiB SRAM parallel-WY GDN c16 kernel uses half K_ch/Q_ch + AMX A_qk/A_kk + AMX y_out
      (let* ((gast (emit-hc-ssm-gdn-wy-ast))
             (c16k (find (lambda (x) (and (pair? x) (eq? (car x) 'kernel) (eq? (cadr x) 'mg_gdn_recurrence_c16_b))) gast)))
        (check (and c16k #t) => #t)
        (check (%sexp-contains? c16k 'exp_G) => #t)
        (check (%sexp-contains? c16k 'simdgroup_half8x8) => #t)
        (check (%sexp-contains? c16k 'Tmp_v) => #t))
      ;; 4. Parallel-block-diffusion calibration + Maxwell's Demon pre-draft live-entropy gate
      (check (fl< (flabs (fl- (dflash-calibrated-diffusion-el 2.19 0.20 8 108134) 2.19)) 1e-6) => #t)
      (check (fl> (dflash-calibrated-diffusion-el 2.19 0.68 8 85852) 2.50) => #t)
      (check (fl<= (dflash-calibrated-diffusion-el 9.0 0.99 4 108134) 4.0) => #t)
      (check (fx< (dflash-update-diffusion-cal-q16 90000 1 2.5) 90000) => #t)
      (check (fx> (dflash-update-diffusion-cal-q16 78643 4 2.2) 78643) => #t)
      (check (fx>= (dflash-update-diffusion-cal-q16 65536 1 5.0) 65536) => #t)
      (check (fx<= (dflash-update-diffusion-cal-q16 108134 12 1.5) 108134) => #t)
      (check (dflash-pre-draft-entropy-admissible? #t 2200 1850 #f) => #f)
      (check (dflash-pre-draft-entropy-admissible? #t 1850 1850 #f) => #t)
      (check (dflash-pre-draft-entropy-admissible? #f 2500 1850 #f) => #t)
      (check (dflash-pre-draft-entropy-admissible? #t 2500 1850 #t) => #t))

    (test-case "AST + PBT: Round-4 BN=32 4-warp AMX verify, cert-stratified tau isolation, and M-Cone MoE ROI guard"
      ;; 1. High-occupancy BN=32 4-warp AMX tiles selected for Gemma4/Qwen4 dense B=4..8,
      ;;    while B=1 stays on hoisted zshift and B=16 stays on pk_v16 AMX!
      (let ((p-o4  (spec-qmm-plan 12 4 #t 2816 4096))
            (p-o8  (spec-qmm-plan 12 8 #t 2816 4096))
            (p-q84 (spec-qmm-plan 8  4 #t 2816 2112))
            (p-q88 (spec-qmm-plan 8  8 #t 2816 2112))
            (p-v4  (spec-qmm-plan 14 4 #t 2048 2816))
            (p-p16 (spec-qmm-plan 12 16 #t 2816 4096)))
        (check (and p-o4  (string=? (car p-o4)  "mg_qmm_zshift_q4_k_m4")) => #t)
        (check (and p-o8  (string=? (car p-o8)  "mg_qmm_pk_v8_f32_q4_k_bk128_bn32")) => #t)
        (check (and p-q84 (string=? (car p-q84) "mg_qmm_spec_q8_0_m4")) => #t)
        (check (and p-q88 (string=? (car p-q88) "mg_qmm_pk_v8_f16_q8_0_w4")) => #t)
        (check (and p-v4  (string=? (car p-v4)  "mg_qmm_pk_v8_f16_q6_k_bk128")) => #t)
        (check (and p-p16 (string=? (car p-p16) "mg_qmm_pk_v16_f16_q4_k")) => #t))
      ;; 2. Certificate-stratified tau(certRank, B) enforces strict cross-regime isolation (`RED-NEG-PRDV-23A`)
      (let* ((t0 (f64vector 2.10 2.80 3.50))
             (t1 (dflash-cert-stratified-tau-update t0 2 6.0))
             (t2 (dflash-cert-stratified-tau-update t0 0 1.5)))
        (check (fl< (flabs (fl- (dflash-cert-stratified-tau-select t1 0) 2.10)) 1e-9) => #t)
        (check (fl< (flabs (fl- (dflash-cert-stratified-tau-select t1 1) 2.80)) 1e-9) => #t)
        (check (fl> (dflash-cert-stratified-tau-select t1 2) 3.50) => #t)
        (check (fl< (flabs (fl- (dflash-cert-stratified-tau-select t2 2) 3.50)) 1e-9) => #t)
        (check (fl< (dflash-cert-stratified-tau-select t2 0) 2.10) => #t))
      ;; 3. M-Cone Sparse-MoE Coupon-Collector ROI guard (`RED-NEG-PRDV-24A`)
      (check (mcone-moe-coupon-collector-roi-admissible? #f #f 2) => #t)
      (check (mcone-moe-coupon-collector-roi-admissible? #t #f 2) => #f)
      (check (mcone-moe-coupon-collector-roi-admissible? #t #f 3) => #t)
      (check (mcone-moe-coupon-collector-roi-admissible? #t #t 2) => #f)
      (check (mcone-moe-coupon-collector-roi-admissible? #t #t 3) => #f)
      (check (mcone-moe-coupon-collector-roi-admissible? #t #t 4) => #t))

    (test-case "PBT: Round-5 In-RAM prewarm closure, ICS UTF-8 BPE skip, DFlash death-spiral cure, and B=2/3 width admission"
      ;; 1. In-RAM prewarm batch cap, B=64 Grouped-GEMM prime, and Split-K DFlash warm ctx (`RED-NEG-PRDV-25A`)
      (check (inram-prewarm-batch-cap #t 1024 64) => 1024)
      (check (inram-prewarm-batch-cap #t 512 64) => 512)
      (check (inram-prewarm-batch-cap #f 1024 64) => 64)
      (check (inram-warm-prime-batch #t 8) => 64)
      (check (inram-warm-prime-batch #f 8) => 4)
      (check (dflash-warm-splitk-ctx #t 1024 8) => 128)
      (check (dflash-warm-splitk-ctx #t 64 8) => 0)
      (check (dflash-warm-splitk-ctx #f 1024 8) => 0)
      ;; 2. Conservative UTF-8 BPE ceiling skip & bounded ICS archive snippets (`RED-NEG-PRDV-26A`)
      (check (ics-utf8-skip-exact-encode-admissible? 4000 128 7900) => #t)
      (check (ics-utf8-skip-exact-encode-admissible? 8000 128 7900) => #f)
      (check (ics-salient-archive-bounded? 3 2048 3 2048) => #t)
      (check (ics-salient-archive-bounded? 4 1000 3 2048) => #f)
      ;; 3. Unverified-block emp-p-ewma isolation & non-compounding linear calibration (`RED-NEG-PRDV-27A`)
      (check (fl< (flabs (fl- (dflash-next-emp-p-ewma 0.72 #f 0.25) 0.72)) 1e-9) => #t)
      (check (fl> (dflash-next-emp-p-ewma 0.72 #t 0.90) 0.72) => #t)
      (check (fl< (flabs (fl- (dflash-linear-cal-el 1.0 0.50) 1.0)) 1e-9) => #t)
      (check (fl>= (dflash-linear-cal-el 1.96 0.86) 1.82) => #t)
      ;; 4. Fine-grained B=2/3 Pareto width admission on high-p1/low-p2 (`RED-NEG-PRDV-28A`)
      (check (dflash-width-admissible? 1.96 1.57 0.18 0.03 0.60) => #t)
      (check (dflash-width-admissible? 1.96 2.05 0.18 0.03 0.60) => #f)
      (let* ((htoks (make-u32vector 16 0))
             (hmeta (make-f32vector 32 0.0))
             (otoks (make-s32vector 8 999))
             (opars (make-s32vector 8 -9)))
        ;; Slot 1: p1=0.96, Slot 2: p2=0.12 (exact silicon W16/W33 profile!)
        (u32vector-set! htoks 2 42) (f32vector-set! hmeta 4 0.96)
        (u32vector-set! htoks 4 43) (f32vector-set! hmeta 8 0.12)
        (u32vector-set! htoks 6 44) (f32vector-set! hmeta 12 0.10)
        (let-values (((vn br el)
                      (dflash-build-entropy-tree!
                        7 htoks hmeta 8 otoks opars 8 4.4 25.0
                        (lambda (B) (cond ((<= B 2) 1.55) ((<= B 4) 2.05) (else 2.70)))
                        #t #f 0.03 0.60 0.90 78643)))
          (check vn => 2)
          (check (s32vector-ref otoks 0) => 7)
          (check (s32vector-ref otoks 1) => 42)))
      ;; 5. Recurrent GDN `ind-cache` save_recur_in propagation (`RED-NEG-PRDV-30A`)
      (check (inram-recurrent-save-flag #t 520 520) => 1)
      (check (inram-recurrent-save-flag #f 520 520) => 0)
      (check (inram-recurrent-save-flag #t 400 520) => 0))

    (test-case "Round-6: NixOS-style feature module graph, 4K/8K OOPP prewarm closure, & shared-mmap MTP exclusivity"
      ;; 1. Priority lattice merge & equal-priority fail-closed conflict (`RED-NEG-PRDV-31A`)
      (let-values (((ok? mp mv) (feature-option-merge-prio +feature-opt-prio-default+ 512 +feature-opt-prio-derived+ 2048)))
        (check ok? => #t) (check mp => +feature-opt-prio-derived+) (check mv => 2048))
      (let-values (((ok? _p _v) (feature-option-merge-prio +feature-opt-prio-derived+ 1024 +feature-opt-prio-derived+ 2048)))
        (check ok? => #f))
      ;; Missing dependency & conflicting enabled modules rejected fail-closed
      (let-values (((ok1? p1)
                    (eval-feature-module-graph
                      (list (make-feature-module-spec 'a #t '(b) '() '() '())
                            (make-feature-module-spec 'b #f '() '() '() '())))))
        (check ok1? => #f)
        (check (car (feature-module-plan-error-reason p1)) => 'missing-required-module))
      (let-values (((ok2? p2)
                    (eval-feature-module-graph
                      (list (make-feature-module-spec 'mtp #t '() '(dflash) '() '())
                            (make-feature-module-spec 'dflash #t '() '(mtp) '() '())))))
        (check ok2? => #f)
        (check (car (feature-module-plan-error-reason p2)) => 'conflicting-modules-enabled))
      ;; 2. 4K/8K OOPP + In-RAM prewarm closure (`RED-NEG-PRDV-32A` & `RED-NEG-PRDV-33A`)
      (let ((gemma-plan (resolve-idwr-runtime-module-plan
                          inram-strided?: #t oopp-enabled?: #t
                          has-nextn-mtp?: #f has-dflash-ckpt?: #t
                          avail-ram-mib: 10000 pressure-level: 0 abliterated?: #t)))
        (check (feature-module-plan-assertions-ok? gemma-plan) => #t)
        (check (idwr-plan-warm-prime-batch gemma-plan) => 320)
        (check (idwr-plan-prewarm-oopp-compacted? gemma-plan) => #t)
        (check (idwr-plan-prefill-chunk-cap gemma-plan) => 2048)
        (check (idwr-plan-prewarm-moe-tmp-batch gemma-plan) => 1024)
        (check (idwr-plan-stratum2-regime gemma-plan) => 'inram-strided)
        (check (idwr-plan-decode-cert-floor-rank gemma-plan) => 0)
        (check (idwr-plan-aux-drafter-kind gemma-plan) => 'dflash-speculation)
        (check (feature-module-plan-enabled? gemma-plan 'dynamical-stability) => #t))
      ;; 3. Decoupled `bit-62` per-tensor MMap native blk.40 MTP admission & mutual exclusion (`RED-NEG-PRDV-34A..35A`)
      (let ((qwen-plan (resolve-idwr-runtime-module-plan
                         inram-strided?: #t oopp-enabled?: #t
                         has-nextn-mtp?: #t has-dflash-ckpt?: #t mtp-slice-mmap?: #t
                         avail-ram-mib: 2048 swap-used-mib: 8100 pressure-level: 0 abliterated?: #t)))
        (check (feature-module-plan-assertions-ok? qwen-plan) => #t)
        (check (idwr-plan-aux-drafter-kind qwen-plan) => 'native-blk40-mtp)
        (check (feature-module-plan-enabled? qwen-plan 'native-blk40-mtp) => #t)
        (check (feature-module-plan-enabled? qwen-plan 'dflash-speculation) => #f)
        (check (idwr-plan-mtp-min-avail-mib qwen-plan) => 256))
      ;; Unisolated whole-file mmap MTP (`mtp-slice-mmap? = #f`) or critical pressure fails closed (`RED-NEG-PRDV-35A`)
      (let ((no-slice (resolve-idwr-runtime-module-plan
                        inram-strided?: #t oopp-enabled?: #t
                        has-nextn-mtp?: #t has-dflash-ckpt?: #f mtp-slice-mmap?: #f
                        avail-ram-mib: 14000 pressure-level: 0)))
        (check (idwr-plan-aux-drafter-kind no-slice) => 'none)
        (check (feature-module-plan-enabled? no-slice 'native-blk40-mtp) => #f)
        (check (idwr-plan-mtp-min-avail-mib no-slice)
               => (adaptive-ratio-mib
                    (feature-module-plan-option no-slice 'uma-ceiling-mib 0)
                    +idwr-mtp-shared-headroom-bps+)))
      ;; 4. Anti-sliver OOPP tail split (`RED-NEG-PRDV-36A`): 1081 folded ICS tokens stay in 1 wave!
      (check (oopp-split-tail-chunks '(1081)) => '(1081))
      (check (oopp-split-tail-chunks '(1280)) => '(1280))
      (check (oopp-split-tail-chunks '(1536)) => '(1024 512))
      ;; 5. Pure helper parity: `inram-warm-prime-batch` and `shannon-bpat-inram-prefill-chunk-cap`
      (check (inram-warm-prime-batch #t 8 #t) => 320)
      (check (inram-warm-prime-batch #t 8 #f) => 64)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 0 512 #t) => 2048)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 1 512 #t) => 2048)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 2 512 #t) => 64)
      (check (shannon-bpat-inram-prefill-chunk-cap #t 0 512 #f) => 1024))

    (test-case "Round-7 decoupled sidecar MTP, mixed-quant blk.40 kernels, cached DFlash tape regime, and warm Split-K closure"
      ;; 1. Decoupled sidecar MMap MTP resolution (`RED-NEG-PRDV-37A`)
      (check (resolve-decoupled-mtp-sidecar-path "/models/Qwen4-35B-Q4_K_M.gguf")
             => "/models/mtp-Qwen4-35B-Q4_K_M.gguf")
      (check (resolve-decoupled-mtp-sidecar-path "Qwen4.gguf") => "mtp-Qwen4.gguf")
      (check (resolve-decoupled-mtp-sidecar-path "/models/mtp-Qwen4.gguf") => #f)
      (check (resolve-decoupled-mtp-sidecar-path "/models/model.safetensors") => #f)
      (check (resolve-mtp-source-kind #t #t) => 2)
      (check (resolve-mtp-source-kind #f #t) => 1)
      (check (resolve-mtp-source-kind #f #f) => 0)
      ;; 2. Mixed-quant blk.40 split-MoE kernels (`RED-NEG-PRDV-38A`)
      (let ((sexp (emit-base-reduce-and-mtp-ops-ast)))
        (check (%sexp-contains? sexp 'mg_moe_gu_split_q4_k) => #t)
        (check (%sexp-contains? sexp 'mg_moe_down_q6_k) => #t))
      ;; 3. Cached DFlash diffusion tape attention regime bucketing & patch bounds (`RED-NEG-PRDV-39A`)
      (check (dflash-attn-regime-bucket #t #t 0)   => 0)
      (check (dflash-attn-regime-bucket #t #t 63)  => 0)
      (check (dflash-attn-regime-bucket #t #t 64)  => 1)
      (check (dflash-attn-regime-bucket #t #t 127) => 1)
      (check (dflash-attn-regime-bucket #t #t 128) => 2)
      (check (dflash-attn-regime-bucket #t #t 512) => 2)
      (check (dflash-attn-regime-bucket #f #t 256) => 0)
      (check (dflash-tape-patch-safe? 256 188) => #t)
      (check (dflash-tape-patch-safe? 256 252) => #t)
      (check (dflash-tape-patch-safe? 256 253) => #f)
      (check (dflash-tape-patch-safe? 256 -4)  => #f)
      ;; 4. In-RAM `/warm` Split-K decoupling & declarative summary (`RED-NEG-PRDV-40A`)
      (let* ((p-inram (resolve-idwr-runtime-module-plan
                        inram-strided?: #t oopp-enabled?: #t has-nextn-mtp?: #t avail-ram-mib: 4096))
             (p-leg   (resolve-idwr-runtime-module-plan
                        inram-strided?: #f oopp-enabled?: #f avail-ram-mib: 4096))
             (sum     (idwr-plan->summary-alist p-inram)))
        (check (idwr-plan-warm-full-splitk? p-inram #f) => #t)
        (check (idwr-plan-warm-full-splitk? p-leg #f)   => #f)
        (check (idwr-plan-warm-full-splitk? p-leg #t)   => #t)
        (check (cdr (assq 'aux-drafter-kind sum)) => 'native-blk40-mtp)
        (check (cdr (assq 'prefill-chunk-cap sum)) => 2048)
        (check (cdr (assq 'warm-full-splitk? sum)) => #t)))

    (test-case "Round-8: OOPP Bin-255 Sink Conservation, HC-GDN Router Exactness, OOPP-Aligned MTP Sync, & In-RAM Decoupling"
      ;; 1. Exclusive bin-255 sink preservation (`RED-NEG-PRDV-41A`) + AST check
      (check (oopp-mode0-token-bin #t #t 100) => 255)
      (check (oopp-mode0-token-bin #f #t 100) => 254)
      (check (oopp-mode0-token-bin #f #f 255) => 253)
      (check (oopp-mode0-token-bin #f #f 120) => 120)
      (let ((ast (emit-oopp-pyramid-conv-tiles-ast MetalTileLowering.)))
        (check (%sexp-contains? ast '(?: is_sp (u 255) (?: b_pin (u 254) b_bn))) => #t))
      ;; 2. HC+GDN router exactness decoupling (`RED-NEG-PRDV-42A`)
      (check (oopp-hc-gdn-router-params-sound? #t 3000 8000 4 8 2) => #f)
      (check (oopp-hc-gdn-router-params-sound? #t 0 8000 4 8 0) => #f)
      (check (oopp-hc-gdn-router-params-sound? #t 0 10000 8 8 0) => #t)
      (check (oopp-hc-gdn-router-params-sound? #f 3000 8000 4 8 2) => #t)
      ;; 3. OOPP-aligned bounded-tail MTP prefill sync window (`RED-NEG-PRDV-43A`)
      (check (mtp-oopp-final-lslot #t 1081 320) => 319)
      (check (mtp-oopp-sync-len #t 1080 1081 320 32) => 32)
      (check (mtp-oopp-src-off #t 1080 1081 320 32) => 287)
      (check (< (+ (mtp-oopp-src-off #t 1080 1081 320 32)
                   (mtp-oopp-sync-len #t 1080 1081 320 32))
                320) => #t)
      (check (mtp-oopp-final-lslot #f 1081 320) => 1080)
      (check (mtp-oopp-sync-len #f 1080 1081 320 32) => 32)
      ;; 4. Declarative In-RAM slab cert-bridge decoupling & DFlash tau priors (`RED-NEG-PRDV-44A`)
      (let* ((p-inram (resolve-idwr-runtime-module-plan inram-strided?: #t oopp-enabled?: #t))
             (p-leg   (resolve-idwr-runtime-module-plan inram-strided?: #f oopp-enabled?: #f))
             (sum     (idwr-plan->summary-alist p-inram)))
        (check (idwr-plan-decouple-slab-cert-bridge? p-inram #f 0) => #t)
        (check (idwr-plan-decouple-slab-cert-bridge? p-inram #t 0) => #f)
        (check (idwr-plan-decouple-slab-cert-bridge? p-inram #f 2) => #f)
        (check (idwr-plan-decouple-slab-cert-bridge? p-leg   #f 0) => #f)
        (check (cdr (assq 'decouple-slab-cert-bridge? sum)) => #t)
        (check (dflash-init-tau-b2 #t) => 1.25)
        (check (dflash-init-tau-b4 #t) => 1.70)
        (check (dflash-init-tau-b8 #t) => 2.40)
        (check (dflash-init-tau-b2 #f) => 1.55)
        (check (dflash-init-tau-b4 #f) => 2.05)
        (check (dflash-init-tau-b8 #f) => 2.70)))

    (test-case "Round-9: Open-Recursion Fixpoint & Cold-Taint, Four-Stratum CBF, Q6_K AMX Wave Down, & 64t Dual-Warp Split-Ind"
      ;; 1. Bounded open-recursion fixpoint convergence + cycle rejection + cold-taint (`RED-NEG-PRDV-45A`)
      (let* ((acyc-mods
               (list (make-feature-module-spec 'a #t '() '()
                       `((x ,+feature-opt-prio-default+ 10)
                         (y ,+feature-opt-prio-derived+
                          ,(make-feature-option-derived (lambda (p) (+ (feature-module-plan-option p 'x 0) 5))))
                         (z ,+feature-opt-prio-derived+
                          ,(make-feature-option-derived (lambda (p) (* (feature-module-plan-option p 'y 0) 2)))))
                       '())))
             (cyc-mods
               (list (make-feature-module-spec 'cyc #t '() '()
                       `((c ,+feature-opt-prio-derived+
                          ,(make-feature-option-derived (lambda (p) (+ (feature-module-plan-option p 'c 0) 1)))))
                       '()))))
        (let-values (((ok1? p1) (eval-feature-module-graph acyc-mods))
                     ((ok2? p2) (eval-feature-module-graph cyc-mods)))
          (check ok1? => #t)
          (check (feature-module-plan-option p1 'y 0) => 15)
          (check (feature-module-plan-option p1 'z 0) => 30)
          (check ok2? => #f)
          (check (car (feature-module-plan-error-reason p2)) => 'cyclic-derived-option-fixpoint))
        ;; Transitive cold-option taint check: hot edit to `uma-ceiling-mib` flips `stratum2-regime`
        (let ((p32 (resolve-idwr-runtime-module-plan
                     inram-strided?: #t uma-ceiling-mib: 32768 os-floor-mib: 6144
                     spine-mib: 2560 emuu-cap-mib: 240 routed-full-mib: 19200))
              (s16 (build-idwr-runtime-module-specs
                     inram-strided?: #f uma-ceiling-mib: 16384 os-floor-mib: 4096
                     spine-mib: 2560 emuu-cap-mib: 240 routed-full-mib: 19200)))
          (let-values (((ok-hot? p-hot) (eval-feature-module-graph-hot-reload p32 s16 +idwr-cold-topology-options+ #t))
                       ((ok-cold? p-cold) (eval-feature-module-graph-hot-reload p32 s16 +idwr-cold-topology-options+ #f)))
            (check ok-hot? => #f)
            (check (car (feature-module-plan-error-reason p-hot)) => 'cold-option-tainted)
            (check ok-cold? => #t)
            (check (idwr-plan-stratum2-regime p-cold) => 'overram-capsule-ring))))
      ;; 2. Four-Stratum Thermodynamic Ledger & Discrete CBF h(x_t) >= 0 (`RED-NEG-PRDV-46A`)
      (let ((p35-32g (resolve-idwr-runtime-module-plan
                       inram-strided?: #t uma-ceiling-mib: 32768 os-floor-mib: 6144
                       spine-mib: 2560 emuu-cap-mib: 240 routed-full-mib: 19200 engram-disk-mib: 13000))
            (p35-16g (resolve-idwr-runtime-module-plan
                       inram-strided?: #f uma-ceiling-mib: 16384 os-floor-mib: 4096
                       spine-mib: 2560 emuu-cap-mib: 240 routed-full-mib: 19200 engram-disk-mib: 13000))
            (p180-32g (resolve-idwr-runtime-module-plan
                        inram-strided?: #f uma-ceiling-mib: 32768 os-floor-mib: 6144
                        spine-mib: 3200 emuu-cap-mib: 240 routed-full-mib: 123904 engram-disk-mib: 52224)))
        (check (idwr-plan-stratum2-regime p35-32g) => 'inram-strided)
        (check (idwr-plan-staging-mib p35-32g)     => 0)
        (check (idwr-plan-hot-core-mib p35-32g)    => 19200)
        (check (>= (idwr-plan-cbf-margin-mib p35-32g) 0) => #t)
        (check (idwr-plan-stratum2-regime p35-16g) => 'overram-capsule-ring)
        (check (idwr-plan-staging-mib p35-16g)     => 32)
        (check (idwr-plan-hot-core-mib p35-16g)    => 9456)
        (check (idwr-plan-cbf-margin-mib p35-16g)  => 0)
        (check (idwr-plan-stratum2-regime p180-32g) => 'overram-capsule-ring)
        (check (idwr-plan-staging-mib p180-32g)     => 32)
        (check (idwr-plan-cbf-margin-mib p180-32g)  => 0)
        ;; Infeasible host UMA floor fails closed via CBF assertion!
        (let-values (((ok-bad? p-bad)
                      (eval-feature-module-graph
                        (build-idwr-runtime-module-specs
                          inram-strided?: #f uma-ceiling-mib: 4096 os-floor-mib: 3072
                          spine-mib: 2560 emuu-cap-mib: 240 routed-full-mib: 19200))))
          (check ok-bad? => #f)
          (check (car (feature-module-plan-error-reason p-bad)) => 'assertion-failed)))
      ;; 3. `Q6_K` Down Wave Grouped-GEMM AMX support & AST check (`RED-NEG-PRDV-47A`)
      (check (pre-wired-grouped-gemm-dn-dtype-supported? 14) => #t)
      (check (pre-wired-grouped-gemm-dn-dtype-supported? 12) => #t)
      (check (pre-wired-grouped-gemm-dn-dtype-supported? 13) => #t)
      (check (pre-wired-grouped-gemm-dn-dtype-supported? 99) => #f)
      (let ((gg-ast (emit-per-expert-sliced-moe-grouped-gemm-tiles-ast MetalTileLowering.)))
        (check (%sexp-contains? gg-ast 'mg_moe_dn_camx_wave_q6_k) => #t))
      ;; 4. `64t` Dual-Warp Parallel Gate/Up `mg_moe_gu_split_ind_*` AST check (`RED-NEG-PRDV-48A`)
      (let ((sp-ast (emit-per-expert-sliced-moe-split-ind-tiles-ast MetalTileLowering.)))
        (check (%sexp-contains? sp-ast 'sh_g) => #t)
        (check (%sexp-contains? sp-ast '(== sg (u 0))) => #t)
        (check (%sexp-contains? sp-ast '(and (== sg (u 1)) (== lane (u 0)))) => #t)))

    (test-case "Round-10: Expert-Tile Density Pareto, Fisher Waterfilling, Swap-Free OOPP Closure & Live HTTP Hot-Reload"
      ;; 1. Expert-Tile Density Pareto Split (`RED-NEG-PRDV-49A`):
      ;;    E=128/256 keep min-verify-gg-batch=8 (never inverted to 4!); E=512 K=10 raises to 13.
      (check (wavefront-inram-min-verify-gg-batch 128 8 8) => 8)
      (check (wavefront-inram-min-verify-gg-batch 256 8 8) => 8)
      (check (wavefront-inram-min-verify-gg-batch 512 10 8) => 13)
      (check (idwr-expert-tile-density-min-gg-batch 256 8 8) => 8)
      (check (idwr-expert-tile-density-min-gg-batch 512 10 8) => 13)
      (check (wavefront-inram-strided-dispatch-mode #t 4 #t (wavefront-inram-min-verify-gg-batch 256 8 8)) => 'indirect-1cb)
      (check (wavefront-inram-strided-dispatch-mode #t 8 #t (wavefront-inram-min-verify-gg-batch 256 8 8)) => 'grouped-gemm-1cb)
      ;; 2. Lagrangian Fisher Cross-Layer Non-Uniform Hot-Core Waterfilling (`RED-NEG-PRDV-50A`):
      (check (thermodynamic-stratum-fisher-boundary-cap 40 256 8 4000 4) => 117)
      (check (thermodynamic-stratum-fisher-middle-cap 40 256 8 4000 4)   => 95)
      (check (thermodynamic-stratum-fisher-boundary-cap 40 256 8 10240 4) => 256)
      (check (thermodynamic-stratum-fisher-middle-cap 40 256 8 10240 4)   => 256)
      (let* ((caps (thermodynamic-stratum-fisher-layer-caps 40 256 8 4000 4))
             (sum  (let lp ((i 0) (s 0)) (if (fx>= i 40) s (lp (fx+ i 1) (fx+ s (vector-ref caps i)))))))
        (check (vector-ref caps 0)  => 117)
        (check (vector-ref caps 39) => 117)
        (check (vector-ref caps 20) => 95)
        (check (fx<= sum 4000) => #t))
      ;; 3. Swap-Free Open-Recursion Warm-Prime & Compile-Only OOPP Closure (`RED-NEG-PRDV-51A`):
      (let ((p26-wide (resolve-idwr-runtime-module-plan
                        inram-strided?: #t oopp-enabled?: #t
                        uma-ceiling-mib: 32768 os-floor-mib: 6144 spine-mib: 2560
                        emuu-cap-mib: 240 routed-full-mib: 14000 avail-ram-mib: 22000
                        n-layers: 30 n-experts: 128 top-k: 8))
            (p35-tight (resolve-idwr-runtime-module-plan
                         inram-strided?: #t oopp-enabled?: #t
                         uma-ceiling-mib: 32768 os-floor-mib: 6144 spine-mib: 2560
                         emuu-cap-mib: 240 routed-full-mib: 19200 avail-ram-mib: 18000
                         n-layers: 40 n-experts: 256 top-k: 8)))
        (check (idwr-plan-effective-warm-prime-batch p26-wide) => 320)
        (check (idwr-plan-oopp-compile-only-prewarm? p26-wide) => #f)
        (check (idwr-plan-effective-warm-prime-batch p35-tight) => 8)
        (check (idwr-plan-oopp-compile-only-prewarm? p35-tight) => #t)
        (check (idwr-plan-min-verify-gg-batch p35-tight) => 8)
        ;; 4. Live Publication + HTTP `/runtime-graph/status` & `/runtime-graph/hot-reload-check` (`RED-NEG-PRDV-52A`):
        (let* ((gen1 (publish-active-idwr-runtime-module-plan! p35-tight))
               (adm  '((is-admin . #t)))
               (st-r (mesh-gateway-handle-dynamic-config-route! #f "GET /v1/admin/config/runtime-graph/status HTTP/1.1" "" adm))
               (ok-r (mesh-gateway-handle-dynamic-config-route! #f "POST /v1/admin/config/runtime-graph/hot-reload-check HTTP/1.1"
                       "{\"emuu_cap_mib\":192}" adm))
               (bd-r (mesh-gateway-handle-dynamic-config-route! #f "POST /v1/admin/config/runtime-graph/hot-reload-check HTTP/1.1"
                       "{\"uma_ceiling_mib\":16384,\"os_floor_mib\":4096,\"routed_full_mib\":19200}" adm)))
          (check (fx>= gen1 1) => #t)
          (check (car st-r) => "200 OK")
          (check (hash-get (cdr st-r) "has_active_plan") => #t)
          (check (hash-get (cdr st-r) "active_gen") => gen1)
          (check (car ok-r) => "200 OK")
          (check (hash-get (cdr ok-r) "hot_reload_safe") => #t)
          (check (car bd-r) => "422 Unprocessable Entity")
          (check (hash-get (cdr bd-r) "error") => "cold_option_tainted")
          (check (pair? (hash-get (cdr bd-r) "cold_option_tainted")) => #t))))

    (test-case "Adaptive-Only Constitutional Law: Zero Hardcoded Machine Constants Across All Hosts (RED-NEG-PRDV-53A..55A)"
      ;; 1. Scale-invariance across 8 host RAM tiers [8 GiB .. 512 GiB] (ZERO 32G assumptions!)
      (for-each
        (lambda (uma)
          (let* ((os-fl (adaptive-os-floor-mib uma 0))
                 (em-c  (adaptive-emuu-cap-mib uma))
                 (hrm   (adaptive-warm-headroom-mib uma))
                 (plan  (resolve-idwr-runtime-module-plan
                          inram-strided?: #t oopp-enabled?: #t
                          uma-ceiling-mib: uma avail-ram-mib: (fxquotient (fx* uma 7) 10)
                          routed-full-mib: (fxquotient uma 2)
                          n-layers: 32 n-experts: 128 top-k: 8)))
            (check (and (fx> os-fl 0) (fx<= (fx* os-fl 2) uma)) => #t)
            (check (and (fx>= em-c 16) (fx< (fx+ os-fl em-c) uma)) => #t)
            (check (and (fx> hrm 0) (fx<= (fx* hrm 2) uma)) => #t)
            (check (fx>= (idwr-plan-cbf-margin-mib plan) 0) => #t)))
        '(8192 16384 24576 32768 65536 131072 196608 524288))
      ;; Strict monotonicity & non-constancy across host tiers (`constant_hardcode_always_refuted`)
      (check (fx< (adaptive-os-floor-mib 8192 0) (adaptive-os-floor-mib 65536 0)) => #t)
      (check (fx< (adaptive-warm-headroom-mib 16384) (adaptive-warm-headroom-mib 131072)) => #t)
      ;; Physics-derived staging scales with expert slice size (`512 KiB -> 8 MiB`, `8 MiB -> 128 MiB`)
      (check (adaptive-stage-mib 4096 16 524288) => 8)
      (check (adaptive-stage-mib 4096 16 8388608) => 128)
      ;; Adaptive `inram-warm-prime-batch` scales headroom with explicit host RAM (16G -> 2048 MiB, 64G -> 8192 MiB)
      (check (inram-warm-prime-batch #t 8 #t 10000 13000 16384) => 320)
      (check (inram-warm-prime-batch #t 8 #t 10000 11000 16384) => 8)
      (check (inram-warm-prime-batch #t 8 #t 40000 50000 65536) => 320)
      ;; 2. Static Source-AST Anti-Hardcode Refutation Gate:
      ;;    ANY hardcoded machine RAM/BW literal in core adaptive modules is a formal counterexample!
      (let ((scan-file-for-forbidden
              (lambda (rel-path forbidden)
                (let ((forms (call-with-input-file rel-path
                               (lambda (p)
                                 (let lp ((acc '()))
                                   (let ((x (read p)))
                                     (if (eof-object? x) (reverse acc) (lp (cons x acc)))))))))
                  (let walk ((node forms) (hits '()))
                    (cond
                      ((and (fixnum? node) (memv node forbidden)) (cons node hits))
                      ((pair? node) (walk (cdr node) (walk (car node) hits)))
                      ((vector? node)
                       (let lp ((i 0) (h hits))
                         (if (fx>= i (vector-length node)) h (lp (fx+ i 1) (walk (vector-ref node i) h)))))
                      (else hits)))))))
        (check (scan-file-for-forbidden "runtime/residency/features/idwr-mesh/runtime-module-graph.ss"
                                        '(32768 24576 19200 6144 4096 200000 4608)) => '())
        (check (scan-file-for-forbidden "runtime/residency/features/idwr-tape-prewarm/tape-prewarm.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/mesh-gateway-routes.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects.ss"
                                        '(32768 24576 19200 6144 4096 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/features/dynamic-config-admin/objects.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/features/emmu-admin/objects.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/worker-process.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "runtime/epistemic-collapse/dflash-config-and-taps.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "runtime/residency/features/idwr-mesh/full-rt-rpc.ss"
                                        '(32768 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "runtime/wavefront/continuation-batch.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/remote-moe-worker-client.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/worker-session.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/cluster-gateway/remote-moe-worker.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/http-agent-routes.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/http-sse.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/control-plane.ss"
                                        '(32768 24576 19200 6144 4096 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/streaming.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/resilient-search.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/checkpoint.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/dag-auto-merge.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/session-timeline-store.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "server/http-plane/features/delimited-gateway/cli.ss"
                                        '(32768 24576 19200 6144 200000 4608)) => '())
        (check (scan-file-for-forbidden "std/lease/hybrid-compute-offload-router.ss"
                                        '(32768 24576 19200 6144 200000 60000 4608)) => '())
        ;; JSON specs must ALSO contain zero hardcoded 32768/200000 machine literals!
        (let ((json-contains?
                (lambda (rel-path needle)
                  (let ((txt (call-with-input-file rel-path
                               (lambda (p)
                                 (let lp ((acc '()))
                                   (let ((ln (read-line p)))
                                     (if (eof-object? ln) (apply string-append (reverse acc)) (lp (cons ln acc)))))))))
                    (and (str-find-sub txt needle) #t)))))
          (check (json-contains? "runtime/wavefront/batch-continuation-policy.json" "32768") => #f)
          (check (json-contains? "runtime/wavefront/features/elastic-wavefront-moe/specs/residency-stratum-default.json" "200000") => #f)
          (check (json-contains? "runtime/epistemic-collapse/features/jacobi-lookahead/specs/dflash-drafter-default.json" "24576") => #f))))

    (test-case "Round-11: In-RAM Cert-Invariant DFlash Tau & Adaptive Four-Stratum Over-RAM Regime (RED-NEG-PRDV-56A..60A)"
      ;; 1. In-RAM Strided collapses ALL cert ranks (0/1/2) to shared lane 0 (`1.70 < 2.55`),
      ;;    breaking the `zero-ulp-exact` exploration deadlock while preserving Over-RAM isolation!
      (check (dflash-effective-cert-rank #t 0) => 0)
      (check (dflash-effective-cert-rank #t 1) => 0)
      (check (dflash-effective-cert-rank #t 2) => 0)
      (check (dflash-effective-cert-rank #f 0) => 0)
      (check (dflash-effective-cert-rank #f 1) => 1)
      (check (dflash-effective-cert-rank #f 2) => 2)
      (check (dflash-init-tau-for-cert #t 2 4) => 1.70)
      (check (dflash-init-tau-for-cert #t 2 8) => 2.40)
      (check (fl< (dflash-init-tau-for-cert #t 2 4) (dflash-init-tau-for-cert #f 2 4)) => #t)
      (check (dflash-init-tau-for-cert #f 2 4) => 2.55)
      ;; 2. Adaptive Four-Stratum Over-RAM catches 14.5 GiB on 16 GiB Mac & 110 GiB on 128 GiB Mac
      ;;    (98 GiB Metal cap) while admitting 16 GiB Gemma4-26B on 32 GiB Mac!
      (check (wavefront-adaptive-over-ram-regime? 14848 16384 10922) => #t)
      (check (wavefront-adaptive-over-ram-regime? 112640 131072 98304) => #t)
      (check (wavefront-adaptive-over-ram-regime? 16000 32768 21845) => #f)
      ;; Universal Belady-Safe inequality across 8 host RAM tiers:
      (for-each
        (lambda (uma)
          (let* ((gcap (fxquotient (fx* uma 3) 4))
                 (ceil (wavefront-adaptive-inram-ceiling-mib uma gcap)))
            (check (fx> ceil 0) => #t)
            (check (wavefront-adaptive-over-ram-regime? ceil uma gcap) => #f)
            (check (wavefront-adaptive-over-ram-regime? (fx+ ceil 1) uma gcap) => #t)
            (check (fx<= (fx+ ceil (adaptive-os-floor-mib uma gcap) (adaptive-emuu-cap-mib uma)) uma) => #t)))
        '(8192 16384 24576 32768 65536 131072 196608 524288))
      ;; 3. Adaptive desktop headroom helper resolves dynamically from live OS (no hardcoded 6144!)
      (check (fx> (adaptive-desktop-headroom-mib 0) 0) => #t)
      (check (adaptive-desktop-headroom-mib 3072) => 3072))

    (test-case "Round-12: Recurrent + Stage-Slot Prewarm Closure, Pure Verify tau(B) Isolation, Coordinator Mirror & Adaptive Hybrid Router (RED-NEG-PRDV-61A..65A)"
      ;; 1. Zero-eviction In-RAM recurrent + stage-slot=1 prewarm capacity proof across all layer counts >= 2
      (check (inram-prewarm-per-layer-waves #t #t #t) => 152)
      (check (inram-prewarm-per-layer-waves #f #t #t) => 80)
      (for-each
        (lambda (nl)
          (check (inram-prewarm-cache-fits? nl 256 256 #t #t #t) => #t)
          (check (inram-prewarm-cache-fits? nl 256 256 #f #t #t) => #t))
        '(2 16 30 40 60 80))
      ;; 2. Stage-slot=0->1 bijective clone covers BOTH interior (lm=#f) AND tail prefill (lm=#t, B>=16),
      ;;    while excluding decode waves (lm=#t, B<16) and mismatched tok0!
      (let ((k-int   '(dyadic 0 50 512 #f 0 -1 0 0 0 7 9 0 -1 #f #f #f #f 0))
            (k-tail  '(dyadic 0 50 512 #t 0 -1 0 0 0 7 9 0 -1 #f #f #f #f 511))
            (k-dec   '(dyadic 0 50 4   #t 0 -1 0 0 0 7 9 0 -1 #f #f #f #f 3))
            (k-other '(dyadic 0 50 512 #f 0 -1 0 0 0 8 9 0 -1 #f #f #f #f 0)))
        (check (inram-stage-slot-clone-eligible? k-int 7) => #t)
        (check (inram-stage-slot-clone-eligible? k-tail 7) => #t)
        (check (inram-stage-slot-clone-eligible? k-dec 7) => #f)
        (check (inram-stage-slot-clone-eligible? k-other 7) => #f))
      ;; 3. Pure isolated target verify wave timing is invariant to draft/flush durations
      (check (dflash-pure-verify-wave-ms 1000000.0 1022000.0) => 22.0)
      (check (dflash-pure-verify-wave-ms 1000000.0 1000200.0) => 1.0)
      ;; 4. Coordinator `runtime-graph/status` mirrors remote worker in two-process `idwr-sse` mode (200 OK)
      ;;    and fails closed (503) when unmounted
      (let* ((rem-ht (hash ("gen" 3) ("regime" "inram-strided") ("hot_mb" 12000)))
             (r-rem  (coordinator-runtime-graph-status-response #f 0 rem-ht))
             (r-none (coordinator-runtime-graph-status-response #f 0 #f)))
        (check (car r-rem) => "200 OK")
        (check (hash-get (cdr r-rem) "has_active_plan") => #t)
        (check (hash-get (cdr r-rem) "source") => "remote-worker")
        (check (hash-get (cdr r-rem) "regime") => "inram-strided")
        (check (car r-none) => "503 Service Unavailable")
        (check (hash-get (cdr r-none) "has_active_plan") => #f))
      ;; 5. Adaptive hybrid-router bandwidth scales monotonically with host RAM (0 sentinel)
      ;;    and preserves explicit positive overrides verbatim
      (let ((bw16  (hybrid-router-resolve-adaptive-bw-mb-s 0 6250 4000 16384))
            (bw32  (hybrid-router-resolve-adaptive-bw-mb-s 0 6250 4000 32768))
            (bw128 (hybrid-router-resolve-adaptive-bw-mb-s 0 6250 4000 131072))
            (bw-ov (hybrid-router-resolve-adaptive-bw-mb-s 175000 6250 4000 16384)))
        (check (fx< bw16 bw32) => #t)
        (check (fx< bw32 bw128) => #t)
        (check bw-ov => 175000)))

    (test-case "Round-13: Server-Purity AST Gate, Runtime HTTP-Leak Elimination, Shared Feature Reuse & DFlash Softcap Cutoff (RED-NEG-PRDV-66A..69A)"
      ;; 1. Static Source-AST HTTP Server Core Purity Gate (`RED-NEG-PRDV-66A`):
      ;;    `server/http-plane/features/cluster-gateway/mesh-gateway-routes.ss` MUST NOT directly import runtime-module-graph,
      ;;    dynamic-config, std/protocols/syntax, or host-os-probe-port-capability!
      (let* ((read-forms
               (lambda (rel-path)
                 (call-with-input-file rel-path
                   (lambda (p)
                     (let lp ((acc '()))
                       (let ((x (read p)))
                         (if (eof-object? x) (reverse acc) (lp (cons x acc)))))))))
             (collect-import-syms
               (lambda (forms)
                 (let walk ((node forms) (acc '()))
                   (cond
                     ((and (pair? node) (eq? (car node) 'import))
                      (let w2 ((n (cdr node)) (a acc))
                        (cond
                          ((symbol? n) (cons (symbol->string n) a))
                          ((pair? n) (w2 (cdr n) (w2 (car n) a)))
                          (else a))))
                     ((pair? node) (walk (cdr node) (walk (car node) acc)))
                     (else acc)))))
             (gw-imps (collect-import-syms (read-forms "server/http-plane/features/cluster-gateway/mesh-gateway-routes.ss")))
             (any-imp-has?
               (lambda (imps needle)
                 (let lp ((xs imps))
                   (cond
                     ((null? xs) #f)
                     ((str-find-sub (car xs) needle) #t)
                     (else (lp (cdr xs))))))))
        (check (any-imp-has? gw-imps "runtime-module-graph") => #f)
        (check (any-imp-has? gw-imps "runtime/config/dynamic-config") => #f)
        (check (any-imp-has? gw-imps "tao3k/kontinuum/runtime/") => #f)
        (check (any-imp-has? gw-imps "std/protocols/syntax") => #f)
        (check (any-imp-has? gw-imps "host-os-probe-port-capability") => #f)
        (check (any-imp-has? gw-imps "server/http-plane/features/cluster-gateway/features/dynamic-config-admin/objects") => #t)
        (check (any-imp-has? gw-imps "server/http-plane/features/cluster-gateway/features/emmu-admin/objects") => #t)
        ;; 1b. Total 5-File HTTP Server Core Purity AST Gate (`RED-NEG-PRDV-79A`):
        ;;     ALL FOUR `Server.DelimitedControl` HTTP core files MUST also have ZERO `:tao3k/kontinuum/runtime/` imports!
        (for-each
          (lambda (rel-path)
            (let ((imps (collect-import-syms (read-forms rel-path))))
              (check (any-imp-has? imps "tao3k/kontinuum/runtime/") => #f)))
          '("server/http-plane/features/delimited-gateway/http-sse.ss"
            "server/http-plane/features/delimited-gateway/http-agent-routes.ss"
            "server/http-plane/features/delimited-gateway/http-session-routes.ss"
            "server/http-plane/features/delimited-gateway/http-proof-routes.ss"))
        (let ((sse-imps (collect-import-syms (read-forms "server/http-plane/features/delimited-gateway/http-sse.ss"))))
          (check (any-imp-has? sse-imps "server/http-plane/features/delimited-gateway/features/http-sse/objects") => #t))
        ;; 2. Static Source-AST Runtime Domain HTTP-Purity Gate (`RED-NEG-PRDV-67A`):
        ;;    `runtime/residency/features/idwr-mesh/runtime-module-graph.ss` MUST NOT define/export
        ;;    `idwr-plan->json-hash` or embed HTTP status codes `422` / `503`!
        (let ((rmg-forms (read-forms "runtime/residency/features/idwr-mesh/runtime-module-graph.ss")))
          (check (%sexp-contains? rmg-forms 'idwr-plan->json-hash) => #f)
          (check (%sexp-contains? rmg-forms 422) => #f)
          (check (%sexp-contains? rmg-forms 503) => #f)))
      ;; 3. Pure domain `idwr-runtime-graph-hot-reload-check` returns 4 pure values, and
      ;;    `runtime-graph-hot-reload-verdict->http` maps all 4 verdicts totally in server feature layer.
      (let* ((specs (build-idwr-runtime-module-specs
                      inram-strided?: #t uma-ceiling-mib: 32768 os-floor-mib: 6144
                      spine-mib: 2600 emuu-cap-mib: 240 routed-full-mib: 16000)))
        (let-values (((ok? plan) (eval-feature-module-graph specs)))
          (check ok? => #t)
          (publish-active-idwr-runtime-module-plan! plan)
          (let-values (((v-ok g-ok p-ok t-ok) (idwr-runtime-graph-hot-reload-check specs)))
            (check v-ok => 'hot-reload-safe)
            (check (fx> g-ok 0) => #t)
            (check (feature-module-plan? p-ok) => #t)
            (check t-ok => '())
            (let ((http-ok   (runtime-graph-hot-reload-verdict->http v-ok g-ok p-ok t-ok))
                  (http-503  (runtime-graph-hot-reload-verdict->http 'no-active-plan 0 #f '()))
                  (http-422r (runtime-graph-hot-reload-verdict->http 'candidate-rejected g-ok 'bad-assert '()))
                  (http-422c (runtime-graph-hot-reload-verdict->http 'cold-option-tainted g-ok p-ok '(stratum2-regime))))
              (check (car http-ok)   => "200 OK")
              (check (car http-503)  => "503 Service Unavailable")
              (check (car http-422r) => "422 Unprocessable Entity")
              (check (car http-422c) => "422 Unprocessable Entity")))
          ;; 4. Shared single-adapter reuse across BOTH `Server.IdwrMesh` AND `Server.DelimitedControl`!
          (let* ((dc-st (delimited-gateway-handle-config-route! #f "GET /v1/admin/config/runtime-graph/status HTTP/1.1" "" ""))
                 (dc-pl (delimited-gateway-handle-config-route! #f "POST /v1/admin/config/runtime-graph/plan HTTP/1.1"
                          "{\"uma_ceiling_mib\":32768,\"os_floor_mib\":6144,\"spine_mib\":2600,\"emuu_cap_mib\":240,\"routed_full_mib\":16000}" "")))
            (check (car dc-st) => "200 OK")
            (check (hash-get (cdr dc-st) "has_active_plan") => #t)
            (check (car dc-pl) => "200 OK")
            (check (hash-get (cdr dc-pl) "stratum2_regime") => "inram-strided"))))
      ;; 5. DFlash Exact Monotonic Softcap Inverse Cutoff AST verification (`RED-NEG-PRDV-68A..69A`):
      ;;    `DFlashBlockTopKEntropyOp.` emits interior-guarded `lv_cut` / `c_cut` / `r_cut` before `tanh()`.
      (let ((ast ((.@ DFlashBlockTopKEntropyOp. .emit-ast) MetalTileLowering.)))
        (check (%sexp-contains? ast 'lv_cut) => #t)
        (check (%sexp-contains? ast 'c_cut) => #t)
        (check (%sexp-contains? ast 'r_cut) => #t)
        (check (%sexp-contains? ast 0.9995) => #t)))

    (test-case "Round-14: DFlash Single-Read Split-K Top-2/Entropy Merge, Zero-Runtime-Import Server Core & Adaptive RAM (RED-NEG-PRDV-70A..73A)"
      ;; 1. Adaptive Split-K count covers all K_fr in [1..65536] with S in [1..32] & <= 8 regs/thread (`RED-NEG-PRDV-70A`)
      (for-each
        (lambda (kfr)
          (let* ((s     (dflash-topk-splitk-count kfr))
                 (clen  (fxquotient (fx+ kfr (fx- s 1)) s))
                 (regs  (fxquotient (fx+ clen 255) 256)))
            (check (and (fx>= s 1) (fx<= s 32)) => #t)
            (check (fx>= (fx* s clen) kfr) => #t)
            (check (fx<= regs 8) => #t)))
        '(256 2048 2049 8192 16384 32768 65536))
      (check (dflash-topk-splitk-count 32768) => 16)
      ;; 2. Tile-AST structural verification for `DFlashBlockTopKSplitKOp.` & `DFlashBlockTopKMergeOp.` (`RED-NEG-PRDV-70A..71A`)
      (let ((sk-ast ((.@ DFlashBlockTopKSplitKOp. .emit-ast) MetalTileLowering.))
            (mg-ast ((.@ DFlashBlockTopKMergeOp. .emit-ast) MetalTileLowering.)))
        (check (%sexp-contains? sk-ast 'mg_dflash_topk_splitk_b) => #t)
        (check (%sexp-contains? sk-ast 'rv0) => #t)
        (check (%sexp-contains? sk-ast 'rv7) => #t)
        (check (%sexp-contains? sk-ast 'lv_cut) => #t)
        (check (%sexp-contains? mg-ast 'mg_dflash_topk_merge_b) => #t)
        (check (%sexp-contains? mg-ast 'sTopM) => #t)
        (check (%sexp-contains? mg-ast 'dm) => #t))
      ;; 3. Continuous proportional adaptive DFlash RAM budget (`RED-NEG-PRDV-73A`): zero 24576 binary cliff!
      (let ((b8  (dflash-adaptive-max-ram-mb 8192))
            (b16 (dflash-adaptive-max-ram-mb 16384))
            (b24 (dflash-adaptive-max-ram-mb 24576))
            (b32 (dflash-adaptive-max-ram-mb 32768))
            (b64 (dflash-adaptive-max-ram-mb 65536)))
        (check (fx= b8 128) => #t)
        (check (fx< b8 b16) => #t)
        (check (fx< b16 b24) => #t)
        (check (fx< b24 b32) => #t)
        (check (fx<= b32 512) => #t)
        (check (fx= b64 512) => #t)
        (check (fx= (dflash-effective-max-ram-mb 16384) b16) => #t)))

    (test-case "Round-15: 3-State Elastic VMM Pool, Cold-Byte BPAT Pruning, Apex Minimax Split & Typed Protocol Snapshot (RED-NEG-PRDV-74A..78A)"
      ;; 1. 3-State Stratum-2 Continuum + EMUU-KV Constant-State Lending + delta-swapouts==0 CBF (`RED-NEG-PRDV-74A`)
      (let* ((el-specs (build-idwr-runtime-module-specs
                         inram-strided?: #f elastic-vmm-pool?: #t ics-enabled?: #t
                         uma-ceiling-mib: 16384 os-floor-mib: 3072 avail-ram-mib: 9000
                         delta-swapouts: 0 spine-mib: 2200 emuu-cap-mib: 160 routed-full-mib: 24000))
             (no-ics   (build-idwr-runtime-module-specs
                         inram-strided?: #f elastic-vmm-pool?: #t ics-enabled?: #f
                         uma-ceiling-mib: 16384 os-floor-mib: 3072 avail-ram-mib: 9000
                         delta-swapouts: 0 spine-mib: 2200 emuu-cap-mib: 160 routed-full-mib: 24000))
             (swap-bad (build-idwr-runtime-module-specs
                         inram-strided?: #f elastic-vmm-pool?: #t ics-enabled?: #t
                         uma-ceiling-mib: 16384 os-floor-mib: 3072 avail-ram-mib: 9000
                         delta-swapouts: 1 spine-mib: 2200 emuu-cap-mib: 160 routed-full-mib: 24000)))
        (let-values (((ok-el plan-el) (eval-feature-module-graph el-specs))
                     ((ok-ni _pni)    (eval-feature-module-graph no-ics))
                     ((ok-sw _psw)    (eval-feature-module-graph swap-bad)))
          (check ok-el => #t)
          (check ok-ni => #f)
          (check ok-sw => #f)
          (check (idwr-plan-stratum2-regime plan-el) => 'elastic-overram-vmm-pool)
          (check (idwr-plan-elastic-vmm-pool? plan-el) => #t)
          (check (idwr-plan-vmm-lend-free-kv? plan-el) => #t)
          (check (idwr-plan-bpat-cold-miss-prune? plan-el) => #t)
          (check (idwr-plan-stratum2-regime plan-el) => 'elastic-overram-vmm-pool)
          (check (idwr-plan-cbf-min-os-headroom-mib plan-el) => 3072)
          (check (fx> (idwr-plan-cold-tail-simd-max-load plan-el) 0) => #t)
          ;; Checked `defprotocol-snapshot` + wire hash round-trip (`RED-NEG-PRDV-78A`)
          (let* ((snap (runtime-graph-plan->wire-snapshot plan-el))
                 (wh   (runtime-graph-plan->wire-hash plan-el)))
            (check (idwr-runtime-graph-wire-snapshot? snap) => #t)
            (check (hash-get wh "stratum2_regime") => "elastic-overram-vmm-pool")
            (check (hash-get wh "elastic_vmm_pool") => #t)
            (check (hash-get wh "bpat_cold_miss_prune") => #t)
            (check (hash-get wh "cbf_min_os_headroom_mib") => 3072))))
      ;; EMUU-KV constant-state lending prevents BigRabbit 30K concurrency collapse
      (check (emuu-kv-lend-mib 2048 160) => 1888)
      (check (fx> (elastic-pool-concurrency-cap 4096 160) (elastic-pool-concurrency-cap 4096 1024)) => #t)
      ;; 2. Residency-Aware Marginal Cold-Byte BPAT Tree Pruning (`RED-NEG-PRDV-75A`):
      ;;    Depth-0 anchor ALWAYS admitted (0-ULP); hot free-rider admitted; sglang#50336 cold-DMA pruned!
      (check (shannon-bpat-marginal-cold-expert-admissible? 0 100 2000 200 16 2 500000 10300) => #t)
      (check (shannon-bpat-marginal-cold-expert-admissible? 2 4000 2000 200 0 2 500000 10300) => #t)
      (check (shannon-bpat-marginal-cold-expert-admissible? 2 4000 2000 200 8 2 500000 10300) => #f)
      ;; 3. Apex/AdaOffload Adaptive Token-Load Minimax Offload Split & Trident Zero-`.item()` (`RED-NEG-PRDV-76A..77A`)
      (check (shannon-bpat-cold-tail-host-simd-admissible? 1 #f 220 1330 15) => #t)
      (check (shannon-bpat-cold-tail-host-simd-admissible? 1 #t 220 1330 15) => #f)
      (check (shannon-bpat-cold-tail-host-simd-admissible? 8 #f 220 1330 15) => #f)
      (check (shannon-bpat-adaptive-cold-tail-max-load 220 1330 15) => 6)
      (check (shannon-bpat-trident-zero-item-sync-count #t 8) => 1)
      (check (fx< (shannon-bpat-trident-zero-item-sync-count #t 8)
                  (shannon-bpat-trident-zero-item-sync-count #f 8)) => #t)
      ;; 4. Live HTTP adapter dry-run for `elastic_vmm_pool` via shared `Server.DelimitedControl` route
      (let ((el-http (delimited-gateway-handle-config-route! #f
                       "POST /v1/admin/config/runtime-graph/plan HTTP/1.1"
                       "{\"uma_ceiling_mib\":16384,\"os_floor_mib\":3072,\"avail_ram_mib\":9000,\"delta_swapouts\":0,\"spine_mib\":2200,\"emuu_cap_mib\":160,\"routed_full_mib\":24000,\"inram_strided\":false,\"elastic_vmm_pool\":true,\"cold_tail_host_simd_max_load\":3}"
                       "")))
        (check (car el-http) => "200 OK")
        (check (hash-get (cdr el-http) "stratum2_regime") => "elastic-overram-vmm-pool")
        (check (hash-get (cdr el-http) "cold_tail_host_simd_max_load") => 3)))

    (test-case "Round-16: Total 5-File HTTP Core Purity, Adaptive Delimited-Control Headroom & DFlash Cold-Byte Tree Pruning (RED-NEG-PRDV-79A..81A)"
      ;; 1. Adaptive desktop headroom preserves explicit overrides and resolves sentinel `0` positively (`RED-NEG-PRDV-80A`)
      (check (fx>= (adaptive-desktop-headroom-mib 0) 1024) => #t)
      (check (adaptive-desktop-headroom-mib 2048) => 2048)
      ;; 2. `dflash-tree-node-cold-byte-admissible?` invariants (`RED-NEG-PRDV-81A`):
      ;;    - In-RAM Strided: ZERO pruning overhead (`#t` even for low-prob forks)
      ;;    - Over-RAM depth-0 anchor: ALWAYS admitted (`0-ULP` integrity)
      ;;    - Over-RAM high-prob spine (`prob=0.90, d-cold-spine=1`) admitted while low-prob cold fork (`prob=0.25, d-cold-fork=3`) pruned!
      (check (dflash-tree-node-cold-byte-admissible? #t 2 #t 0.15) => #t)
      (check (dflash-tree-node-cold-byte-admissible? #f 0 #t 0.01) => #t)
      (check (dflash-tree-node-cold-byte-admissible? #f 1 #f 0.90) => #t)
      (check (dflash-tree-node-cold-byte-admissible? #f 1 #t 0.25) => #f)
      ;; 3. Live `dflash-build-entropy-tree!` with Over-RAM `cold-budget-fn` prunes low-prob cold forks
      ;;    while preserving depth-0 anchor & high-prob spine (`br-overram < br-inram`, `vn-overram >= 2`)!
      (let* ((bd    6)
             (htoks (make-u32vector (* bd 2) 0))
             (hmeta (make-f32vector (* bd 4) 0.0))
             (ot-in (make-s32vector 6 0))
             (op-in (make-s32vector 6 -1))
             (ot-ov (make-s32vector 6 0))
             (op-ov (make-s32vector 6 -1))
             (tau   (lambda (B) (fl+ 1.0 (fl* 0.08 (exact->inexact (fx- B 1))))))
             (cold-fn (lambda (depth is-fork? prob)
                        (dflash-tree-node-cold-byte-admissible? #f depth is-fork? prob))))
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (u32vector-set! htoks (fx* r 2) (fx+ 100 r))
          (u32vector-set! htoks (fx+ (fx* r 2) 1) (fx+ 200 r))
          (f32vector-set! hmeta (fx* r 4) (if (fx= r 1) 0.60 0.35))
          (f32vector-set! hmeta (fx+ (fx* r 4) 1) 0.25))
        (let-values (((vn-in br-in _el-in)
                      (dflash-build-entropy-tree! 42 htoks hmeta bd ot-in op-in 6 0.5 20.0 tau #t #t 0.03 0.25 1.0 65536 #f))
                     ((vn-ov br-ov _el-ov)
                      (dflash-build-entropy-tree! 42 htoks hmeta bd ot-ov op-ov 6 0.5 20.0 tau #t #t 0.03 0.25 1.0 65536 cold-fn)))
          (check (fx> br-in 0) => #t)
          (check (fx= br-ov 0) => #t)
          (check (fx>= vn-ov 2) => #t)
          (check (s32vector-ref ot-ov 0) => 42)
          (check (s32vector-ref op-ov 0) => -1))))))
