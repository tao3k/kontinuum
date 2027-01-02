;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. `Pattern 4b` (`PLE_GATE_CONV + HC_GROUP_RMSNORM`, `B < 32`):
;;;      `mg_ple_gate_conv_hc_norm_b` literal `0-ULP` bit-exact parity across F16/F32/BF16,
;;;      `H=2048/5120`, `pos0=0/5/19`, `B=1/4/8`
;;;   2. Live Apple Silicon Metal 3 Warm Interleaved A/B Benchmark
;;;      (41-layer Qwen4 `H=2048, ns=4, dil=4, F16` at `B = 1` and `B = 4`)
;;;   3. 41-Layer Full `HC-4stream` (`Qwen4`) Unified FFN + Cross-Layer `PLE || HC_POST`
;;;      + `B >= 32` `hist_commit || HC_GROUP_RMSNORM` Concurrent-DAG & `pos0`/`B` Template Patching
;;;   4. Over-RAM Adaptive Concurrent-DAG Tail Stitching (`pre-wired` & `per-expert-sliced`)
;;;      and Vyzo `26.02` Split Parity Checks

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b!
                 pack-gpu-barrier-256b! tape-record-set-concurrent! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-fuse-adaptive-tapes! dag-tape-concurrent?)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-multiquant-tiles
                 emit-per-expert-sliced-moe-multiquant-tiles-ast)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-write-u32! gpu-prog-read-f32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-compile-or-patch-range!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-dag-stats
                 graph-tape-dag-reset-stats!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank?
                 superstage-fusion-bank-discover!
                 superstage-fusion-bank-any-plan?
                 superstage-fusion-bank-reset-stats!
                 superstage-fusion-bank-plan-ple-hc-norm
                 superstage-fusion-bank-plan-hc-post-norm
                 superstage-fusion-bank-plan-gdn-conv-l2
                 superstage-fusion-bank-ple-hc-norm-hits
                 superstage-fusion-bank-hc-post-norm-hits
                 superstage-fusion-bank-gdn-conv-l2-hits
                 superstage-fusion-bank-dispatches-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-attach-superstage!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver-core
                 pre-wired-expert-slab-driver?
                 pre-wired-expert-slab-driver-create)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-session
                 mtp-effective-verify-cap
                 mtp-overram-verify-cap
                 mtp-overram-b2-turn-admissible?
                 overram-wave-roi-cold?))

(export hc4stream-ple-superstage-and-overram-dag-pbt-test)

(def +eps-1e6-bits+ #x358637BD)

(def (%imms pairs)
  (map (lambda (p) (list (car p) (u32s->u8v-le (cdr p)))) pairs))

(def (%mk-op kind bufs ws ts us fs (s0 0))
  (let ((v (make-u32vector +gpu-op-meta-u32s+ 0)))
    (u32vector-set! v 0 kind)
    (let lp ((xs bufs) (k 1))
      (when (and (pair? xs) (fx< k 9)) (u32vector-set! v k (car xs)) (lp (cdr xs) (fx+ k 1))))
    (do ((k (fx+ 1 (length bufs)) (fx+ k 1))) ((fx>= k 9)) (u32vector-set! v k #xFFFFFFFF))
    (let lp ((xs ws) (k 9))
      (when (and (pair? xs) (fx< k 17)) (u32vector-set! v k (car xs)) (lp (cdr xs) (fx+ k 1))))
    (do ((k (fx+ 9 (length ws)) (fx+ k 1))) ((fx>= k 17)) (u32vector-set! v k #xFFFFFFFF))
    (let lp ((xs ts) (k 17))
      (when (and (pair? xs) (fx< k 25)) (u32vector-set! v k (car xs)) (lp (cdr xs) (fx+ k 1))))
    (let lp ((xs us) (k 25))
      (when (and (pair? xs) (fx< k 33)) (u32vector-set! v k (car xs)) (lp (cdr xs) (fx+ k 1))))
    (let lp ((xs fs) (k 33))
      (when (and (pair? xs) (fx< k 37)) (u32vector-set! v k (car xs)) (lp (cdr xs) (fx+ k 1))))
    (u32vector-set! v 37 s0)
    v))

(def (%fill-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF))
               (r  (fl- (fl/ (exact->inexact (bitwise-and nx #xFFFF)) 32768.0) 1.0)))
          (f32vector-set! v i (fl* r scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%fill-f32-pos n seed base span)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let* ((nx (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF))
               (r  (fl/ (exact->inexact (bitwise-and nx #xFFFF)) 65536.0)))
          (f32vector-set! v i (fl+ base (fl* r span)))
          (lp (fx+ i 1) nx))))
    v))

;; Pack deterministic non-trivial F16 (`wct=1`) or BF16 (`wct=30`) pairs into u32vector.
(def (%fill-16bit-u32 n-elems seed bf16?)
  (let* ((n-u32 (fxquotient (fx+ n-elems 1) 2))
         (v     (make-u32vector n-u32 0))
         (tbl   (if bf16?
                  '#(#x3E80 #xBE40 #x3F00 #xBF00 #x3E00 #xBD80 #x3EC0 #xBE80)
                  '#(#x3400 #xB200 #x3800 #xB800 #x3000 #xAE00 #x3600 #xB400))))
    (let lp ((i 0) (st seed))
      (when (fx< i n-u32)
        (let* ((n1 (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF))
               (n2 (bitwise-and (+ (* n1 1103515245) 12345) #x7FFFFFFF))
               (h0 (vector-ref tbl (bitwise-and (arithmetic-shift n1 -8) 7)))
               (h1 (vector-ref tbl (bitwise-and (arithmetic-shift n2 -8) 7))))
          (u32vector-set! v i (bitwise-ior h0 (arithmetic-shift h1 16)))
          (lp (fx+ i 1) n2))))
    v))

(def (%max-abs-err (a : :f32vector) (b : :f32vector))
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n) mx
        (lp (fx+ i 1) (flmax mx (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

(def (%median-fl lst)
  (let* ((v (list->vector lst))
         (n (vector-length v)))
    (do ((i 1 (fx+ i 1))) ((fx>= i n))
      (let ((key (vector-ref v i)))
        (let lp ((j (fx- i 1)))
          (if (and (fx>= j 0) (fl> (vector-ref v j) key))
            (begin (vector-set! v (fx+ j 1) (vector-ref v j)) (lp (fx- j 1)))
            (vector-set! v (fx+ j 1) key)))))
    (if (fx= n 0) 0.0 (vector-ref v (fxquotient n 2)))))

(def (%submit-and-wait! prog tape nd)
  (let ((tk (gpu-prog-submit-tape! prog tape nd 0)))
    (gpu-prog-wait-ticket! prog tk)
    (gpu-prog-release-tickets! prog)))

(def (%verify-ple-gate-conv-hc-norm-parity!
       prog p-ple p-hc p-fused B H ns dil pos0 wct)
  (let* ((CH     (fx* ns H))
         (ring   (fx+ (fx* 3 dil) 1))
         (n-h4   (fx* B CH))
         (n-v    (fx* B H))
         (n-hst  (fx* ring CH))
         (n-wcv  (fx* CH 4))
         (h4-0   (%fill-f32 n-h4 101 0.8))
         (k-0    (%fill-f32 n-h4 202 0.7))
         (v-0    (%fill-f32 n-v  303 0.6))
         (hst-0  (%fill-f32 n-hst 404 0.5))
         (w-nq   (%fill-f32-pos CH 505 0.5 1.0))
         (w-nk   (%fill-f32-pos CH 606 0.5 1.0))
         (w-nc   (%fill-f32-pos CH 707 0.5 1.0))
         (w-hc   (%fill-f32-pos CH 808 0.5 1.0))
         (b-h4a  (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-h4b  (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* n-v 4) 0))
         (b-wnq  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wnk  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wnc  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wcv  (gpu-prog-alloc-raw-buf! prog (fx* n-wcv (if (fx= wct 0) 4 2)) 0))
         (b-hsta (gpu-prog-alloc-raw-buf! prog (fx* n-hst 4) 0))
         (b-hstb (gpu-prog-alloc-raw-buf! prog (fx* n-hst 4) 0))
         (b-whc  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-hha  (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-hhb  (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (hd     (lambda (id) (bitwise-ior +dev-buf-device+ id)))
         (ta     (make-u8vector (fx* 2 +dev-disp-bytes+) 0))
         (tb     (make-u8vector +dev-disp-bytes+ 0)))
    (gpu-prog-write-f32! prog b-h4a 0 h4-0 n-h4)
    (gpu-prog-write-f32! prog b-h4b 0 h4-0 n-h4)
    (gpu-prog-write-f32! prog b-k   0 k-0  n-h4)
    (gpu-prog-write-f32! prog b-v   0 v-0  n-v)
    (gpu-prog-write-f32! prog b-wnq 0 w-nq CH)
    (gpu-prog-write-f32! prog b-wnk 0 w-nk CH)
    (gpu-prog-write-f32! prog b-wnc 0 w-nc CH)
    (gpu-prog-write-f32! prog b-hsta 0 hst-0 n-hst)
    (gpu-prog-write-f32! prog b-hstb 0 hst-0 n-hst)
    (gpu-prog-write-f32! prog b-whc 0 w-hc CH)
    (if (fx= wct 0)
      (gpu-prog-write-f32! prog b-wcv 0 (%fill-f32 n-wcv 909 0.5) n-wcv)
      (let ((u (%fill-16bit-u32 n-wcv 909 (fx= wct 30))))
        (gpu-prog-write-u32! prog b-wcv 0 u (u32vector-length u))))
    ;; Reference: standalone `mg_ple_gate_and_conv_b` + `mg_hc_group_rmsnorm_b`
    (pack-gpu-dispatch-256b! ta 0 +dev-disp-tg+ p-ple ns 1 1 256 1 1
      `((0 ,(hd b-h4a)) (1 ,(hd b-k)) (2 ,(hd b-v)) (3 ,(hd b-wnq))
        (4 ,(hd b-wnk)) (5 ,(hd b-wnc)) (6 ,(hd b-wcv)) (7 ,(hd b-hsta)))
      (%imms `((8 ,H) (9 ,pos0) (10 ,ns) (11 ,dil) (12 ,B) (13 ,+eps-1e6-bits+) (14 ,wct))))
    (pack-gpu-dispatch-256b! ta 1 +dev-disp-tg+ p-hc ns B 1 256 1 1
      `((0 ,(hd b-h4a)) (1 ,(hd b-whc)) (2 ,(hd b-hha)))
      (%imms `((3 ,H) (4 ,ns) (5 ,+eps-1e6-bits+))))
    (%submit-and-wait! prog ta 2)
    ;; Fused Pattern 4b (`B < 32`): single dispatch `mg_ple_gate_conv_hc_norm_b`
    (pack-gpu-dispatch-256b! tb 0 +dev-disp-tg+ p-fused ns 1 1 256 1 1
      `((0 ,(hd b-h4b)) (1 ,(hd b-k)) (2 ,(hd b-v)) (3 ,(hd b-wnq))
        (4 ,(hd b-wnk)) (5 ,(hd b-wnc)) (6 ,(hd b-wcv)) (7 ,(hd b-hstb))
        (8 ,(hd b-whc)) (9 ,(hd b-hhb)))
      (%imms `((10 ,H) (11 ,pos0) (12 ,ns) (13 ,dil) (14 ,B) (15 ,+eps-1e6-bits+) (16 ,wct))))
    (%submit-and-wait! prog tb 1)
    (let ((rh4a (make-f32vector n-h4 0.0)) (rh4b (make-f32vector n-h4 0.0))
          (rhha (make-f32vector n-h4 0.0)) (rhhb (make-f32vector n-h4 0.0))
          (rhsa (make-f32vector n-hst 0.0)) (rhsb (make-f32vector n-hst 0.0)))
      (gpu-prog-read-f32! prog b-h4a 0 rh4a n-h4)
      (gpu-prog-read-f32! prog b-h4b 0 rh4b n-h4)
      (gpu-prog-read-f32! prog b-hha 0 rhha n-h4)
      (gpu-prog-read-f32! prog b-hhb 0 rhhb n-h4)
      (gpu-prog-read-f32! prog b-hsta 0 rhsa n-hst)
      (gpu-prog-read-f32! prog b-hstb 0 rhsb n-hst)
      (for-each (lambda (id) (gpu-prog-free-buf! prog id))
        (list b-h4a b-h4b b-k b-v b-wnq b-wnk b-wnc b-wcv b-hsta b-hstb b-whc b-hha b-hhb))
      (values (%max-abs-err rh4a rh4b) (f32-bit-equal? rh4a rh4b)
              (%max-abs-err rhha rhhb) (f32-bit-equal? rhha rhhb)
              (%max-abs-err rhsa rhsb) (f32-bit-equal? rhsa rhsb)))))

(def (%bench-41l-ple-hc-norm! prog p-ple p-hc p-f-gc B)
  (let* ((nl     41) (H 2048) (ns 4) (dil 4) (CH (fx* ns H)) (pos0 32)
         (ring   (fx+ (fx* 3 dil) 1))
         (n-h4   (fx* B CH)) (n-v (fx* B H)) (n-hst (fx* ring CH)) (n-wcv (fx* CH 4))
         (b-h4   (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-k    (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (b-v    (gpu-prog-alloc-raw-buf! prog (fx* n-v 4) 0))
         (b-wnq  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wnk  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wnc  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-wcv  (gpu-prog-alloc-raw-buf! prog (fx* n-wcv 2) 0))
         (b-hst  (gpu-prog-alloc-raw-buf! prog (fx* n-hst 4) 0))
         (b-whc  (gpu-prog-alloc-raw-buf! prog (fx* CH 4) 0))
         (b-hh   (gpu-prog-alloc-raw-buf! prog (fx* n-h4 4) 0))
         (hd     (lambda (id) (bitwise-ior +dev-buf-device+ id)))
         (nd-b   (fx* nl 2))
         (nd-f   nl)
         (tb     (make-u8vector (fx* nd-b +dev-disp-bytes+) 0))
         (tf     (make-u8vector (fx* nd-f +dev-disp-bytes+) 0)))
    (gpu-prog-write-f32! prog b-h4  0 (%fill-f32 n-h4 11 0.5) n-h4)
    (gpu-prog-write-f32! prog b-k   0 (%fill-f32 n-h4 22 0.5) n-h4)
    (gpu-prog-write-f32! prog b-v   0 (%fill-f32 n-v  33 0.5) n-v)
    (gpu-prog-write-f32! prog b-wnq 0 (%fill-f32-pos CH 44 0.5 1.0) CH)
    (gpu-prog-write-f32! prog b-wnk 0 (%fill-f32-pos CH 55 0.5 1.0) CH)
    (gpu-prog-write-f32! prog b-wnc 0 (%fill-f32-pos CH 66 0.5 1.0) CH)
    (gpu-prog-write-f32! prog b-hst 0 (%fill-f32 n-hst 77 0.4) n-hst)
    (gpu-prog-write-f32! prog b-whc 0 (%fill-f32-pos CH 88 0.5 1.0) CH)
    (let ((u (%fill-16bit-u32 n-wcv 99 #f)))
      (gpu-prog-write-u32! prog b-wcv 0 u (u32vector-length u)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl))
      (let ((bi (fx* l 2)))
        (pack-gpu-dispatch-256b! tb bi +dev-disp-tg+ p-ple ns 1 1 256 1 1
          `((0 ,(hd b-h4)) (1 ,(hd b-k)) (2 ,(hd b-v)) (3 ,(hd b-wnq))
            (4 ,(hd b-wnk)) (5 ,(hd b-wnc)) (6 ,(hd b-wcv)) (7 ,(hd b-hst)))
          (%imms `((8 ,H) (9 ,pos0) (10 ,ns) (11 ,dil) (12 ,B) (13 ,+eps-1e6-bits+) (14 1))))
        (pack-gpu-dispatch-256b! tb (fx+ bi 1) +dev-disp-tg+ p-hc ns B 1 256 1 1
          `((0 ,(hd b-h4)) (1 ,(hd b-whc)) (2 ,(hd b-hh)))
          (%imms `((3 ,H) (4 ,ns) (5 ,+eps-1e6-bits+))))
        (pack-gpu-dispatch-256b! tf l +dev-disp-tg+ p-f-gc ns 1 1 256 1 1
          `((0 ,(hd b-h4)) (1 ,(hd b-k)) (2 ,(hd b-v)) (3 ,(hd b-wnq))
            (4 ,(hd b-wnk)) (5 ,(hd b-wnc)) (6 ,(hd b-wcv)) (7 ,(hd b-hst))
            (8 ,(hd b-whc)) (9 ,(hd b-hh)))
          (%imms `((10 ,H) (11 ,pos0) (12 ,ns) (13 ,dil) (14 ,B) (15 ,+eps-1e6-bits+) (16 1))))))
    (do ((w 0 (fx+ w 1))) ((fx>= w 6))
      (%submit-and-wait! prog tb nd-b)
      (%submit-and-wait! prog tf nd-f))
    (let ((b-us '()) (f-us '()))
      (do ((r 0 (fx+ r 1))) ((fx>= r 24))
        (if (fx= (fxand r 1) 0)
          (let* ((t0 (host-clock-now-s)) (_ (%submit-and-wait! prog tb nd-b)) (t1 (host-clock-now-s))
                 (t2 (host-clock-now-s)) (_ (%submit-and-wait! prog tf nd-f)) (t3 (host-clock-now-s)))
            (set! b-us (cons (fl* (fl- t1 t0) 1e6) b-us))
            (set! f-us (cons (fl* (fl- t3 t2) 1e6) f-us)))
          (let* ((t2 (host-clock-now-s)) (_ (%submit-and-wait! prog tf nd-f)) (t3 (host-clock-now-s))
                 (t0 (host-clock-now-s)) (_ (%submit-and-wait! prog tb nd-b)) (t1 (host-clock-now-s)))
            (set! f-us (cons (fl* (fl- t3 t2) 1e6) f-us))
            (set! b-us (cons (fl* (fl- t1 t0) 1e6) b-us)))))
      (for-each (lambda (id) (gpu-prog-free-buf! prog id))
        (list b-h4 b-k b-v b-wnq b-wnk b-wnc b-wcv b-hst b-whc b-hh))
      (let* ((mb (%median-fl b-us)) (mf (%median-fl f-us)))
        (values mb mf (fl/ mb (flmax 1.0 mf)))))))

;; Faithful 41-layer `HC-4stream` (`Qwen4`) synthetic graph matching `%compile-hc-hybrid-graph!`:
;; 30 GDN layers + 11 Full-Attn layers, PLE on every layer, unified `shexp GLU_LINEAR` before
;; `MOE_GU`, `Pattern 4b` pre-attn, `Pattern 4` mid-layer, and non-fence end-of-layer `HC_POST_INJECT`.
(def (%build-synthetic-41l-hc4stream-ops (n-layers : :fixnum))
  (let ((ops '()) (H 2048) (ns 4) (CH 8192) (lr 32) (dil 4)
        (E 256) (K 8) (moe-ff 512) (sh-ff 512)
        (nk 16) (nv 32) (dk 128) (nq 16) (nkv 2) (hd 256)
        (b-h4 10) (b-hh 11) (b-act 12) (b-alpha 13) (b-x 14) (b-y 15)
        (b-ple-e 16) (b-ple-k 17) (b-ple-v 18) (b-ple-h 19)
        (b-qg 20) (b-ba 21) (b-gdn-y 22) (b-k 23) (b-v 24) (b-ao 25)
        (b-ids 26) (b-tw 27) (b-shg 28) (b-ma 29) (b-sha 30)
        (gdn-ch 8192) (gdn-tot 12288))
    (def (emit! o) (set! ops (cons o ops)))
    (emit! (%mk-op 0 (list b-h4) '(0) '(2) (list H ns) '(1065353216)))
    (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
      (let* ((wb     (fx+ 10 (fx* l 32)))
             (is-rec (not (fx= (fxmodulo l 4) 3)))
             (b-st-s (fx+ 100 (fx* l 4)))
             (b-st-c (fx+ 101 (fx* l 4)))
             (b-kv-k (fx+ 102 (fx* l 4)))
             (b-kv-v (fx+ 103 (fx* l 4))))
        ;; PLE projections + PLE_GATE_CONV
        (emit! (%mk-op 4 (list b-ple-e b-ple-k) (list wb) '(8) (list CH H 0) '()))
        (emit! (%mk-op 4 (list b-ple-e b-ple-v) (list (fx+ wb 1)) '(8) (list H H 0) '()))
        (emit! (%mk-op 16 (list b-h4 b-ple-k b-ple-v b-ple-h)
                       (list (fx+ wb 2) (fx+ wb 3) (fx+ wb 4) (fx+ wb 5))
                       '(0 0 0 1) (list H ns dil) (list +eps-1e6-bits+)))
        ;; HC pre-attn
        (emit! (%mk-op 12 (list b-h4 b-hh) (list (fx+ wb 6)) '(0) (list H ns) (list +eps-1e6-bits+)))
        (emit! (%mk-op 13 (list b-hh b-act b-alpha) (list (fx+ wb 7)) '(8) (list (fx+ lr ns) CH lr) '(#x3E800000)))
        (emit! (%mk-op 14 (list b-act b-hh b-x) (list (fx+ wb 8)) '(14) (list H lr ns) '()))
        (if is-rec
          (begin
            (emit! (%mk-op 4 (list b-x b-qg) (list (fx+ wb 9)) '(8) (list gdn-tot H 0) '()))
            (emit! (%mk-op 4 (list b-x b-ba) (list (fx+ wb 10)) '(8) (list (fx* 2 nv) H 0) '()))
            (emit! (%mk-op 17 (list b-qg b-st-c) (list (fx+ wb 11)) '(0) (list gdn-ch) '() (fx* gdn-tot 4)))
            (emit! (%mk-op 18 (list b-qg) '() '() (list nk dk) (list +eps-1e6-bits+) (fx* gdn-tot 4)))
            (emit! (%mk-op 19 (list b-qg b-ba b-st-s b-gdn-y)
                           (list (fx+ wb 12) (fx+ wb 13) (fx+ wb 14)) '(0 0 0)
                           (list nk nv dk 0) (list +eps-1e6-bits+)))
            (emit! (%mk-op 4 (list b-gdn-y b-y) (list (fx+ wb 15)) '(8) (list H (fx* nv dk) 0) '())))
          (begin
            (emit! (%mk-op 4 (list b-x b-qg) (list (fx+ wb 9)) '(8) (list (fx* 2 nq hd) H 0) '()))
            (emit! (%mk-op 4 (list b-x b-k)  (list (fx+ wb 10)) '(8) (list (fx* nkv hd) H 0) '()))
            (emit! (%mk-op 4 (list b-x b-v)  (list (fx+ wb 11)) '(8) (list (fx* nkv hd) H 0) '()))
            (emit! (%mk-op 6 (list b-qg b-k b-v b-kv-k b-kv-v)
                           (list (fx+ wb 12) (fx+ wb 13)) '(0 0) (list nq nkv hd 64 0 21) (list #x4B189680 +eps-1e6-bits+)))
            (emit! (%mk-op 7 (list b-qg b-kv-k b-kv-v b-ao) '() '() (list nq nkv hd 0 1) '(#x3D800000)))
            (emit! (%mk-op 4 (list b-ao b-y) (list (fx+ wb 14)) '(8) (list H (fx* nq hd) 0) '()))))
        ;; Mid-layer HC_POST_INJECT + HC_GROUP_RMSNORM (-> Pattern 4!)
        (emit! (%mk-op 15 (list b-h4 b-y b-alpha) '() '() (list H ns) '()))
        (emit! (%mk-op 12 (list b-h4 b-hh) (list (fx+ wb 16)) '(0) (list H ns) (list +eps-1e6-bits+)))
        (emit! (%mk-op 13 (list b-hh b-act b-alpha) (list (fx+ wb 17)) '(8) (list (fx+ lr ns) CH lr) '(#x3E800000)))
        (emit! (%mk-op 14 (list b-act b-hh b-x) (list (fx+ wb 18)) '(14) (list H lr ns) '()))
        ;; Unified Canonical FFN: ROUTER_TOPK + GLU_LINEAR(shexp) + MOE_GU + MOE_DOWN_ACC + SHEXP_DOWN_ADD
        (emit! (%mk-op 8 (list b-x b-ids b-tw b-shg)
                       (list (fx+ wb 19) #xFFFFFFFF #xFFFFFFFF (fx+ wb 20)) '(0 0 0 0)
                       (list H E K 4) (list +eps-1e6-bits+)))
        (emit! (%mk-op 5 (list b-x b-sha) (list (fx+ wb 21) (fx+ wb 22)) '(8 8) (list sh-ff H 1) '()))
        (emit! (%mk-op 9 (list b-x b-ids b-ma) (list (fx+ wb 23) (fx+ wb 24)) '(12 12) (list H moe-ff K 1) '()))
        (emit! (%mk-op 10 (list b-ma b-ids b-tw b-y) (list (fx+ wb 25)) '(12) (list H moe-ff K) '()))
        (emit! (%mk-op 11 (list b-sha b-shg b-y) (list (fx+ wb 26)) '(8) (list H sh-ff) '()))
        ;; End-of-layer HC_POST_INJECT (exact non-fence -> overlaps next layer ple_key || ple_value!)
        (emit! (%mk-op 15 (list b-h4 b-y b-alpha) '() '() (list H ns) '()))))
    ;; Output HC collapse
    (emit! (%mk-op 12 (list b-h4 b-hh) '(2000) '(0) (list H ns) (list +eps-1e6-bits+)))
    (list->vector (reverse ops))))

(def (%make-synth-encoder ops)
  (let ((nops    (vector-length ops))
        (pso-map (make-hash-table))
        (nxt-pso 100)
        (rt-bufs '#(900 901 902 903 904 905 906 907 908)))
    (new-graph-tape-encoder
      nops
      (lambda (i dst)
        (let ((src (vector-ref ops i)))
          (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
            (u32vector-set! dst k (u32vector-ref src k)))))
      (lambda (_slot name _c0 _c1 _c2 _c3 _c4)
        (or (hash-get pso-map name)
            (let ((id nxt-pso))
              (set! nxt-pso (fx+ nxt-pso 1))
              (hash-put! pso-map name id)
              id)))
      (lambda (_u _nd _mr) 0)
      (lambda (ws4)
        (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0)
        (u32vector-set! ws4 2 0) (u32vector-set! ws4 3 0))
      DispatchPolicy.
      (lambda () rt-bufs))))

(def hc4stream-ple-superstage-and-overram-dag-pbt-test
  (test-suite "HC-4stream Pattern 4b PLE+HC-Norm Super-Stage, Cross-Layer DAG, and Over-RAM Adaptive Fusion"

    (test-case "G1: Live Metal 3 0-ULP bit-exact parity & warm A/B speedup for Pattern 4b (B<32, F16/F32/BF16, H=2048/5120)"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library))
             (ok   (gpu-prog-load-library! prog 1 msl))
             (p-ple   (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_b" -1 0 0 0 0))
             (p-hc    (gpu-prog-resolve-pso! prog 1 "mg_hc_group_rmsnorm_b" -1 0 0 0 0))
             (p-f-gc  (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_conv_hc_norm_b" -1 0 0 0 0)))
        (check (fx= ok 0) => #t)
        (check (fx>= p-ple 0) => #t)
        (check (fx>= p-hc 0) => #t)
        (check (fx>= p-f-gc 0) => #t)
        ;; B < 32 configs: F16, F32 multi-token pos0=5, BF16 fallback, H=5120 wide, B=8 spec-verify
        (for-each
          (lambda (cfg)
            (let-values (((eh4 bh4 ehh bhh ehst bhst)
                          (%verify-ple-gate-conv-hc-norm-parity!
                            prog p-ple p-hc p-f-gc
                            (list-ref cfg 0) (list-ref cfg 1) (list-ref cfg 2)
                            (list-ref cfg 3) (list-ref cfg 4) (list-ref cfg 5))))
              (displayln "G1 B<32 " cfg " -> h4_err=" eh4 " bit=" bh4 " hh_err=" ehh " bit=" bhh " hst_bit=" bhst)
              (check (fl= eh4 0.0) => #t)
              (check bh4 => #t)
              (check (fl= ehh 0.0) => #t)
              (check bhh => #t)
              (check (fl= ehst 0.0) => #t)
              (check bhst => #t)))
          '((1 2048 4 4 19 1)
            (4 2048 4 4 5  0)
            (8 2048 4 4 0  1)
            (1 2048 4 4 19 30)
            (1 5120 2 4 19 1)))
        ;; G2a: Live Metal 3 41-layer Qwen4 warm interleaved A/B benchmark (B=1 & B=2 dispatch-bound decode)
        (for-each
          (lambda (B)
            (let-values (((mb mf sp)
                          (%bench-41l-ple-hc-norm! prog p-ple p-hc p-f-gc B)))
              (displayln "G2a LIVE_METAL3_41L_PLE_HC_NORM B=" B
                         " base_us=" mb " fused_us=" mf " speedup=" sp "x")
              (check (fl> sp 1.05) => #t)))
          '(1 2))
        (gpu-prog-close! prog)))

    (test-case "G2b: 41L HC-4stream full-graph Pattern 4b + Pattern 4 + shexp||Router/MoE + PLE||HC_POST DAG"
      (let* ((ops   (%build-synthetic-41l-hc4stream-ops 41))
             (nops  (vector-length ops))
             (enc-b (%make-synth-encoder ops))
             (enc-f (%make-synth-encoder ops))
             (stk   (create-c4-rewriter-stack))
             (bank  (c4-rewriter-stack-attach-superstage! stk enc-f)))
        (check (superstage-fusion-bank? bank) => #t)
        (check (superstage-fusion-bank-any-plan? bank) => #t)
        (check (superstage-fusion-bank-plan-ple-hc-norm bank) => 41)
        (check (superstage-fusion-bank-plan-hc-post-norm bank) => 42)
        (check (superstage-fusion-bank-plan-gdn-conv-l2 bank) => 31)
        (for-each
          (lambda (B)
            (superstage-fusion-bank-reset-stats! bank)
            (graph-tape-dag-reset-stats! enc-f)
            (let-values (((_tb nd-b _sb)
                          (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                            (graph-tape-compile-or-patch-range! enc-b 0 nops B 19 #f 0)))
                         ((tf nd-f _sf _cf)
                          (parameterize ((*graph-tape-enable-concurrent-dag* #t))
                            (graph-tape-compile-or-patch-concurrent-range! enc-f 0 nops B 19 #f 0))))
              (let* ((st    (graph-tape-dag-stats enc-f))
                     (bemit (cdr (assq 'barriers-emitted st)))
                     (bsav  (cdr (assq 'barriers-saved st)))
                     (dsav  (superstage-fusion-bank-dispatches-saved bank))
                     (tot-b (fx- nd-b 1))
                     (red-p (fl/ (exact->inexact (fx- tot-b bemit)) (exact->inexact tot-b))))
                (displayln "G2b 41L_HC4STREAM B=" B
                           " raw_dispatches=" nd-b
                           " fused_dispatches_saved=" dsav
                           " dag_barriers_emitted=" bemit
                           " dag_barriers_saved=" bsav
                           " total_barrier_reduction=" (fl* red-p 100.0) "%")
                (check (dag-tape-concurrent? tf nd-f) => #t)
                (check (superstage-fusion-bank-ple-hc-norm-hits bank) => (if (fx< B 32) 41 0))
                (check (superstage-fusion-bank-hc-post-norm-hits bank) => 42)
                (check (superstage-fusion-bank-gdn-conv-l2-hits bank) => 31)
                (check (fx= dsav (if (fx< B 32) 114 73)) => #t)
                (check (fx>= bsav (if (fx>= B 32) 215 174)) => #t)
                (check (fl>= red-p 0.25) => #t)
                ;; Verify O(1) cache hit + pos0 patching across pos0 = 77
                (let-values (((tf2 nd-f2 _sf2 _cf2)
                              (parameterize ((*graph-tape-enable-concurrent-dag* #t))
                                (graph-tape-compile-or-patch-concurrent-range! enc-f 0 nops B 77 #f 0))))
                  (check (fx= nd-f2 nd-f) => #t)
                  (check (dag-tape-concurrent? tf2 nd-f2) => #t)
                  (let ((st2 (graph-tape-dag-stats enc-f)))
                    (check (fx>= (cdr (assq 'conc-hits st2)) 1) => #t))))))
          '(1 64))))

    (test-case "G2c: Over-RAM adaptive tail stitching & Vyzo 26.02 split symbol parity"
      (let* ((a-ser  (make-u8vector (fx* 2 +dev-disp-bytes+) 0))
             (b-conc (make-u8vector (fx* 3 +dev-disp-bytes+) 0))
             (c-conc (make-u8vector (fx* 2 +dev-disp-bytes+) 0))
             (dst    (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
        (pack-gpu-dispatch-256b! a-ser 0 +dev-disp-tg+ 10 1 1 1 64 1 1 '() '())
        (pack-gpu-dispatch-256b! a-ser 1 +dev-disp-tg+ 11 1 1 1 64 1 1 '() '())
        (pack-gpu-dispatch-256b! b-conc 0 +dev-disp-tg+ 20 1 1 1 64 1 1 '() '())
        (pack-gpu-dispatch-256b! b-conc 1 +dev-disp-tg+ 21 1 1 1 64 1 1 '() '())
        (pack-gpu-dispatch-256b! b-conc 2 +dev-disp-tg+ 22 1 1 1 64 1 1 '() '())
        (do ((k 0 (fx+ k 1))) ((fx>= k 3)) (tape-record-set-concurrent! b-conc k #t))
        (pack-gpu-dispatch-256b! c-conc 0 +dev-disp-tg+ 30 1 1 1 64 1 1 '() '())
        (pack-gpu-dispatch-256b! c-conc 1 +dev-disp-tg+ 31 1 1 1 64 1 1 '() '())
        (do ((k 0 (fx+ k 1))) ((fx>= k 2)) (tape-record-set-concurrent! c-conc k #t))
        ;; Serial MoE prefix + Concurrent next-layer tail -> 0 redundant barrier!
        (let ((n1 (dag-fuse-adaptive-tapes! dst a-ser 2 #f b-conc 3 #t)))
          (check n1 => 5))
        ;; Concurrent tail + Concurrent fused LM-head tail -> 1 explicit barrier!
        (let ((n2 (dag-fuse-adaptive-tapes! dst b-conc 3 #t c-conc 2 #t)))
          (check n2 => 6)
          (check (u8-ref-u32-le dst (fx* 3 +dev-disp-bytes+)) => 6))
        ;; Vyzo 26.02 split exports live smoke check
        (check (procedure? pre-wired-expert-slab-driver-create) => #t)
        (check (procedure? emit-per-expert-sliced-moe-multiquant-tiles-ast) => #t)
        (check (mtp-effective-verify-cap #t #t 8) => 3)
        (check (mtp-overram-verify-cap #t #t #t 8) => 2)
        (check (mtp-overram-b2-turn-admissible? #t #t #t #t 100 256) => #t)
        (check (overram-wave-roi-cold? #t #t #t #t #f) => #t)))))
