;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Concurrent Hardware-Indirect Split-Ind DAG, Fused 1-TG Plan/Gate,
;;; and Compact 4-Warp MoE Down (`concurrent-split-ind-plan-and-compact-moe-pbt-test.ss`).

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gpu-dispatch-record-bytes+ +gpu-disp-barrier+ +gpu-flag-concurrent+
                 pack-gpu-dispatch-256b! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-compile-concurrent-blocks-with-marks!
                 dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
                 emit-per-expert-sliced-moe-split-ind-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-mrow-tiles
                 emit-per-expert-sliced-moe-split-ind-mrow-tiles-ast))

(export concurrent-split-ind-plan-and-compact-moe-pbt-test)

(def (%kernel-name-in-ast? asts sym)
  (let lp ((xs asts))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (eq? (caar xs) 'kernel) (pair? (cdar xs)) (eq? (cadar xs) sym)) #t)
      (else (lp (cdr xs))))))

(def concurrent-split-ind-plan-and-compact-moe-pbt-test
  (test-suite "Concurrent Hardware-Indirect Split-Ind DAG, Fused Plan & Compact 4-Warp MoE"

    (test-case "dag-compile-concurrent-blocks-with-marks! preserves layer marks, overlaps branches, and isolates post-plan region"
      (let* ((n       10)
             (src     (make-u8vector (fx* n +gpu-dispatch-record-bytes+) 0))
             (nodes   (make-vector n #f))
             (h-x     1) (h-hm 2) (h-ids 3) (h-tw 4)
             (h-ew    5) (h-kbk 6) (h-rkr 7) (h-mf 8)
             (h-ma    9) (h-ym 10) (h-sh 11) (h-alive 12)
             (al-pre0  (make-dag-access h-alive 0))
             (al-post0 (make-dag-access h-alive 1)))
        ;; rec 0: USE_WEIGHTS (hard-fence)
        (pack-gpu-dispatch-256b! src 0 5 0 0 0 0 0 0 0 '() '())
        (vector-set! nodes 0 (make-dag-node '() '() #t))
        ;; rec 1: args_init (hard-fence)
        (pack-gpu-dispatch-256b! src 1 0 100 1 1 1 256 1 1 `((0 ,h-alive)) '((1 12)))
        (vector-set! nodes 1 (make-dag-node '() '() #t))
        ;; Layer 0 starts at rec 2:
        ;; rec 2: RMSNorm (reads h-x, al-pre0; writes h-hm)
        (pack-gpu-dispatch-256b! src 2 0 101 1 1 1 256 1 1 `((0 ,h-x) (1 ,h-hm)) '())
        (vector-set! nodes 2 (make-dag-node (list al-pre0 (make-dag-access h-x 'all)) (list (make-dag-access h-hm 'all)) #f))
        ;; rec 3: SharedExpert (reads h-hm, al-pre0; writes h-sh) -- concurrent with Router, strictly BEFORE Plan!
        (pack-gpu-dispatch-256b! src 3 0 102 32 1 1 64 1 1 `((0 ,h-hm) (1 ,h-sh)) '())
        (vector-set! nodes 3 (make-dag-node (list al-pre0 (make-dag-access h-hm 'all)) (list (make-dag-access h-sh 'all)) #f))
        ;; rec 4: Router+TopK (reads h-hm, al-pre0; writes h-ids, h-tw)
        (pack-gpu-dispatch-256b! src 4 0 103 1 1 1 128 1 1 `((0 ,h-hm) (1 ,h-ids) (2 ,h-tw)) '())
        (vector-set! nodes 4 (make-dag-node (list al-pre0 (make-dag-access h-hm 'all))
                                            (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all)) #f))
        ;; rec 5: Fused 1-TG Plan (reads ids, tw, mf; writes ew, kbk, rkr, mf, al-pre0, al-post0)
        (pack-gpu-dispatch-256b! src 5 0 104 1 1 1 256 1 1 `((0 ,h-ids) (1 ,h-tw) (2 ,h-ew)) '((3 1) (4 2) (5 3) (6 4) (7 39322)))
        (vector-set! nodes 5 (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-tw 'all) (make-dag-access h-mf 'all))
                                            (list (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-pre0 al-post0) #f))
        ;; rec 6: CompactGU (reads ids, hm, kbk, mf, al-post0; writes ma)
        (pack-gpu-dispatch-256b! src 6 0 105 128 8 1 64 1 1 `((0 ,h-hm) (1 ,h-ma)) '())
        (vector-set! nodes 6 (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-hm 'all)
                                                  (make-dag-access h-kbk 'all) (make-dag-access h-mf 'all) al-post0)
                                            (list (make-dag-access h-ma 'all)) #f))
        ;; rec 7: CompactDN (reads ids, ma, ew, kbk, rkr, mf, al-post0; writes ym)
        (pack-gpu-dispatch-256b! src 7 0 106 512 1 1 128 1 1 `((0 ,h-ma) (1 ,h-ym)) '())
        (vector-set! nodes 7 (make-dag-node (list (make-dag-access h-ids 'all) (make-dag-access h-ma 'all)
                                                  (make-dag-access h-ew 'all) (make-dag-access h-kbk 'all)
                                                  (make-dag-access h-rkr 'all) (make-dag-access h-mf 'all) al-post0)
                                            (list (make-dag-access h-ym 'all)) #f))
        ;; rec 8: Merge (reads x, ym, sh, al-post0; writes x)
        (pack-gpu-dispatch-256b! src 8 0 107 8 1 1 256 1 1 `((0 ,h-x) (1 ,h-ym) (2 ,h-sh)) '())
        (vector-set! nodes 8 (make-dag-node (list (make-dag-access h-x 'all) (make-dag-access h-ym 'all)
                                                  (make-dag-access h-sh 'all) al-post0)
                                            (list (make-dag-access h-x 'all)) #f))
        ;; Layer 1 starts at rec 9 (marked!):
        (pack-gpu-dispatch-256b! src 9 0 108 1 1 1 256 1 1 `((0 ,h-x) (1 ,h-hm)) '())
        (vector-set! nodes 9 (make-dag-node (list (make-dag-access h-x 'all)) (list (make-dag-access h-hm 'all)) #f))
        (let ((p0  (u32vector (fx+ (fx* 2 256) 176)))
              (p1  (u32vector (fx+ (fx* 9 256) 176)))
              (fl  (u32vector (fx* 5 256)))
              (mks (s32vector 2 9)))
          (let-values (((out nd np0 np1 nfl nmks nbars nsav)
                        (dag-compile-concurrent-blocks-with-marks! src nodes p0 p1 fl mks #f)))
            (check (dag-tape-concurrent? out nd) => #t)
            ;; At least 1 barrier saved because SharedExpert overlaps with Router/Plan/MoE!
            (check (fx>= nsav 1) => #t)
            (check (fx> nbars 0) => #t)
            ;; args_init stays at rec 1 and is followed immediately by a barrier at rec 2!
            (check (u8-ref-u32-le out (fx+ 256 4)) => 100)
            (check (u8-ref-u32-le out (fx* 2 256)) => +gpu-disp-barrier+)
            ;; Remapped marks stay strictly ordered and point to layer starts
            (check (s32vector-ref nmks 0) => 3)
            (check (fx> (s32vector-ref nmks 1) (s32vector-ref nmks 0)) => #t)
            ;; Floor-patch byte offset tracks Plan (pso 104) accurately!
            (let ((plan-boff (u32vector-ref nfl 0)))
              (check (u8-ref-u32-le out (fx+ plan-boff 4)) => 104))
            ;; Strictly SharedExpert (pso 102) < barrier < Plan (pso 104) < barrier < CompactGU (pso 105)!
            (let ((sh-r -1) (plan-r -1) (gu-r -1) (bar-pre? #f) (bar-post? #f))
              (do ((r 0 (fx+ r 1))) ((fx>= r nd))
                (let* ((o (fx* r 256))
                       (k (u8-ref-u32-le out o))
                       (p (u8-ref-u32-le out (fx+ o 4))))
                  (when (and (fx= k 0) (fx= p 102)) (set! sh-r r))
                  (when (and (fx= k 0) (fx= p 104)) (set! plan-r r))
                  (when (and (fx= k 0) (fx= p 105)) (set! gu-r r))
                  (when (and (fx>= sh-r 0) (fx< plan-r 0) (fx= k +gpu-disp-barrier+))
                    (set! bar-pre? #t))
                  (when (and (fx>= plan-r 0) (fx< gu-r 0) (fx= k +gpu-disp-barrier+))
                    (set! bar-post? #t))))
              (check (and (fx>= sh-r 0) (fx> plan-r sh-r) (fx> gu-r plan-r) bar-pre? bar-post?) => #t))))))

    (test-case "S-Tile-Lang emitter includes fused Plan, Compact GU, and 4-Warp Compact Down kernels"
      (let ((asts (emit-per-expert-sliced-moe-split-ind-tiles-ast)))
        (check (%kernel-name-in-ast? asts 'mg_moe_split_ind_plan) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_gu_split_ind_compact_q4_k) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_gu_split_ind_compact_iq4xs) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_gu_split_ind_compact_q5_k) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_gu_split_ind_compact_q8_0) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_gu_split_ind_compact_q4_0) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_down_ind_compact_q4_k) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_down_ind_compact_q6_k) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_down_ind_compact_iq4xs) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_down_ind_compact_q8_0) => #t)
        (check (%kernel-name-in-ast? asts 'mg_moe_down_ind_compact_q4_0) => #t))
      (let ((masts (emit-per-expert-sliced-moe-split-ind-mrow-tiles-ast)))
        (check (%kernel-name-in-ast? masts 'mg_moe_gu_split_ind_compact_mrow_q4_k) => #t)
        (check (%kernel-name-in-ast? masts 'mg_moe_down_ind_compact_mrow_q4_k) => #t)
        (check (%kernel-name-in-ast? masts 'mg_moe_down_ind_compact_mrow_q6_k) => #t)
        ;; Structural uniform-barrier invariant: `tg-barrier` MUST be a direct top-level
        ;; statement of both MROW Down kernels (NEVER nested inside the divergent `for (u=sg; ...)` loop!).
        (for-each
          (lambda (kname)
            (let ((kform (let lp ((xs masts))
                           (cond ((null? xs) #f)
                                 ((and (pair? (car xs)) (eq? (caar xs) 'kernel)
                                       (pair? (cdar xs)) (eq? (cadar xs) kname))
                                  (car xs))
                                 (else (lp (cdr xs)))))))
              (check (pair? kform) => #t)
              (let ((body (cdddr kform)))
                (check (and (member '(tg-barrier) body) #t) => #t))))
          '(mg_moe_gu_split_ind_compact_mrow_q4_k
            mg_moe_down_ind_compact_mrow_q4_k
            mg_moe_down_ind_compact_mrow_q6_k))))

    (test-case "4-warp strided partition covers arbitrary kept expert counts without drop or duplicate"
      (for-each
        (lambda (cnt)
          (let ((seen (make-vector cnt 0)))
            (do ((sg 0 (fx+ sg 1))) ((fx>= sg 4))
              (do ((i sg (fx+ i 4))) ((fx>= i cnt))
                (vector-set! seen i (fx+ (vector-ref seen i) 1))))
            (do ((i 0 (fx+ i 1))) ((fx>= i cnt))
              (check (vector-ref seen i) => 1))))
        '(0 1 2 3 4 5 7 8 10 16)))))
