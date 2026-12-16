;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for `compiler/abi/c/tree.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/tree)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (CTreeCstLexicalGuardSpec. @ ConformanceFunflowSpec.)
  target-name:          "c-tree-cst-lexical-guard-and-unparser-safety"
  source-path:          "compiler/abi/c/tree.ss"
  boundary-probe-id:    "c-tree-cst-lexical-guard-and-unparser-safety:lexical-comment-dim-attr-prec-and-unparser-bounds"
  concurrency-probe-id: "c-tree-cst-lexical-guard-and-unparser-safety:concurrent-8thread-cst-build-and-unparse-storm"
  attack-probe-id:      "c-tree-cst-lexical-guard-and-unparser-safety:attack:unclosed-comment-zero-dim-or-neg-attr-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((id-ok?  (cf-jbool (cf-jref st "identValid")))
           (cmt-ok? (cf-jbool (cf-jref st "commentClosed")))
           (d0      (cf-jint (cf-jref st "dim0")))
           (d1      (cf-jint (cf-jref st "dim1")))
           (aa      (cf-jint (cf-jref st "attrArg")))
           (dc      (cf-jint (cf-jref st "declCount")))
           (pw?     (cf-jbool (cf-jref st "parenWrapped"))))
      (cf-assert-true! "replay-ident-ok" id-ok?)
      (cf-assert-true! "replay-comment-ok" cmt-ok?)
      (cf-assert-true! "replay-dim0-pos" (fx> d0 0))
      (cf-assert-true! "replay-dim1-nonneg" (fx>= d1 0))
      (cf-assert-true! "replay-attr-nonneg" (fx>= aa 0))
      (cf-assert-true! "replay-decl-pos" (fx> dc 0))
      (let* ((ty   (c-type-spec '(const) 'float '* #t))
             (attr (c-metal-attr 'buffer aa))
             (decl (c-declarator 'buf d0 #f attr (if (fx> d1 0) d1 #f)))
             (expr (if pw?
                     (c-binary "|" (c-binary "&" (c-ident 'a) (c-ident 'b)) (c-ident 'c))
                     (c-binary "+" (c-ident 'a) (c-ident 'b))))
             (stmt (c-var-decl ty (list decl)))
             (txt  (c-tree->string (c-translation-unit (list (c-comment "/* ok */") stmt (c-expr-stmt expr))))))
        (cf-assert-true! "replay-unparsed-nonempty" (fx> (string-length txt) 0)))))

  boundary-check!:
  (lambda ()
    ;; 1. Predicates and token lexical guards
    (cf-assert-true! "valid-ident-sym" (c-valid-ident? '_abc9))
    (cf-assert-true! "valid-ident-str" (c-valid-ident? "Z_0"))
    (cf-assert-false! "invalid-ident-empty" (c-valid-ident? ""))
    (cf-assert-false! "invalid-ident-digit" (c-valid-ident? "9abc"))
    (cf-assert-false! "invalid-ident-semi" (c-valid-ident? "a;b"))
    (cf-assert-false! "invalid-ident-int" (c-valid-ident? 42))

    (cf-assert-true! "valid-dir-simple" (c-valid-directive? "#define X 1"))
    (cf-assert-true! "valid-dir-cont" (c-valid-directive? "#define X \\\n 1"))
    (cf-assert-false! "invalid-dir-short" (c-valid-directive? "#"))
    (cf-assert-false! "invalid-dir-no-hash" (c-valid-directive? "define X"))
    (cf-assert-false! "invalid-dir-raw-nl" (c-valid-directive? "#define X\nint y;"))
    (cf-assert-false! "invalid-dir-int" (c-valid-directive? 1))

    (cf-assert-true! "valid-cmt" (c-valid-block-comment? "/* ok */"))
    (cf-assert-false! "invalid-cmt-short" (c-valid-block-comment? "/*/"))
    (cf-assert-false! "invalid-cmt-unclosed" (c-valid-block-comment? "/* unclosed"))
    (cf-assert-false! "invalid-cmt-breakout" (c-valid-block-comment? "/* a */ int x; /* b */"))
    (cf-assert-false! "invalid-cmt-int" (c-valid-block-comment? #f))

    (cf-assert-true! "valid-punct" (c-valid-punct? "+="))
    (cf-assert-false! "invalid-punct-empty" (c-valid-punct? ""))
    (cf-assert-false! "invalid-punct-space" (c-valid-punct? "+ "))
    (cf-assert-false! "invalid-punct-tab" (c-valid-punct? "\t"))
    (cf-assert-false! "invalid-punct-nl" (c-valid-punct? "\n"))
    (cf-assert-false! "invalid-punct-cr" (c-valid-punct? "\r"))
    (cf-assert-false! "invalid-punct-int" (c-valid-punct? 7))

    (cf-assert-rejects! "tok-ident-bad-type" (lambda () (c-tok-ident 123)))
    (cf-assert-rejects! "tok-ident-bad-syntax" (lambda () (c-tok-ident "a b")))
    (cf-assert-rejects! "tok-num-empty" (lambda () (c-tok-num "")))
    (cf-assert-rejects! "tok-num-neg" (lambda () (c-tok-num "-1")))
    (cf-assert-rejects! "tok-num-space" (lambda () (c-tok-num "1 2")))
    (cf-assert-rejects! "tok-num-semi" (lambda () (c-tok-num "1;2")))
    (cf-assert-rejects! "tok-num-nl" (lambda () (c-tok-num "1\n2")))
    (cf-assert-rejects! "tok-str-short" (lambda () (c-tok-str "\"")))
    (cf-assert-rejects! "tok-str-unquoted" (lambda () (c-tok-str "hi")))
    (cf-assert-rejects! "tok-str-nl" (lambda () (c-tok-str "\"a\nb\"")))
    (cf-assert-rejects! "tok-dir-bad" (lambda () (c-tok-dir "#define A\nB")))
    (cf-assert-rejects! "tok-punct-bad" (lambda () (c-tok-punct " ")))
    (cf-assert-rejects! "ident-bad-type" (lambda () (c-ident 99)))
    (cf-assert-rejects! "comment-unclosed" (lambda () (c-comment "/* open")))
    (cf-assert-rejects! "comment-breakout" (lambda () (c-comment "/* a */ evil /* b */")))

    ;; 2. Precedence, wrapping, and clang paren hazards
    (cf-assert-eq! "prec-or" (c-binary-op-prec "||") 30)
    (cf-assert-eq! "prec-and" (c-binary-op-prec "&&") 40)
    (cf-assert-eq! "prec-bor" (c-binary-op-prec "|") 50)
    (cf-assert-eq! "prec-bxor" (c-binary-op-prec "^") 60)
    (cf-assert-eq! "prec-band" (c-binary-op-prec "&") 70)
    (cf-assert-eq! "prec-eq" (c-binary-op-prec "==") 80)
    (cf-assert-eq! "prec-ne" (c-binary-op-prec "!=") 80)
    (cf-assert-eq! "prec-lt" (c-binary-op-prec "<") 90)
    (cf-assert-eq! "prec-le" (c-binary-op-prec "<=") 90)
    (cf-assert-eq! "prec-gt" (c-binary-op-prec ">") 90)
    (cf-assert-eq! "prec-ge" (c-binary-op-prec ">=") 90)
    (cf-assert-eq! "prec-shl" (c-binary-op-prec "<<") 100)
    (cf-assert-eq! "prec-shr" (c-binary-op-prec ">>") 100)
    (cf-assert-eq! "prec-add" (c-binary-op-prec "+") 110)
    (cf-assert-eq! "prec-sub" (c-binary-op-prec "-") 110)
    (cf-assert-eq! "prec-mul" (c-binary-op-prec "*") 120)
    (cf-assert-eq! "prec-div" (c-binary-op-prec "/") 120)
    (cf-assert-eq! "prec-mod" (c-binary-op-prec "%") 120)
    (cf-assert-eq! "prec-other" (c-binary-op-prec "??") 10)

    (let* ((a (c-ident 'a)) (b (c-ident 'b)) (c (c-ident 'c))
           (asgn (c-assign "=" a b))
           (cond-e (c-cond a b c))
           (un (c-unary "-" a))
           (cs (c-cast (c-type-spec '() 'float) a))
           (sz (c-sizeof a))
           (hz1 (c-binary "|" (c-binary "&" a b) c))
           (hz2 (c-binary "^" (c-binary "&" a b) c))
           (hz3 (c-binary "|" (c-binary "^" a b) c))
           (hz4 (c-binary "||" (c-binary "&&" a b) c))
           (hz5 (c-binary "<<" (c-binary "+" a b) c))
           (hz6 (c-binary ">>" a (c-binary "-" b c))))
      (cf-assert-eq! "expr-prec-assign" (c-expr-prec asgn) 10)
      (cf-assert-eq! "expr-prec-cond" (c-expr-prec cond-e) 20)
      (cf-assert-eq! "expr-prec-unary" (c-expr-prec un) 130)
      (cf-assert-eq! "expr-prec-cast" (c-expr-prec cs) 130)
      (cf-assert-eq! "expr-prec-sizeof" (c-expr-prec sz) 130)
      (cf-assert-eq! "expr-prec-ident" (c-expr-prec a) 200)
      (cf-assert-true! "wrap-prec-wraps" (c-node-of? (c-wrap-prec asgn 20) 'GroupedExpr))
      (cf-assert-true! "wrap-prec-keeps" (c-node-of? (c-wrap-prec a 200) 'IdentExpr))
      (cf-assert-true! "hz1-parens" (string=? (c-tree->string hz1) "(a & b) | c"))
      (cf-assert-true! "hz2-parens" (string=? (c-tree->string hz2) "(a & b) ^ c"))
      (cf-assert-true! "hz3-parens" (string=? (c-tree->string hz3) "(a ^ b) | c"))
      (cf-assert-true! "hz4-parens" (string=? (c-tree->string hz4) "(a && b) || c"))
      (cf-assert-true! "hz5-parens" (string=? (c-tree->string hz5) "(a + b) << c"))
      (cf-assert-true! "hz6-parens" (string=? (c-tree->string hz6) "a >> (b - c)")))

    ;; 3. Fail-closed dimension, attribute, static-assert, type-spec, var-decl, param checks
    (cf-assert-rejects! "type-spec-bad-ptr" (lambda () (c-type-spec '() 'int 'bad)))
    (cf-assert-rejects! "struct-field-dim0" (lambda () (c-struct-field (c-type-spec '() 'int) 'x 0)))
    (cf-assert-rejects! "struct-field-dim-neg" (lambda () (c-struct-field (c-type-spec '() 'int) 'x -2)))
    (cf-assert-rejects! "static-assert-quote" (lambda () (c-static-assert (c-bool #t) "bad\"msg")))
    (cf-assert-rejects! "static-assert-nl" (lambda () (c-static-assert (c-bool #t) "bad\nmsg")))
    (cf-assert-rejects! "static-assert-cr" (lambda () (c-static-assert (c-bool #t) "bad\rmsg")))
    (cf-assert-rejects! "metal-attr-neg" (lambda () (c-metal-attr 'buffer -1)))
    (cf-assert-rejects! "shared-array-dim0" (lambda () (c-shared-array #t 'float 's 0)))
    (cf-assert-rejects! "shared-array-dim1" (lambda () (c-shared-array #f 'float 's 4 0)))
    (cf-assert-rejects! "const-array-len-mismatch"
      (lambda () (c-const-static-array #t (c-type-spec '() 'int) 'k 2 (list (c-number "1")))))
    (cf-assert-rejects! "decl-dim0-zero" (lambda () (c-declarator 'a 0)))
    (cf-assert-rejects! "decl-dim1-no-dim0" (lambda () (c-declarator 'a #f #f #f 4)))
    (cf-assert-rejects! "decl-dim1-zero" (lambda () (c-declarator 'a 4 #f #f 0)))
    (cf-assert-rejects! "var-decl-empty" (lambda () (c-var-decl (c-type-spec '() 'int) '())))
    (cf-assert-rejects! "dup-param-name"
      (lambda ()
        (c-kernel #f 'k
          (list (c-param (c-type-spec '() 'int) 'x)
                (c-param (c-type-spec '() 'int) 'x))
          '())))
    (cf-assert-rejects! "dup-buffer-slot"
      (lambda ()
        (c-kernel #f 'k
          (list (c-param (c-type-spec '(device) 'float '*) 'a (c-metal-attr 'buffer 0))
                (c-param (c-type-spec '(device) 'float '*) 'b (c-metal-attr 'buffer 0)))
          '())))

    ;; 4. Full translation unit & unparser coverage (CUDA + MSL, structs, loops, calls, trivia)
    (let* ((f-ty   (c-type-spec '() 'float))
           (fp-ty  (c-type-spec '(device) 'float '* #t))
           (ref-ty (c-type-spec '(const) 'int '&))
           (sc-id  (c-ident "metal::thread"))
           (neg-n  (c-number "-7"))
           (str-e  (c-string "\"ok\""))
           (mem1   (c-member (c-ident 's) 'x #f))
           (mem2   (c-member (c-ident 'p) 'y #t))
           (idx-e  (c-index (c-ident 'arr) (c-number "0")))
           (call1  (c-call 'float (list (c-ident 'v))))
           (call2  (c-call (c-ident 'fn) (list mem1 mem2)))
           (call3  (c-call 'helper (list idx-e str-e)))
           (tcall  (c-template-call 'as_type (list 'half 4 (c-tok-ident 'uint)) (list (c-ident 'v))))
           (post   (c-postfix "++" (c-ident 'i)))
           (st-d   (c-struct 'Pair (list (c-struct-field f-ty 'x) (c-struct-field f-ty 'arr 4))))
           (td-d   (c-typedef-struct 'Alias (list (c-struct-field f-ty 'v)) 'AliasTag))
           (sa-d   (c-static-assert (c-binary "==" (c-sizeof f-ty) (c-number "4")) "f32"))
           (inl-cu (c-inline-fn #t f-ty 'sq (list (c-param f-ty 'x))
                     (list (c-return (c-binary "*" (c-ident 'x) (c-ident 'x))))))
           (inl-ms (c-inline-fn #f f-ty 'id (list (c-param ref-ty 'r))
                     (list (c-return (c-ident 'r)))))
           (sh-a   (c-shared-array #f 'float 'sm 4 8))
           (sh-a2  (c-shared-array #t 'float 'sm2 4))
           (sh-p   (c-shared-ptr #t 'float 'sp (c-ident 'sm2)))
           (sh-p2  (c-shared-ptr #f 'float 'sp2))
           (cs-cu  (c-const-static-array #t f-ty 'lut1 2 (list (c-number "1") (c-number "2"))))
           (cs-top (c-const-static-array #f f-ty 'lut2 1 (list (c-number "1")) #t))
           (cs-loc (c-const-static-array #f f-ty 'lut3 1 (list (c-number "1")) #f))
           (vdi    (c-var-decl-init (c-type-spec '() 'int) 'i (c-number "0")))
           (for-s  (c-for vdi (c-binary "<" (c-ident 'i) (c-number "4")) post
                     (list (c-if (c-bool #t) (list (c-continue)) (list (c-break))))))
           (wh-s   (c-while (c-bool #f) (list (c-block (list (c-expr-stmt tcall))) (c-return))))
           (kern1  (c-kernel #f 'k_msl
                     (list (c-param fp-ty 'out (c-metal-attr 'buffer 0))
                           (c-param (c-type-spec '() 'uint) 'tid (c-metal-attr 'thread_position_in_grid)))
                     (list sh-a sh-p2 cs-loc
                           (c-var-decl f-ty (list (c-declarator 'tmp 2 (c-init-list (list neg-n call1)) #f 2)))
                           for-s wh-s (c-expr-stmt call2) (c-expr-stmt call3) (c-expr-stmt sc-id))))
           (kern2  (c-kernel #t 'k_cu (list (c-param (c-type-spec '() 'float '*) 'p))
                     (list sh-a2 sh-p cs-cu (c-expr-stmt (c-assign "=" (c-ident 'x) (c-unary "-" (c-ident 'y)))))))
           (tu     (c-translation-unit
                     (list (c-directive "#include <metal_stdlib>")
                           (c-comment "/* header */")
                           (c-blank)
                           (c-using 'metal)
                           st-d td-d sa-d cs-top inl-cu inl-ms kern1 kern2)))
           (rendered (c-tree->string tu)))
      (cf-assert-true! "tree-item-pred" (and (c-tree-item? tu) (not (c-tree-item? 42))))
      (cf-assert-true! "field-first-sym"
        (eq? (c-field-first-sym (c-find-field (c-node-children st-d) 'name)) 'Pair))
      (cf-assert-false! "find-field-miss" (c-find-field (c-node-children st-d) 'missing))
      (cf-assert-true! "rendered-has-kernel" (fx> (string-length rendered) 200))
      (cf-assert-true! "punct-hazard-space"
        (string=? (c-tree->string (c-assign "=" (c-ident 'x) (c-unary "-" (c-ident 'y))))
                  "x = - y"))))

  worker-step!:
  (lambda (_ctx _tid iter)
    (let* ((d0 (fx+ 1 (fxmodulo iter 8)))
           (k  (c-kernel (even? iter) 'conc_k
                 (list (c-param (c-type-spec '(device) 'float '*) 'buf (c-metal-attr 'buffer 0)))
                 (list (c-var-decl (c-type-spec '() 'float) (list (c-declarator 'a d0 #f #f 2)))
                       (c-expr-stmt (c-binary "|" (c-binary "&" (c-ident 'x) (c-ident 'y)) (c-ident 'z))))))
           (s  (c-tree->string k)))
      (cf-assert-true! "conc-unparse-ok" (fx> (string-length s) 40))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((id-ok?  (cf-jbool (cf-jref final-st "identValid")))
          (cmt-ok? (cf-jbool (cf-jref final-st "commentClosed")))
          (d0      (cf-jint (cf-jref final-st "dim0")))
          (d1      (cf-jint (cf-jref final-st "dim1")))
          (aa      (cf-jint (cf-jref final-st "attrArg")))
          (dc      (cf-jint (cf-jref final-st "declCount"))))
      (when (or (not id-ok?) (not cmt-ok?) (fx<= d0 0) (fx< d1 0) (fx< aa 0) (fx<= dc 0))
        (cf-assert-rejects! "attack-unclosed-comment" (lambda () (c-comment "/* unclosed")))
        (cf-assert-rejects! "attack-zero-dim0" (lambda () (c-declarator 'x d0)))
        (cf-assert-rejects! "attack-neg-attr" (lambda () (c-metal-attr 'buffer aa)))
        (cf-assert-rejects! "attack-empty-var-decl" (lambda () (c-var-decl (c-type-spec '() 'int) '())))))))

(def (main . args)
  (conformance-funflow-main! CTreeCstLexicalGuardSpec. args))
