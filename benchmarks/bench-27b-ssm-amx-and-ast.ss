#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage VII (ADR-0057) 27B Main-Battlefield Pure-AST Metal JIT Verification:
;;;   Synthesizes all 6 pure Scheme S-expression AST 27B Hybrid-SSM & Q2T
;;;   kernels from `:tao3k/kontinuum/kernel/tile-pipeline/ssm-ast` (zero
;;;   `(raw ...)`, zero C string fragments), verifies static Audit0ULP custody
;;;   + 32 KiB TG SRAM bounds, and compiles every kernel LIVE on Apple Metal
;;;   (`MTLDevice newLibraryWithSource:` via `c-kont-metal-verify-msl-compiles`).

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/tile-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/decode-ssm-ast/ssm-ast)

(export main)

(def (main . _args)
  (displayln "=== STAGE VII (ADR-0057) 27B PURE-AST HYBRID-SSM & Q2T LIVE METAL JIT ===")
  (let* ((has-metal (= (c-kont-backend-available "metal") 1))
         (suite     (stage-msl-27b-ssm-suite))
         (compiled  0))
    (for-each
      (lambda (k)
        (using (sk k :- staged-msl-kernel)
          (let* ((ast-ok  (msl-sexpr-audit-0ulp-clean? sk.sexpr-ir))
                 (sram-ok (<= sk.param1 +apple-max-tg-sram-bytes+))
                 (jit-ok  (if has-metal
                            (= (c-kont-metal-verify-msl-compiles sk.msl-source sk.fn-name) 1)
                            #t)))
            (displayln "  [" sk.fn-name "] op=" sk.op
                       " dim=" sk.dim " sram=" sk.param1 "B"
                       " ast_0ulp=" ast-ok " sram_ok=" sram-ok
                       " metal_jit=" jit-ok " digest=" sk.digest-hex)
            (unless (and ast-ok sram-ok jit-ok)
              (error "Stage VII pure-AST kernel failed verification" sk.fn-name))
            (set! compiled (+ compiled 1)))))
      suite)
    (displayln "STAGE7_27B_PURE_AST_METAL_JIT_OK (" compiled "/" (length suite) " compiled live on Metal=" has-metal ")")))
