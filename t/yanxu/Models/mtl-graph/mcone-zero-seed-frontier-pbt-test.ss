;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Zero-Seed Multi-Root `M-Cone` Forest
;;; Promotion & Cross-Round UMA Frontier Forwarding
;;; (`t/yanxu/Models/mtl-graph/mcone-zero-seed-frontier-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/models/mtl-graph/mcone-zero-seed-frontier)

(dock-formal-proof-kernel-capability!)

(export mcone-zero-seed-frontier-pbt-test)

(def mcone-zero-seed-frontier-pbt-test
  (test-suite "Models.MtlGraph Zero-Seed Multi-Root M-Cone Forest & Frontier Forwarding PBT"

    (test-case "Multi-root EMUU-KV plan packs 8/8 Hybrid-GDN roots with 0 wasted slots and 0 cross-root bits"
      (let-values (((ok? st nr xb)
                    (mtl-graph-build-multi-root-forest-plan
                      '(101 202 303 404 505 606 707 808) 23 2048 #t)))
        (check ok? => #t)
        (check nr => 8)
        (check xb => 0)
        (check (emmu-kv-tree-state-eff-n st) => 8)
        (check (emmu-kv-tree-state-is-chain? st) => #f)
        (let ((am (emmu-kv-tree-state-ancestor-masks st))
              (dp (emmu-kv-tree-state-depths st))
              (pr (emmu-kv-tree-state-eff-parents st))
              (pu (emmu-kv-tree-state-plan-u8 st)))
          (check (u8vector-ref pu +emmu-kv-off-is-tree+) => 1)
          (do ((r 0 (fx+ r 1))) ((fx>= r 8))
            (check (s32vector-ref pr r) => -1)
            (check (u32vector-ref dp r) => 0)
            (check (u64vector-ref am r) => (arithmetic-shift 1 r))))
        ;; Generalized monotonic compaction: win_root = 0 needs no compaction; win_root = 5 needs compaction
        (let-values (((p0 na0 nc0 path0) (mtl-graph-prepare-multi-root-promotion-plan! st 0 23)))
          (check p0 => #t) (check na0 => 1) (check nc0 => #f) (check path0 => '(0)))
        (let-values (((p5 na5 nc5 path5) (mtl-graph-prepare-multi-root-promotion-plan! st 5 23)))
          (check p5 => #t) (check na5 => 1) (check nc5 => #t) (check path5 => '(5))
          (check (u32vector-ref (emmu-kv-tree-state-acc-nodes st) 0) => 5))
        ;; Fail-closed over-cap (9 roots on Hybrid-GDN) and duplicate roots
        (let-values (((bad-cap _s1 _n1 _x1)
                      (mtl-graph-build-multi-root-forest-plan
                        '(1 2 3 4 5 6 7 8 9) 23 2048 #t)))
          (check bad-cap => #f))
        (let-values (((bad-dup _s2 _n2 _x2)
                      (mtl-graph-build-multi-root-forest-plan
                        '(10 20 10 30) 23 2048 #t)))
          (check bad-dup => #f))))

    (test-case "Multi-root chunking packs 8, 9, and 12 roots with 0 wasted slots and >= 2 roots per chunk"
      (let-values (((ok8 ch8 tot8)
                    (mtl-graph-partition-multi-root-chunks '(1 2 3 4 5 6 7 8) #t)))
        (check ok8 => #t) (check tot8 => 8) (check (length ch8) => 1)
        (check (length (cadar ch8)) => 8))
      ;; 9 roots on Hybrid-GDN (cap 8) rebalances to (7, 2) so no singleton chunk exists
      (let-values (((ok9 ch9 tot9)
                    (mtl-graph-partition-multi-root-chunks '(1 2 3 4 5 6 7 8 9) #t)))
        (check ok9 => #t) (check tot9 => 9) (check (length ch9) => 2)
        (check (length (cadr (car ch9))) => 7)
        (check (length (cadr (cadr ch9))) => 2))
      ;; 12 roots on Hybrid-GDN packs as (8, 4)
      (let-values (((ok12 ch12 tot12)
                    (mtl-graph-partition-multi-root-chunks '(1 2 3 4 5 6 7 8 9 10 11 12) #t)))
        (check ok12 => #t) (check tot12 => 12) (check (length ch12) => 2)
        (check (length (cadr (car ch12))) => 8)
        (check (length (cadr (cadr ch12))) => 4)))

    (test-case "Tier-1 Lean 4 FFI 8-bit zero-seed round certification chains digests and rejects invariant violations"
      (let-values (((ok0 cm0 d0)
                    (mtl-graph-certify-zero-seed-round
                      0 8 8 8 #t 0 #t #f 0 0 0 2 #f 150 0 23 1 24 0 3
                      +mcone-zero-seed-genesis-digest+)))
        (check ok0 => #t)
        (check cm0 => +mcone-zero-seed-cert-mask+)
        (check (fx> (string-length d0) 0) => #t)
        (let-values (((ok1 cm1 d1)
                      (mtl-graph-certify-zero-seed-round
                        1 8 8 8 #t 0 #t #t 0 0 1 2 #t 150 0 26 1 27 0 5 d0)))
          (check ok1 => #t)
          (check cm1 => +mcone-zero-seed-cert-mask+)
          (check (not (string=? d0 d1)) => #t))
        ;; Fail-closed rejections:
        ;; 1. Spurious seed wave on forwarded round
        (let-values (((b1 _c1 _d1) (mtl-graph-certify-zero-seed-round 1 8 8 8 #t 0 #t #t 1 0 0 2 #f 150 0 24 1 25 0 0 d0)))
          (check b1 => #f))
        ;; 2. Spurious seed wave on warm Round 0
        (let-values (((b2 _c2 _d2) (mtl-graph-certify-zero-seed-round 0 8 8 8 #t 0 #t #f 1 0 0 2 #f 150 0 23 1 24 0 0 d0)))
          (check b2 => #f))
        ;; 3. Cross-root mask leak
        (let-values (((b3 _c3 _d3) (mtl-graph-certify-zero-seed-round 0 8 8 8 #t 1 #t #f 0 0 0 2 #f 150 0 23 1 24 0 0 d0)))
          (check b3 => #f))
        ;; 4. Over-cap Hybrid-GDN chunk (9 > 8)
        (let-values (((b4 _c4 _d4) (mtl-graph-certify-zero-seed-round 0 9 9 9 #t 0 #t #f 0 0 0 2 #f 150 0 23 1 24 0 0 d0)))
          (check b4 => #f))
        ;; 5. Repulsion prompt bloat > 0
        (let-values (((b5 _c5 _d5) (mtl-graph-certify-zero-seed-round 1 8 8 8 #t 0 #t #t 0 0 1 2 #t 150 1 26 1 27 0 0 d0)))
          (check b5 => #f))
        ;; 6. Dirty post_ro != 0
        (let-values (((b6 _c6 _d6) (mtl-graph-certify-zero-seed-round 0 8 8 8 #t 0 #t #f 0 0 0 2 #f 150 0 23 1 24 2 0 d0)))
          (check b6 => #f))))))
