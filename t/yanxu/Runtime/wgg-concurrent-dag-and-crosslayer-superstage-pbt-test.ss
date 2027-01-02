;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. WGG 1-CB 4-Dispatch Coffman-Bernstein DAG & Dense||MoE Concurrency
;;;   2. 3-Op Cross-Layer `RMSNORM + MERGE_NORM_SCALE + RMSNORM` Super-Stage (`Pattern 2b`)
;;;   3. Zero-Copy Disjoint-Slice `LINEAR + LINEAR + BROADCAST_CONCAT(ord=2)` (`Pattern 7`)
;;;      + Concurrent-DAG 4-Way Barrier-Free GDN Projection Execution (`0-ULP` Exact)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node
                 dag-compile-segmented-concurrent-tape!
                 dag-concurrent-profitable?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-submit-range-raw!
                 graph-tape-dag-stats
                 graph-tape-dag-reset-stats!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank?
                 superstage-fusion-bank-discover!
                 superstage-fusion-bank-any-plan?
                 superstage-fusion-bank-plan-rmsnorm-merge
                 superstage-fusion-bank-plan-rmsnorm-merge-rms
                 superstage-fusion-bank-plan-linear-pair-cat
                 superstage-fusion-bank-rmsnorm-merge-rms-hits
                 superstage-fusion-bank-linear-pair-cat-hits
                 superstage-fusion-bank-dispatches-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-attach-superstage!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided-core
                 %ir-record-wgg-moe-dag!))

(export wgg-concurrent-dag-and-crosslayer-superstage-pbt-test)

(def +eps-1e6-bits+ #x358637BD)
(def +eps-1e5-bits+ #x3727C5AC)

(def (%imms pairs)
  (map (lambda (p) (list (car p) (u32s->u8v-le (cdr p)))) pairs))

(def (%mk-op kind bufs ws ts us fs (s0 0))
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! v 0 kind)
    (do ((i 0 (fx+ i 1))) ((fx>= i 8))
      (u32vector-set! v (fx+ 1 i) #xFFFFFFFF)
      (u32vector-set! v (fx+ 9 i) #xFFFFFFFF))
    (let lp ((xs bufs) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 1 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs ws) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 9 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs ts) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 17 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs us) (i 0))
      (when (and (pair? xs) (fx< i 8))
        (u32vector-set! v (fx+ 25 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs fs) (i 0))
      (when (and (pair? xs) (fx< i 4))
        (u32vector-set! v (fx+ 33 i) (car xs)) (lp (cdr xs) (fx+ i 1))))
    (u32vector-set! v 37 s0)
    v))

(def (%mk-mock-encoder ops-vec pso-ht last-sub-box)
  (let ((nops (vector-length ops-vec)))
    (new-graph-tape-encoder
      nops
      (lambda (idx out)
        (let ((src (vector-ref ops-vec idx)))
          (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
            (u32vector-set! out k (u32vector-ref src k)))))
      (lambda (_lib fn _sk _ht _tt _hb _b64)
        (or (hash-get pso-ht fn) -1))
      (lambda (tape nd _mr)
        (set-box! last-sub-box (cons tape nd))
        0)
      (lambda (ws4)
        (u32vector-set! ws4 0 0)
        (u32vector-set! ws4 1 0)
        (u32vector-set! ws4 2 0)
        (u32vector-set! ws4 3 0))
      DispatchPolicy.
      (lambda () (vector 100 101 102 103 104 105 106 (vector) 108)))))

(def (%count-barriers (u : :u8vector) (nd : :fixnum)) => :fixnum
  (let lp ((i 0) (c 0))
    (if (fx>= i nd) c
      (lp (fx+ i 1)
          (if (fx= (u8-ref-u32-le u (fxarithmetic-shift-left i 8)) 6) (fx+ c 1) c)))))

(def (%f32-max-abs-err (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n) mx
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (lp (fx+ i 1) (if (fl> d mx) d mx))))))

(def (%f32-bit-equal? (a : :f32vector) (b : :f32vector) (_n : :fixnum)) => :boolean
  (f32-bit-equal? a b))

(def (%fill-det-f32! (v : :f32vector) (seed : :fixnum) (scale : :flonum))
  (let ((n (f32vector-length v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (let ((h (fxand (fx+ (fx* (fx+ i seed) 1103515245) 12345) #x7FFF)))
        (f32vector-set! v i (fl* scale (fl- (fl/ (exact->inexact h) 16384.0) 1.0)))))))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%bench-gpu-tape prog (tape : :u8vector) (nd : :fixnum) (iters : :fixnum)) => :flonum
  (do ((w 0 (fx+ w 1))) ((fx>= w 3))
    (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
      (gpu-prog-wait-ticket! prog tk))
    (gpu-prog-release-tickets! prog))
  (let ((t0 (host-clock-now-s)))
    (do ((k 0 (fx+ k 1))) ((fx>= k iters))
      (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
        (gpu-prog-wait-ticket! prog tk))
      (gpu-prog-release-tickets! prog))
    (let ((t1 (host-clock-now-s)))
      (fl/ (fl* (fl- t1 t0) 1e6) (exact->inexact iters)))))

(def (%run-tape-once! prog (tape : :u8vector) (nd : :fixnum))
  (let* ((tk (gpu-prog-submit-tape! prog tape nd 0))
         (rc (gpu-prog-wait-ticket! prog tk)))
    (gpu-prog-release-tickets! prog)
    rc))

(def wgg-concurrent-dag-and-crosslayer-superstage-pbt-test
  (test-suite "WGG 1-CB Concurrent-DAG, 3-Op Cross-Layer Merge-Norm & Zero-Copy Pair-Concat Super-Stages"

    (test-case "1. Pattern 2b (`rmsnorm-merge-rmsnorm`) & Pattern 7 (`linear-pair-concat-b1`) discovery, negative guards, & Concurrent-DAG 4-way GDN overlap"
      (let* ((eps +eps-1e6-bits+)
             (pso-ht (let ((ht (make-hash-table)))
                       (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
                         '(("mg_rmsnorm_b" . 10)
                           ("mg_merge_norm_scale_b" . 11)
                           ("mg_rmsnorm_merge_norm_scale_b" . 12)
                           ("mg_rmsnorm_merge_norm_scale_rmsnorm_b" . 13)
                           ("mg_gemv_f32_fast" . 14)
                           ("mg_gemv_f32" . 15)
                           ("mg_pair_concat_b" . 16)
                           ("mg_qmm_amx" . 17)))
                       ht))
             (ops (vector
                    (%mk-op 1  '(20 21)     '(0)     '(0) '(2816)     (list eps))
                    (%mk-op 3  '(22 21 23)  '(1 2)   '(0 0) '(2816)   (list eps))
                    (%mk-op 1  '(23 24)     '(3)     '(0) '(2816)     (list eps))
                    (%mk-op 4  '(24 25)     '(4)     '(0) '(2048 2816 0 1) '())
                    (%mk-op 4  '(24 26)     '(5)     '(0) '(1024 2816 0 1) '())
                    (%mk-op 22 '(25 26 27)  '()      '()  '(2048 1024 2)   '())
                    (%mk-op 4  '(24 28)     '(6)     '(0) '(32 2816 0 1)   '())
                    (%mk-op 4  '(24 29)     '(7)     '(0) '(32 2816 0 1)   '())
                    (%mk-op 22 '(28 29 30)  '()      '()  '(32 32 2)       '())
                    (%mk-op 1  '(27 31)     '(8)     '(0) '(3072)     (list eps))))
             (sub-b (box #f))
             (enc   (%mk-mock-encoder ops pso-ht sub-b))
             (stk   (create-c4-rewriter-stack))
             (bank  (c4-rewriter-stack-attach-superstage! stk enc)))
        (check (superstage-fusion-bank? bank) => #t)
        (check (superstage-fusion-bank-any-plan? bank) => #t)
        (check (superstage-fusion-bank-plan-rmsnorm-merge-rms bank) => 1)
        (check (superstage-fusion-bank-plan-rmsnorm-merge bank) => 0)
        (check (superstage-fusion-bank-plan-linear-pair-cat bank) => 2)
        (graph-tape-dag-reset-stats! enc)
        (parameterize ((*graph-tape-enable-concurrent-dag* #t))
          (check (graph-tape-submit-range-raw! enc 0 10 1 0 0 0) => 0))
        (check (superstage-fusion-bank-rmsnorm-merge-rms-hits bank) => 1)
        (check (superstage-fusion-bank-linear-pair-cat-hits bank) => 2)
        (check (superstage-fusion-bank-dispatches-saved bank) => 4)
        (let* ((sub-u8 (car (unbox sub-b)))
               (sub-nd (cdr (unbox sub-b)))
               (nbars  (%count-barriers sub-u8 sub-nd))
               (dst    (graph-tape-dag-stats enc)))
          (check (cdr (assq 'conc-adopted dst)) => 1)
          (check nbars => 2)
          (check (cdr (assq 'barriers-saved dst)) => 3))
        (let* ((mk (lambda (ov) (superstage-fusion-bank-discover! (%mk-mock-encoder ov pso-ht (box #f)))))
               (neg-live-tmp (vector
                               (%mk-op 1 '(20 21)    '(0)   '(0)   '(2816) (list eps))
                               (%mk-op 3 '(22 21 23) '(1 2) '(0 0) '(2816) (list eps))
                               (%mk-op 1 '(23 24)    '(3)   '(0)   '(2816) (list eps))
                               (%mk-op 1 '(21 31)    '(4)   '(0)   '(2816) (list eps))))
               (neg-alias-yn (vector
                               (%mk-op 1 '(20 21)    '(0)   '(0)   '(2816) (list eps))
                               (%mk-op 3 '(22 21 23) '(1 2) '(0 0) '(2816) (list eps))
                               (%mk-op 1 '(23 23)    '(3)   '(0)   '(2816) (list eps))))
               (neg-unalign  (vector
                               (%mk-op 4  '(24 25)    '(4) '(0) '(30 2816 0 1) '())
                               (%mk-op 4  '(24 26)    '(5) '(0) '(34 2816 0 1) '())
                               (%mk-op 22 '(25 26 27) '()  '()  '(30 34 2)     '())))
               (neg-live-a0  (vector
                               (%mk-op 4  '(24 25)    '(4) '(0) '(32 2816 0 1) '())
                               (%mk-op 4  '(24 26)    '(5) '(0) '(32 2816 0 1) '())
                               (%mk-op 22 '(25 26 27) '()  '()  '(32 32 2)     '())
                               (%mk-op 1  '(25 31)    '(8) '(0) '(32) (list eps)))))
          (check (superstage-fusion-bank-plan-rmsnorm-merge-rms (mk neg-live-tmp)) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge-rms (mk neg-alias-yn)) => 0)
          (check (superstage-fusion-bank-plan-rmsnorm-merge     (mk neg-alias-yn)) => 1)
          (check (superstage-fusion-bank-plan-linear-pair-cat   (mk neg-unalign))  => 0)
          (check (superstage-fusion-bank-plan-linear-pair-cat   (mk neg-live-a0))  => 0))))

    (test-case "2. 30-layer Parallel-MoE WGG 1-CB Concurrent-DAG: Dense FFN || WGG MoE & Q || K || V barrier elision"
      (let* ((nl      30)
             (per-l   13)
             (tot-nd  (fx+ 1 (fx* nl per-l)))
             (u       (make-u8vector (fx* tot-nd +dev-disp-bytes+) 0))
             (dnodes  (make-vector tot-nd #f))
             (h-x     (%h-dev 1))  (h-h     (%h-dev 2))  (h-q     (%h-dev 3))
             (h-k     (%h-dev 4))  (h-v     (%h-dev 5))  (h-ff    (%h-dev 6))
             (h-yd    (%h-dev 7))  (h-ydn   (%h-dev 8))  (h-hm    (%h-dev 9))
             (h-ids   (%h-dev 10)) (h-tw    (%h-dev 11)) (h-ma    (%h-dev 12))
             (h-ym    (%h-dev 13)) (h-ymn   (%h-dev 14)) (h-bkt   (%h-dev 15))
             (h-ymp   (%h-dev 16)) (h-bks   (%h-dev 17))
             (p0-list '()))
        (pack-gpu-dispatch-256b! u 0 5 0 0 0 0 0 0 0 '() '())
        (vector-set! dnodes 0 (make-dag-node '() '() #t))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let ((c (fx+ 1 (fx* l per-l))))
            (do ((j 0 (fx+ j 1))) ((fx>= j 3))
              (pack-gpu-dispatch-256b! u (fx+ c j) +dev-disp-tg+ 1 1 1 1 64 1 1 '() '()))
            (vector-set! dnodes c        (make-dag-node [(make-dag-access h-h 'all)] [(make-dag-access h-q 'all)] #f))
            (vector-set! dnodes (fx+ c 1)(make-dag-node [(make-dag-access h-h 'all)] [(make-dag-access h-k 'all)] #f))
            (vector-set! dnodes (fx+ c 2)(make-dag-node [(make-dag-access h-h 'all)] [(make-dag-access h-v 'all)] #f))
            (pack-gpu-dispatch-256b! u (fx+ c 3) +dev-disp-tg+ 2 1 1 1 64 1 1 '() (%imms `((0 ,l))))
            (vector-set! dnodes (fx+ c 3) (make-dag-node '() '() #t))
            (set! p0-list (cons (fx+ (fx* (fx+ c 3) +dev-disp-bytes+) 176) p0-list))
            (do ((j 4 (fx+ j 1))) ((fx>= j 7))
              (pack-gpu-dispatch-256b! u (fx+ c j) +dev-disp-tg+ 3 1 1 1 64 1 1 '() '()))
            (vector-set! dnodes (fx+ c 4)(make-dag-node [(make-dag-access h-h 'all)] [(make-dag-access h-ff 'all)] #f))
            (vector-set! dnodes (fx+ c 5)(make-dag-node [(make-dag-access h-ff 'all)] [(make-dag-access h-yd 'all)] #f))
            (vector-set! dnodes (fx+ c 6)(make-dag-node [(make-dag-access h-yd 'all)] [(make-dag-access h-ydn 'all)] #f))
            (do ((j 7 (fx+ j 1))) ((fx>= j 12))
              (pack-gpu-dispatch-256b! u (fx+ c j) +dev-disp-tg+ 4 1 1 1 64 1 1 '() '()))
            (%ir-record-wgg-moe-dag! dnodes (fx+ c 7) h-ids h-tw h-hm h-ma h-ym h-bkt h-ymp h-bks)
            (vector-set! dnodes (fx+ c 11)(make-dag-node [(make-dag-access h-ym 'all)] [(make-dag-access h-ymn 'all)] #f))
            (pack-gpu-dispatch-256b! u (fx+ c 12) +dev-disp-tg+ 5 1 1 1 64 1 1 '() '())
            (vector-set! dnodes (fx+ c 12) (make-dag-node '() '() #t))))
        (let* ((p0v (list->u32vector (reverse p0-list)))
               (p1v (make-u32vector 0 0)))
          (let-values (((du8 dnd dp0 _dp1 nbars nsav)
                        (dag-compile-segmented-concurrent-tape! u dnodes p0v p1v #f)))
            (check (dag-concurrent-profitable? (fx- tot-nd 1) nbars 10) => #t)
            (check nsav => 150)
            (check (fx= (u32vector-length dp0) nl) => #t)
            (do ((l 0 (fx+ l 1))) ((fx>= l nl))
              (check (u8-ref-u32-le du8 (u32vector-ref dp0 l)) => l))
            (displayln "[WGG-DAG-30L] serial_bars=389 conc_bars=" nbars " saved=" nsav " dnd=" dnd)))))

    (test-case "3. Live Metal 3 Parity & 30-Layer Speedup: Pattern 2b (`mg_rmsnorm_merge_norm_scale_rmsnorm_b`)"
      (let* ((prog (gpu-prog-create #f 256))
             (msl1 (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (gpu-prog-load-library! prog 1 msl1 1) => 0)
            (let* ((p-rms (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_b" -1 0 0 0 0))
                   (p-mrg (gpu-prog-resolve-pso! prog 1 "mg_merge_norm_scale_b" -1 0 0 0 0))
                   (p-f3  (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_merge_norm_scale_rmsnorm_b" -1 0 0 0 0)))
              (check (fx>= p-rms 0) => #t)
              (check (fx>= p-mrg 0) => #t)
              (check (fx>= p-f3  0) => #t)
              (for-each
                (lambda (cfg)
                  (let* ((H      (car cfg))
                         (B      (cadr cfg))
                         (has-ls (caddr cfg))
                         (has-wn (cadddr cfg))
                         (N      (fx* B H))
                         (nb     (fx* N 4))
                         (wb     (fx* H 4))
                         (eps-m  +eps-1e6-bits+)
                         (eps-p  +eps-1e5-bits+)
                         (eps-n  +eps-1e6-bits+)
                         (flags  (fxior has-ls (fxarithmetic-shift-left has-wn 1)))
                         (b-yd   (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-sm   (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-tmp  (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-wm   (gpu-prog-alloc-raw-buf! prog wb 0))
                         (b-wp   (gpu-prog-alloc-raw-buf! prog wb 0))
                         (b-ls   (gpu-prog-alloc-raw-buf! prog 16 0))
                         (b-wn   (gpu-prog-alloc-raw-buf! prog wb 0))
                         (b-xref (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-xfus (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-yref (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-yfus (gpu-prog-alloc-raw-buf! prog nb 0))
                         (v-yd   (%fill-det-f32! (make-f32vector N 0.0) 11 0.8))
                         (v-sm   (%fill-det-f32! (make-f32vector N 0.0) 23 0.9))
                         (v-x0   (%fill-det-f32! (make-f32vector N 0.0) 37 1.1))
                         (v-wm   (%fill-det-f32! (make-f32vector H 0.0) 53 0.7))
                         (v-wp   (%fill-det-f32! (make-f32vector H 0.0) 71 0.6))
                         (v-wn   (%fill-det-f32! (make-f32vector H 0.0) 89 0.8))
                         (v-ls   (f32vector 0.875 0.0 0.0 0.0))
                         (t-ref  (make-u8vector (fx* 3 +dev-disp-bytes+) 0))
                         (t-fus  (make-u8vector +dev-disp-bytes+ 0)))
                    (gpu-prog-write-f32! prog b-yd   0 v-yd N)
                    (gpu-prog-write-f32! prog b-sm   0 v-sm N)
                    (gpu-prog-write-f32! prog b-xref 0 v-x0 N)
                    (gpu-prog-write-f32! prog b-xfus 0 v-x0 N)
                    (gpu-prog-write-f32! prog b-wm   0 v-wm H)
                    (gpu-prog-write-f32! prog b-wp   0 v-wp H)
                    (gpu-prog-write-f32! prog b-wn   0 v-wn H)
                    (gpu-prog-write-f32! prog b-ls   0 v-ls 4)
                    (pack-gpu-dispatch-256b! t-ref 0 +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-sm)) (1 ,(%h-dev b-wm)) (2 ,(%h-dev b-tmp)))
                      (%imms `((3 ,H) (4 ,eps-m) (5 1))))
                    (pack-gpu-dispatch-256b! t-ref 1 +dev-disp-tg+ p-mrg B 1 1 256 1 1
                      `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-tmp)) (2 ,(%h-dev b-wp))
                        (3 ,(%h-dev b-ls)) (4 ,(%h-dev b-xref)))
                      (%imms `((5 ,H) (6 ,eps-p) (7 ,has-ls))))
                    (pack-gpu-dispatch-256b! t-ref 2 +dev-disp-tg+ p-rms B 1 1 256 1 1
                      `((0 ,(%h-dev b-xref)) (1 ,(%h-dev b-wn)) (2 ,(%h-dev b-yref)))
                      (%imms `((3 ,H) (4 ,eps-n) (5 ,has-wn))))
                    (pack-gpu-dispatch-256b! t-fus 0 +dev-disp-tg+ p-f3 B 1 1 256 1 1
                      `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-sm)) (2 ,(%h-dev b-wm))
                        (3 ,(%h-dev b-wp)) (4 ,(%h-dev b-ls)) (5 ,(%h-dev b-xfus))
                        (6 ,(%h-dev b-wn)) (7 ,(%h-dev b-yfus)))
                      (%imms `((8 ,H) (9 ,eps-m) (10 ,eps-p) (11 ,eps-n) (12 ,flags))))
                    (check (%run-tape-once! prog t-ref 3) => 0)
                    (check (%run-tape-once! prog t-fus 1) => 0)
                    (let ((ox-r (make-f32vector N 0.0)) (ox-f (make-f32vector N 0.0))
                          (oy-r (make-f32vector N 0.0)) (oy-f (make-f32vector N 0.0)))
                      (gpu-prog-read-f32! prog b-xref 0 ox-r N)
                      (gpu-prog-read-f32! prog b-xfus 0 ox-f N)
                      (gpu-prog-read-f32! prog b-yref 0 oy-r N)
                      (gpu-prog-read-f32! prog b-yfus 0 oy-f N)
                      (check (fl<= (%f32-max-abs-err ox-r ox-f N) 1e-6) => #t)
                      (check (fl<= (%f32-max-abs-err oy-r oy-f N) 1e-6) => #t))
                    (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                              (list b-yd b-sm b-tmp b-wm b-wp b-ls b-wn b-xref b-xfus b-yref b-yfus))))
                '((2048 1 1 1) (2816 1 1 1) (2816 4 1 1) (2816 32 1 1)
                  (4096 1 0 1) (4096 4 1 0) (5120 1 1 1) (5120 4 0 0)))
              (for-each
                (lambda (B)
                  (let* ((H     2816) (nl 30) (N (fx* B H)) (nb (fx* N 4)) (wb (fx* H 4))
                         (eps   +eps-1e6-bits+)
                         (b-yd  (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-sm  (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-tmp (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-x   (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-yn  (gpu-prog-alloc-raw-buf! prog nb 0))
                         (b-w   (gpu-prog-alloc-raw-buf! prog wb 0))
                         (b-ls  (gpu-prog-alloc-raw-buf! prog 16 0))
                         (t90   (make-u8vector (fx* (fx* nl 3) +dev-disp-bytes+) 0))
                         (t30   (make-u8vector (fx* nl +dev-disp-bytes+) 0)))
                    (gpu-prog-write-f32! prog b-yd 0 (%fill-det-f32! (make-f32vector N 0.0) 1 0.5) N)
                    (gpu-prog-write-f32! prog b-sm 0 (%fill-det-f32! (make-f32vector N 0.0) 2 0.5) N)
                    (gpu-prog-write-f32! prog b-x  0 (%fill-det-f32! (make-f32vector N 0.0) 3 0.5) N)
                    (gpu-prog-write-f32! prog b-w  0 (%fill-det-f32! (make-f32vector H 0.0) 4 0.5) H)
                    (gpu-prog-write-f32! prog b-ls 0 (f32vector 1.0 0.0 0.0 0.0) 4)
                    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                      (let ((c (fx* l 3)))
                        (pack-gpu-dispatch-256b! t90 c +dev-disp-tg+ p-rms B 1 1 256 1 1
                          `((0 ,(%h-dev b-sm)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-tmp)))
                          (%imms `((3 ,H) (4 ,eps) (5 1))))
                        (pack-gpu-dispatch-256b! t90 (fx+ c 1) +dev-disp-tg+ p-mrg B 1 1 256 1 1
                          `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-tmp)) (2 ,(%h-dev b-w))
                            (3 ,(%h-dev b-ls)) (4 ,(%h-dev b-x)))
                          (%imms `((5 ,H) (6 ,eps) (7 1))))
                        (pack-gpu-dispatch-256b! t90 (fx+ c 2) +dev-disp-tg+ p-rms B 1 1 256 1 1
                          `((0 ,(%h-dev b-x)) (1 ,(%h-dev b-w)) (2 ,(%h-dev b-yn)))
                          (%imms `((3 ,H) (4 ,eps) (5 1))))
                        (pack-gpu-dispatch-256b! t30 l +dev-disp-tg+ p-f3 B 1 1 256 1 1
                          `((0 ,(%h-dev b-yd)) (1 ,(%h-dev b-sm)) (2 ,(%h-dev b-w))
                            (3 ,(%h-dev b-w)) (4 ,(%h-dev b-ls)) (5 ,(%h-dev b-x))
                            (6 ,(%h-dev b-w)) (7 ,(%h-dev b-yn)))
                          (%imms `((8 ,H) (9 ,eps) (10 ,eps) (11 ,eps) (12 3))))))
                    (let ((us90 (%bench-gpu-tape prog t90 (fx* nl 3) 20))
                          (us30 (%bench-gpu-tape prog t30 nl 20)))
                      (displayln "[METAL-3OP-MERGE-30L] B=" B " unfused90=" us90 "us fused30=" us30
                                 "us speedup=" (fl/ us90 (flmax 1.0 us30)) "x"))
                    (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                              (list b-yd b-sm b-tmp b-x b-yn b-w b-ls))))
                '(1 32))))
          (finally (gpu-prog-close! prog)))))

    (test-case "4. Live Metal 3 0-ULP Parity & Speedup: Pattern 7 Zero-Copy Pair-Concat + Concurrent-DAG 4-Way GDN Wave"
      (let* ((prog (gpu-prog-create #f 256))
             (msl0 (compose-graph-base-msl-library))
             (msl1 (compose-graph-batch-msl-library)))
        (try
          (begin
            (check (gpu-prog-load-library! prog 0 msl0 1) => 0)
            (check (gpu-prog-load-library! prog 1 msl1 1) => 0)
            (let* ((p-gemv (gpu-prog-resolve-pso! prog 0 "mg_gemv_f32" -1 0 0 0 0))
                   (p-fast (gpu-prog-resolve-pso! prog 1 "mg_gemv_f32_fast" -1 0 0 0 0))
                   (p-cat  (gpu-prog-resolve-pso! prog 1 "mg_pair_concat_b" -1 0 0 0 0))
                   (H      1024) (n-qkv 512) (n-gate 256) (n-beta 32) (n-alpha 32)
                   (b-h    (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0))
                   (b-wq   (gpu-prog-alloc-raw-buf! prog (fx* n-qkv H 4) 0))
                   (b-wg   (gpu-prog-alloc-raw-buf! prog (fx* n-gate H 4) 0))
                   (b-wb   (gpu-prog-alloc-raw-buf! prog (fx* n-beta H 4) 0))
                   (b-wa   (gpu-prog-alloc-raw-buf! prog (fx* n-alpha H 4) 0))
                   (b-qkv  (gpu-prog-alloc-raw-buf! prog (fx* n-qkv 4) 0))
                   (b-gate (gpu-prog-alloc-raw-buf! prog (fx* n-gate 4) 0))
                   (b-beta (gpu-prog-alloc-raw-buf! prog (fx* n-beta 4) 0))
                   (b-alph (gpu-prog-alloc-raw-buf! prog (fx* n-alpha 4) 0))
                   (b-qg-r (gpu-prog-alloc-raw-buf! prog (fx* (fx+ n-qkv n-gate) 4) 0))
                   (b-qg-f (gpu-prog-alloc-raw-buf! prog (fx* (fx+ n-qkv n-gate) 4) 0))
                   (b-ba-r (gpu-prog-alloc-raw-buf! prog (fx* (fx+ n-beta n-alpha) 4) 0))
                   (b-ba-f (gpu-prog-alloc-raw-buf! prog (fx* (fx+ n-beta n-alpha) 4) 0)))
              (check (fx>= p-gemv 0) => #t)
              (check (fx>= p-fast 0) => #t)
              (check (fx>= p-cat  0) => #t)
              (gpu-prog-write-f32! prog b-h  0 (%fill-det-f32! (make-f32vector H 0.0) 17 0.5) H)
              (gpu-prog-write-f32! prog b-wq 0 (%fill-det-f32! (make-f32vector (fx* n-qkv H) 0.0) 29 0.25) (fx* n-qkv H))
              (gpu-prog-write-f32! prog b-wg 0 (%fill-det-f32! (make-f32vector (fx* n-gate H) 0.0) 41 0.25) (fx* n-gate H))
              (gpu-prog-write-f32! prog b-wb 0 (%fill-det-f32! (make-f32vector (fx* n-beta H) 0.0) 53 0.25) (fx* n-beta H))
              (gpu-prog-write-f32! prog b-wa 0 (%fill-det-f32! (make-f32vector (fx* n-alpha H) 0.0) 67 0.25) (fx* n-alpha H))
              (let* ((nl     32)
                     (t-ref1 (make-u8vector (fx* 6 +dev-disp-bytes+) 0))
                     (t-fus1 (make-u8vector (fx* 4 +dev-disp-bytes+) 0))
                     (n-f1   (make-vector 4 #f))
                     (pack-ref-at!
                       (lambda (u base)
                         (pack-gpu-dispatch-256b! u base +dev-disp-tg+ p-gemv (fxquotient n-qkv 4) 1 1 128 1 1
                           `((0 ,(%h-dev b-wq)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-qkv))) (%imms `((3 ,n-qkv) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 1) +dev-disp-tg+ p-gemv (fxquotient n-gate 4) 1 1 128 1 1
                           `((0 ,(%h-dev b-wg)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-gate))) (%imms `((3 ,n-gate) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 2) +dev-disp-tg+ p-cat (fxquotient (fx+ n-qkv n-gate 127) 128) 1 1 128 1 1
                           `((0 ,(%h-dev b-qkv)) (1 ,(%h-dev b-gate)) (2 ,(%h-dev b-qg-r))) (%imms `((3 ,n-qkv) (4 ,n-gate) (5 1))))
                         (pack-gpu-dispatch-256b! u (fx+ base 3) +dev-disp-tg+ p-fast n-beta 1 1 128 1 1
                           `((0 ,(%h-dev b-wb)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-beta))) (%imms `((3 ,n-beta) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 4) +dev-disp-tg+ p-fast n-alpha 1 1 128 1 1
                           `((0 ,(%h-dev b-wa)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-alph))) (%imms `((3 ,n-alpha) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 5) +dev-disp-tg+ p-cat 1 1 1 128 1 1
                           `((0 ,(%h-dev b-beta)) (1 ,(%h-dev b-alph)) (2 ,(%h-dev b-ba-r))) (%imms `((3 ,n-beta) (4 ,n-alpha) (5 1))))))
                     (pack-fus-at!
                       (lambda (u nv base)
                         (pack-gpu-dispatch-256b! u base +dev-disp-tg+ p-gemv (fxquotient n-qkv 4) 1 1 128 1 1
                           `((0 ,(%h-dev b-wq)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-qg-f) 0)) (%imms `((3 ,n-qkv) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 1) +dev-disp-tg+ p-gemv (fxquotient n-gate 4) 1 1 128 1 1
                           `((0 ,(%h-dev b-wg)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-qg-f) ,(fx* n-qkv 4))) (%imms `((3 ,n-gate) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 2) +dev-disp-tg+ p-fast n-beta 1 1 128 1 1
                           `((0 ,(%h-dev b-wb)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-ba-f) 0)) (%imms `((3 ,n-beta) (4 ,H) (5 0))))
                         (pack-gpu-dispatch-256b! u (fx+ base 3) +dev-disp-tg+ p-fast n-alpha 1 1 128 1 1
                           `((0 ,(%h-dev b-wa)) (1 ,(%h-dev b-h)) (2 ,(%h-dev b-ba-f) ,(fx* n-beta 4))) (%imms `((3 ,n-alpha) (4 ,H) (5 0))))
                         (vector-set! nv base        (make-dag-node [(make-dag-access (%h-dev b-h) 'all)] [(make-dag-access (%h-dev b-qg-f) 'cold)] #f))
                         (vector-set! nv (fx+ base 1)(make-dag-node [(make-dag-access (%h-dev b-h) 'all)] [(make-dag-access (%h-dev b-qg-f) 'hot)]  #f))
                         (vector-set! nv (fx+ base 2)(make-dag-node [(make-dag-access (%h-dev b-h) 'all)] [(make-dag-access (%h-dev b-ba-f) 'cold)] #f))
                         (vector-set! nv (fx+ base 3)(make-dag-node [(make-dag-access (%h-dev b-h) 'all)] [(make-dag-access (%h-dev b-ba-f) 'hot)]  #f)))))
                (pack-ref-at! t-ref1 0)
                (pack-fus-at! t-fus1 n-f1 0)
                (let-values (((c-f1 c-nd1 _p0 _p1 nb1 ns1)
                              (dag-compile-segmented-concurrent-tape! t-fus1 n-f1 (make-u32vector 0) (make-u32vector 0) #f)))
                  (check nb1 => 0)
                  (check ns1 => 3)
                  (check (%run-tape-once! prog t-ref1 6) => 0)
                  (check (%run-tape-once! prog c-f1 c-nd1) => 0)
                  (let ((qg-r (make-f32vector (fx+ n-qkv n-gate) 0.0))
                        (qg-f (make-f32vector (fx+ n-qkv n-gate) 0.0))
                        (ba-r (make-f32vector (fx+ n-beta n-alpha) 0.0))
                        (ba-f (make-f32vector (fx+ n-beta n-alpha) 0.0)))
                    (gpu-prog-read-f32! prog b-qg-r 0 qg-r (fx+ n-qkv n-gate))
                    (gpu-prog-read-f32! prog b-qg-f 0 qg-f (fx+ n-qkv n-gate))
                    (gpu-prog-read-f32! prog b-ba-r 0 ba-r (fx+ n-beta n-alpha))
                    (gpu-prog-read-f32! prog b-ba-f 0 ba-f (fx+ n-beta n-alpha))
                    (check (%f32-bit-equal? qg-r qg-f (fx+ n-qkv n-gate)) => #t)
                    (check (%f32-bit-equal? ba-r ba-f (fx+ n-beta n-alpha)) => #t)))
                (let* ((t-ref32 (make-u8vector (fx* nl 6 +dev-disp-bytes+) 0))
                       (t-fus32 (make-u8vector (fx* nl 4 +dev-disp-bytes+) 0))
                       (n-f32   (make-vector (fx* nl 4) #f)))
                  (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                    (pack-ref-at! t-ref32 (fx* l 6))
                    (pack-fus-at! t-fus32 n-f32 (fx* l 4)))
                  (let-values (((c-u32 c-nd32 _p0 _p1 nb32 ns32)
                                (dag-compile-segmented-concurrent-tape! t-fus32 n-f32 (make-u32vector 0) (make-u32vector 0) #f)))
                    (let ((us-ref (%bench-gpu-tape prog t-ref32 (fx* nl 6) 20))
                          (us-fus (%bench-gpu-tape prog c-u32 c-nd32 20)))
                      (displayln "[METAL-GDN-PAIRCAT-32L] serial192=" us-ref "us zerocopy_conc128=" us-fus
                                 "us bars=" nb32 " saved=" ns32 " speedup=" (fl/ us-ref (flmax 1.0 us-fus)) "x")))))))
          (finally (gpu-prog-close! prog)))))))
