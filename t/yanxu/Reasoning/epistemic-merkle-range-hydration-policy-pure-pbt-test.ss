;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure branch-complete PBT for Constitutional Law 30 Merkle-Authenticated
;;; Byte-Range Cold Hydration & Direct Structured Focal-Cut Closure Policy
;;; (`reasoning/temporal-causality/epistemic-merkle-range-hydration-policy.ss`).

(import :std/test
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-merkle-range-hydration-policy)

(export epistemic-merkle-range-hydration-policy-pure-pbt-test)

(def epistemic-merkle-range-hydration-policy-pure-pbt-test
  (test-suite "Epistemic Merkle Range Hydration Policy Pure PBT"

    (test-case "KONTMRK1 binary tree geometry, auth path steps, and IO upper bound"
      (check (merkle-tree-leaf-cap 0) => 1)
      (check (merkle-tree-leaf-cap 1) => 1)
      (check (merkle-tree-leaf-cap 2) => 2)
      (check (merkle-tree-leaf-cap 3) => 4)
      (check (merkle-tree-leaf-cap 5) => 8)
      (check (merkle-tree-leaf-cap 8) => 8)
      (check (merkle-tree-leaf-cap 9) => 16)
      (check (merkle-tree-depth 8) => 3)
      (check (merkle-tree-depth 2) => 1)
      (check (merkle-tree-depth 1) => 0)
      (check (u8vector-ref +KONTMRK-PAD-LEAF-PREIMAGE+ 0) => +KONTMRK-LEAF-DOMAIN-TAG+)
      (check (u8vector-ref +KONTMRK-PAD-LEAF-PREIMAGE+ 1) => (char->integer #\K))
      (check (merkle-tree-total-nodes 1) => 1)
      (check (merkle-tree-total-nodes 4) => 7)
      (check (merkle-tree-file-bytes 4) => (+ +KONTMRK-HEADER-BYTES+ (* 7 +KONTMRK-DIGEST-BYTES+)))
      (check (merkle-tree-node-byte-offset 1) => +KONTMRK-HEADER-BYTES+)
      (check (merkle-tree-node-byte-offset 5) => (+ +KONTMRK-HEADER-BYTES+ (* 4 +KONTMRK-DIGEST-BYTES+)))
      ;; Auth path steps: leaf 0 in cap=4 -> cur=4 (even->sib 5 right=#t), cur=2 (even->sib 3 right=#t)
      (check (merkle-auth-path-steps 0 4) => '((5 . #t) (3 . #t)))
      ;; Leaf 3 in cap=4 -> cur=7 (odd->sib 6 right=#f), cur=3 (odd->sib 2 right=#f)
      (check (merkle-auth-path-steps 3 4) => '((6 . #f) (2 . #f)))
      ;; Single leaf cap=1 -> empty auth path
      (check (merkle-auth-path-steps 0 1) => '())
      ;; Exact algebraic IO upper bound (MK-1b): 24 + 4*(8+1800) + 56 + 4*32*13 = 8976
      (check (merkle-range-io-upper-bound 4 1800 13) => 8976))

    (test-case "Domain-separated preimages and fail-closed KONTMRK1 header codec"
      (let* ((sl  (u8vector 10 20 30))
             (lp  (merkle-leaf-preimage-u8 5 1024 3 sl))
             (l32 (make-u8vector 32 #x11))
             (r32 (make-u8vector 32 #x22))
             (ip  (merkle-internal-preimage-u8 l32 r32))
             (hdr (merkle-header-encode-u8 5 8 3 l32))
             (dec (merkle-header-decode hdr)))
        (check (u8vector-ref lp 0) => +KONTMRK-LEAF-DOMAIN-TAG+)
        (check (u8vector-length lp) => 16)
        (check (u8vector-ref lp 1) => 5)
        (check (u8vector-ref lp 13) => 10)
        (check (u8vector-ref ip 0) => +KONTMRK-INTERNAL-DOMAIN-TAG+)
        (check (u8vector-length ip) => 65)
        (check (u8vector-ref ip 1) => #x11)
        (check (u8vector-ref ip 33) => #x22)
        (check (merkle-header-info? dec) => #t)
        (check (merkle-header-info-version dec) => +KONTMRK-VERSION+)
        (check (merkle-header-info-vertex-count dec) => 5)
        (check (merkle-header-info-leaf-cap dec) => 8)
        (check (merkle-header-info-depth dec) => 3)
        (check (u8vector-ref (merkle-header-info-root-u8 dec) 0) => #x11)
        ;; Fail-closed header decode rejections
        (check (merkle-header-decode (make-u8vector 10 0)) => #f)
        (let ((bad-magic (u8vector-copy hdr)))
          (u8vector-set! bad-magic 0 88)
          (check (merkle-header-decode bad-magic) => #f))
        (let ((bad-ver (u8vector-copy hdr)))
          (u8vector-set! bad-ver 8 99)
          (check (merkle-header-decode bad-ver) => #f))
        (let ((bad-cap (u8vector-copy hdr)))
          (u8vector-set! bad-cap 16 16)
          (check (merkle-header-decode bad-cap) => #f))
        (let ((bad-depth (u8vector-copy hdr)))
          (u8vector-set! bad-depth 20 9)
          (check (merkle-header-decode bad-depth) => #f))))

    (test-case "MerkleColdRangePolicy. covers admitted verdict and all 6 Law 30 rejection gates"
      (let ((v-ok  (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 4000 1000 100000 4 0 0 0))
            (v-z   (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 0 0 0 0 0 0 0))
            (v-anc (merkle-range-evaluate-hydration MerkleColdRangePolicy. #f #t 0 4000 1000 100000 0 0 0 0))
            (v-prf (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #f 0 4000 1000 100000 0 0 0 0))
            (v-ful (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 1 4000 1000 100000 4 0 0 0))
            (v-def (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 4000 1000 100000 4 512 0 0))
            (v-rep (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 4000 1000 100000 4 0 1 0))
            (v-lek (merkle-range-evaluate-hydration MerkleColdRangePolicy. #t #t 0 4000 1000 100000 4 0 0 1)))
        (check (merkle-range-hydration-verdict-admitted? v-ok) => #t)
        (check (merkle-range-hydration-verdict-reason v-ok) => 'merkle-range-direct-admitted)
        (check (> (merkle-range-hydration-verdict-cold-io-skip-pct v-ok) 94.0) => #t)
        (check (>= (length (merkle-range-hydration-verdict-traced-policy-slots v-ok)) 6) => #t)
        (check (merkle-range-hydration-verdict-admitted? v-z) => #t)
        (check (merkle-range-hydration-verdict-cold-io-skip-pct v-z) => 0.0)
        (check (merkle-range-hydration-verdict-admitted? v-anc) => #f)
        (check (merkle-range-hydration-verdict-reason v-anc) => 'merkle-anchor-unverified)
        (check (merkle-range-hydration-verdict-reason v-prf) => 'merkle-proof-mismatch)
        (check (merkle-range-hydration-verdict-reason v-ful) => 'full-cold-file-read-violation)
        (check (merkle-range-hydration-verdict-reason v-def) => 'defeated-zombie-range-read-violation)
        (check (merkle-range-hydration-verdict-reason v-rep) => 'eager-org-reparse-violation)
        (check (merkle-range-hydration-verdict-reason v-lek) => 'block-device-handle-leak-violation)))

    (test-case "direct-cut-strip-emmu-meta-lines & direct-cut-build-epistemic-org-graph cover all projection paths"
      (check (direct-cut-strip-emmu-meta-lines "") => "")
      (check (direct-cut-strip-emmu-meta-lines "* Plain Title\nBody line") => "* Plain Title\nBody line")
      (check (direct-cut-strip-emmu-meta-lines
               "* Fact\n  :EMUU_META_FACT_ID: f1\nVerbatim body\n:emuu_meta_tail: x")
             => "* Fact\nVerbatim body")
      (let* ((c1 (make-micro-graphar-cold-cell "e1" "f1" "dom-a" "dig1"
                   "** Alpha Heading\n:EMUU_META_GEN: 1\nBody A"))
             (c2 (make-micro-graphar-cold-cell "e2" "f2" "" "dig2"
                   "No headline body B"))
             (c3 (make-micro-graphar-cold-cell "e3" "f3" "dom-a" "dig3"
                   "* Defeated Heading\nBody C"))
             (c4 (make-micro-graphar-cold-cell "e4" "f4" "dom-a" "dig4"
                   "***\nEmpty star line"))
             (mht (make-hash-table))
             (e-ok  (make-micro-graphar-edge-record "e1" "e2" "f1" "r1" 1 3 "prov" 'complete 'committed 'supports "dom-a" 0 99 1))
             (e-def (make-micro-graphar-edge-record "e2" "e3" "f2" "r2" 2 2 "prov" 'complete 'defeated 'revises "dom-a" 0 99 2))
             (e-ext (make-micro-graphar-edge-record "e1" "outside" "f3" "r3" 3 1 "prov" 'complete 'committed 'cites "dom-a" 0 99 3)))
        (hash-put! mht "e1" (make-merkle-cut-node-meta "e1" 2 2 3 10 20 5 +GRAPHAR-FLAG-COMMITTED+ "dom-a" 7))
        (hash-put! mht "e3" (make-merkle-cut-node-meta "e3" 1 1 1 10 20 5 +GRAPHAR-FLAG-DEFEATED+ "dom-a" 8))
        (hash-put! mht "e4" (make-merkle-cut-node-meta "e4" 1 1 0 10 20 5 +GRAPHAR-FLAG-COMMITTED+ "dom-a" 9))
        (let-values (((g raw-ht)
                      (direct-cut-build-epistemic-org-graph
                        DirectStructuredCutPolicy.
                        (list (cons "e1" c1) (cons "e2" c2) (cons "e3" c3) (cons "e4" c4))
                        mht
                        (list e-ok e-def e-ext 'not-an-edge)
                        "fallback-dom")))
          (check (length (epistemic-org-graph-nodes g)) => 4)
          (check (length (epistemic-org-graph-edges g)) => 2)
          (check (hash-ref raw-ht "e1") => "** Alpha Heading\nBody A")
          (let ((n1 (hash-ref (epistemic-org-graph-nodes-by-id g) "e1"))
                (n2 (hash-ref (epistemic-org-graph-nodes-by-id g) "e2"))
                (n3 (hash-ref (epistemic-org-graph-nodes-by-id g) "e3"))
                (n4 (hash-ref (epistemic-org-graph-nodes-by-id g) "e4")))
            (check (epistemic-org-node-title n1) => "Alpha Heading")
            (check (epistemic-org-node-title n2) => "Sediment Fact e2")
            (check (epistemic-org-node-l1-bytes n2) => (u8vector-length (string->bytes "No headline body B")))
            (check (epistemic-org-node-tenant n2) => "fallback-dom")
            (check (epistemic-org-node-epistemic-mode n3) => +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)
            (check (epistemic-org-node-title n4) => "Sediment Fact e4")))
        ;; Non-stripping custom policy keeps :EMUU_META_* verbatim
        (.def (KeepMetaCutPolicy. @ DirectStructuredCutPolicy.)
          strip-emmu-meta-from-raw-text?: #f)
        (let-values (((_g2 raw2)
                      (direct-cut-build-epistemic-org-graph
                        KeepMetaCutPolicy. (list (cons "e1" c1)) mht '() "dom-a")))
          (check (hash-ref raw2 "e1") => "** Alpha Heading\n:EMUU_META_GEN: 1\nBody A"))))))
