;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Adversarial PBT for `SG-1..SG-4` (`ShannonStructuredIrUnificationAndAstCollapseLaw`):
;;;   - SG-ATK-1: Structural decode certificate parity (`BoundedKl` on in-RAM DFlash,
;;;               exact caller-floor & recurrent `ArgmaxInvariant` preservation).
;;;   - SG-ATK-2: Single-pass fused forced-prefix cap up to `B <= 32` (no 17..32 split).
;;;   - SG-ATK-3 / SG-2: Open-recursion POO `StructuredIrPackRegistry.` (`plan-dsl`,
;;;               `tool-call-json`, `sexpr-code`, `json-object`) + dynamic `.mix` extension
;;;               + `parse-response-format` `grammar` pack & ANTLR4 + fail-closed rejection.
;;;   - Adaptive KV-cache / repeated-content self-synthesizing grammar (`AdaptiveKvGrammarSynthesizer.`).
;;;   - SG-ATK-5 / SG-ATK-6: Zero-GPU `StreamingAstDrafter.` prose isolation, delimiter-stack
;;;               & scoped AST continuation drafting, and `dfCap` graft bound.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/streaming-ast-drafter
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-schema-compiler
        :tao3k/kontinuum/runtime/residency/features/idwr-nodecode-collapse/dfa-collapse)

(export shannon-structured-ir-unification-and-ast-collapse-pbt-test)

(def shannon-structured-ir-unification-and-ast-collapse-pbt-test
  (test-suite "SG-1..SG-4: Structured IR POO Unification, Cert Parity, & Streaming AST Collapse"

    (test-case "SG-ATK-1: Structural decode certificate sync beats stale prefill ZeroUlpExact while respecting floors"
      ;; In-RAM strided coalesced DFlash non-recurrent turn with callerFloor=0 -> BoundedKl (0)
      (check (ecc-structural-decode-cert-rank #t #t #t #t #f 0 2) => 0)
      ;; Caller exact floor (>= 2) is NEVER weakened
      (check (ecc-structural-decode-cert-rank #t #t #t #t #f 2 0) => 2)
      ;; Recurrent GDN model preserves >= ArgmaxInvariant (1)
      (check (ecc-structural-decode-cert-rank #t #t #t #t #t 0 0) => 1)
      ;; Uncoalesced / no DFlash falls back safely to prewiredMinRank
      (check (ecc-structural-decode-cert-rank #t #t #f #t #f 0 2) => 2))

    (test-case "SG-ATK-2: Single-pass fused forced-prefix cap stays within B <= 16 coalesced BoundedKl wave-union fastpath"
      (check (ecc-fused-forced-prefix-batch-cap 12 64) => 12)
      (check (ecc-fused-forced-prefix-batch-cap 16 64) => 16)
      (check (ecc-fused-forced-prefix-batch-cap 20 64) => 16)
      (check (ecc-fused-forced-prefix-batch-cap 40 64) => 16)
      (check (ecc-fused-forced-prefix-batch-cap 12 8) => 8)
      (check (structured-open-span-warm-continue? 0) => #f)
      (check (structured-open-span-warm-continue? 1) => #t))

    (test-case "SG-ATK-4 / SG-2: Open-recursion POO StructuredIrPackRegistry + grammar response_format + fail-closed"
      ;; Built-in `:gerbil-parser` `deflanguage` packs resolve in O(1) via POO slot lookup
      (for-each
        (lambda (nm)
          (let ((snap (resolve-builtin-structured-ir-pack nm)))
            (check (grammar-turn-snapshot? snap) => #t)))
        '("json-object" "tool-call-json" "plan-dsl" "sexpr-code" "thought-graph-ast"))
      ;; Unknown pack fails closed (#f)
      (check (resolve-builtin-structured-ir-pack "unknown-pack") => #f)
      (check (structured-ir-normalize-and-compile-snapshot "grammar-pack" "unknown-pack") => #f)
      ;; Open POO `.mix` extension adds a custom pack prototype with ZERO `cond` edits!
      (let* ((custom-proto (.o (:: self StructuredIrGrammarPrototype.)
                               (grammar-id := 'plan-dsl)
                               (pack-name := "custom-plan-alias")))
             (ext-reg      (structured-ir-registry-extend (.o (custom-plan-alias := custom-proto)))))
        (check (grammar-turn-snapshot? (resolve-builtin-structured-ir-pack "custom-plan-alias" ext-reg)) => #t))
      ;; OpenAI `response_format` grammar pack & ANTLR4 parse + compile cleanly
      (let* ((rf-pack (parse-response-format (hash ("type" "grammar") ("pack" "plan-dsl"))))
             (rf-g4   (parse-response-format (hash ("type" "grammar")
                                                   ("antlr4" "grammar mini; root : 'ok' | 'err' ;")))))
        (check (response-format-spec-kind rf-pack) => 'grammar-pack)
        (check (grammar-turn-snapshot?
                 (structured-ir-normalize-and-compile-snapshot "grammar-pack" (response-format-spec-payload rf-pack)))
               => #t)
        (check (response-format-spec-kind rf-g4) => 'antlr4)
        (check (grammar-turn-snapshot?
                 (structured-ir-normalize-and-compile-snapshot "antlr4" (response-format-spec-payload rf-g4)))
               => #t)))

    (test-case "Adaptive KV-cache / repeated-content self-synthesizing grammar respects two-hit ROI gate"
      (let* ((reg (create-grammar-catalog-registry))
             (sample "{\"service\":\"kv\",\"status\":\"ok\"}")
             (fkey "kv-shape-test-v1"))
        ;; First observation (seen=1): ROI gate blocks one-shot synthesis waste!
        (let-values (((ok1? _gid1 snap1)
                      (adaptive-kv-grammar-observe-and-synthesize! fkey sample reg: reg)))
          (check ok1? => #f)
          (check snap1 => #f))
        ;; Second observation (seen=2, 2*64 > 96): automatically synthesizes & pins LALR(1) grammar!
        (let-values (((ok2? _gid2 snap2)
                      (adaptive-kv-grammar-observe-and-synthesize! fkey sample reg: reg)))
          (check ok2? => #t)
          (check (grammar-turn-snapshot? snap2) => #t))
        ;; Third observation: O(1) cache hit without re-compilation!
        (let-values (((ok3? _gid3 snap3)
                      (adaptive-kv-grammar-observe-and-synthesize! fkey sample reg: reg)))
          (check ok3? => #t)
          (check (grammar-turn-snapshot? snap3) => #t))))

    (test-case "SG-ATK-5 / SG-ATK-6: StreamingAstDrafter prose isolation, scoped AST chains, & dfCap bound"
      (check (streaming-ast-draft-admissible? #f 4 8) => #f)
      (check (streaming-ast-draft-admissible? #t 1 8) => #f)
      (check (streaming-ast-draft-admissible? #t 4 8) => #t)
      (check (<= (streaming-ast-grafted-total-nodes 5 4 8) 8) => #t)
      (let ((d (create-streaming-ast-drafter)))
        ;; Plain prose never enters code mode and never emits proposals
        (streaming-ast-drafter-observe-token! d 10 "Hello")
        (streaming-ast-drafter-observe-token! d 11 " world")
        (check (streaming-ast-drafter-in-code? d) => #f)
        (let-values (((tv _pv n _ml) (streaming-ast-drafter-propose! d 11 8)))
          (check tv => #f)
          (check n => 0))
        ;; Opening ```scheme fence activates code mode, tracks delimiter stack & scoped chains
        (streaming-ast-drafter-observe-token! d 20 "```")
        (streaming-ast-drafter-observe-token! d 21 "scheme\n")
        (check (streaming-ast-drafter-in-code? d) => #t)
        ;; Emit `(def (foo x) (+ x 1))`
        (for-each
          (lambda (p) (streaming-ast-drafter-observe-token! d (car p) (cdr p)))
          '((100 . "(") (101 . "def") (102 . " (") (103 . "foo") (104 . " x") (105 . ")")
            (106 . " (") (107 . "+") (108 . " x") (109 . " 1") (110 . ")") (111 . ")")))
        ;; Re-encounter `(def` -> proposes learned scoped continuation bounded <= dfCap!
        (streaming-ast-drafter-observe-token! d 100 "(")
        (streaming-ast-drafter-observe-token! d 101 "def")
        (let-values (((tv pv n ml) (streaming-ast-drafter-propose! d 101 8)))
          (check (s32vector? tv) => #t)
          (check (s32vector? pv) => #t)
          (check (and (fx>= n 2) (fx<= n 8)) => #t)
          (check (fx= (s32vector-ref tv 0) 101) => #t)
          (check (fx= (s32vector-ref pv 0) -1) => #t)
          (check (fx> ml 2) => #t))
        ;; Closing ``` fence exits code mode cleanly
        (streaming-ast-drafter-observe-token! d 20 "```")
        (check (streaming-ast-drafter-in-code? d) => #f)))))
