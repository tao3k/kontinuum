;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 PBT for `Std.Algorithms` Concurrent GPU Dispatch-Tape DAG
;;; Scheduler & Barrier Compiler (`t/yanxu/Std/algorithms/concurrent-tape-dag-pbt-test.ss`).
;;;
;;; Strictly ZERO `runtime/`, `kernel/`, `server/`, or C/FFI imports.

(import :std/test
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/algorithms/concurrent-tape-dag)

(export concurrent-tape-dag-pbt-test)

(def (%mk-dummy-tape n)
  (let ((u (make-u8vector (fx* n +gpu-dispatch-record-bytes+) 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u)
      ;; tag each record with unique pso_id = 100 + i and kind = 0 (TG)
      (pack-gpu-dispatch-256b! u i 0 (fx+ 100 i) 1 1 1 64 1 1
        (list (list 0 i)) (list (list 1 (fx+ 1000 i)))))))

(def concurrent-tape-dag-pbt-test
  (test-suite "Std.Algorithms Concurrent Tape DAG & Blind Actuator Laws"
    (test-case "3-value region lattice (all|cold|hot) & mutable handle filter"
      (check (dag-region-overlap? 'all 'cold) => #t)
      (check (dag-region-overlap? 'hot 'all) => #t)
      (check (dag-region-overlap? 'cold 'cold) => #t)
      (check (dag-region-overlap? 'hot 'hot) => #t)
      (check (dag-region-overlap? 'cold 'hot) => #f)
      (check (dag-region-overlap? 'hot 'cold) => #f)
      ;; Weight handles (0x10000000) and dummy sentinel (0x0FFFFFFF) never hazard
      (check (dag-mutable-device-handle? 0) => #t)
      (check (dag-mutable-device-handle? 42) => #t)
      (check (dag-mutable-device-handle? #x10000005) => #f)
      (check (dag-mutable-device-handle? #x0FFFFFFF) => #f)
      (let ((cold-gu (make-dag-node (list (make-dag-access 10 'all) (make-dag-access #x10000001 'all))
                                    (list (make-dag-access 20 'cold)) #f))
            (hot-gu  (make-dag-node (list (make-dag-access 10 'all) (make-dag-access #x10000001 'all))
                                    (list (make-dag-access 20 'hot)) #f))
            (red-k   (make-dag-node (list (make-dag-access 20 'all))
                                    (list (make-dag-access 30 'all)) #f)))
        (check (dag-nodes-conflict? cold-gu hot-gu) => #f)
        (check (dag-nodes-conflict? cold-gu red-k) => #t)
        (check (dag-nodes-conflict? hot-gu red-k) => #t)))

    (test-case "Q||K||V and Parallel DenseFFN || Router+Cold/Hot MoE barrier compression"
      ;; 12-op layer slice:
      ;;   0: attn_norm (b0 -> b1)
      ;;   1: Q (b1 -> b2)  | 2: K (b1 -> b3) | 3: V (b1 -> b4)   [3 -> 1 level!]
      ;;   4: router_tri_norm (b0 -> mtmp=9, hm=10, h=11)
      ;;   5: router_proj (9 -> 9)           | 7: dense_glu (11 -> 12)
      ;;   6: router_sel (9 -> ids=13,tw=14) | 8: dense_down (12 -> 15)
      ;;   9: coalesce (13,14 -> cm=16)      | 10: post_norm1 (15 -> 17)
      ;;  11: COLD_GU (16,10 -> 18:cold)     | 12: HOT_GU (16,10 -> 18:hot)
      ;;  13: COLD_DN (16,18:cold -> 19:cold)| 14: HOT_DN (16,18:hot -> 19:hot)
      ;;  15: reduce_k (19:all -> 20)
      (let* ((a (lambda (b (r 'all)) (make-dag-access b r)))
             (nodes (vector
                      (make-dag-node (list (a 0)) (list (a 1)) #f)                ;; 0: attn_norm
                      (make-dag-node (list (a 1)) (list (a 2)) #f)                ;; 1: Q
                      (make-dag-node (list (a 1)) (list (a 3)) #f)                ;; 2: K
                      (make-dag-node (list (a 1)) (list (a 4)) #f)                ;; 3: V
                      (make-dag-node (list (a 0)) (list (a 9) (a 10) (a 11)) #f)  ;; 4: tri_norm
                      (make-dag-node (list (a 9)) (list (a 9)) #f)                ;; 5: router_proj
                      (make-dag-node (list (a 9)) (list (a 13) (a 14)) #f)        ;; 6: router_sel
                      (make-dag-node (list (a 11)) (list (a 12)) #f)              ;; 7: dense_glu
                      (make-dag-node (list (a 12)) (list (a 15)) #f)              ;; 8: dense_down
                      (make-dag-node (list (a 13) (a 14)) (list (a 16)) #f)       ;; 9: coalesce
                      (make-dag-node (list (a 15)) (list (a 17)) #f)              ;; 10: post_norm1
                      (make-dag-node (list (a 16) (a 10)) (list (a 18 'cold)) #f) ;; 11: COLD_GU
                      (make-dag-node (list (a 16) (a 10)) (list (a 18 'hot)) #f)  ;; 12: HOT_GU
                      (make-dag-node (list (a 16) (a 18 'cold)) (list (a 19 'cold)) #f) ;; 13: COLD_DN
                      (make-dag-node (list (a 16) (a 18 'hot)) (list (a 19 'hot)) #f)   ;; 14: HOT_DN
                      (make-dag-node (list (a 19 'all)) (list (a 20)) #f)))       ;; 15: reduce_k
             (tape (%mk-dummy-tape 16))
             (p0   (u32vector (fx+ (fx* 2 256) 192) (fx+ (fx* 15 256) 176)))
             (p1   (u32vector (fx+ (fx* 3 256) 192))))
        (let-values (((lvls maxl) (dag-compute-levels nodes)))
          ;; Verify EVERY conflicting pair k < i strictly satisfies lvls[k] < lvls[i]!
          (do ((i 0 (fx+ i 1))) ((fx>= i 16))
            (do ((k 0 (fx+ k 1))) ((fx>= k i))
              (when (dag-nodes-conflict? (vector-ref nodes k) (vector-ref nodes i))
                (check (fx< (s32vector-ref lvls k) (s32vector-ref lvls i)) => #t))))
          ;; Q, K, V all share level 1
          (check (s32vector-ref lvls 1) => (s32vector-ref lvls 2))
          (check (s32vector-ref lvls 2) => (s32vector-ref lvls 3))
          ;; COLD_GU & HOT_GU share same level; COLD_DN & HOT_DN share next level
          (check (s32vector-ref lvls 11) => (s32vector-ref lvls 12))
          (check (s32vector-ref lvls 13) => (s32vector-ref lvls 14))
          (check (fx< (s32vector-ref lvls 11) (s32vector-ref lvls 13)) => #t)
          (check (fx< (s32vector-ref lvls 13) (s32vector-ref lvls 15)) => #t)
          (check (fx<= maxl 6) => #t))
        ;; Compile tape and verify pos-patch bijection + concurrent flags + barrier count
        (let-values (((du8 dnd dp0 dp1 nbars nsav) (dag-compile-concurrent-tape! tape nodes p0 p1)))
          (check (fx> nsav 8) => #t)
          (check (fx= dnd (fx+ 16 nbars)) => #t)
          ;; Remapped p0[0] still points to original rec 2 (pso_id = 102) at field offset 192!
          (let* ((new-off0 (u32vector-ref dp0 0))
                 (new-rec0 (fxarithmetic-shift-right new-off0 8)))
            (check (fxand new-off0 255) => 192)
            (check (u8-ref-u32-le du8 (fx+ (fx* new-rec0 256) 4)) => 102)
            (check (##u8vector-ref du8 (fx+ (fx* new-rec0 256) 42)) => +gpu-flag-concurrent+))
          ;; Remapped p1[0] points to original rec 3 (pso_id = 103) at field offset 192!
          (let* ((new-off1 (u32vector-ref dp1 0))
                 (new-rec1 (fxarithmetic-shift-right new-off1 8)))
            (check (fxand new-off1 255) => 192)
            (check (u8-ref-u32-le du8 (fx+ (fx* new-rec1 256) 4)) => 103)))))

    (test-case "Segmented multi-layer DAG compilation with parallel-map callback"
      (let* ((a (lambda (b) (make-dag-access b 'all)))
             (tape (%mk-dummy-tape 7))
             ;; rec 0 = USE_WEIGHTS (hard fence), rec 1..2 = independent Q/K, rec 3 = fence, rec 4..6 = independent
             (_ (pack-gpu-dispatch-256b! tape 0 5 0 0 0 0 0 0 0 '() '()))
             (nodes (vector
                      (make-dag-node '() '() #t)
                      (make-dag-node (list (a 1)) (list (a 2)) #f)
                      (make-dag-node (list (a 1)) (list (a 3)) #f)
                      (make-dag-node '() '() #t)
                      (make-dag-node (list (a 1)) (list (a 4)) #f)
                      (make-dag-node (list (a 1)) (list (a 5)) #f)
                      (make-dag-node (list (a 1)) (list (a 6)) #f)))
             (par-called? #f)
             (par-fn (lambda (f xs) (set! par-called? #t) (map f xs)))
             (p0 (u32vector (fx+ (fx* 5 256) 192))))
        (let-values (((du8 dnd dp0 _dp1 nbars nsav)
                      (dag-compile-segmented-concurrent-tape! tape nodes p0 (make-u32vector 0 0) par-fn)))
          (check par-called? => #t)
          (check (fx= nsav 3) => #t)
          (let* ((noff (u32vector-ref dp0 0))
                 (nrec (fxarithmetic-shift-right noff 8)))
            (check (fxand noff 255) => 192)
            (check (u8-ref-u32-le du8 (fx+ (fx* nrec 256) 4)) => 105)))))

    (test-case "Dual-norm merge fusion admissibility & conservative extractor"
      (check (dual-norm-merge-fusion-admissible? 1 1 10 11 12 #t #t) => #t)
      (check (dual-norm-merge-fusion-admissible? 2 1 10 11 12 #t #t) => #f)
      (check (dual-norm-merge-fusion-admissible? 1 1 10 10 12 #t #t) => #f)
      (check (dual-norm-merge-fusion-admissible? 1 1 10 11 10 #t #t) => #f)
      (let ((u (make-u8vector 512 0)))
        (pack-gpu-blit-copy-256b! u 0 1 2 64 0 0)
        (pack-gpu-dispatch-256b! u 1 0 77 1 1 1 32 1 1 (list (list 0 #x10000001) (list 1 5)) '())
        (check (dag-node-hard-fence? (dag-extract-conservative-node u 0)) => #t)
        (let ((n1 (dag-extract-conservative-node u 1)))
          (check (dag-node-hard-fence? n1) => #f)
          (check (length (dag-node-reads n1)) => 1)
          (check (dag-access-buf-id (car (dag-node-reads n1))) => 5))))))
