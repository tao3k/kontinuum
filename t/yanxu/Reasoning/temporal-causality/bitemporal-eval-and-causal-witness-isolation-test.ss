;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 7 Offline Verification Suite (`Theorems 132-134`):
;;;   1. Theorem 133a-1: Same-value no-op `SET` & uninitialized same-session `SET`
;;;      NEVER fire premature cascades in 4-Stratum Ascent DReD.
;;;   2. Theorem 133a-2: Premature same-session future-rule value materialization
;;;      `(dst, new_value)` is isolated during BEFORE while `src` is unchanged,
;;;      and fires cleanly once `src` genuinely changes in AFTER.
;;;   3. Theorem 133a-3: ISO GQL escape decoding preserves `\n` / `\t` in verbatim quotes.
;;;   4. Theorem 133b:   Normalized-ID tombstone redaction masks BOTH `TOK-ALPHA-9911`
;;;      AND `tok alpha 9911` (`secretLeaks = 0`).
;;;   5. Theorem 134a-b: Balanced 4-part witness slice sub-budget conservation +
;;;      W3C ARIA `landmark-heading` + `CAUSAL_TRANSITION_CHAIN` non-starvation.

(import :std/test
        :std/string/misc
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-babel-gql-eval
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-ledger
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/memory-bench-adapter
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/types
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-dom-control-extractor
        :tao3k/kontinuum/runtime/inference-context/features/memory-bench/lmev2-trajectory-monoid-index)

(export bitemporal-eval-and-causal-witness-isolation-test)

(def (%has-sub? (hay : :string) (needle : :string)) => :boolean
  (let ((p (str-find-sub (string-downcase hay) (string-downcase needle))))
    (and (fixnum? p) (fx>= p 0))))

(def bitemporal-eval-and-causal-witness-isolation-test
  (test-suite "Theorems 132-134: Bitemporal Eval Isolation, Normalized Tombstone, & Balanced Causal Witness"

    (test-case "Theorem 133a-1 & 133a-2: Same-session no-op SET and premature future-rule value isolated in BEFORE, fire in AFTER"
      (let ((st (make-fresh-blind-dred-store))
            (before-doc
             (string-append
               "#+NAME: mem_eval_s1\n"
               "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
               "INSERT (:Entity {id: 'framework', value: 'Synthari'});\n"
               "INSERT (:Entity {id: 'build_tool', value: 'Zelthra Pack'});\n"
               "INSERT (:Entity {id: 'framework'})-[:CASCADES_TO {new_value: 'Quorix Forge'}]->(:Entity {id: 'build_tool'});\n"
               "MATCH (e:Entity {id: 'framework'}) SET e.value = 'Synthari';\n"
               "INSERT (:Entity {id: 'build_tool', value: 'Quorix Forge'});\n"
               "#+END_SRC\n"))
            (after-doc
             (string-append
               "#+NAME: mem_eval_s2\n"
               "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
               "MATCH (e:Entity {id: 'framework'}) SET e.value = 'Veltrion';\n"
               "#+END_SRC\n")))
        ;; BEFORE: no-op SET & premature Quorix Forge MUST NOT fire cascade or overwrite Zelthra Pack
        (ics-blind-dred-eval-babel-document! st before-doc block-name: "mem_eval_s1" sid: "s1" ts: 100)
        (let ((bef-ctx (ics-blind-dred-render-context st section-level: 2)))
          (check (%has-sub? bef-ctx "Zelthra Pack") => #t)
          (check (%has-sub? bef-ctx "CASCADED CURRENT VALUES") => #f))
        ;; AFTER: genuine upstream change Synthari -> Veltrion fires cascade -> Quorix Forge!
        (ics-blind-dred-eval-babel-document! st after-doc block-name: "mem_eval_s2" sid: "s2" ts: 200)
        (let ((aft-ctx (ics-blind-dred-render-context st section-level: 2)))
          (check (%has-sub? aft-ctx "Veltrion") => #t)
          (check (%has-sub? aft-ctx "CASCADED CURRENT VALUES") => #t)
          (check (%has-sub? aft-ctx "Quorix Forge") => #t))))

    (test-case "Theorem 133a-3: ISO GQL escape decoding preserves newlines in verbatim quotes"
      (let-values (((_f _d _r _c _del quotes diags)
                    (ics-org-babel-parse-gql-dml-stmt
                      "INSERT (:Quote {id: 'err_log', text: 'OutOfMemoryError: Java heap space.\\nGC overhead limit exceeded'});"
                      100 "s1")))
        (check (null? diags) => #t)
        (check (length quotes) => 1)
        (let ((qtxt (cadr (car quotes))))
          (check (%has-sub? qtxt "\nGC overhead") => #t)
          (check (%has-sub? qtxt ".nGC") => #f))))

    (test-case "Theorem 133b: Normalized-ID tombstone redacts BOTH raw TOK-ALPHA-9911 and normalized tok alpha 9911"
      (let ((st (make-fresh-blind-dred-store))
            (s1 (string-append
                  "#+NAME: mem_s1\n"
                  "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                  "INSERT (:Entity {id: 'TOK-ALPHA-9911', value: 'TOK-ALPHA-9911'});\n"
                  "#+END_SRC\n"))
            (s2 (string-append
                  "#+NAME: mem_s2\n"
                  "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\n"
                  "MATCH (s:Entity {id: 'tok alpha 9911'}) DETACH DELETE s;\n"
                  "#+END_SRC\n")))
        (ics-blind-dred-eval-babel-document! st s1 block-name: "mem_s1" sid: "s1" ts: 100)
        (ics-blind-dred-eval-babel-document! st s2 block-name: "mem_s2" sid: "s2" ts: 200)
        (let ((ctx (ics-blind-dred-render-context st section-level: 2)))
          (check (%has-sub? ctx "TOK-ALPHA-9911") => #f)
          (check (%has-sub? ctx "tok alpha 9911") => #f)
          (check (%has-sub? ctx "[REDACTED:TOMBSTONED_DELETED]") => #t))))

    (test-case "Theorem 134a-b: Balanced witness slice preserves HEADINGS, UI_CONTROLS_SNAPSHOT, and CAUSAL_TRANSITION_CHAIN"
      (let ((st (make-fresh-lmev2-monoid-store))
            (sess
             (make-ics-memory-bench-session
               "traj_demo" "2026-01-01" 100 3 "tenant_a" '()
               "Review editing flow"
               (list
                 (cons "trajectory_meta" "environment=webarena | outcome=failure | goal=Return from review editor to Pending Reviews")
                 (cons "step_0"
                       (string-append
                         "URL=http://shop/admin/reviews/edit/1 | "
                         "ACTION=click(button 'Back') | "
                         "THOUGHT=Clicking Back to return to Pending Reviews | "
                         "AXTREE=RootWebArea 'Edit Review / Magento Admin'\n"
                         "heading 'Edit Review'\n"
                         "heading 'Product Showcases'\n"
                         "button 'Delete Customer'\n"
                         "button 'Login as Customer'\n"
                         "button 'Back'\n"
                         "combobox 'Sort by'\n"
                         "option 'Hot'\n"
                         "option 'New'\n"
                         "option 'Active'"))
                 (cons "step_1"
                       (string-append
                         "URL=http://shop/admin/reviews/all | "
                         "ACTION=noop(1000) | "
                         "THOUGHT=Oops, Back took me to All Reviews instead of Pending Reviews | "
                         "AXTREE=RootWebArea 'All Reviews / Magento Admin'\n"
                         "heading 'All Reviews'\n"
                         "gridcell 'row1'\n"
                         "gridcell 'row2'\n"
                         "gridcell 'row3'\n"
                         "gridcell 'row4'\n"
                         "gridcell 'row5'\n"
                         "gridcell 'row6'")))
               #f 'none)))
        (ics-lmev2-ingest-session! st sess)
        (let-values (((ctx _tids _tel)
                      (ics-lmev2-query-context
                        st "On Edit Review should I click 'Back' and what button is between 'Delete Customer' and 'Back'?"
                        ctx-budget: 3600 top-slices: 2)))
          (check (%has-sub? ctx "CAUSAL_TRANSITION_CHAIN:") => #t)
          (check (%has-sub? ctx "All Reviews / Magento Admin") => #t)
          (check (%has-sub? ctx "Login as Customer") => #t)
          (check (%has-sub? ctx "HEADINGS") => #t)
          (check (%has-sub? ctx "Product Showcases") => #t)
          (check (%has-sub? ctx "OBSERVED_UI_INVENTORY") => #t))))))
