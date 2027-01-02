;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for `compiler/stratum-graph-kv/core.ss`.

(import :std/test
        :tao3k/kontinuum/compiler/stratum-graph-kv/core)

(export stratum-graph-kv-core-pure-pbt-test)

;; Node tuple: #(id stratum epoch hash suffix? parents deps supersedes)
(def (mk-node id st ep h suf? ps ds sup)
  (vector id st ep h suf? ps ds sup))

(def (nd-id n)      (vector-ref n 0))
(def (nd-st n)      (vector-ref n 1))
(def (nd-ep n)      (vector-ref n 2))
(def (nd-h n)       (vector-ref n 3))
(def (nd-suf? n)    (vector-ref n 4))
(def (nd-ps n)      (vector-ref n 5))
(def (nd-ds n)      (vector-ref n 6))
(def (nd-sup n)     (vector-ref n 7))
(def (nd-rebuild n ps ds sup)
  (mk-node (nd-id n) (nd-st n) (nd-ep n) (nd-h n) (nd-suf? n) ps ds sup))

(def (assert-sort-sane!)
  (unless (equal? (c4-stable-sort '(2 1) fx<) '(1 2))
    (error "c4-stable-sort broken on n>1")))

(def stratum-graph-kv-core-pure-pbt-test
  (test-suite "stratum-graph-kv-core-pure-pbt"

    (test-case "stable-sort, canonical formatting, escaping, hashing, and wire projections"
      (assert-sort-sane!)
      (check (c4-stable-sort '((2 . a) (1 . b) (2 . c) (1 . d))
                             (lambda (x y) (fx< (car x) (car y))))
             => '((1 . b) (1 . d) (2 . a) (2 . c)))
      (check (c4-stable-sort '() fx<) => '())
      (check (c4-stable-sort '(1) fx<) => '(1))
      ;; Canonical string & escaping
      (check (c4-id->canonical-str "abc") => "abc")
      (check (c4-id->canonical-str 'sym) => "sym")
      (check (c4-id->canonical-str 42) => "42")
      (check (c4-id->canonical-str #t) => "true")
      (check (c4-id->canonical-str #f) => "false")
      (check (c4-id->canonical-str '(1 2)) => "(1 2)")
      (check (c4-escape-str "a\\b\"c\nd\re\tf") => "a\\\\b\\\"c\\nd\\re\\tf")
      ;; Alist check
      (check (c4-alist-like? '()) => #f)
      (check (c4-alist-like? '((b . 2) ("a" . 1))) => #t)
      (check (c4-alist-like? '((1 . 2))) => #f)
      (check (c4-alist-like? '((a . 1) . tail)) => #f)
      ;; Canonical sexpr, sorted JSON, compact wire rendering
      (let ((ht (make-hash-table)))
        (hash-put! ht 'z #t)
        (hash-put! ht 'a '(1 "x"))
        (check (c4-sexpr->canonical-string ht) => "(map (a (1 \"x\")) (z #t))")
        (check (c4-sexpr->canonical-string '(kv (b . 2) (a . #f))) => "(kv (a #f) (b 2))")
        (check (c4-sexpr->canonical-string '(1 . 2)) => "(1 . 2)")
        (check (c4-sexpr->canonical-string (void)) => "()")
        (check (c4-render-node-wire-fields 'n1 3 'n0 ht 'compact-canonical)
               => "[n1@v3 overrides n0] a=1, x; z=true\n")
        (check (c4-render-node-wire-fields 'n1 3 'n0 '(kv (b . 2) (a . ())) "sorted-json")
               => "{\"id\":\"n1\",\"v\":3,\"overrides\":\"n0\",\"data\":{\"a\":[],\"b\":2}}\n")
        (check (c4-render-node-wire-fields 'n1 3 #f ht 'canonical-sexpr)
               => "(node n1 :v 3 (map (a (1 \"x\")) (z #t)))\n")
        (check-exception (c4-render-node-wire-fields 'n1 1 #f ht 'bad-format) true))
      ;; FNV-1a deterministic 63-bit positive hash
      (let ((h0 (c4-fnv1a-64-string ""))
            (h1 (c4-fnv1a-64-string "alpha"))
            (h2 (c4-fnv1a-64-string "beta")))
        (check h0 => 1469598103934665603)
        (check (and (> h1 0) (not (= h1 h2)) (= h1 (c4-fnv1a-64-string "alpha"))) => #t)))

    (test-case "c4-linearize-node-table: stratum/epoch/hash/id tie-breaking, spine suffix, cycle & unknown"
      (assert-sort-sane!)
      (let ((tbl (make-hash-table)))
        (hash-put! tbl 's0 (mk-node 's0 0 1 10 #t '() '() #f))
        (hash-put! tbl 'm-lo-st (mk-node 'm-lo-st 2 9 99 #f '(s0) '() #f))
        (hash-put! tbl 'm-hi-st (mk-node 'm-hi-st 3 1 10 #f '(s0) '() #f))
        (hash-put! tbl 'm-ep2   (mk-node 'm-ep2   3 2 10 #f '(s0) '() #f))
        (hash-put! tbl 'm-h99   (mk-node 'm-h99   3 2 99 #f '(s0) '() #f))
        (hash-put! tbl 'm-z     (mk-node 'm-z     3 2 99 #f '(s0) '() #f))
        (hash-put! tbl 'root    (mk-node 'root    4 1 1  #f '(s0 m-lo-st m-hi-st m-ep2 m-h99 m-z) '() #f))
        (let ((pl (c4-linearize-node-table tbl 'root nd-id nd-st nd-ep nd-h nd-suf? nd-ps)))
          ;; Spine s0 must remain strictly at the tail; mixins ordered by (stratum, epoch, hash, id) desc
          (check pl => '(root m-z m-h99 m-ep2 m-hi-st m-lo-st s0)))
        ;; Unknown node fails closed
        (check-exception
          (c4-linearize-node-table tbl 'missing nd-id nd-st nd-ep nd-h nd-suf? nd-ps)
          true)
        ;; Cycle fails closed
        (let ((ctbl (make-hash-table)))
          (hash-put! ctbl 'a (mk-node 'a 2 1 1 #f '(b) '() #f))
          (hash-put! ctbl 'b (mk-node 'b 2 1 2 #f '(a) '() #f))
          (check-exception
            (c4-linearize-node-table ctbl 'a nd-id nd-st nd-ep nd-h nd-suf? nd-ps)
            true))))

    (test-case "transitive invalidation and Tier-2 PIC eligibility gate"
      (assert-sort-sane!)
      (let ((tbl (make-hash-table)))
        (hash-put! tbl 's0   (mk-node 's0   0 1 1 #t '() '() #f))
        (hash-put! tbl 'n1   (mk-node 'n1   2 1 2 #f '(s0) '() #f))
        (hash-put! tbl 'n2   (mk-node 'n2   3 1 3 #f '(s0) '(n1) #f))
        (hash-put! tbl 'n3   (mk-node 'n3   3 2 4 #f '(s0) '() 'n2))
        (hash-put! tbl 'orth (mk-node 'orth 3 1 5 #f '(s0) '() #f))
        (hash-put! tbl 'low  (mk-node 'low  2 1 6 #f '(s0) '() #f))
        (check (c4-transitive-invalidated-ids tbl '(n1) nd-ds nd-sup)
               => '(n1 n2 n3))
        ;; Only orth is stratum>=3, non-spine, zero deps, zero supersedes, not depended-on
        (check (c4-pic-eligible-ids tbl '(s0 n1 n2 n3 orth low) nd-st nd-suf? nd-ds nd-sup)
               => '(orth))))

    (test-case "epoch rebase multi-hop transitive parent lifting and tail compaction spine protection"
      (assert-sort-sane!)
      ;; No supersedes -> no-op
      (let ((tbl0 (make-hash-table)))
        (hash-put! tbl0 's0 (mk-node 's0 0 1 1 #t '() '() #f))
        (let-values (((r0 did0?) (c4-epoch-rebase-node-table tbl0 '(s0) nd-ps nd-ds nd-sup nd-rebuild)))
          (check did0? => #f)
          (check (eq? r0 tbl0) => #t)))
      ;; 2-hop supersession chain: head -> v2 -> v1 -> s0 MUST transitively lift s0!
      (let ((tbl (make-hash-table)))
        (hash-put! tbl 's0   (mk-node 's0   0 1 10 #t '() '() #f))
        (hash-put! tbl 'v1   (mk-node 'v1   2 1 20 #f '(s0) '() #f))
        (hash-put! tbl 'v2   (mk-node 'v2   2 2 30 #f '(v1) '(v1) 'v1))
        (hash-put! tbl 'head (mk-node 'head 2 3 40 #f '(v2 s0) '(v2) 'v2))
        (let-values (((rew did?)
                      (c4-epoch-rebase-node-table tbl '(s0 v1 v2 head) nd-ps nd-ds nd-sup nd-rebuild)))
          (check did? => #t)
          (check (hash-get rew 'v1) => #f)
          (check (hash-get rew 'v2) => #f)
          (check (nd-ps (hash-get rew 'head)) => '(s0))
          (check (nd-ds (hash-get rew 'head)) => '())
          (check (nd-sup (hash-get rew 'head)) => #f)
          (check (c4-linearize-node-table rew 'head nd-id nd-st nd-ep nd-h nd-suf? nd-ps)
                 => '(head s0))))
      ;; Tail compaction protects Stratum-0/1 Spine fail-closed & evicts unreachable/dropped tail nodes
      (let ((tbl (make-hash-table)))
        (hash-put! tbl 's0    (mk-node 's0    0 1 1 #t '() '() #f))
        (hash-put! tbl 's1    (mk-node 's1    1 1 2 #f '(s0) '() #f))
        (hash-put! tbl 'live  (mk-node 'live  2 1 3 #f '(s1) '() #f))
        (hash-put! tbl 'drop  (mk-node 'drop  2 1 4 #f '(s1) '() #f))
        (hash-put! tbl 'dead  (mk-node 'dead  3 1 5 #f '(s1) '() #f))
        (check-exception (c4-compact-tail-node-table tbl '(s0 s1 live) '(s0) nd-st nd-suf?) true)
        (check-exception (c4-compact-tail-node-table tbl '(s0 s1 live) '(s1) nd-st nd-suf?) true)
        (let-values (((comp dropped)
                      (c4-compact-tail-node-table tbl '(live drop) '(drop) nd-st nd-suf?)))
          (check dropped => 2)
          (check (not (not (hash-get comp 's0))) => #t)
          (check (not (not (hash-get comp 's1))) => #t)
          (check (not (not (hash-get comp 'live))) => #t)
          (check (hash-get comp 'drop) => #f)
          (check (hash-get comp 'dead) => #f))))))
