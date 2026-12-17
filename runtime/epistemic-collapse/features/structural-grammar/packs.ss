;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Feature:   Built-in Arbitrary-Depth `gerbil-parser` Language Packs
;;;
;;; Strictly pure declarative `deflanguage` packs compiled into conflict-free
;;; LALR(1) parser machines for JSON objects, structured tool calls, plan DSLs,
;;; arbitrary-depth S-expression code, and RFC-0004 `thought-graph-ast`
;;; (`defgrammar-syntax` + `repeat1` flat CST topology). ZERO C/FFI, ZERO `Any`.

(import (only-in :gerbil-parser/language-support/grammar
                 deflanguage defgrammar-syntax))

(export
  json-object-grammar
  json-object-parser
  tool-call-json-grammar
  tool-call-json-parser
  plan-dsl-grammar
  plan-dsl-parser
  sexpr-code-grammar
  sexpr-code-parser
  thought-graph-ast-syntax
  thought-graph-ast-grammar
  thought-graph-ast-parser-ir
  thought-graph-ast-parser)

(defgrammar-syntax (comma-sep item)
  (seq item (repeat (seq (literal ",") item))))

(deflanguage json-object
  (syntax
    (lexical
      (root json-doc)
      (lex
        (whitespace Whitespace (whitespace+))
        (str        String     (quoted-string "\""))
        (num        Number     (decimal-digit+))
        (punct      Punctuation (literals "{" "}" "[" "]" ":" ","))
        (ident      Identifier (identifier))
        (unknown    Unknown    (fallback)))
      (extras whitespace)
      (keywords "true" "false" "null")
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (json-doc
      (node JsonDoc (field body json-obj)))
    (json-obj
      (choice
        (node EmptyObj (seq (literal "{") (literal "}")))
        (node NonEmptyObj (seq (literal "{") (field members pair-list) (literal "}")))))
    (pair-list
      (choice
        (node PairCons (seq (field head kv-pair) (literal ",") (field tail pair-list)))
        kv-pair))
    (kv-pair
      (node KvPair (seq (field key str) (literal ":") (field val json-val))))
    (json-arr
      (choice
        (node EmptyArr (seq (literal "[") (literal "]")))
        (node NonEmptyArr (seq (literal "[") (field items val-list) (literal "]")))))
    (val-list
      (choice
        (node ValCons (seq (field head json-val) (literal ",") (field tail val-list)))
        json-val))
    (json-val
      (choice
        str
        num
        json-obj
        json-arr
        (node TrueLit (literal "true"))
        (node FalseLit (literal "false"))
        (node NullLit (literal "null"))))))

(deflanguage tool-call-json
  (syntax
    (lexical
      (root tool-call)
      (lex
        (whitespace Whitespace (whitespace+))
        (str        String     (quoted-string "\""))
        (num        Number     (decimal-digit+))
        (punct      Punctuation (literals "{" "}" ":" ","))
        (ident      Identifier (identifier))
        (unknown    Unknown    (fallback)))
      (extras whitespace)
      (keywords "name" "arguments")
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (tool-call
      (node ToolCall
            (seq
              (literal "{")
              (literal "name")
              (literal ":")
              (field fn-name str)
              (literal ",")
              (literal "arguments")
              (literal ":")
              (field args arg-obj)
              (literal "}"))))
    (arg-obj
      (choice
        (node EmptyArgs (seq (literal "{") (literal "}")))
        (node ArgsObj   (seq (literal "{") (field pairs arg-pairs) (literal "}")))))
    (arg-pairs
      (choice
        (node ArgPairCons (seq (field head arg-pair) (literal ",") (field tail arg-pairs)))
        arg-pair))
    (arg-pair
      (node ArgPair (seq (field k str) (literal ":") (field v arg-val))))
    (arg-val
      (choice str num arg-obj))))

(deflanguage plan-dsl
  (syntax
    (lexical
      (root plan-file)
      (lex
        (whitespace Whitespace (whitespace+))
        (number     Number     (decimal-digit+))
        (identifier Identifier (identifier))
        (punctuation Punctuation (literals "{" "}" "=" ";"))
        (unknown    Unknown    (fallback)))
      (extras whitespace)
      (keywords "plan" "budget" "step")
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (plan-file
      (node PlanFile
            (seq
              (literal "plan")
              (literal "{")
              (field budget budget-decl)
              (field steps step-list)
              (literal "}"))))
    (budget-decl
      (node BudgetDecl
            (seq
              (literal "budget")
              (literal "=")
              (field limit number)
              (literal ";"))))
    (step-list
      (choice
        (node StepList (seq (field head step-decl) (field tail step-list)))
        step-decl))
    (step-decl
      (node StepDecl
            (seq
              (literal "step")
              (field name identifier)
              (literal "=")
              (field cost number)
              (literal ";"))))))

(deflanguage sexpr-code
  (syntax
    (lexical
      (root sexpr-doc)
      (lex
        (whitespace Whitespace (whitespace+))
        (str        String     (quoted-string "\""))
        (num        Number     (decimal-digit+))
        (ident      Identifier (identifier))
        (punct      Punctuation (literals "(" ")"))
        (unknown    Unknown    (fallback)))
      (extras whitespace)
      (keywords "def" "let" "lambda" "if")
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (sexpr-doc
      (node SexprDoc (field forms program)))
    (program
      (choice
        (node ProgCons (seq (field head form) (field tail program)))
        form))
    (form
      (choice
        (node DefForm (seq (literal "(") (literal "def") (field name ident) (field body form) (literal ")")))
        (node CallForm (seq (literal "(") (field items form-list) (literal ")")))
        (node EmptyList (seq (literal "(") (literal ")")))
        ident
        num
        str))
    (form-list
      (choice
        (node FormCons (seq (field head form) (field tail form-list)))
        form))))

;; Conflict-free LALR(1) Coarse-to-Fine `<think>` Subgoal DAG Grammar (`RFC 0004 §3.4`).
;; Uses `:gerbil-parser` `repeat1` + `defgrammar-syntax (comma-sep ...)` so
;; `parse-artifact->cst` yields flat `HoleDecl` / `GoalDecl` CST nodes with exact
;; `[syntax-node-start, syntax-node-end)` UTF-8 byte spans while preserving the
;; deterministic 0-DRAM `R1-Hard` forced prefix chain `"thought{hole"`.
(deflanguage thought-graph-ast
  (syntax
    (lexical
      (root thought-doc)
      (lex
        (whitespace  Whitespace  (whitespace+))
        (str         String      (quoted-string "\""))
        (identifier  Identifier  (identifier))
        (punctuation Punctuation (literals "{" "}" "[" "]" "=" ":" ";" "," "(" ")"))
        (unknown     Unknown     (fallback)))
      (extras whitespace)
      (keywords "thought" "hole" "goal" "pending" "solved" "culprit")
      (recoveries)
      (conflicts reject)
      (case-insensitive #f)))
  (rules
    (thought-doc
      (node ThoughtDoc
            (seq (literal "thought") (literal "{")
                 (field holes (repeat1 hole-decl))
                 (field target goal-decl)
                 (literal "}"))))
    (hole-decl
      (node HoleDecl
            (seq (literal "hole") (field id identifier) (literal "=")
                 (literal "[") (field deps (comma-sep identifier)) (literal "]")
                 (literal ":") (field state hole-state) (literal ";"))))
    (hole-state
      (choice
        (node PendingHole (literal "pending"))
        (node SolvedHole  (seq (literal "solved") (literal "(") (field lemma str) (literal ")")))
        (node CulpritHole (seq (literal "culprit") (literal "(") (field conflict str) (literal ")")))))
    (goal-decl
      (node GoalDecl
            (seq (literal "goal") (field id identifier) (literal "=")
                 (literal "[") (field deps (comma-sep identifier)) (literal "]") (literal ";"))))))
