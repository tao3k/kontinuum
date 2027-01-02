;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests (`REQ-EDVM-89..92`):
;;;   - Portable `s-tile-lang` SM-balanced `M_tile=8` INT8 TC (`shexp_gu_m8`,
;;;     `q8_0_gemm_m8`, `q8_0_fused4_m8`, `q4k_tc_m24`), single-pass `257`-CTA
;;;     `router_m24`, `EMMU Q8-GDN` (`128 B`/row warp-coalesced symmetric INT8,
;;;     `-49%` DRAM & VRAM), & heterogeneous per-session `(K_b)` speculative GDN
;;;     (`STileLangNoCEscapeContract.` + `s-tile-lang +cuda` firewall),
;;;   - Exact branchless `Q8-GDN` byte sign-extension bijection & `<= 52%` VRAM
;;;     compression bound (`16.22 MiB` vs `31.46 MiB` per slot, `B <= 32`),
;;;   - Randomized heterogeneous `(K_b)` prefix-sum partition & disjoint ring
;;;     injection (`0` cross-session aliasing, `0` lockstep fallback),
;;;   - Frozen 17-file anti-C-escape ratchet, zero FlashAttention/cuBLASLt, and
;;;     unified `emmu-unified-serve.ss` procedure contract checks.
;;; (`t/yanxu/Runtime/inference-engine/cuda/stile-shackle-excision-emmu-q8-hetero-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast sexpr->c-tree)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/nvrtc-certify nvrtc.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/emmu-unified-serve eu.))

(export stile-shackle-excision-emmu-q8-hetero-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def (%lcg-next s)
  (bitwise-and (+ (* s 1103515245) 12345) #x7fffffff))

(def (%alloc-hetero-rings caps max-s)
  (let* ((B (length caps))
         (used (make-vector max-s #f))
         (rings (make-vector B #f))
         (nxt 0))
    (let ((take! (lambda ()
                   (let lp ((i nxt))
                     (cond ((fx>= i max-s) (error "slot exhausted" max-s caps))
                           ((vector-ref used i) (lp (fx+ i 1)))
                           (else (vector-set! used i #t) (set! nxt (fx+ i 1)) i))))))
      (let lp ((cs caps) (bi 0))
        (when (pair? cs)
          (let* ((k (car cs)) (r (make-vector k 0)))
            (let klp ((j 0))
              (when (fx< j k)
                (vector-set! r j (take!))
                (klp (fx+ j 1))))
            (vector-set! rings bi r))
          (lp (cdr cs) (fx+ bi 1)))))
    rings))

(def stile-shackle-excision-emmu-q8-hetero-pbt-test
  (test-suite "s-tile-lang Shackle Excision, EMMU Q8-GDN & Heterogeneous Speculative Wave PBT"

    (test-case "Anti-C-Escape Contract certifies portable TC fast, router & EMMU Q8/hetero units + 17-file ratchet"
      (let* ((B stl.TileLoweringBase.)
             (r-ratchet (stl.audit-cuda-ast-legacy-ratchet))
             (r-rt      (stl.audit-runtime-no-new-gpu-dsl-escape))
             (r-s1      (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-tc-fast-tiles.ss"))
             (r-s2      (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-emmu-hetero-tiles.ss"))
             (r-s3      (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-lmhead-gdn-tiles.ss"))
             (r-ir1     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-tc-fast-m8-and-q4k-unit B)))
             (r-ir2     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-emmu-q8-and-hetero-gdn-unit B)))
             (r-ir3     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-emmu-fp16-gdn-spec-unit B))))
        (check (stl.no-c-escape-receipt-admitted? r-ratchet) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-rt) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-s1) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-s2) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-s3) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir1) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir2) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir3) => #t)
        (check (fx= (length stl.+stile-frozen-legacy-cuda-ast-files+) 17) => #t)))

    (test-case "s-tile-lang +cuda firewall certifies all 10 new Slot-7 kernels (<= 6,240 B, 0-ULP, 0 ITS hazard)"
      (let* ((L    stl-cuda.CudaTileLowering.)
             (phys (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (c1   (sexpr->c-tree (stl.emit-portable-tc-fast-m8-and-q4k-unit L) #t))
             (c2   (sexpr->c-tree (stl.emit-portable-emmu-q8-and-hetero-gdn-unit L) #t))
             (c3   (sexpr->c-tree (stl.emit-portable-lmhead-q6k-tc-unit L) #t)))
        (let-values (((src recs)
                      (nvrtc.cuda-certify-and-render-nvrtc-bundle!
                        phys
                        (list (list 'stile-tc-fast-m8-q4k 'high-occ-cta 10 c1)
                              (list 'stile-emmu-q8-hetero 'high-occ-cta 10 c2)
                              (list 'stile-lm-q6k-rtr24   'high-occ-cta 10 c3)))))
          (check (length recs) => 3)
          (for-each (lambda (ent)
                      (let ((r (if (pair? ent) (cdr ent) ent)))
                        (check (.@ r admitted?) => #t)
                        (check (.@ r zero-ulp-ok?) => #t)
                        (check (.@ r smem-hazards) => '())
                        (check (fx<= (.@ r sram-bytes) 6240) => #t)))
                    recs)
          (for-each (lambda (kn) (check (%str-has? src kn) => #t))
                    '("kont_stile_tc_int8_shexp_gu_m8_f32"
                      "kont_stile_tc_int8_q8_0_gemm_m8_f32"
                      "kont_stile_tc_int8_q8_0_fused4_m8_f32"
                      "kont_stile_tc_int8_moe_grouped_q4k_tc_m24_f32"
                      "kont_stile_gdn_f32_to_q8_slot"
                      "kont_stile_gdn_state_multisess_q8store_f32"
                      "kont_stile_gdn_conv1d_silu_hetero_spec_f32"
                      "kont_stile_gdn_state_hetero_spec_f16store_f32"
                      "kont_stile_gdn_state_hetero_spec_q8store_f32"
                      "kont_stile_router_logits_m24_f32"
                      "mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32"))
          (check (%str-has? src "FlashAttention") => #f)
          (check (%str-has? src "cublasLt") => #f)
          (check (%str-has? src "? v : __shfl_xor_sync") => #f))))

    (test-case "EMMU Q8-GDN exact byte sign-extension bijection (0..255) & 48.4% DRAM/VRAM compression bound"
      ;; Branchless arithmetic sign-extend: ((b ^ 128) - 128) == signed int8 for all 256 byte values
      (let lp ((b 0))
        (when (fx< b 256)
          (let ((s-branchless (fx- (bitwise-xor b 128) 128))
                (s-ref        (if (fx< b 128) b (fx- b 256))))
            (check s-branchless => s-ref)
            (check (and (fx>= s-branchless -128) (fx<= s-branchless 127)) => #t))
          (lp (fx+ b 1))))
      ;; Per-slot storage for 30 GDN layers (32 heads x 128 rows x 128 cols):
      ;; FP16 = 30 * 32 * 128 * 128 * 2 = 31,457,280 B (~30.00 MiB state + 1.46 MiB conv = 31.46 MiB)
      ;; Q8   = 30 * 32 * 128 * (128 + 4) = 16,220,160 B (~15.47 MiB state + 1.46 MiB conv)
      (let* ((f16-state-b (* 30 32 128 128 2))
             (q8-state-b  (* 30 32 128 (+ 128 4)))
             (q8-32-total (* 33 (+ q8-state-b (* 30 3 8192 4))))
             (f16-24-total (* 25 (+ f16-state-b (* 30 3 8192 4)))))
        (check (< (* q8-state-b 100) (* f16-state-b 52)) => #t)
        ;; 32 active Q8-GDN sessions (+ 1 prefix) fit inside LESS VRAM than 24 FP16-GDN sessions!
        (check (< q8-32-total f16-24-total) => #t)))

    (test-case "Randomized heterogeneous (K_b) prefix-sum partition & disjoint ring bijection across 64 waves"
      (let loop ((trial 0) (seed 20261230))
        (when (fx< trial 64)
          (let* ((s1 (%lcg-next seed))
                 (B  (fx+ 1 (fxmodulo s1 12)))
                 (s-cur s1)
                 (caps '())
                 (sum-m 0))
            (let build ((bi 0))
              (when (fx< bi B)
                (set! s-cur (%lcg-next s-cur))
                (let* ((rem-sess (fx- B (fx+ bi 1)))
                       (budget   (fx- 32 (fx+ sum-m rem-sess)))
                       (raw-k    (if (fx= (fxmodulo s-cur 3) 0) 1 (fx+ 2 (fxmodulo (fxarithmetic-shift-right s-cur 4) 7))))
                       (k        (max 1 (min raw-k budget))))
                  (set! caps (cons k caps))
                  (set! sum-m (fx+ sum-m k)))
                (build (fx+ bi 1))))
            (let* ((caps-ord (reverse caps))
                   (rings    (%alloc-hetero-rings caps-ord 32))
                   (seen     (make-vector 32 #f))
                   (off      0))
              (check (fx<= sum-m 32) => #t)
              (let verify ((cs caps-ord) (bi 0))
                (when (pair? cs)
                  (let* ((k (car cs)) (r (vector-ref rings bi)))
                    (check (vector-length r) => k)
                    (let klp ((j 0))
                      (when (fx< j k)
                        (let ((sl (vector-ref r j)))
                          (check (and (fx>= sl 0) (fx< sl 32)) => #t)
                          (check (vector-ref seen sl) => #f)
                          (vector-set! seen sl #t))
                        (klp (fx+ j 1))))
                    (set! off (fx+ off k)))
                  (verify (cdr cs) (fx+ bi 1))))
              (check off => sum-m))
            (loop (fx+ trial 1) s-cur)))))

    (test-case "Unified EMMU serving API exports are bound cleanly"
      (check (procedure? eu.cuda-emmu-unified-attach!) => #t)
      (check (procedure? eu.cuda-emmu-unified-init-rings!) => #t)
      (check (procedure? eu.cuda-emmu-hetero-verify-wave!) => #t)
      (check (procedure? eu.cuda-emmu-single-stream-generate!) => #t)
      (check (procedure? eu.cuda-emmu-hetero-generate!) => #t)
      (check (procedure? eu.cuda-emmu-oopp-super32-longctx-probe!) => #t)
      (check (procedure? eu.cuda-emmu-unified-detach!) => #t))))
