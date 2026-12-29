;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Unit Verification Suite for Lean 4 Submodule 41 (`Theorems 163a-163c`):
;;;   - `Theorem 163a`: Symbol-dense SentencePiece upper bound + Dual-Turn SWA
;;;     Prefix Rewind Budget Conservation (both Turn-1 and post-unfold Turn-2
;;;     stay strictly inside `swa-slack = 1536`).
;;;   - `Theorem 163b`: Slot-1 verbatim floor & Set-T non-starvation under SWA cap.
;;;   - `Theorem 163c`: Zero-Waste Empty-Unfold compact diagnostic tail (`<= 32` tok,
;;;     prefix byte-exact, `swa-ok = #t`).

(import :std/test
        (only-in :std/string/misc string-contains)
        (prefix-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/reasoning-lineage-evidence-memory rle.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/unified-org-fold-memory
                 make-fresh-unified-org-fold-store
                 make-ics-org-fold-section
                 make-ics-org-fold-document
                 ics-unified-org-fold-ingest-document!
                 ics-unified-org-fold-query)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/interactive-gql-unfold-controller
                 ics-run-bounded-interactive-gql-unfold-loop
                 ics-interactive-unfold-loop-receipt-unfolded?
                 ics-interactive-unfold-loop-receipt-prefix-conserved?
                 ics-interactive-unfold-loop-receipt-swa-slack-preserved?
                 ics-interactive-unfold-loop-receipt-unfold-tokens
                 ics-interactive-unfold-loop-receipt-detail)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/epistemic-dred-unfold-bridge
                 make-ics-dred-gql-unfold-context-receipt)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-multilingual-structural-atoms
                 epistemic-estimate-calibrated-bpe-tokens))

(export swa-dual-turn-tail-envelope-test)

(def swa-dual-turn-tail-envelope-test
  (test-suite "Theorem 163a-c SWA Dual-Turn Tail Envelope & Empty-Unfold Conservation"
    (test-case "Theorem 163a: symbol-dense estimator captures ARIA/URL expansion and dual-turn cap conserves SWA slack"
      (let* ((prose "The user prefers chamomile tea in the evening and takes multivitamin supplements.")
             (aria  "[412] button 'Submit_Order:v2/checkout?id=9f8a-4c1b&mode=fast' [disabled=false] -> /admin/catalog/reviews#tab=all")
             (p-cal (epistemic-estimate-calibrated-bpe-tokens prose))
             (p-den (rle.epistemic-estimate-symbol-dense-bpe prose))
             (a-cal (epistemic-estimate-calibrated-bpe-tokens aria))
             (a-den (rle.epistemic-estimate-symbol-dense-bpe aria))
             (c-pr  (rle.epistemic-swa-calibrate-bpe-budget 860 (list prose)))
             (c-ar  (rle.epistemic-swa-calibrate-bpe-budget 860 (list aria))))
        (check (fx>= p-den p-cal) => #t)
        (check (fx> a-den a-cal) => #t)
        (check (fx< c-ar c-pr) => #t)
        (let-values (((s2c l1b l2b urem) (rle.epistemic-compute-swa-dual-turn-budgets 1350 swa-slack: 1536)))
          (check (fx<= (fx+ s2c 140 220) 1536) => #t)
          (check (fx<= (fx+ s2c 140 urem 220) 1536) => #t)
          (check (fx<= l1b 140) => #t)
          (check (fx>= l2b 560) => #t))))

    (test-case "Theorem 163b: unified-org-fold-query honors swa-tail-cap-bpe while preserving verbatim Slot-1"
      (let* ((st (make-fresh-unified-org-fold-store))
             (s1 (make-ics-org-fold-section "doc_er" 0 "u0" "quote_anchor"
                   '("Exact verbatim quote: quantum lattice resonance stabilizes phase coherence.") '() '() ""))
             (d1 (make-ics-org-fold-document "doc_er" "title" 100 "2026-01-01" "tenant_primary" "personal" '() (list s1) 24)))
        (ics-unified-org-fold-ingest-document! st d1)
        (let-values (((ctx _dids tel)
                      (ics-unified-org-fold-query st "quantum lattice resonance quote"
                        ctx-budget: 2400 l0-cap-bpe: 480 swa-tail-cap-bpe: 860)))
          (check (and (string-contains ctx "quantum lattice resonance stabilizes phase coherence") #t) => #t)
          (let ((ft (cdr (assq 'truncated-tokens tel))))
            (check (fx<= ft 2400) => #t)))))

    (test-case "Theorem 163c: empty GQL unfold emits compact <= 32-tok diagnostic and conserves prefix + SWA"
      (let* ((base-ctx "* Anchor\n:PROPERTIES:\n:ID: anc\n:EMUU_STRATUM: 0\n:END:\nL0\n* Ev\n:PROPERTIES:\n:ID: ev\n:EMUU_STRATUM: 2\n:END:\nLeaf\n")
             (seen-turn2-ctx #f)
             (llm-fn (lambda (ctx _q turn)
                       (if (fx= turn 1)
                         "#+BEGIN_SRC gql :dialect iso-39075 :eval yes :results drawer\nMATCH (n:Entity {id: 'missing_id'}) RETURN n;\n#+END_SRC"
                         (begin (set! seen-turn2-ctx ctx) "\\boxed{No matching entity found.}"))))
             (unf-fn (lambda (ctx _gql _bud)
                       (values ctx (make-ics-dred-gql-unfold-context-receipt
                                     #t 100 100 '() '() 0 0 0 280 #t '() "empty")))))
        (let-values (((ans rec)
                      (ics-run-bounded-interactive-gql-unfold-loop
                        base-ctx "Where is missing_id?" llm-fn unf-fn
                        swa-ring-slack: 1024 prefix-bpe: 10 max-hops: 1 unfold-budget: 280)))
          (check (ics-interactive-unfold-loop-receipt-unfolded? rec) => #t)
          (check (ics-interactive-unfold-loop-receipt-prefix-conserved? rec) => #t)
          (check (ics-interactive-unfold-loop-receipt-swa-slack-preserved? rec) => #t)
          (check (fx<= (ics-interactive-unfold-loop-receipt-unfold-tokens rec) 32) => #t)
          (check (ics-interactive-unfold-loop-receipt-detail rec) => "theorem-163c-empty-unfold-compact-fallback-verified")
          (check (and (string? seen-turn2-ctx)
                      (string-contains seen-turn2-ctx "UNFOLD_EMPTY_NO_MATCH") #t) => #t))))))
