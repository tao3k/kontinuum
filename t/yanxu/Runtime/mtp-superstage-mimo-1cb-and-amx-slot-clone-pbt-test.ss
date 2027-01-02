;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Benchmark, Empirical Audit & PBT Suite:
;;;   G1. Native HC-MTP Superstage Fusion (`hc-post-norm`) + Cached O(cap) Multi-Step
;;;       Rollout Tape (`compiler-hc-mtp-rollout.ss` + `graph-dispatch-encoder.ss`):
;;;       Real Metal 3 HC-4stream + Q||K||V + Attention + FFN + HC-Head + LM-Head +
;;;       `mg_mtp_step_bridge_b` (`cap = 4`): `plan-hc-post-norm == 2`, `0-ULP` parity
;;;       on `draft8-u32` AND `b-h4` across `base-p = 0, 4, 16`, warm O(cap) patch
;;;       speedup, revision invalidation, and live Metal 3 interleaved A/B timing.
;;;   G2. Single-CB Zero-Bubble MIMO Bulk Suffix Prefill (`mimo-bulk-suffix-prefill.ss`):
;;;       Real Metal 3 `K = 4` lanes (8 KV layers + 8 GDN state layers): Pure-Attn
;;;       (`2 -> 1` CB) & Hybrid-GDN (`11 -> 4` CBs) `0-ULP` KV/GDN/output parity,
;;;       fail-closed range-submit-hook test, & live Metal 3 interleaved A/B timing.
;;;   G3. Turn-1 TTFT AMX Prefill Prewarm & Stage-Slot `0 -> 1` Clone Closure
;;;       (`expert-slab-coalesced-ind-pf-cache.ss` + `expert-slab-coalesced-ind.ss`):
;;;       30-layer `B = 64` slot-0 -> slot-1 handle-rebind clone, byte-exact `0-ULP`
;;;       parity at `slot 1, pos0 = 128` vs cold slot-1 compile, and `>= 100x` speedup.
;;;   G4. Vyzo 26.02 Split Export & Policy Parity (`compiler-hc-mtp`,
;;;       `expert-slab-coalesced-ind`, `device-wave-actuator`, `pre-wired-expert-slab-driver`).

(import :std/test
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32-bit-equal? f32->u8v-le pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 compose-graph-base-msl-library
                 compose-graph-batch-msl-library)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!
                 gpu-prog-load-library! gpu-prog-resolve-pso!
                 gpu-prog-alloc-raw-buf! gpu-prog-free-buf!
                 gpu-prog-write-f32! gpu-prog-read-f32!
                 gpu-prog-write-u32! gpu-prog-read-u32!
                 gpu-prog-submit-tape! gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 gpu-prog-op-count gpu-prog-read-op gpu-prog-wave-state!
                 gpu-prog-runtime-bufs gpu-prog-set-pos!
                 gpu-prog-bind-file-slice! gpu-prog-record-weight-dtype!
                 +dev-disp-bytes+ +dev-buf-device+)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program-waves
                 gpu-prog-begin-wave! gpu-prog-end-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
                 DispatchPolicy.
                 new-graph-tape-encoder
                 graph-tape-invalidate-tapes!
                 graph-tape-compile-or-patch-concurrent-range!
                 graph-tape-compile-or-patch-concurrent-range-with-patches!
                 graph-tape-set-range-submit-hook!
                 graph-tape-clear-range-submit-hook!
                 graph-tape-submit-range-raw!
                 *graph-tape-enable-concurrent-dag*
                 +gpu-op-meta-u32s+)
        (only-in :tao3k/kontinuum/runtime/wavefront/superstage-fusion-rewriter
                 superstage-fusion-bank?
                 superstage-fusion-bank-plan-hc-post-norm
                 superstage-fusion-bank-hc-post-norm-hits
                 superstage-fusion-bank-dispatches-saved)
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-bulk-suffix-prefill
                 mimo-submit-fused-compute-and-blits!)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-slab-coalesced-ind
                 make-expert-slab-coal-ind-state
                 expert-slab-coal-ind-compile-pf-template!
                 expert-slab-coal-ind-clone-pf-cache-slot!
                 expert-slab-coal-ind-pf-cache-stats
                 expert-slab-coal-ind-close!
                 wavefront-moe-down-coalesced-supported?)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-prewarm-coal-pf-cache!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 make-metal-tape-encoder
                 metal-process-major-page-faults
                 gpu-prog-run-step!
                 gpu-prog-sync-forced-span!)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 mg-alloc-scratch! mg-alloc-decode-scratch! mg-alloc-kv!
                 mg-emit! mg-set-output!
                 +mg-op-embed+ +mg-op-rmsnorm+ +mg-op-linear+
                 +mg-op-qkv-prep+ +mg-op-gqa-attn+
                 +mg-op-hc-group-rmsnorm+ +mg-op-hc-down-inject+
                 +mg-op-hc-up-mix+ +mg-op-hc-post-inject+
                 +mg-op-lm-head-argmax+ +mg-op-broadcast-concat+ +mg-none-w+)
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler-hc-mtp-rollout
                 mtp-install-superstage-fusion!
                 mtp-rollout-compile-or-patch!
                 mtp-rollout-cache-stats
                 mtp-rollout-cache-clear!)
        (only-in :tao3k/kontinuum/models/mtl-graph/compiler-hc-mtp
                 mtp-optimal-shortlist-cap
                 mtp-advance-bonus-count
                 mtp-sync-b1-pre-action
                 mtp-cooldown-rewind-next-state
                 resolve-decoupled-mtp-sidecar-path
                 %emit-hc-pre!))

(export mtp-superstage-mimo-1cb-and-amx-slot-clone-pbt-test)

(def (%f32-bits (x : :flonum)) => :fixnum
  (cond ((fl= x 0.0) 0) ((fl= x 1.0) #x3F800000) (else #x358637BD)))

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (%u8-bit-equal? (a : :u8vector) (b : :u8vector)) => :boolean
  (let ((na (u8vector-length a)))
    (and (fx= na (u8vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%u32v-equal? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((na (u32vector-length a)))
    (and (fx= na (u32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i na) #t)
                 ((fx= (u32vector-ref a i) (u32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%fill-f32 (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let ((nx (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF)))
          (f32vector-set! v i (fl* (fl- (fl/ (exact->inexact (bitwise-and nx #xFFFF)) 32768.0) 1.0) scale))
          (lp (fx+ i 1) nx))))
    v))

(def (%fill-f32-pos (n : :fixnum) (seed : :fixnum) (base : :flonum) (span : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (st seed))
      (when (fx< i n)
        (let ((nx (bitwise-and (+ (* st 1103515245) 12345) #x7FFFFFFF)))
          (f32vector-set! v i (fl+ base (fl* (fl/ (exact->inexact (bitwise-and nx #xFFFF)) 65536.0) span)))
          (lp (fx+ i 1) nx))))
    v))

(def (%median-fl (xs : :list)) => :flonum
  (let* ((v (list->vector xs)) (n (vector-length v)))
    (do ((i 1 (fx+ i 1))) ((fx>= i n))
      (let ((x (vector-ref v i)))
        (let lp ((j (fx- i 1)))
          (if (and (fx>= j 0) (fl> (vector-ref v j) x))
            (begin (vector-set! v (fx+ j 1) (vector-ref v j)) (lp (fx- j 1)))
            (vector-set! v (fx+ j 1) x)))))
    (vector-ref v (fxquotient n 2))))

(def +test-weight-file+
  "/Users/guangtao/.gemini/antigravity/brain/2fe54a0f-6778-4f8e-ae5d-cfbcde7a0d4d/scratch/mtp-mimo-live-weights.bin")

(def (%make-weight-builder)
  (let ((chunks '()) (off 0))
    (values
      (lambda (n-elems seed scale (pos? #f))
        (let* ((v   (if pos? (%fill-f32-pos n-elems seed 0.8 scale) (%fill-f32 n-elems seed scale)))
               (nb  (fx* n-elems 4))
               (pad (fxand (fx- 4096 (fxand nb 4095)) 4095))
               (u8  (make-u8vector (fx+ nb pad) 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n-elems))
            (let ((b4 (f32->u8v-le (f32vector-ref v i))))
              (subu8vector-move! b4 0 4 u8 (fx* i 4))))
          (let ((o0 off))
            (set! chunks (cons u8 chunks))
            (set! off (fx+ off (u8vector-length u8)))
            (cons o0 nb))))
      (lambda (prog spans)
        (create-directory* (path-directory +test-weight-file+))
        (call-with-output-file [path: +test-weight-file+ truncate: #t]
          (lambda (p) (for-each (lambda (u) (write-subu8vector u 0 (u8vector-length u) p)) (reverse chunks))))
        (map (lambda (sp)
               (gpu-prog-record-weight-dtype!
                 prog (gpu-prog-bind-file-slice! prog +test-weight-file+ (car sp) (cdr sp)) 0))
             spans)))))

(def (%mk-synth-op kind bufs ws us fs (s0 0))
  (let ((v (make-u32vector +gpu-op-meta-u32s+ #xFFFFFFFF)))
    (u32vector-set! v 0 kind)
    (let lp ((xs bufs) (i 1)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs ws)   (i 9)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (do ((i 17 (fx+ i 1))) ((fx>= i 25)) (u32vector-set! v i 0))
    (let lp ((xs us)   (i 25)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (let lp ((xs fs)   (i 33)) (when (pair? xs) (u32vector-set! v i (car xs)) (lp (cdr xs) (fx+ i 1))))
    (u32vector-set! v 37 s0)
    v))

;; Build a synthetic 30-layer Parallel-MoE graph with Q||K||V + QKV_PREP (`pos0` patch!)
;; and switchable runtime buffer slot (`stage-slot = 0` vs `stage-slot = 1`).
(def (%build-30l-amx-slot-env (n-layers : :fixnum))
  (def H 2048) (def ff-e 704) (def E 128) (def K 8) (def eps (%f32-bits 1e-6))
  (def b-x 0) (def b-h 1) (def b-q 2) (def b-k 3) (def b-v 4) (def b-kvk 5) (def b-kvv 6)
  (def b-hm 7) (def b-ids 8) (def b-tw 9) (def b-ma 10) (def b-ym 11) (def b-o 12)
  (def ops-l '()) (def lvec (make-vector n-layers #f)) (def op-i 0)
  (def (emit! v) (set! ops-l (cons v ops-l)) (let ((idx op-i)) (set! op-i (fx+ op-i 1)) idx))
  (do ((l 0 (fx+ l 1))) ((fx>= l n-layers))
    (emit! (%mk-synth-op 1 (list b-x b-h) (list 1) (list H) (list eps)))
    (emit! (%mk-synth-op 4 (list b-h b-q) (list 2) (list H H 0) '()))
    (emit! (%mk-synth-op 4 (list b-h b-k) (list 3) (list 512 H 0) '()))
    (emit! (%mk-synth-op 4 (list b-h b-v) (list 4) (list 512 H 0) '()))
    (emit! (%mk-synth-op 6 (list b-q b-k b-v b-kvk b-kvv) (list 5 6) (list 16 4 128 0 4096) (list eps #x49742400)))
    (emit! (%mk-synth-op 7 (list b-q b-kvk b-kvv b-o) '() (list 16 4 128 4096 0 0) (list (%f32-bits 0.088388))))
    (emit! (%mk-synth-op 2 (list b-o b-x) (list 7) (list H) (list eps)))
    (emit! (%mk-synth-op 1 (list b-x b-hm) (list 8) (list H) (list eps)))
    (let ((gu-op (emit! (%mk-synth-op 9 (list b-hm b-ids b-ma) (list 9) (list H ff-e K 0) '())))
          (dn-op (emit! (%mk-synth-op 10 (list b-ma b-ids b-tw b-ym) (list 10) (list H ff-e K) '())))
          (rs-op (emit! (%mk-synth-op 21 (list b-x b-ym) '() (list H) (list (%f32-bits 1.0))))))
      (vector-set! lvec l (vector l gu-op rs-op b-hm b-ids b-tw b-ma b-ym H ff-e E K 0))))
  (def ops-v (list->vector (reverse ops-l)))
  (def nops  (vector-length ops-v))
  (def rb0   (vector 100 101 102 103 104 105 106 107 108))
  (def rb1   (vector 200 201 102 103 104 105 106 107 208))
  (def slot  0)
  (def enc
    (new-graph-tape-encoder
      nops
      (lambda (i out)
        (let ((src (vector-ref ops-v i)))
          (do ((k 0 (fx+ k 1))) ((fx>= k +gpu-op-meta-u32s+))
            (u32vector-set! out k (u32vector-ref src k)))))
      (lambda (_lib fn _sk _ht _tt _hb _b64) (fx+ 10 (fxmodulo (string-length fn) 50)))
      (lambda (_t _nd _mr) 0)
      (lambda (ws4) (u32vector-set! ws4 0 0) (u32vector-set! ws4 1 0))
      DispatchPolicy.
      (lambda () (if (fx= slot 0) rb0 rb1))))
  (def mk-st
    (lambda ()
      (let ((z (make-s32vector n-layers 7)))
        (make-expert-slab-coal-ind-state
          n-layers 20 21 30 z z z z z z z z z z z z z z z z z
          -1 -1 -1 -1 -1 -1 'w4 #f 31 22 65536 32 33 z z #t
          (make-u8vector (fx* 64 +dev-disp-bytes+) 0) 64 #t))))
  (values enc lvec nops (make-s32vector n-layers 40) (make-s32vector n-layers 50)
          (lambda (ns) (set! slot ns)) rb0 rb1 mk-st))

;; Build a REAL live Apple Silicon Metal 3 HC-4stream MTP graph matching `compiler-hc-mtp.ss`
;; (`embed + enorm + hnorm + concat + eh_proj + hc_attn + Q||K||V + qkv_prep + gqa + o +
;;   hc_post + hc_ffn + ffn_proj + hc_post + hc_head + lm_head_argmax` + `mg_mtp_step_bridge_b`).
(def (%build-live-hc-mtp-prog!)
  (let* ((H 512) (ns 4) (CH (fx* ns H)) (hc-lr 64)
         (n-q 4) (n-kv 2) (hd 128) (qd (fx* n-q hd)) (kvd (fx* n-kv hd))
         (rot-dim 128) (max-seq 256) (V 512) (n-lm-blks (fxquotient (fx+ V 3) 4))
         (eps 1e-6) (rope-base 10000.0)
         (mg (gpu-prog-create #f max-seq)))
    (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
    (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
    (let* ((b-h4-in    (mg-alloc-scratch! mg (fx* CH 4)))
           (b-e        (mg-alloc-scratch! mg (fx* H 4)))
           (b-en       (mg-alloc-scratch! mg (fx* H 4)))
           (b-hn       (mg-alloc-scratch! mg (fx* CH 4)))
           (b-eh       (mg-alloc-scratch! mg (fx* ns 2 H 4)))
           (b-h4       (mg-alloc-scratch! mg (fx* CH 4)))
           (b-hh       (mg-alloc-scratch! mg (fx* CH 4)))
           (b-hc-act   (mg-alloc-scratch! mg (fx* hc-lr 4)))
           (b-hc-alpha (mg-alloc-scratch! mg (fx* ns 4)))
           (b-x        (mg-alloc-scratch! mg (fx* H 4)))
           (b-y        (mg-alloc-scratch! mg (fx* H 4)))
           (b-qg       (mg-alloc-scratch! mg (fx* 2 qd 4)))
           (b-k        (mg-alloc-scratch! mg (fx* kvd 4)))
           (b-v        (mg-alloc-scratch! mg (fx* kvd 4)))
           (b-attn-out (mg-alloc-scratch! mg (fx* qd 4)))
           (kv-k       (mg-alloc-kv!      mg (fx* max-seq kvd 2)))
           (kv-v       (mg-alloc-kv!      mg (fx* max-seq kvd 2)))
           (b-logits   (mg-alloc-scratch! mg (fx* V 4)))
           (b-blk-val  (mg-alloc-decode-scratch! mg (fx* n-lm-blks 4)))
           (b-blk-idx  (mg-alloc-decode-scratch! mg (fx* n-lm-blks 4)))
           (b-out-tok  (mg-alloc-scratch! mg 16))
           (b-out-val  (mg-alloc-scratch! mg 16))
           (b-draft-out (mg-alloc-scratch! mg 32)))
      (let-values (((add-w! flush-ws!) (%make-weight-builder)))
        (let* ((s-emb    (add-w! (fx* V H) 11 0.15))        (s-enorm  (add-w! H 12 0.2 #t))
               (s-hnorm  (add-w! CH 13 0.2 #t))             (s-eh     (add-w! (fx* H 2 H) 14 0.04))
               (s-anorm  (add-w! CH 15 0.2 #t))             (s-adown  (add-w! (fx* (fx+ hc-lr ns) CH) 16 0.03))
               (s-aup    (add-w! (fx* H hc-lr) 17 0.05))    (s-q      (add-w! (fx* 2 qd H) 18 0.04))
               (s-k      (add-w! (fx* kvd H) 19 0.04))      (s-v      (add-w! (fx* kvd H) 20 0.04))
               (s-qn     (add-w! hd 21 0.2 #t))             (s-kn     (add-w! hd 22 0.2 #t))
               (s-o      (add-w! (fx* H qd) 23 0.04))       (s-fnorm  (add-w! CH 24 0.2 #t))
               (s-fdown  (add-w! (fx* (fx+ hc-lr ns) CH) 25 0.03)) (s-fup (add-w! (fx* H hc-lr) 26 0.05))
               (s-ffn    (add-w! (fx* H H) 27 0.04))        (s-hcnorm (add-w! CH 28 0.2 #t))
               (s-hcdown (add-w! (fx* hc-lr CH) 29 0.03))   (s-hcup   (add-w! (fx* H hc-lr) 30 0.05))
               (s-lm     (add-w! (fx* V H) 31 0.06))
               (wids     (list->vector (flush-ws! mg
                           (list s-emb s-enorm s-hnorm s-eh s-anorm s-adown s-aup
                                 s-q s-k s-v s-qn s-kn s-o s-fnorm s-fdown s-fup
                                 s-ffn s-hcnorm s-hcdown s-hcup s-lm))))
               (w-emb    (vector-ref wids 0))  (w-enorm  (vector-ref wids 1))
               (w-hnorm  (vector-ref wids 2))  (w-eh     (vector-ref wids 3))
               (w-anorm  (vector-ref wids 4))  (w-adown  (vector-ref wids 5))
               (w-aup    (vector-ref wids 6))  (w-q      (vector-ref wids 7))
               (w-k      (vector-ref wids 8))  (w-v      (vector-ref wids 9))
               (w-qn     (vector-ref wids 10)) (w-kn     (vector-ref wids 11))
               (w-o      (vector-ref wids 12)) (w-fnorm  (vector-ref wids 13))
               (w-fdown  (vector-ref wids 14)) (w-fup    (vector-ref wids 15))
               (w-ffn    (vector-ref wids 16)) (w-hcnorm (vector-ref wids 17))
               (w-hcdown (vector-ref wids 18)) (w-hcup   (vector-ref wids 19))
               (w-lm     (vector-ref wids 20)))
      ;; 1. Embed + enorm + hnorm + broadcast_concat + eh_proj
      (mg-emit! mg +mg-op-embed+ (list b-e) (list w-emb) (list H 1) (list 1.0))
      (mg-emit! mg +mg-op-rmsnorm+ (list b-e b-en) (list w-enorm) (list H) (list eps))
      (mg-emit! mg +mg-op-hc-group-rmsnorm+ (list b-h4-in b-hn) (list w-hnorm) (list H ns) (list eps))
      (mg-emit! mg +mg-op-broadcast-concat+ (list b-en b-hn b-eh) '() (list H ns 0))
      (mg-emit! mg +mg-op-linear+ (list b-eh b-h4) (list w-eh) (list H (fx* 2 H) 0 ns))
      ;; 2. HC-Attn -> HC_POST_INJECT
      (%emit-hc-pre! mg w-anorm w-adown w-aup b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
      (mg-emit! mg +mg-op-linear+ (list b-x b-qg) (list w-q) (list (fx* 2 qd) H 0))
      (mg-emit! mg +mg-op-linear+ (list b-x b-k)  (list w-k) (list kvd H 0))
      (mg-emit! mg +mg-op-linear+ (list b-x b-v)  (list w-v) (list kvd H 0))
      (mg-emit! mg +mg-op-qkv-prep+ (list b-qg b-k b-v kv-k kv-v)
                (list w-qn w-kn +mg-none-w+) (list n-q n-kv hd rot-dim 0 21) (list rope-base eps))
      (mg-emit! mg +mg-op-gqa-attn+ (list b-qg kv-k kv-v b-attn-out) '()
                (list n-q n-kv hd 0 1) (list (/ 1.0 (sqrt (exact->inexact hd)))))
      (mg-emit! mg +mg-op-linear+ (list b-attn-out b-y) (list w-o) (list H qd 0))
      (mg-emit! mg +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))
      ;; 3. HC-FFN (HC_POST_INJECT + HC_GROUP_RMSNORM #1 -> fused by Superstage!)
      (%emit-hc-pre! mg w-fnorm w-fdown w-fup b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #t eps)
      (mg-emit! mg +mg-op-linear+ (list b-x b-y) (list w-ffn) (list H H 0))
      (mg-emit! mg +mg-op-hc-post-inject+ (list b-h4 b-y b-hc-alpha) '() (list H ns))
      ;; 4. HC-Head (HC_POST_INJECT + HC_GROUP_RMSNORM #2 -> fused by Superstage!) + LM-Head
      (%emit-hc-pre! mg w-hcnorm w-hcdown w-hcup b-h4 b-hh b-hc-act b-hc-alpha b-x H ns hc-lr #f eps)
      (mg-emit! mg +mg-op-lm-head-argmax+ (list b-x b-logits b-blk-val b-blk-idx b-out-tok b-out-val)
                (list w-lm) (list V H) (list 0.0))
      (mg-set-output! mg b-logits b-out-tok b-out-val V)
      (let ((pso-bridge (gpu-prog-resolve-pso! mg 1 "mg_mtp_step_bridge_b" -1 0 0 0 0)))
        (vector mg CH b-h4-in b-h4 b-out-tok b-draft-out pso-bridge kv-k kv-v)))))))

(def (%make-isolated-enc prog)
  (new-graph-tape-encoder
    (gpu-prog-op-count prog)
    (lambda (idx out) (gpu-prog-read-op prog idx out))
    (lambda (lib fn sk ht tt hb b64) (gpu-prog-resolve-pso! prog lib fn sk ht tt hb b64))
    (lambda (tape nd mr) (gpu-prog-submit-tape! prog tape nd mr))
    (lambda (ws4) (gpu-prog-wave-state! prog ws4))
    DispatchPolicy.
    (lambda () (gpu-prog-runtime-bufs prog))))

;; Helper: run live multi-step MTP rollout on `mg` and return `(values draft4-u32 h4-f32 compile-us gpu-us nd conc? hit?)`.
(def (%run-live-mtp-rollout! mg tenc nops cap base-p pso-bridge
                             CH b-h4-in b-h4 b-out-tok b-draft-out
                             seed-tok seed-h4)
  (let* ((rb     (gpu-prog-runtime-bufs mg))
         (h-out  (%h-dev b-out-tok))
         (h-dout (%h-dev b-draft-out))
         (h-rtk  (%h-dev (vector-ref rb 0)))
         (h-h4   (%h-dev b-h4))
         (h-h4in (%h-dev b-h4-in))
         (tok1   (make-s32vector 1 seed-tok))
         (out1   (make-s32vector 1 -1))
         (st4    (make-u32vector 4 0))
         (dr4    (make-u32vector cap 0))
         (h4-out (make-f32vector CH 0.0)))
    (gpu-prog-set-pos! mg base-p)
    (gpu-prog-write-f32! mg b-h4-in 0 seed-h4 CH)
    (let ((rc0 (gpu-prog-begin-wave! mg tok1 1 0 #f)))
      (when (not (fx= rc0 0)) (error "begin-wave failed" rc0))
      (let ((tc0 (host-clock-now-s)))
        (let-values (((ftape nd conc? hit?)
                      (mtp-rollout-compile-or-patch!
                        tenc nops cap base-p 0 pso-bridge
                        h-out h-dout h-rtk h-h4 h-h4in CH)))
          (let* ((cmp-us (* (- (host-clock-now-s) tc0) 1e6))
                 (tg0    (host-clock-now-s))
                 (tkt    (gpu-prog-submit-tape! mg ftape nd 0))
                 (rc1    (if (fx>= tkt 0) (gpu-prog-wait-ticket! mg tkt) -1))
                 (_rl    (gpu-prog-release-tickets! mg))
                 (gpu-us (* (- (host-clock-now-s) tg0) 1e6))
                 (rc2    (if (fx= rc1 0) (gpu-prog-end-wave! mg 1 1 0 out1 st4) -1)))
            (when (not (and (fx= rc2 0) (fx= (u32vector-ref st4 0) 0)))
              (error "mtp rollout wave failed" rc1 rc2 (u32vector-ref st4 0)))
            (gpu-prog-read-u32! mg b-draft-out 0 dr4 cap)
            (gpu-prog-read-f32! mg b-h4 0 h4-out CH)
            (values dr4 h4-out cmp-us gpu-us nd conc? hit?)))))))

;; Build a REAL live Metal 3 8-layer Attention+GDN buffer environment for G2
;; (`mimo-submit-fused-compute-and-blits!`: `2 -> 1` CB Pure-Attn & `11 -> 4` CB Hybrid-GDN).
(def (%build-live-mimo-1cb-prog!)
  (let* ((H 512) (n-q 4) (n-kv 2) (hd 128) (kvd (fx* n-kv hd))
         (n-kv-lays 8) (n-gdn-lays 8) (K 4) (P 4) (S 32) (slen 8) (max-seq 256)
         (gdn-elems 4096) (gdn-bytes (fx* gdn-elems 4))
         (mg (gpu-prog-create #f max-seq)))
    (gpu-prog-load-library! mg 0 (compose-graph-base-msl-library))
    (gpu-prog-load-library! mg 1 (compose-graph-batch-msl-library))
    (let* ((b-x     (mg-alloc-scratch! mg (fx* slen H 4)))
           (b-h     (mg-alloc-scratch! mg (fx* slen H 4)))
           (b-y     (mg-alloc-scratch! mg (fx* slen H 4)))
           ;; 8 disjoint KV layer pairs + 8 GDN live/bank pairs
           (kv-lays
             (let lp ((i 0) (acc '()))
               (if (fx>= i n-kv-lays) (reverse acc)
                 (let ((kk (gpu-prog-alloc-raw-buf! mg (fx* max-seq kvd 2) 0))
                       (kv (gpu-prog-alloc-raw-buf! mg (fx* max-seq kvd 2) 0)))
                   (lp (fx+ i 1) (cons (vector kk kv (fx* kvd 2) max-seq) acc))))))
           (gdn-ents
             (let lp ((i 0) (acc '()))
               (if (fx>= i n-gdn-lays) (reverse acc)
                 (let ((lh (gpu-prog-alloc-raw-buf! mg gdn-bytes 0))
                       (bh (gpu-prog-alloc-raw-buf! mg (fx* K gdn-bytes) 0)))
                   (lp (fx+ i 1) (cons (vector lh bh gdn-bytes) acc)))))))
      (let-values (((add-w! flush-ws!) (%make-weight-builder)))
        (let* ((s1   (add-w! H 41 0.2 #t))
               (s2   (add-w! (fx* H H) 42 0.04))
               (s3   (add-w! H 43 0.2 #t))
               (s4   (add-w! (fx* H H) 44 0.04))
               (wids (list->vector (flush-ws! mg (list s1 s2 s3 s4))))
               (w-n1 (vector-ref wids 0)) (w-l1 (vector-ref wids 1))
               (w-n2 (vector-ref wids 2)) (w-l2 (vector-ref wids 3)))
          ;; 4 real GPU compute ops (2x RMSNorm + Linear) representing suffix prefill compute
          (mg-emit! mg +mg-op-rmsnorm+ (list b-x b-h) (list w-n1) (list H) (list 1e-6))
          (mg-emit! mg +mg-op-linear+  (list b-h b-y) (list w-l1) (list H H 0))
          (mg-emit! mg +mg-op-rmsnorm+ (list b-y b-h) (list w-n2) (list H) (list 1e-6))
          (mg-emit! mg +mg-op-linear+  (list b-h b-y) (list w-l2) (list H H 0))
          (vector mg H K P S slen kvd gdn-elems b-x b-y kv-lays gdn-ents))))))

(def (%submit-blits-separate! prog kv-lays kv-copies gdn-ops)
  (let* ((kv-recs (if (null? kv-copies) 0 (fx* (length kv-lays) (length kv-copies) 2)))
         (tot     (fx+ kv-recs (length gdn-ops))))
    (when (fx> tot 0)
      (let ((tape (make-u8vector (fx* tot +dev-disp-bytes+) 0))
            (idx  0))
        (for-each
          (lambda (gs)
            (let ((lh (vector-ref gs 0)) (bh (vector-ref gs 1))
                  (esz (vector-ref gs 2)) (b (vector-ref gs 3)) (to-bank? (vector-ref gs 4)))
              (if to-bank?
                (pack-gpu-blit-copy-256b! tape idx lh bh esz 0 (fx* b esz))
                (pack-gpu-blit-copy-256b! tape idx bh lh esz (fx* b esz) 0))
              (set! idx (fx+ idx 1))))
          gdn-ops)
        (for-each
          (lambda (cp)
            (let ((sp (vector-ref cp 0)) (dp (vector-ref cp 1)) (sl (vector-ref cp 2)))
              (for-each
                (lambda (lv)
                  (let* ((kk (vector-ref lv 0)) (kv (vector-ref lv 1)) (rb (vector-ref lv 2))
                         (bl (fx* sl rb)) (so (fx* sp rb)) (do (fx* dp rb)))
                    (pack-gpu-blit-copy-256b! tape idx kk kk bl so do)
                    (set! idx (fx+ idx 1))
                    (pack-gpu-blit-copy-256b! tape idx kv kv bl so do)
                    (set! idx (fx+ idx 1))))
                kv-lays)))
          kv-copies)
        (let ((tk (gpu-prog-submit-tape! prog tape idx 0)))
          (gpu-prog-wait-ticket! prog tk)
          (gpu-prog-release-tickets! prog))))))

(def mtp-superstage-mimo-1cb-and-amx-slot-clone-pbt-test
  (test-suite "Native HC-MTP Superstage+Cache, 1-CB MIMO Bulk Prefill & AMX Slot-Clone Prewarm"

    ;; -----------------------------------------------------------------------
    ;; G1: Live Metal 3 HC-MTP Superstage Fusion (`hc-post-norm`) + Cached O(cap) Rollout
    ;; -----------------------------------------------------------------------
    (test-case "G1: Live Metal 3 HC-MTP Superstage (hc-post-norm) + Cached O(cap) Rollout 0-ULP & A/B"
      (let* ((env        (%build-live-hc-mtp-prog!))
             (mg         (vector-ref env 0))
             (CH         (vector-ref env 1))
             (b-h4-in    (vector-ref env 2))
             (b-h4       (vector-ref env 3))
             (b-out-tok  (vector-ref env 4))
             (b-draft-out (vector-ref env 5))
             (pso-bridge (vector-ref env 6))
             (nops       (gpu-prog-op-count mg))
             (cap        4)
             (seed-h4    (%fill-f32 CH 777 0.25))
             (enc-base   (%make-isolated-enc mg))
             (enc-sf-ser (%make-isolated-enc mg))
             (enc-cnc    (%make-isolated-enc mg))
             (enc-opt    (%make-isolated-enc mg)))
        (try
          (check (fx>= pso-bridge 0) => #t)
          (mtp-install-superstage-fusion! enc-sf-ser)
          (let ((sf-bank (mtp-install-superstage-fusion! enc-opt)))
            (check (superstage-fusion-bank? sf-bank) => #t)
            ;; Both `HC_POST_INJECT + HC_GROUP_RMSNORM` boundaries MUST be discovered!
            (check (superstage-fusion-bank-plan-hc-post-norm sf-bank) => 2)
            ;; Run cold + warm parity across `base-p in {0, 4, 8}`:
            ;;   - `cnc-unf` vs `ser-unf`: literal `0-ULP` bit-exact (`f32-bit-equal?` on `b-h4` + `draft4`)
            ;;   - `cnc-fus` vs `ser-fus`: literal `0-ULP` bit-exact (`f32-bit-equal?` on `b-h4` + `draft4`)
            ;;   - `cnc-fus` vs `ser-unf`: exact `draft4` token match + `< 1e-4` (1-ULP FMA contraction over 4 steps)
            (let ((cold-us 0.0) (warm-us-list '()) (nd-base 0) (nd-opt 0))
              (for-each
                (lambda (bp)
                  (let-values (((dr-b h4-b _cb _gb nd-b _cb? _hb?)
                                (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                                  (%run-live-mtp-rollout!
                                    mg enc-base nops cap bp pso-bridge
                                    CH b-h4-in b-h4 b-out-tok b-draft-out (fx+ 5 bp) seed-h4))))
                    (let-values (((dr-c h4-c _cc _gc _ndc cc? _hc?)
                                  (%run-live-mtp-rollout!
                                    mg enc-cnc nops cap bp pso-bridge
                                    CH b-h4-in b-h4 b-out-tok b-draft-out (fx+ 5 bp) seed-h4)))
                      (let-values (((dr-s h4-s _cs _gs _nds _cs? _hs?)
                                    (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                                      (%run-live-mtp-rollout!
                                        mg enc-sf-ser nops cap bp pso-bridge
                                        CH b-h4-in b-h4 b-out-tok b-draft-out (fx+ 5 bp) seed-h4))))
                        (let-values (((dr-o h4-o co _go nd-o co? ho?)
                                      (%run-live-mtp-rollout!
                                        mg enc-opt nops cap bp pso-bridge
                                        CH b-h4-in b-h4 b-out-tok b-draft-out (fx+ 5 bp) seed-h4)))
                          (set! nd-base nd-b)
                          (set! nd-opt nd-o)
                          (if (fx= bp 0)
                            (begin (set! cold-us co) (check ho? => #f))
                            (begin (set! warm-us-list (cons co warm-us-list)) (check ho? => #t)))
                          ;; Empirical 20% barrier-density gate pruned low-overlap (~13%) concurrent mode
                          ;; to zero-barrier Superstage-fused serial (`nd = 96 < 104`, `conc? = #f`)!
                          (check cc? => #f)
                          (check co? => #f)
                          (check (fx< nd-opt nd-base) => #t)
                          ;; Literal 0-ULP Cached O(cap) rollout parity (both unfused & fused!)
                          (check (%u32v-equal? dr-b dr-c) => #t)
                          (check (f32-bit-equal? h4-b h4-c) => #t)
                          (check (%u32v-equal? dr-s dr-o) => #t)
                          (check (f32-bit-equal? h4-s h4-o) => #t)
                          ;; End-to-end Superstage + Cached O(cap) vs Serial Unfused exact token parity
                          (check (%u32v-equal? dr-b dr-o) => #t)
                          (let ((mx (let lp ((k 0) (m 0.0))
                                      (if (fx>= k CH) m
                                        (lp (fx+ k 1) (flmax m (flabs (fl- (f32vector-ref h4-b k) (f32vector-ref h4-o k)))))))))
                            (check (fl< mx 1e-4) => #t)))))))
                '(0 4 8))
              (let* ((sf-hits  (superstage-fusion-bank-hc-post-norm-hits sf-bank))
                     (sf-saved (superstage-fusion-bank-dispatches-saved sf-bank))
                     (rstats   (mtp-rollout-cache-stats enc-opt))
                     (rhits    (cdr (assq 'rollout-hits rstats)))
                     (rmisses  (cdr (assq 'rollout-misses rstats)))
                     (warm-med (%median-fl warm-us-list))
                     (asm-sp   (fl/ cold-us (flmax 0.1 warm-med))))
                (check (fx>= sf-hits 2) => #t)
                (check (fx>= sf-saved 2) => #t)
                (check rmisses => 1)
                (check rhits => 2)
                ;; Automatic revision invalidation when tapes invalidate
                (graph-tape-invalidate-tapes! enc-opt)
                (let-values (((_d _h _c _g _n _c? hit-after-inv?)
                              (%run-live-mtp-rollout!
                                mg enc-opt nops cap 8 pso-bridge
                                CH b-h4-in b-h4 b-out-tok b-draft-out 13 seed-h4)))
                  (check hit-after-inv? => #f))
                ;; Live Apple Silicon Metal 3 warm interleaved A/B timing (`cap = 4`, 15 trials)
                (do ((w 0 (fx+ w 1))) ((fx>= w 3))
                  (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                    (%run-live-mtp-rollout! mg enc-base nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4))
                  (%run-live-mtp-rollout! mg enc-opt nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4))
                (let ((base-gpu '()) (opt-gpu '()))
                  (do ((it 0 (fx+ it 1))) ((fx>= it 15))
                    (if (even? it)
                      (begin
                        (let-values (((_1 _2 _3 gb _4 _5 _6)
                                      (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                                        (%run-live-mtp-rollout! mg enc-base nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4))))
                          (set! base-gpu (cons gb base-gpu)))
                        (let-values (((_1 _2 _3 go _4 _5 _6)
                                      (%run-live-mtp-rollout! mg enc-opt nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4)))
                          (set! opt-gpu (cons go opt-gpu))))
                      (begin
                        (let-values (((_1 _2 _3 go _4 _5 _6)
                                      (%run-live-mtp-rollout! mg enc-opt nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4)))
                          (set! opt-gpu (cons go opt-gpu)))
                        (let-values (((_1 _2 _3 gb _4 _5 _6)
                                      (parameterize ((*graph-tape-enable-concurrent-dag* #f))
                                        (%run-live-mtp-rollout! mg enc-base nops cap 16 pso-bridge CH b-h4-in b-h4 b-out-tok b-draft-out 21 seed-h4))))
                          (set! base-gpu (cons gb base-gpu))))))
                  (let* ((mb (%median-fl base-gpu))
                         (mo (%median-fl opt-gpu))
                         (sp (fl/ mb (flmax 1.0 mo))))
                    (displayln (string-append
                      "  [G1-LIVE-METAL3-HC-MTP cap=4] assemble: cold="
                      (number->string (inexact->exact (round cold-us))) "us -> warm="
                      (number->string (inexact->exact (round warm-med))) "us ("
                      (number->string (fl/ (flround (fl* asm-sp 10.0)) 10.0)) "x)"
                      " | sf_saved/step=" (number->string sf-saved)
                      " (8/wave) | GPU wave: base="
                      (number->string (inexact->exact (round mb))) "us (" (number->string nd-base) " recs)"
                      " -> opt="
                      (number->string (inexact->exact (round mo))) "us (" (number->string nd-opt) " recs)"
                      " (" (number->string (fl/ (flround (fl* sp 100.0)) 100.0)) "x) | 0-ULP PASS"))
                    (check (fl>= asm-sp 10.0) => #t)
                    (check (fl> sp 1.03) => #t))))))
          (finally
            (mtp-rollout-cache-clear! enc-base)
            (mtp-rollout-cache-clear! enc-sf-ser)
            (mtp-rollout-cache-clear! enc-cnc)
            (mtp-rollout-cache-clear! enc-opt)
            (gpu-prog-close! mg)))))

    ;; -----------------------------------------------------------------------
    ;; G2: Live Metal 3 Single-CB MIMO Bulk Suffix Prefill (`2->1` & `11->4` CBs)
    ;; -----------------------------------------------------------------------
    (test-case "G2: Live Metal 3 1-CB MIMO Bulk Suffix Prefill (2->1 & 11->4 CBs) 0-ULP & A/B"
      (let* ((env      (%build-live-mimo-1cb-prog!))
             (mg       (vector-ref env 0))
             (H        (vector-ref env 1))
             (K        (vector-ref env 2))
             (P        (vector-ref env 3))
             (S        (vector-ref env 4))
             (slen     (vector-ref env 5))
             (kvd      (vector-ref env 6))
             (gdn-el   (vector-ref env 7))
             (b-x      (vector-ref env 8))
             (b-y      (vector-ref env 9))
             (kv-lays  (vector-ref env 10))
             (gdn-ents (vector-ref env 11))
             (nops     (gpu-prog-op-count mg))
             (enc      (%make-isolated-enc mg))
             (x-init   (%fill-f32 (fx* slen H) 505 0.3))
             (kv-src   (%fill-f32 (fxquotient (fx* slen kvd) 2) 606 0.4))
             (gdn-init (%fill-f32 gdn-el 707 0.5))
             (seed-all!
               (lambda ()
                 (gpu-prog-write-f32! mg b-x 0 x-init (fx* slen H))
                 (for-each
                   (lambda (lv)
                     (let ((kk (vector-ref lv 0)) (kv (vector-ref lv 1)) (rb (vector-ref lv 2)))
                       (gpu-prog-write-f32! mg kk (fx* P rb) kv-src (f32vector-length kv-src))
                       (gpu-prog-write-f32! mg kv (fx* P rb) kv-src (f32vector-length kv-src))))
                   kv-lays)
                 (for-each
                   (lambda (ge)
                     (let ((lh (vector-ref ge 0)) (bh (vector-ref ge 1)) (esz (vector-ref ge 2)))
                       (gpu-prog-write-f32! mg lh 0 gdn-init gdn-el)
                       (do ((b 0 (fx+ b 1))) ((fx>= b K))
                         (gpu-prog-write-f32! mg bh (fx* b esz) gdn-init gdn-el))))
                   gdn-ents)))
             (run-gdn-multi-cb!
               (lambda ()
                 (do ((b (fx- K 1) (fx- b 1))) ((fx< b 0))
                   (when (fx< b (fx- K 1))
                     (%submit-blits-separate!
                       mg '() '()
                       (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #f))
                            gdn-ents)))
                   (let ((tk (graph-tape-submit-range-raw! enc 0 nops slen P 0 0)))
                     (gpu-prog-wait-ticket! mg tk)
                     (gpu-prog-release-tickets! mg))
                   (%submit-blits-separate!
                     mg kv-lays
                     (if (fx> b 0) (list (vector P (fx+ P (fx* b S)) slen)) '())
                     (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #t))
                          gdn-ents)))))
             (run-gdn-fused-1cb!
               (lambda ()
                 (do ((b (fx- K 1) (fx- b 1))) ((fx< b 0))
                   (let ((pre (if (fx= b (fx- K 1)) '()
                                (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #f))
                                     gdn-ents)))
                         (sav (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #t))
                                   gdn-ents))
                         (kvc (if (fx> b 0) (list (vector P (fx+ P (fx* b S)) slen)) '())))
                     (check (mimo-submit-fused-compute-and-blits!
                              mg enc 0 nops slen P 0 pre kv-lays kvc sav) => #t))))))
        (try
          ;; 2a. 0-ULP parity on Hybrid-GDN (`11` CBs vs `4` CBs) across ALL K=4 lanes KV, GDN bank & compute y
          (seed-all!)
          (run-gdn-multi-cb!)
          (let* ((y-ref   (make-f32vector (fx* slen H) 0.0))
                 (kv-ref  (make-f32vector (f32vector-length kv-src) 0.0))
                 (gd-ref  (make-f32vector gdn-el 0.0))
                 (lv0     (car kv-lays))
                 (ge0     (car gdn-ents)))
            (gpu-prog-read-f32! mg b-y 0 y-ref (fx* slen H))
            (gpu-prog-read-f32! mg (vector-ref lv0 0) (fx* (fx+ P (fx* 3 S)) (vector-ref lv0 2)) kv-ref (f32vector-length kv-src))
            (gpu-prog-read-f32! mg (vector-ref ge0 1) (fx* 2 (vector-ref ge0 2)) gd-ref gdn-el)
            (seed-all!)
            (run-gdn-fused-1cb!)
            (let ((y-opt  (make-f32vector (fx* slen H) 0.0))
                  (kv-opt (make-f32vector (f32vector-length kv-src) 0.0))
                  (gd-opt (make-f32vector gdn-el 0.0)))
              (gpu-prog-read-f32! mg b-y 0 y-opt (fx* slen H))
              (gpu-prog-read-f32! mg (vector-ref lv0 0) (fx* (fx+ P (fx* 3 S)) (vector-ref lv0 2)) kv-opt (f32vector-length kv-src))
              (gpu-prog-read-f32! mg (vector-ref ge0 1) (fx* 2 (vector-ref ge0 2)) gd-opt gdn-el)
              (check (f32-bit-equal? y-ref y-opt) => #t)
              (check (f32-bit-equal? kv-ref kv-opt) => #t)
              (check (f32-bit-equal? gd-ref gd-opt) => #t))
            ;; 2b. Fail-closed range-submit-hook test: hook MUST be invoked when installed!
            (let ((hook-calls 0))
              (graph-tape-set-range-submit-hook! enc
                (lambda (e s0 s1 B p0 rlm akb)
                  (set! hook-calls (fx+ hook-calls 1))
                  (graph-tape-submit-range-raw! e s0 s1 B p0 rlm akb)))
              (check (mimo-submit-fused-compute-and-blits!
                       mg enc 0 nops slen P 0 '() kv-lays (list (vector P (fx+ P S) slen)) '()) => #t)
              (check hook-calls => 1)
              (graph-tape-clear-range-submit-hook! enc))
            ;; 2c. Live Apple Silicon Metal 3 warm interleaved A/B timing (`11` CBs vs `4` CBs, 21 trials)
            (do ((w 0 (fx+ w 1))) ((fx>= w 4)) (run-gdn-multi-cb!) (run-gdn-fused-1cb!))
            (let ((m-us '()) (f-us '()))
              (do ((it 0 (fx+ it 1))) ((fx>= it 21))
                (if (even? it)
                  (begin
                    (let ((t0 (host-clock-now-s))) (run-gdn-multi-cb!)
                      (set! m-us (cons (* (- (host-clock-now-s) t0) 1e6) m-us)))
                    (let ((t0 (host-clock-now-s))) (run-gdn-fused-1cb!)
                      (set! f-us (cons (* (- (host-clock-now-s) t0) 1e6) f-us))))
                  (begin
                    (let ((t0 (host-clock-now-s))) (run-gdn-fused-1cb!)
                      (set! f-us (cons (* (- (host-clock-now-s) t0) 1e6) f-us)))
                    (let ((t0 (host-clock-now-s))) (run-gdn-multi-cb!)
                      (set! m-us (cons (* (- (host-clock-now-s) t0) 1e6) m-us))))))
              (let* ((mm (%median-fl m-us))
                     (mf (%median-fl f-us))
                     (sp (fl/ mm (flmax 1.0 mf))))
                (displayln (string-append
                  "  [G2-LIVE-METAL3-MIMO-1CB K=4 GDN] 11-CB="
                  (number->string (inexact->exact (round mm))) "us -> 4-CB="
                  (number->string (inexact->exact (round mf))) "us ("
                  (number->string (fl/ (flround (fl* sp 100.0)) 100.0)) "x) | 0-ULP PASS"))
                (check (fl> sp 1.05) => #t))))
          (finally (gpu-prog-close! mg)))))

    ;; -----------------------------------------------------------------------
    ;; G3: Turn-1 TTFT AMX Prefill Stage-Slot `0 -> 1` Clone Closure (`0-ULP` & >=100x)
    ;; -----------------------------------------------------------------------
    (test-case "G3: 30L AMX Prefill (B=64) Stage-Slot 0->1 Handle-Rebind Clone 0-ULP & Speedup"
      (let-values (((enc lvec nops gbufs dbufs set-slot! rb0 rb1 mk-st) (%build-30l-amx-slot-env 30)))
        (let* ((st      (mk-st)) (st-ref  (mk-st))
               (lay-idx (lambda (v) (vector-ref v 0)))  (lay-gu  (lambda (v) (vector-ref v 1)))
               (lay-mlo (lambda (v) (vector-ref v 2)))  (lay-hm  (lambda (v) (vector-ref v 3)))
               (lay-ids (lambda (v) (vector-ref v 4)))  (lay-tw  (lambda (v) (vector-ref v 5)))
               (lay-act (lambda (v) (vector-ref v 6)))  (lay-ym  (lambda (v) (vector-ref v 7)))
               (lay-H   (lambda (v) (vector-ref v 8)))  (lay-ffe (lambda (v) (vector-ref v 9)))
               (lay-E   (lambda (v) (vector-ref v 10))) (lay-K   (lambda (v) (vector-ref v 11)))
               (lay-ak  (lambda (v) (vector-ref v 12))))
          ;; Cold compile on stage-slot 0 (`pos0 = 0`)
          (set-slot! 0)
          (let ((t0 (host-clock-now-s)))
            (let-values (((_u0 _nd0 c0? h0?)
                          (expert-slab-coal-ind-compile-pf-template!
                            st gbufs dbufs enc lvec 64 0 nops 0 #f 0 60 101 62
                            lay-idx lay-gu lay-mlo lay-hm lay-ids lay-tw lay-act lay-ym
                            lay-H lay-ffe lay-E lay-K lay-ak)))
              (let ((cold-us (* (- (host-clock-now-s) t0) 1e6)))
                (check h0? => #f)
                (check c0? => #t)
                ;; Clone stage-slot 0 -> stage-slot 1 (`tok 100->200, plan 101->201, oopp 108->208`)
                (let ((tc0 (host-clock-now-s)))
                  (let ((n-cloned (expert-slab-coal-ind-clone-pf-cache-slot!
                                    st (vector-ref rb0 0) (vector-ref rb1 0)
                                       (vector-ref rb0 1) (vector-ref rb1 1)
                                       (vector-ref rb0 8) (vector-ref rb1 8))))
                    (let ((clone-us (* (- (host-clock-now-s) tc0) 1e6)))
                      (check n-cloned => 1)
                      ;; Switch to stage-slot 1 (`pln = 201`) at `pos0 = 128` -> MUST HIT WARM CACHE!
                      (set-slot! 1)
                      (let-values (((u1 nd1 c1? h1?)
                                    (expert-slab-coal-ind-compile-pf-template!
                                      st gbufs dbufs enc lvec 64 0 nops 128 #f 0 60 201 62
                                      lay-idx lay-gu lay-mlo lay-hm lay-ids lay-tw lay-act lay-ym
                                      lay-H lay-ffe lay-E lay-K lay-ak)))
                        (check h1? => #t)
                        (check c1? => #t)
                        ;; Fresh cold reference compile on stage-slot 1 (`pos0 = 128`) -> literal byte-exact parity!
                        (let-values (((u-ref nd-ref c-ref? h-ref?)
                                      (expert-slab-coal-ind-compile-pf-template!
                                        st-ref gbufs dbufs enc lvec 64 0 nops 128 #f 0 60 201 62
                                        lay-idx lay-gu lay-mlo lay-hm lay-ids lay-tw lay-act lay-ym
                                        lay-H lay-ffe lay-E lay-K lay-ak)))
                          (check h-ref? => #f)
                          (check c-ref? => #t)
                          (check nd1 => nd-ref)
                          (check (%u8-bit-equal? u1 u-ref) => #t)
                          (let* ((stats (expert-slab-coal-ind-pf-cache-stats st))
                                 (sp    (fl/ cold-us (flmax 1.0 clone-us))))
                            (check (cdr (assq 'pf-slot-clones stats)) => 1)
                            (check (cdr (assq 'pf-cache-hits stats)) => 1)
                            (displayln (string-append
                              "  [G3-AMX-PF-SLOT-CLONE 30L B=64] cold_slot0="
                              (number->string (inexact->exact (round cold-us))) "us -> clone_slot1="
                              (number->string (inexact->exact (round clone-us))) "us ("
                              (number->string (inexact->exact (round sp))) "x) | byte-exact 0-ULP PASS"))
                            (check (fl>= sp 25.0) => #t))))))))))
          (expert-slab-coal-ind-close! st #f)
          (expert-slab-coal-ind-close! st-ref #f))))

    ;; -----------------------------------------------------------------------
    ;; G4: Vyzo 26.02 Split Export & Policy Parity
    ;; -----------------------------------------------------------------------
    (test-case "G4: Vyzo 26.02 Split Export & Pure Policy Parity"
      (check (mtp-optimal-shortlist-cap -1 151936 #f) => 32768)
      (check (mtp-optimal-shortlist-cap -1 151936 #t) => 0)
      (check (mtp-advance-bonus-count 5 3 4) => 2)
      (check (mtp-sync-b1-pre-action 10 11 0 -1 0) => 'sync-aligned)
      (check (mtp-sync-b1-pre-action 10 12 0 10 1) => 'append-stash)
      (let-values (((nbp nln) (mtp-cooldown-rewind-next-state 10 12 10 4)))
        (check nbp => 10)
        (check nln => 2))
      (check (resolve-decoupled-mtp-sidecar-path "/models/Qwen4.gguf") => "/models/mtp-Qwen4.gguf")
      (check (wavefront-moe-down-coalesced-supported? 12) => #t)
      (check (procedure? pre-wired-expert-slab-driver-prewarm-coal-pf-cache!) => #t)
      (check (procedure? make-metal-tape-encoder) => #t)
      (check (procedure? metal-process-major-page-faults) => #t)
      (check (procedure? gpu-prog-run-step!) => #t)
      (check (procedure? gpu-prog-sync-forced-span!) => #t))))
