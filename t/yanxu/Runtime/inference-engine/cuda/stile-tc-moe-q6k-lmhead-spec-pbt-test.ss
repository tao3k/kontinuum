;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Tests (`REQ-EDVM-85..88`):
;;;   - Portable `s-tile-lang` `mpe=24` parallel MoE deduplicator, `128-bit
;;;     ldg-u4` `Q4_K` Gate+Up, INT8 TC `m16n8k32` `Q5_K` Down, Single-Pass
;;;     `M=5..24` INT8 TC `Q6_K` Fused-Argmax LM-Head, & Speculative `EMMU`
;;;     FP16-Store / FP32-Acc `GDN` (`STileLangNoCEscapeContract.` + `s-tile-lang
;;;     +cuda` firewall `<= 6,240 B <= 12,288 B`, `0-ULP`, `haz=()`),
;;;   - Exhaustive `Q6_K` branchless 6-bit `q -> int8(q - 32)` bijection (`0..63`),
;;;   - `EMMU` FP16-GDN `B * K <= 24` disjoint ring slots & `spec-drafter.ss`
;;;     lookahead-aware local-repeat resilience (`M=8` preserved on indentation/echo),
;;;   - Frozen 17-file anti-C-escape ratchet & zero FlashAttention contamination.
;;; (`t/yanxu/Runtime/inference-engine/cuda/stile-tc-moe-q6k-lmhead-spec-pbt-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/abi/c/tree c-tree->string)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast sexpr->c-tree)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/interface stl.)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/profiles/platforms/cuda-formal-policy cfp.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/nvrtc-certify nvrtc.)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter dr.))

(export stile-tc-moe-q6k-lmhead-spec-pbt-test)

(def (%str-has? hay ndl)
  (let ((hn (string-length hay)) (nn (string-length ndl)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) ndl) #t)
            (else (lp (fx+ i 1)))))))

(def stile-tc-moe-q6k-lmhead-spec-pbt-test
  (test-suite "s-tile-lang mpe=24 TC MoE, Q6_K TC LM-Head, EMMU FP16-GDN Spec & Lookahead Drafter PBT"

    (test-case "Anti-C-Escape Contract certifies portable MoE & LM-Head/GDN tiles + frozen 17-file ratchet"
      (let* ((B stl.TileLoweringBase.)
             (r-ratchet (stl.audit-cuda-ast-legacy-ratchet))
             (r-rt      (stl.audit-runtime-no-new-gpu-dsl-escape))
             (r-s1      (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-moe-tc-tiles.ss"))
             (r-s2      (stl.certify-source-no-c-escape "kernel/s-tile-lang/portable-lmhead-gdn-tiles.ss"))
             (r-ir1     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-moe-tc-int8-unit B)))
             (r-ir2     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-lmhead-q6k-tc-unit B)))
             (r-ir3     (stl.certify-portable-tile-ir-no-c-escape (stl.emit-portable-emmu-fp16-gdn-spec-unit B))))
        (check (stl.no-c-escape-receipt-admitted? r-ratchet) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-rt) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-s1) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-s2) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir1) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir2) => #t)
        (check (stl.no-c-escape-receipt-admitted? r-ir3) => #t)
        (check (fx= (length stl.+stile-frozen-legacy-cuda-ast-files+) 17) => #t)))

    (test-case "s-tile-lang +cuda firewall certifies mpe=24 TC MoE, Q6_K TC LM-Head & Spec FP16-GDN (<= 6,240 B, 0-ULP)"
      (let* ((L    stl-cuda.CudaTileLowering.)
             (phys (stl-cuda.derive-cuda-physics-from-hw-caps 8 9 58 101376 102400 32 300 l2-cache-bytes: 50331648))
             (c1   (sexpr->c-tree (stl.emit-portable-moe-tc-int8-unit L) #t))
             (c2   (sexpr->c-tree (stl.emit-portable-lmhead-q6k-tc-unit L) #t))
             (c3   (sexpr->c-tree (stl.emit-portable-emmu-fp16-gdn-spec-unit L) #t)))
        (let-values (((src recs)
                      (nvrtc.cuda-certify-and-render-nvrtc-bundle!
                        phys
                        (list (list 'stile-moe-tc-int8  'high-occ-cta 14 c1)
                              (list 'stile-lm-q6k-tc    'high-occ-cta 10 c2)
                              (list 'stile-f16-gdn-spec 'high-occ-cta 10 c3)))))
          (check (length recs) => 3)
          (for-each (lambda (ent)
                      (let ((r (if (pair? ent) (cdr ent) ent)))
                        (check (.@ r admitted?) => #t)
                        (check (.@ r zero-ulp-ok?) => #t)
                        (check (.@ r smem-hazards) => '())
                        (check (fx<= (.@ r sram-bytes) 6240) => #t)))
                    recs)
          (check (%str-has? src "kont_stile_moe_group_experts_m24_f32") => #t)
          (check (%str-has? src "kont_stile_tc_int8_moe_grouped_q4k_swiglu_m24_f32") => #t)
          (check (%str-has? src "kont_stile_tc_int8_moe_grouped_q5k_down_m24_f32") => #t)
          (check (%str-has? src "kont_stile_tc_int8_lmhead_q6k_argmax_f32") => #t)
          (check (%str-has? src "kont_stile_gdn_state_multisess_spec_f16store_f32") => #t)
          (check (%str-has? src "mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32") => #t)
          (check (%str-has? src "FlashAttention") => #f)
          (check (%str-has? src "cublasLt") => #f))))

    (test-case "Exhaustive Q6_K branchless 6-bit q -> int8(q - 32) bijection across all 64 nibbles"
      (let lp ((q 0))
        (when (fx< q 64)
          (let* ((b  (bitwise-ior (bitwise-and q 31)
                                  (* (bitwise-and (bitwise-xor q 63) 32) 7)))
                 (s8 (if (fx< b 128) b (fx- b 256))))
            (check (and (fx>= b 0) (fx< b 256)) => #t)
            (check s8 => (fx- q 32)))
          (lp (fx+ q 1)))))

    (test-case "EMMU FP16-GDN B x K <= 24 admission & spec-drafter lookahead resilience on local repeats"
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 6 4 24 24) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 8 3 24 24) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 4 3 24 24) => #t)
      (check (cfp.cuda-profile-multisess-spec-wave-admit? 7 4 24 24) => #f)
      ;; Verify lookahead-aware %find-prior-pos skips short local repeat (avail=2) to find Turn-1 M=8 match!
      (let ((d (dr.create-cuda-autonomous-drafter max-m: 8 allow-m8?: #t zero-replay?: #t)))
        ;; Turn 1: repeated indentation tokens followed by 10 distinct continuation tokens
        (dr.cuda-autonomous-drafter-ingest-list! d '(220 220 220 220 101 102 103 104 105 106 107 108 109 110))
        ;; Turn 2: local run of 5 repeated indentation tokens — naive most-recent match gives avail=1 -> M=1!
        (dr.cuda-autonomous-drafter-ingest-list! d '(220 220 220 220 220))
        (let-values (((draft m mlen) (dr.cuda-autonomous-drafter-propose d 220 remaining: 32)))
          (check m => 8)
          (check (fx>= mlen 3) => #t)
          (check (length draft) => 8))))))
