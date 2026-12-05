;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source Build-Time Metal Shader Bundle Synthesizer Core
;;; (ADR-0071 Pillar III, `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`,
;;; `shadow_handwritten_count == 0`):
;;;   Composes multi-kernel `MTLLibrary` bundles purely on canonical
;;;   `compiler/abi/c/tree` CST nodes (`TranslationUnit`, `DirectiveItem`,
;;;   `UsingDecl`, `StructDecl`, `InlineFnDecl`, `ConstStaticArrayStmt`,
;;;   `KernelDecl`), deduplicating declarations by AST kind + name, renaming
;;;   kernels directly on the CST `'name` field, validating the merged unit via
;;;   `c-tree-validate!`, and unparsing ONCE through `c-tree->string` — ZERO
;;;   string slicing, ZERO brace counting, ZERO `string-append` C codegen.
;;;
;;; Compiled AOT True-SMP & standalone `gxi` shader CST module (composable with POO prototypes).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        "./msl-staging-core.ss")

(export fnv1a64-string
        u64->hex16
        c-kernel-rename
        assemble-metal-shader-bundle
        assemble-metal-unit-bundle
        render-metal-shader-header)

(def +fnv64-offset+ 14695981039346656037)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     #xffffffffffffffff)

(def (fnv1a64-string (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h +fnv64-offset+))
      (if (fx>= i n)
        h
        (let* ((b  (fxand (char->integer (string-ref s i)) 255))
               (h1 (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+)))
          (lp (fx+ i 1) h1))))))

(def (u64->hex16 (v : :integer)) => :string
  (let* ((raw (number->string (bitwise-and v +u64-mask+) 16))
         (len (string-length raw)))
    (if (fx< len 16)
      (string-append (make-string (fx- 16 len) #\0) raw)
      raw)))

;; Rename a `KernelDecl` CST node in place by replacing its `'name` c-field token.
(def (c-kernel-rename (knode : c-node) (new-name : :string)) => c-node
  (unless (c-node-of? knode 'KernelDecl)
    (error "c-kernel-rename: expected KernelDecl c-node" (c-node-kind knode)))
  (let ((new-tok (c-tok-ident new-name)))
    (make-c-node
      'KernelDecl
      (map (lambda (ch)
             (if (c-field-of? ch 'name)
               (make-c-field 'name (list new-tok))
               ch))
           (c-node-children knode)))))

(def (%cst-decl-name (node : c-node))
  (let ((k (c-node-kind node)) (cs (c-node-children node)))
    (case k
      ((DirectiveItem) (c-field-first-lex (c-find-field cs 'raw)))
      ((UsingDecl)     (c-field-first-lex (c-find-field cs 'ns)))
      ((StructDecl TypedefStructDecl InlineFnDecl ConstStaticArrayStmt KernelDecl)
       (c-field-first-lex (c-find-field cs 'name)))
      (else #f))))

(def (%str-prefix? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (fx>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def (%excluded-cst? (node : c-node) (excludes : :list)) => :boolean
  (if (null? excludes)
    #f
    (let ((nm (%cst-decl-name node)))
      (let lp ((ex excludes))
        (cond
         ((null? ex) #f)
         ((and nm (symbol? (car ex)) (string=? nm (symbol->string (car ex)))) #t)
         ((and nm (string? (car ex))
               (or (string=? nm (car ex)) (%str-prefix? (car ex) nm)))
          #t)
         (else (lp (cdr ex))))))))

;; Assemble a single deduplicated `TranslationUnit` CST from `(staged-msl-kernel . export-name)`
;; pairs (and optional extra prelude CST nodes), validate via `c-tree-validate!`, and unparse
;; ONCE via `c-tree->string`.
;; `exclude-names` may contain exact AST symbols (e.g. `'RopeScatterParams`) or name prefixes
;; (e.g. `"kont_d256_"`, `"#include <metal_simdgroup_matrix>"`).
;; Returns (values msl-source digest-u64 digest-hex kernel-count).
(def (assemble-metal-shader-bundle (entries : :list)
                                   (omit-std-header? : :boolean := #f)
                                   (exclude-names : :list := '())
                                   (extra-decls : :list := '()))
  (let ((seen-inc  (make-hash-table))
        (seen-use  (make-hash-table))
        (seen-decl (make-hash-table))
        (includes  '())
        (usings    '())
        (decls     '())
        (kernels   '()))
    (def (add-top-decl! item)
      (when (c-node? item)
        (let ((k  (c-node-kind item))
              (nm (%cst-decl-name item)))
          (case k
            ((BlankLine CommentItem) (void))
            ((DirectiveItem)
             (unless (or (and omit-std-header? (string? nm) (string=? nm "#include <metal_stdlib>"))
                         (%excluded-cst? item exclude-names)
                         (hash-get seen-inc nm))
               (hash-put! seen-inc nm #t)
               (set! includes (cons item includes))))
            ((UsingDecl)
             (unless (or (and omit-std-header? (string? nm) (string=? nm "metal"))
                         (%excluded-cst? item exclude-names)
                         (hash-get seen-use nm))
               (hash-put! seen-use nm #t)
               (set! usings (cons item usings))))
            ((KernelDecl) (void))
            (else
             (let ((key (if nm (cons k nm) (c-tree->string item))))
               (unless (or (%excluded-cst? item exclude-names)
                           (hash-get seen-decl key))
                 (hash-put! seen-decl key #t)
                 (set! decls (cons item decls)))))))))
    (for-each add-top-decl! extra-decls)
    (for-each
      (lambda (entry)
        (let* ((k      (car entry))
               (out-fn (cdr entry))
               (unit   (staged-msl-kernel->c-unit k))
               (found? #f))
          (unless (c-node-of? unit 'TranslationUnit)
            (error "shader-bundle-core: expected TranslationUnit CST" out-fn))
          (for-each
            (lambda (item)
              (if (c-node-of? item 'KernelDecl)
                (begin
                  (set! found? #t)
                  (set! kernels (cons (c-kernel-rename item out-fn) kernels)))
                (add-top-decl! item)))
            (c-node-children unit))
          (unless found?
            (error "shader-bundle-core: staged TranslationUnit missing KernelDecl" out-fn))))
      entries)
    (let* ((merged (c-translation-unit
                     (append (reverse includes)
                             (reverse usings)
                             (reverse decls)
                             (reverse kernels))))
           (_      (c-tree-validate! merged))
           (msl    (c-tree->string merged))
           (digest (fnv1a64-string msl))
           (hex    (u64->hex16 digest)))
      (values msl digest hex (length entries)))))

;; Validate and unparse a standalone `TranslationUnit` CST (e.g. 0-kernel shared
;; dequant traits prelude) directly through `c-tree->string`.
(def (assemble-metal-unit-bundle (unit : c-node) (kernel-count : :fixnum := 0))
  (unless (c-node-of? unit 'TranslationUnit)
    (error "assemble-metal-unit-bundle: expected TranslationUnit c-node" (c-node-kind unit)))
  (c-tree-validate! unit)
  (let* ((msl    (c-tree->string unit))
         (digest (fnv1a64-string msl))
         (hex    (u64->hex16 digest)))
    (values msl digest hex kernel-count)))

;; Render a C/ObjC `.gen.h` header purely as a `compiler/abi/c/tree`
;; `TranslationUnit` CST unparsed via `c-tree->string`.
(def (render-metal-shader-header (guard-macro : :string)
                                 (ns-sym : :string)
                                 (digest-sym : :string)
                                 (family-label : :string)
                                 (msl-source : :string)
                                 (digest-hex : :string)
                                 (kernel-count : :fixnum)) => :string
  (let* ((banner (string-append
                   "/* AUTO-GENERATED SINGLE-SOURCE METAL SHADER HEADER — DO NOT HAND-EDIT.\n"
                   " * Source of truth: kernel/tile-pipeline (gpu-dsl AST & shader-bundles)\n"
                   " * Family: " family-label " (" (number->string kernel-count) " kernels)\n"
                   " * AST FNV-1a 64-bit digest: 0x" digest-hex "\n"
                   " */"))
         (raw-ns (make-c-node 'StringLit
                              (list (make-c-tok 'string (string-append "@R\"KONT_AST(\n" msl-source ")KONT_AST\"")))))
         (unit   (c-translation-unit
                   (list
                     (c-comment banner)
                     (c-directive (string-append "#ifndef " guard-macro))
                     (c-directive (string-append "#define " guard-macro))
                     (c-blank)
                     (c-directive "#import <Foundation/Foundation.h>")
                     (c-directive "#include <stdint.h>")
                     (c-blank)
                     (c-var-decl (c-type-spec '(static const) 'uint64_t #f)
                                 (list (c-declarator digest-sym #f
                                                     (c-number (string-append "0x" digest-hex "ULL")))))
                     (c-var-decl (c-type-spec '(static const) 'char '*)
                                 (list (c-declarator (string-append digest-sym "Hex") #f
                                                     (c-string (string-append "\"" digest-hex "\"")))))
                     (c-blank)
                     (c-var-decl (c-type-spec '(static) 'NSString '*)
                                 (list (c-declarator ns-sym #f raw-ns)))
                     (c-blank)
                     (c-directive (string-append "#endif /* " guard-macro " */"))))))
    (c-tree->string unit)))
