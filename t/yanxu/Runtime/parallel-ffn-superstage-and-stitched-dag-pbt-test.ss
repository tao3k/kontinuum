;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. 4-Op Post-Attention Parallel-FFN Super-Stage (`Pattern 6b`:
;;;      `mg_rmsnorm_add_router_tri_norm_b`, `write_d2 in {0, 1}`, ALL `B >= 1`, `0-ULP`)
;;;   2. Unified Parallel-FFN Topological Order + `Dense-FFN || Router+MoE`
;;;      Exact Coffman-Bernstein Concurrent-DAG Barrier Elimination (In-RAM & Over-RAM)
;;;   3. Universal Stitched 1-CB Concurrent-DAG Unification
;;;      (`graph-tape-compile-or-patch-concurrent-range!`,
;;;       `graph-tape-compile-stitched-concurrent-tape!`, `dag-fuse-adaptive-tapes!`)
;;;   4. Live Metal 3 Warm Interleaved A/B Benchmark (30L Gemma-4-26B `H = 3840`)

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b!
                 pack-gpu-barrier-256b! tape-record-set-concurrent! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access make-dag-node dag-fuse-adaptive-tapes! dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-disp-threads+ +dev-disp-indirect+
                 +dev-disp-use-weights+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-compile-stitched-concurrent-tape!
                 graph-tape-submit-range-raw!
                 graph-tape-dag-lookup
                 graph-tape-dag-stats
                 graph-tape-dag-reset-stats!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank?
                 superstage-fusion-bank-discover!
                 superstage-fusion-bank-any-plan?
                 superstage-fusion-bank-reset-stats!
                 superstage-fusion-bank-plan-rmsnorm-add-rtri
                 superstage-fusion-bank-plan-router-tri
                 superstage-fusion-bank-plan-rmsnorm-merge-rms
                 superstage-fusion-bank-rmsnorm-add-rtri-hits
                 superstage-fusion-bank-router-tri-hits
                 superstage-fusion-bank-rmsnorm-merge-rms-hits
                 superstage-fusion-bank-dispatches-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-attach-superstage!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/engine
                 dedup-expert-ids make-jacobi-ngram-pool-empty jacobi-ngram-pool-insert!
                 jacobi-ngram-pool-probe!))

(export parallel-ffn-superstage-and-stitched-dag-pbt-test)

(def +eps-1e6-bits+ #x358637BD)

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
        (or (hash-get pso-ht fn) 99))
      (lambda (tape nd _mr)
        (set-box! last-sub-box (cons tape nd))
        0)
      (lambda (ws4)
        (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
        (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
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

(def (%f32-all-bit-equal? (a : :f32vector) (b : :f32vector) (_n : :fixnum)) => :boolean
  (f32-bit-equal? a b))

(def (%fill-det-f32! (v : :f32vector) (seed : :fixnum) (scale : :flonum))
  (let ((n (f32vector-length v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n))
      (let ((x (fxmodulo (fx+ (fx* (fx+ i 1) 1103515245) seed) 65536)))
        (f32vector-set! v i (fl* scale (fl- (fl/ (exact->inexact x) 32768.0) 1.0)))))))

;; Build a realistic N-layer Parallel-FFN Gemma-4-26B op graph using the unified
;; canonical order from `models/mtl-graph/compiler.ss`.
(def (%build-parallel-ffn-graph (n-layers : :fixnum))
  (let* ((H 3840) (dff 2112) (mff 704) (E 128) (K 8)
         (n-q 16) (n-kv 8) (hd 256)
         ;; Scratch buffers
         (b-x 0) (b-h 1) (b-q 2) (b-k 3) (b-v 4) (b-ao 5) (b-o 6)
         (b-ffa 7) (b-yd 8) (b-ydn 9) (b-hm 10) (b-ids 11) (b-tw 12)
         (b-ma 13) (b-ym 14) (b-ymn 15) (b-kvk 16) (b-kvv 17)
         (b-log 18) (b-bv 19) (b-bi 20) (b-ot 21) (b-ov 22)
         (ops (list (%mk-op 0 (list b-x) '(0) '(0) (list H 1) '(1065353216)))))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let ((wb (fx+ 10 (fx* l 25))))
        (set! ops
          (append ops
            (list
              ;; Attention block
              (%mk-op 1 (list b-x b-h) (list wb) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 4 (list b-h b-q) (list (fx+ wb 1)) '(12) (list (* n-q hd) H 0) '())
              (%mk-op 4 (list b-h b-k) (list (fx+ wb 2)) '(12) (list (* n-kv hd) H 0) '())
              (%mk-op 4 (list b-h b-v) (list (fx+ wb 3)) '(12) (list (* n-kv hd) H 0) '())
              (%mk-op 6 (list b-q b-k b-v b-kvk b-kvv) (list (fx+ wb 4) (fx+ wb 5)) '(0)
                      (list n-q n-kv hd hd 0 7) (list #x49742400 +eps-1e6-bits+))
              (%mk-op 7 (list b-q b-kvk b-kvv b-ao) '() '(0) (list n-q n-kv hd 0 0 0 0) (list #x3F800000))
              (%mk-op 4 (list b-ao b-o) (list (fx+ wb 6)) '(12) (list H (* n-q hd) 0) '())
              ;; Post-attention norm + unified Parallel-FFN
              (%mk-op 2 (list b-o b-x) (list (fx+ wb 7)) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 8 (list b-x b-ids b-tw) (list (fx+ wb 8) (fx+ wb 9) (fx+ wb 10)) '(0)
                      (list H E K 3) (list +eps-1e6-bits+))
              (%mk-op 1 (list b-x b-hm) (list (fx+ wb 11)) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 1 (list b-x b-h)  (list (fx+ wb 12)) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 5 (list b-h b-ffa) (list (fx+ wb 13) (fx+ wb 14)) '(12) (list dff H 0) '())
              (%mk-op 4 (list b-ffa b-yd) (list (fx+ wb 15)) '(12) (list H dff 0) '())
              (%mk-op 1 (list b-yd b-ydn) (list (fx+ wb 16)) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 9 (list b-hm b-ids b-ma) (list (fx+ wb 17)) '(2) (list H mff K 0) '())
              (%mk-op 10 (list b-ma b-ids b-tw b-ym) (list (fx+ wb 18)) '(2) (list H mff K) '())
              (%mk-op 1 (list b-ym b-ymn) (list (fx+ wb 19)) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 3 (list b-ydn b-ymn b-x) (list (fx+ wb 20) (fx+ wb 21)) '(0)
                      (list H) (list +eps-1e6-bits+)))))))
    ;; Final output norm + LM head
    (set! ops
      (append ops
        (list (%mk-op 1 (list b-x b-h) '(900) '(0) (list H) (list +eps-1e6-bits+))
              (%mk-op 20 (list b-h b-log b-bv b-bi b-ot b-ov) '(901) '(14) '(262144 3840) '(0)))))
    (list->vector ops)))

;; Live Metal 3 0-ULP parity test for `mg_rmsnorm_add_router_tri_norm_b`.
(def (%run-live-pattern6b-parity! prog p-rnadd p-rtri p-rdual p-fused
                                  (H : :fixnum) (B : :fixnum) (write-d2? : :boolean))
  (let* ((bh-n   (fx* B H))
         (v-src  (make-f32vector bh-n 0.0))
         (v-dst0 (make-f32vector bh-n 0.0))
         (v-w1   (make-f32vector H 0.0))
         (v-rs   (make-f32vector H 0.0))
         (v-wm   (make-f32vector H 0.0))
         (v-wd   (make-f32vector H 0.0))
         (v-sent (make-f32vector bh-n 7.25))
         (_f1 (%fill-det-f32! v-src  101 1.5))
         (_f2 (%fill-det-f32! v-dst0 211 1.2))
         (_f3 (%fill-det-f32! v-w1   307 0.8))
         (_f4 (%fill-det-f32! v-rs   401 0.9))
         (_f5 (%fill-det-f32! v-wm   503 1.1))
         (_f6 (%fill-det-f32! v-wd   607 0.7))
         (b-src  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-w1   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-rs   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-wm   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-wd   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         ;; Reference outputs
         (b-dst-r (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-hr-r  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-ym-r  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-yd-r  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         ;; Fused outputs
         (b-dst-f (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-hr-f  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-ym-f  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-yd-f  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (hd (lambda (id) (bitwise-ior +dev-buf-device+ id)))
         (rp (list H 128 8 3 +eps-1e6-bits+))
         (t-ref (make-u8vector (fx* 2 +dev-disp-bytes+) 0))
         (t-fus (make-u8vector +dev-disp-bytes+ 0)))
    (try
      (gpu-prog-write-f32! prog b-src 0 v-src bh-n)
      (gpu-prog-write-f32! prog b-w1  0 v-w1  H)
      (gpu-prog-write-f32! prog b-rs  0 v-rs  H)
      (gpu-prog-write-f32! prog b-wm  0 v-wm  H)
      (gpu-prog-write-f32! prog b-wd  0 v-wd  H)
      (gpu-prog-write-f32! prog b-dst-r 0 v-dst0 bh-n)
      (gpu-prog-write-f32! prog b-dst-f 0 v-dst0 bh-n)
      (gpu-prog-write-f32! prog b-yd-r  0 v-sent bh-n)
      (gpu-prog-write-f32! prog b-yd-f  0 v-sent bh-n)
      ;; Reference: `mg_rmsnorm_add_b` + (`mg_router_tri_norm_b` | `mg_router_dual_norm_b`)
      (pack-gpu-dispatch-256b! t-ref 0 +dev-disp-tg+ p-rnadd B 1 1 256 1 1
        `((0 ,(hd b-src)) (1 ,(hd b-w1)) (2 ,(hd b-dst-r)))
        (%imms `((3 ,H) (4 ,+eps-1e6-bits+))))
      (if write-d2?
        (pack-gpu-dispatch-256b! t-ref 1 +dev-disp-tg+ p-rtri B 1 1 256 1 1
          `((0 ,(hd b-dst-r)) (1 ,(hd b-rs)) (2 ,(hd b-wm)) (3 ,(hd b-wd))
            (4 ,(hd b-hr-r)) (5 ,(hd b-ym-r)) (6 ,(hd b-yd-r)))
          (%imms `((7 . ,rp))))
        (pack-gpu-dispatch-256b! t-ref 1 +dev-disp-tg+ p-rdual B 1 1 256 1 1
          `((0 ,(hd b-dst-r)) (1 ,(hd b-rs)) (2 ,(hd b-wm))
            (3 ,(hd b-hr-r)) (4 ,(hd b-ym-r)))
          (%imms `((5 . ,rp)))))
      ;; Fused Pattern 6b: single `mg_rmsnorm_add_router_tri_norm_b` dispatch
      (pack-gpu-dispatch-256b! t-fus 0 +dev-disp-tg+ p-fused B 1 1 256 1 1
        `((0 ,(hd b-src)) (1 ,(hd b-w1)) (2 ,(hd b-dst-f))
          (3 ,(hd b-rs)) (4 ,(hd b-wm)) (5 ,(hd b-wd))
          (6 ,(hd b-hr-f)) (7 ,(hd b-ym-f)) (8 ,(hd b-yd-f)))
        (%imms `((9 . ,rp) (10 ,+eps-1e6-bits+) (11 ,(if write-d2? 1 0)))))
      (let ((tk1 (gpu-prog-submit-tape! prog t-ref 2 0))
            (tk2 (gpu-prog-submit-tape! prog t-fus 1 0)))
        (gpu-prog-wait-ticket! prog tk1)
        (gpu-prog-wait-ticket! prog tk2)
        (gpu-prog-release-tickets! prog))
      (let ((o-dst-r (make-f32vector bh-n 0.0)) (o-dst-f (make-f32vector bh-n 0.0))
            (o-hr-r  (make-f32vector bh-n 0.0)) (o-hr-f  (make-f32vector bh-n 0.0))
            (o-ym-r  (make-f32vector bh-n 0.0)) (o-ym-f  (make-f32vector bh-n 0.0))
            (o-yd-r  (make-f32vector bh-n 0.0)) (o-yd-f  (make-f32vector bh-n 0.0)))
        (gpu-prog-read-f32! prog b-dst-r 0 o-dst-r bh-n)
        (gpu-prog-read-f32! prog b-dst-f 0 o-dst-f bh-n)
        (gpu-prog-read-f32! prog b-hr-r  0 o-hr-r  bh-n)
        (gpu-prog-read-f32! prog b-hr-f  0 o-hr-f  bh-n)
        (gpu-prog-read-f32! prog b-ym-r  0 o-ym-r  bh-n)
        (gpu-prog-read-f32! prog b-ym-f  0 o-ym-f  bh-n)
        (gpu-prog-read-f32! prog b-yd-r  0 o-yd-r  bh-n)
        (gpu-prog-read-f32! prog b-yd-f  0 o-yd-f  bh-n)
        (let ((e-dst (%f32-max-abs-err o-dst-r o-dst-f bh-n))
              (e-hr  (%f32-max-abs-err o-hr-r  o-hr-f  bh-n))
              (e-ym  (%f32-max-abs-err o-ym-r  o-ym-f  bh-n))
              (e-yd  (%f32-max-abs-err o-yd-r  o-yd-f  bh-n))
              (b-ok? (and (%f32-all-bit-equal? o-dst-r o-dst-f bh-n)
                          (%f32-all-bit-equal? o-hr-r  o-hr-f  bh-n)
                          (%f32-all-bit-equal? o-ym-r  o-ym-f  bh-n)
                          (%f32-all-bit-equal? o-yd-r  o-yd-f  bh-n))))
          (values (flmax (flmax e-dst e-hr) (flmax e-ym e-yd)) b-ok?)))
      (finally
        (for-each (lambda (b) (when (fx>= b 0) (gpu-prog-free-buf! prog b)))
                  (list b-src b-w1 b-rs b-wm b-wd
                        b-dst-r b-hr-r b-ym-r b-yd-r
                        b-dst-f b-hr-f b-ym-f b-yd-f))))))

;; Warm interleaved A/B live Metal 3 benchmark: 30L Gemma-4-26B (`H = 3840`).
(def (%run-live-pattern6b-bench! prog p-rnadd p-rtri p-fused (H : :fixnum) (B : :fixnum) (n-layers : :fixnum))
  (let* ((bh-n   (fx* B H))
         (v-src  (make-f32vector bh-n 0.0))
         (v-w    (make-f32vector H 0.5))
         (_f1    (%fill-det-f32! v-src 991 0.5))
         (b-src  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-dst  (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-w1   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-rs   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-wm   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-wd   (gpu-prog-alloc-raw-buf! prog (fx* H 4)))
         (b-hr   (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-ym   (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (b-yd   (gpu-prog-alloc-raw-buf! prog (fx* bh-n 4)))
         (hd     (lambda (id) (bitwise-ior +dev-buf-device+ id)))
         (rp     (list H 128 8 3 +eps-1e6-bits+))
         (nd-ref (fx* n-layers 2))
         (nd-fus n-layers)
         (t-ref  (make-u8vector (fx* nd-ref +dev-disp-bytes+) 0))
         (t-fus  (make-u8vector (fx* nd-fus +dev-disp-bytes+) 0)))
    (try
      (gpu-prog-write-f32! prog b-src 0 v-src bh-n)
      (gpu-prog-write-f32! prog b-dst 0 v-src bh-n)
      (gpu-prog-write-f32! prog b-w1  0 v-w H)
      (gpu-prog-write-f32! prog b-rs  0 v-w H)
      (gpu-prog-write-f32! prog b-wm  0 v-w H)
      (gpu-prog-write-f32! prog b-wd  0 v-w H)
      (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
        (pack-gpu-dispatch-256b! t-ref (fx* l 2) +dev-disp-tg+ p-rnadd B 1 1 256 1 1
          `((0 ,(hd b-src)) (1 ,(hd b-w1)) (2 ,(hd b-dst)))
          (%imms `((3 ,H) (4 ,+eps-1e6-bits+))))
        (pack-gpu-dispatch-256b! t-ref (fx+ (fx* l 2) 1) +dev-disp-tg+ p-rtri B 1 1 256 1 1
          `((0 ,(hd b-dst)) (1 ,(hd b-rs)) (2 ,(hd b-wm)) (3 ,(hd b-wd))
            (4 ,(hd b-hr)) (5 ,(hd b-ym)) (6 ,(hd b-yd)))
          (%imms `((7 . ,rp))))
        (pack-gpu-dispatch-256b! t-fus l +dev-disp-tg+ p-fused B 1 1 256 1 1
          `((0 ,(hd b-src)) (1 ,(hd b-w1)) (2 ,(hd b-dst))
            (3 ,(hd b-rs)) (4 ,(hd b-wm)) (5 ,(hd b-wd))
            (6 ,(hd b-hr)) (7 ,(hd b-ym)) (8 ,(hd b-yd)))
          (%imms `((9 . ,rp) (10 ,+eps-1e6-bits+) (11 1)))))
      (let ((run1! (lambda (tape nd)
                     (let* ((t0 (host-clock-now-s))
                            (tk (gpu-prog-submit-tape! prog tape nd 0)))
                       (gpu-prog-wait-ticket! prog tk)
                       (gpu-prog-release-tickets! prog)
                       (fl* (fl- (host-clock-now-s) t0) 1e6)))))
        ;; Warmup
        (do ((w 0 (fx+ w 1))) ((fx>= w 4))
          (run1! t-ref nd-ref)
          (run1! t-fus nd-fus))
        ;; Interleaved A/B/B/A timed rounds
        (let ((ref-us '()) (fus-us '()))
          (do ((r 0 (fx+ r 1))) ((fx>= r 8))
            (if (even? r)
              (begin
                (set! ref-us (cons (run1! t-ref nd-ref) ref-us))
                (set! fus-us (cons (run1! t-fus nd-fus) fus-us)))
              (begin
                (set! fus-us (cons (run1! t-fus nd-fus) fus-us))
                (set! ref-us (cons (run1! t-ref nd-ref) ref-us)))))
          (let ((med (lambda (xs)
                       (let ((ins (lambda (x sorted)
                                    (let lp ((r sorted))
                                      (if (or (null? r) (fl< x (car r))) (cons x r) (cons (car r) (lp (cdr r))))))))
                         (let* ((s (let lp ((r xs) (acc '())) (if (null? r) acc (lp (cdr r) (ins (car r) acc)))))
                                (v (list->vector s))
                                (m (fxquotient (vector-length v) 2)))
                           (vector-ref v m))))))
            (values (med ref-us) (med fus-us)))))
      (finally
        (for-each (lambda (b) (when (fx>= b 0) (gpu-prog-free-buf! prog b)))
                  (list b-src b-dst b-w1 b-rs b-wm b-wd b-hr b-ym b-yd))))))

(def parallel-ffn-superstage-and-stitched-dag-pbt-test
  (test-suite "Parallel-FFN 4-Op Pattern 6b, Dense||MoE DAG, & Stitched 1-CB Concurrent-DAG PBT"
    (test-case "1. Live Metal 3 0-ULP parity for 4-op mg_rmsnorm_add_router_tri_norm_b (H<=4096 & H>4096, write_d2 in {0,1})"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library)))
        (try
          (check (gpu-prog-load-library! prog 1 msl) => 0)
          (let ((p-rnadd (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_add_b" -1 0 0 0 0))
                (p-rtri  (gpu-prog-resolve-pso! prog 1 "mg_router_tri_norm_b" -1 0 0 0 0))
                (p-rdual (gpu-prog-resolve-pso! prog 1 "mg_router_dual_norm_b" -1 0 0 0 0))
                (p-fused (gpu-prog-resolve-pso! prog 1 "mg_rmsnorm_add_router_tri_norm_b" -1 0 0 0 0)))
            (check (fx>= p-rnadd 0) => #t)
            (check (fx>= p-rtri  0) => #t)
            (check (fx>= p-rdual 0) => #t)
            (check (fx>= p-fused 0) => #t)
            (for-each
              (lambda (cfg)
                (let ((H (car cfg)) (B (cadr cfg)) (wd2? (caddr cfg)))
                  (let-values (((mx-err bit-ok?)
                                (%run-live-pattern6b-parity! prog p-rnadd p-rtri p-rdual p-fused H B wd2?)))
                    (display (string-append "[AM-1-PARITY] H=" (number->string H)
                                            " B=" (number->string B)
                                            " write_d2=" (if wd2? "1" "0")
                                            " max_abs_err=" (number->string mx-err)
                                            " bit_exact=" (if bit-ok? "#t" "#f") "\n"))
                    (check (fl= mx-err 0.0) => #t)
                    (check bit-ok? => #t))))
              '((2560 1 #t)
                (3840 8 #t)
                (3840 8 #f)
                (3840 64 #t)
                (5120 4 #t)))
            ;; Warm interleaved A/B live Metal 3 benchmark on 30L Gemma-4-26B (`H=3840`)
            ;; Compares fused 4-op `Pattern 6b` (`30` dispatches) vs already-fused
            ;; `mg_rmsnorm_add_b + mg_router_tri_norm_b` (`60` dispatches) across
            ;; decode (`B=1`, dispatch-bound), verify (`B=64`, SLC-resident), and prefill (`B=256`, DRAM-bound).
            (for-each
              (lambda (B)
                (let-values (((ref-us fus-us)
                              (%run-live-pattern6b-bench! prog p-rnadd p-rtri p-fused 3840 B 30)))
                  (let ((sp (fl/ ref-us (flmax 1.0 fus-us))))
                    (display (string-append "[AM-1-BENCH] 30L H=3840 B=" (number->string B)
                                            " dispatches=60->30"
                                            " ref_us=" (number->string ref-us)
                                            " fused_us=" (number->string fus-us)
                                            " speedup=" (number->string sp) "x\n"))
                    (check (fl> sp 1.05) => #t))))
              '(1 64 256)))
          (finally (gpu-prog-close! prog)))))

    (test-case "2. 30L Parallel-FFN Gemma-4-26B: Pattern 6b (30/30) + Dense||MoE Concurrent-DAG + Over-RAM rem==3 boundary"
      (let* ((ops  (%build-parallel-ffn-graph 30))
             (nops (vector-length ops))
             (pht  (make-hash-table))
             (lsub (box #f))
             (enc  (%mk-mock-encoder ops pht lsub)))
        (hash-put! pht "mg_rmsnorm_add_router_tri_norm_b" 501)
        (hash-put! pht "mg_router_tri_norm_b" 502)
        (hash-put! pht "mg_router_dual_norm_b" 503)
        (hash-put! pht "mg_rmsnorm_merge_norm_scale_rmsnorm_b" 504)
        (hash-put! pht "mg_rmsnorm_merge_norm_scale_b" 505)
        (hash-put! pht "mg_router_proj_b1" 506)
        (hash-put! pht "mg_router_proj_b" 507)
        (hash-put! pht "mg_router_proj_amx_b" 508)
        (hash-put! pht "mg_router_sel_b" 509)
        ;; 2a. Unfused serial baseline dispatch count (`B = 8`)
        (parameterize ((*graph-tape-enable-concurrent-dag* #f))
          (graph-tape-submit-range-raw! enc 0 nops 8 128 1 0))
        (let ((unfused-nd (cdr (unbox lsub))))
          ;; 2b. Attach SuperstageFusionRewriter (`Pattern 6b` + `Pattern 2b`) + Concurrent-DAG
          (let* ((c4   (create-c4-rewriter-stack))
                 (bank (c4-rewriter-stack-attach-superstage! c4 enc)))
            (check (superstage-fusion-bank? bank) => #t)
            (check (superstage-fusion-bank-plan-rmsnorm-add-rtri bank) => 30)
            ;; Index i+1 still retains Pattern 3b fallback!
            (check (superstage-fusion-bank-plan-router-tri bank) => 30)
            (check (superstage-fusion-bank-plan-rmsnorm-merge-rms bank) => 30)
            (graph-tape-dag-reset-stats! enc)
            (superstage-fusion-bank-reset-stats! bank)
            (parameterize ((*graph-tape-enable-concurrent-dag* #t))
              (graph-tape-submit-range-raw! enc 0 nops 8 128 1 0))
            (let* ((sub      (unbox lsub))
                   (sub-u8   (car sub))
                   (sub-nd   (cdr sub))
                   (nbars    (%count-barriers sub-u8 sub-nd))
                   (dstats   (graph-tape-dag-stats enc))
                   (bsaved   (cdr (assq 'barriers-saved dstats)))
                   (rtri-h   (superstage-fusion-bank-rmsnorm-add-rtri-hits bank))
                   (mrg-h    (superstage-fusion-bank-rmsnorm-merge-rms-hits bank))
                   (dsaved   (superstage-fusion-bank-dispatches-saved bank))
                   (unfused-bars (fx- unfused-nd 1))
                   (tot-saved    (fx- unfused-bars nbars)))
              (display (string-append "[AM-1-DAG-30L] unfused_bars=" (number->string unfused-bars)
                                      " pattern6b_hits=" (number->string rtri-h)
                                      " pattern2b_hits=" (number->string mrg-h)
                                      " sf_dispatches_saved=" (number->string dsaved)
                                      " dag_barriers_emitted=" (number->string nbars)
                                      " dag_barriers_saved=" (number->string bsaved)
                                      " total_barriers_saved=" (number->string tot-saved) "\n"))
              (check rtri-h => 30)
              (check mrg-h  => 30)
              (check (fx>= dsaved 150) => #t) ;; 30*3 (Pattern 6b) + 30*2 (Pattern 2b) = 150!
              ;; Q||K||V (2/layer) + Dense-FFN||Router+MoE (3/layer) >= 150 incremental DAG barriers saved!
              (check (fx>= bsaved 150) => #t)
              (check (fx> (fx* tot-saved 100) (fx* unfused-bars 40)) => #t))
            ;; 2b-decode: At `B = 1`, total barrier savings exceed 50% (`300 / ~573 = 52%+`)!
            (parameterize ((*graph-tape-enable-concurrent-dag* #f))
              (graph-tape-submit-range-raw! enc 0 nops 1 128 1 0))
            (let ((b1-fused-nd (cdr (unbox lsub))))
              (graph-tape-dag-reset-stats! enc)
              (superstage-fusion-bank-reset-stats! bank)
              (parameterize ((*graph-tape-enable-concurrent-dag* #t))
                (graph-tape-submit-range-raw! enc 0 nops 1 128 1 0))
              (let* ((sub1   (unbox lsub))
                     (nb1    (%count-barriers (car sub1) (cdr sub1)))
                     (bs1    (cdr (assq 'barriers-saved (graph-tape-dag-stats enc))))
                     (uf1    (fx+ b1-fused-nd 150))
                     (tsav1  (fx- (fx- uf1 1) nb1)))
                (display (string-append "[AM-1-DAG-30L-B1] unfused_bars=" (number->string (fx- uf1 1))
                                        " dag_barriers_emitted=" (number->string nb1)
                                        " dag_barriers_saved=" (number->string bs1)
                                        " total_barriers_saved=" (number->string tsav1) "\n"))
                (check (fx>= bs1 150) => #t)
                (check tsav1 => 300) ;; 300 / 600 = 50.0% across the 30 transformer layers (49.75% incl. embed+lmhead)
                (check (fx>= (fx* tsav1 100) (fx* (fx- uf1 1) 49)) => #t)))
            ;; 2c. Over-RAM CB A_L boundary (`rem == 3` ending right after `pre_ffw_norm_2` at layer 0)
            ;; Layer 0 starts at op 1; op 8 = RMSNORM_ADD, op 9 = ROUTER_TOPK, op 10 = RMSNORM(b-hm), op 11 = RMSNORM(b-h)
            (superstage-fusion-bank-reset-stats! bank)
            (let-values (((_u nd-al _sr) (graph-tape-compile-or-patch-range! enc 8 11 1 0 #f 0)))
              (check (superstage-fusion-bank-rmsnorm-add-rtri-hits bank) => 1)
              (check (superstage-fusion-bank-dispatches-saved bank) => 2)
              (check nd-al => 3))
            ;; 2d. Sub-range starting at `i + 1` (op 9 = ROUTER_TOPK) falls back cleanly to Pattern 3b!
            (superstage-fusion-bank-reset-stats! bank)
            (let-values (((_u nd-fb _sr) (graph-tape-compile-or-patch-range! enc 9 12 1 0 #f 0)))
              (check (superstage-fusion-bank-router-tri-hits bank) => 1)
              (check nd-fb => 3))))))

    (test-case "3. Stitched 1-CB Concurrent-DAG unification: concurrent-range!, stitched-tape!, & adaptive tail fusion"
      (let* ((ops  (%build-parallel-ffn-graph 30))
             (nops (vector-length ops))
             (pht  (make-hash-table))
             (lsub (box #f))
             (enc  (%mk-mock-encoder ops pht lsub))
             (c4   (create-c4-rewriter-stack))
             (_bk  (c4-rewriter-stack-attach-superstage! c4 enc)))
        (hash-put! pht "mg_rmsnorm_add_router_tri_norm_b" 501)
        (hash-put! pht "mg_rmsnorm_merge_norm_scale_rmsnorm_b" 504)
        (hash-put! pht "mg_router_proj_b1" 506)
        (hash-put! pht "mg_router_proj_b" 507)
        (hash-put! pht "mg_router_proj_amx_b" 508)
        (hash-put! pht "mg_router_sel_b" 509)
        ;; 3a. `graph-tape-compile-or-patch-concurrent-range!` (`exact-lmhead-pruner` & `compiler-hc-mtp` body!)
        (graph-tape-dag-reset-stats! enc)
        (let-values (((body-u8 body-nd _sr conc?)
                      (graph-tape-compile-or-patch-concurrent-range! enc 0 (fx- nops 1) 4 64 #f 0)))
          (check conc? => #t)
          (check (dag-tape-concurrent? body-u8 body-nd) => #t)
          ;; O(1) cache hit on subsequent step with new pos0
          (let-values (((body-u8-2 body-nd-2 _sr2 conc2?)
                        (graph-tape-compile-or-patch-concurrent-range! enc 0 (fx- nops 1) 4 68 #f 0)))
            (check conc2? => #t)
            (check body-nd-2 => body-nd)
            (check (cdr (assq 'conc-hits (graph-tape-dag-stats enc))) => 1))
          ;; Fuse concurrent body + serial 7-dispatch pruner tail via `dag-fuse-adaptive-tapes!`
          (let* ((tail-nd 7)
                 (tail-u8 (make-u8vector (fx* tail-nd +dev-disp-bytes+) 0))
                 (ftape   (make-u8vector (fx* (fx+ body-nd tail-nd 2) +dev-disp-bytes+) 0))
                 (tot-nd  (dag-fuse-adaptive-tapes! ftape body-u8 body-nd conc? tail-u8 tail-nd #f)))
            (check tot-nd => (fx+ body-nd tail-nd)))
          ;; Concurrent MTP bridge framing (`pack-gpu-barrier-256b!` + `tape-record-set-concurrent!`)
          (let ((mtp-u8 (make-u8vector (fx* (fx+ body-nd 3) +dev-disp-bytes+) 0)))
            (subu8vector-move! body-u8 0 (fx* body-nd +dev-disp-bytes+) mtp-u8 0)
            (pack-gpu-barrier-256b! mtp-u8 body-nd)
            (pack-gpu-dispatch-256b! mtp-u8 (fx+ body-nd 1) +dev-disp-tg+ 777 1 1 1 256 1 1 '() '())
            (tape-record-set-concurrent! mtp-u8 (fx+ body-nd 1) #t)
            (pack-gpu-barrier-256b! mtp-u8 (fx+ body-nd 2))
            (check (dag-tape-concurrent? mtp-u8 (fx+ body-nd 3)) => #t)))
        ;; 3b. `graph-tape-compile-stitched-concurrent-tape!` (`expert-slab-prefill-amx-ind` 30L AMX MoE)
        (let* ((m 30)
               (raw-cap 900)
               (raw-u8  (make-u8vector (fx* raw-cap +dev-disp-bytes+) 0))
               (dnodes  (make-vector raw-cap #f))
               (cur     1))
          (pack-gpu-dispatch-256b! raw-u8 0 +dev-disp-use-weights+ 0 0 0 0 0 0 0 '() '())
          (vector-set! dnodes 0 (make-dag-node '() '() #t))
          ;; Stitch 30 layers: [layer-start .. gu-op) + 4 AMX MoE records + [merge-lo .. layer-end)
          (let lp ((l 0) (op-c 0))
            (when (fx< l m)
              (let* ((l0   (fx+ 1 (fx* l 18)))
                     (guop (fx+ l0 14))
                     (mlo  (fx+ l0 16)))
                (let-values (((tu tn _sr) (graph-tape-compile-or-patch-range! enc op-c guop 64 0 #f 0)))
                  (let ((snv (graph-tape-dag-lookup tu)))
                    (subu8vector-move! tu 0 (fx* tn +dev-disp-bytes+) raw-u8 (fx* cur +dev-disp-bytes+))
                    (do ((j 0 (fx+ j 1))) ((fx>= j tn))
                      (vector-set! dnodes (fx+ cur j) (vector-ref snv j)))
                    (set! cur (fx+ cur tn))))
                ;; 4 AMX MoE records (exact Coffman-Bernstein descriptors matching `expert-slab-coalesced-ind.ss`)
                (let ((h-hm 10) (h-id 11) (h-tw 12) (h-ma 13) (h-ym 14) (h-bkt 102) (h-mt 103) (h-pln 101))
                  (pack-gpu-dispatch-256b! raw-u8 cur +dev-disp-tg+ 801 1 1 1 32 1 1 '() '())
                  (vector-set! dnodes cur
                    (make-dag-node (list (make-dag-access h-id 'all) (make-dag-access h-tw 'all) (make-dag-access h-pln 'all))
                                   (list (make-dag-access h-bkt 'all)) #f))
                  (pack-gpu-dispatch-256b! raw-u8 (fx+ cur 1) +dev-disp-indirect+ 802 0 0 0 256 1 1 '() '() h-bkt 48)
                  (vector-set! dnodes (fx+ cur 1)
                    (make-dag-node (list (make-dag-access h-hm 'all) (make-dag-access h-bkt 'all))
                                   (list (make-dag-access h-ma 'all)) #f))
                  (pack-gpu-dispatch-256b! raw-u8 (fx+ cur 2) +dev-disp-indirect+ 803 0 0 0 256 1 1 '() '() h-bkt 36)
                  (vector-set! dnodes (fx+ cur 2)
                    (make-dag-node (list (make-dag-access h-ma 'all) (make-dag-access h-bkt 'all))
                                   (list (make-dag-access h-mt 'all)) #f))
                  (pack-gpu-dispatch-256b! raw-u8 (fx+ cur 3) +dev-disp-threads+ 804 960 64 1 256 1 1 '() '())
                  (vector-set! dnodes (fx+ cur 3)
                    (make-dag-node (list (make-dag-access h-mt 'all) (make-dag-access h-tw 'all))
                                   (list (make-dag-access h-ym 'all)) #f))
                  (set! cur (fx+ cur 4)))
                (lp (fx+ l 1) mlo))))
          (let ((nv (make-vector cur #f)))
            (do ((k 0 (fx+ k 1))) ((fx>= k cur)) (vector-set! nv k (vector-ref dnodes k)))
            (graph-tape-dag-reset-stats! enc)
            (let-values (((cu8 cnd conc?)
                          (graph-tape-compile-stitched-concurrent-tape! enc raw-u8 nv cur)))
              (let ((bsav (cdr (assq 'barriers-saved (graph-tape-dag-stats enc)))))
                (display (string-append "[AM-2-STITCHED-AMX-30L] raw_nd=" (number->string cur)
                                        " conc_nd=" (number->string cnd)
                                        " barriers_saved=" (number->string bsav) "\n"))
                (check conc? => #t)
                (check (dag-tape-concurrent? cu8 cnd) => #t)
                (check (fx>= bsav 120) => #t)))))))

    (test-case "4. Vyzo 26.02 modularization runtime parity smoke (jacobi-lookahead laws-and-pool)"
      (check (dedup-expert-ids '(3 1 3 2 1 5)) => '(3 1 2 5))
      (let ((p   (make-jacobi-ngram-pool-empty 32))
            (seq (s32vector 10 20 30))
            (out (make-s32vector 4 0)))
        (check (jacobi-ngram-pool-insert! p 7 seq 3) => 3)
        (check (jacobi-ngram-pool-probe! p 7 out 4) => 3)
        (check (s32vector-ref out 0) => 10)
        (check (s32vector-ref out 2) => 30)))))
