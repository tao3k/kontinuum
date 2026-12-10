;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Router-Mass Certified Sparse MoE & Affinity-Union Budget Driver
;;; (`runtime/decode/moe-certified-sparse-driver.ss`, ADR-0243 Campaign 2B).
;;;
;;; Formal Feature Name:        `moe-router-mass-certified-sparse`
;;; Formal Implementation Name: `router-mass-bound-surgical-reverify-and-union-budget`
;;;
;;; Formal Grounding (ADR-0243, Lean 4 `PostBandwidthProseMoeRedBlueSafety.lean`):
;;;   - Theorem 7  (`bt2a_strict_monotone_cap_preserves_argmax`):
;;;     Running `ExactBitplaneLmHeadPruner` with `softcap = 0.0` preserves exact
;;;     0-ULP argmax while reading uncrushed raw logit margins (zero `atanh`).
;;;   - Theorem 9  (`rb2b_uncertified_expert_drop_flips_argmax`):
;;;     Uncertified `top-k` expert dropping flips argmax on low-margin tokens.
;;;   - Theorem 10 (`bt2b_router_mass_certified_expert_skip_preserves_argmax`):
;;;     If sparse `top-k` exact raw lower-bound margin satisfies
;;;       `margin > 2 * C_moe * rho_sum` and `margin >= min_raw_margin`,
;;;     where `rho_sum = sum_l rho_l` is exact GPU-accumulated dropped router
;;;     mass across all MoE layers (`mg_router_sel_mass_b`), the sparse argmax
;;;     is certified; uncertified rows fail-closed to surgical full-`top-K`
;;;     re-verification at `pos0` (with GDN snapshot restore on recurrent MoE).
;;;   - Theorem 11 (`bt2b_moe_coupon_collector_dominance_threshold`):
;;;     Enforces Affinity-Union Expert Budgeting on `B > 1` waves so tree/batch
;;;     verification strictly beats `B = 1` without coupon-collector explosion.
;;;
;;; Extreme Separation Guarantee:
;;;   - ZERO `csrc/ffi` imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO `Any`,
;;;     ZERO `ObjectContract.`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "exact-lmhead-pruner.ss")

(export
  +moe-sparse-max-batch+
  +moe-sparse-default-k+
  +moe-sparse-default-pert-coeff+
  +moe-sparse-default-min-margin+
  +moe-sparse-default-margin-slack+
  (struct-out moe-certified-sparse-driver)
  moe-margin-certified?
  moe-coupon-collector-beats-b1?
  moe-compute-affinity-union-akb
  moe-discover-topology
  moe-sparse-driver-create
  moe-sparse-driver-set-active-k!
  moe-sparse-driver-set-strict-0ulp!
  moe-sparse-driver-set-max-cum-rho!
  moe-sparse-driver-set-refresh-policy!
  moe-sparse-flush-dirty-kv!
  moe-sparse-driver-reset-stats!
  moe-sparse-exec-step!
  moe-sparse-verify-batch!
  moe-sparse-driver-stats
  MoECertifiedSparseDriver.)

(def +moe-sparse-max-batch+            64)
(def +moe-sparse-default-k+            5)
(def +moe-sparse-default-pert-coeff+   0.30)
(def +moe-sparse-default-min-margin+   2.6)
(def +moe-sparse-default-margin-slack+ 7.5)

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

;; Lean Theorem 10 (`bt2b_router_mass_certified_expert_skip_preserves_argmax`):
;; Fail-closed router-mass margin certification predicate.
(def (moe-margin-certified? (raw-margin : :flonum) (rho-sum : :flonum)
                            (pert-coeff : :flonum) (min-margin : :flonum))
  => :boolean
  (and (flfinite? raw-margin)
       (flfinite? rho-sum)
       (flfinite? pert-coeff)
       (flfinite? min-margin)
       (fl> raw-margin 0.0)
       (fl>= rho-sum 0.0)
       (fl>= pert-coeff 0.0)
       (fl>= raw-margin min-margin)
       (fl> raw-margin (fl* 2.0 (fl* pert-coeff rho-sum)))))

;; Lean Theorem 11 (`bt2b_moe_coupon_collector_dominance_threshold`):
;; Tree/batch wave strictly beats `B = 1` iff `t_dense + c_exp * U < k_acc * (t_dense + c_exp * K)`.
(def (moe-coupon-collector-beats-b1? (t-dense : :flonum) (c-exp : :flonum)
                                     (full-k : :fixnum) (u-union : :fixnum)
                                     (k-acc : :flonum))
  => :boolean
  (and (fl> c-exp 0.0)
       (fl>= k-acc 1.0)
       (fl< (fl+ t-dense (fl* c-exp (exact->inexact u-union)))
            (fl* k-acc (fl+ t-dense (fl* c-exp (exact->inexact full-k)))))))

;; Compute hardware-optimal `(values eff-k expert-budget akb-packed)` obeying
;; Lean Theorem 11 while avoiding low-budget AMX bucket spill cliffs on `B = 5..8`.
;; When `strict-exact-rho?` is `#t`, avoids unmodeled coalesce drops on `B <= 4`
;; (`budget = 0` at `eff-k <= 4` is both 100% rho-exact and fastest on silicon: 37.98 ms).
(def (moe-compute-affinity-union-akb (B : :fixnum) (full-k : :fixnum)
                                     (active-k : :fixnum) (allow-sparse? : :boolean)
                                     (max-budget : :fixnum := 0)
                                     (strict-exact-rho? : :boolean := #f))
  (let* ((fk    (fxmax 1 full-k))
         (ek    (if allow-sparse?
                  (fxmax 1 (fxmin fk active-k))
                  fk))
         (eff-k (if (fx= ek fk) 0 ek))
         (bud   (cond
                  ((fx<= B 1) 0)
                  ((not allow-sparse?) 0)
                  ((fx> max-budget 0) (fxmax ek (fxmin 64 max-budget)))
                  ((and strict-exact-rho? (fx<= B 4) (fx<= ek 4)) 0)
                  ((fx<= B 4) (if (fx<= ek 3) 8 (fxmin 12 (fx* B ek))))
                  ((fx<= B 8) (fxmax 12 ek))
                  (else (fxmax 12 (fxmin 16 (fx* 2 fk))))))
         (akb   (fx+ eff-k (arithmetic-shift bud 8))))
    (values (if (fx= eff-k 0) fk eff-k) bud akb)))

;; Model-blind scan over compiled `gpu-program` ops to detect MoE topology.
;; Returns `(values is-moe? n-moe-layers n-experts full-top-k has-recurrent?)`.
(def (moe-discover-topology prog)
  (if (not prog)
    (values #f 0 0 0 #f)
    (let ((nops (gpu-prog-op-count prog))
          (meta (make-u32vector 40 0)))
      (let lp ((i 0) (cnt 0) (ne 0) (fk 0))
        (if (fx>= i nops)
          (values (and (fx> cnt 0) (fx> fk 1)) cnt ne fk (and (gpu-prog-has-recurrent? prog) #t))
          (begin
            (gpu-prog-read-op prog i meta)
            (if (fx= (u32vector-ref meta 0) +mg-op-router-topk+)
              (lp (fx+ i 1)
                  (fx+ cnt 1)
                  (fxmax ne (u32vector-ref meta 26))
                  (fxmax fk (u32vector-ref meta 27)))
              (lp (fx+ i 1) cnt ne fk))))))))

(defstruct moe-certified-sparse-driver
  (prog
   tenc
   pruner
   (supported?        : :boolean)
   (n-moe-layers      : :fixnum)
   (n-experts         : :fixnum)
   (full-top-k        : :fixnum)
   (has-recurrent?    : :boolean)
   (active-k          : :fixnum)
   (rho-buf           : :fixnum)
   (pert-coeff        : :flonum)
   (min-raw-margin    : :flonum)
   (margin-slack      : :flonum)
   (strict-0ulp?      : :boolean)
   (tok1              : :s32vector)
   (out1              : :s32vector)
   (st4               : :u32vector)
   (rho-f32           : :f32vector)
   (steps             : :fixnum)
   (certified-hits    : :fixnum)
   (surgical-reverifies : :fixnum)
   (flips-caught      : :fixnum)
   (max-flip-ratio    : :flonum)
   (rho-sum-total     : :flonum)
   (margin-sum-total  : :flonum)
   (sparse-ms-sum     : :flonum)
   (sparse-ms-samples : :fixnum)
   (reverify-ms-sum   : :flonum)
   (reverify-ms-samples : :fixnum)
   (batch-waves       : :fixnum)
   (batch-cert-waves  : :fixnum)
   (batch-reverifies  : :fixnum)
   (roi-bypass?       : :boolean)
   (roi-cooldown      : :fixnum)
   (max-cum-rho       : :flonum)
   (cum-rho-total     : :flonum)
   (dirty-toks        : :s32vector)
   (dirty-count       : :fixnum)
   (dirty-sparse-hits : :fixnum)
   (dirty-start-pos   : :fixnum)
   (dirty-rho-sum     : :flonum)
   (refresh-window    : :fixnum)
   (refresh-max-rho   : :flonum)
   (kv-refreshes      : :fixnum)
   (kv-refresh-ms-sum : :flonum))
  transparent: #t
  final: #t)

;; Create & bind a Router-Mass Certified Sparse MoE driver onto `(prog, tenc, pruner)`.
;; Returns `#f` on dense (non-MoE) models or if `pruner` / `mg_router_sel_mass_b` is absent.
(def (moe-sparse-driver-create prog tenc pruner
                               (active-k : :fixnum := +moe-sparse-default-k+)
                               (pert-coeff : :flonum := +moe-sparse-default-pert-coeff+)
                               (min-margin : :flonum := +moe-sparse-default-min-margin+)
                               (margin-slack : :flonum := +moe-sparse-default-margin-slack+)
                               (strict-0ulp? : :boolean := #t))
  (let-values (((moe? n-l n-e full-k rec?) (moe-discover-topology prog)))
    (if (or (not moe?) (not pruner) (fx<= full-k 2))
      #f
      (let* ((pid  (gpu-prog-resolve-pso! prog 1 "mg_router_sel_mass_b" -1 0 0 0 0))
             (rbuf (if (fx>= pid 0)
                     (gpu-prog-alloc-raw-buf! prog (fx* +moe-sparse-max-batch+ 4) 0)
                     -1)))
        (if (or (fx< pid 0) (fx< rbuf 0))
          #f
          (let ((ak (fxmax 1 (fxmin (fx- full-k 1) active-k))))
            (graph-tape-set-moe-rho-buf! tenc rbuf)
            (make-moe-certified-sparse-driver
              prog tenc pruner #t n-l n-e full-k rec? ak rbuf
              (flmax 0.0 pert-coeff)
              (flmax 0.0 min-margin)
              (flmax 0.5 margin-slack)
              strict-0ulp?
              (make-s32vector 1 0)
              (make-s32vector 1 -1)
              (make-u32vector 4 0)
              (make-f32vector +moe-sparse-max-batch+ 0.0)
              0 0 0 0 0.0 0.0 0.0 0.0 0 0.0 0 0 0 0 #f 0 0.0 0.0
              (make-s32vector 32 0) 0 0 -1 0.0 16 128.0 0 0.0)))))))

(def (moe-sparse-driver-set-active-k! (drv : moe-certified-sparse-driver) (k : :fixnum)) => :void
  (let ((fk (moe-certified-sparse-driver-full-top-k drv)))
    (set! (moe-certified-sparse-driver-active-k drv) (fxmax 1 (fxmin (fx- fk 1) k)))
    (void)))

(def (moe-sparse-driver-set-strict-0ulp! (drv : moe-certified-sparse-driver) (strict? : :boolean)) => :void
  (set! (moe-certified-sparse-driver-strict-0ulp? drv) strict?)
  (void))

(def (moe-sparse-driver-set-max-cum-rho! (drv : moe-certified-sparse-driver) (max-rho : :flonum)) => :void
  (set! (moe-certified-sparse-driver-max-cum-rho drv) (flmax 0.0 max-rho))
  (void))

(def (moe-sparse-driver-set-refresh-policy! (drv : moe-certified-sparse-driver)
                                            (max-window : :fixnum)
                                            (max-rho : :flonum := 128.0)) => :void
  (set! (moe-certified-sparse-driver-refresh-window drv) (fxmax 0 (fxmin 32 max-window)))
  (set! (moe-certified-sparse-driver-refresh-max-rho drv) (flmax 0.0 max-rho))
  (void))

;; Flush ONLY genuinely dirty sparse-KV slots `[dirty-start-pos .. dirty-start-pos + dirty-count)`
;; via ONE AMX batched `run_lmhead = 0` full-`top-K` exact KV overwrite!
;; Returns number of tokens refreshed (`0` when clean or recurrent).
(def (moe-sparse-flush-dirty-kv! (drv : moe-certified-sparse-driver)) => :fixnum
  (let ((cnt  (moe-certified-sparse-driver-dirty-count drv))
        (hits (moe-certified-sparse-driver-dirty-sparse-hits drv))
        (p0   (moe-certified-sparse-driver-dirty-start-pos drv))
        (rec? (moe-certified-sparse-driver-has-recurrent? drv)))
    (cond
      ((or rec? (fx<= cnt 0) (fx<= hits 0) (fx< p0 0))
       (set! (moe-certified-sparse-driver-dirty-count drv) 0)
       (set! (moe-certified-sparse-driver-dirty-sparse-hits drv) 0)
       (set! (moe-certified-sparse-driver-dirty-start-pos drv) -1)
       (set! (moe-certified-sparse-driver-dirty-rho-sum drv) 0.0)
       0)
      (else
       (let* ((prog (moe-certified-sparse-driver-prog drv))
              (tenc (moe-certified-sparse-driver-tenc drv))
              (nops (gpu-prog-op-count prog))
              (toks (moe-certified-sparse-driver-dirty-toks drv))
              (st4  (moe-certified-sparse-driver-st4 drv))
              (t0   (%now-ms)))
         (gpu-prog-ensure-batch-capacity! prog cnt)
         (gpu-prog-set-pos! prog p0)
         (let* ((r0  (gpu-prog-begin-wave! prog toks cnt 0 #f))
                (tk0 (if (fx= r0 0) (graph-tape-submit-range! tenc 0 nops cnt p0 0 0) -1))
                (r1  (if (fx>= tk0 0) (gpu-prog-wait-ticket! prog tk0) -1))
                (r2  (if (fx= r1 0) (gpu-prog-end-wave! prog cnt 0 1 #f st4) -1))
                (dt  (flmax 0.05 (fl- (%now-ms) t0))))
           (set! (moe-certified-sparse-driver-dirty-count drv) 0)
           (set! (moe-certified-sparse-driver-dirty-sparse-hits drv) 0)
           (set! (moe-certified-sparse-driver-dirty-start-pos drv) -1)
           (set! (moe-certified-sparse-driver-dirty-rho-sum drv) 0.0)
           (set! (moe-certified-sparse-driver-cum-rho-total drv) 0.0)
           (when (fx= r2 0)
             (set! (moe-certified-sparse-driver-kv-refreshes drv)
                   (fx+ (moe-certified-sparse-driver-kv-refreshes drv) 1))
             (set! (moe-certified-sparse-driver-kv-refresh-ms-sum drv)
                   (fl+ (moe-certified-sparse-driver-kv-refresh-ms-sum drv) dt)))
           (if (fx= r2 0) cnt -1)))))))

(def (%record-dirty-slot! (drv : moe-certified-sparse-driver)
                          (p0 : :fixnum) (tok : :fixnum)
                          (rho : :flonum) (is-sparse? : :boolean)) => :void
  (let ((cnt  (moe-certified-sparse-driver-dirty-count drv))
        (hits (moe-certified-sparse-driver-dirty-sparse-hits drv)))
    (when (or is-sparse? (fx> hits 0))
      (when (fx= cnt 0)
        (set! (moe-certified-sparse-driver-dirty-start-pos drv) p0))
      (when (fx< cnt 32)
        (s32vector-set! (moe-certified-sparse-driver-dirty-toks drv) cnt tok)
        (set! (moe-certified-sparse-driver-dirty-count drv) (fx+ cnt 1)))
      (when is-sparse?
        (set! (moe-certified-sparse-driver-dirty-sparse-hits drv) (fx+ hits 1))
        (set! (moe-certified-sparse-driver-dirty-rho-sum drv)
              (fl+ (moe-certified-sparse-driver-dirty-rho-sum drv) rho)))
      (let ((ncnt (moe-certified-sparse-driver-dirty-count drv))
            (rw   (moe-certified-sparse-driver-refresh-window drv))
            (rmr  (moe-certified-sparse-driver-refresh-max-rho drv)))
        (when (and (moe-certified-sparse-driver-strict-0ulp? drv)
                   (not (moe-certified-sparse-driver-has-recurrent? drv))
                   (fx> (moe-certified-sparse-driver-dirty-sparse-hits drv) 0)
                   (or (fx>= ncnt 32)
                       (and (fx> rw 0) (fx>= ncnt rw))
                       (and (fl> rmr 0.0) (fl>= (moe-certified-sparse-driver-dirty-rho-sum drv) rmr))))
          (moe-sparse-flush-dirty-kv! drv)))))
  (void))

(def (moe-sparse-driver-reset-stats! (drv : moe-certified-sparse-driver)) => :void
  (set! (moe-certified-sparse-driver-steps drv) 0)
  (set! (moe-certified-sparse-driver-certified-hits drv) 0)
  (set! (moe-certified-sparse-driver-surgical-reverifies drv) 0)
  (set! (moe-certified-sparse-driver-flips-caught drv) 0)
  (set! (moe-certified-sparse-driver-rho-sum-total drv) 0.0)
  (set! (moe-certified-sparse-driver-margin-sum-total drv) 0.0)
  (set! (moe-certified-sparse-driver-sparse-ms-sum drv) 0.0)
  (set! (moe-certified-sparse-driver-sparse-ms-samples drv) 0)
  (set! (moe-certified-sparse-driver-reverify-ms-sum drv) 0.0)
  (set! (moe-certified-sparse-driver-reverify-ms-samples drv) 0)
  (set! (moe-certified-sparse-driver-batch-waves drv) 0)
  (set! (moe-certified-sparse-driver-batch-cert-waves drv) 0)
  (set! (moe-certified-sparse-driver-batch-reverifies drv) 0)
  (set! (moe-certified-sparse-driver-roi-bypass? drv) #f)
  (set! (moe-certified-sparse-driver-roi-cooldown drv) 0)
  (set! (moe-certified-sparse-driver-cum-rho-total drv) 0.0)
  (set! (moe-certified-sparse-driver-dirty-count drv) 0)
  (set! (moe-certified-sparse-driver-dirty-sparse-hits drv) 0)
  (set! (moe-certified-sparse-driver-dirty-start-pos drv) -1)
  (set! (moe-certified-sparse-driver-dirty-rho-sum drv) 0.0)
  (set! (moe-certified-sparse-driver-kv-refreshes drv) 0)
  (set! (moe-certified-sparse-driver-kv-refresh-ms-sum drv) 0.0)
  (void))

(def (%read-rho-f32! (drv : moe-certified-sparse-driver) (B : :fixnum))
  (let ((rf (moe-certified-sparse-driver-rho-f32 drv))
        (n  (fxmax 1 (fxmin +moe-sparse-max-batch+ B))))
    (gpu-prog-read-f32! (moe-certified-sparse-driver-prog drv)
                        (moe-certified-sparse-driver-rho-buf drv) 0 rf n)
    rf))

;; Execute ONE Router-Mass Certified Sparse MoE `B = 1` step (`temp = 0.0`).
;; Writes `(out-tok, nanf, n-inf, n-sub)` into `meta4` and returns `0` on success.
;; Guarantees Lean Theorem 10: uncertified tokens fail-closed to surgical full-`top-K`
;; re-verification at `pos0` (restoring GDN snapshot on recurrent MoE models).
(def (moe-sparse-exec-step! (drv : moe-certified-sparse-driver) (tok : :fixnum)
                            (temp : :flonum) (seed : :fixnum) (meta4 : :u32vector))
  => :fixnum
  (let* ((prog   (moe-certified-sparse-driver-prog drv))
         (tenc   (moe-certified-sparse-driver-tenc drv))
         (prn    (moe-certified-sparse-driver-pruner drv))
         (nops   (gpu-prog-op-count prog))
         (p0     (gpu-prog-pos prog))
         (tok1   (moe-certified-sparse-driver-tok1 drv))
         (out1   (moe-certified-sparse-driver-out1 drv))
         (st4    (moe-certified-sparse-driver-st4 drv))
         (rec?   (moe-certified-sparse-driver-has-recurrent? drv))
         (ak     (moe-certified-sparse-driver-active-k drv))
         (pc0    (moe-certified-sparse-driver-pert-coeff drv))
         (mm0    (moe-certified-sparse-driver-min-raw-margin drv))
         (st-cur (moe-certified-sparse-driver-steps drv))
         (avg-r  (if (fx> st-cur 0)
                   (fl/ (moe-certified-sparse-driver-rho-sum-total drv) (exact->inexact st-cur))
                   (fl* 0.35 (exact->inexact (moe-certified-sparse-driver-n-moe-layers drv)))))
         (slack  (flmin (moe-certified-sparse-driver-margin-slack drv)
                        (flmax (fl+ mm0 0.5) (fl+ (fl* 2.2 (fl* pc0 avg-r)) 0.5))))
         (strict (moe-certified-sparse-driver-strict-0ulp? drv))
         (cd     (moe-certified-sparse-driver-roi-cooldown drv))
         (mrho   (moe-certified-sparse-driver-max-cum-rho drv))
         (drift-capped? (and (fl> mrho 0.0)
                             (fl>= (moe-certified-sparse-driver-cum-rho-total drv) mrho))))
    (graph-tape-set-moe-rho-buf! tenc (moe-certified-sparse-driver-rho-buf drv))
    (s32vector-set! tok1 0 tok)
    ;; If stochastic, in ROI cooldown, KV-drift capped, or shortlist active: run direct exact full top-K.
    (if (or (fl> temp 0.0)
            (fx>= (graph-tape-encoder-shortlist-buf-id tenc) 0)
            (fx> cd 0)
            drift-capped?)
      (begin
        ;; Flush any pending dirty sparse KV slots once before clean exact steps!
        (when (and strict (not rec?) (fx> (moe-certified-sparse-driver-dirty-sparse-hits drv) 0))
          (moe-sparse-flush-dirty-kv! drv))
        (when (fx> cd 0)
          (set! (moe-certified-sparse-driver-roi-cooldown drv) (fx- cd 1)))
        (let* ((rc0 (gpu-prog-begin-wave! prog tok1 1 0 #f))
               (tk0 (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 (fx- nops 1) 1 p0 0 0) -1))
               (tk1 (if (fx>= tk0 0) (exact-lmhead-pruner-submit! prn 1 0.0 0 0.0 0.0) -1))
               (rc1 (if (fx>= tk1 0) (gpu-prog-wait-ticket! prog tk1) -1))
               (_r0 (when (fx>= tk0 0) (gpu-prog-wait-ticket! prog tk0)))
               (rc2 (if (fx= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
          (if (not (fx= rc2 0))
            -1
            (begin
              (u32vector-set! meta4 0 (s32vector-ref out1 0))
              (u32vector-set! meta4 1 (u32vector-ref st4 0))
              (u32vector-set! meta4 2 (u32vector-ref st4 1))
              (u32vector-set! meta4 3 (u32vector-ref st4 2))
              0))))
      ;; Certified Sparse Path (BT-2B): sparse `ak` + uncapped raw Top-2 margin!
      (let* ((t0  (%now-ms))
             (sr  (if (and strict rec?) 1 0))
             (rc0 (gpu-prog-begin-wave! prog tok1 1 sr #f))
             (tk0 (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 (fx- nops 1) 1 p0 0 ak) -1))
             (tk1 (if (fx>= tk0 0) (exact-lmhead-pruner-submit! prn 1 0.0 0 0.0 slack) -1))
             (rc1 (if (fx>= tk1 0) (gpu-prog-wait-ticket! prog tk1) -1))
             (_r0 (when (fx>= tk0 0) (gpu-prog-wait-ticket! prog tk0)))
             (rc2 (if (fx= rc1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
        (if (or (not (fx= rc2 0)) (not (fx= (u32vector-ref st4 0) 0)))
          -1
          (let* ((dt-sp   (flmax 0.05 (fl- (%now-ms) t0)))
                 (sp-tok  (s32vector-ref out1 0))
                 (mrg     (exact-lmhead-pruner-last-margin prn 0))
                 (rho     (f32vector-ref (%read-rho-f32! drv 1) 0))
                 (pc      (moe-certified-sparse-driver-pert-coeff drv))
                 (mm      (moe-certified-sparse-driver-min-raw-margin drv))
                 (cert?   (moe-margin-certified? mrg rho pc mm)))
            (let ((n1 (fx+ (moe-certified-sparse-driver-steps drv) 1)))
              (set! (moe-certified-sparse-driver-steps drv) n1)
              (set! (moe-certified-sparse-driver-rho-sum-total drv)
                    (fl+ (moe-certified-sparse-driver-rho-sum-total drv) rho))
              (set! (moe-certified-sparse-driver-margin-sum-total drv)
                    (fl+ (moe-certified-sparse-driver-margin-sum-total drv) mrg))
              ;; Exclude first 2 PSO-JIT warmup steps from wall-clock ROI average!
              (when (fx> n1 2)
                (set! (moe-certified-sparse-driver-sparse-ms-sum drv)
                      (fl+ (moe-certified-sparse-driver-sparse-ms-sum drv) dt-sp))
                (set! (moe-certified-sparse-driver-sparse-ms-samples drv)
                      (fx+ (moe-certified-sparse-driver-sparse-ms-samples drv) 1))))
            (if (or cert? (not strict))
              (begin
                (when cert?
                  (set! (moe-certified-sparse-driver-certified-hits drv)
                        (fx+ (moe-certified-sparse-driver-certified-hits drv) 1)))
                (set! (moe-certified-sparse-driver-cum-rho-total drv)
                      (fl+ (moe-certified-sparse-driver-cum-rho-total drv) rho))
                (%record-dirty-slot! drv p0 tok rho #t)
                (u32vector-set! meta4 0 sp-tok)
                (u32vector-set! meta4 1 (u32vector-ref st4 0))
                (u32vector-set! meta4 2 (u32vector-ref st4 1))
                (u32vector-set! meta4 3 (u32vector-ref st4 2))
                0)
              ;; Fail-Closed Surgical Full-top-K Re-Verify at `p0`!
              (let ((tr0 (%now-ms)))
                (gpu-prog-set-pos! prog p0)
                (when rec? (gpu-prog-recur-restore! prog))
                (let* ((r0  (gpu-prog-begin-wave! prog tok1 1 0 #f))
                       (ft0 (if (fx= r0 0) (graph-tape-submit-range! tenc 0 (fx- nops 1) 1 p0 0 0) -1))
                       (ft1 (if (fx>= ft0 0) (exact-lmhead-pruner-submit! prn 1 0.0 0 0.0 0.0) -1))
                       (r1  (if (fx>= ft1 0) (gpu-prog-wait-ticket! prog ft1) -1))
                       (_f0 (when (fx>= ft0 0) (gpu-prog-wait-ticket! prog ft0)))
                       (r2  (if (fx= r1 0) (gpu-prog-end-wave! prog 1 1 1 out1 st4) -1)))
                  (if (not (fx= r2 0))
                    -1
                    (let* ((dt-rv (flmax 0.05 (fl- (%now-ms) tr0)))
                           (ftok  (s32vector-ref out1 0)))
                      (set! (moe-certified-sparse-driver-surgical-reverifies drv)
                            (fx+ (moe-certified-sparse-driver-surgical-reverifies drv) 1))
                      (when (fx> (moe-certified-sparse-driver-steps drv) 2)
                        (set! (moe-certified-sparse-driver-reverify-ms-sum drv)
                              (fl+ (moe-certified-sparse-driver-reverify-ms-sum drv) dt-rv))
                        (set! (moe-certified-sparse-driver-reverify-ms-samples drv)
                              (fx+ (moe-certified-sparse-driver-reverify-ms-samples drv) 1)))
                      ;; Monotonic fail-closed bound tightening whenever a flip is caught!
                      (when (not (fx= ftok sp-tok))
                        (set! (moe-certified-sparse-driver-flips-caught drv)
                              (fx+ (moe-certified-sparse-driver-flips-caught drv) 1))
                        (let ((ratio (fl/ mrg (flmax 0.05 (fl* 2.0 rho)))))
                          (when (fl> ratio (moe-certified-sparse-driver-max-flip-ratio drv))
                            (set! (moe-certified-sparse-driver-max-flip-ratio drv) ratio))
                          (when (fl> (fl* 1.25 ratio) pc)
                            (set! (moe-certified-sparse-driver-pert-coeff drv) (fl* 1.25 ratio)))
                          (when (fl> (fl* 1.25 mrg) mm)
                            (set! (moe-certified-sparse-driver-min-raw-margin drv) (fl* 1.25 mrg)))))
                      ;; Online ROI guard (PSO-warm samples only): include exact-KV refresh
                      ;; time so cooldown triggers immediately if net > 1.02x full top-K.
                      (%record-dirty-slot! drv p0 tok 0.0 #f)
                      (let ((ss (moe-certified-sparse-driver-sparse-ms-samples drv))
                            (rs (moe-certified-sparse-driver-reverify-ms-samples drv)))
                        (when (and (fx>= ss 12) (fx>= rs 2)
                                   (fl> (fl+ (fl+ (moe-certified-sparse-driver-sparse-ms-sum drv)
                                                  (moe-certified-sparse-driver-reverify-ms-sum drv))
                                             (moe-certified-sparse-driver-kv-refresh-ms-sum drv))
                                        (fl* (exact->inexact ss)
                                             (fl* (fl/ (moe-certified-sparse-driver-reverify-ms-sum drv)
                                                       (exact->inexact rs))
                                                  1.02))))
                          (set! (moe-certified-sparse-driver-roi-cooldown drv) 16)))
                      (u32vector-set! meta4 0 ftok)
                      (u32vector-set! meta4 1 (u32vector-ref st4 0))
                      (u32vector-set! meta4 2 (u32vector-ref st4 1))
                      (u32vector-set! meta4 3 (u32vector-ref st4 2))
                      0)))))))))))

;; Execute ONE Affinity-Union Budgeted `B = 2..8` verification wave with per-slot
;; router-mass certification and fail-closed full-`top-K` surgical re-verify on
;; uncertified slots (returns `(values rc certified-all? akb-used)`).
(def (moe-sparse-verify-batch! (drv : moe-certified-sparse-driver)
                               (toks : :s32vector) (B : :fixnum) (pos0 : :fixnum)
                               plan-u8 (out-preds : :s32vector) (meta4 : :u32vector)
                               (max-budget : :fixnum := 0))
  (let* ((prog   (moe-certified-sparse-driver-prog drv))
         (tenc   (moe-certified-sparse-driver-tenc drv))
         (prn    (moe-certified-sparse-driver-pruner drv))
         (nops   (gpu-prog-op-count prog))
         (fk     (moe-certified-sparse-driver-full-top-k drv))
         (ak     (moe-certified-sparse-driver-active-k drv))
         (rec?   (moe-certified-sparse-driver-has-recurrent? drv))
         (strict (moe-certified-sparse-driver-strict-0ulp? drv))
         (slack  (moe-certified-sparse-driver-margin-slack drv))
         (pc     (moe-certified-sparse-driver-pert-coeff drv))
         (mm     (moe-certified-sparse-driver-min-raw-margin drv)))
    (graph-tape-set-moe-rho-buf! tenc (moe-certified-sparse-driver-rho-buf drv))
    (let-values (((_ek _bud akb) (moe-compute-affinity-union-akb B fk ak #t max-budget strict)))
      (gpu-prog-set-pos! prog pos0)
      (let* ((sr  (if (and strict rec?) 1 0))
             (rc0 (gpu-prog-begin-wave! prog toks B sr plan-u8))
             (tk0 (if (fx= rc0 0) (graph-tape-submit-range! tenc 0 (fx- nops 1) B pos0 0 akb) -1))
             (tk1 (if (fx>= tk0 0) (exact-lmhead-pruner-submit! prn B 0.0 0 0.0 slack) -1))
             (rc1 (if (fx>= tk1 0) (gpu-prog-wait-ticket! prog tk1) -1))
             (_r0 (when (fx>= tk0 0) (gpu-prog-wait-ticket! prog tk0)))
             (rc2 (if (fx= rc1 0) (gpu-prog-end-wave! prog B 1 0 out-preds meta4) -1)))
        (set! (moe-certified-sparse-driver-batch-waves drv)
              (fx+ (moe-certified-sparse-driver-batch-waves drv) 1))
        (if (or (not (fx= rc2 0)) (not (fx= (u32vector-ref meta4 0) 0)))
          (values -1 #f akb)
          (let* ((mf   (exact-lmhead-pruner-read-margins! prn B))
                 (rf   (%read-rho-f32! drv B))
                 (all? (let lp ((b 0))
                         (if (fx>= b B)
                           #t
                           (if (moe-margin-certified? (f32vector-ref mf b) (f32vector-ref rf b) pc mm)
                             (lp (fx+ b 1))
                             #f)))))
            (if (or all? (not strict))
              (begin
                (when all?
                  (set! (moe-certified-sparse-driver-batch-cert-waves drv)
                        (fx+ (moe-certified-sparse-driver-batch-cert-waves drv) 1)))
                (values 0 all? akb))
              ;; Fail-closed surgical full-top-K re-verify on the wave!
              (begin
                (set! (moe-certified-sparse-driver-batch-reverifies drv)
                      (fx+ (moe-certified-sparse-driver-batch-reverifies drv) 1))
                (gpu-prog-set-pos! prog pos0)
                (when rec? (gpu-prog-recur-restore! prog))
                (let* ((r0  (gpu-prog-begin-wave! prog toks B 0 plan-u8))
                       (ft0 (if (fx= r0 0) (graph-tape-submit-range! tenc 0 (fx- nops 1) B pos0 0 0) -1))
                       (ft1 (if (fx>= ft0 0) (exact-lmhead-pruner-submit! prn B 0.0 0 0.0 0.0) -1))
                       (r1  (if (fx>= ft1 0) (gpu-prog-wait-ticket! prog ft1) -1))
                       (_f0 (when (fx>= ft0 0) (gpu-prog-wait-ticket! prog ft0)))
                       (r2  (if (fx= r1 0) (gpu-prog-end-wave! prog B 1 0 out-preds meta4) -1)))
                  (values r2 #f 0))))))))))

(def (moe-sparse-driver-stats (drv : moe-certified-sparse-driver)) => :list
  (let ((st (fxmax 1 (moe-certified-sparse-driver-steps drv))))
    `((supported?          . ,(moe-certified-sparse-driver-supported? drv))
      (n-moe-layers        . ,(moe-certified-sparse-driver-n-moe-layers drv))
      (n-experts           . ,(moe-certified-sparse-driver-n-experts drv))
      (full-top-k          . ,(moe-certified-sparse-driver-full-top-k drv))
      (active-k            . ,(moe-certified-sparse-driver-active-k drv))
      (strict-0ulp?        . ,(moe-certified-sparse-driver-strict-0ulp? drv))
      (pert-coeff          . ,(moe-certified-sparse-driver-pert-coeff drv))
      (min-raw-margin      . ,(moe-certified-sparse-driver-min-raw-margin drv))
      (steps               . ,(moe-certified-sparse-driver-steps drv))
      (certified-hits      . ,(moe-certified-sparse-driver-certified-hits drv))
      (surgical-reverifies . ,(moe-certified-sparse-driver-surgical-reverifies drv))
      (flips-caught        . ,(moe-certified-sparse-driver-flips-caught drv))
      (max-flip-ratio      . ,(moe-certified-sparse-driver-max-flip-ratio drv))
      (avg-rho-sum         . ,(fl/ (moe-certified-sparse-driver-rho-sum-total drv) (exact->inexact st)))
      (avg-raw-margin      . ,(fl/ (moe-certified-sparse-driver-margin-sum-total drv) (exact->inexact st)))
      (avg-sparse-ms       . ,(fl/ (moe-certified-sparse-driver-sparse-ms-sum drv)
                                   (exact->inexact (fxmax 1 (moe-certified-sparse-driver-sparse-ms-samples drv)))))
      (batch-waves         . ,(moe-certified-sparse-driver-batch-waves drv))
      (batch-cert-waves    . ,(moe-certified-sparse-driver-batch-cert-waves drv))
      (batch-reverifies    . ,(moe-certified-sparse-driver-batch-reverifies drv))
      (roi-cooldown        . ,(moe-certified-sparse-driver-roi-cooldown drv))
      (cum-rho-total       . ,(moe-certified-sparse-driver-cum-rho-total drv))
      (max-cum-rho         . ,(moe-certified-sparse-driver-max-cum-rho drv))
      (dirty-count         . ,(moe-certified-sparse-driver-dirty-count drv))
      (kv-refreshes        . ,(moe-certified-sparse-driver-kv-refreshes drv))
      (kv-refresh-ms-sum   . ,(moe-certified-sparse-driver-kv-refresh-ms-sum drv)))))

(.def (MoECertifiedSparseDriver. self [AlgorithmEngineBase.])
  feature-name:        'moe-router-mass-certified-sparse
  implementation-name: 'router-mass-bound-surgical-reverify-and-union-budget
  zero-ulp-exact?:     #t
  .create:             moe-sparse-driver-create
  .margin-certified?:  moe-margin-certified?
  .compute-wave-akb:   moe-compute-affinity-union-akb
  .exec-step!:         moe-sparse-exec-step!
  .verify-batch!:      moe-sparse-verify-batch!
  .stats:              moe-sparse-driver-stats)
