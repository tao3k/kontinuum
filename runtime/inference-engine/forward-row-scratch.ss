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
                 f32vector-blit-to-u8-le! u8-le-blit-to-f32vector!)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops
                 dot-f32/cell! axpy-f32/slice! softmax-f32/cell!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout emuu-kv.)
        (prefix-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention oopp-attn.))

(export (struct-out forward-row-scratch)
        make-empty-forward-row-scratch
        forward-row-scratch-ensure-gqa!
        forward-row-scratch-ensure-seq!
        forward-row-scratch-ensure-kv-slab!
        forward-row-scratch-ensure-edvm-gqa!
        forward-row-scratch-ensure-ffn!
        forward-row-scratch-ensure-logits!
        forward-row-scratch-ensure-blk!
        forward-gelu-tanh-f64
        forward-geglu-f32!
        forward-softcap-f64
        forward-sigmoid-f64
        forward-ensure-seq-blocks!
        forward-read-block-u8
        forward-read-block-into-u8!
        forward-write-block-u8!
        forward-layer-kv-offset
        forward-encode-vec-into!
        forward-decode-vec-from
        forward-decode-vec-into!
        forward-gqa-slab-sdpa!)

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
   (cap-kv-slab : :fixnum)
   (k-slab : :t) (v-slab : :t) (k-loaded : :t)
   (acc-cell : :t) (q-b : :t) (k-rot : :t) (edvm-part-vec : :t)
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
    0 #f #f #f (make-f64vector 8 0.0) #f #f (vector #f #f #f #f #f #f (vector -1 #f))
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
          (set! s.ac-idx (make-s32vector nt 0))
          (let ((pv s.edvm-part-vec))
            (vector-set! pv 1 (make-s32vector nt 0))
            (vector-set! pv 2 (make-s32vector nt 0))
            (vector-set! pv 3 (make-s32vector nt 0))
            (vector-set! pv 4 (make-s32vector nt 0))
            (vector-set! pv 5 (make-s32vector nt 0))))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))))
  sc)

(def (forward-row-scratch-ensure-kv-slab! (sc : forward-row-scratch)
                                          (t-len : :fixnum) (kvdim : :fixnum)) => forward-row-scratch
  (forward-row-scratch-ensure-seq! sc t-len)
  (using (s sc :- forward-row-scratch)
    (let* ((rt   (fxmax 1 t-len))
           (rk   (fxmax 1 kvdim))
           (need (fx* s.cap-t rk)))
      (if (or (fx< s.cap-kv-slab need) (not (f32vector? s.k-slab)))
        (let ((nc (fxmax need (fx* 2 (fxmax 256 s.cap-kv-slab)))))
          (set! s.cap-kv-slab nc)
          (set! s.k-slab (make-f32vector nc 0.0))
          (set! s.v-slab (make-f32vector nc 0.0)))
        (set! s.reuse-hits (fx+ s.reuse-hits 1)))
      (when (or (not (u8vector? s.k-loaded)) (fx< (u8vector-length s.k-loaded) s.cap-t))
        (set! s.k-loaded (make-u8vector s.cap-t 0)))
      (when (or (not (f32vector? s.q-b)) (fx< (f32vector-length s.q-b) rk))
        (set! s.q-b (make-f32vector rk 0.0)))
      (when (or (not (f64vector? s.acc-cell)) (fx< (f64vector-length s.acc-cell) 8))
        (set! s.acc-cell (make-f64vector 8 0.0)))))
  sc)

(def (forward-row-scratch-ensure-edvm-gqa! (sc : forward-row-scratch)
                                           (qdim : :fixnum) (kvdim : :fixnum)
                                           (t-len : :fixnum)) => forward-row-scratch
  (forward-row-scratch-ensure-kv-slab! sc t-len kvdim)
  (using (s sc :- forward-row-scratch)
    (let ((rq (fxmax 1 qdim))
          (rk (fxmax 1 kvdim)))
      (when (or (not (f32vector? s.q-rot)) (fx< (f32vector-length s.q-rot) rq))
        (set! s.q-rot (make-f32vector rq 0.0)))
      (when (or (not (f32vector? s.k-st)) (fx< (f32vector-length s.k-st) rk))
        (set! s.k-st (make-f32vector rk 0.0)))
      (when (or (not (f32vector? s.k-rot)) (fx< (f32vector-length s.k-rot) rk))
        (let ((kr (make-f32vector rk 0.0)))
          (set! s.k-rot kr)
          (vector-set! s.edvm-part-vec 0 kr)))))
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

(def (forward-gelu-tanh-f64 (x : :flonum)) => :flonum
  (declare (not safe))
  (let* ((k 0.7978845608028654) ;; sqrt(2/pi)
         (z (##fl* k (##fl+ x (##fl* 0.044715 (##fl* x (##fl* x x)))))))
    (##fl* 0.5 (##fl* x (##fl+ 1.0 (##fltanh z))))))

(def (forward-geglu-f32! (gate : :f32vector) (up : :f32vector) (out : :f32vector) (n : :fixnum)) => :void
  (declare (not safe))
  (let lp ((i 0))
    (when (##fx< i n)
      (let* ((x (##f32vector-ref gate i))
             (z (##fl* 0.7978845608028654 (##fl+ x (##fl* 0.044715 (##fl* x (##fl* x x)))))))
        (##f32vector-set! out i
          (##fl* (##fl* 0.5 (##fl* x (##fl+ 1.0 (##fltanh z))))
                 (##f32vector-ref up i))))
      (lp (##fx+ i 1))))
  (void))

(def (forward-softcap-f64 (x : :flonum) (cap : :flonum)) => :flonum
  (declare (not safe))
  (if (##fl> cap 0.0)
    (##fl* cap (##fltanh (##fl/ x cap)))
    x))

(def (forward-sigmoid-f64 (x : :flonum)) => :flonum
  (declare (not safe))
  (##fl/ 1.0 (##fl+ 1.0 (##flexp (##fl- 0.0 x)))))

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

(def (forward-read-block-into-u8! arena bid (buf : :u8vector)) => :u8vector
  (let ((bpb (emmu-slab-arena-bytes-per-block arena)))
    (if (fx>= (u8vector-length buf) bpb)
      (begin (emmu-slab-read-bytes! arena bid buf 0 bpb) buf)
      (forward-read-block-u8 arena bid))))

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

(def (forward-decode-vec-into! (u8 : :u8vector) (u8-off : :fixnum)
                               (dst : :f32vector) (dst-off : :fixnum)
                               (n : :fixnum) (dt : :fixnum)) => :void
  (if (##fx= dt +dtype-f32+)
    (let ((fit (##fxquotient (fxmax 0 (##fx- (##u8vector-length u8) u8-off)) 4)))
      (u8-le-blit-to-f32vector! u8 u8-off dst dst-off (fxmin n fit)))
    (let ((dec (decode-u8-matrix-f32 u8 u8-off dt 1 n)))
      (let lp ((i 0))
        (when (##fx< i n)
          (##f32vector-set! dst (##fx+ dst-off i) (##f32vector-ref dec i))
          (lp (##fx+ i 1))))))
  (void))

;; `O(tpb)` L1-resident single-pass block-tiled online-softmax GQA SDPA
;; (`0` materialized `O(T)` slabs, `0-ULP` bit-exact with 2D tiled attention).
(def (forward-gqa-slab-sdpa! arena seq (pos : :fixnum) (t-lo : :fixnum) (t-len : :fixnum)
                             (lbase : :fixnum) (sb : :fixnum) (half-b : :fixnum)
                             (tpb : :fixnum) (kvdim : :fixnum) (kvdt : :fixnum)
                             (nh : :fixnum) (hd : :fixnum) (grp : :fixnum) (acap : :flonum)
                             (q : :f32vector) (k : :f32vector) (v : :f32vector)
                             (attn-o : :f32vector) (row-sc : forward-row-scratch)) => :void
  (using (s row-sc :- forward-row-scratch)
    (let* ((accv (:- s.acc-cell :f64vector)) (scale (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (bi-lay (emuu-kv.seq-layout seq)) (cap? (##fl> acap 0.0)))
      (if (and arena (##fx> sb 0))
        (let* ((bpb (emmu-slab-arena-bytes-per-block arena))
               (buf (forward-row-scratch-ensure-blk! row-sc bpb)) (blen (##u8vector-length buf))
               (blk-lo (##fxquotient t-lo tpb)) (blk-hi (##fxquotient pos tpb))
               (st-m (make-f64vector nh -inf.0)) (st-l (make-f64vector nh 0.0))
               (st-o (make-f64vector (##fx* nh hd) 0.0)))
          (forward-row-scratch-ensure-kv-slab! row-sc tpb kvdim)
          (let ((k-tile (:- s.k-slab :f32vector)) (v-tile (:- s.v-slab :f32vector)))
            (let blp ((bi blk-lo))
              (when (##fx<= bi blk-hi)
                (let* ((bt0 (##fx* bi tpb))
                       (si-lo (if (##fx> t-lo bt0) (##fx- t-lo bt0) 0))
                       (si-hi (let ((rem (##fx- pos bt0))) (if (##fx< rem (##fx- tpb 1)) rem (##fx- tpb 1))))
                       (bid (emmu-seq-block-at seq bi))
                       (okb? (if (##fx>= bid 0) (begin (emmu-slab-read-bytes! arena bid buf 0 bpb) #t) #f)))
                  (let slp ((si si-lo))
                    (when (##fx<= si si-hi)
                      (let ((off (##fx+ lbase (##fx* si sb))) (dst (##fx* si kvdim)))
                        (if (and okb? (##fx<= (##fx+ off sb) blen))
                          (begin (forward-decode-vec-into! buf off k-tile dst kvdim kvdt)
                                 (forward-decode-vec-into! buf (##fx+ off half-b) v-tile dst kvdim kvdt))
                          (let ((nb (##fxarithmetic-shift-left kvdim 2)) (db (##fxarithmetic-shift-left dst 2)))
                            (##subu8vector-move! k 0 nb k-tile db) (##subu8vector-move! v 0 nb v-tile db))))
                      (slp (##fx+ si 1))))
                  (let hlp ((h 0))
                    (when (##fx< h nh)
                      (let* ((qoff (##fx* h hd)) (koff (##fx* (##fxquotient h grp) hd)) (ob (##fx* h hd)))
                        (let slp ((si si-lo))
                          (when (##fx<= si si-hi)
                            (let* ((t (##fx+ bt0 si)) (kv-b (##fx+ (##fx* si kvdim) koff))
                                   (sv-r (if (and bi-lay (not (oopp-attn.allows-key? bi-lay pos t))) -1e30
                                           (begin (dot-f32/cell! q qoff k-tile kv-b hd accv)
                                                  (let ((s0 (##fl* (##f64vector-ref accv 0) scale)))
                                                    (if cap? (##fl* acap (##fltanh (##fl/ s0 acap))) s0)))))
                                   (_q   (##f32vector-set! attn-o 0 sv-r))
                                   (sv   (##f32vector-ref attn-o 0))
                                   (mv   (##f64vector-ref st-m h)) (lv (##f64vector-ref st-l h)))
                              (if (##fl> sv mv)
                                (let ((a (if (finite? mv) (##flexp (##fl- mv sv)) 0.0)))
                                  (##f64vector-set! st-m h sv) (##f64vector-set! st-l h (##fl+ (##fl* lv a) 1.0))
                                  (let dlp ((d 0))
                                    (when (##fx< d hd)
                                      (let ((oi (##fx+ ob d)))
                                        (##f64vector-set! st-o oi (##fl+ (##fl* (##f64vector-ref st-o oi) a) (##f32vector-ref v-tile (##fx+ kv-b d)))))
                                      (dlp (##fx+ d 1)))))
                                (let ((p (if (finite? mv) (##flexp (##fl- sv mv)) 1.0)))
                                  (##f64vector-set! st-l h (##fl+ lv p))
                                  (let dlp ((d 0))
                                    (when (##fx< d hd)
                                      (let ((oi (##fx+ ob d)))
                                        (##f64vector-set! st-o oi (##fl+ (##f64vector-ref st-o oi) (##fl* p (##f32vector-ref v-tile (##fx+ kv-b d))))))
                                      (dlp (##fx+ d 1)))))))
                            (slp (##fx+ si 1)))))
                      (hlp (##fx+ h 1)))))
                (blp (##fx+ bi 1))))
            (let hlp ((h 0))
              (when (##fx< h nh)
                (let* ((qoff (##fx* h hd)) (ob (##fx* h hd)) (lv (##f64vector-ref st-l h))
                       (inv-l (if (##fl> lv 0.0) (##fl/ 1.0 lv) 0.0)))
                  (let dlp ((d 0))
                    (when (##fx< d hd)
                      (##f32vector-set! attn-o (##fx+ qoff d) (##fl* (##f64vector-ref st-o (##fx+ ob d)) inv-l))
                      (dlp (##fx+ d 1)))))
                (hlp (##fx+ h 1))))))
        (let ((nz (exact->inexact (##fxmax 0 (##fx- t-len 1)))))
          (let hlp ((h 0))
            (when (##fx< h nh)
              (let* ((qoff (##fx* h hd)) (koff (##fx* (##fxquotient h grp) hd)))
                (dot-f32/cell! q qoff k koff hd accv)
                (let* ((s0 (##fl* (##f64vector-ref accv 0) scale))
                       (sl (if cap? (##fl* acap (##fltanh (##fl/ s0 acap))) s0))
                       (mx (if (and (##fx> t-len 1) (##fl> 0.0 sl)) 0.0 sl))
                       (el (##flexp (##fl- sl mx)))
                       (dn (##fl+ (if (##fx> t-len 1) (##fl* nz (##flexp (##fl- 0.0 mx))) 0.0) el))
                       (pl (if (##fl> dn 0.0) (##fl/ el dn) 0.0)))
                  (let dlp ((d 0))
                    (when (##fx< d hd)
                      (##f32vector-set! attn-o (##fx+ qoff d) (##fl* pl (##f32vector-ref v (##fx+ koff d))))
                      (dlp (##fx+ d 1))))))
              (hlp (##fx+ h 1))))))))
  (void))
