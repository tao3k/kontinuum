;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Refutation Suite for `causal-spec-tree`
;;; (`runtime/wavefront/causal-spec.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/wavefront/causal-spec)

(export causal-spec-tree-pure-pbt-test)

(def causal-spec-tree-pure-pbt-test
  (test-suite "causal-spec-tree-pure-pbt"

    (test-case "ascent-certify-spec-tree: valid DAG masks, depths, multi-hop retraction, and cache"
      (let* ((parents (s32vector -1 0 1 2 0 4))
             (c1 (ascent-certify-spec-tree parents 6 '(1)))
             (c2 (ascent-certify-spec-tree parents 6 '(1))))
        ;; Certified DAG and memoized cache hit returns identical cert
        (check (causal-spec-tree-cert-ok? c1) => #t)
        (check (eq? c1 c2) => #t)
        (check (causal-spec-tree-cert-n-nodes c1) => 6)
        (check (causal-spec-tree-cert-cycle-nodes c1) => '())
        ;; Transitive retraction cone from node 1 covers {1, 2, 3}, excludes {0, 4, 5}
        (let ((ret (causal-spec-tree-cert-retracted-nodes c1)))
          (check (and (member 1 ret) (member 2 ret) (member 3 ret) #t) => #t)
          (check (or (member 0 ret) (member 4 ret) (member 5 ret)) => #f))
        ;; Out-of-range ghost retraction seed (99) is strictly excluded from retracted_cone
        (let ((c-ghost (ascent-certify-spec-tree parents 6 '(99))))
          (check (causal-spec-tree-cert-ok? c-ghost) => #t)
          (check (causal-spec-tree-cert-retracted-nodes c-ghost) => '()))
        ;; Exact 64-bit EMMU-KV GPU tree attention bitmasks (self | ancestors)
        (let ((m (causal-spec-tree-cert-ancestor-masks c1))
              (d (causal-spec-tree-cert-depths c1)))
          (check (u64vector-ref m 0) => #b000001)
          (check (u64vector-ref m 1) => #b000011)
          (check (u64vector-ref m 2) => #b000111)
          (check (u64vector-ref m 3) => #b001111)
          (check (u64vector-ref m 4) => #b010001)
          (check (u64vector-ref m 5) => #b110001)
          ;; Exact RoPE depths
          (check (vector-ref d 0) => 0)
          (check (vector-ref d 1) => 1)
          (check (vector-ref d 2) => 2)
          (check (vector-ref d 3) => 3)
          (check (vector-ref d 4) => 1)
          (check (vector-ref d 5) => 2))))

    (test-case "ascent-certify-spec-tree: fail-closed on empty, bad root, cycle, and non-topo parent"
      ;; n <= 0 fails closed
      (let ((c0 (ascent-certify-spec-tree (s32vector -1) 0)))
        (check (causal-spec-tree-cert-ok? c0) => #f)
        (check (causal-spec-tree-cert-n-nodes c0) => 0))
      ;; Root parent != -1 fails closed
      (let ((cr (ascent-certify-spec-tree (s32vector 0 0) 2)))
        (check (causal-spec-tree-cert-ok? cr) => #f))
      ;; Direct cycle 1 <-> 2 detected by Ascent Datalog
      (let ((cc (ascent-certify-spec-tree (s32vector -1 2 1) 3)))
        (check (causal-spec-tree-cert-ok? cc) => #f)
        (check (and (member 1 (causal-spec-tree-cert-cycle-nodes cc))
                    (member 2 (causal-spec-tree-cert-cycle-nodes cc))
                    #t)
               => #t))
      ;; Forward parent reference (p >= i) fails topo-ok?
      (let ((ct (ascent-certify-spec-tree (s32vector -1 2 0) 3)))
        (check (causal-spec-tree-cert-ok? ct) => #f))
      ;; Node count clamped at 64
      (let* ((p65 (make-s32vector 65 0)))
        (s32vector-set! p65 0 -1)
        (let ((c64 (ascent-certify-spec-tree p65 65)))
          (check (causal-spec-tree-cert-ok? c64) => #t)
          (check (causal-spec-tree-cert-n-nodes c64) => 64))))

    (test-case "pack-experts->u64-mask8: 512-bit word/bit boundaries and invalid IDs"
      (let ((v (pack-experts->u64-mask8 '(-1 0 63 64 127 511 512 999 bad))))
        (check (u64vector-length v) => 8)
        (check (u64vector-ref v 0) => (bitwise-ior 1 (arithmetic-shift 1 63)))
        (check (u64vector-ref v 1) => (bitwise-ior 1 (arithmetic-shift 1 63)))
        (check (u64vector-ref v 2) => 0)
        (check (u64vector-ref v 7) => (arithmetic-shift 1 63))))

    (test-case "ascent-govern-decode-experts: Theorem 16 disjointness, fallback fixpoint, and hook"
      ;; Ensure fallback fixed-point stratified analyzer runs cleanly
      (register-causal-expert-analyzer! #f)
      (let* ((all-exp '(0 1 2 3 4 5 6 65 65))
             (plan (ascent-govern-decode-experts
                     all-exp
                     '(0)                         ;; floor
                     '(1)                         ;; pinned
                     '((2 . 3) (3 . 65) (4 . 5))  ;; causal edges
                     '(2 4)                       ;; active seeds (4 is retracted!)
                     '(4)                         ;; retracted seeds -> retracts 4 & 5
                     '(3 1 5)                     ;; hot-stable
                     4)))
        (check (causal-expert-budget-plan-expert-budget plan) => 4)
        (check (causal-expert-budget-plan-must-pin plan) => '(0 1))
        (check (causal-expert-budget-plan-causal-active plan) => '(2 3 65))
        (check (causal-expert-budget-plan-promote-tier1 plan) => '(3))
        (check (causal-expert-budget-plan-safe-evict plan) => '(4 5 6))
        ;; Theorem 16: safe_evict ∩ (must_pin ∪ causal_active) = ∅
        (let ((prot (append (causal-expert-budget-plan-must-pin plan)
                            (causal-expert-budget-plan-causal-active plan)))
              (ev   (causal-expert-budget-plan-safe-evict plan)))
          (for-each (lambda (x) (check (not (member x prot)) => #t)) ev))
        ;; Protected mask packs {0, 1, 2, 3} in word 0 and {65} in word 1
        (let ((m8 (causal-expert-budget-plan-mask-u64-8 plan)))
          (check (u64vector-ref m8 0) => #b1111)
          (check (u64vector-ref m8 1) => (arithmetic-shift 1 1))))
      ;; Custom capability registration and clean unregistration
      (register-causal-expert-analyzer!
        (lambda (_all _fl _pn _ed _ac _rt _ht)
          (values '(10) '(0) '(10) '(99))))
      (let ((p2 (ascent-govern-decode-experts '(0 10 99) '(0) '() '() '(10) '() '() 2)))
        (check (causal-expert-budget-plan-causal-active p2) => '(10))
        (check (causal-expert-budget-plan-safe-evict p2) => '(99)))
      (register-causal-expert-analyzer! #f))))
