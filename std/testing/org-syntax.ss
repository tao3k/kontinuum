;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Declarative Org AST & Context-Graph Testing Macros (`std/testing/org-syntax.ss`).
;;; Directly re-exports Orgize-backed `(org-document ... (org-section ...))` from
;;; `tao3k/agentic-ai-lab` (zero string-append Org concatenation, zero reinvention)
;;; and adds declarative test-fixture macros (`define-org-fixture`,
;;; `with-org-context-graph`, `check-org-gql-select`).

(import :std/test
        (only-in :clan/poo/object .ref)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/syntax
                 org-section
                 org-document
                 org-document-from-specs)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/org-contract/elements
                 context-org-document)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-projection
                 agentic-ai-lab-ai-agentic-context-org-element-graph)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-org-elements-gql
                 agentic-ai-lab-ai-agentic-context-org-elements-select))

(export
  org-section
  org-document
  org-document-from-specs
  define-org-fixture
  with-org-context-graph
  check-org-gql-select)

;; (define-org-fixture name title section-spec ...)
(defrules define-org-fixture ()
  ((_ name title section-spec ...)
   (def name (org-document title section-spec ...))))

;; (with-org-context-graph (graph-var graph-sym source-id org-doc) body ...)
(defrules with-org-context-graph ()
  ((_ (graph-var graph-sym source-id org-doc) body ...)
   (let* ((_org-cut (context-org-document source-id 1 org-doc))
          (graph-var (agentic-ai-lab-ai-agentic-context-org-element-graph
                      graph-sym (list _org-cut) #t)))
     body ...)))

;; (check-org-gql-select elem-graph selector expected-node-count)
(defrules check-org-gql-select ()
  ((_ elem-graph selector expected-node-count)
   (let ((_sel (agentic-ai-lab-ai-agentic-context-org-elements-select
                elem-graph selector 'std-testing-org-gql 128)))
     (check (length (.ref _sel 'nodes)) => expected-node-count))))
