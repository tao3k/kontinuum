;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7 Unified Split-K GQA×Batch KV-Shared Collective Certified Super32
;;; Planner, Scratch Lifecycle & 1-CB Emitter
;;; (`runtime/wavefront/certified-mimo-splitk-plan.ss`).
;;;
;;; Formal Proofs:
;;;   - Lean 4: `SplitKCollectiveCertifiedSuper32Safety.lean`
;;;     (Theorems SC-0..SC-5 & `[RED-NEG-SC-1..5]`, `0 sorry`, `0 axiom`).
;;;   - `LeanPoo.Quint`: `IcsSplitKCollectiveCertifiedSuper32Spec.lean`
;;;     (unbounded `Protocol` trace soundness + 4 kernel-checked delta mutants).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(import "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  +certified-mimo-max-total-splits+
  +certified-mimo-max-mid-splits+
  +certified-mimo-splitk-seq-threshold+
  (struct-out certified-mimo-splitk-bundle)
  certified-mimo-exact-q-per-tg
  certified-mimo-use-splitk?
  certified-mimo-select-exact-splits
  certified-mimo-select-mid-splits
  certified-mimo-bundle-resolve!
  certified-mimo-bundle-free!
  certified-mimo-bundle-prepare-wave!
  certified-mimo-emit-layer!)

(def +certified-mimo-max-total-splits+    16)
(def +certified-mimo-max-mid-splits+      15)
(def +certified-mimo-splitk-seq-threshold+ 1024)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))

(def (certified-mimo-exact-q-per-tg (head-dim : :fixnum)) => :fixnum
  (if (fx<= head-dim 128) 16 8))

;; Theorem SC-5: Thermodynamic occupancy & `part_o` amortization admission
;; (`seqLen >= 1024`, i.e., `>= 32` Super32 blocks). Short `< 1K` contexts stay
;; on single-dispatch zero-scratch `CertifiedSuper32` (`0 B` `part_o` traffic);
;; long `>= 1K` contexts unlock `4×–16×` SRAM KV-sharing + Split-K core saturation!
(def (certified-mimo-use-splitk? (B : :fixnum) (seq-len : :fixnum)) => :boolean
  (and (fx>= B 1) (fx>= seq-len +certified-mimo-splitk-seq-threshold+)))

;; Exact Split-K partition count `P ∈ [1..16]` for `ZeroUlpExactCert.` or short middle.
(def (certified-mimo-select-exact-splits
       (seq-len : :fixnum) (n-kv : :fixnum) (gsize : :fixnum)
       (B : :fixnum) (head-dim : :fixnum)) => :fixnum
  (let* ((qptg     (certified-mimo-exact-q-per-tg head-dim))
         (ngrp     (%cdiv (fx* gsize (fxmax 1 B)) qptg))
         (base-tgs (fxmax 1 (fx* n-kv ngrp))))
    (cond
      ((fx<= seq-len 256) 1)
      ((fx<= seq-len 1024)
       (let ((want (cond ((fx>= (fx* base-tgs 2) 32) 2)
                         ((fx>= (fx* base-tgs 4) 32) 4)
                         (else 8))))
         (fxmin +certified-mimo-max-total-splits+
                (fxmax 1 (fxmin want (fxquotient seq-len 128))))))
      (else
       (let* ((target-tgs (if (and (fx<= qptg 8) (fx>= seq-len 2048)) 128 64))
              (want (cond ((fx>= base-tgs target-tgs) 2)
                          ((fx>= (fx* base-tgs 4) target-tgs) 4)
                          ((fx>= (fx* base-tgs 8) target-tgs) 8)
                          (else 16))))
         (fxmin +certified-mimo-max-total-splits+
                (fxmax 1 (fxmin want (fxquotient seq-len 128)))))))))

;; Certified Collective Split-K middle partition count `P_mid ∈ [1..8]`
;; (`<= +certified-mimo-max-mid-splits+ = 15`, `P_tot = P_mid + 1 <= 9 <= 16`,
;; Theorem SC-1d & `[RED-NEG-SC-2]`): balances M2 Pro core saturation (`32–64` TGs)
;; against per-partition Axiom I+ MGF budget (`eps / P_mid`) and Stage C reduce cost.
(def (certified-mimo-select-mid-splits
       (n-mid : :fixnum) (n-kv : :fixnum) (gsize : :fixnum)
       (B : :fixnum) (head-dim : :fixnum)) => :fixnum
  (if (fx<= n-mid 1)
    1
    (let* ((ngrp      (%cdiv (fx* gsize (fxmax 1 B)) 8))
           (base-tgs  (fxmax 1 (fx* n-kv ngrp)))
           (target    (if (fx>= head-dim 512) 48 64))
           (cap-blks  (fxmax 1 (fxmin 8 (fxquotient n-mid 16))))
           (want      (cond ((fx>= base-tgs target) 1)
                            ((fx>= (fx* base-tgs 2) target) 2)
                            ((fx>= (fx* base-tgs 4) target) 4)
                            (else 8))))
      (fxmax 1 (fxmin cap-blks want)))))

(defstruct certified-mimo-splitk-bundle
  ((p-ex-d128     : :fixnum)
   (p-ex-d256     : :fixnum)
   (p-ex-d512     : :fixnum)
   (p-anc-d128    : :fixnum)
   (p-anc-d256    : :fixnum)
   (p-anc-d512    : :fixnum)
   (p-mid-d128    : :fixnum)
   (p-mid-d256    : :fixnum)
   (p-mid-d512    : :fixnum)
   (p-reduce      : :fixnum)
   (part-o-bid    : :fixnum)
   (part-ml-bid   : :fixnum)
   (scratch-bytes : :fixnum)
   (active-p-ex   : :fixnum)
   (active-p-mid  : :fixnum)
   (active-splitk? : :boolean)
   (exact-waves   : :fixnum)
   (coll-waves    : :fixnum)
   (freed?        : :boolean)
   ;; Per-dyadic-batch-class cached Split-K `(P_ex, P_mid)` (`cls 0..4` for `B in {1,2,4,8,16}`)
   ;; so alternating `B=1 <-> B=4 <-> B=8 <-> B=16` NEVER wipes the tape cache!
   (cls-p-ex      : :u32vector)
   (cls-p-mid     : :u32vector)
   ;; Appended at tail for binary ABI safety (`Theorem ZM-1b`): once promoted to 3-stage
   ;; unified certified Split-K tape, all `Argmax <-> BoundedKl <-> ZeroUlp` morphs happen
   ;; in-place via `wave_ctrl` with ZERO CPU tape recompiles!
   (unified-cert-tape? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#certified-mimo-splitk-bundle)

(def (certified-mimo-bundle-resolve! prog (lib-slot : :fixnum)
                                     (max-batch : :fixnum) (max-hq : :fixnum)
                                     (max-d : :fixnum) (has-layers? : :boolean))
  => certified-mimo-splitk-bundle
  (let ((pe128 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_exact_f16_d128" -1 0 0 0 0))
        (pe256 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_exact_f16_d256" -1 0 0 0 0))
        (pe512 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_exact_f16_d512" -1 0 0 0 0))
        (pa128 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_anc_f16_d128"   -1 0 0 0 0))
        (pa256 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_anc_f16_d256"   -1 0 0 0 0))
        (pa512 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_anc_f16_d512"   -1 0 0 0 0))
        (pm128 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_mid_f16_d128"   -1 0 0 0 0))
        (pm256 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_mid_f16_d256"   -1 0 0 0 0))
        (pm512 (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_mid_f16_d512"   -1 0 0 0 0))
        (pred  (gpu-prog-resolve-pso! prog lib-slot "kont_gqa_certified_mimo_reduce"         -1 0 0 0 0)))
    (when (or (< pe128 0) (< pe256 0) (< pe512 0)
              (< pa128 0) (< pa256 0) (< pa512 0)
              (< pm128 0) (< pm256 0) (< pm512 0) (< pred 0))
      (error "certified-mimo-bundle-resolve!: failed to resolve Split-K Certified MIMO PSOs"
             pe128 pe256 pe512 pa128 pa256 pa512 pm128 pm256 pm512 pred))
    (if (not has-layers?)
      (make-certified-mimo-splitk-bundle
        pe128 pe256 pe512 pa128 pa256 pa512 pm128 pm256 pm512 pred
        -1 -1 0 1 1 #f 0 0 #f (make-u32vector 5 0) (make-u32vector 5 0) #f)
      (let* ((po-b  (fx* max-batch max-hq +certified-mimo-max-total-splits+ max-d 4))
             (pml-b (fx* max-batch max-hq +certified-mimo-max-total-splits+ 8))
             (po    (gpu-prog-alloc-raw-buf! prog (fxmax 256 po-b) 0))
             (pml   (gpu-prog-alloc-raw-buf! prog (fxmax 256 pml-b) 0)))
        (when (or (< po 0) (< pml 0))
          (when (>= po 0)  (gpu-prog-free-buf! prog po))
          (when (>= pml 0) (gpu-prog-free-buf! prog pml))
          (error "certified-mimo-bundle-resolve!: failed to allocate Split-K scratch" po pml))
        (make-certified-mimo-splitk-bundle
          pe128 pe256 pe512 pa128 pa256 pa512 pm128 pm256 pm512 pred
          po pml (fx+ po-b pml-b) 1 1 #f 0 0 #f
          (make-u32vector 5 0) (make-u32vector 5 0) #f)))))

(def (certified-mimo-bundle-free! prog (m : certified-mimo-splitk-bundle)) => :void
  (using (mb m :- certified-mimo-splitk-bundle)
    (unless mb.freed?
      (set! mb.freed? #t)
      (when (fx>= mb.part-o-bid 0)  (gpu-prog-free-buf! prog mb.part-o-bid))
      (when (fx>= mb.part-ml-bid 0) (gpu-prog-free-buf! prog mb.part-ml-bid))))
  (void))

(def (%dyadic-cls-and-cap (B : :fixnum))
  (cond
    ((fx<= B 1) (values 0 1))
    ((fx<= B 2) (values 1 2))
    ((fx<= B 4) (values 2 4))
    ((fx<= B 8) (values 3 8))
    (else       (values 4 16))))

;; Update per-dyadic-class Split-K tier state before wave submission.
;; Returns `#t` ONLY when Split-K toggles `#f <-> #t` OR this specific dyadic
;; batch class's `(P_ex, P_mid)` actually changed (e.g. context grew into a new
;; sequence tier) — NEVER when alternating `B = 1 <-> B = 2/4/8/16`!
(def (certified-mimo-bundle-prepare-wave!
       (m : certified-mimo-splitk-bundle)
       (B : :fixnum) (seq-len : :fixnum) (hist-blks : :fixnum)
       (sink-blks : :fixnum) (local-blks : :fixnum)
       (h-q : :fixnum) (h-kv : :fixnum) (head-dim : :fixnum)) => :boolean
  (using (mb m :- certified-mimo-splitk-bundle)
    (let-values (((cls b-cap) (%dyadic-cls-and-cap B)))
      (let* ((use-sk? (and (not mb.freed?) (fx>= mb.part-o-bid 0)
                           (certified-mimo-use-splitk? B seq-len)))
             (gsize   (fxquotient h-q (fxmax 1 h-kv)))
             (n-mid   (fxmax 0 (fx- hist-blks (fx+ sink-blks local-blks))))
             (p-ex    (if use-sk? (certified-mimo-select-exact-splits seq-len h-kv gsize b-cap head-dim) 1))
             (p-mid   (if use-sk? (certified-mimo-select-mid-splits n-mid h-kv gsize b-cap head-dim) 1))
             (toggled? (not (eq? use-sk? mb.active-splitk?)))
             (old-ex   (u32vector-ref mb.cls-p-ex cls))
             (old-mid  (u32vector-ref mb.cls-p-mid cls))
             (cls-chg? (and use-sk? (not toggled?) (fx> old-ex 0)
                            (or (not (fx= p-ex old-ex))
                                (not (fx= p-mid old-mid))))))
        (when (or toggled? cls-chg?)
          (do ((k 0 (fx+ k 1))) ((fx>= k 5))
            (u32vector-set! mb.cls-p-ex k 0)
            (u32vector-set! mb.cls-p-mid k 0)))
        (when use-sk?
          (u32vector-set! mb.cls-p-ex cls p-ex)
          (u32vector-set! mb.cls-p-mid cls p-mid))
        (set! mb.active-splitk? use-sk?)
        (set! mb.active-p-ex p-ex)
        (set! mb.active-p-mid p-mid)
        (or toggled? cls-chg?)))))

(def (%sel-pso (d : :fixnum) (p128 : :fixnum) (p256 : :fixnum) (p512 : :fixnum)) => :fixnum
  (case d ((128) p128) ((256) p256) ((512) p512) (else -1)))

;; Emit ONE Global layer via Unified Split-K GQA×Batch KV-Shared Certified Super32
;; inside the SAME single Command Buffer!
;; Returns `1` if emitted, `0` if head-dim unsupported (caller falls back cleanly).
(def (certified-mimo-emit-layer!
       (m : certified-mimo-splitk-bundle)
       prog col emit-tg!
       (B : :fixnum) (h-q : :fixnum) (h-kv : :fixnum) (d : :fixnum)
       (kv-cap : :fixnum) (cap-blks : :fixnum) (gated-q : :fixnum)
       (gq-aw : :fixnum) (sl-pack : :fixnum)
       (scale-u32 : :integer) (lidx : :fixnum)
       (eps-m : :flonum) (z-alp : :flonum) (n-mid-est : :fixnum)
       (q-bid : :fixnum) (k-bid : :fixnum) (v-bid : :fixnum) (o-bid : :fixnum)
       (kmin-bid : :fixnum) (kmax-bid : :fixnum) (anc-bid : :fixnum)
       (stats-bid : :fixnum) (wctrl-bid : :fixnum)) => :fixnum
  (using (mb m :- certified-mimo-splitk-bundle)
    (let* ((want-cert? (and (fl> eps-m 0.0) (fl< z-alp 1.0e5) (fx> n-mid-est 0)))
           (use-cert?  (or mb.unified-cert-tape? want-cert?))
           (gsize     (fxquotient h-q (fxmax 1 h-kv)))
           (plan-bid  (%active-plan-buf prog)))
      ;; Theorem EC-2 + SC-4: Patch `gy = ceil(gsize * B / qptg)` and reduce `gy = B`
      ;; in-place across dyadic classes (`B = 5..8`, `B = 9..16`) while kernels read live
      ;; `B` from `wave_ctrl[2]` — ZERO `mark-non-dyadic!` tape recompiles!
      (if (not use-cert?)
        ;; Exact `ZeroUlpExactCert.` (or short-middle) GQA×Batch SRAM KV-Shared Split-K Flash!
        (let* ((pso  (%sel-pso d mb.p-ex-d128 mb.p-ex-d256 mb.p-ex-d512))
               (P    (fxmax 1 (fxmin +certified-mimo-max-total-splits+ mb.active-p-ex)))
               (qptg (certified-mimo-exact-q-per-tg d))
               (ngrp (%cdiv (fx* gsize B) qptg)))
          (if (fx< pso 0)
            0
            (begin
              (let ((b0 (emit-tg! pso h-kv ngrp P 256 1 1
                                  `((0 ,(%h-dev q-bid))
                                    (1 ,(%h-dev k-bid))
                                    (2 ,(%h-dev v-bid))
                                    (3 ,(%h-dev mb.part-o-bid))
                                    (4 ,(%h-dev mb.part-ml-bid))
                                    (5 ,(%h-dev plan-bid))
                                    (6 ,(%h-dev o-bid))
                                    (7 ,(%h-dev wctrl-bid))
                                    (8 ,(%h-dev stats-bid)))
                                  `((9  ,h-q ,h-kv ,P ,gated-q)
                                    (10 ,kv-cap ,scale-u32 0 0)))))
                (when (and col (fx> B 1))
                  (tape-patch-record-batch-ceil-div! col (fx+ b0 12) gsize qptg)))
              (when (fx> P 1)
                (let ((br (emit-tg! mb.p-reduce h-q B 1 32 1 1
                                    `((0 ,(%h-dev mb.part-o-bid))
                                      (1 ,(%h-dev mb.part-ml-bid))
                                      (2 ,(%h-dev q-bid))
                                      (3 ,(%h-dev o-bid))
                                      (4 ,(%h-dev wctrl-bid)))
                                    `((5 ,h-q ,d ,P ,gated-q)))))
                  (when (and col (fx> B 1))
                    (tape-patch-record-batch-mul! col (fx+ br 12) 1))))
              (set! mb.exact-waves (fx+ mb.exact-waves 1))
              1)))
        ;; 3-Stage 1-CB Anchor-First + Split-K Collective Certified Middle + Barrier-Free Reduce!
        (let* ((p-anc (%sel-pso d mb.p-anc-d128 mb.p-anc-d256 mb.p-anc-d512))
               (p-mid (%sel-pso d mb.p-mid-d128 mb.p-mid-d256 mb.p-mid-d512))
               (Pm    (fxmax 1 (fxmin +certified-mimo-max-mid-splits+ mb.active-p-mid)))
               (Ptot  (fx+ Pm 1))
               (ngrp  (%cdiv (fx* gsize B) 8)))
          (if (or (fx< p-anc 0) (fx< p-mid 0))
            0
            (begin
              ;; Stage A: Cooperative 8× SRAM KV-Shared Anchor-First (`Sink U Local U Org U Tail`) -> slot `Pm`
              (let ((ba (emit-tg! p-anc h-kv ngrp 1 256 1 1
                                  `((0 ,(%h-dev q-bid))
                                    (1 ,(%h-dev k-bid))
                                    (2 ,(%h-dev v-bid))
                                    (3 ,(%h-dev mb.part-o-bid))
                                    (4 ,(%h-dev mb.part-ml-bid))
                                    (5 ,(%h-dev plan-bid))
                                    (6 ,(%h-dev anc-bid))
                                    (7 ,(%h-dev stats-bid))
                                    (8 ,(%h-dev wctrl-bid)))
                                  `((9  ,h-q ,h-kv ,Pm ,gq-aw)
                                    (10 ,sl-pack ,kv-cap ,scale-u32 0)))))
                (when (and col (fx> B 1))
                  (tape-patch-record-batch-ceil-div! col (fx+ ba 12) gsize 8)))
              ;; Stage B: `Pm`-Way Split-K Collective Certified Middle + Free-Ride Tightening -> slots `0..Pm-1`
              (let ((bm (emit-tg! p-mid h-kv ngrp Pm 256 1 1
                                  `((0 ,(%h-dev q-bid))
                                    (1 ,(%h-dev k-bid))
                                    (2 ,(%h-dev v-bid))
                                    (3 ,(%h-dev mb.part-o-bid))
                                    (4 ,(%h-dev mb.part-ml-bid))
                                    (5 ,(%h-dev plan-bid))
                                    (6 ,(%h-dev kmin-bid))
                                    (7 ,(%h-dev kmax-bid))
                                    (8 ,(%h-dev anc-bid))
                                    (9 ,(%h-dev stats-bid))
                                    (10 ,(%h-dev wctrl-bid)))
                                  `((11 ,h-q ,h-kv ,Pm ,cap-blks)
                                    (12 ,gq-aw ,sl-pack ,kv-cap 0)
                                    (13 ,scale-u32 ,lidx 0 0)))))
                (when (and col (fx> B 1))
                  (tape-patch-record-batch-ceil-div! col (fx+ bm 12) gsize 8)))
              ;; Stage C: Barrier-Free `0-SRAM` LSE Reduce over `Ptot = Pm + 1` partials!
              (let ((br (emit-tg! mb.p-reduce h-q B 1 32 1 1
                                  `((0 ,(%h-dev mb.part-o-bid))
                                    (1 ,(%h-dev mb.part-ml-bid))
                                    (2 ,(%h-dev q-bid))
                                    (3 ,(%h-dev o-bid))
                                    (4 ,(%h-dev wctrl-bid)))
                                  `((5 ,h-q ,d ,Ptot ,gated-q)))))
                (when (and col (fx> B 1))
                  (tape-patch-record-batch-mul! col (fx+ br 12) 1)))
              (set! mb.unified-cert-tape? #t)
              (set! mb.coll-waves (fx+ mb.coll-waves 1))
              1)))))))
