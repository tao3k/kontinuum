;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme `0-ULP` Exact Bit-Plane + Cauchy-Schwarz + Coupled Max-Stable
;;; Gumbel-Max `LM-Head` Pruner (`B = 1..64`, `runtime/wavefront/exact-lmhead-pruner.ss`).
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

(import :std/sync/concurrent
        (only-in :clan/poo/object .def .@ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le! u32s->u8v-le pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
                 current-fused-lmhead-tail-tape
                 lmhead-pruner-bounded-ovf-cap)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-fuse-adaptive-tapes!)
        "device-program.ss"
        "graph-dispatch-encoder.ss")

(export
  +q6k-msb3-sb-bytes+
  +exact-lmhead-max-surv+
  +exact-lmhead-seed-k+
  +exact-lmhead-max-batch+
  +exact-lmhead-breaker-trip+
  +exact-lmhead-breaker-cooldown+
  (struct-out exact-lmhead-pruner)
  ExactBitplaneLmHeadPruner.
  exact-lmhead-pruner-q6k?
  exact-lmhead-pruner-for-prog
  exact-lmhead-pruner-unregister-prog!
  exact-lmhead-pruner-create
  exact-lmhead-pruner-warmup-psos!
  exact-lmhead-pruner-should-use?
  exact-lmhead-pruner-record-outcome!
  exact-lmhead-pruner-reset-breaker!
  exact-lmhead-pruner-update-seeds!
  exact-lmhead-pruner-submit!
  exact-lmhead-pruner-submit-fused-range!
  exact-lmhead-pruner-submit-fused!
  exact-lmhead-pruner-run!
  exact-lmhead-pruner-read-margins!
  exact-lmhead-pruner-last-margin
  exact-lmhead-pruner-wave-nonce
  exact-margin->conservative-entropy-bits
  exact-margin->calibrated-entropy-bits
  exact-lmhead-pruner-last-stats
  exact-lmhead-quotient-route-plan)

(def +q6k-msb3-sb-bytes+     128)
(def +exact-lmhead-max-surv+ 65536)
(def +exact-lmhead-seed-k+           64)
(def +exact-lmhead-max-batch+        64)
(def +exact-lmhead-breaker-trip+      4) ;; Lean Theorem 25: trip after 4 consecutive overflows
(def +exact-lmhead-breaker-cooldown+ 32) ;; Re-probe once every 32 steps
(def +q6k-wire-dtype+                14)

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
   w-mean-buf
   mean-dot-buf
   ub-buf
   seed-ids-buf
   gamma-buf
   best-tok-buf
   h-norm-buf
   surv-cnt-buf
   surv-ids-buf
   indir-buf
   blk-val-buf
   blk-idx-buf
   blk-val2-buf
   out-margin-buf
   max-blks
   seed-u32-scratch
   hot-ring
   hot-ring-pos
   tape-u8
   fused-tape-u8
   stats-u32
   margin-f32
   consec-overflows
   bypass-rem
   ;; Monotonic GPU submission nonce for dual-sensor freshness (`Theorem IE-2d`, appended at tail for ABI!)
   pruner-wave-nonce)
  transparent: #t)

(def (exact-lmhead-pruner-q6k? pruner) => :boolean
  (and (exact-lmhead-pruner? pruner)
       (eq? (exact-lmhead-pruner-w-dtype pruner) 'q6_k)))

(def (%cdiv a b) (quotient (+ a (- b 1)) b))

(def (%put-u32! u off v) (u8-put-u32-le! u off v))

(def (%h-dev bid) (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   wid) (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))

(def (%write-cmd! tape idx kind pso gx gy gz bx by bz bufs imms (indir-buf 0) (indir-off 0))
  (pack-gpu-dispatch-256b!
    tape idx kind pso gx gy gz bx by bz bufs
    (map (lambda (it) (list (car it) (u32s->u8v-le (cdr it)))) imms)
    indir-buf indir-off))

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

;; Initialize & pack exact `Q6_K` MSB-3 bit-plane + per-row residual L2 norm on GPU ONCE (`< 5 ms`).
;; Strictly `Q6_K`-only (ADR-0246: 3-bit `Q4_0` Cauchy-Schwarz pruning empirically overflows 100%
;; on wide `Q4_0` vocabularies and is retired in favor of K-major `Q4_0_GPU` + `EAGLE-3 FR-Spec`).
;; Returns `#f` if the model's `LM-Head` is not `Q6_K`.
(def +exact-lmhead-pruner-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (exact-lmhead-pruner-for-prog prog)
  (let ((hit (concurrent-table-ref +exact-lmhead-pruner-cache+ prog #f)))
    (and (exact-lmhead-pruner? hit) hit)))

(def (exact-lmhead-pruner-unregister-prog! prog) => :void
  (concurrent-table-delete! +exact-lmhead-pruner-cache+ prog)
  (void))

(def (exact-lmhead-pruner-create prog (_q6k-only? #t))
  (or (exact-lmhead-pruner-for-prog prog)
      (let-values (((idx dt-sym w0 h-in out-tok out-val V H softcap-u32)
                (call-with-values (lambda () (%find-supported-lmhead-op prog))
                  (lambda xs (if (= (length xs) 9)
                               (apply values xs)
                               (values #f #f #f #f #f #f #f #f #f))))))
    (and idx
         (eq? dt-sym 'q6_k)
         (= (modulo H 256) 0)
         (let ((p-pack (%pso1 prog "mg_q6k_pack_msb3_plane")))
           (and (>= p-pack 0)
                (let* ((nb       (quotient H 256))
                       (plane-sz (* V nb +q6k-msb3-sb-bytes+))
                       (max-blks (%cdiv V 8))
                       (b-plane  (gpu-prog-alloc-raw-buf! prog plane-sz))
                       (b-dplane (gpu-prog-alloc-raw-buf! prog (* V nb 2)))
                       (b-rnorm  (gpu-prog-alloc-raw-buf! prog (* V 4)))
                       (b-wmean  -1)
                       (b-mdot   -1)
                       ;; L2/SLC-resident upper-bound scratch `[16 x V]` reused across chunks (1 MB at B=1)
                       (b-ub     (gpu-prog-alloc-raw-buf! prog (* 16 V 4)))
                       (b-seeds  (gpu-prog-alloc-raw-buf! prog (* 256 4)))
                       (b-gamma  (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-btok   (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-hnorm  (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       (b-scnt   (gpu-prog-alloc-raw-buf! prog 16))
                       (b-sids   (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-surv+ 4)))
                       (b-indir  (gpu-prog-alloc-raw-buf! prog 32))
                       ;; 16 local chunk slots x max_blks (reused across chunks for B = 17..64!)
                       (b-bval   (gpu-prog-alloc-raw-buf! prog (* 16 max-blks 4)))
                       (b-bidx   (gpu-prog-alloc-raw-buf! prog (* 16 max-blks 4)))
                       (b-bval2  (gpu-prog-alloc-raw-buf! prog (* 16 max-blks 4)))
                       (b-omrg   (gpu-prog-alloc-raw-buf! prog (* +exact-lmhead-max-batch+ 4)))
                       ;; Up to 4 chunks (B<=64) x 7 cmds = 28 dispatch records in ONE tape!
                       (tape     (make-u8vector (* 32 +dev-disp-bytes+) 0))
                       (seeds    (make-u32vector +exact-lmhead-seed-k+ 0))
                       (hot      (make-u32vector +exact-lmhead-seed-k+ 0)))
                  (do ((i 0 (+ i 1))) ((= i +exact-lmhead-seed-k+))
                    (let ((tid (modulo (+ i 1) V)))
                      (u32vector-set! seeds i tid)
                      (u32vector-set! hot i tid)))
                  (gpu-prog-write-u32! prog b-seeds 0 seeds +exact-lmhead-seed-k+)
                  (%write-cmd! tape 0 +dev-disp-tg+ p-pack (%cdiv V 4) 1 1 128 1 1
                               `((0 ,(%h-w w0)) (1 ,(%h-dev b-plane)) (2 ,(%h-dev b-dplane)) (3 ,(%h-dev b-rnorm)))
                               `((4 ,V) (5 ,H)))
                  (let ((tk (gpu-prog-submit-tape! prog tape 1)))
                    (gpu-prog-wait-ticket! prog tk)
                    (gpu-prog-release-tickets! prog))
                  (let ((prn (make-exact-lmhead-pruner
                               prog idx dt-sym w0 h-in out-tok out-val V H softcap-u32
                               b-plane b-dplane b-rnorm b-wmean b-mdot b-ub b-seeds b-gamma b-btok b-hnorm
                               b-scnt b-sids b-indir b-bval b-bidx b-bval2 b-omrg max-blks
                               seeds hot 0 tape (make-u8vector (* 64 +dev-disp-bytes+) 0)
                               (make-u32vector 5 0) (make-f32vector +exact-lmhead-max-batch+ 0.0)
                               0 0 0)))
                    (concurrent-table-set! +exact-lmhead-pruner-cache+ prog prn)
                    prn))))))))

;; Pre-resolve all `Q6_K` pruner PSOs on CPU (ZERO GPU dispatch) so first live B=1
;; pruned step never stalls on shader pipeline compilation.
(def (exact-lmhead-pruner-warmup-psos! (pruner : exact-lmhead-pruner))
  (let ((prog (exact-lmhead-pruner-prog pruner)))
    (for-each
      (lambda (fn) (%pso1 prog fn))
      '("mg_lmhead_q6k_prep_h_b"
        "mg_lmhead_q6k_self_seed_gamma_b"
        "mg_lmhead_filter_ub_b"
        "mg_lmhead_q6k_build_indir"
        "mg_lmhead_q6k_final_reduce_b"
        "mg_lmhead_q6k_msb3_prune_m1"
        "mg_lmhead_q6k_exact_verify_m1"))))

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
;; Optional `softcap-override` (`#f` = model default, or flonum e.g. `0.0` for uncapped
;; Pillar C CEGAR / MoE probes) enforces strict per-pass `gamma` isolation (Gap G3).
;; Optional `margin-slack` (`>= 0.0`) widens survivor filtering to `ub >= gamma - slack`
;; so `out_margin[b]` yields an exact mathematical lower bound on `z[top1] - z[top2]`
;; (exact whenever `z[top1] - z[top2] <= slack` or overflow, guaranteed `>= slack` otherwise).
(def (%encode-pruner-tape! (pruner : exact-lmhead-pruner) (B : :fixnum)
                           (temp 0.0) (g-seed 0) (softcap-override #f)
                           (margin-slack 0.0) (exact-only? #t))
  (let* ((prog   (exact-lmhead-pruner-prog pruner))
         (V      (exact-lmhead-pruner-vocab-size pruner))
         (H      (exact-lmhead-pruner-hidden-dim pruner))
         (sc-u32 (if softcap-override
                   (f32->u32-bits (exact->inexact softcap-override))
                   (exact-lmhead-pruner-softcap-u32 pruner)))
         (ms-u32 (f32->u32-bits (max 0.0 (exact->inexact margin-slack))))
         (t-fl   (exact->inexact temp))
         (t-u32  (f32->u32-bits t-fl))
         (gs-u32 (bitwise-and g-seed #xFFFFFFFF))
         (eff-B  (max 1 (min +exact-lmhead-max-batch+ B)))
         (base-ovf-cap (lmhead-pruner-bounded-ovf-cap eff-B (and exact-only? #t) (fl> t-fl 0.0)))
         (p-prep (%pso1 prog "mg_lmhead_q6k_prep_h_b"))
         (p-seed (%pso1 prog "mg_lmhead_q6k_self_seed_gamma_b"))
         (p-filt (%pso1 prog "mg_lmhead_filter_ub_b"))
         (p-indr (%pso1 prog "mg_lmhead_q6k_build_indir"))
         (p-red  (%pso1 prog "mg_lmhead_q6k_final_reduce_b"))
         (tape   (exact-lmhead-pruner-tape-u8 pruner))
         (hw     (%h-w   (exact-lmhead-pruner-w-id pruner)))
         (hpln   (%h-dev (exact-lmhead-pruner-w-plane-buf pruner)))
         (hdpln  (%h-dev (exact-lmhead-pruner-d-plane-buf pruner)))
         (hrn    (%h-dev (exact-lmhead-pruner-res-norm-buf pruner)))
         (hub    (%h-dev (exact-lmhead-pruner-ub-buf pruner)))
         (hx     (%h-dev (exact-lmhead-pruner-h-in-buf pruner)))
         (hovf   (%h-dev (exact-lmhead-pruner-seed-ids-buf pruner)))
         (hgam   (%h-dev (exact-lmhead-pruner-gamma-buf pruner)))
         (hbtok  (%h-dev (exact-lmhead-pruner-best-tok-buf pruner)))
         (hhn    (%h-dev (exact-lmhead-pruner-h-norm-buf pruner)))
         (hscnt  (%h-dev (exact-lmhead-pruner-surv-cnt-buf pruner)))
         (hsids  (%h-dev (exact-lmhead-pruner-surv-ids-buf pruner)))
         (hindr  (%h-dev (exact-lmhead-pruner-indir-buf pruner)))
         (hbval  (%h-dev (exact-lmhead-pruner-blk-val-buf pruner)))
         (hbidx  (%h-dev (exact-lmhead-pruner-blk-idx-buf pruner)))
         (hbval2 (%h-dev (exact-lmhead-pruner-blk-val2-buf pruner)))
         (homrg  (%h-dev (exact-lmhead-pruner-out-margin-buf pruner)))
         (hotok  (%h-dev (exact-lmhead-pruner-out-tok-buf pruner)))
         (hoval  (%h-dev (exact-lmhead-pruner-out-val-buf pruner)))
         (mblks  (exact-lmhead-pruner-max-blks pruner)))
    (let lp ((b0 0) (ci 0))
      (if (>= b0 eff-B)
        ci
        (let* ((bm     (min 16 (- eff-B b0)))
               (ovf-cap (if (and (fx> base-ovf-cap 0) (fx= bm 3)) 192 base-ovf-cap))
               (m-tag  (cond ((= bm 1) "m1") ((<= bm 4) "m4") ((<= bm 8) "m8") (else "m16")))
               (rpt-pr (cond ((= bm 1) 32) ((<= bm 4) 16) (else 8)))
               (n-ptgs (%cdiv V rpt-pr))
               (p-prun (%pso1 prog (string-append "mg_lmhead_q6k_msb3_prune_" m-tag)))
               (p-vrfy (%pso1 prog (string-append "mg_lmhead_q6k_exact_verify_" m-tag))))
          ;; 0. Prep ||h_b||_2 and reset surv_cnt = 0
          (%write-cmd! tape ci +dev-disp-tg+ p-prep bm 1 1 128 1 1
                       `((0 ,hx) (1 ,hhn) (2 ,hscnt))
                       `((3 ,H) (4 ,b0)))
          ;; 1. Coalesced 3-Bit Coarse Upper-Bound (L2-resident `ub_buf`) + per-TG coarse block argmax
          (%write-cmd! tape (+ ci 1) +dev-disp-tg+ p-prun n-ptgs 1 1 128 1 1
                       `((0 ,hpln) (1 ,hdpln) (2 ,hrn) (3 ,hx) (4 ,hhn) (5 ,hub) (6 ,hbval) (7 ,hbidx))
                       `((8 ,V) (9 ,H) (10 ,eff-B) (11 ,mblks) (12 ,sc-u32) (13 ,gs-u32) (14 ,t-u32) (15 ,b0)))
          ;; 2. Coarse-Argmax Self-Seeding: exact dot on top-4 coarse slice winners + 256 distributed ovf_ids
          (%write-cmd! tape (+ ci 2) +dev-disp-tg+ p-seed bm 1 1 128 1 1
                       `((0 ,hw) (1 ,hx) (2 ,hbval) (3 ,hbidx) (4 ,hgam) (5 ,hbtok) (6 ,hovf))
                       `((7 ,V) (8 ,H) (9 ,n-ptgs) (10 ,mblks) (11 ,sc-u32) (12 ,gs-u32) (13 ,t-u32) (14 ,(bitwise-ior b0 (arithmetic-shift bm 16)))))
          ;; 3. L2-resident upper-bound survivor filter (`ub >= gamma - margin_slack`) -> compact `surv_ids`
          (%write-cmd! tape (+ ci 3) +dev-disp-tg+ p-filt (%cdiv V 128) 1 1 128 1 1
                       `((0 ,hub) (1 ,hgam) (2 ,hscnt) (3 ,hsids))
                       `((4 ,V) (5 ,bm) (6 ,+exact-lmhead-max-surv+) (7 ,b0) (8 ,ms-u32)))
          ;; 4. Build indirect dispatch + fail-closed (`ovf_cap=0`) or bounded (`ovf_cap=256`) overflow guard
          (%write-cmd! tape (+ ci 4) +dev-disp-tg+ p-indr 1 1 1 32 1 1
                       `((0 ,hscnt) (1 ,hindr))
                       `((2 ,V) (3 ,+exact-lmhead-max-surv+) (4 ,ovf-cap)))
          ;; 5. Indirect exact Top-2 verify on ONLY surviving (or top-256 coarse) tokens
          (%write-cmd! tape (+ ci 5) +dev-disp-indirect+ p-vrfy 0 0 0 128 1 1
                       `((0 ,hw) (1 ,hx) (2 ,hsids) (3 ,hindr) (4 ,hbval) (5 ,hbidx) (6 ,hbval2) (7 ,hovf))
                       `((8 ,V) (9 ,H) (10 ,eff-B) (11 ,mblks) (12 ,sc-u32) (13 ,gs-u32) (14 ,t-u32) (15 ,b0))
                       hindr 0)
          ;; 6. Final Top-2 argmax & certified margin merge -> out_tok, out_val, out_margin[b0..b0+bm-1]
          (%write-cmd! tape (+ ci 6) +dev-disp-tg+ p-red bm 1 1 128 1 1
                       `((0 ,hbval) (1 ,hbidx) (2 ,hbval2) (3 ,hindr) (4 ,hgam) (5 ,hbtok) (6 ,hotok) (7 ,hoval) (8 ,homrg))
                       `((9 ,mblks) (10 ,b0) (11 ,ms-u32)))
          (lp (+ b0 bm) (+ ci 7)))))))

(def (%ensure-fused-tape! (pruner : exact-lmhead-pruner) (need-bytes : :fixnum))
  (let ((cur (exact-lmhead-pruner-fused-tape-u8 pruner)))
    (if (and (u8vector? cur) (fx>= (u8vector-length cur) need-bytes))
      cur
      (let ((nv (make-u8vector (fxmax need-bytes (fx* 2 (if (u8vector? cur) (u8vector-length cur) 4096))) 0)))
        (set! (exact-lmhead-pruner-fused-tape-u8 pruner) nv)
        nv))))

(def (exact-lmhead-pruner-submit! (pruner : exact-lmhead-pruner) (B : :fixnum)
                                  (temp 0.0) (g-seed 0) (softcap-override #f)
                                  (margin-slack 0.0) (exact-only? #t))
  (let* ((nd (%encode-pruner-tape! pruner B temp g-seed softcap-override margin-slack exact-only?))
         (tk (gpu-prog-submit-tape! (exact-lmhead-pruner-prog pruner)
                                    (exact-lmhead-pruner-tape-u8 pruner) nd)))
    (when (>= tk 0)
      (set! (exact-lmhead-pruner-pruner-wave-nonce pruner)
            (fx+ (:- (exact-lmhead-pruner-pruner-wave-nonce pruner) :fixnum) 1)))
    tk))

;; Single-CB Fused Op-Subrange `[op-start .. op-end)` + Exact Bitplane LM-Head Pruner!
;; Appends the 7 pruner dispatches (including hardware `KONT_GPU_DISP_INDIRECT`) directly
;; onto the cached `graph-tape-encoder` subrange tape via `dag-fuse-adaptive-tapes!`,
;; eliminating the 2nd command-buffer submit & inter-CB sync bubble on:
;;   - full body + pruner (`op-start = 0, op-end = nops - 1`, `B = 1..16`), and
;;   - CEGAR uncapped early-exit probes (`op-start = norm-op, op-end = norm-op + 1`).
(def (exact-lmhead-pruner-submit-fused-range!
       (pruner : exact-lmhead-pruner) tenc
       (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum)
       (akb : :fixnum := 0)
       (temp 0.0) (g-seed 0) (softcap-override #f)
       (margin-slack 0.0) (exact-only? #t))
  (let* ((prog  (exact-lmhead-pruner-prog pruner))
         (nops  (gpu-prog-op-count prog))
         (hook? (graph-tape-has-range-submit-hook? tenc))
         ;; Single-op non-MoE subranges (e.g. CEGAR final RMSNorm `[norm-op..norm-op+1)`)
         ;; contain zero MoE experts and bypass MoE range-submit hooks cleanly.
         (pure-subrange?
           (and (fx> op-start 0)
                (fx= op-end (fx+ op-start 1))
                (fx= (gpu-prog-op-kind prog op-start) +mg-op-rmsnorm+))))
    (if (and hook? (not pure-subrange?))
      (if (and (fx= op-start 0) (fx>= B 1) (fx<= B 16))
        (let* ((prn-nd   (%encode-pruner-tape! pruner B temp g-seed softcap-override margin-slack exact-only?))
               (tail-box (vector (exact-lmhead-pruner-tape-u8 pruner) prn-nd #f))
               (tk0      (parameterize ((current-fused-lmhead-tail-tape tail-box))
                           (graph-tape-submit-range! tenc op-start op-end B pos0 0 akb))))
          (cond
            ((fx< tk0 0) -1)
            ((vector-ref tail-box 2)
             (set! (exact-lmhead-pruner-pruner-wave-nonce pruner)
                   (fx+ (:- (exact-lmhead-pruner-pruner-wave-nonce pruner) :fixnum) 1))
             tk0)
            (else
             (let* ((tk1 (exact-lmhead-pruner-submit! pruner B temp g-seed softcap-override margin-slack exact-only?))
                    (wrc (gpu-prog-wait-ticket! prog tk0)))
               (if (and (fx= wrc 0) (fx>= tk1 0))
                 tk1
                 (begin (when (fx>= tk1 0) (gpu-prog-wait-ticket! prog tk1)) (gpu-prog-release-tickets! prog) -1))))))
        (let ((tk0 (graph-tape-submit-range! tenc op-start op-end B pos0 0 akb)))
          (if (fx< tk0 0)
            -1
            (let* ((tk1 (exact-lmhead-pruner-submit! pruner B temp g-seed softcap-override margin-slack exact-only?))
                   (wrc (gpu-prog-wait-ticket! prog tk0)))
              (if (and (fx= wrc 0) (fx>= tk1 0))
                tk1
                (begin (when (fx>= tk1 0) (gpu-prog-wait-ticket! prog tk1)) (gpu-prog-release-tickets! prog) -1))))))
      (begin
        (when (fx= op-start 0)
          (graph-tape-run-pre-submit! tenc 0 nops B pos0 #t akb))
        (let-values (((body-tape body-nd save-r body-conc?)
                      (graph-tape-compile-or-patch-concurrent-range! tenc op-start op-end B pos0 #f akb)))
          (let* ((prn-nd  (%encode-pruner-tape! pruner B temp g-seed softcap-override margin-slack exact-only?))
                 (ftape   (%ensure-fused-tape! pruner (fx* (fx+ body-nd prn-nd 2) +dev-disp-bytes+)))
                 (tot-nd  (dag-fuse-adaptive-tapes!
                            ftape body-tape body-nd body-conc?
                            (exact-lmhead-pruner-tape-u8 pruner) prn-nd #f))
                 (mark    (if (and (fx= op-start 0) (not (fx= save-r 0))) 1 0)))
            (let ((tk (gpu-prog-submit-tape! prog ftape tot-nd mark)))
              (when (>= tk 0)
                (set! (exact-lmhead-pruner-pruner-wave-nonce pruner)
                      (fx+ (:- (exact-lmhead-pruner-pruner-wave-nonce pruner) :fixnum) 1)))
              tk)))))))

;; Single-CB Fused Body `[0 .. nops - 1)` + Exact Bitplane LM-Head Pruner Submit.
(def (exact-lmhead-pruner-submit-fused! (pruner : exact-lmhead-pruner) tenc
                                        (B : :fixnum) (pos0 : :fixnum)
                                        (akb : :fixnum := 0)
                                        (temp 0.0) (g-seed 0) (softcap-override #f)
                                        (margin-slack 0.0) (exact-only? #t))
  (let ((nops (gpu-prog-op-count (exact-lmhead-pruner-prog pruner))))
    (exact-lmhead-pruner-submit-fused-range!
      pruner tenc 0 (fx- nops 1) B pos0 akb temp g-seed softcap-override margin-slack exact-only?)))

(def (exact-lmhead-pruner-run! (pruner : exact-lmhead-pruner) (B : :fixnum)
                               (temp 0.0) (g-seed 0) (softcap-override #f)
                               (margin-slack 0.0) (exact-only? #t))
  (let* ((prog (exact-lmhead-pruner-prog pruner))
         (tk   (exact-lmhead-pruner-submit! pruner B temp g-seed softcap-override margin-slack exact-only?)))
    (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
    (gpu-prog-release-tickets! prog)
    tk))

(def (exact-lmhead-pruner-read-margins! (pruner : exact-lmhead-pruner) (B : :fixnum := 1))
  (let* ((n  (max 1 (min +exact-lmhead-max-batch+ B)))
         (mf (exact-lmhead-pruner-margin-f32 pruner)))
    (gpu-prog-read-f32! (exact-lmhead-pruner-prog pruner)
                        (exact-lmhead-pruner-out-margin-buf pruner) 0 mf n)
    mf))

(def (exact-lmhead-pruner-last-margin (pruner : exact-lmhead-pruner) (slot : :fixnum := 0))
  (let ((mf (exact-lmhead-pruner-read-margins! pruner (+ slot 1))))
    (f32vector-ref mf slot)))

(def (exact-lmhead-pruner-wave-nonce (pruner : exact-lmhead-pruner)) => :fixnum
  (:- (exact-lmhead-pruner-pruner-wave-nonce pruner) :fixnum))

;; Theorems IE-2a..IE-2c: Fail-closed antitone surprisal envelope from exact
;; 0-ULP top-1/top-2 logit margin (in nats):
;;   - non-finite or `< 0.0` -> `16.0 bits` (instant `ZeroUlpExactCert.`)
;;   - exact tie `0.0`       -> `4.50 bits > 3.50 bits` (`ZeroUlpExactCert.`)
;;   - slope `-0.75 bits/nat`, saturating at `0.0 bits` for `margin >= 6.0 nats`.
(def (exact-margin->conservative-entropy-bits (margin-f32 : :flonum)) => :flonum
  (if (or (not (flfinite? margin-f32)) (fl< margin-f32 0.0))
    16.0
    (flmax 0.0 (fl- 4.5 (fl* 0.75 margin-f32)))))

(def (exact-margin->calibrated-entropy-bits (margin-f32 : :flonum)) => :flonum
  (if (or (not (flfinite? margin-f32)) (fl< margin-f32 0.0))
    16.0
    (fl* 4.5 (flexp (fl* -2.80 margin-f32)))))

(def (exact-lmhead-pruner-last-stats (pruner : exact-lmhead-pruner))
  (let ((st (exact-lmhead-pruner-stats-u32 pruner)))
    (gpu-prog-read-u32! (exact-lmhead-pruner-prog pruner)
                        (exact-lmhead-pruner-indir-buf pruner) 0 st 5)
    (list (cons 'indirect-tgs  (u32vector-ref st 0))
          (cons 'survivors     (u32vector-ref st 3))
          (cons 'overflow-full (= (u32vector-ref st 4) 1))
          (cons 'vocab-size    (exact-lmhead-pruner-vocab-size pruner))
          (cons 'bypass-rem    (exact-lmhead-pruner-bypass-rem pruner)))))

;; Maxwell's Demon Adaptive Observer Circuit-Breaker (Lean Theorem 25):
;; Bypasses the `Q6_K` coarse pruner for `+exact-lmhead-breaker-cooldown+` steps
;; whenever `+exact-lmhead-breaker-trip+` consecutive steps overflow `max_surv`,
;; guaranteeing `<= 4 + N/32` overflow probes while preserving strict `0-ULP`!
(def (exact-lmhead-pruner-should-use? (pruner : exact-lmhead-pruner)) => :boolean
  (let ((rem (:- (exact-lmhead-pruner-bypass-rem pruner) :fixnum)))
    (if (fx> rem 0)
      (begin
        (set! (exact-lmhead-pruner-bypass-rem pruner) (fx- rem 1))
        #f)
      #t)))

(def (exact-lmhead-pruner-record-outcome! (pruner : exact-lmhead-pruner)) => :void
  (let ((st (exact-lmhead-pruner-stats-u32 pruner)))
    (gpu-prog-read-u32! (exact-lmhead-pruner-prog pruner)
                        (exact-lmhead-pruner-indir-buf pruner) 0 st 5)
    ;; Law 15 Maxwell's Demon ROI gate (Theorem BR-2c) + Lean Theorem 25:
    ;; trip breaker on overflow OR `survivors > 1024` (where random gather > raw Q6_K).
    (if (or (fx= (u32vector-ref st 4) 1) (fx> (u32vector-ref st 3) 1024))
      (let ((c (fx+ (:- (exact-lmhead-pruner-consec-overflows pruner) :fixnum) 1)))
        (if (fx>= c +exact-lmhead-breaker-trip+)
          (begin
            (set! (exact-lmhead-pruner-consec-overflows pruner) 0)
            (set! (exact-lmhead-pruner-bypass-rem pruner) +exact-lmhead-breaker-cooldown+))
          (set! (exact-lmhead-pruner-consec-overflows pruner) c)))
      (set! (exact-lmhead-pruner-consec-overflows pruner) 0)))
  (void))

(def (exact-lmhead-pruner-reset-breaker! (pruner : exact-lmhead-pruner)) => :void
  (set! (exact-lmhead-pruner-consec-overflows pruner) 0)
  (set! (exact-lmhead-pruner-bypass-rem pruner) 0)
  (void))

;; Unified RFC-0014 `LM-Head` execution router (`0-ULP` exact across all paths):
;;   1. DFA-certified zero-conditional-entropy span (`m >= 2, H_cond = 0`) -> `'coalesced-zero-lmhead` (`0` LM-Head reads!)
;;   2. Maxwell's Demon cold-tail certificate (`cold_upper < best_hot`)   -> `'maxwell-demon-hot-hit` (`V_hot` only!)
;;   3. Active `Q6_K` MSB-3 bitplane pruner within breaker budget         -> `'q6k-msb3-bitplane-pruner`
;;   4. Fail-closed surviving cold-cluster / full LM-Head scan            -> `'cold-cluster-escape`
(def (exact-lmhead-quotient-route-plan
       span-tokens
       dfa-unique?
       cond-entropy-mbits
       cold-tail-upper
       best-hot-logit
       pruner-or-f)
  (cond
    ((zero-entropy-span-certified? span-tokens dfa-unique? cond-entropy-mbits)
     'coalesced-zero-lmhead)
    ((maxwell-demon-hot-certified? cold-tail-upper best-hot-logit)
     'maxwell-demon-hot-hit)
    ((and (exact-lmhead-pruner? pruner-or-f)
          (exact-lmhead-pruner-should-use? pruner-or-f))
     'q6k-msb3-bitplane-pruner)
    (else 'cold-cluster-escape)))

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
