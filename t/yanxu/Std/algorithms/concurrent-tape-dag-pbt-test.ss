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
          (check (dag-access-buf-id (car (dag-node-reads n1))) => 5))))

    (test-case "Multi-slice 5-layer parallel ground DAG + patch remapping + 1-CB barrier fusion"
      ;; Models 3 preamble ops (gather, fc, norm) + 5 disjoint layer slices (w-kv, qknorm, ckv)
      (let* ((a    (lambda (b r) (make-dag-access b r)))
             (tape (%mk-dummy-tape 18))
             (nodes (make-vector 18 #f)))
        ;; 0: gather (tap 1 -> ctx3h 2), 1: fc (2 -> ctxh 3), 2: norm (3 -> 3)
        (vector-set! nodes 0 (make-dag-node (list (a 1 'all)) (list (a 2 'all)) #f))
        (vector-set! nodes 1 (make-dag-node (list (a 2 'all)) (list (a 3 'all)) #f))
        (vector-set! nodes 2 (make-dag-node (list (a 3 'all)) (list (a 3 'all)) #f))
        ;; 5 layers l=0..4 reading immutable ctxh(3), writing disjoint slices l of kvt(4) -> ctx_kv(10+l)
        (do ((l 0 (fx+ l 1))) ((fx>= l 5))
          (let ((base (fx+ 3 (fx* l 3))))
            (vector-set! nodes base       (make-dag-node (list (a 3 'all)) (list (a 4 l)) #f))
            (vector-set! nodes (fx+ base 1) (make-dag-node (list (a 4 l)) (list (a 4 l)) #f))
            (vector-set! nodes (fx+ base 2) (make-dag-node (list (a 4 l)) (list (a (fx+ 10 l) 'all)) #f))))
        (let ((patches (vector 180
                               (fx+ (fx* 5 256) 184)
                               (fx+ (fx* 8 256) 184)
                               (fx+ (fx* 11 256) 184)
                               (fx+ (fx* 14 256) 184)
                               (fx+ (fx* 17 256) 184))))
          (let-values (((gu gnd rpv nbars nsav)
                        (dag-compile-concurrent-tape-with-patches! tape nodes patches)))
            ;; 18 ops compress into 6 levels (gather, fc, norm, 5x w-kv, 5x qknorm, 5x ckv) -> 5 barriers, 12 saved!
            (check (fx= nbars 5) => #t)
            (check (fx= nsav 12) => #t)
            (check (fx= gnd 23) => #t)
            ;; Verify row-start patch alignment and every layer ckv patch alignment + PSO identity
            (check (fxand (vector-ref rpv 0) 255) => 180)
            (do ((l 0 (fx+ l 1))) ((fx>= l 5))
              (let* ((poff (vector-ref rpv (fx+ l 1)))
                     (prec (fxarithmetic-shift-right poff 8)))
                (check (fxand poff 255) => 184)
                (check (u8-ref-u32-le gu (fx+ (fx* prec 256) 4)) => (fx+ 105 (fx* l 3)))))
            ;; Fuse ground tape (gnd=23) + 1 barrier + dummy 4-op diff tape into 1-CB dst tape
            (let* ((dtape (%mk-dummy-tape 4))
                   (dst   (make-u8vector (fx* 64 256) 0))
                   (tot   (dag-fuse-concurrent-tapes-with-barrier! dst gu gnd dtape 4)))
              (check (fx= tot (fx+ gnd 1 4)) => #t)
              (check (u8-ref-u32-le dst (fx* gnd 256)) => +gpu-disp-barrier+)
              (check (##u8vector-ref dst (fx+ (fx* gnd 256) 42)) => +gpu-flag-concurrent+))))))

    (test-case "Pillar 5: Separate Q/K slices, profitability gate, & adaptive tape fusion"
      ;; 1. Disjoint `'q` and `'k` QKNorm slices have zero conflict; subsequent `'all` attention conflicts with both!
      (let ((qn (make-dag-node (list (make-dag-access 70 'q)) (list (make-dag-access 70 'q)) #f))
            (kn (make-dag-node (list (make-dag-access 70 'k)) (list (make-dag-access 70 'k)) #f))
            (at (make-dag-node (list (make-dag-access 70 'all)) (list (make-dag-access 71 'all)) #f)))
        (check (dag-nodes-conflict? qn kn) => #f)
        (check (dag-nodes-conflict? qn at) => #t)
        (check (dag-nodes-conflict? kn at) => #t))
      ;; 2. Concrete profitability law: 61-op serial chain => #f; 23-op 5-layer Ground => #t
      (check (dag-concurrent-profitable? 61 60 10) => #f)
      (check (dag-concurrent-profitable? 23 6 10) => #t)
      ;; 3. Adaptive compilation: 61-op serial chain stays serial (`conc? = #f`, 0 barriers, identity patches!)
      (let* ((n 61)
             (tape (make-u8vector (fx* n 256) 0))
             (nodes (make-vector n #f)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (pack-gpu-dispatch-256b! tape i 0 i 1 1 1 64 1 1 `((0 ,i) (1 ,(fx+ i 1))) '())
          (vector-set! nodes i (make-dag-node (list (make-dag-access i 'all))
                                              (list (make-dag-access (fx+ i 1) 'all)) #f)))
        (let ((pvec (vector (+ (* 10 256) 188) (+ (* 55 256) 188))))
          (let-values (((du dnd rpv nbars nsav conc?)
                        (dag-compile-adaptive-tape-with-patches! tape nodes pvec)))
            (check conc? => #f)
            (check dnd => 61)
            (check nbars => 0)
            (check nsav => 0)
            (check (dag-tape-concurrent? du dnd) => #f)
            (check (vector-ref rpv 0) => (+ (* 10 256) 188))
            (check (vector-ref rpv 1) => (+ (* 55 256) 188))
            ;; 4. Adaptive fusion: `conc + serial` uses 0 explicit barrier records (`gnd + dnd`);
            ;;    `conc + conc` inserts 1 explicit barrier record (`gnd + 1 + gnd`)!
            (let* ((gtape (make-u8vector (fx* 4 256) 0))
                   (gnodes (make-vector 4 #f)))
              (do ((l 0 (fx+ l 1))) ((fx>= l 4))
                (pack-gpu-dispatch-256b! gtape l 0 l 1 1 1 64 1 1 `((0 90) (1 ,(fx+ 100 l))) '())
                (vector-set! gnodes l (make-dag-node (list (make-dag-access 90 'all))
                                                     (list (make-dag-access (fx+ 100 l) 'all)) #f)))
              (let-values (((gu gnd _gpv _gb _gs gconc?)
                            (dag-compile-adaptive-tape-with-patches! gtape gnodes (vector))))
                (check gconc? => #t)
                (check (dag-tape-concurrent? gu gnd) => #t)
                (let ((dst (make-u8vector (fx* 128 256) 0)))
                  (check (dag-fuse-adaptive-tapes! dst gu gnd #t du dnd #f) => (fx+ gnd dnd))
                  (check (dag-fuse-adaptive-tapes! dst gu gnd #t gu gnd #t) => (fx+ gnd 1 gnd)))))))))

    (test-case "Pillar 6: Body-aligned (ALAP-1) DAG overlaps Dense FFN with Coalesced MoE & preserves 100% hazards"
      ;; 13-node hybrid Dense FFN + Coalesced MoE Layer DAG:
      ;;   0: tri-norm -> 1: rtr_proj -> 2: rtr_sel -> 6: moe_coal -> 7/8: COLD/HOT_GU -> 9/10: COLD/HOT_DN -> 11: reduce_k -> 12: moe_NORM
      ;;   3: dense_GLU -> 4: dense_DN -> 5: dense_NORM (independent of MoE!)
      (let ((n-ffn (vector
                     (make-dag-node (list (make-dag-access 8 'all)) (list (make-dag-access 100 'all) (make-dag-access 18 'all) (make-dag-access 9 'all)) #f)
                     (make-dag-node (list (make-dag-access 100 'all)) (list (make-dag-access 100 'all)) #f)
                     (make-dag-node (list (make-dag-access 100 'all)) (list (make-dag-access 19 'all) (make-dag-access 20 'all)) #f)
                     (make-dag-node (list (make-dag-access 9 'all)) (list (make-dag-access 15 'all)) #f)
                     (make-dag-node (list (make-dag-access 15 'all)) (list (make-dag-access 16 'all)) #f)
                     (make-dag-node (list (make-dag-access 16 'all)) (list (make-dag-access 17 'all)) #f)
                     (make-dag-node (list (make-dag-access 19 'all) (make-dag-access 20 'all)) (list (make-dag-access 200 'all)) #f)
                     (make-dag-node (list (make-dag-access 200 'all) (make-dag-access 18 'all)) (list (make-dag-access 21 'cold)) #f)
                     (make-dag-node (list (make-dag-access 200 'all) (make-dag-access 18 'all)) (list (make-dag-access 21 'hot)) #f)
                     (make-dag-node (list (make-dag-access 200 'all) (make-dag-access 21 'cold)) (list (make-dag-access 201 'cold)) #f)
                     (make-dag-node (list (make-dag-access 200 'all) (make-dag-access 21 'hot)) (list (make-dag-access 201 'hot)) #f)
                     (make-dag-node (list (make-dag-access 201 'all) (make-dag-access 200 'all)) (list (make-dag-access 22 'all)) #f)
                     (make-dag-node (list (make-dag-access 22 'all)) (list (make-dag-access 23 'all)) #f))))
        (let-values (((lv maxl) (dag-compute-body-aligned-levels n-ffn)))
          (check maxl => 7)
          ;; Critical-path router/coalesce prefix is untouched (L1, L2, L3)
          (check (s32vector-ref lv 1) => 1)
          (check (s32vector-ref lv 2) => 2)
          (check (s32vector-ref lv 6) => 3)
          ;; Dense FFN shifts strictly into heavy MoE body (L4, L5, L6)!
          (check (s32vector-ref lv 3) => 4)
          (check (s32vector-ref lv 4) => 5)
          (check (s32vector-ref lv 5) => 6)
          ;; Exhaustive pairwise hazard check: forall i < j, conflict(i,j) => lv[i] < lv[j]
          (do ((i 0 (fx+ i 1))) ((fx>= i 13))
            (do ((j (fx+ i 1) (fx+ j 1))) ((fx>= j 13))
              (when (dag-nodes-conflict? (vector-ref n-ffn i) (vector-ref n-ffn j))
                (check (fx< (s32vector-ref lv i) (s32vector-ref lv j)) => #t)))))))))
