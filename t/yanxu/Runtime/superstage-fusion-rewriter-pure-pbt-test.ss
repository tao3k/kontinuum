;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Property-Based & Adversarial Mutation-Killing Test Suite for
;;; `runtime/wavefront/superstage-fusion-rewriter.ss`
;;; (Target: `superstage-fusion-rewriter`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter)

(export superstage-fusion-rewriter-pure-pbt-test)

(def (%mk-op pairs)
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (for-each (lambda (p) (u32vector-set! v (car p) (cdr p))) pairs)
    v))

(def (%mk-tenc ops pso-fn (rt-bufs-fn #f))
  (new-graph-tape-encoder
    (vector-length ops)
    (lambda (i dst)
      (let ((s (vector-ref ops i)))
        (do ((j 0 (fx+ j 1))) ((fx>= j +gpu-op-meta-u32s+))
          (u32vector-set! dst j (u32vector-ref s j)))))
    pso-fn
    (lambda (_u8 _len) 0)
    (lambda () #f)
    DispatchPolicy.
    rt-bufs-fn))

(def superstage-fusion-rewriter-pure-pbt-test
  (test-suite "superstage-fusion-rewriter pure PBT"
    (test-case "discover! matches valid GDN, RMSNorm+Merge, and Router+RMSNorm patterns and rejects invalid guards"
      (let* ((ops (vector
                    ;; 0-1: valid GDN_CONV_SILU(17) + GDN_L2NORM_QK(18)
                    (%mk-op '((0 . 17) (1 . 1) (2 . 2) (9 . 10) (25 . 512) (37 . 16)))
                    (%mk-op '((0 . 18) (1 . 1) (25 . 2) (26 . 128) (33 . #x38D1B717) (37 . 16)))
                    ;; 2-3: valid RMSNORM(1) + MERGE_NORM_SCALE(3) with dead b_tmp=4 and valid w_ls=13
                    (%mk-op '((0 . 1) (1 . 3) (2 . 4) (9 . 11) (25 . 64) (33 . #x38D1B717)))
                    (%mk-op '((0 . 3) (1 . 5) (2 . 4) (3 . 6) (9 . 12) (10 . 13) (25 . 64) (33 . #x38D1B717)))
                    ;; 4-5: valid ROUTER_TOPK(8) + RMSNORM(1) sharing src=7, flags=1, eps equal
                    (%mk-op '((0 . 8) (1 . 7) (2 . 8) (3 . 9) (4 . 10)
                              (9 . 14) (10 . 15) (11 . 16) (12 . 17)
                              (25 . 64) (26 . 16) (27 . 4) (28 . 1) (33 . #x38D1B717)))
                    (%mk-op '((0 . 1) (1 . 7) (2 . 11) (9 . 18) (25 . 64) (33 . #x38D1B717)))
                    ;; 6-7: rejected GDN (dk=64 != 128)
                    (%mk-op '((0 . 17) (1 . 1) (2 . 2) (9 . 10) (25 . 512) (37 . 16)))
                    (%mk-op '((0 . 18) (1 . 1) (25 . 2) (26 . 64) (33 . #x38D1B717) (37 . 16)))
                    ;; 8-9: rejected RMSNORM+MERGE (b_tmp=20 is live at op 10)
                    (%mk-op '((0 . 1) (1 . 19) (2 . 20) (9 . 11) (25 . 64) (33 . #x38D1B717)))
                    (%mk-op '((0 . 3) (1 . 21) (2 . 20) (3 . 22) (9 . 12) (10 . #xFFFFFFFF) (25 . 64) (33 . #x38D1B717)))
                    ;; 10: consumer of b_tmp=20
                    (%mk-op '((0 . 4) (1 . 20) (2 . 23) (9 . 19) (17 . 2) (25 . 64) (26 . 64)))
                    ;; 11-12: rejected ROUTER_TOPK+RMSNORM (flags=0 -> bit 0 clear)
                    (%mk-op '((0 . 8) (1 . 24) (2 . 25) (3 . 26) (4 . 27)
                              (9 . 14) (10 . 15) (11 . 16) (12 . 17)
                              (25 . 64) (26 . 16) (27 . 4) (28 . 0) (33 . #x38D1B717)))
                    (%mk-op '((0 . 1) (1 . 24) (2 . 28) (9 . 18) (25 . 64) (33 . #x38D1B717)))))
             (pso-map (hash ("mg_gdn_conv1d_silu_l2norm_b" 101)
                            ("mg_rmsnorm_merge_norm_scale_b" 102)
                            ("mg_router_dual_norm_b" 103)
                            ("mg_router_proj_b1" 104)
                            ("mg_router_proj_b" 105)
                            ("mg_router_sel_b" 106)
                            ("mg_router_sel_mass_b" 107)))
             (tenc (%mk-tenc ops (lambda (_s name _a _b _c _d _e) (or (hash-get pso-map name) -1))
                             (lambda () (vector 30 31 32 33))))
             (bank (superstage-fusion-bank-discover! tenc)))
        (check (superstage-fusion-bank-plan-gdn-conv-l2 bank) => 1)
        (check (superstage-fusion-bank-plan-rmsnorm-merge bank) => 1)
        (check (superstage-fusion-bank-plan-router-dual bank) => 1)
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 0) => '#(gdn-conv-l2 1 2 10 512 4 2 128 #x38D1B717))
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 2) => '#(rmsnorm-merge 5 3 11 12 13 6 64 #x38D1B717 #x38D1B717 1))
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 6) => #f)
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 8) => #f)
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 11) => #f)
        ;; Missing PSO disables discovery cleanly
        (let* ((tenc-nopso (%mk-tenc ops (lambda (_s _n _a _b _c _d _e) -1)))
               (bank-nopso (superstage-fusion-bank-discover! tenc-nopso)))
          (check (superstage-fusion-bank-plan-gdn-conv-l2 bank-nopso) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge bank-nopso) => 0)
          (check (superstage-fusion-bank-plan-router-dual bank-nopso) => 0))))

    (test-case "install-rewriter! emits exact dispatches for all 3 patterns, chains prev-fn, restores, and resets stats"
      (let* ((ops (vector
                    (%mk-op '((0 . 17) (1 . 1) (2 . 2) (9 . 10) (25 . 512) (37 . 16)))
                    (%mk-op '((0 . 18) (1 . 1) (25 . 2) (26 . 128) (33 . #x38D1B717) (37 . 16)))
                    (%mk-op '((0 . 1) (1 . 3) (2 . 4) (9 . 11) (25 . 64) (33 . #x38D1B717)))
                    (%mk-op '((0 . 3) (1 . 5) (2 . 4) (3 . 6) (9 . 12) (10 . #xFFFFFFFF) (25 . 64) (33 . #x38D1B717)))
                    (%mk-op '((0 . 8) (1 . 7) (2 . 8) (3 . 9) (4 . 10)
                              (9 . 14) (10 . 15) (11 . 16) (12 . 17)
                              (25 . 64) (26 . 16) (27 . 4) (28 . 1) (33 . #x38D1B717)))
                    (%mk-op '((0 . 1) (1 . 7) (2 . 11) (9 . 18) (25 . 64) (33 . #x38D1B717)))))
             (pso-map (hash ("mg_gdn_conv1d_silu_l2norm_b" 101)
                            ("mg_rmsnorm_merge_norm_scale_b" 102)
                            ("mg_router_dual_norm_b" 103)
                            ("mg_router_proj_b1" 104)
                            ("mg_router_proj_b" 105)
                            ("mg_router_sel_b" 106)
                            ("mg_router_sel_mass_b" 107)))
             (tenc (%mk-tenc ops (lambda (_s name _a _b _c _d _e) (or (hash-get pso-map name) -1))
                             (lambda () (vector 30 31 32 33))))
             (prev-calls 0)
             (emitted '())
             (emit-tg! (lambda (pso gx gy gz tx ty tz bufs imms)
                         (let ((off (* (length emitted) 256)))
                           (set! emitted (cons (list pso gx gy gz tx ty tz bufs imms) emitted))
                           off))))
        ;; Install a prior rewriter to verify chaining
        (graph-tape-set-op-rewriter! tenc 'prior-rw (lambda (_i _op _B _emit _rem) (set! prev-calls (+ prev-calls 1)) 1))
        (let* ((bank (superstage-fusion-bank-discover! tenc))
               (prev (superstage-fusion-bank-install-rewriter! tenc bank))
               (rw-fn (cdr (graph-tape-encoder-op-rewriter tenc))))
          (check (car prev) => 'prior-rw)
          (check (superstage-fusion-bank-revision bank) => 1)
          ;; Pattern 1: gdn-ro=0, 1, 2 -> ro-flag=0, 1, 3
          (u32vector-set! (graph-tape-encoder-ws4 tenc) 1 2)
          (check (rw-fn 0 (vector-ref ops 0) 4 emit-tg! 6) => 2)
          (let ((e0 (car emitted)))
            (check (car e0) => 101)
            (check (cadr e0) => 4) ;; gx = 512 / 128
            ;; Verify %h-scratch and %rt-slot encode valid scratch/runtime handles (never +gpu-buf-none+)
            (check (assoc 0 (list-ref e0 7)) => `(0 ,(bitwise-ior +gpu-buf-scratch+ 1)))
            (check (assoc 1 (list-ref e0 7)) => `(1 ,(bitwise-ior +gpu-buf-scratch+ 2)))
            (check (assoc 2 (list-ref e0 7)) => `(2 ,(bitwise-ior +gpu-buf-weight+ 10)))
            (check (assoc 3 (list-ref e0 7)) => `(3 ,(bitwise-ior +gpu-buf-scratch+ 31)))
            (check (assoc 7 (list-ref e0 8)) => '(7 3)))
          (u32vector-set! (graph-tape-encoder-ws4 tenc) 1 1)
          (check (rw-fn 0 (vector-ref ops 0) 1 emit-tg! 6) => 2)
          (check (assoc 7 (list-ref (car emitted) 8)) => '(7 1))
          ;; Pattern 2: rmsnorm-merge with has-ls=0 (w-ls invalid -> falls back to w-post=12)
          (check (rw-fn 2 (vector-ref ops 2) 4 emit-tg! 4) => 2)
          (let ((e2 (car emitted)))
            (check (car e2) => 102)
            (check (cadr e2) => 4)
            (check (assoc 0 (list-ref e2 7)) => `(0 ,(bitwise-ior +gpu-buf-scratch+ 5)))
            (check (assoc 5 (list-ref e2 7)) => `(5 ,(bitwise-ior +gpu-buf-scratch+ 6)))
            (check (assoc 9 (list-ref e2 8)) => '(9 0)))
          ;; Pattern 3a: router-dual-norm with B=2 -> p-router-proj-b1(104) & p-router-sel-b(106)
          (set! emitted '())
          (check (rw-fn 4 (vector-ref ops 4) 2 emit-tg! 2) => 2)
          (let ((rev-em (reverse emitted)))
            (check (map car rev-em) => '(103 104 106))
            ;; Verify %rt-slot 3 -> 33 in router-dual-norm mtmp slot
            (check (assoc 3 (list-ref (car rev-em) 7)) => `(3 ,(bitwise-ior +gpu-buf-scratch+ 33) 0)))
          (check (graph-tape-encoder-last-E tenc) => 16)
          (check (graph-tape-encoder-last-k tenc) => 4)
          ;; Pattern 3b: router-dual-norm with B=4 (batch-admissible), active-topk=2 < K=4, moe-rho-buf-id=50 -> proj-b(105) & sel-mass(107)
          (set! emitted '())
          (set! (graph-tape-encoder-active-topk tenc) 2)
          (set! (graph-tape-encoder-moe-rho-buf-id tenc) 50)
          (check (rw-fn 4 (vector-ref ops 4) 4 emit-tg! 2) => 2)
          (check (map car (reverse emitted)) => '(103 105 107))
          (check (graph-tape-encoder-last-k tenc) => 2)
          (check (graph-tape-encoder-moe-router-seen tenc) => 1)
          (check (assoc 7 (list-ref (car emitted) 8)) => '(7 1)) ;; rst=1 on first seen
          ;; Second call has rst=0
          (set! emitted '())
          (check (rw-fn 4 (vector-ref ops 4) 4 emit-tg! 2) => 2)
          (check (assoc 7 (list-ref (car emitted) 8)) => '(7 0))
          ;; Wide batch B=8 strictly bypasses row-per-TG superstage fusion (falls through to prev-fn)
          (check (rw-fn 2 (vector-ref ops 2) 8 emit-tg! 4) => 1)
          (check (rw-fn 4 (vector-ref ops 4) 8 emit-tg! 2) => 1)
          ;; rem < 2 falls through to prev-fn
          (check (rw-fn 0 (vector-ref ops 0) 1 emit-tg! 1) => 1)
          (check prev-calls => 3)
          ;; Stats, reset-stats!, restore-rewriter!, and POO slots
          (let ((st (superstage-fusion-bank-stats bank)))
            (check (cdr (assq 'gdn-conv-l2-hits st)) => 2)
            (check (cdr (assq 'rmsnorm-merge-hits st)) => 1)
            (check (cdr (assq 'router-dual-hits st)) => 3)
            (check (cdr (assq 'dispatches-saved st)) => 6))
          (superstage-fusion-bank-reset-stats! bank)
          (check (superstage-fusion-bank-dispatches-saved bank) => 0)
          (superstage-fusion-bank-restore-rewriter! tenc prev)
          (check (car (graph-tape-encoder-op-rewriter tenc)) => 'prior-rw)
          (superstage-fusion-bank-restore-rewriter! tenc #f)
          (check (graph-tape-encoder-op-rewriter tenc) => #f)
          (check (.@ SuperstageFusionRewriter. zero-ulp-exact?) => #t))))

    (test-case "Pattern 4: HC_POST_INJECT(15) + HC_GROUP_RMSNORM(12) fuses cleanly and rejects aliasing/mismatch"
      (let* ((ops (vector
                    ;; 0-1: valid HC_POST_INJECT(15) + HC_GROUP_RMSNORM(12)
                    (%mk-op '((0 . 15) (1 . 8) (2 . 13) (3 . 11) (25 . 2048) (26 . 4)))
                    (%mk-op '((0 . 12) (1 . 8) (2 . 9)  (9 . 15) (25 . 2048) (26 . 4) (33 . #x38D1B717)))
                    ;; 2-3: rejected aliased hh == h4
                    (%mk-op '((0 . 15) (1 . 8) (2 . 13) (3 . 11) (25 . 2048) (26 . 4)))
                    (%mk-op '((0 . 12) (1 . 8) (2 . 8)  (9 . 15) (25 . 2048) (26 . 4) (33 . #x38D1B717)))
                    ;; 4-5: rejected H mismatch
                    (%mk-op '((0 . 15) (1 . 8) (2 . 13) (3 . 11) (25 . 2048) (26 . 4)))
                    (%mk-op '((0 . 12) (1 . 8) (2 . 9)  (9 . 15) (25 . 1024) (26 . 4) (33 . #x38D1B717)))))
             (pso-map (hash ("mg_hc_post_inject_rmsnorm_b" 108)))
             (tenc (%mk-tenc ops (lambda (_s name _a _b _c _d _e) (or (hash-get pso-map name) -1))))
             (bank (superstage-fusion-bank-discover! tenc))
             (emitted '())
             (emit-tg! (lambda (pso gx gy gz tx ty tz bufs imms)
                         (let ((off (* (length emitted) 256)))
                           (set! emitted (cons (list pso gx gy gz tx ty tz bufs imms) emitted))
                           off))))
        (check (superstage-fusion-bank-plan-hc-post-norm bank) => 1)
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 0) => '#(hc-post-norm 8 13 11 15 9 2048 4 #x38D1B717))
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 2) => #f)
        (check (vector-ref (superstage-fusion-bank-fusion-plan bank) 4) => #f)
        (superstage-fusion-bank-install-rewriter! tenc bank)
        (let ((rw-fn (cdr (graph-tape-encoder-op-rewriter tenc))))
          (check (rw-fn 0 (vector-ref ops 0) 4 emit-tg! 2) => 2)
          (let ((e0 (car emitted)))
            (check (car e0) => 108)
            (check (cadr e0) => 4)  ;; gx = ns = 4
            (check (caddr e0) => 4) ;; gy = B = 4
            (check (assoc 0 (list-ref e0 7)) => `(0 ,(bitwise-ior +gpu-buf-scratch+ 8)))
            (check (assoc 3 (list-ref e0 7)) => `(3 ,(bitwise-ior +gpu-buf-weight+ 15)))
            (check (assoc 4 (list-ref e0 7)) => `(4 ,(bitwise-ior +gpu-buf-scratch+ 9))))
          (check (cdr (assq 'hc-post-norm-hits (superstage-fusion-bank-stats bank))) => 1))))))
