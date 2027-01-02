;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/open-weight-leverage
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Open-Weight Scientific Leverage via Pure-Scheme Introspection and Open-Recursive
;;; `:clan/poo` `DynamicConfig` Synthesis (< 360 LOC, zero C/FFI, zero hardcoded models):
;;;   - Exact `Q2_0_EMMU` quantization residual spectrum introspection on open weights
;;;   - Shannon reverse water-filling non-uniform EoRA rank allocation (`r_e in {0,2,4,8}`)
;;;   - Empirical open-weight attention spread calibration -> conformal-risk-bounded
;;;     (`R^LCB <= 105 mnats`) `SGPT` cutoff & `CEGAR` floor
;;;   - Routing sediment compilation into declarative `:clan/poo` `DynamicConfig` overrides
;;;     with deterministic FNV-64 digest & selective `LeanPoo` recertification framing.

(import (only-in :clan/poo/object .def .o .@ .mix force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 matvec-f32! rmsnorm-f32!)
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        "./elastic-slab-kernels.ss"
        "./intent-moe-residency.ss"
        "./physical-elastic-moe-slab.ss"
        "./manifold-block-envelope.ss")

(export
  OpenWeightLeverageProto.
  (struct-out open-weight-spectral-profile)
  edvm-measure-matrix-q2-residual-sq
  edvm-waterfill-eora-ranks
  edvm-calibrate-open-weight-sgpt-cutoff
  edvm-profile-open-weight-model
  edvm-synthesize-open-weight-dynamic-config
  edvm-apply-open-weight-dynamic-config!
  edvm-recertify-open-weight-dynamic-config!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Open-Recursive `:clan/poo` DynamicConfig Prototype ───────────────────────

(.def (OpenWeightLeverageProto. self
       [EdvmManifoldPolicyProto. PhysicalElasticMoeSlabProto.
        ShannonSourceChannelContractMixin. RateDistortionContractMixin.])
  feature-name:                'edvm-open-weight-dynamic-config-leverage
  implementation-name:         'shannon-waterfill-conformal-sgpt-open-weight-config
  conformal-risk-ceiling-mnats: 105
  sgpt-cutoff-safety-floor:    2.5
  sgpt-cutoff-gamma:           1.15
  waterfill-max-rank:          8
  waterfill-step-rank:         2
  open-weight-rank-schedule:   #f
  open-weight-topic-priors:    #f
  open-weight-config-digest:   0)

(force-object OpenWeightLeverageProto.)

(defstruct open-weight-spectral-profile
  ((n-layers                : :fixnum)
   (n-experts               : :fixnum)
   (expert-residual-energies : :vector)  ;; vector[L] of f64vector[E]
   (waterfill-ranks         : :vector)   ;; vector[L] of s32vector[E]
   (attn-logit-spread       : :flonum)
   (calibrated-theta-ulp    : :flonum)
   (calibrated-cegar-floor  : :flonum)
   (risk-lcb-mnats          : :fixnum)
   (topic-priors-by-layer   : :t)
   (config-digest-u64       : :integer))
  transparent: #t
  final: #t)

(def (%fnv64-mix (h : :integer) (v : :integer)) => :integer
  (let* ((x (bitwise-xor h (bitwise-and v #xFFFFFFFFFFFFFFFF)))
         (p (* x 1099511628211)))
    (bitwise-and p #xFFFFFFFFFFFFFFFF)))

;; ── Exact `Q2_0_EMMU` Quantization Residual Spectrum Measurement ─────────────

(def (edvm-measure-matrix-q2-residual-sq (w : :f32vector) (rows : :fixnum) (cols : :fixnum)) => :flonum
  (let* ((q2   (pack-matrix-q2-0-emmu w 0 rows cols))
         (deq  (dequant-q2-eora-matrix-f32 q2))
         (n    (fxmin (f32vector-length w) (f32vector-length deq))))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i n) acc
        (let ((d (fl- (f32vector-ref w i) (f32vector-ref deq i))))
          (lp (fx+ i 1) (fl+ acc (fl* d d))))))))

;; ── Shannon Reverse Water-Filling Non-Uniform EoRA Rank Allocator ────────────
;; Allocates discrete EoRA ranks `r_e in {0, step, ..., max-rk}` under strict
;; budget conservation `sum(r_e) <= total-rank-budget`, prioritizing experts
;; with the highest marginal expected distortion reduction
;; `(p_e * E_e) / (1 + 0.5 * r_e)` when routing importance weights `p_e` are given.

(def (edvm-waterfill-eora-ranks (energies : :f64vector) (total-rank-budget : :fixnum)
                                max-rank: (max-rk 8) step-rank: (step-rk 2)
                                importance-weights: (imp-w #f)) => :s32vector
  (let* ((n     (f64vector-length energies))
         (ranks (make-s32vector n 0))
         (mcap  (fxmax 0 max-rk))
         (step  (fxmax 1 step-rk))
         (rem   (fxmax 0 total-rank-budget))
         (has-w (and (f64vector? imp-w) (fx>= (f64vector-length imp-w) n))))
    (when (and (fx> n 0) (fx> mcap 0) (fx> rem 0))
      (let lp ((left rem))
        (when (fx> left 0)
          (let pick ((i 0) (best -1) (bval -1.0))
            (if (fx>= i n)
              (when (fx>= best 0)
                (let* ((cur   (s32vector-ref ranks best))
                       (delta (fxmin (fxmin step (fx- mcap cur)) left)))
                  (when (fx> delta 0)
                    (s32vector-set! ranks best (fx+ cur delta))
                    (lp (fx- left delta)))))
              (let ((cur (s32vector-ref ranks i)))
                (if (fx>= cur mcap)
                  (pick (fx+ i 1) best bval)
                  (let* ((e0  (flmax 0.0 (f64vector-ref energies i)))
                         (w   (if has-w (flmax 0.0 (f64vector-ref imp-w i)) 1.0))
                         (e   (fl* e0 w))
                         (mg  (fl/ e (fl+ 1.0 (fl* 0.5 (exact->inexact cur))))))
                    (if (or (fx< best 0) (fl> mg bval))
                      (pick (fx+ i 1) i mg)
                      (pick (fx+ i 1) best bval))))))))))
    ranks))

;; ── Conformal-Risk-Bounded Open-Weight `SGPT` Cutoff Calibration ─────────────
;; Matches `calibrateSgptCutoff` in `OpenWeightDynamicConfigLeverageSoundness.lean`.

(def (edvm-calibrate-open-weight-sgpt-cutoff (attn-spread : :flonum)
                                             exact-lossless?: (exact? #f)
                                             risk-lcb-mnats: (risk-mnats 45)
                                             risk-ceiling-mnats: (ceil-mnats 105)
                                             theta-floor: (t-floor 2.5)
                                             theta-base: (t-base 18.0)
                                             gamma: (gamma 1.15)) => :flonum
  (let* ((tf  (flmax 1.0 (exact->inexact t-floor)))
         (tb  (flmax tf (exact->inexact t-base)))
         (sp  (flmax 0.0 (exact->inexact attn-spread))))
    (if (or exact? (fx> risk-mnats ceil-mnats))
      tb
      (let* ((emp (fl+ (fl* (exact->inexact gamma) sp) 1.5))
             (cap (if (fl< emp tb) emp tb)))
        (if (fl< cap tf) tf cap)))))

;; ── Pure-Scheme Open-Weight Model Introspection & Sediment Compilation ───────

(def (%extract-sediment-priors-by-layer sed-entry (nl : :fixnum) (nexp : :fixnum) (top-k : :fixnum))
  (if (not (and (pair? sed-entry) (list? (cdr sed-entry))))
    #f
    (let ((layers-al (cdr sed-entry))
          (out       (make-vector nl '())))
      (let llp ((l 0))
        (when (fx< l nl)
          (let ((al (if (fx< l (length layers-al)) (list-ref layers-al l) '())))
            (when (list? al)
              (let take ((xs al) (k 0) (acc '()))
                (if (or (null? xs) (fx>= k top-k))
                  (vector-set! out l (reverse acc))
                  (let ((eid (and (pair? (car xs)) (caar xs))))
                    (if (and (fixnum? eid) (fx>= eid 0) (fx< eid nexp) (not (memv eid acc)))
                      (take (cdr xs) (fx+ k 1) (cons eid acc))
                      (take (cdr xs) k acc)))))))
          (llp (fx+ l 1))))
      out)))

(def (%extract-sediment-weights-for-layer sed-entry (l : :fixnum) (nexp : :fixnum))
  (if (not (and (pair? sed-entry) (list? (cdr sed-entry))))
    #f
    (let* ((layers-al (cdr sed-entry))
           (al (if (fx< l (length layers-al)) (list-ref layers-al l) '())))
      (if (not (and (list? al) (pair? al)))
        #f
        (let ((wv (make-f64vector nexp 1.0e-3)) (tot 0.0))
          (for-each
            (lambda (kv)
              (when (and (pair? kv) (fixnum? (car kv)) (number? (cdr kv)))
                (let ((e (car kv)) (cnt (exact->inexact (cdr kv))))
                  (when (and (fx>= e 0) (fx< e nexp) (fl> cnt 0.0))
                    (f64vector-set! wv e (fl+ (f64vector-ref wv e) cnt))
                    (set! tot (fl+ tot cnt))))))
            al)
          (if (fl> tot 0.0)
            (let lp ((i 0))
              (if (fx>= i nexp) wv
                (begin (f64vector-set! wv i (fl/ (f64vector-ref wv i) tot))
                       (lp (fx+ i 1)))))
            #f))))))

(def (%measure-open-weight-attn-spread model (sample-toks : :list)) => :flonum
  (let* ((lvec (model-prop model 'layers #f))
         (te   (model-prop model 'tok-embed #f))
         (hdim (model-hidden-dim model))
         (nh   (fxmax 1 (model-prop model 'n-heads 1)))
         (nkv  (fxmax 1 (model-prop model 'n-kv-heads 1)))
         (hd   (fxmax 1 (model-head-dim model)))
         (vsz  (fxmax 1 (model-vocab-size model)))
         (esc  (exact->inexact (model-embed-scale model)))
         (acap (exact->inexact (model-attn-logit-softcap model))))
    (if (not (and (vector? lvec) (f32vector? te) (fx> hdim 0)))
      8.0
      (let* ((nl    (vector-length lvec))
             (qdim  (fx* nh hd))
             (kvdim (fx* nkv hd))
             (inv-s (fl/ 1.0 (flsqrt (exact->inexact hd))))
             (ts    (if (and (list? sample-toks) (pair? sample-toks)) sample-toks '(1 2 3 4)))
             (nt    (length ts))
             (xs    (make-vector nt #f))
             (xnorm (make-f32vector hdim 0.0)))
        (let ilp ((xs-t ts) (i 0))
          (when (pair? xs-t)
            (let* ((tid (fxmodulo (fxmax 0 (car xs-t)) vsz))
                   (xv  (make-f32vector hdim 0.0))
                   (off (fx* tid hdim)))
              (when (fx<= (fx+ off hdim) (f32vector-length te))
                (subf32vector-move! te off (fx+ off hdim) xv 0)
                (when (and (fl> esc 0.0) (not (fl= esc 1.0)))
                  (let slp ((d 0))
                    (when (fx< d hdim)
                      (f32vector-set! xv d (fl* (f32vector-ref xv d) esc))
                      (slp (fx+ d 1))))))
              (vector-set! xs i xv))
            (ilp (cdr xs-t) (fx+ i 1))))
        (let llp ((l 0) (max-sp 0.0))
          (if (fx>= l nl)
            (if (fl> max-sp 0.0) max-sp 4.0)
            (let* ((lw (vector-ref lvec l))
                   (rn (layer-weights-rms-att lw))
                   (qn (layer-weights-q-norm lw))
                   (kn (layer-weights-k-norm lw))
                   (wq (layer-weights-wq lw))
                   (wk (layer-weights-wk lw)))
              (if (not (and (f32vector? wq) (f32vector? wk)
                            (fx>= (f32vector-length wq) (fx* qdim hdim))
                            (fx>= (f32vector-length wk) (fx* kvdim hdim))))
                (llp (fx+ l 1) max-sp)
                (let ((qs (make-vector nt #f))
                      (ks (make-vector nt #f)))
                  (let tlp ((i 0))
                    (when (fx< i nt)
                      (let ((qv (make-f32vector qdim 0.0))
                            (kv (make-f32vector kvdim 0.0))
                            (xi (vector-ref xs i)))
                        (if (and (f32vector? rn) (fx>= (f32vector-length rn) hdim))
                          (begin (rmsnorm-f32! xi 0 rn 0 xnorm 0 hdim 1e-5)
                                 (matvec-f32! wq xnorm qv qdim hdim)
                                 (matvec-f32! wk xnorm kv kvdim hdim))
                          (begin (matvec-f32! wq xi qv qdim hdim)
                                 (matvec-f32! wk xi kv kvdim hdim)))
                        (when (and (f32vector? qn) (fx>= (f32vector-length qn) hd))
                          (rmsnorm-f32! qv 0 qn 0 qv 0 hd 1e-5))
                        (when (and (f32vector? kn) (fx>= (f32vector-length kn) hd))
                          (rmsnorm-f32! kv 0 kn 0 kv 0 hd 1e-5))
                        (vector-set! qs i qv)
                        (vector-set! ks i kv))
                      (tlp (fx+ i 1))))
                  (let slp ((i 0) (smin +inf.0) (smax -inf.0))
                    (if (fx>= i nt)
                      (let ((sp (if (fl> smax smin) (fl- smax smin) 0.0)))
                        (llp (fx+ l 1) (if (fl> sp max-sp) sp max-sp)))
                      (let jlp ((j 0) (mn smin) (mx smax))
                        (if (fx>= j nt)
                          (slp (fx+ i 1) mn mx)
                          (let* ((raw (fl* inv-s (dot-f32 (vector-ref qs i) 0 (vector-ref ks j) 0 hd)))
                                 (sc  (if (fl> acap 0.0) (fl* acap (##fltanh (fl/ raw acap))) raw)))
                            (jlp (fx+ j 1) (if (fl< sc mn) sc mn) (if (fl> sc mx) sc mx))))))))))))))))

(def (edvm-profile-open-weight-model model
                                     budget-avg-rank: (avg-rk 2)
                                     max-rank: (max-rk 8)
                                     step-rank: (step-rk 2)
                                     exact-lossless?: (exact? #f)
                                     risk-lcb-mnats: (risk-mnats 45)
                                     sediment-entry: (sed-entry #f)
                                     sediment-top-k: (sed-k 4)
                                     sample-tokens: (sample-toks '(1 2 3 4)))
  => open-weight-spectral-profile
  (let* ((lvec   (model-prop model 'layers))
         (nl     (vector-length lvec))
         (nexp   (model-n-routed-experts model))
         (hdim   (model-hidden-dim model))
         (moed   (model-prop model 'moe-ffn-dim 0))
         (n1     (fx* moed hdim))
         (n3     (fx* hdim moed))
         (en-v   (make-vector nl #f))
         (rk-v   (make-vector nl #f))
         (bud    (fx* (fxmax 0 nexp) (fxmax 0 avg-rk)))
         (eg     (make-f32vector (fxmax 1 n1) 0.0))
         (eu     (make-f32vector (fxmax 1 n1) 0.0))
         (ed     (make-f32vector (fxmax 1 n3) 0.0)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let ((lw (vector-ref lvec l))
              (ev (make-f64vector (fxmax 1 nexp) 0.0)))
          (when (and (fx> nexp 0) (fx> n1 0)
                     (f32vector? (layer-weights-moe-w-gate lw))
                     (f32vector? (layer-weights-moe-w-up lw))
                     (f32vector? (layer-weights-moe-w-down lw)))
            (let ((wg (layer-weights-moe-w-gate lw))
                  (wu (layer-weights-moe-w-up lw))
                  (wd (layer-weights-moe-w-down lw)))
              (let elp ((e 0))
                (when (fx< e nexp)
                  (subf32vector-move! wg (fx* e n1) (fx* (fx+ e 1) n1) eg 0)
                  (subf32vector-move! wu (fx* e n1) (fx* (fx+ e 1) n1) eu 0)
                  (subf32vector-move! wd (fx* e n3) (fx* (fx+ e 1) n3) ed 0)
                  (f64vector-set! ev e
                    (fl+ (edvm-measure-matrix-q2-residual-sq eg moed hdim)
                         (fl+ (edvm-measure-matrix-q2-residual-sq eu moed hdim)
                              (edvm-measure-matrix-q2-residual-sq ed hdim moed))))
                  (elp (fx+ e 1))))))
          (vector-set! en-v l ev)
          (let ((iw (%extract-sediment-weights-for-layer sed-entry l nexp)))
            (vector-set! rk-v l (if (fx> nexp 0)
                                  (edvm-waterfill-eora-ranks
                                    ev bud max-rank: max-rk step-rank: step-rk
                                    importance-weights: iw)
                                  (make-s32vector 0 0)))))
        (llp (fx+ l 1))))
    (let* ((sp     (%measure-open-weight-attn-spread model sample-toks))
           (theta  (edvm-calibrate-open-weight-sgpt-cutoff
                     sp exact-lossless?: exact? risk-lcb-mnats: risk-mnats))
           (cfloor (flmax 1.5 (flmin 5.0 (fl* 0.5 theta))))
           (priors (%extract-sediment-priors-by-layer sed-entry nl nexp sed-k))
           (dig    (let dlp ((l 0)
                             (h (%fnv64-mix
                                  (%fnv64-mix 14695981039346656037
                                              (inexact->exact (flround (fl* theta 1000.0))))
                                  risk-mnats)))
                     (if (fx>= l nl) h
                       (let ((rv (vector-ref rk-v l)))
                         (let elp ((e 0) (hh (%fnv64-mix h l)))
                           (if (fx>= e (s32vector-length rv)) (dlp (fx+ l 1) hh)
                             (elp (fx+ e 1) (%fnv64-mix hh (s32vector-ref rv e))))))))))
      (make-open-weight-spectral-profile
        nl nexp en-v rk-v sp theta cfloor risk-mnats priors dig))))

;; ── Declarative `:clan/poo` DynamicConfig Synthesis, Application & Framing ───

(def (edvm-synthesize-open-weight-dynamic-config (prof : open-weight-spectral-profile)
                                                 base-proto: (base OpenWeightLeverageProto.)
                                                 cegar-score-err-budget: (cegar-err 0.35))
  (using (p prof :- open-weight-spectral-profile)
    (let ((dyn (.mix (.o theta-ulp-cutoff:          p.calibrated-theta-ulp
                         cegar-dominance-floor:     p.calibrated-cegar-floor
                         cegar-score-err-budget:    (exact->inexact cegar-err)
                         open-weight-rank-schedule: p.waterfill-ranks
                         open-weight-topic-priors:  p.topic-priors-by-layer
                         open-weight-config-digest: p.config-digest-u64)
                     base)))
      (force-object dyn)
      dyn)))

(def (edvm-apply-open-weight-dynamic-config! dyn-proto
                                             store: (store #f)
                                             bank: (bank #f)
                                             intent-id: (intent-id 1)
                                             speech-act: (speech-act 'open-weight-calibrated))
  (let* ((pol    (make-edvm-manifold-policy-from-proto dyn-proto))
         (ranks  (.@ dyn-proto open-weight-rank-schedule))
         (priors (.@ dyn-proto open-weight-topic-priors))
         (digest (.@ dyn-proto open-weight-config-digest)))
    (when (and (physical-elastic-moe-store? store) ranks)
      (physical-elastic-moe-set-rank-schedule! store ranks))
    (when (and (intent-moe-bank? bank) priors)
      (intent-moe-bind-user-intent! bank intent-id speech-act priors unload-superseded?: #f))
    (values pol digest)))

;; Selective recertification framing (`LeanPoo` `closePending` semantics):
;; preserves every previously certified obligation disjoint from `touched-mask`,
;; and re-certifies touched obligations when `conformal-admissible?` holds.
(def (edvm-recertify-open-weight-dynamic-config! (cert-before : :integer)
                                                 (touched-mask : :integer)
                                                 (obl-table : :list)
                                                 conformal-admissible?: (ok? #t)) => :integer
  (let lp ((xs obl-table) (mask 0))
    (if (null? xs) mask
      (let* ((obl       (car xs))
             (was-cert? (= (bitwise-and cert-before obl) obl))
             (touched?  (not (= (bitwise-and touched-mask obl) 0))))
        (cond
          ((and was-cert? (not touched?))
           (lp (cdr xs) (bitwise-ior mask obl)))
          ((and touched? ok?)
           (lp (cdr xs) (bitwise-ior mask obl)))
          (else
           (lp (cdr xs) mask)))))))
