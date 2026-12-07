;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Verification suite for ADR-0007 `Compiler.stratum-graph-kv`:
;;;   - Native Gerbil `:gerbil/runtime/c3` `c4-linearize*` reversal -> exact KV prefix (Lean Thm 19)
;;;   - Single-chain `suffix: #t` spine conflict detection + multi-base diamond mixin stability
;;;   - Monotonic `birth_epoch` + `overrideBy` tail append -> 100% prefix reuse (Lean Thm 20)
;;;   - Lossless Epoch Rebase shrinking dead overrides while preserving spine (Lean Thm 21)
;;;   - Transitive `LeanPoo`-aligned selective dependency rollback -> zero Stale Poisoning (Lean Thm 22)
;;;   - Tier-2 PIC causal-independence gate (Quint Spec #6 `invTier2IndependenceGate`)
;;;   - Internal Canonical S-expr AST vs deterministic model-in-distribution wire renderers
(import :std/test
        (only-in :clan/poo/object .get)
        (only-in "../../../../init.ss" Compiler)
        "../../../../compiler/stratum-graph-kv/types.ss")
(export stratum-graph-kv-test)

(def stratum-graph-kv-test
  (test-suite "Compiler.stratum-graph-kv native C4 linearization, Epoch Rebase & dependency rollback"

    (test-case "C4 suffix spine reversal pins Stratum-0 Sink & Policy Spine as exact prefix across diamond merges (Lean Thm 19)"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (compile (.get mod c4-graph-compile-view))
             ;; Build two graphs with REVERSED caller parent order on the diamond root!
             (build-diamond
              (lambda (root-parents)
                (let ((g (mk '((wire-format . compact-canonical)))))
                  ;; Single-chain `suffix: #t` spine: Stratum 0 -> Stratum 1 -> Stratum 2
                  (add! g 'sink 1 0 #t '() '() '(kv (role . system) (protocol . agent-core-v1)) #f)
                  (add! g 'policy 1 1 #t '(sink) '(sink) '(kv (budget . 250) (strict . #t)) #f)
                  (add! g 'session 1 2 #t '(policy) '(policy) '(kv (session . "s-42")) #f)
                  ;; Independent diamond business subgraphs as `suffix: #f` mixins
                  (add! g 'codebase 1 3 #f '(session) '() '(kv (repo . "kontinuum") (files . 12)) #f)
                  (add! g 'tools 1 3 #f '(session) '() '(kv (tools . (search reserve))) #f)
                  (add! g 'view-root 1 4 #f root-parents '() '(kv (goal . "book flight")) #f)
                  (compile g 'view-root)))))
        (let ((v1 (build-diamond '(codebase tools)))
              (v2 (build-diamond '(tools codebase))))
          ;; Exact prefix spine length = 3 (sink, policy, session)
          (check (c4-compiled-view-spine-len v1) => 3)
          (check (map c4-ctx-node-id (c4-compiled-view-emission-order v1))
                 => '(sink policy session codebase tools view-root))
          ;; Caller parent-order permutation produces BIT-EXACT identical emission order & wire text!
          (check (map c4-ctx-node-id (c4-compiled-view-emission-order v2))
                 => '(sink policy session codebase tools view-root))
          (check (string=? (c4-compiled-view-full-text v1)
                           (c4-compiled-view-full-text v2))
                 => #t))))

    (test-case "conflicting unrelated suffix: #t bases are statically rejected by native c4-linearize*"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (compile (.get mod c4-graph-compile-view))
             (g (mk '())))
        (add! g 'base-a 1 0 #t '() '() '(kv (a . 1)) #f)
        (add! g 'base-b 1 0 #t '() '() '(kv (b . 2)) #f)
        (add! g 'bad-merge 1 2 #f '(base-a base-b) '() '(kv (x . 3)) #f)
        (check (with-catch (lambda (_e) 'rejected)
                           (lambda () (compile g 'bad-merge) 'unexpected))
               => 'rejected)))

    (test-case "monotonic overrideBy tail append yields 100% prefix reuse, and Epoch Rebase reclaims dead overrides losslessly (Lean Thms 20-21)"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (override! (.get mod c4-graph-override-node!))
             (compile (.get mod c4-graph-compile-view))
             (plan (.get mod c4-graph-plan-transition))
             (rebase! (.get mod c4-graph-epoch-rebase!))
             (g (mk '((wire-format . compact-canonical) (max-dead-ratio . 0.15)))))
        (add! g 'sink 1 0 #t '() '() '(kv (role . system)) #f)
        (add! g 'policy 1 1 #t '(sink) '(sink) '(kv (max-budget . 250)) #f)
        (add! g 'quote-old 1 3 #f '(policy) '(policy) '(kv (quote . "Q-1001") (price . 180)) #f)
        (let ((v1 (compile g 'quote-old)))
          (check (c4-compiled-view-dead-override-count v1) => 0)
          ;; Append tail `overrideBy` delta -> 100% prefix reuse (Lean Thm 20)
          (override! g 'quote-new 'quote-old 2 '(quote-old) '(kv (quote . "Q-7842") (price . 195)))
          (let* ((v2 (compile g 'quote-new))
                 (dp (plan g v1 v2 '())))
            (check (c4-kv-diff-plan-action dp) => 'prefix-append)
            (check (c4-kv-diff-plan-reused-node-count dp) => 3)
            (check (c4-kv-diff-plan-reused-prefix-chars dp)
                   => (string-length (c4-compiled-view-full-text v1)))
            (check (c4-compiled-view-dead-override-count v2) => 1)
            (check (c4-compiled-view-needs-epoch-rebase? v2) => #t)
            ;; Trigger lossless Epoch Rebase -> drops `quote-old`, keeps `sink` + `policy` + `quote-new`
            (let* ((v3 (rebase! g 'quote-new))
                   (dp-reb (plan g v2 v3 '())))
              (check (c4-compiled-view-dead-override-count v3) => 0)
              (check (map c4-ctx-node-id (c4-compiled-view-emission-order v3))
                     => '(sink policy quote-new))
              ;; Spine prefix (sink + policy = 2 nodes) stays 100% cached across Epoch Rebase!
              (check (c4-kv-diff-plan-action dp-reb) => 'epoch-rebase)
              (check (c4-kv-diff-plan-reused-node-count dp-reb) => 2)
              (check (< (string-length (c4-compiled-view-full-text v3))
                        (string-length (c4-compiled-view-full-text v2)))
                     => #t))))))

    (test-case "transitive LeanPoo CertifiedInvalidation & Tier-1 selective rollback prevent Stale State Poisoning, while Tier-2 PIC gate isolates independent leaves (Lean Thm 22)"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (compile (.get mod c4-graph-compile-view))
             (inv (.get mod c4-graph-invalidated-nodes))
             (pic (.get mod c4-graph-pic-eligible-nodes))
             (plan (.get mod c4-graph-plan-transition))
             (g (mk '((wire-format . compact-canonical)))))
        (add! g 'sink 1 0 #t '() '() '(kv (role . system)) #f)
        (add! g 'policy 1 1 #t '(sink) '(sink) '(kv (strict . #t)) #f)
        (add! g 'fact-a 1 3 #f '(policy) '(policy) '(kv (quote . "Q-1001")) #f)
        (add! g 'plan-b 1 3 #f '(fact-a) '(fact-a) '(kv (step . "reserve Q-1001")) #f)
        (add! g 'indep-doc 1 3 #f '(policy) '() '(kv (doc . "airport guide")) #f)
        (add! g 'turn 1 4 #f '(plan-b indep-doc) '(plan-b) '(kv (ask . "confirm")) #f)
        ;; Tier-2 PIC gate admits ONLY `indep-doc` (zero incoming/outgoing causal edges)
        (check (pic g) => '(indep-doc))
        ;; Transitive invalidation of `fact-a` catches {fact-a, plan-b, turn} and NEVER touches `indep-doc` or `policy`
        (let ((dirty (inv g '(fact-a))))
          (check (and (memq 'fact-a dirty) (memq 'plan-b dirty) (memq 'turn dirty) #t) => #t)
          (check (memq 'indep-doc dirty) => #f)
          (check (memq 'policy dirty) => #f))
        ;; Selective rollback plan rewinds strictly before `fact-a`, preserving `sink` + `policy`
        (let ((v1 (compile g 'turn)))
          (add! g 'fact-a 2 3 #f '(policy) '(policy) '(kv (quote . "Q-7842")) #f)
          (let* ((v2 (compile g 'turn))
                 (dp (plan g v1 v2 '(fact-a))))
            (check (c4-kv-diff-plan-action dp) => 'selective-rollback)
            (check (c4-kv-diff-plan-reused-node-count dp) => 2)
            (check (c4-kv-diff-plan-rollback-node-id dp) => 'fact-a)
            (check (c4-kv-diff-plan-stale-poison-free? dp) => #t)))))

    (test-case "deterministic wire projectors eliminate key-order jitter and compact-canonical beats JSON verbosity"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (canon (.get mod c4-sexpr->canonical-string))
             (render (.get mod c4-render-node-wire))
             (ast-a '(kv (price . 195) (city . "Tokyo") (quote_id . "Q-7842")))
             (ast-b '(kv (quote_id . "Q-7842") (price . 195) (city . "Tokyo")))
             (nd-a (c4-ctx-node 'q1 1 3 1 #f '() '() ast-a 1 #f))
             (nd-b (c4-ctx-node 'q1 1 3 1 #f '() '() ast-b 1 #f)))
        (check (string=? (canon ast-a) (canon ast-b)) => #t)
        (let ((c-a (render nd-a 'compact-canonical))
              (c-b (render nd-b 'compact-canonical))
              (j-a (render nd-a 'sorted-json))
              (j-b (render nd-b 'sorted-json))
              (s-a (render nd-a 'canonical-sexpr)))
          (check (string=? c-a c-b) => #t)
          (check (string=? j-a j-b) => #t)
          ;; Compact canonical projection uses strictly fewer chars/tokens than JSON!
          (check (< (string-length c-a) (string-length j-a)) => #t)
          (check (> (string-length s-a) 0) => #t))))

    (test-case "Gerbil-Ascent relational graph engine derives multi-branch impact, dead overrides, cycles & cross-session Spine sharing"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (override! (.get mod c4-graph-override-node!))
             (analyze (.get mod c4-graph-analyze-relations))
             (g (mk '((wire-format . compact-canonical)))))
        (add! g 'sink 1 0 #t '() '() '(kv (role . system)) #f)
        (add! g 'policy 1 1 #t '(sink) '(sink) '(kv (budget . 250)) #f)
        (add! g 'fact-a 1 3 #f '(policy) '(policy) '(kv (q . "Q-1")) #f)
        (add! g 'plan-a 1 3 #f '(fact-a) '(fact-a) '(kv (act . "book Q-1")) #f)
        (add! g 'fact-b 1 3 #f '(policy) '() '(kv (weather . "sunny")) #f)
        (override! g 'fact-a-v2 'fact-a 2 '(fact-a) '(kv (q . "Q-2")))
        ;; Multi-branch views: branch-1 depends on fact-a; branch-2 uses only independent fact-b
        ;; Multi-session spines: agent-1 & agent-2 share spine hash 9001; agent-3 uses 9002
        (let ((rep (analyze g
                            '(fact-a)
                            '((branch-1 sink policy fact-a plan-a fact-a-v2)
                              (branch-2 sink policy fact-b))
                            '(("agent-1" . 9001) ("agent-2" . 9001) ("agent-3" . 9002)))))
          (check (c4-relational-report? rep) => #t)
          (check (c4-relational-report-cycle-nodes rep) => '())
          ;; Transitive invalidation hits fact-a, fact-a-v2 (supersedes), and plan-a (deps)
          (check (c4-relational-report-invalidated-nodes rep) => '(fact-a fact-a-v2 plan-a))
          ;; Stratified negation admits ONLY fact-b as causally independent PIC leaf
          (check (c4-relational-report-pic-eligible-nodes rep) => '(fact-b))
          ;; Dead override detection finds superseded fact-a inside branch-1
          (check (c4-relational-report-dead-overrides rep) => '(fact-a))
          ;; Branch impact analysis: branch-1 affected, sibling branch-2 unaffected!
          (check (c4-relational-report-affected-views rep) => '(branch-1))
          (check (c4-relational-report-unaffected-views rep) => '(branch-2))
          ;; Cross-session Spine COW sharing detects ("agent-1" "agent-2" 9001)
          (check (c4-relational-report-shared-spine-pairs rep)
                 => '(("agent-1" "agent-2" 9001))))))

    (test-case "ADR-0008 Hierarchical multi-stratum C4 prefix-tree hashes & analytical optimal Epoch-Rebase T*"
      (let* ((mod (.get Compiler stratum-graph-kv))
             (mk (.get mod create-c4-ctx-graph))
             (add! (.get mod c4-graph-add-node!))
             (compile (.get mod c4-graph-compile-view))
             (prefixes-of (.get mod c4-view-stratum-prefixes))
             (opt-ratio (.get mod c4-optimal-rebase-threshold))
             (g (mk '((wire-format . compact-canonical)))))
        (add! g 'sink 1 0 #t '() '() '(kv (role . system)) #f)
        (add! g 'policy 1 1 #t '(sink) '(sink) '(kv (budget . 500)) #f)
        (add! g 'repo-a 1 2 #f '(policy) '(policy) '(kv (repo . "kontinuum")) #f)
        (add! g 'repo-b 1 2 #f '(policy) '(policy) '(kv (repo . "agentic-lab")) #f)
        (add! g 'task-a1 1 3 #f '(repo-a) '(repo-a) '(kv (task . "optimize-p3")) #f)
        (add! g 'task-a2 1 3 #f '(repo-a) '(repo-a) '(kv (task . "verify-lean")) #f)
        (add! g 'task-b1 1 3 #f '(repo-b) '(repo-b) '(kv (task . "lint-rules")) #f)
        (let* ((pa1 (prefixes-of (compile g 'task-a1)))
               (pa2 (prefixes-of (compile g 'task-a2)))
               (pb1 (prefixes-of (compile g 'task-b1)))
               (hash-at (lambda (ps s)
                          (let ((hit (find (lambda (p) (= (c4-stratum-prefix-stratum p) s)) ps)))
                            (and hit (c4-stratum-prefix-prefix-hash hit))))))
          ;; All 3 agents share identical Stratum 0 & Stratum 1 global Spine hashes!
          (check (= (hash-at pa1 0) (hash-at pb1 0)) => #t)
          (check (= (hash-at pa1 1) (hash-at pb1 1)) => #t)
          ;; Same-repo agents share Stratum 2 RepoIndex hash; cross-repo differs!
          (check (= (hash-at pa1 2) (hash-at pa2 2)) => #t)
          (check (not (= (hash-at pa1 2) (hash-at pb1 2))) => #t)
          ;; Analytical optimal Epoch-Rebase trigger ratio lies in (0.05, 0.80) and grows with c_p
          (let ((r-low (opt-ratio 1.0 0.20 256 48))
                (r-hi  (opt-ratio 4.0 0.20 256 48)))
            (check (and (> r-low 0.05) (< r-low 0.80)) => #t)
            (check (> r-hi r-low) => #t)))))))
