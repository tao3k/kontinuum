;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Oracle for `compiler/stratum-graph-kv/context-algebra-ir.ss`
;;; (RFC-0006 Constitutional Laws 5 & 6 — C4 Context Algebra IR & Causal Diff).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir)

(export context-algebra-ir-pure-pbt-test)

(def (%raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def context-algebra-ir-pure-pbt-test
  (test-suite "context-algebra-ir-pure-pbt"

    (test-case "bitemporal-intervals-and-atom-validation"
      (let ((open-iv (make-open-bitemporal-interval 10 20))
            (closed-iv (make-bitemporal-interval 10 30 20 40)))
        (check (bitemporal-interval-valid? open-iv) => #t)
        (check (bitemporal-interval-valid? closed-iv) => #t)
        (check (bitemporal-interval-valid? (make-bitemporal-interval -1 10 0 10)) => #f)
        (check (bitemporal-interval-valid? (make-bitemporal-interval 0 10 -1 10)) => #f)
        (check (bitemporal-interval-valid? (make-bitemporal-interval 10 5 0 10)) => #f)
        (check (bitemporal-interval-valid? (make-bitemporal-interval 0 10 10 5)) => #f)
        (check (bitemporal-interval-active-at? open-iv 10 20) => #t)
        (check (bitemporal-interval-active-at? open-iv 999 999) => #t)
        (check (bitemporal-interval-active-at? open-iv 9 20) => #f)
        (check (bitemporal-interval-active-at? open-iv 10 19) => #f)
        (check (bitemporal-interval-active-at? closed-iv 30 40) => #t)
        (check (bitemporal-interval-active-at? closed-iv 31 40) => #f)
        (check (bitemporal-interval-active-at? closed-iv 30 41) => #f))
      ;; Canonical digest determinism & sensitivity
      (let ((d1 (context-ir-atom-canonical-digest "a1" 0 16 "hello"))
            (d2 (context-ir-atom-canonical-digest "a1" 0 16 "hello"))
            (d3 (context-ir-atom-canonical-digest "a1" 1 16 "hello")))
        (check d1 => d2)
        (check (not (string=? d1 d3)) => #t))
      ;; Atom creation: explicit digest, deduped parents/read/write, and fail-closed errors
      (let ((a (create-context-ir-atom "x" 1 32
                 parents: '("p2" "p1" "p2")
                 content-digest: "deadbeef"
                 read-set: '("k2" "k1" "k1")
                 write-set: '("w2" "w1" "w2")
                 contract-handle: 'schema)))
        (check (context-ir-atom-content-digest a) => "deadbeef")
        (check (context-ir-atom-parents a) => '("p1" "p2"))
        (check (context-ir-atom-read-set a) => '("k1" "k2"))
        (check (context-ir-atom-write-set a) => '("w1" "w2"))
        (check (context-ir-atom-contract-handle a) => 'schema))
      (check (%raises? (lambda () (create-context-ir-atom "bad" -1 10))) => #t)
      (check (%raises? (lambda () (create-context-ir-atom "bad" 3 10))) => #t)
      (check (%raises? (lambda () (create-context-ir-atom "bad" 0 -1))) => #t)
      (check (%raises? (lambda ()
                         (create-context-ir-atom "bad" 0 10
                           bitemporal: (make-bitemporal-interval 10 5 0 1))))
             => #t))

    (test-case "dag-build-commutative-isomorphism-linearize-and-rejections"
      (let* ((a0 (create-context-ir-atom "sys" +context-stratum-anchor+ 64
                   payload: "system-contract" content-digest: "0001"))
             (m1 (create-context-ir-atom "doc-z" +context-stratum-mutable+ 40
                   parents: '("sys") content-digest: "aaaa" orthogonal?: #t))
             (m2 (create-context-ir-atom "doc-a" +context-stratum-mutable+ 30
                   parents: '("sys") content-digest: "1111" orthogonal?: #t))
             (m3 (create-context-ir-atom "seq-m" +context-stratum-mutable+ 20
                   parents: '("sys") content-digest: "5555" orthogonal?: #f))
             (e1 (create-context-ir-atom "scratch" +context-stratum-ephemeral+ 12
                   parents: '("doc-a" "doc-z") content-digest: "ffff" orthogonal?: #f))
             (g1 (build-context-ir-graph (list e1 m1 a0 m3 m2) epoch: 3))
             (g2 (build-context-ir-graph (list m2 m3 a0 m1 e1) epoch: 3))
             (lin (context-ir-linearize g1)))
        ;; Mode 2: Reordered orthogonal siblings produce IDENTICAL order & root digest!
        (check (context-ir-graph-ordered-ids g1) => (context-ir-graph-ordered-ids g2))
        (check (context-ir-graph-root-digest g1) => (context-ir-graph-root-digest g2))
        ;; Stratum-0 first; orthogonal S1 ordered by content-digest ("1111" < "aaaa")
        (check (car (context-ir-graph-ordered-ids g1)) => "sys")
        (check (context-ir-linearized-anchor-ids lin) => '("sys"))
        (check (context-ir-linearized-ephemeral-ids lin) => '("scratch"))
        (check (context-ir-linearized-anchor-len lin) => 64)
        (check (context-ir-linearized-total-tokens lin) => 166)
        ;; Theorem ICS-5 Star-Causal canonical origin pinning:
        ;; Orthogonal S1 atoms start at |Anchor| = 64; non-orthogonal S1 starts at 64, S2 at 84!
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "sys") => 0)
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "doc-a") => 64)
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "doc-z") => 64)
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "seq-m") => 64)
        (check (hash-get (context-ir-linearized-star-causal-starts lin) "scratch") => 84)
        (check (context-ir-linearized-max-star-pos lin) => 104)
        ;; Canonical wire JSON projection
        (let ((wire (context-ir-graph->canonical-wire g1)))
          (check (string? wire) => #t)
          (check (fx> (string-length wire) 40) => #t)
          (check (equal? wire (context-ir-graph->canonical-wire g2)) => #t)))
      ;; Fail-closed graph errors: non-atom, duplicate ID, missing parent, stratum inversion, cycle
      (let ((a0 (create-context-ir-atom "a0" 0 10))
            (s1 (create-context-ir-atom "s1" 1 10)))
        (check (%raises? (lambda () (build-context-ir-graph '("not-an-atom")))) => #t)
        (check (%raises? (lambda () (build-context-ir-graph (list a0 a0)))) => #t)
        (check (%raises? (lambda ()
                           (build-context-ir-graph
                             (list (create-context-ir-atom "orphan" 1 10 parents: '("missing"))))))
               => #t)
        (check (%raises? (lambda ()
                           (build-context-ir-graph
                             (list s1 (create-context-ir-atom "bad-anchor" 0 10 parents: '("s1"))))))
               => #t)
        (check (%raises? (lambda ()
                           (build-context-ir-graph
                             (list (create-context-ir-atom "c1" 1 10 parents: '("c2"))
                                   (create-context-ir-atom "c2" 1 10 parents: '("c1"))))))
               => #t)))

    (test-case "causal-diff-blast-radius-rw-propagation-and-anchor-invalidation"
      (let* ((a0  (create-context-ir-atom "a0" 0 50 payload: "anchor"))
             (o1  (create-context-ir-atom "o1" 1 40 parents: '("a0") payload: "v1" write-set: '("file-x")))
             (o2  (create-context-ir-atom "o2" 1 30 parents: '("a0") payload: "untouched"))
             (rw1 (create-context-ir-atom "rw1" 1 25 parents: '("a0") payload: "reader1"
                    read-set: '("file-x") write-set: '("derived-y")))
             (rw2 (create-context-ir-atom "rw2" 2 15 parents: '("a0") payload: "reader2"
                    read-set: '("derived-y")))
             (ch1 (create-context-ir-atom "ch1" 2 10 parents: '("o1") payload: "child"))
             (g-old (build-context-ir-graph (list a0 o1 o2 rw1 rw2 ch1)))
             (o1-v2 (create-context-ir-atom "o1" 1 40 parents: '("a0") payload: "v2" write-set: '("file-x")))
             (g-new (build-context-ir-graph (list a0 o1-v2 o2 rw1 rw2 ch1)))
             (d-same (context-ir-causal-diff g-old g-old))
             (d-mut  (context-ir-causal-diff g-old g-new)))
        ;; Identical graph: 0 blast tokens
        (check (context-ir-diff-report-anchor-intact? d-same) => #t)
        (check (context-ir-diff-report-affected-ids d-same) => '())
        (check (context-ir-diff-report-blast-tokens d-same) => 0)
        (check (context-ir-diff-report-preserved-tokens d-same) => 170)
        ;; Mutated o1: a0 and o2 preserved (80 tokens); o1, ch1, rw1, rw2 retracted (90 tokens)
        (check (context-ir-diff-report-anchor-intact? d-mut) => #t)
        (check (context-ir-diff-report-unaffected-ids d-mut) => '("a0" "o2"))
        (check (context-ir-diff-report-preserved-tokens d-mut) => 80)
        (check (context-ir-diff-report-blast-tokens d-mut) => 90)
        (check (context-ir-diff-report-total-tokens d-mut) => 170)
        ;; Anchor mutation fails closed (entire graph retracted)
        (let* ((a0-v2 (create-context-ir-atom "a0" 0 50 payload: "anchor-v2"))
               (g-anc (build-context-ir-graph (list a0-v2 o1 o2)))
               (d-anc (context-ir-causal-diff g-old g-anc)))
          (check (context-ir-diff-report-anchor-intact? d-anc) => #f)
          (check (context-ir-diff-report-preserved-tokens d-anc) => 0))
        ;; Anchor removal also fails closed
        (let* ((g-noanc (build-context-ir-graph (list (create-context-ir-atom "o2" 1 30 payload: "untouched"))))
               (d-rem (context-ir-causal-diff g-old g-noanc)))
          (check (context-ir-diff-report-anchor-intact? d-rem) => #f)
          (check (context-ir-diff-report-preserved-tokens d-rem) => 0)))
      ;; Library POO contract metadata
      (check (.@ ContextC4AlgebraLibrary. zero-hardcoding?) => #t)
      (check (.@ ContextC4AlgebraLibrary. gpu-agnostic?) => #t)
      (check (.@ ContextC4AlgebraLibrary. stratum-count) => 3)
      (check (.@ ContextC4AlgebraLibrary. agent-leak-count) => 0))))
