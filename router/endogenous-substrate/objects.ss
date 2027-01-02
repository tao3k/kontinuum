;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/router/endogenous-substrate/objects
;;; Module:    Router.endogenous-substrate (Top-Level Substrate-Native Router Plane)
;;;
;;; Zero-Hardcoding Multilingual (CJK/EN) & Multimodal (`JEPA` Visual-Tile)
;;; Shallow Shared-Spine Probing, Model-Weight `W_router^(l) * h_bar` Endogenous
;;; Expert Discovery, and 256-Bit Centered Spectral Holographic Co-Activation
;;; Memory (< 400 LOC, zero C/FFI, zero raw mutexes).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/contracts/epistemic-federation-envelope EpistemicEnvelopeContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/cjk/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/ops/tensor-ops axpy-f32! rmsnorm-f32! matvec-f32! softmax-f32!)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/manifold-state
        "./types.ss")

(export
  (import: "./types.ss")
  EndogenousSubstrateRouterProto.
  default-endogenous-substrate-router-telemetry-sink
  endogenous-substrate-router-metrics
  reset-endogenous-substrate-router-metrics!
  endogenous-substrate-record-telemetry!
  create-endogenous-substrate-router
  router-compute-centered-spectral-sig256
  router-spectral-sig256-hamming
  router-spectral-neighborhood-match?
  router-age-expert-utility-x100
  router-probe-shallow-multimodal-hidden!
  router-infer-endogenous-experts
  router-record-deep-coactivation!
  router-recertify-endogenous-policy!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (EndogenousSubstrateRouterProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.
         EpistemicEnvelopeContractMixin.])
  feature-name:                   'router-endogenous-multilingual-multimodal-substrate
  implementation-name:            'shallow-spine-router-projection-and-256bit-spectral-hologram
  zero-ulp-exact?:                #t
  default-probe-layers:           1
  default-spectral-ring-cap:      32
  default-spectral-match-pct:     35
  default-d-base-healthy-floor:   64
  default-aging-half-life-gens:   64
  default-min-mutate-margin-bp:   1500
  default-probe-tau-tail-bps:     1500
  default-hologram-utility-boost: 140
  proof-full-mask:                #b11111
  proof-router-touch:             #b00001)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype EndogenousSubstrateRouterProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx>= (:- (.@ m default-probe-layers) :fixnum) 1)
           (fx>= (:- (.@ m default-spectral-ring-cap) :fixnum) 2)
           (fx>  (:- (.@ m default-spectral-match-pct) :fixnum) 0)
           (fx<  (:- (.@ m default-spectral-match-pct) :fixnum) 100)))
    (.defmethod (engine-capabilities (m (prototype EndogenousSubstrateRouterProto.)))
      (qualifier (policy-append))
      '(zero-hardcoding-endogenous-model-router-probing
        multilingual-cjk-and-visual-continuous-subspace-alignment
        centered-256bit-spectral-holographic-coactivation-recall
        neutral-mean-utility-aging-anti-calcification))))

(force-object EndogenousSubstrateRouterProto.)

(def +endo-sub-tel-slots+
  '((shallow-probes-executed . 0) (endogenous-projections . 1) (spectral-hologram-recalls . 2)
    (deep-coactivations-learned . 3) (cjk-clauses-observed . 4) (visual-tiles-fused . 5)
    (selective-policy-recerts . 6) (reserved . 7)))

(def default-endogenous-substrate-router-telemetry-sink
  (make-still-telemetry-sink
    8 '(rtr-shallow-probes rtr-endo-projections rtr-hologram-recalls rtr-deep-coactivations
        rtr-cjk-clauses rtr-visual-tiles rtr-selective-recerts rtr-reserved)))

(def (endogenous-substrate-record-telemetry! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-endogenous-substrate-router-telemetry-sink slot delta))
  (void))

(def (%endo-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-endogenous-substrate-router-telemetry-sink slot))) s))

(def (reset-endogenous-substrate-router-metrics!) => :void
  (telemetry-sink-reset! default-endogenous-substrate-router-telemetry-sink) (void))

(def (endogenous-substrate-router-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%endo-tel-ref (cdr kv)))) +endo-sub-tel-slots+))

(def (create-endogenous-substrate-router
       (bank : intent-moe-bank)
       seq-manifold:    (mf-opt #f)
       slab-store:      (store-opt #f)
       probe-layers:    (pl-opt #f)
       ring-cap:        (rcap-opt #f)
       match-ratio-pct: (mpct-opt #f)
       proto:           (proto EndogenousSubstrateRouterProto.))
  => endogenous-substrate-router
  (let* ((pl    (fxmax 1 (or pl-opt   (:- (.@ proto default-probe-layers) :fixnum))))
         (rcap  (fxmax 2 (or rcap-opt (:- (.@ proto default-spectral-ring-cap) :fixnum))))
         (mpct  (fxmax 1 (fxmin 99 (or mpct-opt (:- (.@ proto default-spectral-match-pct) :fixnum)))))
         (dflr  (fxmax 8 (:- (.@ proto default-d-base-healthy-floor) :fixnum)))
         (hl    (fxmax 1 (:- (.@ proto default-aging-half-life-gens) :fixnum)))
         (minm  (fxmax 1 (:- (.@ proto default-min-mutate-margin-bp) :fixnum)))
         (store (or store-opt (intent-moe-bank-physical-slab-store bank)))
         (rtr   (make-endogenous-substrate-router
                  proto bank store pl rcap mpct 128 dflr hl minm
                  0 (make-vector rcap #f) 0 0 (make-u64vector 4 0)
                  (make-hash-table-eq) 0 0 0 0)))
    (when (edvm-seq-manifold? mf-opt)
      (edvm-manifold-set-moe-residency-bank! mf-opt bank)
      (edvm-manifold-set-moe-coroute-observer!
        mf-opt
        (lambda (layer _pos chosen-eids . _rest)
          (router-record-deep-coactivation!
            rtr (endogenous-substrate-router-last-sig256 rtr) layer chosen-eids #f))))
    rtr))

(def (router-compute-centered-spectral-sig256 (h : :f32vector)) => :u64vector
  (let* ((n   (fxmax 1 (f32vector-length h)))
         (mu  (let lp ((i 0) (s 0.0))
                (if (fx>= i n) (fl/ s (exact->inexact n)) (lp (fx+ i 1) (fl+ s (f32vector-ref h i))))))
         (out (make-u64vector 4 0)))
    (let wlp ((w 0))
      (when (fx< w 4)
        (let blp ((b 0) (acc 0))
          (if (fx>= b 64)
            (u64vector-set! out w acc)
            (let* ((g  (fx+ (fx* w 64) b))
                   (i0 (fxmodulo (fx* g 5) n))
                   (i1 (fxmodulo (fx+ (fx* g 7) 1) n))
                   (i2 (fxmodulo (fx+ (fx* g 11) 2) n))
                   (i3 (fxmodulo (fx+ (fx* g 13) 3) n))
                   (v  (fl- (fl+ (fl- (f32vector-ref h i0) mu) (fl- (f32vector-ref h i2) mu))
                            (fl+ (fl- (f32vector-ref h i1) mu) (fl- (f32vector-ref h i3) mu)))))
              (blp (fx+ b 1) (if (fl>= v 0.0) (bitwise-ior acc (arithmetic-shift 1 b)) acc)))))
        (wlp (fx+ w 1))))
    out))

(def (router-spectral-sig256-hamming (a : :u64vector) (b : :u64vector)) => :fixnum
  (fx+ (fx+ (bit-count (bitwise-xor (u64vector-ref a 0) (u64vector-ref b 0)))
            (bit-count (bitwise-xor (u64vector-ref a 1) (u64vector-ref b 1))))
       (fx+ (bit-count (bitwise-xor (u64vector-ref a 2) (u64vector-ref b 2)))
            (bit-count (bitwise-xor (u64vector-ref a 3) (u64vector-ref b 3))))))

(def (router-spectral-neighborhood-match? (d-obs : :fixnum) (d-base : :fixnum) (ratio-pct : :fixnum)) => :boolean
  (and (fx> d-base 0) (fx>= d-obs 0) (fx> ratio-pct 0) (fx< ratio-pct 100)
       (<= (* 100 d-obs) (* ratio-pct d-base))))

(def (router-age-expert-utility-x100 (u-x100 : :fixnum) (elapsed : :fixnum) (half-life : :fixnum)) => :fixnum
  (let ((u (fxmax 50 (fxmin 200 u-x100))))
    (if (or (fx<= elapsed 0) (fx<= half-life 0) (fx= u 100))
      u
      (fx+ 100 (fxquotient (fx* (fx- u 100) half-life) (fx+ half-life elapsed))))))

(def (router-probe-shallow-multimodal-hidden!
       (rtr : endogenous-substrate-router)
       m (base-seq : emmu-seq) (base-pos : :fixnum) (utterance-tokens : :list)
       utterance-text:    (utt-text "")
       visual-tile-fvecs: (vis-tiles '()))
  (using (r rtr :- endogenous-substrate-router)
    (let* ((nl     (model-n-layers m))
           (pl     (fxmin nl (fxmax 1 r.probe-layers)))
           (hdim   (model-hidden-dim m))
           (acc-h  (make-f32vector hdim 0.0))
           (hbuf   (make-f32vector hdim 0.0))
           (pseq   (edvm-seq-fork-with-manifold base-seq))
           (flags  (if (and (string? utt-text) (fx> (string-length utt-text) 0))
                     (cjk-string-flags utt-text) 0))
           (cjk?   (not (fx= (fxand flags (fxior +CJK-FLAG-IDEOGRAPH+ +CJK-FLAG-SENTENCE-END+)) 0)))
           (n-toks 0) (n-vis 0))
      (try
        (let lp ((ts (if (null? utterance-tokens) '(1) utterance-tokens)) (off 0))
          (when (pair? ts)
            (forward-row-step! m pseq (fx+ base-pos off) (car ts) #f #f 0 pl #f hbuf)
            (axpy-f32! 1.0 hbuf 0 acc-h 0 hdim)
            (set! n-toks (fx+ n-toks 1))
            (lp (cdr ts) (fx+ off 1))))
        (for-each
          (lambda (vf)
            (when (and (f32vector? vf) (fx>= (f32vector-length vf) hdim))
              (axpy-f32! 1.0 vf 0 acc-h 0 hdim)
              (set! n-vis (fx+ n-vis 1))))
          vis-tiles)
        (let* ((inv  (fl/ 1.0 (exact->inexact (fxmax 1 (fx+ n-toks n-vis)))))
               (ones (make-f32vector hdim 1.0)))
          (let sl ((i 0))
            (when (fx< i hdim)
              (f32vector-set! acc-h i (fl* inv (f32vector-ref acc-h i)))
              (sl (fx+ i 1))))
          (rmsnorm-f32! acc-h 0 ones 0 acc-h 0 hdim 1e-5))
        (endogenous-substrate-record-telemetry! 0 1)
        (when cjk? (endogenous-substrate-record-telemetry! 4 1))
        (when (fx> n-vis 0) (endogenous-substrate-record-telemetry! 5 n-vis))
        (values acc-h cjk? n-vis)
        (finally
          (when (emmu-seq? pseq) (emmu-seq-release-all! pseq)))))))

(def (router-infer-endogenous-experts
       (rtr : endogenous-substrate-router) m (h-bar : :f32vector))
  (using (r rtr :- endogenous-substrate-router)
    (using (b r.moe-bank :- intent-moe-bank)
      (let* ((nl     (fxmin b.n-layers (model-n-layers m)))
             (hdim   (model-hidden-dim m))
             (nexp   (fxmin b.n-experts (model-n-routed-experts m)))
             (topk   (fxmax 1 (model-n-experts-per-tok m)))
             (sig?   (fx= (model-moe-routing-kind m) 1))
             (lvec   (model-prop m 'layers))
             (tau-b  (:- (.@ r.proto default-probe-tau-tail-bps) :fixnum))
             (sig256 (router-compute-centered-spectral-sig256 h-bar))
             (out-v  (make-vector b.n-layers '())))
        (let-values (((best-holo best-dist)
                      (let lp ((i 0) (bh #f) (bd 256))
                        (if (fx>= i r.holo-count)
                          (values bh bd)
                          (let* ((hent (:- (vector-ref r.holograms i) spectral-expert-hologram))
                                 (d    (router-spectral-sig256-hamming sig256 (spectral-expert-hologram-sig-u64 hent)))
                                 (aged (router-age-expert-utility-x100
                                         (spectral-expert-hologram-utility-x100 hent)
                                         (fxmax 0 (fx- r.generation (spectral-expert-hologram-last-gen hent)))
                                         r.aging-half-life)))
                            (if (and (fx> aged 100) (fx< d bd))
                              (lp (fx+ i 1) hent d)
                              (lp (fx+ i 1) bh bd)))))))
          (let ((hit? (and best-holo (router-spectral-neighborhood-match? best-dist r.d-base-ema r.match-ratio-pct))))
            (when (and (fx> r.holo-count 0) (not hit?))
              (set! r.d-base-ema (fxmax r.d-base-floor (fxquotient (fx+ (fx* 3 r.d-base-ema) best-dist) 4))))
            (when (and (fx> nexp 0) (fx= (f32vector-length h-bar) hdim))
              (let ((rlog (make-f32vector nexp 0.0)) (rscr (make-f32vector nexp 0.0)))
                (let llp ((l 0))
                  (when (fx< l nl)
                    (let* ((lw    (vector-ref lvec l))
                           (rbias (layer-weights-moe-router-bias lw))
                           (cap-k (fxmin (fxmax 1 (fx- b.cap-per-layer b.base-core-cap)) (fxmax 1 topk))))
                      (matvec-f32! (layer-weights-moe-router lw) h-bar rlog nexp hdim)
                      (if sig?
                        (let sl ((e 0))
                          (when (fx< e nexp)
                            (f32vector-set! rscr e (fl+ (forward-row-sigmoid-f64 (f32vector-ref rlog e))
                                                       (if rbias (f32vector-ref rbias e) 0.0)))
                            (sl (fx+ e 1))))
                        (softmax-f32! rlog 0 rscr 0 nexp))
                      (let* ((ranked
                               (let kl ((j 0) (pk '()))
                                 (if (fx>= j cap-k) (reverse pk)
                                   (let fb ((e b.base-core-cap) (bi -1) (bv -inf.0))
                                     (if (fx>= e nexp)
                                       (if (fx>= bi 0) (kl (fx+ j 1) (cons bi pk)) (reverse pk))
                                       (let ((sc (f32vector-ref rscr e)))
                                         (if (and (not (memv e pk)) (or (fx< bi 0) (fl> sc bv)))
                                           (fb (fx+ e 1) e sc) (fb (fx+ e 1) bi bv))))))))
                             (rsum (let sl ((es ranked) (s 0.0))
                                     (if (null? es) (if (fl> s 0.0) s 1.0)
                                       (sl (cdr es) (fl+ s (flmax 0.0 (f32vector-ref rscr (car es))))))))
                             (endo
                               (let ml ((es ranked) (cov 0) (acc '()))
                                 (if (or (null? es) (and (pair? acc) (fx>= cov (fx- 10000 tau-b))))
                                   (reverse acc)
                                   (let* ((e  (car es))
                                          (mb (inexact->exact (flround (fl* 10000.0 (fl/ (flmax 0.0 (f32vector-ref rscr e)) rsum))))))
                                     (ml (cdr es) (fx+ cov mb) (cons e acc))))))
                             (recalled (if (and hit? (fx< l (vector-length (spectral-expert-hologram-layer-experts best-holo))))
                                         (vector-ref (spectral-expert-hologram-layer-experts best-holo) l) '()))
                             (merged
                               (let ul ((xs recalled) (acc endo))
                                 (if (or (null? xs) (fx>= (length acc) (fxmax 1 (fx- b.cap-per-layer b.base-core-cap))))
                                   acc
                                   (let ((e (car xs)))
                                     (if (and (fx>= e b.base-core-cap) (fx< e nexp) (not (memv e acc)))
                                       (ul (cdr xs) (cons e acc)) (ul (cdr xs) acc)))))))
                        (vector-set! out-v l merged)))
                    (llp (fx+ l 1))))))
            (set! r.last-sig256 sig256)
            (endogenous-substrate-record-telemetry! 1 1)
            (when hit?
              (set! r.hologram-recalls (fx+ r.hologram-recalls 1))
              (endogenous-substrate-record-telemetry! 2 1))
            (values out-v sig256 hit? best-dist)))))))

(def (router-record-deep-coactivation!
       (rtr : endogenous-substrate-router) (sig256 : :u64vector)
       (layer : :fixnum) (chosen-eids : :list) (cjk? : :boolean := #f)) => :void
  (using (r rtr :- endogenous-substrate-router)
    (using (b r.moe-bank :- intent-moe-bank)
      (when (and (fx>= layer 0) (fx< layer b.n-layers))
        (let* ((dyn (let lp ((es chosen-eids) (acc '()))
                      (if (null? es) (reverse acc)
                        (lp (cdr es) (if (fx>= (car es) b.base-core-cap) (cons (car es) acc) acc)))))
               (boost (:- (.@ r.proto default-hologram-utility-boost) :fixnum)))
          (unless (null? dyn)
            (endogenous-substrate-record-telemetry! 3 1)
            (let find-slot ((i 0))
              (if (fx< i r.holo-count)
                (let ((ent (:- (vector-ref r.holograms i) spectral-expert-hologram)))
                  (if (fx<= (router-spectral-sig256-hamming sig256 (spectral-expert-hologram-sig-u64 ent)) 12)
                    (let* ((lv  (spectral-expert-hologram-layer-experts ent))
                           (cur (vector-ref lv layer))
                           (mrg (let ul ((xs dyn) (ac cur))
                                  (if (null? xs) ac (ul (cdr xs) (if (memv (car xs) ac) ac (cons (car xs) ac)))))))
                      (vector-set! lv layer mrg)
                      (set! (spectral-expert-hologram-utility-x100 ent)
                        (fxmin 200 (fxmax boost (fx+ (spectral-expert-hologram-utility-x100 ent) 10))))
                      (set! (spectral-expert-hologram-last-gen ent) r.generation))
                    (find-slot (fx+ i 1))))
                (let ((lv (make-vector b.n-layers '())) (idx r.holo-head))
                  (vector-set! lv layer dyn)
                  (vector-set! r.holograms idx (make-spectral-expert-hologram sig256 lv boost r.generation cjk?))
                  (set! r.holo-head (fxmodulo (fx+ idx 1) r.ring-cap))
                  (when (fx< r.holo-count r.ring-cap) (set! r.holo-count (fx+ r.holo-count 1)))))))))))
  (void))

(def (router-recertify-endogenous-policy!
       (obl-table-5 : :t) (new-match-pct : :fixnum)
       (proto EndogenousSubstrateRouterProto.))
  (let* ((full-m  (:- (.@ proto proof-full-mask) :fixnum))
         (touch-m (:- (.@ proto proof-router-touch) :fixnum))
         (pend-m  (formal-proof-kernel-pending-mask obl-table-5 touch-m))
         (valid?  (and (fx> new-match-pct 0) (fx< new-match-pct 100)))
         (cert    (formal-proof-kernel-close-pending-mask full-m full-m pend-m (if valid? pend-m 0)))
         (ok?     (and (fx= pend-m touch-m) (fx= cert full-m))))
    (when ok? (endogenous-substrate-record-telemetry! 6 1))
    (values ok? pend-m cert)))
