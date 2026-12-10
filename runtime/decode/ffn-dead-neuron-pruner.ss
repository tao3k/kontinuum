;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Certified SwiGLU/GeGLU Backbone Bit-Plane Dead-Neuron FFN Pruner
;;; & Cold-Arena Neuron-Striped `W_down^T` Controller
;;; (`runtime/decode/ffn-dead-neuron-pruner.ss`).
;;;
;;; Formal Feature Name:        `backbone-ffn-bitplane-pruner`
;;; Formal Implementation Name: `neuron-striped-down-proj-msb-decay-pruner`
;;;
;;; Architectural Guarantees:
;;;   - ZERO `c-ast`/`gpu-dsl` imports; ZERO `csrc/ffi` imports; ZERO raw locks.
;;;   - Cold-arena transposes row-major `W_down [H, N_ff]` (`Q4_0`) into
;;;     neuron-striped `W_down^T [N_ff, H]` (`0 B` extra logical weight footprint)
;;;     and precomputes scalar `W_ud_prod[j] = ||W_up[j]||_2 * ||W_down[:,j]||_2`
;;;     plus exact re-quantization residual `W_down_err[j]` ONCE on GPU.
;;;   - Cold-arena buffers allocate with `storage-kind = 0` so `gpu-prog-reset!`
;;;     never wipes packed weights across multi-turn resets.
;;;   - Enforces `4 * D_model <= 14336` bytes (`<= 14 KiB` TG SRAM bound) and
;;;     strict monotone decay-zone thresholds (`tau >= 2.0` SiLU, `>= 1.0` GeGLU)
;;;     in default `strict-zero-ulp?` mode, certifying `margin > 2 * delta` with
;;;     fail-closed surgical full-FFN re-verify on uncertified rows.

(import (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss")

(export
  +ffn-max-tg-sram-bytes+
  +ffn-silu-min-decay-tau+
  +ffn-geglu-min-decay-tau+
  +ffn-screen-msb-then-exact+
  +ffn-screen-exact-decay+
  +ffn-screen-msb-fast+
  (struct-out ffn-pruned-layer)
  (struct-out ffn-dead-neuron-pruner)
  BackboneFfnBitplanePruner.
  ffn-pruner-sram-admissible?
  ffn-pruner-decay-tau-valid?
  ffn-pruner-certify-margin?
  ffn-pruner-dram-ratio
  ffn-pruner-create
  ffn-pruner-set-policy!
  ffn-pruner-set-layer-enabled!
  ffn-pruner-apply-online-roi!
  ffn-pruner-lookup-glu-op
  ffn-pruner-cache-tag
  ffn-pruner-emit-layer-records!
  ffn-pruner-read-wave-telemetry!
  ffn-pruner-stats-summary)

(def +ffn-max-tg-sram-bytes+     14336)
(def +ffn-silu-min-decay-tau+    2.0)
(def +ffn-geglu-min-decay-tau+   1.0)
(def +ffn-q4-wire-dtype+         2)
(def +ffn-down-tile-dims+        512)
(def +ffn-screen-msb-then-exact+ 0)
(def +ffn-screen-exact-decay+    1)
(def +ffn-screen-msb-fast+       2)

(defstruct ffn-pruned-layer
  (layer-idx
   glu-op-idx
   down-op-idx
   x-buf
   y-buf
   w-gate
   w-up
   w-down
   n-ff
   h-dim
   act-kind
   add-y
   w-down-t-buf
   w-ud-prod-buf
   w-down-err-buf
   w-msb2-buf
   d-gate-buf
   r-norm-buf
   enabled?
   last-active-cnt
   last-delta-f32)
  transparent: #t)

(defstruct ffn-dead-neuron-pruner
  (prog
   layers-vec
   glu-op->layer-ht
   n-layers
   max-n-ff
   max-h
   max-stripes
   neurons-per-tg
   x-norm-buf
   active-cnt-buf
   active-ids-buf
   active-g-buf
   indir-buf
   partial-buf
   layer-delta-buf
   layer-active-buf
   pso-xnorm
   pso-screen-exact
   pso-screen-msb2
   pso-indir
   pso-active-up
   pso-active-down-t
   pso-reduce
   screen-mode
   strict-zero-ulp?
   silu-tau
   geglu-tau
   roi-active-cutoff
   lipschitz-gain
   revision
   delta-u32-scratch
   active-u32-scratch
   pack-ms
   total-waves
   certified-waves
   reverify-waves)
  transparent: #t)

(def (%cdiv a b) (quotient (+ a (- b 1)) b))
(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   wid) (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

(def (%write-cmd! tape idx kind pso gx gy gz bx by bz bufs imms (indir-buf 0) (indir-off 0))
  (pack-gpu-dispatch-256b!
    tape idx kind pso gx gy gz bx by bz bufs
    (map (lambda (it) (list (car it) (u32s->u8v-le (cdr it)))) imms)
    indir-buf indir-off))

;; -------------------------------------------------------------------------
;; 1. Pure Mathematical Safety & Admission Contracts (Executable Oracles)
;; -------------------------------------------------------------------------

;; Admissibility guard: fixed-order FP32 accumulator (`4 * D_model`) <= 14 KiB.
(def (ffn-pruner-sram-admissible? (d-model : :fixnum)
                                  (max-sram-bytes : :fixnum := +ffn-max-tg-sram-bytes+)) => :boolean
  (and (fx> d-model 0)
       (fx= (fxmodulo d-model 32) 0)
       (fx<= d-model 4096)
       (fx<= (fx* 4 d-model) max-sram-bytes)))

;; Decay-zone gate threshold guard (`tau >= 2.0` SiLU, `tau >= 1.0` GeGLU in strict mode).
(def (ffn-pruner-decay-tau-valid? (act-kind : :fixnum) (tau : :flonum) (strict-zero-ulp? : :boolean)) => :boolean
  (if (not strict-zero-ulp?)
    #t
    (if (fx= act-kind 1)
      (>= tau +ffn-silu-min-decay-tau+)
      (>= tau +ffn-geglu-min-decay-tau+))))

;; Exact Lipschitz margin certificate: `margin > 2 * total-delta` guarantees `0-ULP` argmax.
(def (ffn-pruner-certify-margin? (logit-margin : :flonum) (total-delta : :flonum)) => :boolean
  (and (finite? logit-margin)
       (finite? total-delta)
       (>= total-delta 0.0)
       (> logit-margin (* 2.0 total-delta))))

;; Exact pruned-vs-full FFN DRAM ratio in half-matrix units:
;;   - Full FFN (`W_gate + W_up + W_down`): `6 * N_ff`
;;   - MSB-2 bit-plane pruned (`W_gate_msb2 + active * (W_gate_lsb + W_up + W_down^T)`): `N_ff + 5 * N_act`
;;   - Exact-gate pruned (`W_gate + active * (W_up + W_down^T)`): `2 * N_ff + 4 * N_act`
(def (ffn-pruner-dram-ratio (n-ff : :fixnum) (n-act : :fixnum) (screen-mode : :fixnum)) => :flonum
  (if (fx<= n-ff 0)
    1.0
    (let* ((full (* 6.0 (exact->inexact n-ff)))
           (act  (exact->inexact (fxmax 0 (fxmin n-ff n-act))))
           (nf   (exact->inexact n-ff))
           (used (if (fx= screen-mode +ffn-screen-exact-decay+)
                   (+ (* 2.0 nf) (* 4.0 act))
                   (+ nf (* 5.0 act)))))
      (/ used full))))

;; -------------------------------------------------------------------------
;; 2. Automatic Dense FFN Discovery & Cold-Arena GPU Packing
;; -------------------------------------------------------------------------

(def (%discover-dense-q4-ffn-pairs prog max-sram-bytes)
  (let* ((nops  (gpu-prog-op-count prog))
         (m0    (make-u32vector 40 0))
         (m1    (make-u32vector 40 0))
         (pairs '()))
    (let lp ((i 0) (lidx 0))
      (if (fx>= (fx+ i 1) nops)
        (reverse pairs)
        (begin
          (gpu-prog-read-op prog i m0)
          (if (fx= (u32vector-ref m0 0) +mg-op-glu-linear+)
            (begin
              (gpu-prog-read-op prog (fx+ i 1) m1)
              (let* ((k1      (u32vector-ref m1 0))
                     (g-dt    (u32vector-ref m0 17))
                     (d-dt    (u32vector-ref m1 17))
                     (n-ff    (u32vector-ref m0 25))
                     (h-dim   (u32vector-ref m0 26))
                     (act     (u32vector-ref m0 27))
                     (d-n     (u32vector-ref m1 25))
                     (d-k     (u32vector-ref m1 26))
                     (add-y   (u32vector-ref m1 27))
                     (g-out-b (u32vector-ref m0 2))
                     (d-in-b  (u32vector-ref m1 1)))
                (if (and (fx= k1 +mg-op-linear+)
                         (fx= g-dt +ffn-q4-wire-dtype+)
                         (fx= d-dt +ffn-q4-wire-dtype+)
                         (fx= d-n h-dim)
                         (fx= d-k n-ff)
                         (fx= g-out-b d-in-b)
                         (fx= (fxmodulo n-ff 32) 0)
                         (ffn-pruner-sram-admissible? h-dim max-sram-bytes))
                  (lp (fx+ i 2)
                      (begin
                        (set! pairs
                          (cons (list lidx i (fx+ i 1)
                                      (u32vector-ref m0 1)  ;; x-buf
                                      (u32vector-ref m1 2)  ;; y-buf
                                      (u32vector-ref m0 9)  ;; w-gate
                                      (u32vector-ref m0 10) ;; w-up
                                      (u32vector-ref m1 9)  ;; w-down
                                      n-ff h-dim act add-y)
                                pairs))
                        (fx+ lidx 1)))
                  (lp (fx+ i 1) lidx))))
            (lp (fx+ i 1) lidx)))))))

;; Create & cold-arena pack all admissible Q4_0 dense FFN layers on GPU ONCE.
;; Returns `#f` if the model has no eligible dense Q4_0 FFN layers or shaders are unstaged.
(def (ffn-pruner-create prog
                        (screen-mode +ffn-screen-exact-decay+)
                        (strict-zero-ulp? #t)
                        (silu-tau +ffn-silu-min-decay-tau+)
                        (geglu-tau +ffn-geglu-min-decay-tau+)
                        (max-stripes 16)
                        (neurons-per-tg 64)
                        (roi-cutoff 0.50)
                        (lipschitz-gain 1.0))
  (let* ((p-pack-dt (%pso1 prog "mg_ffn_pack_wdown_t_and_norms_q4_0"))
         (p-pack-m2 (%pso1 prog "mg_ffn_pack_gate_msb2_q4_0"))
         (p-xnorm   (%pso1 prog "mg_ffn_x_norm_and_reset"))
         (p-scr-ex  (%pso1 prog "mg_ffn_gate_screen_exact_q4_0"))
         (p-scr-m2  (%pso1 prog "mg_ffn_gate_screen_msb2_q4_0"))
         (p-indir   (%pso1 prog "mg_ffn_prep_indirect_dispatch"))
         (p-act-up  (%pso1 prog "mg_ffn_active_up_q4_0"))
         (p-act-dt  (%pso1 prog "mg_ffn_active_down_t_q4_0"))
         (p-reduce  (%pso1 prog "mg_ffn_partial_reduce_f32"))
         (pairs     (%discover-dense-q4-ffn-pairs prog +ffn-max-tg-sram-bytes+)))
    (and (fx>= p-pack-dt 0) (fx>= p-pack-m2 0)
         (fx>= p-xnorm 0)   (fx>= p-scr-ex 0) (fx>= p-scr-m2 0)
         (fx>= p-indir 0)   (fx>= p-act-up 0) (fx>= p-act-dt 0) (fx>= p-reduce 0)
         (pair? pairs)
         (let* ((t0       (%now-ms))
                (n-layers (length pairs))
                (max-n-ff (apply max (map (lambda (p) (list-ref p 8)) pairs)))
                (max-h    (apply max (map (lambda (p) (list-ref p 9)) pairs)))
                (ht       (make-hash-table))
                (lvec     (make-vector n-layers #f))
                (tape     (make-u8vector (fx* 16 +dev-disp-bytes+) 0))
                ;; Storage kind 0 (shared persistent UMA): NEVER wiped by `gpu-prog-reset!`
                (b-xnorm  (gpu-prog-alloc-raw-buf! prog 16 0))
                (b-acnt   (gpu-prog-alloc-raw-buf! prog 16 0))
                (b-aids   (gpu-prog-alloc-raw-buf! prog (fx* max-n-ff 4) 0))
                (b-ag     (gpu-prog-alloc-raw-buf! prog (fx* max-n-ff 4) 0))
                (b-indir  (gpu-prog-alloc-raw-buf! prog 32 0))
                (b-part   (gpu-prog-alloc-raw-buf! prog (fx* max-stripes max-h 4) 0))
                (b-delta  (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 n-layers) 4) 0))
                (b-astats (gpu-prog-alloc-raw-buf! prog (fx* (fxmax 1 n-layers) 4) 0)))
           (let lp ((ps pairs) (batch-cmds 0))
             (cond
               ((null? ps)
                (when (fx> batch-cmds 0)
                  (let ((tk (gpu-prog-submit-tape! prog tape batch-cmds)))
                    (gpu-prog-wait-ticket! prog tk)
                    (gpu-prog-release-tickets! prog))))
               (else
                (let* ((p      (car ps))
                       (lidx   (list-ref p 0))
                       (g-op   (list-ref p 1))
                       (d-op   (list-ref p 2))
                       (x-buf  (list-ref p 3))
                       (y-buf  (list-ref p 4))
                       (w-gate (list-ref p 5))
                       (w-up   (list-ref p 6))
                       (w-down (list-ref p 7))
                       (n-ff   (list-ref p 8))
                       (h-dim  (list-ref p 9))
                       (act    (list-ref p 10))
                       (add-y  (list-ref p 11))
                       (nb-h   (quotient h-dim 32))
                       (dt-sz  (* n-ff nb-h 18))
                       (m2-sz  (* n-ff nb-h 8))
                       (dg-sz  (* n-ff nb-h 2))
                       ;; Storage kind 0: persistent cold-arena sidecars survive `gpu-prog-reset!`
                       (b-wdt  (gpu-prog-alloc-raw-buf! prog dt-sz 0))
                       (b-udp  (gpu-prog-alloc-raw-buf! prog (* n-ff 4) 0))
                       (b-werr (gpu-prog-alloc-raw-buf! prog (* n-ff 4) 0))
                       (b-msb2 (gpu-prog-alloc-raw-buf! prog m2-sz 0))
                       (b-dg   (gpu-prog-alloc-raw-buf! prog dg-sz 0))
                       (b-rn   (gpu-prog-alloc-raw-buf! prog (* n-ff 4) 0))
                       (rec    (make-ffn-pruned-layer
                                 lidx g-op d-op x-buf y-buf w-gate w-up w-down
                                 n-ff h-dim act add-y
                                 b-wdt b-udp b-werr b-msb2 b-dg b-rn
                                 #t n-ff 0.0)))
                  (vector-set! lvec lidx rec)
                  (hash-put! ht g-op rec)
                  (%write-cmd! tape batch-cmds +dev-disp-tg+ p-pack-dt (%cdiv n-ff 4) 1 1 128 1 1
                               `((0 ,(%h-w w-down)) (1 ,(%h-w w-up))
                                 (2 ,(%h-dev b-wdt)) (3 ,(%h-dev b-udp)) (4 ,(%h-dev b-werr)))
                               `((5 ,h-dim) (6 ,n-ff)))
                  (%write-cmd! tape (fx+ batch-cmds 1) +dev-disp-tg+ p-pack-m2 (%cdiv n-ff 4) 1 1 128 1 1
                               `((0 ,(%h-w w-gate)) (1 ,(%h-dev b-msb2))
                                 (2 ,(%h-dev b-dg)) (3 ,(%h-dev b-rn)))
                               `((4 ,h-dim) (5 ,n-ff)))
                  (let ((next-cmds (fx+ batch-cmds 2)))
                    (if (fx>= next-cmds 8)
                      (begin
                        (let ((tk (gpu-prog-submit-tape! prog tape next-cmds)))
                          (gpu-prog-wait-ticket! prog tk)
                          (gpu-prog-release-tickets! prog))
                        (lp (cdr ps) 0))
                      (lp (cdr ps) next-cmds)))))))
           (let ((eff-silu  (if strict-zero-ulp? (max silu-tau +ffn-silu-min-decay-tau+) silu-tau))
                 (eff-geglu (if strict-zero-ulp? (max geglu-tau +ffn-geglu-min-decay-tau+) geglu-tau)))
             (make-ffn-dead-neuron-pruner
               prog lvec ht n-layers max-n-ff max-h max-stripes neurons-per-tg
               b-xnorm b-acnt b-aids b-ag b-indir b-part b-delta b-astats
               p-xnorm p-scr-ex p-scr-m2 p-indir p-act-up p-act-dt p-reduce
               screen-mode strict-zero-ulp? eff-silu eff-geglu roi-cutoff lipschitz-gain 1
               (make-u32vector (fxmax 1 n-layers) 0)
               (make-u32vector (fxmax 1 n-layers) 0)
               (- (%now-ms) t0)
               0 0 0))))))

;; -------------------------------------------------------------------------
;; 3. Policy Mutation, Online Per-Layer ROI Gate & Tape Emission
;; -------------------------------------------------------------------------

(def (ffn-pruner-set-policy! (pruner : ffn-dead-neuron-pruner)
                             screen-mode strict-zero-ulp? silu-tau geglu-tau
                             (roi-cutoff #f))
  (let ((eff-s (if strict-zero-ulp? (max silu-tau +ffn-silu-min-decay-tau+) silu-tau))
        (eff-g (if strict-zero-ulp? (max geglu-tau +ffn-geglu-min-decay-tau+) geglu-tau)))
    (set! (ffn-dead-neuron-pruner-screen-mode pruner) screen-mode)
    (set! (ffn-dead-neuron-pruner-strict-zero-ulp? pruner) strict-zero-ulp?)
    (set! (ffn-dead-neuron-pruner-silu-tau pruner) eff-s)
    (set! (ffn-dead-neuron-pruner-geglu-tau pruner) eff-g)
    (when roi-cutoff
      (set! (ffn-dead-neuron-pruner-roi-active-cutoff pruner) roi-cutoff))
    (set! (ffn-dead-neuron-pruner-revision pruner)
          (fx+ (ffn-dead-neuron-pruner-revision pruner) 1))))

(def (ffn-pruner-set-layer-enabled! (pruner : ffn-dead-neuron-pruner) (layer-idx : :fixnum) (en? : :boolean))
  (let ((lvec (ffn-dead-neuron-pruner-layers-vec pruner)))
    (when (and (fx>= layer-idx 0) (fx< layer-idx (vector-length lvec)))
      (let ((rec (vector-ref lvec layer-idx)))
        (unless (eq? (ffn-pruned-layer-enabled? rec) en?)
          (set! (ffn-pruned-layer-enabled? rec) en?)
          (set! (ffn-dead-neuron-pruner-revision pruner)
                (fx+ (ffn-dead-neuron-pruner-revision pruner) 1)))))))

(def (ffn-pruner-lookup-glu-op (pruner : ffn-dead-neuron-pruner) (op-idx : :fixnum))
  (let ((rec (hash-get (ffn-dead-neuron-pruner-glu-op->layer-ht pruner) op-idx)))
    (and rec (ffn-pruned-layer-enabled? rec) rec)))

(def (ffn-pruner-cache-tag (pruner : ffn-dead-neuron-pruner))
  (ffn-dead-neuron-pruner-revision pruner))

;; Emit the 6-kernel indirect pruned-FFN sequence in place of dense `(GLU_LINEAR, LINEAR)`!
(def (ffn-pruner-emit-layer-records! (pruner : ffn-dead-neuron-pruner)
                                     (rec : ffn-pruned-layer)
                                     emit-tg! emit-indir!)
  (let* ((lidx    (ffn-pruned-layer-layer-idx rec))
         (x-h     (%h-dev (ffn-pruned-layer-x-buf rec)))
         (y-h     (%h-dev (ffn-pruned-layer-y-buf rec)))
         (wg-h    (%h-w   (ffn-pruned-layer-w-gate rec)))
         (wu-h    (%h-w   (ffn-pruned-layer-w-up rec)))
         (wdt-h   (%h-dev (ffn-pruned-layer-w-down-t-buf rec)))
         (udp-h   (%h-dev (ffn-pruned-layer-w-ud-prod-buf rec)))
         (werr-h  (%h-dev (ffn-pruned-layer-w-down-err-buf rec)))
         (msb2-h  (%h-dev (ffn-pruned-layer-w-msb2-buf rec)))
         (dg-h    (%h-dev (ffn-pruned-layer-d-gate-buf rec)))
         (rn-h    (%h-dev (ffn-pruned-layer-r-norm-buf rec)))
         (xn-h    (%h-dev (ffn-dead-neuron-pruner-x-norm-buf pruner)))
         (acnt-h  (%h-dev (ffn-dead-neuron-pruner-active-cnt-buf pruner)))
         (aids-h  (%h-dev (ffn-dead-neuron-pruner-active-ids-buf pruner)))
         (ag-h    (%h-dev (ffn-dead-neuron-pruner-active-g-buf pruner)))
         (ind-h   (%h-dev (ffn-dead-neuron-pruner-indir-buf pruner)))
         (part-h  (%h-dev (ffn-dead-neuron-pruner-partial-buf pruner)))
         (dlta-h  (%h-dev (ffn-dead-neuron-pruner-layer-delta-buf pruner)))
         (ast-h   (%h-dev (ffn-dead-neuron-pruner-layer-active-buf pruner)))
         (n-ff    (ffn-pruned-layer-n-ff rec))
         (h-dim   (ffn-pruned-layer-h-dim rec))
         (n-tiles (%cdiv h-dim +ffn-down-tile-dims+))
         (act     (ffn-pruned-layer-act-kind rec))
         (add-y   (ffn-pruned-layer-add-y rec))
         (smode   (ffn-dead-neuron-pruner-screen-mode pruner))
         (tau     (if (fx= act 1)
                    (ffn-dead-neuron-pruner-silu-tau pruner)
                    (ffn-dead-neuron-pruner-geglu-tau pruner)))
         (ntau-u  (f32->u32-bits (- tau)))
         (refine? (if (fx= smode +ffn-screen-msb-fast+) 1 0)))
    ;; 1. Compute ||x||_2 and zero active_cnt + layer_delta[lidx]
    (emit-tg! (ffn-dead-neuron-pruner-pso-xnorm pruner) 1 1 1 128 1 1
              `((0 ,x-h) (1 ,xn-h) (2 ,acnt-h) (3 ,dlta-h))
              `((4 ,h-dim) (5 ,lidx)))
    ;; 2. NR=4 Hoisted 2-Lane Gate Screen (Exact or Centered MSB-2)
    (if (fx= smode +ffn-screen-exact-decay+)
      (emit-tg! (ffn-dead-neuron-pruner-pso-screen-exact pruner) (%cdiv n-ff 8) 1 1 64 1 1
                `((0 ,wg-h) (1 ,udp-h) (2 ,x-h) (3 ,xn-h)
                  (4 ,acnt-h) (5 ,aids-h) (6 ,ag-h) (7 ,dlta-h))
                `((8 ,n-ff) (9 ,h-dim) (10 ,act) (11 ,ntau-u) (12 ,lidx)))
      (emit-tg! (ffn-dead-neuron-pruner-pso-screen-msb2 pruner) (%cdiv n-ff 8) 1 1 64 1 1
                `((0 ,wg-h) (1 ,msb2-h) (2 ,dg-h) (3 ,rn-h) (4 ,udp-h)
                  (5 ,x-h) (6 ,xn-h) (7 ,acnt-h) (8 ,aids-h) (9 ,ag-h) (10 ,dlta-h))
                `((11 ,n-ff) (12 ,h-dim) (13 ,act)
                  (14 ,(if (fx= smode +ffn-screen-msb-then-exact+) 1 0))
                  (15 ,ntau-u) (16 ,lidx))))
    ;; 3. Build BOTH indirect dispatch tuples (`indir_off=0` for active_up, `indir_off=16` for active_down_t)
    (emit-tg! (ffn-dead-neuron-pruner-pso-indir pruner) 1 1 1 1 1 1
              `((0 ,acnt-h) (1 ,ind-h) (2 ,ast-h))
              `((3 ,(ffn-dead-neuron-pruner-max-stripes pruner))
                (4 ,(ffn-dead-neuron-pruner-neurons-per-tg pruner))
                (5 ,n-tiles)
                (6 ,lidx)))
    ;; 4. Hardware-indirect zero-barrier active W_up (+ exact W_gate refine for fast MSB-2 survivors)
    (emit-indir! (ffn-dead-neuron-pruner-pso-active-up pruner) ind-h 0 64 1 1
                 `((0 ,wg-h) (1 ,wu-h) (2 ,werr-h) (3 ,x-h)
                   (4 ,aids-h) (5 ,ag-h) (6 ,ind-h) (7 ,dlta-h))
                 `((8 ,h-dim) (9 ,act) (10 ,refine?) (11 ,lidx)))
    ;; 5. Hardware-indirect 512-dim warp-tiled Neuron-Striped W_down^T (`8 KiB <= 14 KiB` TG SRAM)
    (emit-indir! (ffn-dead-neuron-pruner-pso-active-down-t pruner) ind-h 16 128 1 1
                 `((0 ,wdt-h) (1 ,aids-h) (2 ,ag-h) (3 ,ind-h) (4 ,part-h))
                 `((5 ,h-dim) (6 ,n-tiles)))
    ;; 6. Deterministic fixed-order partial reduction into Y_out
    (emit-tg! (ffn-dead-neuron-pruner-pso-reduce pruner) (%cdiv h-dim 256) 1 1 256 1 1
              `((0 ,part-h) (1 ,ind-h) (2 ,y-h))
              `((3 ,h-dim) (4 ,add-y)))))

(def (ffn-pruner-read-wave-telemetry! (pruner : ffn-dead-neuron-pruner))
  (let* ((prog (ffn-dead-neuron-pruner-prog pruner))
         (nl   (ffn-dead-neuron-pruner-n-layers pruner))
         (lvec (ffn-dead-neuron-pruner-layers-vec pruner))
         (du32 (ffn-dead-neuron-pruner-delta-u32-scratch pruner))
         (au32 (ffn-dead-neuron-pruner-active-u32-scratch pruner)))
    (gpu-prog-read-u32! prog (ffn-dead-neuron-pruner-layer-delta-buf pruner) 0 du32 nl)
    (gpu-prog-read-u32! prog (ffn-dead-neuron-pruner-layer-active-buf pruner) 0 au32 nl)
    (let ((tot-delta 0.0) (tot-act 0) (tot-nff 0) (n-en 0))
      (do ((i 0 (fx+ i 1))) ((fx= i nl))
        (let ((rec (vector-ref lvec i)))
          (when (ffn-pruned-layer-enabled? rec)
            (let* ((ac (u32vector-ref au32 i))
                   (df (/ (exact->inexact (u32vector-ref du32 i)) 1000000.0)))
              (set! (ffn-pruned-layer-last-active-cnt rec) ac)
              (set! (ffn-pruned-layer-last-delta-f32 rec) df)
              (set! tot-delta (+ tot-delta df))
              (set! tot-act (fx+ tot-act ac))
              (set! tot-nff (fx+ tot-nff (ffn-pruned-layer-n-ff rec)))
              (set! n-en (fx+ n-en 1))))))
      (let* ((scaled-delta (* tot-delta (ffn-dead-neuron-pruner-lipschitz-gain pruner)))
             (ratio (if (fx> tot-nff 0) (/ (exact->inexact tot-act) (exact->inexact tot-nff)) 1.0)))
        (values scaled-delta ratio n-en)))))

(def (ffn-pruner-apply-online-roi! (pruner : ffn-dead-neuron-pruner))
  (let* ((nl     (ffn-dead-neuron-pruner-n-layers pruner))
         (lvec   (ffn-dead-neuron-pruner-layers-vec pruner))
         (cutoff (ffn-dead-neuron-pruner-roi-active-cutoff pruner))
         (kept   0))
    (do ((i 0 (fx+ i 1))) ((fx= i nl))
      (let* ((rec   (vector-ref lvec i))
             (ratio (/ (exact->inexact (ffn-pruned-layer-last-active-cnt rec))
                       (exact->inexact (ffn-pruned-layer-n-ff rec))))
             (keep? (<= ratio cutoff)))
        (ffn-pruner-set-layer-enabled! pruner i keep?)
        (when keep? (set! kept (fx+ kept 1)))))
    kept))

(def (ffn-pruner-stats-summary (pruner : ffn-dead-neuron-pruner))
  (let* ((nl   (ffn-dead-neuron-pruner-n-layers pruner))
         (lvec (ffn-dead-neuron-pruner-layers-vec pruner))
         (n-en 0) (tot-act 0) (tot-nff 0) (tot-d 0.0))
    (do ((i 0 (fx+ i 1))) ((fx= i nl))
      (let ((rec (vector-ref lvec i)))
        (when (ffn-pruned-layer-enabled? rec)
          (set! n-en (fx+ n-en 1))
          (set! tot-act (fx+ tot-act (ffn-pruned-layer-last-active-cnt rec)))
          (set! tot-nff (fx+ tot-nff (ffn-pruned-layer-n-ff rec)))
          (set! tot-d (+ tot-d (ffn-pruned-layer-last-delta-f32 rec))))))
    (let ((ratio (if (fx> tot-nff 0) (/ (exact->inexact tot-act) (exact->inexact tot-nff)) 1.0)))
      (list 'n-layers nl
            'enabled-layers n-en
            'active-ratio ratio
            'dram-ratio (ffn-pruner-dram-ratio
                          (if (fx> tot-nff 0) tot-nff 1)
                          tot-act
                          (ffn-dead-neuron-pruner-screen-mode pruner))
            'total-delta (* tot-d (ffn-dead-neuron-pruner-lipschitz-gain pruner))
            'pack-ms (ffn-dead-neuron-pruner-pack-ms pruner)
            'screen-mode (ffn-dead-neuron-pruner-screen-mode pruner)
            'strict-zero-ulp? (ffn-dead-neuron-pruner-strict-zero-ulp? pruner)))))

;; -------------------------------------------------------------------------
;; 4. Formal POO Prototype Facade (`BackboneFfnBitplanePruner.`)
;; -------------------------------------------------------------------------

(.def (BackboneFfnBitplanePruner. self)
  feature-name:                'backbone-ffn-bitplane-pruner
  implementation-name:         'neuron-striped-down-proj-msb-decay-pruner
  wdown-neuron-striped?:       #t
  max-tg-sram-bytes:           +ffn-max-tg-sram-bytes+
  silu-min-decay-tau:          +ffn-silu-min-decay-tau+
  geglu-min-decay-tau:         +ffn-geglu-min-decay-tau+
  norm-bounded-reverify?:      #t
  .admissible-sram?:           (lambda (d-model) (ffn-pruner-sram-admissible? d-model (.@ self max-tg-sram-bytes)))
  .valid-decay-tau?:           (lambda (act-kind tau strict?) (ffn-pruner-decay-tau-valid? act-kind tau strict?))
  .certify-margin?:            (lambda (margin delta) (ffn-pruner-certify-margin? margin delta))
  .create:                     (lambda (prog (screen-mode +ffn-screen-exact-decay+) (strict? #t))
                                 (ffn-pruner-create prog screen-mode strict?
                                                    (.@ self silu-min-decay-tau)
                                                    (.@ self geglu-min-decay-tau))))
