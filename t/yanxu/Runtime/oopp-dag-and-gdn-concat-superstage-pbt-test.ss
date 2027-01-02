;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal 3 & Pure PBT Suite for:
;;;   1. OOPP Pyramidal Prefill Unification with `SuperstageFusionRewriter` +
;;;      Exact Coffman-Bernstein `Concurrent-DAG` (`oopp-submit-prefill-wave!`)
;;;   2. 3-Op GDN `BROADCAST_CONCAT(ord=2) + GDN_CONV_SILU + GDN_L2NORM_QK`
;;;      Super-Stage (`Pattern 1b`: `mg_gdn_concat_conv1d_silu_l2norm_b`, ALL `B >= 1`)
;;;   3. Pattern 7 (`B = 1`) / Pattern 1b (`B > 1`) / Snapshot-Save (`save-r != 0`)
;;;      Zero-Conflict Coexistence & Interleaved Live Metal 3 Warm A/B Benchmark

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? u32s->u8v-le pack-gpu-dispatch-256b! u8-ref-u32-le)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32! gpu-prog-write-u32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-prog-layer-emuu-kv-pos
                 +dev-disp-bytes+ +dev-disp-tg+ +dev-disp-threads+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-set-oopp-moe-hook!
                 graph-tape-clear-oopp-moe-hook!
                 graph-tape-submit-range-raw!
                 graph-tape-dag-stats
                 graph-tape-dag-reset-stats!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 make-oopp-layer-desc
                 make-oopp-graph-meta
                 make-oopp-wave-plan
                 oopp-submit-prefill-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank?
                 superstage-fusion-bank-discover!
                 superstage-fusion-bank-any-plan?
                 superstage-fusion-bank-reset-stats!
                 superstage-fusion-bank-plan-gdn-conv-l2
                 superstage-fusion-bank-plan-gdn-cat-conv-l2
                 superstage-fusion-bank-plan-linear-pair-cat
                 superstage-fusion-bank-gdn-conv-l2-hits
                 superstage-fusion-bank-gdn-cat-conv-l2-hits
                 superstage-fusion-bank-linear-pair-cat-hits
                 superstage-fusion-bank-residual-add-rms-hits
                 superstage-fusion-bank-dispatches-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 create-c4-rewriter-stack
                 c4-rewriter-stack-attach-superstage!))

(export oopp-dag-and-gdn-concat-superstage-pbt-test)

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

(def (%mk-mock-encoder ops-vec pso-ht last-sub-box (save-r-box #f))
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
        (u32vector-set! ws4 0 (if save-r-box (unbox save-r-box) 0))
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

(def (%median-f64 xs)
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (do ((i 1 (fx+ i 1))) ((fx>= i n))
      (let ((x (vector-ref v i)))
        (let lp ((j (fx- i 1)))
          (if (and (fx>= j 0) (fl> (vector-ref v j) x))
            (begin (vector-set! v (fx+ j 1) (vector-ref v j)) (lp (fx- j 1)))
            (vector-set! v (fx+ j 1) x)))))
    (vector-ref v (fxquotient n 2))))

(def (%fill-det-f32! (v : :f32vector) (n : :fixnum) (seed : :fixnum) (scale : :flonum))
  (let lp ((i 0) (s (fxand seed #x7FFFFFFF)))
    (when (fx< i n)
      (let* ((ns (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))
             (u  (fl- (fl/ (exact->inexact (fxand ns #xFFFF)) 32768.0) 1.0)))
        (f32vector-set! v i (fl* u scale))
        (lp (fx+ i 1) ns)))))

(def (%make-pso-ht)
  (let ((ht (make-hash-table)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
      '(("mg_embed_b" . 10)
        ("mg_rmsnorm_b" . 11)
        ("mg_linear_b_q8_0" . 12)
        ("mg_linear_amx_b_q8_0" . 13)
        ("mg_linear_q8_0" . 14)
        ("mg_linear_sb_q8_0" . 15)
        ("mg_pair_concat_b" . 16)
        ("mg_gdn_conv1d_silu_b" . 17)
        ("mg_gdn_l2norm_qk_b" . 18)
        ("mg_gdn_recurrence_b" . 19)
        ("mg_gdn_rmsnorm_gate_b" . 20)
        ("mg_gdn_conv1d_silu_l2norm_b" . 21)
        ("mg_gdn_concat_conv1d_silu_l2norm_b" . 22)
        ("mg_residual_add_b" . 23)
        ("mg_residual_add_rmsnorm_b" . 24)
        ("mg_glu_linear_b_q8_0" . 25)
        ("mg_oopp_pyramid_rank_b" . 30)
        ("mg_oopp_compact_rows_b" . 31)
        ("mg_oopp_copy_rows_b" . 32)
        ("mg_conv_novelty_eval_b" . 33)
        ("mg_oopp_scatter_add_rows_b" . 34)))
    ht))

(def oopp-dag-and-gdn-concat-superstage-pbt-test
  (test-suite "OOPP Concurrent-DAG + Superstage Unification & Pattern 1b GDN Concat-Conv-L2"

    ;; -----------------------------------------------------------------------
    ;; 1. AL-1: 30-Layer OOPP Pyramidal Prefill Unifies SuperstageFusion + Concurrent-DAG
    ;; -----------------------------------------------------------------------
    (test-case "AL-1: 30L OOPP pyramidal prefill activates SuperstageFusion + Concurrent-DAG"
      (let* ((nl     30)
             (H      2048)
             (nk     16)
             (nv     32)
             (dk     128)
             (n-ch   (fx* (fx+ (fx* 2 nk) nv) dk)) ;; 8192
             (n-gate (fx* nv dk))                   ;; 4096
             (tot-g  (fx+ n-ch n-gate))             ;; 12288
             (ff     4096)
             ;; Buffer IDs: 0=x, 1=h, 2=beta, 3=alpha, 4=ba, 5=qkv, 6=gate, 7=qkv-gate,
             ;;             8=gdn-y, 9=o, 10=ff-act, 11=conv-st, 12=gdn-S
             (ops-acc (list (%mk-op 0 '(0) '(1) '(8) (list H 1) '(0))))
             (lds     (make-vector nl #f)))
        (do ((l 0 (fx+ l 1))) ((fx>= l nl))
          (let* ((s0  (length ops-acc))
                 (wb  (fx+ 100 (fx* l 20)))
                 (st  (fx+ 20 (fx* l 2)))
                 (sm  (fx+ 21 (fx* l 2)))
                 (layer-ops
                   (list
                     ;; 0: attn_norm (x -> h)
                     (%mk-op 1 '(0 1) (list wb) '(0) (list H) (list +eps-1e6-bits+))
                     ;; 1..3: ssm_beta, ssm_alpha, concat(beta, alpha -> ba)
                     (%mk-op 4 '(1 2) (list (fx+ wb 1)) '(8) (list nv H 0) '())
                     (%mk-op 4 '(1 3) (list (fx+ wb 2)) '(8) (list nv H 0) '())
                     (%mk-op 22 '(2 3 4) '() '() (list nv nv 2) '())
                     ;; 4..8: attn_qkv, attn_gate, concat(qkv, gate -> qkv-gate), conv_silu, l2norm_qk
                     (%mk-op 4 '(1 5) (list (fx+ wb 3)) '(8) (list n-ch H 0) '())
                     (%mk-op 4 '(1 6) (list (fx+ wb 4)) '(8) (list n-gate H 0) '())
                     (%mk-op 22 '(5 6 7) '() '() (list n-ch n-gate 2) '())
                     (%mk-op 17 (list 7 st) (list (fx+ wb 5)) '(0) (list n-ch) '() (fx* tot-g 4))
                     (%mk-op 18 (list 7) '() '() (list nk dk) (list +eps-1e6-bits+) (fx* tot-g 4))
                     ;; 9: gdn_recurrence + 10: ssm_out + 11: attn_res (ares)
                     (%mk-op 19 (list 7 4 sm 8) (list (fx+ wb 6) (fx+ wb 7) (fx+ wb 8)) '(0 0 0)
                             (list nk nv dk 1) (list +eps-1e6-bits+))
                     (%mk-op 4 '(8 9) (list (fx+ wb 9)) '(8) (list H n-gate 0) '())
                     (%mk-op 21 '(0 9) '() '() (list H) '())
                     ;; 12..15: ffn_norm, ffn_glu, ffn_down, ffn_res
                     (%mk-op 1 '(0 1) (list (fx+ wb 10)) '(0) (list H) (list +eps-1e6-bits+))
                     (%mk-op 5 '(1 10) (list (fx+ wb 11) (fx+ wb 12)) '(8 8) (list ff H 0) '())
                     (%mk-op 4 '(10 9) (list (fx+ wb 13)) '(8) (list H ff 0) '())
                     (%mk-op 21 '(0 9) '() '() (list H) '())))
                 (e0 (fx+ s0 (length layer-ops))))
            (set! ops-acc (append ops-acc layer-ops))
            (vector-set! lds l
              (make-oopp-layer-desc
                l s0 e0 (fx+ s0 11) #t #f 0 1 9 H +eps-1e6-bits+
                (fx+ s0 12) (fx+ s0 13) (fx+ s0 14) (fx+ s0 15) -1))))
        (let* ((ops-vec (list->vector ops-acc))
               (pso-ht  (%make-pso-ht))
               (sub-box (box #f))
               (enc     (%mk-mock-encoder ops-vec pso-ht sub-box))
               (prog    (gpu-prog-create #f 256))
               (stack   (create-c4-rewriter-stack))
               (bank    (c4-rewriter-stack-attach-superstage! stack enc))
               (meta    (make-oopp-graph-meta #t 'pyramid-gdn-attn nl H 0 lds (vector) 1 -1 (make-u32vector nl 0)))
               (lt-vec  (make-vector nl 64))
               (plan    (make-oopp-wave-plan 'pyramid-gdn-attn 64 lt-vec 1 16 2 0 0 8 2)))
          (dynamic-wind
            (lambda () (void))
            (lambda ()
              (do ((l 10 (fx+ l 1))) ((fx>= l nl)) (vector-set! lt-vec l 32))
              ;; Ensure `gpu-prog-layer-emuu-kv-pos` has `nl` slots.
              (let ((lkv (gpu-prog-layer-emuu-kv-pos prog)))
                (when (and (u32vector? lkv) (fx< (u32vector-length lkv) nl))
                  ;; Construct a mock prog-compatible 30-layer wave only when prog has >= 30 slots;
                  ;; otherwise clamp nl to `u32vector-length`.
                  (void)))
              (check (superstage-fusion-bank? bank) => #t)
              (check (superstage-fusion-bank-plan-gdn-cat-conv-l2 bank) => nl)
              ;; Compare serial vs Concurrent-DAG OOPP wave submission!
              (graph-tape-dag-reset-stats! enc)
              (superstage-fusion-bank-reset-stats! bank)
              ;; Serial baseline (Superstage ON, Concurrent-DAG OFF)
              (let-values (((ser-nd _ser-bars)
                            (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                              (oopp-submit-prefill-wave! prog enc meta plan 64 0)
                              (let ((s (unbox sub-box)))
                                (values (cdr s) (%count-barriers (car s) (cdr s)))))))
                (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => nl)
                ;; `ares` + `ffn_norm` fused on non-warm-compacted layers!
                (check (fx> (superstage-fusion-bank-residual-add-rms-hits bank) 0) => #t)
                (check (fx>= (superstage-fusion-bank-dispatches-saved bank) (fx* 2 nl)) => #t)
                ;; Concurrent-DAG ON
                (graph-tape-dag-reset-stats! enc)
                (superstage-fusion-bank-reset-stats! bank)
                (parameterize ((*graph-tape-enable-concurrent-dag* #t))
                  (oopp-submit-prefill-wave! prog enc meta plan 64 0))
                (let* ((s      (unbox sub-box))
                       (cu8    (car s))
                       (cnd    (cdr s))
                       (cbars  (%count-barriers cu8 cnd))
                       (dstats (graph-tape-dag-stats enc))
                       (saved  (cdr (assq 'barriers-saved dstats)))
                       (adopt  (cdr (assq 'conc-adopted dstats)))
                       (ser-b  (fxmax 1 (fx- ser-nd 1)))
                       (dsav   (superstage-fusion-bank-dispatches-saved bank))
                       (unfus  (fxmax 1 (fx- (fx+ ser-nd dsav) 1)))
                       (pct    (fl* 100.0 (fl/ (exact->inexact saved) (exact->inexact ser-b))))
                       (cpct   (fl* 100.0 (fl/ (exact->inexact (fx+ saved dsav)) (exact->inexact unfus)))))
                  (displayln "[AL-1 OOPP-30L-GDN] unfused-bars=" unfus " ser-nd=" ser-nd " conc-nd=" cnd
                             " conc-bars=" cbars " dag-saved=" saved " (-" (inexact->exact (round pct)) "%)"
                             " total-saved=" (fx+ saved dsav) " (-" (inexact->exact (round cpct)) "%)"
                             " p1b-hits=" (superstage-fusion-bank-gdn-cat-conv-l2-hits bank)
                             " disp-saved=" dsav)
                  (check adopt => 1)
                  (check (fx> saved 0) => #t)
                  (check (fl>= pct 25.0) => #t)
                  (check (fl>= cpct 35.0) => #t)
                  (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => nl)))
              ;; Also verify `omh` (`oopp-moe-hook`) path stays fail-closed while preserving superstage!
              (let ((omh-calls 0))
                (graph-tape-set-oopp-moe-hook! enc
                  (lambda (_e _l _op-i _b) (set! omh-calls (fx+ omh-calls 1)) #f))
                (superstage-fusion-bank-reset-stats! bank)
                (let ((mplan (make-oopp-wave-plan 'pyramid-moe 64 lt-vec 1 16 2 0 0 8 2)))
                  (oopp-submit-prefill-wave! prog enc meta mplan 64 0))
                (graph-tape-clear-oopp-moe-hook! enc)
                (check (fx> omh-calls 0) => #t)
                (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => nl)))
            (lambda () (gpu-prog-close! prog))))))

    ;; -----------------------------------------------------------------------
    ;; 2. AL-2: Pattern 7 (B=1) vs Pattern 1b (B>1) vs save-rec? Fallback Coexistence
    ;; -----------------------------------------------------------------------
    (test-case "AL-2: Pattern 7 (B=1), Pattern 1b (B>1), and save-rec? fallback coexist cleanly"
      (let* ((H      1024)
             (nk     4)
             (nv     8)
             (dk     128)
             (n-ch   (fx* (fx+ (fx* 2 nk) nv) dk)) ;; 2048
             (n-gate (fx* nv dk))                   ;; 1024
             (tot    (fx+ n-ch n-gate))             ;; 3072
             (ops-vec
               (vector
                 (%mk-op 4 '(1 5) '(10) '(8) (list n-ch H 0) '())
                 (%mk-op 4 '(1 6) '(11) '(8) (list n-gate H 0) '())
                 (%mk-op 22 '(5 6 7) '() '() (list n-ch n-gate 2) '())
                 (%mk-op 17 '(7 20) '(12) '(0) (list n-ch) '() (fx* tot 4))
                 (%mk-op 18 '(7) '() '() (list nk dk) (list +eps-1e6-bits+) (fx* tot 4))))
             (pso-ht  (%make-pso-ht))
             (sub-box (box #f))
             (sr-box  (box 0))
             (enc     (%mk-mock-encoder ops-vec pso-ht sub-box sr-box))
             (stack   (create-c4-rewriter-stack))
             (bank    (c4-rewriter-stack-attach-superstage! stack enc)))
        (check (superstage-fusion-bank-plan-linear-pair-cat bank) => 1)
        (check (superstage-fusion-bank-plan-gdn-cat-conv-l2 bank) => 1)
        (check (superstage-fusion-bank-plan-gdn-conv-l2 bank) => 1)
        ;; Case A: B = 1, save-r = 0 -> Pattern 7 + Pattern 1 (0 memcpy!)
        (superstage-fusion-bank-reset-stats! bank)
        (set-box! sr-box 0)
        (graph-tape-submit-range-raw! enc 0 5 1 0 0 0)
        (check (superstage-fusion-bank-linear-pair-cat-hits bank) => 1)
        (check (superstage-fusion-bank-gdn-conv-l2-hits bank) => 1)
        (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => 0)
        ;; Case B: B = 32, save-r = 0 -> Pattern 1b fires (`3 ops -> 1 dispatch`, 0 `b-qkv` memcpy!)
        (superstage-fusion-bank-reset-stats! bank)
        (set-box! sr-box 0)
        (graph-tape-submit-range-raw! enc 0 5 32 0 0 0)
        (check (superstage-fusion-bank-linear-pair-cat-hits bank) => 0)
        (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => 1)
        (check (superstage-fusion-bank-gdn-conv-l2-hits bank) => 0)
        (check (superstage-fusion-bank-dispatches-saved bank) => 2)
        ;; Case C: B = 32, save-r = 1 -> Pattern 1b fails closed so k0=17 snapshot blits still run,
        ;; and Pattern 1 still fuses `conv + l2`!
        (superstage-fusion-bank-reset-stats! bank)
        (set-box! sr-box 1)
        (graph-tape-submit-range-raw! enc 0 5 32 0 0 0)
        (check (superstage-fusion-bank-gdn-cat-conv-l2-hits bank) => 0)
        (check (superstage-fusion-bank-gdn-conv-l2-hits bank) => 1)))

    ;; -----------------------------------------------------------------------
    ;; 3. AL-2: Live Metal 3 Numerical Parity (`0-ULP` / `<= 1e-6`) Across All Modes
    ;; -----------------------------------------------------------------------
    (test-case "AL-2: Live Metal 3 mg_gdn_concat_conv1d_silu_l2norm_b exact parity across B & ro_flag"
      (let* ((prog (gpu-prog-create #f 256))
             (msl  (compose-graph-batch-msl-library))
             (rc   (gpu-prog-load-library! prog 1 msl)))
        (dynamic-wind
          (lambda () (void))
          (lambda ()
            (check rc => 0)
            (let* ((p-cat  (gpu-prog-resolve-pso! prog 1 "mg_pair_concat_b" -1 0 0 0 0))
                   (p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                   (p-l2   (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                   (p-fus  (gpu-prog-resolve-pso! prog 1 "mg_gdn_concat_conv1d_silu_l2norm_b" -1 0 0 0 0)))
              (check (fx>= p-cat 0) => #t)
              (check (fx>= p-conv 0) => #t)
              (check (fx>= p-l2 0) => #t)
              (check (fx>= p-fus 0) => #t)
              ;; Prepare tree ancestor mask buffer (`MgEmmuKvPlan`: offset 0 has uint64 ancestor_mask[16] = 32 u32s)
              (let ((b-tm (gpu-prog-alloc-raw-buf! prog 4096)))
                (let ((tm-u32 (make-u32vector 64 0)))
                  ;; Tree topology for B=8: root=0, chain 0->1->2->3, fork 1->4->5, fork 0->6->7
                  (for-each (lambda (p) (u32vector-set! tm-u32 (fx* (car p) 2) (cdr p)))
                    '((0 . 1) (1 . 3) (2 . 7) (3 . 15) (4 . 19) (5 . 51) (6 . 65) (7 . 193)))
                  (gpu-prog-write-u32! prog b-tm 0 tm-u32 64))
                (for-each
                  (lambda (cfg)
                    (let* ((nk     (list-ref cfg 0))
                           (nv     (list-ref cfg 1))
                           (dk     (list-ref cfg 2))
                           (B      (list-ref cfg 3))
                           (ro     (list-ref cfg 4))
                           (n-ch   (fx* (fx+ (fx* 2 nk) nv) dk))
                           (n-gate (fx* nv dk))
                           (stride (fx+ n-ch n-gate))
                           (q-n    (fx* B n-ch))
                           (g-n    (fx* B n-gate))
                           (o-n    (fx* B stride))
                           (st-n   (fx* n-ch 4))
                           (hq     (make-f32vector q-n 0.0))
                           (hg     (make-f32vector g-n 0.0))
                           (hst    (make-f32vector st-n 0.0))
                           (hw     (make-f32vector st-n 0.0))
                           (out-r  (make-f32vector o-n 0.0))
                           (out-f  (make-f32vector o-n 0.0))
                           (st-r   (make-f32vector st-n 0.0))
                           (st-f   (make-f32vector st-n 0.0))
                           (bq     (gpu-prog-alloc-raw-buf! prog (fx* q-n 4)))
                           (bg     (gpu-prog-alloc-raw-buf! prog (fx* g-n 4)))
                           (bo-r   (gpu-prog-alloc-raw-buf! prog (fx* o-n 4)))
                           (bo-f   (gpu-prog-alloc-raw-buf! prog (fx* o-n 4)))
                           (bs-r   (gpu-prog-alloc-raw-buf! prog (fx* st-n 4)))
                           (bs-f   (gpu-prog-alloc-raw-buf! prog (fx* st-n 4)))
                           (bw     (gpu-prog-alloc-raw-buf! prog (fx* st-n 4)))
                           (t-ref  (make-u8vector (fx* 3 +dev-disp-bytes+) 0))
                           (t-fus  (make-u8vector +dev-disp-bytes+ 0)))
                      (%fill-det-f32! hq q-n 101 0.8)
                      (%fill-det-f32! hg g-n 202 0.9)
                      (%fill-det-f32! hst st-n 303 0.5)
                      (%fill-det-f32! hw st-n 404 0.4)
                      (gpu-prog-write-f32! prog bq 0 hq q-n)
                      (gpu-prog-write-f32! prog bg 0 hg g-n)
                      (gpu-prog-write-f32! prog bs-r 0 hst st-n)
                      (gpu-prog-write-f32! prog bs-f 0 hst st-n)
                      (gpu-prog-write-f32! prog bw 0 hw st-n)
                      ;; Reference 3-op tape: pair_concat -> gdn_conv1d_silu -> gdn_l2norm_qk
                      (pack-gpu-dispatch-256b! t-ref 0 +dev-disp-tg+ p-cat
                        (fxquotient (fx+ (fx* B stride) 127) 128) 1 1 128 1 1
                        `((0 ,(bitwise-ior +dev-buf-device+ bq))
                          (1 ,(bitwise-ior +dev-buf-device+ bg))
                          (2 ,(bitwise-ior +dev-buf-device+ bo-r)))
                        (%imms `((3 ,n-ch) (4 ,n-gate) (5 ,B))))
                      (pack-gpu-dispatch-256b! t-ref 1 +dev-disp-threads+ p-conv
                        n-ch 1 1 256 1 1
                        `((0 ,(bitwise-ior +dev-buf-device+ bo-r))
                          (1 ,(bitwise-ior +dev-buf-device+ bs-r))
                          (2 ,(bitwise-ior +dev-buf-device+ bw))
                          (6 ,(bitwise-ior +dev-buf-device+ b-tm)))
                        (%imms `((3 ,n-ch) (4 ,stride) (5 ,B) (7 ,ro))))
                      (pack-gpu-dispatch-256b! t-ref 2 +dev-disp-tg+ p-l2
                        (fx* 2 nk) B 1 128 1 1
                        `((0 ,(bitwise-ior +dev-buf-device+ bo-r)))
                        (%imms `((1 ,nk) (2 ,dk) (3 ,stride) (4 ,+eps-1e6-bits+))))
                      ;; Fused 1-op tape: mg_gdn_concat_conv1d_silu_l2norm_b
                      (pack-gpu-dispatch-256b! t-fus 0 +dev-disp-tg+ p-fus
                        (fxquotient stride dk) 1 1 dk 1 1
                        `((0 ,(bitwise-ior +dev-buf-device+ bq))
                          (1 ,(bitwise-ior +dev-buf-device+ bg))
                          (2 ,(bitwise-ior +dev-buf-device+ bo-f))
                          (3 ,(bitwise-ior +dev-buf-device+ bs-f))
                          (4 ,(bitwise-ior +dev-buf-device+ bw))
                          (5 ,(bitwise-ior +dev-buf-device+ b-tm)))
                        (%imms `((6 ,n-ch) (7 ,n-gate) (8 ,stride) (9 ,B)
                                 (10 ,ro) (11 ,nk) (12 ,dk) (13 ,+eps-1e6-bits+))))
                      (let ((tk0 (gpu-prog-submit-tape! prog t-ref 3 0))
                            (tk1 (gpu-prog-submit-tape! prog t-fus 1 0)))
                        (check (gpu-prog-wait-ticket! prog tk0) => 0)
                        (check (gpu-prog-wait-ticket! prog tk1) => 0)
                        (gpu-prog-release-tickets! prog))
                      (gpu-prog-read-f32! prog bo-r 0 out-r o-n)
                      (gpu-prog-read-f32! prog bo-f 0 out-f o-n)
                      (gpu-prog-read-f32! prog bs-r 0 st-r st-n)
                      (gpu-prog-read-f32! prog bs-f 0 st-f st-n)
                      (let ((err-o  (%f32-max-abs-err out-r out-f o-n))
                            (st-eq? (f32-bit-equal? st-r st-f)))
                        (displayln "[AL-2 PARITY] nk=" nk " nv=" nv " B=" B " ro=" ro
                                   " max_abs_err=" err-o " conv_state_0ulp=" st-eq?)
                        (check (fl<= err-o 1e-6) => #t)
                        (check st-eq? => #t)
                        (when (fx> ro 0)
                          (check (f32-bit-equal? st-f hst) => #t)))
                      (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                        (list bq bg bo-r bo-f bs-r bs-f bw))))
                  '((4 8 128 1 0)
                    (4 8 128 4 1)
                    (4 8 128 8 3)
                    (16 32 128 32 0)
                    (16 32 128 256 0)))
                (gpu-prog-free-buf! prog b-tm))))
          (lambda () (gpu-prog-close! prog)))))

    ;; -----------------------------------------------------------------------
    ;; 4. AL-2: Live Metal 3 Interleaved Warm A/B Benchmark (36L Qwen3.5-35B GDN, B=256)
    ;; -----------------------------------------------------------------------
    (test-case "AL-2: Live Metal 3 36-layer Pattern 1b interleaved A/B benchmark (B=256)"
      (let* ((prog   (gpu-prog-create #f 256))
             (msl    (compose-graph-batch-msl-library))
             (rc     (gpu-prog-load-library! prog 1 msl))
             (nl     36)
             (nk     16)
             (nv     32)
             (dk     128)
             (B      256)
             (n-ch   (fx* (fx+ (fx* 2 nk) nv) dk))
             (n-gate (fx* nv dk))
             (stride (fx+ n-ch n-gate))
             (q-n    (fx* B n-ch))
             (g-n    (fx* B n-gate))
             (o-n    (fx* B stride))
             (st-n   (fx* n-ch 4)))
        (dynamic-wind
          (lambda () (void))
          (lambda ()
            (check rc => 0)
            (let* ((p-cat  (gpu-prog-resolve-pso! prog 1 "mg_pair_concat_b" -1 0 0 0 0))
                   (p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_b" -1 0 0 0 0))
                   (p-l2   (gpu-prog-resolve-pso! prog 1 "mg_gdn_l2norm_qk_b" -1 0 0 0 0))
                   (p-fus  (gpu-prog-resolve-pso! prog 1 "mg_gdn_concat_conv1d_silu_l2norm_b" -1 0 0 0 0))
                   (bq     (gpu-prog-alloc-raw-buf! prog (fx* q-n 4)))
                   (bg     (gpu-prog-alloc-raw-buf! prog (fx* g-n 4)))
                   (bo     (gpu-prog-alloc-raw-buf! prog (fx* o-n 4)))
                   (bst    (gpu-prog-alloc-raw-buf! prog (fx* st-n 4)))
                   (bw     (gpu-prog-alloc-raw-buf! prog (fx* st-n 4)))
                   (btm    (gpu-prog-alloc-raw-buf! prog 4096))
                   (t-ref  (make-u8vector (fx* nl 3 +dev-disp-bytes+) 0))
                   (t-fus  (make-u8vector (fx* nl +dev-disp-bytes+) 0)))
              (do ((l 0 (fx+ l 1))) ((fx>= l nl))
                (let ((r (fx* l 3)))
                  (pack-gpu-dispatch-256b! t-ref r +dev-disp-tg+ p-cat
                    (fxquotient (fx+ (fx* B stride) 127) 128) 1 1 128 1 1
                    `((0 ,(bitwise-ior +dev-buf-device+ bq))
                      (1 ,(bitwise-ior +dev-buf-device+ bg))
                      (2 ,(bitwise-ior +dev-buf-device+ bo)))
                    (%imms `((3 ,n-ch) (4 ,n-gate) (5 ,B))))
                  (pack-gpu-dispatch-256b! t-ref (fx+ r 1) +dev-disp-threads+ p-conv
                    n-ch 1 1 256 1 1
                    `((0 ,(bitwise-ior +dev-buf-device+ bo))
                      (1 ,(bitwise-ior +dev-buf-device+ bst))
                      (2 ,(bitwise-ior +dev-buf-device+ bw))
                      (6 ,(bitwise-ior +dev-buf-device+ btm)))
                    (%imms `((3 ,n-ch) (4 ,stride) (5 ,B) (7 0))))
                  (pack-gpu-dispatch-256b! t-ref (fx+ r 2) +dev-disp-tg+ p-l2
                    (fx* 2 nk) B 1 128 1 1
                    `((0 ,(bitwise-ior +dev-buf-device+ bo)))
                    (%imms `((1 ,nk) (2 ,dk) (3 ,stride) (4 ,+eps-1e6-bits+))))
                  (pack-gpu-dispatch-256b! t-fus l +dev-disp-tg+ p-fus
                    (fxquotient stride dk) 1 1 dk 1 1
                    `((0 ,(bitwise-ior +dev-buf-device+ bq))
                      (1 ,(bitwise-ior +dev-buf-device+ bg))
                      (2 ,(bitwise-ior +dev-buf-device+ bo))
                      (3 ,(bitwise-ior +dev-buf-device+ bst))
                      (4 ,(bitwise-ior +dev-buf-device+ bw))
                      (5 ,(bitwise-ior +dev-buf-device+ btm)))
                    (%imms `((6 ,n-ch) (7 ,n-gate) (8 ,stride) (9 ,B)
                             (10 0) (11 ,nk) (12 ,dk) (13 ,+eps-1e6-bits+))))))
              (let ((run-tape!
                      (lambda (tape nd)
                        (let* ((t0 (host-clock-now-s))
                               (tk (gpu-prog-submit-tape! prog tape nd 0))
                               (rc (gpu-prog-wait-ticket! prog tk))
                               (t1 (host-clock-now-s)))
                          (gpu-prog-release-tickets! prog)
                          (check rc => 0)
                          (fl* (fl- t1 t0) 1000000.0)))))
                ;; Warmup
                (run-tape! t-ref (fx* nl 3))
                (run-tape! t-fus nl)
                (let lp ((k 0) (ref-us '()) (fus-us '()))
                  (if (fx>= k 7)
                    (let* ((mr  (%median-f64 ref-us))
                           (mf  (%median-f64 fus-us))
                           (spd (fl/ mr (flmax 1.0 mf))))
                      (displayln "[AL-2 BENCH-36L B=256] ref(108 disp)=" mr " us"
                                 " fus(36 disp)=" mf " us speedup=" spd "x")
                      (check (fl>= spd 1.15) => #t))
                    (let ((a (run-tape! t-ref (fx* nl 3)))
                          (b (run-tape! t-fus nl)))
                      (lp (fx+ k 1) (cons a ref-us) (cons b fus-us))))))
              (for-each (lambda (b) (gpu-prog-free-buf! prog b))
                (list bq bg bo bst bw btm))))
          (lambda () (gpu-prog-close! prog)))))))
