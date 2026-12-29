;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Live Metal GPU Verification for:
;;;   1. 5-Backend Portable `S-Tile-Lang` `Q2_0_EMMU + Hessian-EoRA` Tile AST
;;;   2. `mg_moe_split_ind_plan` `RFC-0007 SC-3` Exact-Root & Bounded-Union `U_cap`
;;;   3. Live Metal GPU A/B Ablation of `u_cap = 0` vs `u_cap = 11` on `B=8, K=8, E=128`

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects
                 tile-kernel-ast->c-tree c-tree->string c-tree-validate!
                 MetalTileLowering. CudaTileLowering. RocmTileLowering.
                 AscendTileLowering. VulkanTileLowering.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
                 emit-graph-quant-helpers-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/q2-eora-elastic-moe-tiles
                 emit-q2-eora-elastic-moe-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
                 emit-per-expert-sliced-moe-split-ind-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/latent-loop-bellman-tiles
                 emit-latent-loop-bellman-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/vocab-quotient-lmhead-tiles
                 emit-vocab-quotient-lmhead-tiles-ast)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy csp.)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 +dev-disp-tg+ +dev-buf-device+
                 gpu-prog-create gpu-prog-close! gpu-prog-load-library!
                 gpu-prog-resolve-pso! gpu-prog-alloc-buf! gpu-prog-free-buf!
                 gpu-prog-write-u32! gpu-prog-write-f32! gpu-prog-write-u8!
                 gpu-prog-read-u32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket!))

(export q2-eora-and-sc3-split-ind-ast-pbt-test)

(def (%str-has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) needle) #t)
            (else (lp (fx+ i 1)))))))

(def (%count-unique-kept-experts top-ids kept-bk row-kept B K)
  (let ((seen (make-hash-table-eq)))
    (do ((b 0 (fx+ b 1))) ((fx>= b B) (hash-length seen))
      (let ((r0 (u32vector-ref row-kept (fx* b 2)))
            (rc (u32vector-ref row-kept (fx+ (fx* b 2) 1))))
        (do ((j 0 (fx+ j 1))) ((fx>= j rc))
          (let* ((ent (u32vector-ref kept-bk (fx+ r0 j)))
                 (eb  (fxarithmetic-shift-right ent 8))
                 (ek  (fxand ent 255))
                 (eid (u32vector-ref top-ids (fx+ (fx* eb K) ek))))
            (hash-put! seen eid #t)))))))

(def (%render-backend-asts bid asts)
  (apply string-append
         (map (lambda (a)
                (let ((cst (tile-kernel-ast->c-tree bid a)))
                  (c-tree-validate! cst)
                  (c-tree->string cst)))
              asts)))

(def q2-eora-and-sc3-split-ind-ast-pbt-test
  (test-suite "5-Backend Q2_0+EoRA & SC-3 Split-Ind U_cap GPU Kernel PBT"
    (test-case "5-backend S-Tile-Lang lowering compiles Q2+EoRA, Latent-Loop, and Vocab-Quotient ASTs"
      (let ((backends (list (cons "metal"  MetalTileLowering.)
                            (cons "cuda"   CudaTileLowering.)
                            (cons "rocm"   RocmTileLowering.)
                            (cons "ascend" AscendTileLowering.)
                            (cons "vulkan" VulkanTileLowering.))))
        (for-each
          (lambda (b)
            (let* ((bid  (car b)) (low (cdr b))
                   (q2s  (%render-backend-asts bid (emit-q2-eora-elastic-moe-tiles-ast low)))
                   (lls  (%render-backend-asts bid (emit-latent-loop-bellman-tiles-ast low)))
                   (vqs  (%render-backend-asts bid (emit-vocab-quotient-lmhead-tiles-ast low))))
              (check (%str-has? q2s "mg_moe_q2_eora_gemv_b") => #t)
              (check (%str-has? q2s "mg_moe_q2_eora_split_ind") => #t)
              (check (%str-has? lls "mg_latent_rms_sphere_guard_and_tap") => #t)
              (check (%str-has? lls "mg_latent_bellman_loop_gate") => #t)
              (check (%str-has? vqs "mg_vq_hot_shortlist_argmax") => #t)
              (check (%str-has? vqs "mg_vq_cold_cluster_demon_gate") => #t)))
          backends)))

    (test-case "Live Metal GPU mg_moe_split_ind_plan SC-3 U_cap slashes tau(8) with 0-ULP Root Row 0"
      (let* ((prog (gpu-prog-create 256 16))
             (msl  (render-msl-ast
                     (cons 'msl-unit
                           (append (emit-graph-quant-helpers-ast)
                                   (emit-per-expert-sliced-moe-split-ind-tiles-ast MetalTileLowering.)))))
             (lrc  (gpu-prog-load-library! prog 1 msl 1))
             (pso  (gpu-prog-resolve-pso! prog 1 "mg_moe_split_ind_plan" -1 0 0 0 0)))
        (check (fx= lrc 0) => #t)
        (check (fx>= pso 0) => #t)
        ;; B=8, K=8, E=128: Root Row 0 picks experts 0..7; each spec row shares 2 root experts
        ;; and requests 6 distinct extra experts -> naive union = 8 + 7*4 = 36 (tau = 4.5x),
        ;; SC-3 U_cap = 11 -> union <= 11 (tau <= 1.375x <= 1.6x) while Root Row 0 is 0-ULP exact!
        (let* ((B 8) (K 8) (E 128) (tot (fx* B K))
               (e2g-u8 (make-u8vector (fx* E 8) 1))
               (e2u-u8 (make-u8vector (fx* E 8) 1))
               (ids    (make-u32vector tot 0))
               (tw     (make-f32vector tot 0.0))
               (ew0    (make-f32vector tot 0.0))
               (ew1    (make-f32vector tot 0.0))
               (kbk0   (make-u32vector 256 0))
               (kbk1   (make-u32vector 256 0))
               (rk0    (make-u32vector (fx* B 2) 0))
               (rk1    (make-u32vector (fx* B 2) 0))
               (mf-z   (make-u32vector 4 0))
               (mf-out (make-u32vector 4 0))
               (b-e2g  (gpu-prog-alloc-buf! prog (fx* E 8) 0))
               (b-e2u  (gpu-prog-alloc-buf! prog (fx* E 8) 0))
               (b-ids  (gpu-prog-alloc-buf! prog (fx* tot 4) 0))
               (b-tw   (gpu-prog-alloc-buf! prog (fx* tot 4) 0))
               (b-ew   (gpu-prog-alloc-buf! prog (fx* tot 4) 0))
               (b-mf   (gpu-prog-alloc-buf! prog 16 0))
               (b-kbk  (gpu-prog-alloc-buf! prog 1024 0))
               (b-rk   (gpu-prog-alloc-buf! prog (fx* B 8) 0))
               (b-al   (gpu-prog-alloc-buf! prog 256 0))
               (tape   (make-u8vector 256 0)))
          (do ((b 0 (fx+ b 1))) ((fx>= b B))
            (do ((k 0 (fx+ k 1))) ((fx>= k K))
              (let* ((idx (fx+ (fx* b K) k))
                     (eid (if (fx= b 0) k
                            (if (fx< k 2) k (fx+ 8 (fxmodulo (fx+ (fx* b 6) k) 100)))))
                     (w   (fl/ (exact->inexact (fx- K k)) 36.0)))
                (u32vector-set! ids idx eid)
                (f32vector-set! tw  idx w))))
          (gpu-prog-write-u8!  prog b-e2g 0 e2g-u8 (u8vector-length e2g-u8))
          (gpu-prog-write-u8!  prog b-e2u 0 e2u-u8 (u8vector-length e2u-u8))
          (gpu-prog-write-u32! prog b-ids 0 ids tot)
          (gpu-prog-write-f32! prog b-tw  0 tw  tot)
          (let ((run-plan!
                  (lambda (ucap out-ew out-kbk out-rk)
                    (gpu-prog-write-u32! prog b-mf 0 mf-z 4)
                    (let ((bkp (csp.pack-split-ind-bk-with-ucap B K ucap #f))
                          (etp (fxior E (fxarithmetic-shift-left 64 16)))
                          (mpk (fxior (fxarithmetic-shift-left 0 2)
                                      (fxior (fxarithmetic-shift-left 3 8)
                                             (fxarithmetic-shift-left 0 16)))))
                      (pack-gpu-dispatch-256b!
                        tape 0 +dev-disp-tg+ pso 1 1 1 256 1 1
                        (list (list 0 (bitwise-ior +dev-buf-device+ b-e2g))
                              (list 1 (bitwise-ior +dev-buf-device+ b-e2u))
                              (list 2 (bitwise-ior +dev-buf-device+ b-ids))
                              (list 3 (bitwise-ior +dev-buf-device+ b-tw))
                              (list 4 (bitwise-ior +dev-buf-device+ b-ew))
                              (list 5 (bitwise-ior +dev-buf-device+ b-mf))
                              (list 6 (bitwise-ior +dev-buf-device+ b-kbk))
                              (list 7 (bitwise-ior +dev-buf-device+ b-rk))
                              (list 8 (bitwise-ior +dev-buf-device+ b-al)))
                        (list (list 9 bkp) (list 10 etp) (list 11 0) (list 12 (fxarithmetic-shift-left 3 16))
                              (list 13 65536) (list 14 45875) (list 15 mpk)))
                      (let* ((tk (gpu-prog-submit-tape! prog tape 1))
                             (wr (gpu-prog-wait-ticket! prog tk)))
                        (check wr => 0)
                        (gpu-prog-read-u32! prog b-mf  0 mf-out 1)
                        (gpu-prog-read-f32! prog b-ew  0 out-ew tot)
                        (gpu-prog-read-u32! prog b-kbk 0 out-kbk 256)
                        (gpu-prog-read-u32! prog b-rk  0 out-rk (fx* B 2))
                        (check (u32vector-ref mf-out 0) => 0))))))
            ;; Baseline: u_cap = 0 (unbounded) vs SC-3 u_cap = 11 (Over-RAM B=8, K=8, H=1000)
            (let ((ucap (csp.sc3-speculative-union-cap #t B K E 1000)))
              (check ucap => 11)
              (run-plan! 0    ew0 kbk0 rk0)
              (run-plan! ucap ew1 kbk1 rk1)
              (let ((u0 (%count-unique-kept-experts ids kbk0 rk0 B K))
                    (u1 (%count-unique-kept-experts ids kbk1 rk1 B K)))
                (check (fx> u0 16) => #t)
                (check (fx<= u1 ucap) => #t)
                (check (fx< u1 u0) => #t)
                ;; Root Row 0 strictly 0-ULP bit-exact (all K=8 experts & exact weights preserved!)
                (check (u32vector-ref rk1 1) => K)
                (do ((k 0 (fx+ k 1))) ((fx>= k K))
                  (check (fl= (f32vector-ref ew0 k) (f32vector-ref ew1 k)) => #t)))))
          (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                    (list b-e2g b-e2u b-ids b-tw b-ew b-mf b-kbk b-rk b-al))
          (gpu-prog-close! prog))))))
