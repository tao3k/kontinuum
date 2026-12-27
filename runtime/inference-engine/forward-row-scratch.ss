;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Disjoint Per-Worker Forward Scratch Arena & Scalar Activation Helpers
;;; (`runtime/inference-engine/forward-row-scratch.ss`).
;;;
;;; Provides strictly disjoint, monotonically growing reusable `f32vector`/
;;; `u8vector`/`vector` scratch arenas per Gambit SMP worker so GQA/EDVM
;;; attention, dense FFN, KV slab block reads, and argmax-only LM-Head
;;; evaluation execute with zero steady-state per-layer heap churn and
;;; `0-ULP` bit-exact equivalence to fresh allocation.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32vector-blit-to-u8-le!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects)

(export (struct-out forward-row-scratch)
        make-empty-forward-row-scratch
        forward-row-scratch-ensure-gqa!
        forward-row-scratch-ensure-seq!
        forward-row-scratch-ensure-ffn!
        forward-row-scratch-ensure-logits!
        forward-row-scratch-ensure-blk!
        forward-gelu-tanh-f64
        forward-geglu-f32!
        forward-softcap-f64
        forward-sigmoid-f64
        forward-ensure-seq-blocks!
        forward-read-block-u8
        forward-write-block-u8!
        forward-layer-kv-offset
        forward-encode-vec-into!
        forward-decode-vec-from)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct forward-row-scratch
  ((cap-q : :fixnum)
   (q : :t) (attn-o : :t) (q-rot : :t)
   (cap-kv : :fixnum)
   (k : :t) (v : :t) (k-st : :t)
   (cap-t : :fixnum)
   (scores : :t) (probs : :t) (k-hist : :t) (v-hist : :t)
   (v-src : :t) (active : :t) (sc-c : :t) (pr-c : :t)
   (vis-ts : :t) (vis-lp : :t) (ac-idx : :t)
   (cap-ffn : :fixnum)
   (ffn-gate : :t) (ffn-up : :t) (ffn-act : :t)
   (cap-vocab : :fixnum)
   (logits : :t)
   (cap-blk : :fixnum)
   (blk-u8 : :t)
   (reuse-hits : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/inference-engine#forward-row-scratch)

(def (make-empty-forward-row-scratch) => forward-row-scratch
  (make-forward-row-scratch
    0 #f #f #f
    0 #f #f #f
    0 #f #f #f #f #f #f #f #f #f #f #f
    0 #f #f #f
    0 #f
    0 #f
    0))

(def (forward-row-scratch-ensure-gqa! (sc : forward-row-scratch)
                                      (qdim : :fixnum) (kvdim : :fixnum)) => forward-row-scratch
  (using (s sc :- forward-row-scratch)
    (let ((rq (fxmax 1 qdim))
          (rk (fxmax 1 kvdim)))
      (if (fx< s.cap-q rq)
        (begin
          (set! s.cap-q rq)
          (set! s.q (make-f32vector rq 0.0))
          (set! s.attn-o (make-f32vector rq 0.0))
          (set! s.q-rot (make-f32vector rq 0.0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))
      (if (fx< s.cap-kv rk)
        (begin
          (set! s.cap-kv rk)
          (set! s.k (make-f32vector rk 0.0))
          (set! s.v (make-f32vector rk 0.0))
          (set! s.k-st (make-f32vector rk 0.0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))
      ;; Zero `attn-o` over `[0 .. qdim)` before accumulation for exact parity with fresh alloc.
      (let ((ao s.attn-o))
        (let zlp ((i 0))
          (when (##fx< i rq)
            (##f32vector-set! ao i 0.0)
            (zlp (##fx+ i 1)))))))
  sc)

(def (forward-row-scratch-ensure-seq! (sc : forward-row-scratch)
                                      (t-len : :fixnum)) => forward-row-scratch
  (using (s sc :- forward-row-scratch)
    (let ((rt (fxmax 1 t-len)))
      (if (fx< s.cap-t rt)
        (let ((nt (fxmax rt (fx* 2 (fxmax 16 s.cap-t)))))
          (set! s.cap-t nt)
          (set! s.scores (make-f32vector nt 0.0))
          (set! s.probs  (make-f32vector nt 0.0))
          (set! s.k-hist (make-vector nt #f))
          (set! s.v-hist (make-vector nt #f))
          (set! s.v-src  (make-vector nt #f))
          (set! s.active (make-u8vector nt 0))
          (set! s.sc-c   (make-f32vector nt 0.0))
          (set! s.pr-c   (make-f32vector nt 0.0))
          (set! s.vis-ts (make-s32vector nt 0))
          (set! s.vis-lp (make-s32vector nt 0))
          (set! s.ac-idx (make-s32vector nt 0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))))
  sc)

(def (forward-row-scratch-ensure-ffn! (sc : forward-row-scratch)
                                      (ffn-d : :fixnum)) => forward-row-scratch
  (using (s sc :- forward-row-scratch)
    (let ((rf (fxmax 1 ffn-d)))
      (if (fx< s.cap-ffn rf)
        (begin
          (set! s.cap-ffn rf)
          (set! s.ffn-gate (make-f32vector rf 0.0))
          (set! s.ffn-up   (make-f32vector rf 0.0))
          (set! s.ffn-act  (make-f32vector rf 0.0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))))
  sc)

(def (forward-row-scratch-ensure-logits! (sc : forward-row-scratch)
                                         (vsz : :fixnum)) => forward-row-scratch
  (using (s sc :- forward-row-scratch)
    (let ((rv (fxmax 1 vsz)))
      (if (fx< s.cap-vocab rv)
        (begin
          (set! s.cap-vocab rv)
          (set! s.logits (make-f32vector rv 0.0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))))
  sc)

(def (forward-row-scratch-ensure-blk! (sc : forward-row-scratch)
                                      (bpb : :fixnum)) => :u8vector
  (using (s sc :- forward-row-scratch)
    (let ((rb (fxmax 1 bpb)))
      (if (fx< s.cap-blk rb)
        (let ((nb (make-u8vector rb 0)))
          (set! s.cap-blk rb)
          (set! s.blk-u8 nb)
          nb)
        (begin
          (set! s.reuse-hits (fx+ s.reuse-hits 1))
          s.blk-u8)))))

;; ── Extra Activations & Softcap (shared by forward kernels) ──────────────────

(def (forward-gelu-tanh-f64 x)
  (let* ((k 0.7978845608028654) ;; sqrt(2/pi)
         (z (fl* k (fl+ x (fl* 0.044715 (fl* x (fl* x x)))))))
    (fl* 0.5 (fl* x (fl+ 1.0 (fltanh z))))))

(def (forward-geglu-f32! gate up out n)
  (let lp ((i 0))
    (when (##fx< i n)
      (##f32vector-set! out i (fl* (forward-gelu-tanh-f64 (##f32vector-ref gate i))
                                   (##f32vector-ref up i)))
      (lp (##fx+ i 1)))))

(def (forward-softcap-f64 x cap)
  (if (fl> cap 0.0)
    (fl* cap (fltanh (fl/ x cap)))
    x))

(def (forward-sigmoid-f64 x)
  (fl/ 1.0 (fl+ 1.0 (flexp (fl- 0.0 x)))))

;; ── KV / MLA / SSM Slab Byte Helpers directly on `emmu-slab-arena` ───────────

(def (forward-ensure-seq-blocks! seq blk-idx)
  (when (emmu-seq? seq)
    (let lp ()
      (when (fx<= (emmu-seq-block-count seq) blk-idx)
        (when (fx< (emmu-seq-append-new-block! seq) 0)
          (error "emmu-seq block allocation exhausted" blk-idx))
        (lp)))
    (emmu-seq-ensure-writable-block! seq blk-idx)))

(def (forward-read-block-u8 arena bid)
  (let* ((bpb (emmu-slab-arena-bytes-per-block arena))
         (buf (make-u8vector bpb 0)))
    (emmu-slab-read-bytes! arena bid buf 0 bpb)
    buf))

(def (forward-write-block-u8! arena bid buf)
  (emmu-slab-write-bytes! arena bid buf 0 (u8vector-length buf)))

(def (forward-layer-kv-offset m lslot)
  (let ((offs (model-prop m 'layer-slab-offsets #f)))
    (if (and offs (< lslot (vector-length offs)))
      (vector-ref offs lslot)
      (let* ((tpb  (model-tokens-per-block m))
             (kvdt (model-kv-dtype m))
             (sk   (model-state-kind m))
             (sb   (if (fx= sk +state-mla-latent+)
                     (mla-slot-bytes (model-mla-latent-dim m) kvdt)
                     (kv-slot-bytes  (model-prop m 'kv-dim) kvdt))))
        (* lslot tpb sb)))))

(def (forward-encode-vec-into! fv fv-off u8 u8-off n dt)
  (if (fx= dt +dtype-f32+)
    (let ((fit (fxquotient (fxmax 0 (fx- (u8vector-length u8) u8-off)) 4)))
      (f32vector-blit-to-u8-le! fv fv-off u8 u8-off (fxmin n fit)))
    (let ((sub (make-f32vector n 0.0)))
      (let lp ((i 0))
        (when (fx< i n)
          (f32vector-set! sub i (f32vector-ref fv (fx+ fv-off i)))
          (lp (fx+ i 1))))
      (let ((enc (encode-f32-matrix-u8 sub dt 1 n)))
        (subu8vector-move! enc 0 (min (u8vector-length enc) (- (u8vector-length u8) u8-off)) u8 u8-off)))))

(def (forward-decode-vec-from u8 u8-off n dt)
  (decode-u8-matrix-f32 u8 u8-off dt 1 n))
