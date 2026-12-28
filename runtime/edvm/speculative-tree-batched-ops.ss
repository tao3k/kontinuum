;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/speculative-tree-batched-ops
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Wave-Scoped Persistent Lock-Free `HostThreadCap.` SMP Worker Pool,
;;; Weight-Shared Batched GQA `Q/K/V/O` Attention, and Hoisted-Weight SMP
;;; Batched `LM-Head` Finalization for Speculative Epistemic Trees
;;; (`< 400` LOC, zero C/FFI, zero OS mutexes, `0-ULP` bit-exact parity).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-spawn/name host-thread-join!
                 host-thread-current host-thread-send host-thread-receive
                 hermetic-virtual-thread?)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 axpy-f32! rmsnorm-f32! argmax-f32)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 fnv64-f32vector)
        (only-in :tao3k/kontinuum/std/ops/tensor-batch-ops
                 row-block-shard-bounds matvec-rows-offset-batch-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset
                 vocab-bitset? vocab-bitset-allows?)
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-row-scratch
                 forward-row-scratch? forward-row-scratch-reuse-hits)
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        "./speculative-epistemic-tree-core.ss")

(export
  (struct-out stree-smp-pool)
  create-stree-smp-pool
  stree-smp-pool-destroy!
  stree-smp-pool-dispatch!
  stree-smp-pool-row-block-matvec!
  speculative-tree-exec-raw-moe-group-pooled!
  speculative-tree-exec-shared-ffn-batch-pooled!
  speculative-tree-exec-layer-attn-and-ffn-norm!
  speculative-tree-finalize-logits-batch!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Wave-Scoped Persistent Lock-Free `HostThreadCap.` SMP Pool ───────────────

(defstruct stree-smp-pool
  ((workers : :fixnum)
   (helpers : :vector)
   (cells : :vector)
   (main-cell : :f64vector)
   (epoch : :fixnum)
   (spawns : :fixnum)
   (dispatches : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/edvm#stree-smp-pool)

(def (%stree-pool-worker-loop (cell : :f64vector))
  (let lp ()
    (let ((msg (host-thread-receive)))
      (unless (eq? msg 'shutdown)
        (let ((epoch  (vector-ref msg 0))
              (cursor (vector-ref msg 1))
              (n      (vector-ref msg 2))
              (fn     (vector-ref msg 3))
              (reply  (vector-ref msg 4))
              (err    #f))
          (try
            (let claim ()
              (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
                (when (fx< idx n)
                  (fn idx cell)
                  (claim))))
            (catch (e) (set! err e)))
          (host-thread-send reply (cons epoch err))
          (lp))))))

(def (create-stree-smp-pool (smp-w : :fixnum))
  (if (or (fx<= smp-w 1) (hermetic-virtual-thread? (host-thread-current)))
    #f
    (let* ((nh    (fx- smp-w 1))
           (hs    (make-vector nh #f))
           (cells (make-vector nh #f))
           (mcell (make-f64vector 12 0.0)))
      (let lp ((i 0))
        (when (fx< i nh)
          (let ((c (make-f64vector 12 0.0)))
            (vector-set! cells i c)
            (vector-set! hs i
              (host-thread-spawn/name
                (string->symbol (string-append "edvm-stree-pool-" (number->string i)))
                (lambda () (%stree-pool-worker-loop c)))))
          (lp (fx+ i 1))))
      (speculative-tree-record-telemetry! 12 nh)
      (make-stree-smp-pool smp-w hs cells mcell 0 nh 0))))

(def (stree-smp-pool-destroy! pool) => :void
  (when (stree-smp-pool? pool)
    (let* ((hs (stree-smp-pool-helpers pool)) (nh (vector-length hs)))
      (let slp ((i 0))
        (when (fx< i nh)
          (let ((th (vector-ref hs i))) (when th (host-thread-send th 'shutdown)))
          (slp (fx+ i 1))))
      (let jlp ((i 0))
        (when (fx< i nh)
          (let ((th (vector-ref hs i)))
            (when th (host-thread-join! th) (vector-set! hs i #f)))
          (jlp (fx+ i 1))))))
  (void))

(def (stree-smp-pool-dispatch! pool (n : :fixnum) (fn : :procedure)) => :void
  (cond
    ((fx<= n 0) (void))
    ((or (not (stree-smp-pool? pool)) (fx<= n 1) (fx<= (stree-smp-pool-workers pool) 1))
     (let ((mc (if (stree-smp-pool? pool) (stree-smp-pool-main-cell pool) (make-f64vector 12 0.0))))
       (let lp ((i 0))
         (when (fx< i n) (fn i mc) (lp (fx+ i 1))))))
    (else
     (using (p pool :- stree-smp-pool)
       (let* ((epoch  (fx+ p.epoch 1))
              (nh     (vector-length p.helpers))
              (k      (fxmin nh (fx- n 1)))
              (cursor (make-atomic-fxbox 0))
              (me     (host-thread-current))
              (pkt    (vector epoch cursor n fn me))
              (merr   #f)
              (werr   #f))
         (set! p.epoch epoch)
         (set! p.dispatches (fx+ p.dispatches 1))
         (let slp ((w 0))
           (when (fx< w k)
             (host-thread-send (vector-ref p.helpers w) pkt)
             (slp (fx+ w 1))))
         (try
           (let claim ()
             (let ((idx (atomic-fxbox-fetch-add! cursor 1 (memory-order acquire-release))))
               (when (fx< idx n)
                 (fn idx p.main-cell)
                 (claim))))
           (catch (e) (set! merr e)))
         (let rlp ((got 0))
           (when (fx< got k)
             (let ((rep (host-thread-receive)))
               (if (and (pair? rep) (fx= (car rep) epoch))
                 (begin
                   (when (and (not werr) (cdr rep)) (set! werr (cdr rep)))
                   (rlp (fx+ got 1)))
                 (rlp got)))))
         (when merr (raise merr))
         (when werr (raise werr))))))
  (void))

(def (stree-smp-pool-row-block-matvec! pool (w : :f32vector) (w-off : :fixnum)
                                       (xbs : :vector) (outs : :vector)
                                       (m : :fixnum) (rows : :fixnum) (cols : :fixnum)
                                       (ser-cell : :f64vector)) => :void
  (when (and (fx> m 0) (fx> rows 0))
    (speculative-tree-record-telemetry! 8 1)
    (let ((eff-w (if (and (stree-smp-pool? pool) (fx>= rows 32))
                   (fxmin (stree-smp-pool-workers pool) (fxmax 1 (fxquotient rows 16)))
                   1)))
      (if (fx<= eff-w 1)
        (matvec-rows-offset-batch-f32! w w-off xbs outs m cols 0 rows ser-cell)
        (begin
          (speculative-tree-record-telemetry! 9 1)
          (stree-smp-pool-dispatch! pool eff-w
            (lambda (k cell)
              (let-values (((r0 r1) (row-block-shard-bounds rows eff-w k)))
                (when (fx< r0 r1)
                  (matvec-rows-offset-batch-f32! w w-off xbs outs m cols r0 r1 cell)))))))))
  (void))

(def (speculative-tree-exec-raw-moe-group-pooled!
       pool (wg : :f32vector) (wu : :f32vector) (wd : :f32vector) (eid : :fixnum)
       (xbs : :vector) (gbs : :vector) (ubs : :vector) (abs : :vector)
       (outs : :vector) (m : :fixnum) (hdim : :fixnum) (moed : :fixnum)
       (act-fn : :procedure) (ser-cell : :f64vector)) => :void
  (let ((b1 (fx* eid (fx* moed hdim))) (b3 (fx* eid (fx* hdim moed))))
    (stree-smp-pool-row-block-matvec! pool wg b1 xbs gbs m moed hdim ser-cell)
    (stree-smp-pool-row-block-matvec! pool wu b1 xbs ubs m moed hdim ser-cell)
    (let jlp ((j 0))
      (when (fx< j m)
        (act-fn (vector-ref gbs j) (vector-ref ubs j) (vector-ref abs j) moed)
        (jlp (fx+ j 1))))
    (stree-smp-pool-row-block-matvec! pool wd b3 abs outs m hdim moed ser-cell))
  (void))

(def (speculative-tree-exec-shared-ffn-batch-pooled!
       pool (wg : :f32vector) (wu : :f32vector) (wd : :f32vector)
       (xbs : :vector) (outs : :vector) (m : :fixnum) (hdim : :fixnum) (ffnd : :fixnum)
       (act-fn : :procedure) (ser-cell : :f64vector)
       (gbs-opt #f) (ubs-opt #f) (abs-opt #f)) => :void
  (when (and (fx> m 0) (fx> ffnd 0))
      (let ((gbs (if (vector? gbs-opt) gbs-opt (make-vector m #f)))
            (ubs (if (vector? ubs-opt) ubs-opt (make-vector m #f)))
            (abs (if (vector? abs-opt) abs-opt (make-vector m #f))))
        (unless (and (vector? gbs-opt) (vector? ubs-opt) (vector? abs-opt))
          (let ilp ((j 0))
            (when (fx< j m)
              (vector-set! gbs j (make-f32vector ffnd 0.0))
              (vector-set! ubs j (make-f32vector ffnd 0.0))
              (vector-set! abs j (make-f32vector ffnd 0.0))
              (ilp (fx+ j 1)))))
        (stree-smp-pool-row-block-matvec! pool wg 0 xbs gbs m ffnd hdim ser-cell)
        (stree-smp-pool-row-block-matvec! pool wu 0 xbs ubs m ffnd hdim ser-cell)
        (let alp ((j 0)) (when (fx< j m) (act-fn (vector-ref gbs j) (vector-ref ubs j) (vector-ref abs j) ffnd) (alp (fx+ j 1))))
        (stree-smp-pool-row-block-matvec! pool wd 0 abs outs m hdim ffnd ser-cell)))
  (void))

;; ── Weight-Shared Batched GQA `Q/K/V/O` Layer Attention (`0-ULP` Exact) ──────

(def (%stree-layer-gqa-eligible? m lw (msurv : :fixnum)) => :boolean
  (and (fx>= msurv 2)
       (not (fx= (model-state-kind m) +state-mla-latent+))
       (not (fx= (layer-weights-kind lw) +layer-linear-ssm+))
       (f32vector? (layer-weights-wq lw))
       (f32vector? (layer-weights-wk lw))
       (f32vector? (layer-weights-wo lw))))

(def (%zero-f32vec! (v : :f32vector) (n : :fixnum)) => :void
  (let lp ((i 0))
    (when (##fx< i n) (##f32vector-set! v i 0.0) (lp (##fx+ i 1))))
  (void))

(def (speculative-tree-exec-layer-attn-and-ffn-norm!
       m (l : :fixnum) lw (svec : :vector) (seqs : :vector) (poses : :s32vector)
       (hrows : :vector) (xb-v : :vector) (xb2-v : :vector)
       (msurv : :fixnum) (base-pos : :fixnum) pool (ser-cell : :f64vector)
       (q-v-opt #f) (k-v-opt #f) (v-v-opt #f) (ao-v-opt #f) (row-sc #f))
  (let ((hdim  (model-hidden-dim m))
        (hits0 (if (forward-row-scratch? row-sc) (forward-row-scratch-reuse-hits row-sc) 0)))
    (if (not (%stree-layer-gqa-eligible? m lw msurv))
      (begin
        (let alp ((k 0))
          (when (fx< k msurv)
            (when (fx> k 0)
              (let ((pid (speculative-tree-node-parent-id (vector-ref svec k))))
                (speculative-tree-sync-frontier-layer!
                  m l lw (vector-ref seqs pid) (vector-ref seqs k)
                  base-pos (s32vector-ref poses pid))))
            (forward-row-layer-attn-and-ffn-norm!
              m l l (vector-ref seqs k) (s32vector-ref poses k)
              (vector-ref hrows k) (vector-ref xb-v k) (vector-ref xb2-v k) #f row-sc)
            (%zero-f32vec! (vector-ref xb2-v k) hdim)
            (alp (fx+ k 1))))
        (when (forward-row-scratch? row-sc)
          (let ((dh (fx- (forward-row-scratch-reuse-hits row-sc) hits0)))
            (when (fx> dh 0) (speculative-tree-record-telemetry! 16 dh))))
        (values #f 0 0))
      (let* ((nh     (model-prop m 'n-heads))
             (nkv    (model-prop m 'n-kv-heads))
             (wq     (layer-weights-wq lw))
             (wk     (layer-weights-wk lw))
             (wv     (layer-weights-wv lw))
             (wo     (layer-weights-wo lw))
             (qdim   (if (fx> hdim 0) (fxquotient (f32vector-length wq) hdim) (fx* nh (model-head-dim m))))
             (hd     (fxmax 1 (fxquotient qdim nh)))
             (kvdim  (if (fx> hdim 0) (fxquotient (f32vector-length wk) hdim) (fx* nkv hd)))
             (grp    (fxmax 1 (fxquotient nh nkv)))
             (tpb    (fxmax 1 (model-tokens-per-block m)))
             (kvdt   (model-kv-dtype m))
             (k-eq-v (or (not (fx= (model-attention-k-eq-v m) 0)) (not (f32vector? wv))))
             (sw     (model-sliding-window m))
             (acap   (model-attn-logit-softcap m))
             (rtheta (model-prop m 'rope-theta 10000.0))
             (rms-a  (layer-weights-rms-att lw))
             (panorm (layer-weights-post-attn-norm lw))
             (rms-f  (layer-weights-rms-ffn lw))
             (hoisted? (and (vector? q-v-opt) (vector? k-v-opt) (vector? v-v-opt) (vector? ao-v-opt)))
             (q-v    (if hoisted? q-v-opt (make-vector msurv #f)))
             (k-v    (if hoisted? k-v-opt (make-vector msurv #f)))
             (v-v    (if hoisted? v-v-opt (make-vector msurv #f)))
             (ao-v   (if hoisted? ao-v-opt (make-vector msurv #f)))
             (awb    (* 4 (+ (f32vector-length wq) (f32vector-length wk)
                             (if k-eq-v 0 (f32vector-length wv)) (f32vector-length wo)))))
        (let ilp ((k 0))
          (when (fx< k msurv)
            (if hoisted?
              (%zero-f32vec! (vector-ref ao-v k) qdim)
              (begin (vector-set! q-v k (make-f32vector qdim 0.0))
                     (vector-set! k-v k (make-f32vector kvdim 0.0))
                     (vector-set! v-v k (make-f32vector kvdim 0.0))
                     (vector-set! ao-v k (make-f32vector qdim 0.0))))
            (rmsnorm-f32! (vector-ref hrows k) 0 rms-a 0 (vector-ref xb-v k) 0 hdim 1e-5)
            (ilp (fx+ k 1))))
        (stree-smp-pool-row-block-matvec! pool wq 0 xb-v q-v msurv qdim hdim ser-cell)
        (stree-smp-pool-row-block-matvec! pool wk 0 xb-v k-v msurv kvdim hdim ser-cell)
        (if k-eq-v
          (let clp ((k 0))
            (when (fx< k msurv)
              (let ((kp (vector-ref k-v k)) (vp (vector-ref v-v k)))
                (let dlp ((i 0))
                  (when (##fx< i kvdim) (##f32vector-set! vp i (##f32vector-ref kp i)) (dlp (##fx+ i 1)))))
              (clp (fx+ k 1))))
          (stree-smp-pool-row-block-matvec! pool wv 0 xb-v v-v msurv kvdim hdim ser-cell))
        ;; Deterministic topological parent-KV sync + SDPA & KV-slab writes
        ;; (parent `pid < k` has already written `(l, poses[pid])` before child `k` syncs!).
        (let glp ((k 0))
          (when (fx< k msurv)
            (when (fx> k 0)
              (let ((pid (speculative-tree-node-parent-id (vector-ref svec k))))
                (speculative-tree-sync-frontier-layer!
                  m l lw (vector-ref seqs pid) (vector-ref seqs k)
                  base-pos (s32vector-ref poses pid))))
            (forward-row-gqa-core-from-qkv!
              m lw l (vector-ref seqs k) (s32vector-ref poses k)
              (vector-ref q-v k) (vector-ref k-v k) (vector-ref v-v k) (vector-ref ao-v k)
              nh nkv hd kvdim grp tpb kvdt sw acap rtheta row-sc)
            (glp (fx+ k 1))))
        (stree-smp-pool-row-block-matvec! pool wo 0 ao-v xb2-v msurv hdim qdim ser-cell)
        (let elp ((k 0))
          (when (fx< k msurv)
            (let ((x (vector-ref hrows k)) (xb (vector-ref xb-v k)) (xb2 (vector-ref xb2-v k)))
              (when panorm (rmsnorm-f32! xb2 0 panorm 0 xb2 0 hdim 1e-5))
              (axpy-f32! 1.0 xb2 0 x 0 hdim)
              (rmsnorm-f32! x 0 rms-f 0 xb 0 hdim 1e-5)
              (%zero-f32vec! xb2 hdim))
            (elp (fx+ k 1))))
        (speculative-tree-record-telemetry! 10 1)
        (when (forward-row-scratch? row-sc)
          (let ((dh (fx- (forward-row-scratch-reuse-hits row-sc) hits0)))
            (when (fx> dh 0) (speculative-tree-record-telemetry! 16 dh))))
        (values #t (* msurv awb) (* (speculative-tree-hoisted-weight-passes msurv) awb))))))

;; ── Hoisted-Weight SMP Batched `LM-Head` Finalization (`0-ULP` Exact) ────────

(def (%softcap-f64 (v : :flonum) (cap : :flonum)) => :flonum
  (fl* cap (fltanh (fl/ v cap))))

(def (speculative-tree-finalize-logits-batch!
       m (svec : :vector) (hrows : :vector) (xb-v : :vector)
       (winners : :s32vector) (fnvs : :vector) (msurv : :fixnum)
       pool (ser-cell : :f64vector) (lg-v-opt #f))
  (let* ((hdim (model-hidden-dim m))
         (vsz  (model-vocab-size m))
         (lmw  (model-prop m 'lm-head #f))
         (rmsf (model-prop m 'rms-final #f)))
    (if (not (and (fx>= msurv 2) (f32vector? lmw) (f32vector? rmsf)
                  (fx>= (f32vector-length lmw) (fx* vsz hdim))))
      (begin
        (let flp ((k 0))
          (when (fx< k msurv)
            (let ((mk (speculative-tree-node-grammar-mask (vector-ref svec k))))
              (let-values (((nt _lg fnv)
                            (forward-row-finalize-logits!
                              m (vector-ref hrows k) (vector-ref xb-v k) mk #t)))
                (s32vector-set! winners k nt)
                (vector-set! fnvs k fnv)))
            (flp (fx+ k 1))))
        (values #f 0 0))
      (let* ((hoisted? (vector? lg-v-opt))
             (lg-v (if hoisted? lg-v-opt (make-vector msurv #f)))
             (fcap (model-final-logit-softcap m))
             (lmb  (* vsz hdim 4)))
        (let ilp ((k 0))
          (when (fx< k msurv)
            (rmsnorm-f32! (vector-ref hrows k) 0 rmsf 0 (vector-ref xb-v k) 0 hdim 1e-5)
            (unless hoisted? (vector-set! lg-v k (make-f32vector vsz 0.0)))
            (ilp (fx+ k 1))))
        (stree-smp-pool-row-block-matvec! pool lmw 0 xb-v lg-v msurv vsz hdim ser-cell)
        (let clp ((k 0))
          (when (fx< k msurv)
            (let* ((logits (vector-ref lg-v k))
                   (mk     (speculative-tree-node-grammar-mask (vector-ref svec k))))
              (when (fl> fcap 0.0)
                (let slp ((i 0))
                  (when (fx< i vsz)
                    (f32vector-set! logits i (%softcap-f64 (f32vector-ref logits i) fcap))
                    (slp (fx+ i 1)))))
              (vector-set! fnvs k (fnv64-f32vector logits vsz))
              (s32vector-set! winners k
                (cond
                  ((vocab-bitset? mk)
                   (let lp ((i 0) (best -1) (bv -inf.0))
                     (if (fx>= i vsz) (if (fx>= best 0) best 0)
                       (if (fx= (vocab-bitset-allows? mk i) 1)
                         (let ((v (f32vector-ref logits i)))
                           (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
                             (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
                         (lp (fx+ i 1) best bv)))))
                  ((and (integer? mk) (> mk 0))
                   (let lp ((i 0) (best -1) (bv -inf.0))
                     (if (fx>= i (min vsz 64)) (if (fx>= best 0) best 0)
                       (if (not (= (bitwise-and (arithmetic-shift mk (- i)) 1) 0))
                         (let ((v (f32vector-ref logits i)))
                           (if (and (finite? v) (or (fx< best 0) (fl> v bv)))
                             (lp (fx+ i 1) i v) (lp (fx+ i 1) best bv)))
                         (lp (fx+ i 1) best bv)))))
                  (else (let ((a (argmax-f32 logits 0 vsz))) (if (fx>= a 0) a 0))))))
            (clp (fx+ k 1))))
        (speculative-tree-record-telemetry! 11 1)
        (values #t (* msurv lmb) (* (speculative-tree-hoisted-weight-passes msurv) lmb))))))
