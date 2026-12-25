;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for Language-Blind POO C4 Diamond
;;; Reconvergence & Hot Suffix Salvage (`std/algorithms/diamond-suffix-salvage.ss`).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/algorithms/utf-bpe-normalizer
        :tao3k/kontinuum/std/algorithms/diamond-suffix-salvage)

(export diamond-suffix-salvage-pure-pbt-test)

(def diamond-suffix-salvage-pure-pbt-test
  (test-suite "Std.Algorithms.diamond-suffix-salvage Pure PBT"
    (test-case "C4 diamond linearization visits shared root strictly once in canonical order"
      (let* ((order (.call DiamondWaveComposer. .diamond-precedence-order))
             (root-visits (diamond-count-node-visits order DiamondProposalBase.))
             (names (map (lambda (nd) (.@ nd mixin-name)) order)))
        (check root-visits => 1)
        (check (car names) => 'diamond-wave-composer)
        (check (car (reverse names)) => 'diamond-base)
        (check (length order) => 7)
        ;; Custom 4-node diamond A -> (B, C) -> D
        (let* ((parents (lambda (x)
                          (cond ((eq? x 'A) '(B C))
                                ((eq? x 'B) '(D))
                                ((eq? x 'C) '(D))
                                (else '()))))
               (lin (diamond-linearize-nodes 'A parents)))
          (check lin => '(A B C D))
          (check (diamond-count-node-visits lin 'D) => 1)
          (check (diamond-count-node-visits lin 'Z) => 0))))

    (test-case "capture-hot-suffix bounds, span clamping, and empty fallback"
      (let ((e0 (make-empty-hot-suffix 7))
            (e-neg (capture-hot-suffix '(10 20 30) -1 99 100 3))
            (e-end (capture-hot-suffix '(10 20 30) 2 99 100 4))
            (e-oob (capture-hot-suffix '(10 20 30) 5 99 100 5))
            (rec   (capture-hot-suffix '(10 20 30 40 50) 1 99 100 6 0 0 0.98)))
        (check (hot-suffix-record-tokens e0) => '())
        (check (hot-suffix-record-wave-epoch e0) => 7)
        (check (hot-suffix-record-tokens e-neg) => '())
        (check (hot-suffix-record-tokens e-end) => '())
        (check (hot-suffix-record-tokens e-oob) => '())
        (check (hot-suffix-record-tokens rec) => '(30 40 50))
        (check (hot-suffix-record-rejected-tok rec) => 20)
        (check (hot-suffix-record-target-tok rec) => 99)
        (check (hot-suffix-record-orig-base-pos rec) => 102)
        (check (hot-suffix-record-old-span-len rec) => 1)
        (check (hot-suffix-record-new-span-len rec) => 1)
        (check (hot-suffix-record-wave-epoch rec) => 6)))

    (test-case "plan-hot-suffix-graft enforces strict 0-ULP gate, RoPE delta, room cap, and UTF-8 phase"
      (let* ((rec (capture-hot-suffix '(10 20 30 40 50 60) 1 99 10 2 2 5 0.99))
             ;; Strict 0-ULP MUST forbid reuse-shifted-state? even at cosine=0.99 and allow-approx=#t
             (p-strict (plan-hot-suffix-graft rec 50 100 3 #t #t 0.95 #f 0))
             ;; Relaxed opt-in with cosine >= thresh allows reuse
             (p-approx (plan-hot-suffix-graft rec 50 100 4 #f #t 0.95 #f 0))
             ;; Below cosine threshold rejects reuse even when relaxed
             (p-lowcos (plan-hot-suffix-graft rec 50 100 4 #f #t 0.995 #f 0))
             ;; Tight max-seq room truncates cleanly
             (p-tight  (plan-hot-suffix-graft rec 98 100 8 #t #f 0.95 #f 0))
             ;; Anchor at max-seq yields zero room
             (p-full   (plan-hot-suffix-graft rec 100 100 8 #t #f 0.95 #f 0)))
        (check (salvage-graft-plan-tokens p-strict) => '(30 40 50))
        (check (salvage-graft-plan-rope-delta-pos p-strict) => 3)
        (check (salvage-graft-plan-shifted-positions p-strict) => '(50 51 52))
        (check (salvage-graft-plan-reuse-shifted-state? p-strict) => #f)
        (check (salvage-graft-plan-draft-steps-saved p-strict) => 3)
        (check (salvage-graft-plan-utf-valid? p-strict) => #t)

        (check (salvage-graft-plan-tokens p-approx) => '(30 40 50 60))
        (check (salvage-graft-plan-reuse-shifted-state? p-approx) => #t)
        (check (salvage-graft-plan-reuse-shifted-state? p-lowcos) => #f)

        (check (salvage-graft-plan-tokens p-tight) => '(30 40))
        (check (salvage-graft-plan-shifted-positions p-tight) => '(98 99))
        (check (salvage-graft-plan-tokens p-full) => '())
        (check (salvage-graft-plan-draft-steps-saved p-full) => 0)

        ;; Cross-token UTF-8 phase table: token 30 valid (phase 0), token 40 invalid
        (let* ((ptbl (make-u8vector 64 0))
               (_ (u8vector-set! ptbl 40 +utf8-phase-invalid-bit+))
               (p-utf (plan-hot-suffix-graft rec 50 100 8 #t #f 0.95 ptbl 0)))
          (check (salvage-graft-plan-tokens p-utf) => '(30))
          (check (salvage-graft-plan-utf-valid? p-utf) => #f))))

    (test-case "DiamondWaveComposer dedupes across 5 mixins, honors budget, sync callback, and base slots"
      (let* ((rec (capture-hot-suffix '(1 2 10 20 30) 1 77 5 1 1 2 0.99))
             (sync-captured #f)
             (ctx (make-diamond-wave-context
                    backend-id: "cpu"
                    wave-budget: 5
                    anchor-pos: 10
                    max-seq: 64
                    strict-zero-ulp?: #t
                    allow-approx-state?: #t
                    cosine-thresh: 0.90
                    hot-suffix: rec
                    forced-skeleton-tokens: '(20 40 -1)
                    hot-vocab-tokens: '(10 20 40 50)
                    neural-tokens: '(40 50 60)
                    engram-tokens: '(60 70)
                    bpe-fork-tokens: '(80 90)))
             (res (.call DiamondWaveComposer. .compose-wave ctx
                         (lambda (h w e) (set! sync-captured (list h w e))))))
        (check (.@ res backend-id) => "cpu")
        (check (.@ res wave-tokens) => '(10 20 30 40 50))
        (check (.@ res wave-len) => 5)
        (check (.@ res diamond-root-visits) => 1)
        (check (.@ res reuse-shifted-state?) => #f)
        (check (.@ res draft-steps-saved) => 5)
        (check (pair? sync-captured) => #t)
        (check (cadr sync-captured) => '(10 20 30 40 50))
        ;; Direct mixin methods + no-hot-suffix path
        (check (.call HotSuffixSalvageMixin. .salvage-tokens ctx) => '(10 20 30))
        (check (.call DiamondProposalBase. .collect-proposals ctx) => '())
        (check (.call DiamondProposalBase. .draft-steps-saved ctx) => 0)
        (let* ((ctx-empty (make-diamond-wave-context wave-budget: 0 neural-tokens: '(7 8)))
               (res-empty (.call DiamondWaveComposer. .compose-wave ctx-empty)))
          (check (.@ res-empty wave-tokens) => '(7))
          (check (.@ res-empty wave-len) => 1)
          (check (.@ res-empty reuse-shifted-state?) => #f))))))
