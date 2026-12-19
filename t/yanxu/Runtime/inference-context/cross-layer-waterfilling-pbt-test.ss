;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Witness Suite for Wave D16 Cross-Layer Total-Budget
;;; Water-Filling, Thought-Graph-AST Causal Anchor Projection, and Multi-Head
;;; GQA Group Max-Over-Heads Stage-1 Scoring
;;; (`CrossLayerBudgetAndCausalAnchorSafety.lean`, Theorems 1-6 & `[RED-NEG 106..110]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/causal-mvcc-ascent
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/cross-layer-allocator
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export cross-layer-waterfilling-pbt-test)

(def (make-synthetic-gqa-keys n-toks head-dim needle-tok-a needle-tok-b)
  ;; Construct `n-toks` keys where:
  ;;   - Block containing `needle-tok-a` spikes along slow dim `head-dim - 2` (`+5.0`)
  ;;     so Query Head 2 hits it cleanly while Query Heads 0, 1, 3 are orthogonal (`0`).
  ;;   - Block containing `needle-tok-b` is mildly aligned (`+1.6`) across all 4 dims
  ;;     `head-dim - 4 .. head-dim - 1`.
  (let ((keys (make-f32vector (fx* n-toks head-dim) 0.0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t n-toks) keys)
      (let ((off (fx* t head-dim)))
        (cond
          ((fx= t needle-tok-a)
           (f32vector-set! keys (fx+ off (fx- head-dim 2)) 5.0))
          ((fx= t needle-tok-b)
           (f32vector-set! keys (fx+ off (fx- head-dim 4)) 1.6)
           (f32vector-set! keys (fx+ off (fx- head-dim 3)) 1.6)
           (f32vector-set! keys (fx+ off (fx- head-dim 2)) 1.6)
           (f32vector-set! keys (fx+ off (fx- head-dim 1)) 1.6))
          (else
           (f32vector-set! keys (fx+ off (fx- head-dim 4)) 0.1)))))))

(def (make-unit-slow-query head-dim dim-idx val)
  (let ((q (make-f32vector head-dim 0.0)))
    (f32vector-set! q dim-idx val)
    q))

(def cross-layer-waterfilling-pbt-test
  (test-suite "Wave D16: Cross-Layer Water-Filling, Causal Anchors & GQA Group Max"

    (test-case "[RED-NEG 106] Heterogeneous-entropy Water-Filling conserves M_total and beats equal split"
      ;; Layer 0: sharp retrieval (blocks 0 and 7 dominate: logits 10.0, 9.5, rest 0.0)
      ;; Layer 1: broad diffuse (blocks 0..5 flat high: logits 4.0..3.5, rest 0.0)
      (let* ((s0 (f64vector 10.0 0.0 0.0 0.0 0.0 0.0 0.0 9.5))
             (s1 (f64vector 4.0 3.9 3.8 3.7 3.6 3.5 0.0 0.0))
             (alloc (ics-allocate-cross-layer-waterfilling
                      (list s0 s1) 6 m-min: 2 pin-sink?: #t pin-recent?: #t)))
        (check (ics-cross-layer-allocation-admitted? alloc) => #t)
        (check (ics-cross-layer-allocation-allocated-sum alloc) => 6)
        (let* ((bs (ics-cross-layer-allocation-layer-budgets alloc))
               (m0 (list-ref bs 0))
               (m1 (list-ref bs 1)))
          (check (fx+ m0 m1) => 6)
          (check m0 => 2)
          (check m1 => 4)
          ;; Diffuse Layer 1 receives strictly MORE blocks than sharp Layer 0!
          (check (fx> m1 m0) => #t))))

    (test-case "[RED-NEG 107] Budgeted Causal-Star Anchor Projection caps strictly <= top-m & in-bounds"
      (let* ((hits '(4 7 11 15 22 99 -3 4 0 31))
             (pins (ics-project-causal-span-blocks
                     32 3 pin-sink?: #t pin-recent?: #t causal-blocks: hits)))
        (check (length pins) => 3)
        (check pins => '(0 31 4))
        (check (andmap (lambda (b) (and (fx>= b 0) (fx< b 32))) pins) => #t))
      ;; Token-span projection + OrgContext snapshot projection
      (let* ((span-pins (ics-project-causal-span-blocks
                          16 5 pin-sink?: #t pin-recent?: #t
                          token-spans: '((64 . 128)) leaf-stride: 32))
             (br (open-epistemic-chat-ics-bridge #f)))
        (check (length span-pins) => 4)
        (check span-pins => '(0 15 2 3))
        (epistemic-chat-ics-ingest-turn! br "Explain causal star anchors" "Causal star anchors pin resonant blocks.")
        (let ((org-blks (ics-project-org-snapshot-causal-blocks
                          (epistemic-chat-ics-snapshot br) 32 max-anchors: 3)))
          (check (fx<= (length org-blks) 3) => #t)
          (check (andmap (lambda (b) (and (fx>= b 0) (fx< b 32))) org-blks) => #t))))

    (test-case "[RED-NEG 108] GQA 4-Head Group Max preserves single-head needle where Q-mean washes it out"
      (let* ((d 64)
             (nt 256)
             (keys (make-synthetic-gqa-keys nt d 96 160)) ;; Block 3 (tok 96) vs Block 5 (tok 160)
             (idx  (ics-build-pyramidal-index keys nt d rotary-dim: 32 rope-theta: 10000.0))
             ;; 4 GQA query heads sharing KV head 0:
             ;;   Head 0 -> dim d-4, Head 1 -> dim d-3, Head 2 -> dim d-2 (hits Block 3!), Head 3 -> dim d-1
             (q0 (make-unit-slow-query d (fx- d 4) 1.0))
             (q1 (make-unit-slow-query d (fx- d 3) 1.0))
             (q2 (make-unit-slow-query d (fx- d 2) 1.0))
             (q3 (make-unit-slow-query d (fx- d 1) 1.0))
             (q-grp (list q0 q1 q2 q3))
             (scale 0.25)
             (scores (ics-gqa-group-max-leaf-scores
                       idx q-grp scale
                       score-mode: +ics-stage-one-score-hybrid-ucb+ ucb-beta: 0.15))
             ;; Single-head Head 0 misses Block 3's needle (`top-m = 3`: pins 0, 7 + 1 best)
             (rt-h0  (ics-pyramidal-stage-one-route-gqa
                       idx (list q0) scale 3
                       score-mode: +ics-stage-one-score-hybrid-ucb+ ucb-beta: 0.15))
             ;; GQA Group Max across all 4 heads captures Block 3's needle!
             (rt-gqa (ics-pyramidal-stage-one-route-gqa
                       idx q-grp scale 3
                       score-mode: +ics-stage-one-score-hybrid-ucb+ ucb-beta: 0.15
                       precomputed-scores: scores))
             (gc-h0  (ics-certify-gqa-group-thermodynamic-route idx keys q-grp scale rt-h0))
             (gc-gqa (ics-certify-gqa-group-thermodynamic-route idx keys q-grp scale rt-gqa)))
        (check (fl> (f64vector-ref scores 3) (f64vector-ref scores 5)) => #t)
        (check (not (not (memv 3 (ics-silicon-thermo-route-selected-leaves rt-gqa)))) => #t)
        (check (not (memv 3 (ics-silicon-thermo-route-selected-leaves rt-h0))) => #t)
        ;; Head 2 argmax is preserved under GQA Group Max, missed under Head-0-only!
        (check (ics-silicon-thermo-cert-argmax-preserved?
                 (list-ref (ics-gqa-group-thermo-cert-head-certs gc-gqa) 2)) => #t)
        (check (ics-silicon-thermo-cert-argmax-preserved?
                 (list-ref (ics-gqa-group-thermo-cert-head-certs gc-h0) 2)) => #f)))

    (test-case "[RED-NEG 109..110] Fail-closed flat-strict-zero-ulp rejection & POO prototype exports"
      (let* ((s0 (f64vector 4.0 3.0 2.0 1.0))
             (s1 (f64vector 2.0 2.0 2.0 2.0))
             (rej (ics-allocate-cross-layer-waterfilling
                    (list s0 s1) 4
                    routing-track: +ics-routing-flat-strict-zero-ulp+))
             (infeas (ics-allocate-cross-layer-waterfilling
                       (list s0 s1) 2 m-min: 2)))
        (check (ics-cross-layer-allocation-admitted? rej) => #f)
        (check (ics-cross-layer-allocation-reason rej) => 'strict-track-rejects-waterfill)
        (check (ics-cross-layer-allocation-admitted? infeas) => #f)
        (check (ics-cross-layer-allocation-reason infeas) => 'infeasible-total-budget)
        ;; POO prototype surface check
        (check (procedure? (.@ PyramidalSuperBlockIndex. allocate-cross-layer-waterfilling)) => #t)
        (check (procedure? (.@ PyramidalSuperBlockIndex. gqa-group-max-leaf-scores)) => #t)
        (check (procedure? (.@ PyramidalSuperBlockIndex. project-causal-span-blocks)) => #t)
        (check (procedure? (.@ EpistemicChatIcsBridge. live-waterfill-sweep!)) => #t)))

    (test-case "Randomized PBT: Water-Filling ALWAYS conserves sum_l M_l == M_total and mMin <= M_l <= cap_l"
      (do ((seed 1 (fx+ seed 1))) ((fx> seed 60))
        (let* ((nl (fx+ 2 (modulo seed 7)))
               (cap 12)
               (m-min 2)
               (min-tot (fx* nl m-min))
               (max-tot (fx* nl cap))
               (tot-bgt (fx+ min-tot (modulo (fx* seed 17) (fx+ 1 (fx- max-tot min-tot)))))
               (vecs (let loop ((i 0) (acc '()))
                       (if (fx>= i nl)
                         (reverse acc)
                         (let ((v (make-f64vector cap 0.0)))
                           (do ((b 0 (fx+ b 1))) ((fx>= b cap))
                             (f64vector-set!
                               v b (exact->inexact
                                     (modulo (fx+ (fx* (fx+ i 1) 31) (fx* (fx+ b 1) (fx+ 7 (modulo seed 13)))) 19))))
                           (loop (fx+ i 1) (cons v acc))))))
               (alloc (ics-allocate-cross-layer-waterfilling vecs tot-bgt m-min: m-min))
               (bs (ics-cross-layer-allocation-layer-budgets alloc)))
          (check (ics-cross-layer-allocation-admitted? alloc) => #t)
          (check (ics-cross-layer-allocation-allocated-sum alloc) => tot-bgt)
          (check (apply fx+ bs) => tot-bgt)
          (check (andmap (lambda (m) (and (fx>= m m-min) (fx<= m cap))) bs) => #t))))))
