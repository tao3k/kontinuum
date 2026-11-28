;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Verification suite for ADR-0007 `Compiler.c4-graph-kv`:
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
        "../../../../compiler/c4-graph-kv/types.ss")
(export c4-graph-kv-test)

(def c4-graph-kv-test
  (test-suite "Compiler.c4-graph-kv native C4 linearization, Epoch Rebase & dependency rollback"

    (test-case "C4 suffix spine reversal pins Stratum-0 Sink & Policy Spine as exact prefix across diamond merges (Lean Thm 19)"
      (let* ((mod (.get Compiler c4-graph-kv))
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
      (let* ((mod (.get Compiler c4-graph-kv))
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
      (let* ((mod (.get Compiler c4-graph-kv))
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
      (let* ((mod (.get Compiler c4-graph-kv))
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
      (let* ((mod (.get Compiler c4-graph-kv))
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
          (check (> (string-length s-a) 0) => #t))))))
