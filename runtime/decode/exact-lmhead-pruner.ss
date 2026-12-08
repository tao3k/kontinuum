;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme `0-ULP` Exact Bit-Plane + Cauchy-Schwarz + Coupled Max-Stable
;;; Gumbel-Max `LM-Head` Pruner (`B = 1..64`, `runtime/decode/exact-lmhead-pruner.ss`).
;;;
;;; Formal Feature Name:        `exact-bitplane-gumbel-lmhead`
;;; Formal Implementation Name: `q6k-msb3-cauchy-schwarz-max-stable-gumbel-pruner`
;;;
;;; Architectural Properties:
;;;   - ZERO `c-ast`/`gpu-dsl` imports (Anti-C-Escape Rule 1 compliant!).
;;;   - ZERO C/FFI edits: allocates ordinary device buffers via `gpu-prog-alloc-raw-buf!`
;;;     and executes 5-backend portable kernels via blind `gpu-prog-submit-tape!`
;;;     including hardware `KONT_GPU_DISP_INDIRECT` for the exact survivor pass.
;;;   - Supports arbitrary `B = 1..64` in ONE single submitted GPU command tape
;;;     (1 chunk of `m1/m4/m8/m16` for `B <= 16`, `ceil(B/16)` chunks for `B = 17..64`).
;;;   - Strictly `0-ULP` exact for ALL `temp >= 0` (`temp = 0`: bit-identical to full
;;;     `LM-Head` argmax; `temp > 0`: exact coupled Murmur3-32 Gumbel-Max A* sampling
;;;     with fail-closed overflow fallback when `surv_cnt > max_surv`).

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss")

(export
  +q6k-msb3-sb-bytes+
  +exact-lmhead-max-surv+
  +exact-lmhead-seed-k+
  +exact-lmhead-max-batch+
  (struct-out exact-lmhead-pruner)
  ExactBitplaneLmHeadPruner.
  exact-lmhead-pruner-create
  exact-lmhead-pruner-update-seeds!
  exact-lmhead-pruner-submit!
  exact-lmhead-pruner-run!
  exact-lmhead-pruner-last-stats)

(def +q6k-msb3-sb-bytes+     128)
(def +exact-lmhead-max-surv+ 65536)
(def +exact-lmhead-seed-k+   64)
(def +exact-lmhead-max-batch+ 64)
(def +q6k-wire-dtype+        14)

(defstruct exact-lmhead-pruner
  (prog
   lm-op-idx
   w-dtype
   w-id
   h-in-buf
   out-tok-buf
   out-val-buf
   vocab-size
   hidden-dim
   softcap-u32
   w-plane-buf
   d-plane-buf
   res-norm-buf
   seed-ids-buf
   gamma-buf
   best-tok-buf
   h-norm-buf
   surv-cnt-buf
   surv-ids-buf
   indir-buf
   blk-val-buf
   blk-idx-buf
   max-blks
   seed-u32-scratch
   hot-ring
   hot-ring-pos
   tape-u8
   stats-u32)
  transparent: #t)

(def (%cdiv a b) (quotient (+ a (- b 1)) b))

(def (%put-u32! u off v)
  (let ((x (bitwise-and v #xFFFFFFFF)))
    (u8vector-set! u off       (bitwise-and x #xFF))
    (u8vector-set! u (+ off 1) (bitwise-and (arithmetic-shift x -8) #xFF))
    (u8vector-set! u (+ off 2) (bitwise-and (arithmetic-shift x -16) #xFF))
    (u8vector-set! u (+ off 3) (bitwise-and (arithmetic-shift x -24) #xFF))))

(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   wid) (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))

(def (%write-cmd! tape idx kind pso gx gy gz bx by bz bufs imms (indir-buf 0) (indir-off 0))
  (let ((base (* idx +dev-disp-bytes+)))
    (do ((i 0 (+ i 1))) ((= i +dev-disp-bytes+)) (u8vector-set! tape (+ base i) 0))
    (%put-u32! tape base        kind)
    (%put-u32! tape (+ base 4)  pso)
    (%put-u32! tape (+ base 8)  gx)
    (%put-u32! tape (+ base 12) gy)
    (%put-u32! tape (+ base 16) gz)
    (%put-u32! tape (+ base 20) bx)
    (%put-u32! tape (+ base 24) by)
    (%put-u32! tape (+ base 28) bz)
    (%put-u32! tape (+ base 32) indir-buf)
    (%put-u32! tape (+ base 36) indir-off)
    (let lp ((xs bufs) (j 0))
      (if (null? xs)
        (u8vector-set! tape (+ base 40) j)
        (let* ((it (car xs)) (bo (if (pair? (cddr it)) (caddr it) 0)))
          (%put-u32! tape (+ base 44 (* j 4)) (cadr it))
          (%put-u32! tape (+ base 92 (* j 4)) bo)
          (u8vector-set! tape (+ base 140 j) (car it))
          (lp (cdr xs) (+ j 1)))))
    (let lp ((xs imms) (j 0) (io 0))
      (if (null? xs)
        (u8vector-set! tape (+ base 41) j)
        (let* ((it (car xs)) (ws (cdr it)) (nb (* (length ws) 4)))
          (u8vector-set! tape (+ base 152 j) (car it))
          (u8vector-set! tape (+ base 160 j) io)
          (u8vector-set! tape (+ base 168 j) nb)
          (let wlp ((r ws) (o io))
            (when (pair? r)
              (%put-u32! tape (+ base 176 o) (car r))
              (wlp (cdr r) (+ o 4))))
          (lp (cdr xs) (+ j 1) (+ io nb)))))))

(def (%find-supported-lmhead-op prog)
  (let ((nops (gpu-prog-op-count prog))
        (meta (make-u32vector 40 0)))
    (let lp ((i (- nops 1)))
      (cond
        ((< i 0) #f)
        (else
         (gpu-prog-read-op prog i meta)
         (let ((kind (u32vector-ref meta 0))
               (dt   (u32vector-ref meta 17)))
           (if (and (= kind +mg-op-lm-head-argmax+)
                    (= dt +q6k-wire-dtype+))
             (values i
                     'q6_k
                     (u32vector-ref meta 9)   ;; w0
                     (u32vector-ref meta 1)   ;; b0 (h_in)
                     (u32vector-ref meta 5)   ;; b4 (out_tok)
                     (u32vector-ref meta 6)   ;; b5 (out_val)
                     (u32vector-ref meta 25)  ;; V
                     (u32vector-ref meta 26)  ;; H
                     (u32vector-ref meta 33)) ;; softcap f0 u32 bits
             (lp (- i 1)))))))))

;; Initialize & pack exact bit-plane + per-row residual L2 norm on GPU ONCE (`< 4 ms`).
;; Returns `#f` if the model's `LM-Head` dtype is unsupported or shaders are not staged.
(def (exact-lmhead-pruner-create prog)
  (let-values (((idx dt-sym w0 h-in out-tok out-val V H softcap-u32)
                (call-with-values (lambda () (%find-supported-lmhead-op prog))
                  (lambda xs (if (= (length xs) 9)
                               (apply values xs)
                               (values #f #f #f #f #f #f #f #f #f))))))
    (and idx
         (let ((p-pack (%pso1 prog "mg_q6k_pack_msb3_plane")))
           (and (>= p-pack 0)
                (let* ((nb       (quotient H 256))
                       (msb3-sz  (* V nb +q6k-msb3-sb-bytes+))
                       (max-blks (%cdiv V 16))
                       (b-msb3   (gpu-prog-alloc-raw-buf! prog msb3-sz))
                       (b-dmsb3  (gpu-prog-alloc-raw-buf! prog (* V nb 2)))
                       (b-rnorm  (gpu-prog-alloc-raw-buf! prog (* V 4)))
                       (b-seeds  (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-seed-k+ 4)))
                       (b-gamma  (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-btok   (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-hnorm  (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-scnt   (gpu-prog-alloc-raw-buf! prog 16))
                       (b-sids   (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-surv+ 4)))
                       (b-indir  (gpu-prog-alloc-raw-buf! prog 32))
                       ;; 16 local chunk slots x max_blks (reused across chunks for B = 17..64!)
                       (b-bval   (gpu-prog-alloc-raw-buf! prog (* 16 max-blks 4)))
                       (b-bidx   (gpu-prog-alloc-raw-buf! prog (* 16 max-blks 4)))
                       ;; Up to 4 chunks (B<=64) x 5 cmds = 20 dispatch records in ONE tape!
                       (tape     (make-u8vector (* 24 +dev-disp-bytes+) 0))
                       (seeds    (make-u32vector +exact-lmhead-seed-k+ 0))
                       (hot      (make-u32vector +exact-lmhead-seed-k+ 0)))
                  (do ((i 0 (+ i 1))) ((= i +exact-lmhead-seed-k+))
                    (let ((tid (modulo (* (+ i 1) 17) V)))
                      (u32vector-set! seeds i tid)
                      (u32vector-set! hot i tid)))
                  (gpu-prog-write-u32! prog b-seeds 0 seeds +exact-lmhead-seed-k+)
                  (%write-cmd! tape 0 +dev-disp-tg+ p-pack (%cdiv V 4) 1 1 128 1 1
                               `((0 ,(%h-w w0)) (1 ,(%h-dev b-msb3)) (2 ,(%h-dev b-dmsb3)) (3 ,(%h-dev b-rnorm)))
                               `((4 ,V) (5 ,H)))
                  (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                    (gpu-prog-wait-ticket! prog tk))
                  (make-exact-lmhead-pruner
                    prog idx dt-sym w0 h-in out-tok out-val V H softcap-u32
                    b-msb3 b-dmsb3 b-rnorm b-seeds b-gamma b-btok b-hnorm
                    b-scnt b-sids b-indir b-bval b-bidx max-blks
                    seeds hot 0 tape (make-u32vector 5 0))))))))

;; Update seed anchors (`tok-list` takes priority, merged with rolling hot-token ring, deduplicated!).
(def (exact-lmhead-pruner-update-seeds! (pruner : exact-lmhead-pruner) tok-list)
  (let* ((V     (exact-lmhead-pruner-vocab-size pruner))
         (seeds (exact-lmhead-pruner-seed-u32-scratch pruner))
         (hot   (exact-lmhead-pruner-hot-ring pruner))
         (kmax  +exact-lmhead-seed-k+)
         (seen  (make-hash-table))
         (n     0))
    ;; 1. Insert caller's priority draft/seed tokens first AND record in hot ring
    (let lp ((xs tok-list))
      (when (and (pair? xs) (< n kmax))
        (let ((tid (car xs)))
          (when (and (integer? tid) (>= tid 0) (< tid V) (not (hash-get seen tid)))
            (hash-put! seen tid #t)
            (u32vector-set! seeds n tid)
            (set! n (+ n 1))
            (let ((hp (exact-lmhead-pruner-hot-ring-pos pruner)))
              (u32vector-set! hot hp tid)
              (set! (exact-lmhead-pruner-hot-ring-pos pruner) (modulo (+ hp 1) kmax)))))
        (lp (cdr xs))))
    ;; 2. Backfill remaining seed slots from rolling hot-token ring
    (do ((i 0 (+ i 1))) ((or (= i kmax) (>= n kmax)))
      (let ((tid (u32vector-ref hot i)))
        (when (and (< tid V) (not (hash-get seen tid)))
          (hash-put! seen tid #t)
          (u32vector-set! seeds n tid)
          (set! n (+ n 1)))))
    (gpu-prog-write-u32! (exact-lmhead-pruner-prog pruner)
                         (exact-lmhead-pruner-seed-ids-buf pruner) 0 seeds kmax)))

;; Submit exact `0-ULP` pruned `LM-Head` for ANY `B in 1..64` and ANY `temp >= 0.0`!
;; Returns GPU ticket without blocking (call `gpu-prog-wait-ticket!` or `exact-lmhead-pruner-run!`).
(def (exact-lmhead-pruner-submit! (pruner : exact-lmhead-pruner) (B : :fixnum)
                                  (temp 0.0) (g-seed 0))
  (let* ((prog   (exact-lmhead-pruner-prog pruner))
         (V      (exact-lmhead-pruner-vocab-size pruner))
         (H      (exact-lmhead-pruner-hidden-dim pruner))
         (sc-u32 (exact-lmhead-pruner-softcap-u32 pruner))
         (t-u32  (f32->u32-bits (exact->inexact temp)))
         (gs-u32 (bitwise-and g-seed #xFFFFFFFF))
         (eff-B  (max 1 (min +exact-lmhead-max-batch+ B)))
         (p-seed (%pso1 prog "mg_lmhead_q6k_seed_gamma_b"))
         (p-indr (%pso1 prog "mg_lmhead_q6k_build_indir"))
         (p-red  (%pso1 prog "mg_lmhead_q6k_final_reduce_b"))
         (tape   (exact-lmhead-pruner-tape-u8 pruner))
         (hw     (%h-w   (exact-lmhead-pruner-w-id pruner)))
         (hmsb   (%h-dev (exact-lmhead-pruner-w-plane-buf pruner)))
         (hdmsb  (%h-dev (exact-lmhead-pruner-d-plane-buf pruner)))
         (hrn    (%h-dev (exact-lmhead-pruner-res-norm-buf pruner)))
         (hx     (%h-dev (exact-lmhead-pruner-h-in-buf pruner)))
         (hseed  (%h-dev (exact-lmhead-pruner-seed-ids-buf pruner)))
         (hgam   (%h-dev (exact-lmhead-pruner-gamma-buf pruner)))
         (hbtok  (%h-dev (exact-lmhead-pruner-best-tok-buf pruner)))
         (hhn    (%h-dev (exact-lmhead-pruner-h-norm-buf pruner)))
         (hscnt  (%h-dev (exact-lmhead-pruner-surv-cnt-buf pruner)))
         (hsids  (%h-dev (exact-lmhead-pruner-surv-ids-buf pruner)))
         (hindr  (%h-dev (exact-lmhead-pruner-indir-buf pruner)))
         (hbval  (%h-dev (exact-lmhead-pruner-blk-val-buf pruner)))
         (hbidx  (%h-dev (exact-lmhead-pruner-blk-idx-buf pruner)))
         (hotok  (%h-dev (exact-lmhead-pruner-out-tok-buf pruner)))
         (hoval  (%h-dev (exact-lmhead-pruner-out-val-buf pruner)))
         (mblks  (exact-lmhead-pruner-max-blks pruner)))
    (let lp ((b0 0) (ci 0))
      (if (>= b0 eff-B)
        (gpu-prog-submit-tape! prog tape ci)
        (let* ((bm     (min 16 (- eff-B b0)))
               (m-tag  (cond ((= bm 1) "m1") ((<= bm 4) "m4") ((<= bm 8) "m8") (else "m16")))
               (rpt-pr (if (> bm 4) 8 16))
               (p-prun (%pso1 prog (string-append "mg_lmhead_q6k_msb3_prune_" m-tag)))
               (p-vrfy (%pso1 prog (string-append "mg_lmhead_q6k_exact_verify_" m-tag))))
          ;; 0. Seed gamma[b0..b0+bm-1] + ||h_b||_2 + reset surv_cnt = 0
          (%write-cmd! tape ci +dev-disp-tg+ p-seed bm 1 1 128 1 1
                       `((0 ,hw) (1 ,hx) (2 ,hseed) (3 ,hgam) (4 ,hbtok) (5 ,hhn) (6 ,hscnt))
                       `((7 ,V) (8 ,H) (9 ,+exact-lmhead-seed-k+) (10 ,sc-u32) (11 ,gs-u32) (12 ,t-u32) (13 ,b0)))
          ;; 1. 128B-coalesced MSB-3 Cauchy-Schwarz + Coupled Gumbel Prune
          (%write-cmd! tape (+ ci 1) +dev-disp-tg+ p-prun (%cdiv V rpt-pr) 1 1 128 1 1
                       `((0 ,hmsb) (1 ,hdmsb) (2 ,hrn) (3 ,hx) (4 ,hgam) (5 ,hhn) (6 ,hscnt) (7 ,hsids))
                       `((8 ,V) (9 ,H) (10 ,eff-B) (11 ,+exact-lmhead-max-surv+) (12 ,sc-u32) (13 ,gs-u32) (14 ,t-u32) (15 ,b0)))
          ;; 2. Build indirect dispatch + fail-closed overflow guard
          (%write-cmd! tape (+ ci 2) +dev-disp-tg+ p-indr 1 1 1 32 1 1
                       `((0 ,hscnt) (1 ,hindr))
                       `((2 ,V) (3 ,+exact-lmhead-max-surv+)))
          ;; 3. Indirect exact Q6_K verify on ONLY surviving tokens (single W read across bm!)
          (%write-cmd! tape (+ ci 3) +dev-disp-indirect+ p-vrfy 0 0 0 128 1 1
                       `((0 ,hw) (1 ,hx) (2 ,hsids) (3 ,hindr) (4 ,hbval) (5 ,hbidx))
                       `((6 ,V) (7 ,H) (8 ,eff-B) (9 ,mblks) (10 ,sc-u32) (11 ,gs-u32) (12 ,t-u32) (13 ,b0))
                       hindr 0)
          ;; 4. Final argmax merge (survivors U seed winner) -> out_tok[b0..b0+bm-1]
          (%write-cmd! tape (+ ci 4) +dev-disp-tg+ p-red bm 1 1 128 1 1
                       `((0 ,hbval) (1 ,hbidx) (2 ,hindr) (3 ,hgam) (4 ,hbtok) (5 ,hotok) (6 ,hoval))
                       `((7 ,mblks) (8 ,b0)))
          (lp (+ b0 bm) (+ ci 5)))))))

(def (exact-lmhead-pruner-run! (pruner : exact-lmhead-pruner) (B : :fixnum)
                               (temp 0.0) (g-seed 0))
  (let ((tk (exact-lmhead-pruner-submit! pruner B temp g-seed)))
    (gpu-prog-wait-ticket! (exact-lmhead-pruner-prog pruner) tk)
    tk))

(def (exact-lmhead-pruner-last-stats (pruner : exact-lmhead-pruner))
  (let ((st (exact-lmhead-pruner-stats-u32 pruner)))
    (gpu-prog-read-u32! (exact-lmhead-pruner-prog pruner)
                        (exact-lmhead-pruner-indir-buf pruner) 0 st 5)
    (list (cons 'indirect-tgs  (u32vector-ref st 0))
          (cons 'survivors     (u32vector-ref st 3))
          (cons 'overflow-full (= (u32vector-ref st 4) 1))
          (cons 'vocab-size    (exact-lmhead-pruner-vocab-size pruner)))))

;; Formal POO Algorithm Contract (`AlgorithmEngineBase.` from `Std`)
(.def (ExactBitplaneLmHeadPruner. self [AlgorithmEngineBase.])
  feature-name:        'exact-bitplane-gumbel-lmhead
  implementation-name: 'q6k-msb3-cauchy-schwarz-max-stable-gumbel-pruner
  zero-ulp-exact?:     #t
  .create:             (lambda (prog) (exact-lmhead-pruner-create prog))
  .update-seeds!:      (lambda (pruner toks) (exact-lmhead-pruner-update-seeds! pruner toks))
  .submit!:            (lambda (pruner B (temp 0.0) (seed 0)) (exact-lmhead-pruner-submit! pruner B temp seed))
  .run!:               (lambda (pruner B (temp 0.0) (seed 0)) (exact-lmhead-pruner-run! pruner B temp seed))
  .last-stats:         (lambda (pruner) (exact-lmhead-pruner-last-stats pruner)))
