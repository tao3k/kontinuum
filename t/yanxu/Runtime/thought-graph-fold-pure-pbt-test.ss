;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Zero-CST Fold-Graph & Region Plan
;;; (`runtime/epistemic-collapse/features/structural-grammar/thought-graph-fold.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-fold)

(export thought-graph-fold-pure-pbt-test)

(def thought-graph-fold-pure-pbt-test
  (test-suite "Thought-Graph Zero-CST Fold-Graph & Region Plan Pure PBT"

    (test-case "Region document bounds, fault accounting, and quote/pair-aware clause scanning"
      (reset-thought-graph-fold-fault-count!)
      (check (thought-graph-fold-fault-count) => 0)
      ;; Missing brace returns #f cleanly without fault
      (check (thought-region-document-bounds "thought no-braces") => #f)
      ;; Unbalanced brace returns #f cleanly
      (check (thought-region-document-bounds "thought { hole h1 = [root] : pending(\"x\");") => #f)
      (check (scan-thought-clause-regions-fast "thought no-braces") => '())
      (let* ((doc (string-append
                    "thought {\n"
                    "  hole h1 = [root] : solved(\"alpha;beta{x}[y](z)\\\"q\\\"\");\n"
                    "  hole h2 = [h1] : culprit(\"delta_⊥_conflict;inner\");\n"
                    "  hole h3 = [h2] : pending;\n"
                    "  goal g0 = [h1, h3];\n"
                    "}"))
             (bnds (thought-region-document-bounds doc))
             (cls  (scan-thought-clause-regions-fast doc)))
        (check (pair? bnds) => #t)
        (check (car bnds) => 8)
        (check (cdr bnds) => (string-length doc))
        ;; Embedded `;`, `{}`, `[]`, `()`, and escaped quotes inside strings do NOT split clauses!
        (check (length cls) => 4)
        (for-each
          (lambda (sp)
            (check (fx< (car sp) (cdr sp)) => #t)
            (check (char=? (string-ref doc (fx- (cdr sp) 1)) #\;) => #t))
          cls)))

    (test-case "Zero-CST fold-thought-source->holes equals CST parse bit-for-bit across UTF-8 & all hole states"
      (let* ((utf8-doc
               (string-append
                 "thought {\n"
                 "  hole h1 = [root] : solved(\"denom:nonzero:α_β\");\n"
                 "  hole h2 = [h1] : culprit(\"denom:zero:⊥{a};[b]\");\n"
                 "  hole h3 = [h1, h2] : pending;\n"
                 "  goal g9 = [h1, h3];\n"
                 "}"))
             (meta-h2 (make-thought-ast-hole 'h2 '(h1) 42 #t 0 0 'culprit "")))
        (let-values (((cst-holes cst-gid cst-gdeps _root) (parse-thought-graph->holes utf8-doc))
                     ((fld-holes fld-gid fld-gdeps bndl)  (fold-thought-source->holes utf8-doc)))
          (check (vector? bndl) => #t)
          (check (vector-length bndl) => 4)
          (check (equal? cst-holes fld-holes) => #t)
          (check cst-gid => 'g9)
          (check fld-gid => 'g9)
          (check (equal? cst-gdeps '(h1 h3)) => #t)
          (check (equal? fld-gdeps '(h1 h3)) => #t)
          ;; Verify exact states and payloads with reserved keywords excluded from identifier captures
          (check (length fld-holes) => 3)
          (check (thought-ast-hole-id (list-ref fld-holes 0)) => 'h1)
          (check (thought-ast-hole-deps (list-ref fld-holes 0)) => '(root))
          (check (thought-ast-hole-status (list-ref fld-holes 0)) => 'solved)
          (check (thought-ast-hole-payload (list-ref fld-holes 0)) => "denom:nonzero:α_β")
          (check (thought-ast-hole-id (list-ref fld-holes 1)) => 'h2)
          (check (thought-ast-hole-status (list-ref fld-holes 1)) => 'culprit)
          (check (thought-ast-hole-payload (list-ref fld-holes 1)) => "denom:zero:⊥{a};[b]")
          (check (thought-ast-hole-id (list-ref fld-holes 2)) => 'h3)
          (check (thought-ast-hole-deps (list-ref fld-holes 2)) => '(h1 h2))
          (check (thought-ast-hole-status (list-ref fld-holes 2)) => 'pending)
          (check (thought-ast-hole-payload (list-ref fld-holes 2)) => "")
          ;; Verify UTF-8 byte spans are strictly ordered and non-overlapping
          (check (fx< (thought-ast-hole-byte-start (list-ref fld-holes 0))
                      (thought-ast-hole-byte-end   (list-ref fld-holes 0))) => #t)
          (check (fx<= (thought-ast-hole-byte-end   (list-ref fld-holes 0))
                       (thought-ast-hole-byte-start (list-ref fld-holes 1))) => #t)
          (check (fx<= (thought-ast-hole-byte-end   (list-ref fld-holes 1))
                       (thought-ast-hole-byte-start (list-ref fld-holes 2))) => #t)
          ;; Verify meta-holes preserve cone-mask and effect-irreversible? across fold-graph-bundle->thought-holes
          (let-values (((m-holes m-gid m-gdeps) (fold-graph-bundle->thought-holes bndl (list meta-h2))))
            (check m-gid => 'g9)
            (check m-gdeps => '(h1 h3))
            (check (thought-ast-hole-cone-mask (list-ref m-holes 1)) => 42)
            (check (thought-ast-hole-effect-irreversible? (list-ref m-holes 1)) => #t)
            (check (thought-ast-hole-cone-mask (list-ref m-holes 0)) => 0)
            (check (thought-ast-hole-effect-irreversible? (list-ref m-holes 0)) => #f)))))

    (test-case "Invalid artifact fails closed and supervised parser actor roundtrips cleanly"
      (let* ((doc "thought {\n  hole h1 = [root] : solved(\"ok\");\n  goal g1 = [h1];\n}")
             (art (parse-thought-graph doc))
             (rejected? (with-catch (lambda (_e) #t)
                          (lambda ()
                            (project-thought-artifact->fold-graph "thought { different }" art)
                            #f))))
        (check rejected? => #t)
        (let* ((act (spawn-thought-graph-parser-actor))
               (a2  (thought-graph-actor-parse act doc)))
          (stop-thought-graph-parser-actor! act)
          (check (string=? (unparse-thought-graph-artifact a2) doc) => #t))))))
