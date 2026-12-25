;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Low-Rank Residual Bottleneck EAGLE-3 Runtime Loader & Single-CB Rollout Packer
;;; (`runtime/epistemic-collapse/eagle-bottleneck-runtime.ss`, ADR-0246).
;;;
;;; Executes `flags & +eagle-flag-lowrank-bottleneck+` (`R = n_q * hd`, e.g.
;;; `R=256` -> `2.56M` params / `1.1 MiB` Q4_0, `R=512` -> `6.16M` params / `3.4 MiB`
;;; Q4_0) using ZERO new GPU kernels (reusing `mg_eagle_fuse_mix_b1`,
;;; `mg_eagle_rmsnorm_b1`, `mg_eagle_draft_gqa_attn_b1`, `mg_gemv_q{4,8}_0`,
;;; `mg_glu_q{4,8}_0`, `mg_eagle_res_rmsnorm_b1`, `mg_eagle_norm_store_b1`, and
;;; `mg_eagle_frspec_*`). Strictly ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le f32->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss")

(export
  (struct-out eagle-lowrank-bufs)
  eagle-lowrank-load-weights!
  eagle-lowrank-pack-ground-pair!
  eagle-lowrank-pack-step!
  eagle-fullrank-pack-step!
  eagle-build-rollout-pool)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pack-d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(defstruct eagle-lowrank-bufs
  ((R            : :fixnum)
   (g-fc-bid     : :fixnum) ;; FP32 `gates4[4*H]` (`g0,g1,g2,0`)
   (w-in-bid     : :fixnum) ;; `[R, 2H]`
   (wn-z0-bid    : :fixnum) ;; FP32 `[R]`
   (w-qkv-bid    : :fixnum) ;; `[qkv_dim, R]`
   (w-o-bid      : :fixnum) ;; `[R, R]`
   (wn-ffn-bid   : :fixnum) ;; FP32 `[R]`
   (w-gate-bid   : :fixnum) ;; `[I_d, R]`
   (w-up-bid     : :fixnum) ;; `[I_d, R]`
   (w-down-bid   : :fixnum) ;; `[R, I_d]`
   (wn-up-bid    : :fixnum) ;; FP32 `[R]`
   (w-out-bid    : :fixnum) ;; `[H, R]`
   (wn-out-bid   : :fixnum) ;; FP32 `[H]`
   ;; Bottleneck scratch vectors (`[R]`)
   (tmp-z-bid    : :fixnum)
   (tmp-zn-bid   : :fixnum))
  transparent: #t
  final: #t)

(def (%alloc-upload! prog (u8 : :u8vector) (off : :fixnum) (nb : :fixnum)) => :fixnum
  (let ((bid (gpu-prog-alloc-raw-buf! prog nb 0))
        (sl  (subu8vector u8 off (fx+ off nb))))
    (gpu-prog-write-u8! prog bid 0 sl nb)
    bid))

;; Upload all 12 Low-Rank Bottleneck weight tensors from `u8` starting at `off0`.
;; Returns `(values eagle-lowrank-bufs next-off)`.
(def (eagle-lowrank-load-weights! prog (u8 : :u8vector) (off0 : :fixnum)
                                  (hdr : eagle-keg3-header))
  (using (h hdr :- eagle-keg3-header)
    (let* ((H h.H) (I-d h.I-d) (qt h.qtype)
           (R (fx* h.n-q h.hd)) (kv-dim (fx* h.n-kv h.hd))
           (qkv-dim (fx+ R (fx* 2 kv-dim)))
           (off off0)
           (take! (lambda (nb)
                    (let ((bid (%alloc-upload! prog u8 off nb)))
                      (set! off (+ off nb)) bid)))
           (g-fc   (take! (* 4 H 4)))
           (w-in   (take! (* R       (eagle-qrow-bytes (* 2 H) qt))))
           (wn-z0  (take! (* R       4)))
           (w-qkv  (take! (* qkv-dim (eagle-qrow-bytes R qt))))
           (w-o    (take! (* R       (eagle-qrow-bytes R qt))))
           (wn-ffn (take! (* R       4)))
           (w-gate (take! (* I-d     (eagle-qrow-bytes R qt))))
           (w-up   (take! (* I-d     (eagle-qrow-bytes R qt))))
           (w-down (take! (* R       (eagle-qrow-bytes I-d qt))))
           (wn-up  (take! (* R       4)))
           (w-out  (take! (* H       (eagle-qrow-bytes R qt))))
           (wn-out (take! (* H       4)))
           (tz     (gpu-prog-alloc-raw-buf! prog (* R 4) 0))
           (tzn    (gpu-prog-alloc-raw-buf! prog (* R 4) 0)))
      (values (make-eagle-lowrank-bufs
                R g-fc w-in wn-z0 w-qkv w-o wn-ffn w-gate w-up w-down wn-up w-out wn-out tz tzn)
              off))))

;; Pack one prefix-grounding `(row, tid) -> Draft KV[pos]` sequence into `tape` at `ci`.
;; Returns next `ci` (`ci + 9`).
(def (eagle-lowrank-pack-ground-pair!
       (lr : eagle-lowrank-bufs) (taps : eagle-hidden-taps)
       tape (ci : :fixnum)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (tmp-emb : :fixnum)
       (tmp-2h : :fixnum) (tmp-qkv : :fixnum) (kv-k : :fixnum) (kv-v : :fixnum)
       (p-concat : :fixnum) (p-mix : :fixnum) (p-embed : :fixnum) (p-cat2 : :fixnum)
       (p-gemv : :fixnum) (p-rmsnorm : :fixnum) (p-kv-write : :fixnum)
       (row : :fixnum) (tid : :fixnum) (pos : :fixnum)
       (n-kv : :fixnum) (hd : :fixnum) (eps-u32 : :fixnum) (rope-u32 : :fixnum)) => :fixnum
  (using (b lr :- eagle-lowrank-bufs)
    (let* ((H (eagle-hidden-taps-hidden-dim taps))
           (R b.R) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ R (fx* 2 kv-dim)))
           (H-u8 (u32s->u8v-le (list H))) (R-u8 (u32s->u8v-le (list R)))
           (eps-u8 (u32s->u8v-le (list eps-u32)))
           (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1))))
      (%pack-d! tape ci p-concat 1 256
        `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev fused-3h)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
      (%pack-d! tape (fx+ ci 1) p-mix (%cdiv H 256) 256
        `((0 ,(%h-dev fused-3h) 0) (1 ,(%h-dev fused-3h) ,(fx* H 4))
          (2 ,(%h-dev fused-3h) ,(fx* (fx* 2 H) 4)) (3 ,(%h-dev fused-3h) 0)
          (4 ,(%h-dev b.g-fc-bid)) (5 ,(%h-dev state-pool)))
        `((6 ,H-u8)))
      (%pack-d! tape (fx+ ci 2) p-embed (%cdiv H 256) 256
        `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev tmp-emb)))
        `((2 ,(u32s->u8v-le (list tid))) (3 ,H-u8) (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
          (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
      (%pack-d! tape (fx+ ci 3) p-cat2 1 256
        `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-emb)) (2 ,(%h-dev tmp-2h)))
        `((3 ,H-u8) (4 ,eps-u8) (5 ,u0-u8)))
      (%pack-d! tape (fx+ ci 4) p-gemv (%cdiv R 16) 128
        `((0 ,(%h-dev b.w-in-bid)) (1 ,(%h-dev tmp-2h)) (2 ,(%h-dev b.tmp-z-bid)))
        `((3 ,R-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
      (%pack-d! tape (fx+ ci 5) p-rmsnorm 1 256
        `((0 ,(%h-dev b.tmp-z-bid)) (1 ,(%h-dev b.wn-z0-bid)) (2 ,(%h-dev b.tmp-zn-bid)))
        `((3 ,R-u8) (4 ,eps-u8)))
      (%pack-d! tape (fx+ ci 6) p-gemv (%cdiv qkv-dim 16) 128
        `((0 ,(%h-dev b.w-qkv-bid)) (1 ,(%h-dev b.tmp-zn-bid)) (2 ,(%h-dev tmp-qkv)))
        `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,R-u8) (5 ,u0-u8)))
      (%pack-d! tape (fx+ ci 7) p-kv-write n-kv 128
        `((0 ,(%h-dev tmp-qkv)) (1 ,(%h-dev kv-k)) (2 ,(%h-dev kv-v)))
        `((3 ,R-u8) (4 ,(u32s->u8v-le (list kv-dim))) (5 ,(u32s->u8v-le (list hd)))
          (6 ,(u32s->u8v-le (list pos))) (7 ,(u32s->u8v-le (list pos))) (8 ,(u32s->u8v-le (list rope-u32)))))
      (fx+ ci 8))))

;; Pack one Low-Rank Residual Bottleneck EAGLE-3 rollout step into `tape` at `ci`!
;; Runs entirely inside ONE single CommandBuffer (14-17 tiny dispatches, `< 0.2 ms`).
(def (eagle-lowrank-pack-step!
       (lr : eagle-lowrank-bufs) (taps : eagle-hidden-taps)
       tape (ci : :fixnum)
       (tok-id : :fixnum) pick-idx (parent-slot : :fixnum) (dst-slot : :fixnum)
       (fuse-root? : :boolean) (row : :fixnum)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (cur-tok-bid : :fixnum)
       (tmp-emb : :fixnum) (tmp-2h : :fixnum) (tmp-qkv : :fixnum)
       (tmp-attn : :fixnum) (tmp-ffn : :fixnum) (tmp-h1 : :fixnum) (tmp-lmin : :fixnum)
       (kv-k : :fixnum) (kv-v : :fixnum) (frspec-ids : :fixnum) (logits-bid : :fixnum)
       (out-toks : :fixnum) (out-meta : :fixnum)
       (p-concat : :fixnum) (p-mix : :fixnum) (p-select-tok : :fixnum)
       (p-embed : :fixnum) (p-embed-b : :fixnum) (p-cat2 : :fixnum)
       (p-gemv : :fixnum) (p-glu : :fixnum) (p-rmsnorm : :fixnum)
       (p-gqa-attn : :fixnum) (p-res-norm : :fixnum) (p-norm-store : :fixnum)
       (p-frspec : :fixnum) (p-topk-ent : :fixnum)
       (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
       (eps-u32 : :fixnum) (rope-u32 : :fixnum) (k-fr : :fixnum)
       (pref-len : :fixnum) (dst-kv : :fixnum) (rpos : :fixnum)
       (anc-packed : :fixnum) (anc-meta : :fixnum) (inv-temp : :flonum) (step-idx : :fixnum)
       (store-state? : :boolean := #t)) => :fixnum
  (using (b lr :- eagle-lowrank-bufs)
    (let* ((H (eagle-hidden-taps-hidden-dim taps))
           (R b.R) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ R (fx* 2 kv-dim)))
           (H-u8 (u32s->u8v-le (list H))) (R-u8 (u32s->u8v-le (list R)))
           (Id-u8 (u32s->u8v-le (list I-d))) (eps-u8 (u32s->u8v-le (list eps-u32)))
           (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1))))
      (when fuse-root?
        (%pack-d! tape ci p-concat 1 256
          `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev fused-3h)))
          `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
        (%pack-d! tape (fx+ ci 1) p-mix (%cdiv H 256) 256
          `((0 ,(%h-dev fused-3h) 0) (1 ,(%h-dev fused-3h) ,(fx* H 4))
            (2 ,(%h-dev fused-3h) ,(fx* (fx* 2 H) 4)) (3 ,(%h-dev fused-3h) 0)
            (4 ,(%h-dev b.g-fc-bid)) (5 ,(%h-dev state-pool)))
          `((6 ,H-u8)))
        (set! ci (fx+ ci 2)))
      (if pick-idx
        (begin
          (%pack-d! tape ci p-select-tok 1 32
            `((0 ,(%h-dev out-toks)) (1 ,(%h-dev cur-tok-bid)))
            `((2 ,(u32s->u8v-le (list pick-idx)))))
          (pack-gpu-dispatch-256b! tape (fx+ ci 1) +dev-disp-threads+ p-embed-b H 1 1 256 1 1
            `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev tmp-emb)) (2 ,(%h-dev cur-tok-bid)))
            `((3 ,u1-u8) (4 ,H-u8) (5 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
              (6 ,u1-u8) (7 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
          (set! ci (fx+ ci 2)))
        (begin
          (%pack-d! tape ci p-embed (%cdiv H 256) 256
            `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev tmp-emb)))
            `((2 ,(u32s->u8v-le (list tok-id))) (3 ,H-u8) (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
              (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
          (set! ci (fx+ ci 1))))
      ;; `cat2[2H] -> z0[R] -> zn0[R] -> qkv -> GQA -> z1 = z0 + W_o(attn)`
      (%pack-d! tape ci p-cat2 1 256
        `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-emb)) (2 ,(%h-dev tmp-2h)))
        `((3 ,H-u8) (4 ,eps-u8) (5 ,(u32s->u8v-le (list parent-slot)))))
      (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv R 16) 128
        `((0 ,(%h-dev b.w-in-bid)) (1 ,(%h-dev tmp-2h)) (2 ,(%h-dev b.tmp-z-bid)))
        `((3 ,R-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
      (%pack-d! tape (fx+ ci 2) p-rmsnorm 1 256
        `((0 ,(%h-dev b.tmp-z-bid)) (1 ,(%h-dev b.wn-z0-bid)) (2 ,(%h-dev b.tmp-zn-bid)))
        `((3 ,R-u8) (4 ,eps-u8)))
      (%pack-d! tape (fx+ ci 3) p-gemv (%cdiv qkv-dim 16) 128
        `((0 ,(%h-dev b.w-qkv-bid)) (1 ,(%h-dev b.tmp-zn-bid)) (2 ,(%h-dev tmp-qkv)))
        `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,R-u8) (5 ,u0-u8)))
      (%pack-d! tape (fx+ ci 4) p-gqa-attn n-q 128
        `((0 ,(%h-dev tmp-qkv)) (1 ,(%h-dev kv-k)) (2 ,(%h-dev kv-v)) (3 ,(%h-dev tmp-attn)))
        `((4 ,(u32s->u8v-le (list (fxior n-q (fxior (fxarithmetic-shift-left n-kv 8)
                                                    (fxarithmetic-shift-left hd 16))))))
          (5 ,(u32s->u8v-le (list pref-len))) (6 ,(u32s->u8v-le (list dst-kv))) (7 ,(u32s->u8v-le (list rpos)))
          (8 ,(u32s->u8v-le (list rope-u32))) (9 ,(u32s->u8v-le (list anc-packed))) (10 ,(u32s->u8v-le (list anc-meta)))))
      (%pack-d! tape (fx+ ci 5) p-gemv (%cdiv R 16) 128
        `((0 ,(%h-dev b.w-o-bid)) (1 ,(%h-dev tmp-attn)) (2 ,(%h-dev b.tmp-z-bid)))
        `((3 ,R-u8) (4 ,R-u8) (5 ,u1-u8)))
      ;; `zn1[R] -> SwiGLU[I_d] -> z2 = z1 + W_down(ffn) -> zn2[R] -> h_next = s_in + W_out(zn2)`
      (%pack-d! tape (fx+ ci 6) p-rmsnorm 1 256
        `((0 ,(%h-dev b.tmp-z-bid)) (1 ,(%h-dev b.wn-ffn-bid)) (2 ,(%h-dev b.tmp-zn-bid)))
        `((3 ,R-u8) (4 ,eps-u8)))
      (%pack-d! tape (fx+ ci 7) p-glu (%cdiv I-d 16) 128
        `((0 ,(%h-dev b.w-gate-bid)) (1 ,(%h-dev b.w-up-bid)) (2 ,(%h-dev b.tmp-zn-bid)) (3 ,(%h-dev tmp-ffn)))
        `((4 ,Id-u8) (5 ,R-u8) (6 ,u1-u8)))
      (%pack-d! tape (fx+ ci 8) p-gemv (%cdiv R 16) 128
        `((0 ,(%h-dev b.w-down-bid)) (1 ,(%h-dev tmp-ffn)) (2 ,(%h-dev b.tmp-z-bid)))
        `((3 ,R-u8) (4 ,Id-u8) (5 ,u1-u8)))
      (%pack-d! tape (fx+ ci 9) p-rmsnorm 1 256
        `((0 ,(%h-dev b.tmp-z-bid)) (1 ,(%h-dev b.wn-up-bid)) (2 ,(%h-dev b.tmp-zn-bid)))
        `((3 ,R-u8) (4 ,eps-u8)))
      (%pack-d! tape (fx+ ci 10) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev b.w-out-bid)) (1 ,(%h-dev b.tmp-zn-bid)) (2 ,(%h-dev tmp-h1)))
        `((3 ,H-u8) (4 ,R-u8) (5 ,u0-u8)))
      ;; `tmp_h1 = state_pool[parent] + tmp_h1`, `tmp_lmin = norm(tmp_h1)*wn_out`;
      ;; leaf steps (`store-state? = #f`) skip redundant `norm_store`!
      (%pack-d! tape (fx+ ci 11) p-res-norm 1 256
        `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-h1)) (2 ,(%h-dev b.wn-out-bid)) (3 ,(%h-dev tmp-lmin)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
      (let ((c-lm (if store-state?
                    (begin
                      (%pack-d! tape (fx+ ci 12) p-norm-store 1 256
                        `((0 ,(%h-dev tmp-h1)) (1 ,(%h-dev b.wn-out-bid)) (2 ,(%h-dev state-pool)) (3 ,(%h-dev tmp-lmin)))
                        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list dst-slot)))))
                      (fx+ ci 13))
                    (fx+ ci 12))))
        (%pack-d! tape c-lm p-frspec (%cdiv k-fr 4) 128
          `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev tmp-lmin)) (2 ,(%h-dev frspec-ids)) (3 ,(%h-dev logits-bid)))
          `((4 ,(u32s->u8v-le (list k-fr))) (5 ,H-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
        (%pack-d! tape (fx+ c-lm 1) p-topk-ent 1 256
          `((0 ,(%h-dev logits-bid)) (1 ,(%h-dev frspec-ids)) (2 ,(%h-dev out-toks)) (3 ,(%h-dev out-meta)))
          `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp)) (6 ,(u32s->u8v-le (list step-idx)))))
        (fx+ c-lm 2)))))

;; Pack one full-rank (official direct-2H or in_proj) EAGLE-3 rollout step into `tape` at `ci`.
(def (eagle-fullrank-pack-step!
       (taps : eagle-hidden-taps) tape (ci : :fixnum)
       (tok-id : :fixnum) pick-idx (parent-slot : :fixnum) (dst-slot : :fixnum)
       (fuse-root? : :boolean) (dir2h? : :boolean) (row : :fixnum)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (w-fc : :fixnum) (w-in : :fixnum) (w-na : :fixnum) (w-qkv : :fixnum)
       (w-o : :fixnum) (w-nf : :fixnum) (w-g : :fixnum) (w-u : :fixnum)
       (w-d : :fixnum) (w-no : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (cur-tok-bid : :fixnum)
       (tmp-emb : :fixnum) (tmp-2h : :fixnum) (tmp-h1 : :fixnum) (tmp-hn1 : :fixnum)
       (tmp-qkv : :fixnum) (tmp-attn : :fixnum) (tmp-ffn : :fixnum) (tmp-lmin : :fixnum)
       (kv-k : :fixnum) (kv-v : :fixnum) (frspec-ids : :fixnum) (logits-bid : :fixnum)
       (out-toks : :fixnum) (out-meta : :fixnum)
       (p-concat : :fixnum) (p-select-tok : :fixnum) (p-embed : :fixnum) (p-embed-b : :fixnum)
       (p-cat2 : :fixnum) (p-gemv : :fixnum) (p-glu : :fixnum) (p-rmsnorm : :fixnum)
       (p-gqa-attn : :fixnum) (p-res-norm : :fixnum) (p-norm-store : :fixnum)
       (p-frspec : :fixnum) (p-topk-ent : :fixnum)
       (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
       (eps-u32 : :fixnum) (rope-u32 : :fixnum) (k-fr : :fixnum)
       (pref-len : :fixnum) (dst-kv : :fixnum) (rpos : :fixnum)
       (anc-packed : :fixnum) (anc-meta : :fixnum) (inv-temp : :flonum) (step-idx : :fixnum)) => :fixnum
  (let* ((H (eagle-hidden-taps-hidden-dim taps))
         (q-dim (fx* n-q hd)) (kv-dim (fx* n-kv hd)) (qkv-dim (fx+ q-dim (fx* 2 kv-dim)))
         (H-u8 (u32s->u8v-le (list H))) (Id-u8 (u32s->u8v-le (list I-d)))
         (eps-u8 (u32s->u8v-le (list eps-u32))) (u0-u8 (u32s->u8v-le '(0))) (u1-u8 (u32s->u8v-le '(1))))
    (when fuse-root?
      (%pack-d! tape ci p-concat 1 256
        `((0 ,(%h-dev lo)) (1 ,(%h-dev md)) (2 ,(%h-dev hi)) (3 ,(%h-dev fused-3h)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list row)))))
      (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev w-fc)) (1 ,(%h-dev fused-3h)) (2 ,(%h-dev state-pool)))
        `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 3 H)))) (5 ,u0-u8)))
      (set! ci (fx+ ci 2)))
    (if pick-idx
      (begin
        (%pack-d! tape ci p-select-tok 1 32
          `((0 ,(%h-dev out-toks)) (1 ,(%h-dev cur-tok-bid))) `((2 ,(u32s->u8v-le (list pick-idx)))))
        (pack-gpu-dispatch-256b! tape (fx+ ci 1) +dev-disp-threads+ p-embed-b H 1 1 256 1 1
          `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev tmp-emb)) (2 ,(%h-dev cur-tok-bid)))
          `((3 ,u1-u8) (4 ,H-u8) (5 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
            (6 ,u1-u8) (7 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
        (set! ci (fx+ ci 2)))
      (begin
        (%pack-d! tape ci p-embed (%cdiv H 256) 256
          `((0 ,(%h-w (eagle-hidden-taps-embed-wid taps))) (1 ,(%h-dev tmp-emb)))
          `((2 ,(u32s->u8v-le (list tok-id))) (3 ,H-u8) (4 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype taps))))
            (5 ,u1-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale taps))))))
        (set! ci (fx+ ci 1))))
    (%pack-d! tape ci p-cat2 1 256
      `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-emb)) (2 ,(%h-dev tmp-2h)))
      `((3 ,H-u8) (4 ,eps-u8) (5 ,(u32s->u8v-le (list parent-slot)))))
    (let ((ci (if dir2h?
                (begin
                  (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv qkv-dim 16) 128
                    `((0 ,(%h-dev w-qkv)) (1 ,(%h-dev tmp-2h)) (2 ,(%h-dev tmp-qkv)))
                    `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                  (fx+ ci 2))
                (begin
                  (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
                    `((0 ,(%h-dev w-in)) (1 ,(%h-dev tmp-2h)) (2 ,(%h-dev tmp-h1)))
                    `((3 ,H-u8) (4 ,(u32s->u8v-le (list (fx* 2 H)))) (5 ,u0-u8)))
                  (%pack-d! tape (fx+ ci 2) p-res-norm 1 256
                    `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-h1)) (2 ,(%h-dev w-na)) (3 ,(%h-dev tmp-hn1)))
                    `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
                  (%pack-d! tape (fx+ ci 3) p-gemv (%cdiv qkv-dim 16) 128
                    `((0 ,(%h-dev w-qkv)) (1 ,(%h-dev tmp-hn1)) (2 ,(%h-dev tmp-qkv)))
                    `((3 ,(u32s->u8v-le (list qkv-dim))) (4 ,H-u8) (5 ,u0-u8)))
                  (fx+ ci 4)))))
      (%pack-d! tape ci p-gqa-attn n-q 128
        `((0 ,(%h-dev tmp-qkv)) (1 ,(%h-dev kv-k)) (2 ,(%h-dev kv-v)) (3 ,(%h-dev tmp-attn)))
        `((4 ,(u32s->u8v-le (list (fxior n-q (fxior (fxarithmetic-shift-left n-kv 8)
                                                    (fxarithmetic-shift-left hd 16))))))
          (5 ,(u32s->u8v-le (list pref-len))) (6 ,(u32s->u8v-le (list dst-kv))) (7 ,(u32s->u8v-le (list rpos)))
          (8 ,(u32s->u8v-le (list rope-u32))) (9 ,(u32s->u8v-le (list anc-packed))) (10 ,(u32s->u8v-le (list anc-meta)))))
      (%pack-d! tape (fx+ ci 1) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev w-o)) (1 ,(%h-dev tmp-attn)) (2 ,(%h-dev tmp-h1)))
        `((3 ,H-u8) (4 ,(u32s->u8v-le (list q-dim))) (5 ,(if dir2h? u0-u8 u1-u8))))
      (if dir2h?
        (%pack-d! tape (fx+ ci 2) p-res-norm 1 256
          `((0 ,(%h-dev state-pool)) (1 ,(%h-dev tmp-h1)) (2 ,(%h-dev w-nf)) (3 ,(%h-dev tmp-hn1)))
          `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list parent-slot)))))
        (%pack-d! tape (fx+ ci 2) p-rmsnorm 1 256
          `((0 ,(%h-dev tmp-h1)) (1 ,(%h-dev w-nf)) (2 ,(%h-dev tmp-hn1))) `((3 ,H-u8) (4 ,eps-u8))))
      (%pack-d! tape (fx+ ci 3) p-glu (%cdiv I-d 16) 128
        `((0 ,(%h-dev w-g)) (1 ,(%h-dev w-u)) (2 ,(%h-dev tmp-hn1)) (3 ,(%h-dev tmp-ffn)))
        `((4 ,Id-u8) (5 ,H-u8) (6 ,u1-u8)))
      (%pack-d! tape (fx+ ci 4) p-gemv (%cdiv H 16) 128
        `((0 ,(%h-dev w-d)) (1 ,(%h-dev tmp-ffn)) (2 ,(%h-dev tmp-h1)))
        `((3 ,H-u8) (4 ,Id-u8) (5 ,u1-u8)))
      (%pack-d! tape (fx+ ci 5) p-norm-store 1 256
        `((0 ,(%h-dev tmp-h1)) (1 ,(%h-dev w-no)) (2 ,(%h-dev state-pool)) (3 ,(%h-dev tmp-lmin)))
        `((4 ,H-u8) (5 ,eps-u8) (6 ,(u32s->u8v-le (list dst-slot)))))
      (%pack-d! tape (fx+ ci 6) p-frspec (%cdiv k-fr 4) 128
        `((0 ,(%h-w (eagle-hidden-taps-lm-wid taps))) (1 ,(%h-dev tmp-lmin)) (2 ,(%h-dev frspec-ids)) (3 ,(%h-dev logits-bid)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,H-u8) (6 ,(u32s->u8v-le (list (eagle-hidden-taps-lm-softcap taps))))))
      (%pack-d! tape (fx+ ci 7) p-topk-ent 1 256
        `((0 ,(%h-dev logits-bid)) (1 ,(%h-dev frspec-ids)) (2 ,(%h-dev out-toks)) (3 ,(%h-dev out-meta)))
        `((4 ,(u32s->u8v-le (list k-fr))) (5 ,(f32->u8v-le inv-temp)) (6 ,(u32s->u8v-le (list step-idx)))))
      (fx+ ci 8))))

;; Assemble topologically ordered candidate pool `(parent-cid tok-id cond-prob depth)`
;; from GPU multi-step rollout readback buffers `(rb-toks, rb-meta)` and POO `plan`.
(def (eagle-build-rollout-pool (plan : :vector) (n-steps : :fixnum)
                               (rb-toks : :u32vector) (rb-meta : :f32vector)) => :list
  (let ((pool '()) (pool-n 0)
        (cid-tbl (make-vector (fx* n-steps 4) -1))
        (cp-tbl  (make-f32vector (fx* n-steps 4) 0.0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k 4))
      (let ((tk (u32vector-ref rb-toks k)) (pr (f32vector-ref rb-meta k)))
        (when (fl> pr 0.04)
          (vector-set! cid-tbl k pool-n) (f32vector-set! cp-tbl k pr)
          (set! pool (cons (list -1 tk pr 1) pool)) (set! pool-n (fx+ pool-n 1)))))
    (do ((si 1 (fx+ si 1))) ((fx>= si n-steps) (reverse pool))
      (let* ((sp    (vector-ref plan (fx- si 1)))
             (pidx  (fx+ (fx* (vector-ref sp 5) 4) (vector-ref sp 6)))
             (pcid  (vector-ref cid-tbl pidx))
             (pcp   (f32vector-ref cp-tbl pidx))
             (dep   (vector-ref sp 7))
             (tbase (fx* si 4)) (mbase (fx* si 6)))
        (when (and (fx>= pcid 0) (fl>= pcp 0.08))
          (do ((k 0 (fx+ k 1))) ((fx>= k 4))
            (let* ((tk (u32vector-ref rb-toks (fx+ tbase k)))
                   (pr (f32vector-ref rb-meta (fx+ mbase k))) (cp (fl* pcp pr)))
              (when (and (fl> pr 0.04) (fl> cp 0.025))
                (vector-set! cid-tbl (fx+ tbase k) pool-n) (f32vector-set! cp-tbl (fx+ tbase k) cp)
                (set! pool (cons (list pcid tk pr dep) pool)) (set! pool-n (fx+ pool-n 1))))))))))
