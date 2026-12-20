;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Verification Suite for:
;;;   1. Bare-Metal Macro-Time `c-ast` / `c-abi` -> `c-declare` + `##c-code`
;;;      Zero-`___CFUN_` GVM Host Basic-Block Inlining (`compiler/abi/gvm-c-inline.ss`)
;;;      & Exact 256B `kont_gpu_dispatch_t` C-ABI Offset Conservation
;;;   2. True 5/5 Multi-Backend (`metal`, `cuda`, `rocm`, `ascend`, `vulkan`)
;;;      Unified `c-node` CST Lowering, `c-tree-validate!`, & `10880 B` SRAM Parity
;;;   3. Closed-Alphabet `dsl/tile-op-spec-v1` Schema (`additionalProperties: false`)
;;;   4. CST-First & Comment-Stripped `audit-shader-file` Zero False Positives

(import :std/test
        (only-in :clan/poo/object .@ .call .mix)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gvm-c-inline
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-spec-frontend)

(export gvm-c-ast-inline-and-cst-convergence-test)

;; Compile-time `c-ast` + `c-abi` -> `c-declare` + `##c-code` bare-metal specimen
;; modeling the exact 256B `kont_gpu_dispatch_t` blind-tape descriptor (`0` `___CFUN_` frames).
(define-gvm-c-ast-primitives
  (includes "<stdint.h>" "<stddef.h>")
  (audit-0ulp? #t)
  (c-abi-struct kont_gvm_disp_probe_t gvm-disp 64
    (uint32_t kind)
    (uint32_t pso_id)
    (uint32_t grid 3)
    (uint32_t block 3)
    (uint32_t indir_buf)
    (uint32_t indir_off)
    (uint8_t  n_bufs)
    (uint8_t  n_imms)
    (uint8_t  flags)
    (uint8_t  pad0)
    (uint32_t buf_ids 12)
    (uint32_t buf_off 12)
    (uint8_t  buf_slot 12)
    (uint8_t  imm_slot 8)
    (uint8_t  imm_off 8)
    (uint8_t  imm_len 8)
    (uint8_t  imm_data 64)
    (uint32_t reserved 4))
  (c-ast
    (c-inline-fn int32_t kont_gvm_probe_seqlock_ok ((uint64_t s0) (uint64_t s1))
      (return (?: (and (== (bit-and s0 (ul 1)) (ul 0)) (== s0 s1)) (int 1) (int 0))))
    (c-inline-fn int32_t kont_gvm_probe_pack_disp
      (((uint8_t *) tape) (uint32_t pso) (uint32_t gx) (uint32_t b0))
      (decl (kont_gvm_disp_probe_t *) d (cast (kont_gvm_disp_probe_t *) tape))
      (set! (ptr-field d kind) (u 0))
      (set! (ptr-field d pso_id) pso)
      (set! (ref (ptr-field d grid) (u 0)) gx)
      (set! (ptr-field d n_bufs) (cast uint8_t (u 1)))
      (set! (ref (ptr-field d buf_ids) (u 0)) b0)
      (return (cast int32_t (+ (ptr-field d pso_id) (ref (ptr-field d grid) (u 0)))))))
  (primitives
    (gvm-probe-seqlock-ok? ((s0 u64) (s1 u64)) -> bool kont_gvm_probe_seqlock_ok)
    (gvm-probe-pack-disp!  ((tape u8vector) (pso u32) (gx u32) (b0 u32)) -> i32 kont_gvm_probe_pack_disp)))

(def gvm-c-ast-inline-and-cst-convergence-test
  (test-suite "Bare-Metal GVM ##c-code C-AST Inliner & 5/5 CST Convergence"

    (test-case "1. Exact 256B kont_gpu_dispatch_t C-ABI static offsets & zero-CFUN ##c-code execution"
      (check +gvm-disp-sizeof+ => 256)
      (check +gvm-disp-alignof+ => 64)
      (check +gvm-disp-kind-offset+ => 0)
      (check +gvm-disp-pso_id-offset+ => 4)
      (check +gvm-disp-grid-offset+ => 8)
      (check +gvm-disp-block-offset+ => 20)
      (check +gvm-disp-indir_buf-offset+ => 32)
      (check +gvm-disp-n_bufs-offset+ => 40)
      (check +gvm-disp-buf_ids-offset+ => 44)
      (check +gvm-disp-buf_off-offset+ => 92)
      (check +gvm-disp-buf_slot-offset+ => 140)
      (check +gvm-disp-imm_slot-offset+ => 152)
      (check +gvm-disp-imm_off-offset+ => 160)
      (check +gvm-disp-imm_len-offset+ => 168)
      (check +gvm-disp-imm_data-offset+ => 176)
      (check +gvm-disp-reserved-offset+ => 240)
      ;; Live GVM basic-block inline execution (`##c-code`)
      (check (gvm-probe-seqlock-ok? 1024 1024) => #t)
      (check (gvm-probe-seqlock-ok? 1025 1025) => #f)
      (check (gvm-probe-seqlock-ok? 1024 1026) => #f)
      (let ((tape (make-u8vector 256 0)))
        (check (gvm-probe-pack-disp! tape 19 64 7) => 83)
        (check (u8vector-ref tape +gvm-disp-pso_id-offset+) => 19)
        (check (u8vector-ref tape +gvm-disp-grid-offset+) => 64)
        (check (u8vector-ref tape +gvm-disp-n_bufs-offset+) => 1)
        (check (u8vector-ref tape +gvm-disp-buf_ids-offset+) => 7)))

    (test-case "2. True 5/5 backend unified c-node CST lowering, validation & 10880B SRAM parity"
      (let* ((op (.mix Fp16HighThroughput.
                       RmsNormQ8Prologue.
                       QuantQ4_0.
                       NarrowVerify16Pad4Schedule.
                       ClosedSetShortlistEpilogue.
                       TiledMmaSkeleton.))
             (ls (all-tile-lowerings))
             (backends
               (map (lambda (lr)
                      (let* ((ast  (.call op .emit-ast lr))
                             (tree (tile-kernel-ast->c-tree (.@ lr backend-id) ast))
                             (sum  (c-tree-summary tree)))
                        (check (c-tree-validate! tree) => #t)
                        (check (c-tree-static-sram-bytes tree) => 10880)
                        (check (c-tree-audit-0ulp-clean? tree) => #t)
                        (cdr (assq 'backend sum))))
                    ls)))
        (check (length ls) => 5)
        (check backends => '(apple-metal cuda cuda ascend vulkan))))

    (test-case "3. Closed-alphabet JSON schema (additionalProperties: false) & unknown-key rejection"
      (check (not (not (string-contains +tile-op-spec-json-schema+ "\"additionalProperties\":false"))) => #t)
      (check (not (not (string-contains +tile-op-spec-json-schema+ "\"fused_transforms\""))) => #t)
      (check (not (not (string-contains +tile-op-spec-json-schema+ "\"overrides\""))) => #t)
      (tile-op-cas-clear!)
      (let* ((j-ok    "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"prologue\":\"rmsnorm-q8\",\"quant\":\"q4_0\",\"epilogue\":\"closed-set-shortlist\",\"profile\":\"narrow-verify-16-pad4\"}")
             (j-extra "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\",\"rogue_field\":1}")
             (j-ovbad "{\"schema\":\"dsl/tile-op-spec-v1\",\"base_op\":\"paired-k-verify\",\"quant\":\"q4_0\",\"epilogue\":\"linear-store\",\"profile\":\"narrow-verify-8-pad4\",\"overrides\":{\"rogue_bm\":16}}")
             (r-ok    (synthesize-tile-op-from-json j-ok))
             (r-extra (synthesize-tile-op-from-json j-extra))
             (r-ovbad (synthesize-tile-op-from-json j-ovbad)))
        (check (.@ r-ok admitted?) => #t)
        (check (.@ r-ok sram-bytes) => 10880)
        (check (.@ r-extra admitted?) => #f)
        (check (.@ r-extra reason) => 'unknown-spec-property)
        (check (.@ r-ovbad admitted?) => #f)
        (check (.@ r-ovbad reason) => 'unknown-override-property)))

    (test-case "4. Lexical comment/string stripping & CST Audit0ULP gate eliminate false positives"
      (let* ((commented-src
               (string-append
                 "/* Audit0ULP rule: never call fast::exp(x) or __expf(x)! */\n"
                 "// Single-line note: fastMathEnabled = YES is forbidden\n"
                 "const char* msg = \"fast::exp in string literal\";\n"
                 "__global__ void kont_clean_k(float* out) { out[0] = expf(1.0f); }\n"))
             (stripped (c-strip-comments-and-strings commented-src))
             (clean-cst (sexpr->c-tree '(cuda-unit (cuda-global-kernel kont_clean_k (((float *) out)) (set! (ref out (u 0)) (expf (f 1.0))))) #t))
             (dirty-cst (sexpr->c-tree '(cuda-unit (cuda-global-kernel kont_dirty_k (((float *) out)) (set! (ref out (u 0)) (call __expf (f 1.0))))) #t)))
        (check (string-contains stripped "fast::exp") => #f)
        (check (string-contains stripped "__expf(") => #f)
        (check (string-contains stripped "fastMathEnabled = YES") => #f)
        (check (not (not (string-contains stripped "expf(1.0f)"))) => #t)
        (check (c-tree-audit-0ulp-clean? clean-cst) => #t)
        (check (c-tree-audit-0ulp-clean? dirty-cst) => #f)
        (check (pair? (c-tree-audit-0ulp-report dirty-cst)) => #t)))))
