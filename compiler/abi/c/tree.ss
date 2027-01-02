;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lightweight AOT-Safe C11 / MSL / CUDA CST & Generic Unparser
;;; (`compiler/abi/c/tree.ss`):
;;;   Exact 1:1 AOT-fast runtime representation of `compiler/abi/c/grammar.ss`
;;;   using 3 universal structs (`c-node`, `c-field`, `c-tok`) + `c-tree->string`.
;;;   Bidirectionally isomorphic to `gerbil-parser`'s native POO/MOP CST &
;;;   `KontCUnparserPolicy.` (`:gerbil-parser/execution/unparse`) via
;;;   `compiler/abi/c/parser.ss`.

(export
  (struct-out c-node)
  (struct-out c-field)
  (struct-out c-tok)
  c-tree-item?
  c-node-of?
  c-field-of?
  c-find-field
  c-field-first-lex
  c-field-first-sym
  c-tok-ident
  c-tok-num
  c-tok-str
  c-tok-dir
  c-tok-punct
  c-valid-ident?
  c-valid-directive?
  c-valid-block-comment?
  c-valid-punct?
  c-binary-op-prec
  c-expr-prec
  c-wrap-prec
  ;; Expressions
  c-ident
  c-number
  c-string
  c-bool
  c-group
  c-init-list
  c-member
  c-index
  c-call
  c-template-call
  c-unary
  c-postfix
  c-cast
  c-sizeof
  c-binary
  c-cond
  c-assign
  ;; Declarations, directives, trivia & statements
  c-directive
  c-comment
  c-blank
  c-using
  c-type-spec
  c-struct-field
  c-struct
  c-typedef-struct
  c-static-assert
  c-metal-attr
  c-param
  c-block
  c-inline-fn
  c-kernel-qual
  c-kernel
  c-shared-array-space
  c-shared-array
  c-shared-ptr
  c-const-static-array
  c-declarator
  c-var-decl
  c-var-decl-init
  c-if
  c-for
  c-while
  c-return
  c-continue
  c-break
  c-expr-stmt
  c-ptx-mma-m16n8k16
  c-ptx-mma-m16n8k32-s8
  c-translation-unit
  ;; Generic Unparser
  c-tree->string)

;;; =========================================================================
;;; 1. Three Universal CST Structs & Lightweight Lexical Guards
;;; =========================================================================

(defstruct c-node  (kind children) transparent: #t final: #t id: tao3k/kontinuum#c-node)
(defstruct c-field (name children) transparent: #t final: #t id: tao3k/kontinuum#c-field)
(defstruct c-tok   (kind lexeme)   transparent: #t final: #t id: tao3k/kontinuum#c-tok)

(def +c-builtin-types+
  '(bool char uchar short ushort int uint long ulong float double half __half dim3
    int8_t uint8_t int16_t uint16_t int32_t uint32_t int64_t uint64_t
    float2 float4 half2 half4 half8 short4 ushort4 int2 int4 uint2 uint4
    char4 uchar4 long2 ulong2 simdgroup_half8x8 simdgroup_float8x8))

(def (c-tree-item? x) => :boolean (or (c-node? x) (c-field? x) (c-tok? x)))
(def (c-node-of? x (k : :symbol)) => :boolean (and (c-node? x) (eq? (c-node-kind x) k)))
(def (c-field-of? x (n : :symbol)) => :boolean (and (c-field? x) (eq? (c-field-name x) n)))

(def (c-find-field (children : :list) (name : :symbol))
  (let lp ((xs children))
    (cond ((null? xs) #f)
          ((c-field-of? (car xs) name) (car xs))
          (else (lp (cdr xs))))))

(def (c-field-first-lex fld)
  (and fld (pair? (c-field-children fld))
       (c-tok? (car (c-field-children fld)))
       (c-tok-lexeme (car (c-field-children fld)))))

(def (c-field-first-sym fld)
  (let ((lx (c-field-first-lex fld)))
    (and lx (string->symbol lx))))

(def (%id-start? (c : :char)) => :boolean
  (or (and (char>=? c #\a) (char<=? c #\z))
      (and (char>=? c #\A) (char<=? c #\Z))
      (char=? c #\_)))

(def (%id-body? (c : :char)) => :boolean
  (or (%id-start? c) (and (char>=? c #\0) (char<=? c #\9))))

(def (%valid-ident? (s : :string)) => :boolean
  (let ((n (string-length s)))
    (if (or (member s '("operator+" "operator-" "operator*" "operator/"))
            (and (fx> n 0) (%id-start? (string-ref s 0))
                 (let lp ((i 1))
                   (cond ((fx>= i n) #t)
                         ((%id-body? (string-ref s i)) (lp (fx+ i 1)))
                         (else #f)))))
      #t #f)))

(def (%has-char? (s : :string) (ch : :char)) => :boolean
  (let ((n (string-length s)))
    (if (let lp ((i 0))
          (cond ((fx>= i n) #f)
                ((char=? (string-ref s i) ch) #t)
                (else (lp (fx+ i 1)))))
      #t #f)))

(def (%valid-directive? (s : :string)) => :boolean
  ;; Every directive starts with `#`; newlines are allowed ONLY after `\` line continuation.
  (let ((n (string-length s)))
    (if (and (fx> n 1) (char=? (string-ref s 0) #\#)
             (let lp ((i 1))
               (cond ((fx>= i n) #t)
                     ((char=? (string-ref s i) #\newline)
                      (and (char=? (string-ref s (fx- i 1)) #\\) (lp (fx+ i 1))))
                     (else (lp (fx+ i 1))))))
      #t #f)))

(def (c-valid-ident? x) => :boolean
  (if (string? x) (%valid-ident? x)
      (if (symbol? x) (%valid-ident? (symbol->string x)) #f)))

(def (c-valid-directive? x) => :boolean
  (if (string? x) (%valid-directive? x) #f))

(def (c-valid-block-comment? x) => :boolean
  (if (not (string? x))
    #f
    (let ((n (string-length x)))
      (if (and (fx>= n 4)
               (char=? (string-ref x 0) #\/)
               (char=? (string-ref x 1) #\*)
               (char=? (string-ref x (fx- n 2)) #\*)
               (char=? (string-ref x (fx- n 1)) #\/)
               (let lp ((i 2))
                 (cond ((fx>= i (fx- n 2)) #t)
                       ((and (char=? (string-ref x i) #\*)
                             (char=? (string-ref x (fx+ i 1)) #\/))
                        #f)
                       (else (lp (fx+ i 1))))))
        #t #f))))

(def (c-valid-punct? x) => :boolean
  (if (not (string? x))
    #f
    (let ((n (string-length x)))
      (if (and (fx> n 0)
               (not (%has-char? x #\space))
               (not (%has-char? x #\tab))
               (not (%has-char? x #\newline))
               (not (%has-char? x #\return)))
        #t #f))))

(def (%find-scope (s : :string))
  (let ((n (string-length s)))
    (let lp ((i 0))
      (cond ((fx>= (fx+ i 1) n) #f)
            ((and (char=? (string-ref s i) #\:) (char=? (string-ref s (fx+ i 1)) #\:)) i)
            (else (lp (fx+ i 1)))))))

(def (%node (kind : :symbol) (cs : :list)) => c-node  (make-c-node kind cs))
(def (%fld  (name : :symbol) (cs : :list)) => c-field (make-c-field name cs))

(def (c-tok-ident val) => c-tok
  (let ((s (cond ((symbol? val) (symbol->string val))
                 ((string? val) val)
                 (else (error "Expected identifier symbol or string" val)))))
    (unless (%valid-ident? s)
      (error "Invalid C identifier token (raw syntax text forbidden)" val))
    (make-c-tok 'identifier s)))

(def (c-tok-num (s : :string)) => c-tok
  (unless (and (fx> (string-length s) 0)
               (let ((c0 (string-ref s 0))) (and (char>=? c0 #\0) (char<=? c0 #\9)))
               (not (%has-char? s #\space)) (not (%has-char? s #\;)) (not (%has-char? s #\newline)))
    (error "Invalid C numeric literal token" s))
  (make-c-tok 'number s))

(def (c-tok-str (s : :string)) => c-tok
  (unless (and (fx>= (string-length s) 2)
               (char=? (string-ref s 0) #\")
               (char=? (string-ref s (fx- (string-length s) 1)) #\")
               (not (%has-char? s #\newline)))
    (error "Invalid C string literal token" s))
  (make-c-tok 'string s))

(def (c-tok-dir (s : :string)) => c-tok
  (unless (%valid-directive? s)
    (error "Invalid C preprocessor directive token" s))
  (make-c-tok 'directive s))

(def (c-tok-punct (s : :string)) => c-tok
  (unless (c-valid-punct? s)
    (error "Invalid C punctuation token (empty or whitespace forbidden)" s))
  (make-c-tok 'punctuation s))

(def (%commas (xs : :list)) => :list
  (if (null? xs)
    '()
    (using (r (let lp ((rem (cdr xs)) (acc (list (car xs))))
                (if (null? rem) (reverse acc)
                    (lp (cdr rem) (cons (car rem) (cons (c-tok-punct ",") acc))))) :- :list)
      r)))

;;; =========================================================================
;;; 2. Precedence & Exact `c/grammar.ss` Node Builders
;;; =========================================================================

(def (%bin-prec (op : :string)) => :fixnum
  (cond
    ((string=? op "||") 30) ((string=? op "&&") 40) ((string=? op "|") 50)
    ((string=? op "^")  60) ((string=? op "&")  70)
    ((or (string=? op "==") (string=? op "!=")) 80)
    ((or (string=? op "<") (string=? op "<=") (string=? op ">") (string=? op ">=")) 90)
    ((or (string=? op "<<") (string=? op ">>")) 100)
    ((or (string=? op "+") (string=? op "-")) 110)
    ((or (string=? op "*") (string=? op "/") (string=? op "%")) 120)
    (else 10)))

(def (c-binary-op-prec (op : :string)) => :fixnum
  (%bin-prec op))

(def (c-expr-prec (e : c-node)) => :fixnum
  (case (c-node-kind e)
    ((AssignExpr)      10)
    ((ConditionalExpr) 20)
    ((BinaryExpr)
     (let ((op (c-field-first-lex (c-find-field (c-node-children e) 'operator))))
       (if op (%bin-prec op) 10)))
    ((UnaryExpr CastExpr SizeofExpr) 130)
    (else 200)))

(def (c-group (e : c-node)) => c-node
  (%node 'GroupedExpr (list (c-tok-punct "(") (%fld 'expr (list e)) (c-tok-punct ")"))))

(def (c-wrap-prec (e : c-node) (min-prec : :fixnum)) => c-node
  (if (fx< (c-expr-prec e) min-prec) (c-group e) e))

;; Expressions
(def (c-ident val) => c-node
  (let* ((s (cond ((symbol? val) (symbol->string val))
                  ((string? val) val)
                  (else (error "Expected identifier symbol or string" val))))
         (sc (%find-scope s)))
    (if sc
      (%node 'IdentExpr
             (list (%fld 'name (list (c-tok-ident (substring s 0 sc))))
                   (c-tok-punct "::")
                   (%fld 'member (list (c-tok-ident (substring s (fx+ sc 2) (string-length s)))))))
      (%node 'IdentExpr (list (%fld 'name (list (c-tok-ident s))))))))

(def (c-number (s : :string)) => c-node
  (if (and (fx> (string-length s) 1) (char=? (string-ref s 0) #\-))
    (c-unary "-" (%node 'NumberExpr (list (%fld 'value (list (c-tok-num (substring s 1 (string-length s))))))))
    (%node 'NumberExpr (list (%fld 'value (list (c-tok-num s)))))))

(def (c-string (s : :string)) => c-node
  (%node 'StringExpr (list (%fld 'value (list (c-tok-str s))))))

(def (c-bool (b : :boolean)) => c-node
  (%node 'BoolExpr (list (%fld 'value (list (c-tok-ident (if b 'true 'false)))))))

(def (c-init-list (elems : :list)) => c-node
  (%node 'InitListExpr
         (append (list (c-tok-punct "{"))
                 (%commas (map (lambda (e) (%fld 'element (list e))) elems))
                 (list (c-tok-punct "}")))))

(def (c-member (obj : c-node) mem (arrow? : :boolean := #f)) => c-node
  (%node 'MemberExpr
         (list (%fld 'object (list (c-wrap-prec obj 200)))
               (c-tok-punct (if arrow? "->" "."))
               (%fld 'member (list (c-tok-ident mem))))))

(def (c-index (obj : c-node) (idx : c-node)) => c-node
  (%node 'IndexExpr
         (list (%fld 'object (list (c-wrap-prec obj 200)))
               (c-tok-punct "[") (%fld 'index (list idx)) (c-tok-punct "]"))))

(def (c-call callee (args : :list)) => c-node
  (let ((c-item (cond
                  ((c-node? callee) (c-wrap-prec callee 200))
                  ((and (symbol? callee) (memq callee +c-builtin-types+)) (c-tok-ident callee))
                  (else (c-ident callee)))))
    (%node 'CallExpr
           (append (list (%fld 'callee (list c-item)) (c-tok-punct "("))
                   (%commas (map (lambda (a) (%fld 'argument (list a))) args))
                   (list (c-tok-punct ")"))))))

(def (c-template-call callee (targs : :list) (args : :list)) => c-node
  (let ((ts (map (lambda (t)
                   (cond ((and (integer? t) (exact? t)) (c-tok-num (number->string t)))
                         ((c-tok? t) t)
                         (else (c-tok-ident t))))
                 targs)))
    (%node 'TemplateCallExpr
           (append (list (%fld 'callee (list (c-tok-ident callee)))
                         (c-tok-punct "<") (%fld 'targs (%commas ts)) (c-tok-punct ">")
                         (c-tok-punct "("))
                   (%commas (map (lambda (a) (%fld 'argument (list a))) args))
                   (list (c-tok-punct ")"))))))

(def (c-unary (op : :string) (operand : c-node)) => c-node
  (%node 'UnaryExpr (list (%fld 'operator (list (c-tok-punct op)))
                          (%fld 'operand (list (c-wrap-prec operand 130))))))

(def (c-postfix (op : :string) (operand : c-node)) => c-node
  (%node 'PostfixExpr (list (%fld 'operand (list (c-wrap-prec operand 200)))
                            (%fld 'operator (list (c-tok-punct op))))))

(def (c-cast (ty : c-node) (operand : c-node)) => c-node
  (%node 'CastExpr (list (c-tok-punct "(") (%fld 'type (list ty)) (c-tok-punct ")")
                         (%fld 'operand (list (c-wrap-prec operand 130))))))

(def (c-sizeof (target : c-node)) => c-node
  (%node 'SizeofExpr (list (c-tok-ident 'sizeof) (c-tok-punct "(")
                           (%fld 'target (list target)) (c-tok-punct ")"))))

(def (%clang-paren-hazard? (parent-op : :string) (child : c-node)) => :boolean
  (if (c-node-of? child 'BinaryExpr)
    (let ((cop (c-field-first-lex (c-find-field (c-node-children child) 'operator))))
      (and cop
           (or (and (or (string=? parent-op "|") (string=? parent-op "^")) (string=? cop "&"))
               (and (string=? parent-op "|") (string=? cop "^"))
               (and (string=? parent-op "||") (string=? cop "&&"))
               (and (or (string=? parent-op "<<") (string=? parent-op ">>"))
                    (or (string=? cop "+") (string=? cop "-"))))))
    #f))

(def (c-binary (op : :string) (left : c-node) (right : c-node)) => c-node
  (let* ((p  (%bin-prec op))
         (l0 (c-wrap-prec left p))
         (r0 (c-wrap-prec right (fx+ p 1)))
         (l  (if (%clang-paren-hazard? op l0) (c-group l0) l0))
         (r  (if (%clang-paren-hazard? op r0) (c-group r0) r0)))
    (%node 'BinaryExpr (list (%fld 'left (list l))
                             (%fld 'operator (list (c-tok-punct op)))
                             (%fld 'right (list r))))))

(def (c-cond (c : c-node) (t : c-node) (e : c-node)) => c-node
  (%node 'ConditionalExpr
         (list (%fld 'cond (list (c-wrap-prec c 21))) (c-tok-punct "?")
               (%fld 'consequent (list t)) (c-tok-punct ":")
               (%fld 'alternative (list (c-wrap-prec e 20))))))

(def (c-assign (op : :string) (left : c-node) (right : c-node)) => c-node
  (%node 'AssignExpr (list (%fld 'left (list (c-wrap-prec left 11)))
                           (%fld 'operator (list (c-tok-punct op)))
                           (%fld 'right (list (c-wrap-prec right 10))))))

;; Directives, trivia, types & declarations
(def (c-directive (raw : :string)) => c-node
  (%node 'DirectiveItem (list (%fld 'raw (list (c-tok-dir raw))))))

(def (c-comment (raw : :string)) => c-node
  (unless (c-valid-block-comment? raw)
    (error "c-comment requires well-formed /* ... */ block comment without embedded */" raw))
  (%node 'CommentItem (list (make-c-tok 'block-cmt raw))))

(def (c-blank) => c-node (%node 'BlankLine '()))

(def (c-using ns) => c-node
  (%node 'UsingDecl (list (c-tok-ident 'using) (c-tok-ident 'namespace)
                          (%fld 'ns (list (c-tok-ident ns))) (c-tok-punct ";"))))

(def (c-type-spec (quals : :list) base (ptr-or-ref #f) (restrict? : :boolean := #f)) => c-node
  (let ((qs (map c-tok-ident quals))
        (bf (%fld 'base (list (c-tok-ident base))))
        (pr (case ptr-or-ref ((*) (list (c-tok-punct "*"))) ((&) (list (c-tok-punct "&")))
                  ((#f) '()) (else (error "Invalid pointer/ref qualifier" ptr-or-ref))))
        (rs (if restrict? (list (c-tok-ident '__restrict__)) '())))
    (%node 'TypeSpec (append qs (list bf) pr rs))))

(def (c-struct-field (ty : c-node) name (dim0 #f)) => c-node
  (when (and dim0 (not (and (fixnum? dim0) (fx> dim0 0))))
    (error "Struct array field requires positive dimension" name dim0))
  (%node 'StructField
         (append (list (%fld 'type (list ty)) (%fld 'name (list (c-tok-ident name))))
                 (if dim0 (list (c-tok-punct "[") (%fld 'dim0 (list (c-tok-num (number->string dim0)))) (c-tok-punct "]")) '())
                 (list (c-tok-punct ";")))))

(def (c-struct name (fields : :list)) => c-node
  (%node 'StructDecl
         (append (list (c-tok-ident 'struct) (%fld 'name (list (c-tok-ident name))) (c-tok-punct "{"))
                 fields (list (c-tok-punct "}") (c-tok-punct ";")))))

(def (c-typedef-struct name (fields : :list) (tag #f)) => c-node
  (%node 'TypedefStructDecl
         (append (list (c-tok-ident 'typedef) (c-tok-ident 'struct))
                 (if tag (list (%fld 'tag (list (c-tok-ident tag)))) '())
                 (list (c-tok-punct "{")) fields
                 (list (c-tok-punct "}") (%fld 'name (list (c-tok-ident name))) (c-tok-punct ";")))))

(def (c-static-assert (cond-e : c-node) (msg : :string)) => c-node
  (when (or (%has-char? msg #\") (%has-char? msg #\newline) (%has-char? msg #\return))
    (error "c-static-assert message forbids raw quotes or line breaks" msg))
  (%node 'StaticAssertDecl
         (list (c-tok-ident '_Static_assert) (c-tok-punct "(")
               (%fld 'cond (list cond-e)) (c-tok-punct ",")
               (%fld 'message (list (c-tok-str (string-append "\"" msg "\""))))
               (c-tok-punct ")") (c-tok-punct ";"))))

(def (c-metal-attr attr-name (attr-arg #f)) => c-node
  (when (and attr-arg (not (and (fixnum? attr-arg) (fx>= attr-arg 0))))
    (error "c-metal-attr requires non-negative fixnum attribute argument" attr-name attr-arg))
  (%node 'MetalAttr
         (append (list (c-tok-punct "[") (c-tok-punct "[") (%fld 'attr-name (list (c-tok-ident attr-name))))
                 (if attr-arg (list (c-tok-punct "(") (%fld 'attr-arg (list (c-tok-num (number->string attr-arg)))) (c-tok-punct ")")) '())
                 (list (c-tok-punct "]") (c-tok-punct "]")))))

(def (c-param (ty : c-node) name (attr #f)) => c-node
  (%node 'ParamDecl
         (append (list (%fld 'type (list ty)) (%fld 'name (list (c-tok-ident name))))
                 (if attr (list attr) '()))))

(def (c-block (stmts : :list)) => c-node
  (%node 'Block (append (list (c-tok-punct "{")) stmts (list (c-tok-punct "}")))))

(def (%check-params! fn-name (params : :list))
  (let ((names '()) (bufs '()))
    (for-each
      (lambda (p)
        (when (c-node-of? p 'ParamDecl)
          (let* ((pcs (c-node-children p))
                 (nm  (c-field-first-sym (c-find-field pcs 'name))))
            (when (and nm (memq nm names)) (error "Duplicate parameter name" fn-name nm))
            (when nm (set! names (cons nm names)))
            (for-each
              (lambda (pc)
                (when (c-node-of? pc 'MetalAttr)
                  (let* ((acs (c-node-children pc))
                         (an  (c-field-first-sym (c-find-field acs 'attr-name)))
                         (ar  (c-field-first-lex (c-find-field acs 'attr-arg))))
                    (when (and (memq an '(buffer binding)) ar)
                      (when (member ar bufs) (error "Duplicate kernel buffer/binding slot" fn-name ar))
                      (set! bufs (cons ar bufs))))))
              pcs))))
      params)))

(def (c-inline-fn (cuda? : :boolean) (ret-ty : c-node) name (params : :list) (body : :list)) => c-node
  (%check-params! name params)
  (let ((qtoks (if cuda?
                 (list (c-tok-ident '__device__) (c-tok-ident '__forceinline__))
                 (list (c-tok-ident 'static) (c-tok-ident 'inline)))))
    (%node 'InlineFnDecl
           (append (list (%fld 'qualifier qtoks) (%fld 'ret-type (list ret-ty))
                         (%fld 'name (list (c-tok-ident name))) (c-tok-punct "("))
                   (%commas params)
                   (list (c-tok-punct ")") (%fld 'body (list (c-block body))))))))

(def (c-kernel-qual (quals : :list) name (params : :list) (body : :list)) => c-node
  (%check-params! name params)
  (%node 'KernelDecl
         (append (list (%fld 'qualifier (map c-tok-ident quals))
                       (c-tok-ident 'void) (%fld 'name (list (c-tok-ident name))) (c-tok-punct "("))
                 (%commas params)
                 (list (c-tok-punct ")") (%fld 'body (list (c-block body)))))))

(def (c-kernel (cuda? : :boolean) name (params : :list) (body : :list)) => c-node
  (c-kernel-qual (list (if cuda? '__global__ 'kernel)) name params body))

(def (c-shared-array-space (space-sym : :symbol) elem-type name (dim0 : :fixnum) (dim1 #f)) => c-node
  (unless (and (fx> dim0 0) (or (not dim1) (and (fixnum? dim1) (fx> dim1 0))))
    (error "Shared/threadgroup array requires positive dimensions" name dim0 dim1))
  (%node 'SharedDecl
         (list (%fld 'space (list (c-tok-ident space-sym)))
               (%fld 'elem-type (list (c-tok-ident elem-type)))
               (%node 'SharedArrayTail
                      (append (list (%fld 'name (list (c-tok-ident name)))
                                    (c-tok-punct "[") (%fld 'dim0 (list (c-tok-num (number->string dim0)))) (c-tok-punct "]"))
                              (if dim1 (list (c-tok-punct "[") (%fld 'dim1 (list (c-tok-num (number->string dim1)))) (c-tok-punct "]")) '())
                              (list (c-tok-punct ";")))))))

(def (c-shared-array (cuda? : :boolean) elem-type name (dim0 : :fixnum) (dim1 #f)) => c-node
  (c-shared-array-space (if cuda? '__shared__ 'threadgroup) elem-type name dim0 dim1))

(def (c-shared-ptr (cuda? : :boolean) elem-type name (init #f)) => c-node
  (%node 'SharedDecl
         (list (%fld 'space (list (c-tok-ident (if cuda? '__shared__ 'threadgroup))))
               (%fld 'elem-type (list (c-tok-ident elem-type)))
               (%node 'SharedPtrTail
                      (append (list (c-tok-punct "*") (%fld 'name (list (c-tok-ident name))))
                              (if init (list (c-tok-punct "=") (%fld 'init (list init))) '())
                              (list (c-tok-punct ";")))))))

(def (c-const-static-array (cuda? : :boolean) (ty : c-node) name (dim0 : :fixnum) (elems : :list) (top-level? : :boolean := #f)) => c-node
  (unless (and (fx> dim0 0) (= (length elems) dim0))
    (error "const-static-array requires exact dim0 initializers" name dim0))
  (%node 'ConstStaticArrayStmt
         (append (cond (cuda?      (list (c-tok-ident 'static)))
                       (top-level? (list (c-tok-ident 'constant)))
                       (else       '()))
                 (list (c-tok-ident 'constexpr) (%fld 'type (list ty)) (%fld 'name (list (c-tok-ident name)))
                       (c-tok-punct "[") (%fld 'dim0 (list (c-tok-num (number->string dim0)))) (c-tok-punct "]")
                       (c-tok-punct "=") (%fld 'init (list (c-init-list elems))) (c-tok-punct ";")))))

(def (c-declarator name (dim0 #f) (init #f) (attr #f) (dim1 #f)) => c-node
  (when (and dim0 (not (and (fixnum? dim0) (fx> dim0 0))))
    (error "Array declaration requires positive dimension" name dim0))
  (when (and dim1 (not (and dim0 (fixnum? dim1) (fx> dim1 0))))
    (error "2D array declaration requires positive dim0 and dim1" name dim0 dim1))
  (%node 'Declarator
         (append (list (%fld 'name (list (c-tok-ident name))))
                 (if dim0 (list (c-tok-punct "[") (%fld 'dim0 (list (c-tok-num (number->string dim0)))) (c-tok-punct "]")) '())
                 (if dim1 (list (c-tok-punct "[") (%fld 'dim1 (list (c-tok-num (number->string dim1)))) (c-tok-punct "]")) '())
                 (if attr (list attr) '())
                 (if init (list (c-tok-punct "=") (%fld 'init (list init))) '()))))

(def (c-var-decl (ty : c-node) (decls : :list)) => c-node
  (unless (pair? decls)
    (error "c-var-decl requires at least one declarator" ty))
  (%node 'VarDeclStmt (append (list (%fld 'type (list ty))) (%commas decls) (list (c-tok-punct ";")))))

(def (c-var-decl-init (ty : c-node) name (init : c-node)) => c-node
  (%node 'VarDeclInit (list (%fld 'type (list ty)) (%fld 'name (list (c-tok-ident name)))
                            (c-tok-punct "=") (%fld 'init (list init)))))

(def (c-if (cond-e : c-node) (then-stmts : :list) (else-stmts : :list := '())) => c-node
  (%node 'IfStmt
         (append (list (c-tok-ident 'if) (c-tok-punct "(") (%fld 'cond (list cond-e)) (c-tok-punct ")")
                       (%fld 'then-body (list (c-block then-stmts))))
                 (if (pair? else-stmts) (list (c-tok-ident 'else) (%fld 'else-body (list (c-block else-stmts)))) '()))))

(def (c-for init cond-e step (body-stmts : :list)) => c-node
  (%node 'ForStmt
         (append (list (c-tok-ident 'for) (c-tok-punct "("))
                 (if init (list (%fld 'init (list init))) '()) (list (c-tok-punct ";"))
                 (if cond-e (list (%fld 'cond (list cond-e))) '()) (list (c-tok-punct ";"))
                 (if step (list (%fld 'step (list step))) '())
                 (list (c-tok-punct ")") (%fld 'body (list (c-block body-stmts)))))))

(def (c-while (cond-e : c-node) (body-stmts : :list)) => c-node
  (%node 'WhileStmt (list (c-tok-ident 'while) (c-tok-punct "(") (%fld 'cond (list cond-e)) (c-tok-punct ")")
                          (%fld 'body (list (c-block body-stmts))))))

(def (c-return (val #f)) => c-node
  (%node 'ReturnStmt (append (list (c-tok-ident 'return))
                             (if val (list (%fld 'value (list val))) '())
                             (list (c-tok-punct ";")))))

(def (c-continue) => c-node (%node 'ContinueStmt (list (c-tok-ident 'continue) (c-tok-punct ";"))))
(def (c-break) => c-node    (%node 'BreakStmt (list (c-tok-ident 'break) (c-tok-punct ";"))))
(def (c-expr-stmt (e : c-node)) => c-node (%node 'ExprStmt (list (%fld 'expr (list e)) (c-tok-punct ";"))))
(def (c-ptx-mma-m16n8k16 (d0 : c-node) (d1 : c-node) (d2 : c-node) (d3 : c-node)
                         (a0 : c-node) (a1 : c-node) (a2 : c-node) (a3 : c-node)
                         (b0 : c-node) (b1 : c-node)
                         (c0 : c-node) (c1 : c-node) (c2 : c-node) (c3 : c-node)) => c-node
  (%node 'PtxMmaM16N8K16Stmt
         (list (%fld 'dst-regs (list d0 d1 d2 d3))
               (%fld 'a-regs   (list a0 a1 a2 a3))
               (%fld 'b-regs   (list b0 b1))
               (%fld 'c-regs   (list c0 c1 c2 c3)))))
(def (c-ptx-mma-m16n8k32-s8 (d0 : c-node) (d1 : c-node) (d2 : c-node) (d3 : c-node)
                            (a0 : c-node) (a1 : c-node) (a2 : c-node) (a3 : c-node)
                            (b0 : c-node) (b1 : c-node)
                            (c0 : c-node) (c1 : c-node) (c2 : c-node) (c3 : c-node)) => c-node
  (%node 'PtxMmaM16N8K32S8Stmt
         (list (%fld 'dst-regs (list d0 d1 d2 d3))
               (%fld 'a-regs   (list a0 a1 a2 a3))
               (%fld 'b-regs   (list b0 b1))
               (%fld 'c-regs   (list c0 c1 c2 c3)))))
(def (c-translation-unit (items : :list)) => c-node (%node 'TranslationUnit items))

;;; =========================================================================
;;; 3. ONE Generic `c/grammar.ss` CST Unparser (`c-tree->string`)
;;; =========================================================================

(def (%pad (d : :fixnum)) => :string (make-string (fx* d 4) #\space))
(def (%word-tok? (t : c-tok)) => :boolean (and (memq (c-tok-kind t) '(identifier number)) #t))

(def +punct-hazards+
  '("++" "--" "<<" ">>" "==" "!=" "<=" ">=" "&&" "||"
    "+=" "-=" "*=" "/=" "&=" "|=" "->" "::" "/*" "//" "=-" "=+"))

(def +spaced-ops+
  '("=" "+=" "-=" "*=" "/=" "&=" "|=" "<<=" ">>="
    "==" "!=" "<=" ">=" "&&" "||" "?" ":"
    "+" "-" "*" "/" "%" "&" "|" "^" "<<" ">>"))

(def (%need-space? prev (cur : c-tok) (unary? : :boolean)) => :boolean
  (if (not prev)
    #f
    (let ((pk (c-tok-kind prev)) (pl (c-tok-lexeme prev))
          (ck (c-tok-kind cur))  (cl (c-tok-lexeme cur)))
      (cond
        ((and (%word-tok? prev) (%word-tok? cur)) #t)
        ((and (eq? pk 'punctuation) (or (string=? pl ",") (string=? pl ";"))) #t)
        ((and (eq? pk 'punctuation) (string=? pl "}") (%word-tok? cur)) #t)
        ((and (eq? pk 'punctuation) (eq? ck 'punctuation) (member (string-append pl cl) +punct-hazards+)) #t)
        ((and (not unary?) (eq? pk 'punctuation) (member pl +spaced-ops+)) #t)
        ((and (not unary?) (eq? ck 'punctuation) (member cl +spaced-ops+)) #t)
        (else #f)))))

(def (%emit-inline items out)
  (let ((prev #f))
    (def (tok! t (unary? #f))
      (when (%need-space? prev t unary?) (write-char #\space out))
      (display (c-tok-lexeme t) out)
      (set! prev t))
    (def (walk x)
      (cond
        ((c-tok? x) (tok! x #f))
        ((c-field? x)
         (for-each walk (c-field-children x))
         (when (memq (c-field-name x) '(type ret-type qualifier))
           (write-char #\space out) (set! prev #f)))
        ((c-node? x)
         (case (c-node-kind x)
           ((MetalAttr)
            (write-char #\space out) (set! prev #f)
            (for-each (lambda (ch)
                        (cond ((c-tok? ch) (display (c-tok-lexeme ch) out))
                              ((c-field? ch) (for-each (lambda (t) (display (c-tok-lexeme t) out)) (c-field-children ch)))))
                      (c-node-children x))
            (set! prev (c-tok-punct "]")))
           ((TypeSpec)
            (for-each (lambda (ch)
                        (if (c-tok? ch)
                          (let ((l (c-tok-lexeme ch))) (tok! ch (or (string=? l "*") (string=? l "&"))))
                          (walk ch)))
                      (c-node-children x)))
           ((CastExpr)
            (for-each (lambda (ch) (if (c-field-of? ch 'type) (for-each walk (c-field-children ch)) (walk ch)))
                      (c-node-children x)))
           ((UnaryExpr PostfixExpr)
            (for-each (lambda (ch)
                        (if (c-field-of? ch 'operator) (for-each (lambda (t) (tok! t #t)) (c-field-children ch)) (walk ch)))
                      (c-node-children x)))
           ((TemplateCallExpr)
            (for-each (lambda (ch)
                        (if (and (c-tok? ch) (or (string=? (c-tok-lexeme ch) "<") (string=? (c-tok-lexeme ch) ">")))
                          (tok! ch #t) (walk ch)))
                      (c-node-children x)))
           (else (for-each walk (c-node-children x)))))))
    (for-each walk items)))

(def (%emit-node (node : c-node) (depth : :fixnum) out)
  (let ((k (c-node-kind node)) (cs (c-node-children node)) (pad (%pad depth)))
    (case k
      ((TranslationUnit) (for-each (lambda (ch) (%emit-node ch depth out)) cs))
      ((BlankLine)       (newline out))
      ((CommentItem DirectiveItem UsingDecl StaticAssertDecl SharedDecl ConstStaticArrayStmt
        VarDeclStmt ReturnStmt ContinueStmt BreakStmt ExprStmt)
       (display pad out) (%emit-inline cs out) (newline out))
      ((StructDecl TypedefStructDecl)
       (display pad out)
       (let lp ((rem cs))
         (when (pair? rem)
           (let ((x (car rem)))
             (cond
               ((c-node-of? x 'StructField)
                (display (%pad (fx+ depth 1)) out) (%emit-inline (c-node-children x) out) (newline out) (lp (cdr rem)))
               ((and (c-tok? x) (string=? (c-tok-lexeme x) "{")) (display " {\n" out) (lp (cdr rem)))
               ((and (c-tok? x) (string=? (c-tok-lexeme x) "}")) (display pad out) (%emit-inline rem out) (newline out))
               (else
                (%emit-inline (list x) out)
                (when (and (pair? (cdr rem)) (not (and (c-tok? (cadr rem)) (string=? (c-tok-lexeme (cadr rem)) "{"))))
                  (write-char #\space out))
                (lp (cdr rem))))))))
      ((KernelDecl InlineFnDecl ForStmt)
       (display pad out)
       (let ((body-f #f) (hdr '()))
         (for-each (lambda (x) (if (c-field-of? x 'body) (set! body-f x) (set! hdr (cons x hdr)))) cs)
         (%emit-inline (reverse hdr) out) (write-char #\space out)
         (when body-f (for-each (lambda (b) (%emit-node b depth out)) (c-field-children body-f)))
         (newline out)))
      ((Block)
       (display "{\n" out)
       (for-each (lambda (ch)
                   (when (c-node? ch)
                     (if (c-node-of? ch 'Block)
                       (begin (display (%pad (fx+ depth 1)) out) (%emit-node ch (fx+ depth 1) out) (newline out))
                       (%emit-node ch (fx+ depth 1) out))))
                 cs)
       (display pad out) (write-char #\} out))
      ((IfStmt)
       (display pad out)
       (let ((cf (c-find-field cs 'cond)) (tf (c-find-field cs 'then-body)) (ef (c-find-field cs 'else-body)))
         (display "if (" out) (when cf (%emit-inline (c-field-children cf) out)) (display ") " out)
         (when tf (for-each (lambda (b) (%emit-node b depth out)) (c-field-children tf)))
         (when ef (display " else " out) (for-each (lambda (b) (%emit-node b depth out)) (c-field-children ef)))
         (newline out)))
      ((WhileStmt)
       (display pad out)
       (let ((cf (c-find-field cs 'cond)) (bf (c-find-field cs 'body)))
         (display "while (" out) (when cf (%emit-inline (c-field-children cf) out)) (display ") " out)
         (when bf (for-each (lambda (b) (%emit-node b depth out)) (c-field-children bf)))
         (newline out)))
      ((PtxMmaM16N8K16Stmt)
       (let ((ds (c-field-children (c-find-field cs 'dst-regs)))
             (as (c-field-children (c-find-field cs 'a-regs)))
             (bs (c-field-children (c-find-field cs 'b-regs)))
             (xs (c-field-children (c-find-field cs 'c-regs))))
         (display pad out)
         (display "asm volatile(\"mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32 {%0,%1,%2,%3},{%4,%5,%6,%7},{%8,%9},{%10,%11,%12,%13};\" : " out)
         (let lp ((rs ds) (first? #t))
           (when (pair? rs)
             (unless first? (display ", " out))
             (display "\"=f\"(" out) (%emit-inline (list (car rs)) out) (display ")" out)
             (lp (cdr rs) #f)))
         (display " : " out)
         (let lp ((rs (append as bs)) (first? #t))
           (when (pair? rs)
             (unless first? (display ", " out))
             (display "\"r\"(" out) (%emit-inline (list (car rs)) out) (display ")" out)
             (lp (cdr rs) #f)))
         (let lp ((rs xs))
           (when (pair? rs)
             (display ", \"f\"(" out) (%emit-inline (list (car rs)) out) (display ")" out)
             (lp (cdr rs))))
         (display ");\n" out)))
      ((PtxMmaM16N8K32S8Stmt)
       (let ((ds (c-field-children (c-find-field cs 'dst-regs)))
             (as (c-field-children (c-find-field cs 'a-regs)))
             (bs (c-field-children (c-find-field cs 'b-regs)))
             (xs (c-field-children (c-find-field cs 'c-regs))))
         (display pad out)
         (display "asm volatile(\"mma.sync.aligned.m16n8k32.row.col.s32.s8.s8.s32 {%0,%1,%2,%3},{%4,%5,%6,%7},{%8,%9},{%10,%11,%12,%13};\" : " out)
         (let lp ((rs ds) (first? #t))
           (when (pair? rs)
             (unless first? (display ", " out))
             (display "\"=r\"(" out) (%emit-inline (list (car rs)) out) (display ")" out)
             (lp (cdr rs) #f)))
         (display " : " out)
         (let lp ((rs (append as bs xs)) (first? #t))
           (when (pair? rs)
             (unless first? (display ", " out))
             (display "\"r\"(" out) (%emit-inline (list (car rs)) out) (display ")" out)
             (lp (cdr rs) #f)))
         (display ");\n" out)))
      (else (display pad out) (%emit-inline (list node) out)))))

(def (c-tree->string (node : c-node)) => :string
  (let ((out (open-output-string)))
    (%emit-node node 0 out)
    (get-output-string out)))
