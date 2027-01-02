;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Property-Based Tests for Tree-Masked `M-Cone` Winning-Branch Direct
;;; Promotion Plan Preparation & Multi-Wave Chunked Hybrid-GDN Forest
;;; Partitioning (`models/mtl-graph/mcone-tree-promotion.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/edvm/relational-motif-solver
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/models/mtl-graph/whitebox-repulsion-session
        :tao3k/kontinuum/models/mtl-graph/mcone-tree-promotion)

(export mcone-tree-promotion-pbt-test)

(def (%read-u32-le (u : :u8vector) (off : :fixnum)) => :fixnum
  (bitwise-ior
    (u8vector-ref u off)
    (arithmetic-shift (u8vector-ref u (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref u (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref u (fx+ off 3)) 24)))

(def mcone-tree-promotion-pbt-test
  (test-suite "mcone-tree-promotion-pbt-test"

    (test-case "wide 6-branch Hybrid-GDN forest partitions into 2 disjoint <=8-node chunks with zero dropped branches"
      (let ((brs '((10 11) (20 21) (30 31) (40 41) (50 51) (60 61))))
        (let-values (((ok? chunks tot-br) (mtl-graph-partition-mcone-forest brs #t)))
          (check ok? => #t)
          (check tot-br => 12)
          (check (length chunks) => 2)
          (check (car (list-ref chunks 0)) => '(0 1 2))
          (check (caddr (list-ref chunks 0)) => 7)
          (check (car (list-ref chunks 1)) => '(3 4 5))
          (check (caddr (list-ref chunks 1)) => 7)
          (for-each (lambda (ch) (check (fx<= (caddr ch) 8) => #t)) chunks))))

    (test-case "pure-attention cap packs 6x2 branches into 1 chunk (13 <= 16)"
      (let ((brs '((10 11) (20 21) (30 31) (40 41) (50 51) (60 61))))
        (let-values (((ok? chunks tot-br) (mtl-graph-partition-mcone-forest brs #f)))
          (check ok? => #t)
          (check tot-br => 12)
          (check (length chunks) => 1)
          (check (caddr (car chunks)) => 13))))

    (test-case "mixed-length Hybrid-GDN forest handles singleton remainder without dropping branches"
      (let ((brs '((1 2 3 4) (5 6 7 8) (9 10 11))))
        (let-values (((ok? chunks tot-br) (mtl-graph-partition-mcone-forest brs #t)))
          (check ok? => #t)
          (check tot-br => 11)
          (check (length chunks) => 2)
          (check (car (list-ref chunks 0)) => '(0))
          (check (caddr (list-ref chunks 0)) => 5)
          (check (car (list-ref chunks 1)) => '(1 2))
          (check (caddr (list-ref chunks 1)) => 8))))

    (test-case "forest partitioner fails closed on <2 branches, empty branch, or single branch exceeding cap-1"
      (let-values (((ok1 _c1 _t1) (mtl-graph-partition-mcone-forest '((10 11)) #t)))
        (check ok1 => #f))
      (let-values (((ok2 _c2 _t2) (mtl-graph-partition-mcone-forest '((10 11) ()) #t)))
        (check ok2 => #f))
      (let-values (((ok3 _c3 _t3) (mtl-graph-partition-mcone-forest '((1 2 3 4 5 6 7 8) (9 10)) #t)))
        (check ok3 => #f)))

    (test-case "promotion plan packs strictly monotonic acc_nodes and exact POD wire fields for contiguous & non-contiguous branches"
      (let-values (((ok? st tot b-idx xb)
                    (mtl-graph-build-mcone-tree-plan
                      100 '((201 202) (301 302) (401 402)) 43 512 #t)))
        (check ok? => #t)
        (check tot => 7)
        (check xb => 0)
        ;; Contiguous Branch 0: acc = [0, 1, 2], needs-compact? = #f
        (let-values (((p0? n0 nc0 leaf0 path0)
                      (mtl-graph-prepare-mcone-promotion-plan! st b-idx 0 43)))
          (check p0? => #t)
          (check n0 => 3)
          (check nc0 => #f)
          (check leaf0 => 2)
          (check path0 => '(0 1 2))
          (let ((pu (emmu-kv-tree-state-plan-u8 st)))
            (check (%read-u32-le pu +emmu-kv-off-is-tree+) => 1)
            (check (%read-u32-le pu +emmu-kv-off-n-acc+) => 3)
            (check (%read-u32-le pu +emmu-kv-off-spine-pos0+) => 43)
            (check (%read-u32-le pu +emmu-kv-off-acc+) => 0)
            (check (%read-u32-le pu (fx+ +emmu-kv-off-acc+ 4)) => 1)
            (check (%read-u32-le pu (fx+ +emmu-kv-off-acc+ 8)) => 2)))
        ;; Non-contiguous Branch 2: acc = [0, 5, 6], needs-compact? = #t, acc[i] >= i
        (let-values (((p2? n2 nc2 leaf2 path2)
                      (mtl-graph-prepare-mcone-promotion-plan! st b-idx 2 43)))
          (check p2? => #t)
          (check n2 => 3)
          (check nc2 => #t)
          (check leaf2 => 6)
          (check path2 => '(0 5 6))
          (let ((pu (emmu-kv-tree-state-plan-u8 st)))
            (check (%read-u32-le pu +emmu-kv-off-n-acc+) => 3)
            (check (%read-u32-le pu +emmu-kv-off-acc+) => 0)
            (check (%read-u32-le pu (fx+ +emmu-kv-off-acc+ 4)) => 5)
            (check (%read-u32-le pu (fx+ +emmu-kv-off-acc+ 8)) => 6)))
        ;; Out-of-range branch index fails closed
        (let-values (((pb? _nb _ncb _lb _pb)
                      (mtl-graph-prepare-mcone-promotion-plan! st b-idx 3 43)))
          (check pb? => #f))))

    (test-case "Lean 4 FormalProofKernelCap FFI certifies valid promotion & relational DAG and rejects broken obligations"
      (dock-formal-proof-kernel-capability!)
      ;; All 8 promotion obligations satisfied -> cert = 255 (#xFF) + non-empty Lean digest
      (let-values (((ok? cm dig)
                    (mtl-graph-certify-mcone-promotion #t 0 #t #t #t #t 2 #t 0 43 3 46)))
        (check ok? => #t)
        (check cm => +mcone-promotion-full-cert-mask+)
        (check (fx> (string-length dig) 0) => #t))
      ;; Missing GDN replay on recurrent model -> fail-closed cert = 0
      (let-values (((bad1? cm1 _d1)
                    (mtl-graph-certify-mcone-promotion #t 0 #t #t #t #t 2 #f 0 43 3 46)))
        (check bad1? => #f)
        (check cm1 => 0))
      ;; Stale ro-mode != 0 after promote -> fail-closed cert = 0
      (let-values (((bad2? cm2 _d2)
                    (mtl-graph-certify-mcone-promotion #t 0 #t #t #t #t 2 #t 2 43 3 46)))
        (check bad2? => #f)
        (check cm2 => 0))
      ;; Missing compaction on non-contiguous branch -> fail-closed cert = 0
      (let-values (((bad3? cm3 _d3)
                    (mtl-graph-certify-mcone-promotion #t 0 #t #t #f #t 2 #t 0 43 3 46)))
        (check bad3? => #f)
        (check cm3 => 0))
      ;; Relational DAG transitive query cross-certified via Lean C3/C4 FFI + 128-bit digest
      (let ((r-pos (edvm-try-solve-relational-transitive-order
                     "alice is taller than bob. bob is taller than carol. carol is taller than dave. is alice taller than dave?")))
        (check (pair? r-pos) => #t)
        (check (cadr r-pos) => "true")
        (check (cadddr r-pos) => 0)
        (check (fx> (string-length (caddr r-pos)) 32) => #t))
      (let ((r-neg (edvm-try-solve-relational-transitive-order
                     "alice is taller than bob. bob is taller than carol. is carol taller than alice?")))
        (check (pair? r-neg) => #t)
        (check (cadr r-neg) => "false")
        (check (cadddr r-neg) => 0))
      (let ((r-cyc (edvm-try-solve-relational-transitive-order
                     "alice is taller than bob. bob is taller than alice. is alice taller than bob?")))
        (check r-cyc => 'cycle-rejected)))))
