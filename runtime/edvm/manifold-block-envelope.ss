;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/manifold-block-envelope
;;; Feature:   EDVM Manifold Policy Envelope, 128B `still` Telemetry & Outward SGPT/MSB Block Indexer
;;;
;;; Extracted from `manifold-state.ss` to preserve strict `< 400 LOC` single-responsibility
;;; modularity (`EdvmManifoldPolicyProto.`, `edvm-manifold-policy`, `sgpt-head-block-env`,
;;; outward `[K_min, K_max]` + 4-bit symmetric MSB quantization indexer, and zero-counter telemetry).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/rate-distortion
                 RateDistortionContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 dot-f32/cell! rope-neox-f32! rope-neox-multi-head-f32!)
        :tao3k/kontinuum/std/telemetry/objects)

(export EdvmManifoldPolicyProto.
        (struct-out edvm-manifold-policy)
        (struct-out sgpt-head-block-env)
        make-edvm-manifold-policy-from-proto
        %clone-sgpt-head-block-env
        default-edvm-manifold-telemetry-sink
        %edvm-tel!
        reset-edvm-manifold-telemetry!
        edvm-manifold-global-metrics
        %edvm-vec-l2-norm
        edvm-sgpt-dual-upper-dot/cell!
        edvm-encode-head-block-env!)

(declare (block) (standard-bindings) (extended-bindings))

;; ── Declarative `DynamicConfig` POO Policy Envelope (Shannon Contract Mixin) ─

(.def (EdvmManifoldPolicyProto. self [RateDistortionContractMixin. ThermodynamicContinuumMixin.])
  feature-name:           'edvm-sequence-manifold-policy
  implementation-name:    'shannon-contract-edvm-sequence-manifold
  zero-ulp-exact?:        #t
  sink-blocks:            2
  local-blocks:           2
  theta-ulp-cutoff:       18.0
  cegar-enabled?:         #t
  cegar-score-err-budget: 0.0
  cegar-margin-factor:    2.25
  cegar-dominance-floor:  5.0
  outward-rel-pad:        1.0e-5
  outward-abs-pad:        1.0e-6
  canonical-pre-rope?:    #t
  require-proof-gate?:    #t
  proof-full-mask:        #b1111
  proof-dred-touch:       #b0001)

(force-object EdvmManifoldPolicyProto.)

(defstruct edvm-manifold-policy
  ((sink-blocks            : :fixnum)
   (local-blocks           : :fixnum)
   (theta-ulp-cutoff       : :flonum)
   (cegar-enabled?         : :boolean)
   (cegar-score-err-budget : :flonum)
   (cegar-margin-factor    : :flonum)
   (cegar-dominance-floor  : :flonum)
   (outward-rel-pad        : :flonum)
   (outward-abs-pad        : :flonum)
   (canonical-pre-rope?    : :boolean)
   (require-proof-gate?    : :boolean)
   (proof-full-mask        : :integer)
   (proof-dred-touch       : :integer))
  transparent: #t
  final: #t)

(def (make-edvm-manifold-policy-from-proto (proto EdvmManifoldPolicyProto.)) => edvm-manifold-policy
  (make-edvm-manifold-policy
    (fxmax 1 (.@ proto sink-blocks)) (fxmax 1 (.@ proto local-blocks))
    (exact->inexact (.@ proto theta-ulp-cutoff)) (and (.@ proto cegar-enabled?) #t)
    (exact->inexact (.@ proto cegar-score-err-budget)) (exact->inexact (.@ proto cegar-margin-factor))
    (exact->inexact (.@ proto cegar-dominance-floor))
    (exact->inexact (.@ proto outward-rel-pad)) (exact->inexact (.@ proto outward-abs-pad))
    (and (.@ proto canonical-pre-rope?) #t) (and (.@ proto require-proof-gate?) #t)
    (.@ proto proof-full-mask) (.@ proto proof-dred-touch)))

;; ── Lock-Free 128B `still` Telemetry Sink (Zero-Counter Invariants) ──────────

(def default-edvm-manifold-telemetry-sink
  (make-still-telemetry-sink
    16 '(edvm-sgpt-blocks-skipped edvm-sgpt-page-faults edvm-cegar-msb-certified
         edvm-cegar-lsb-escalations edvm-dred-excised-tokens edvm-dred-zombie-mounts
         edvm-zone0-anchor-evictions edvm-proof-admissions edvm-dense-kv-bytes edvm-actual-kv-bytes)))

(def (%edvm-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (fx> delta 0) (telemetry-sink-record-slot! default-edvm-manifold-telemetry-sink slot delta)) (void))

(def (%edvm-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-edvm-manifold-telemetry-sink slot))) s))

(def (reset-edvm-manifold-telemetry!) => :void
  (telemetry-sink-reset! default-edvm-manifold-telemetry-sink) (void))

(def (edvm-manifold-global-metrics) => :list
  (list (cons 'sgpt-blocks-skipped (%edvm-tel-ref 0)) (cons 'sgpt-page-faults (%edvm-tel-ref 1))
        (cons 'cegar-msb-certified (%edvm-tel-ref 2)) (cons 'cegar-lsb-escalations (%edvm-tel-ref 3))
        (cons 'dred-excised-tokens (%edvm-tel-ref 4)) (cons 'dred-zombie-mounts (%edvm-tel-ref 5))
        (cons 'zone0-anchor-evictions (%edvm-tel-ref 6)) (cons 'proof-admissions (%edvm-tel-ref 7))
        (cons 'dense-kv-bytes (%edvm-tel-ref 8)) (cons 'actual-kv-bytes (%edvm-tel-ref 9))))

;; ── Typed `SGPT + 4-Bit MSB` Block Envelope & Quantization Indexer ───────────

(defstruct sgpt-head-block-env
  ((populated-mask : :fixnum)
   (k-min          : :f32vector)
   (k-max          : :f32vector)
   (k-center       : :f32vector)
   (k-radius       : :flonum)
   (max-k-norm     : :flonum)
   (msb-k-q4       : :s8vector)
   (msb-k-scales   : :f32vector)
   (lsb-k-err-l2   : :f32vector)
   (msb-v-q4       : :s8vector)
   (msb-v-scales   : :f32vector))
  transparent: #t
  final: #t)

(def (%clone-sgpt-head-block-env (e : sgpt-head-block-env)) => sgpt-head-block-env
  (using (env e :- sgpt-head-block-env)
    (make-sgpt-head-block-env
      env.populated-mask (f32vector-copy env.k-min) (f32vector-copy env.k-max)
      (f32vector-copy env.k-center) env.k-radius
      env.max-k-norm (s8vector-copy env.msb-k-q4) (f32vector-copy env.msb-k-scales)
      (f32vector-copy env.lsb-k-err-l2) (s8vector-copy env.msb-v-q4) (f32vector-copy env.msb-v-scales))))

;; Dual-bound SGPT upper bound: `min(U_box(q), U_ball(q))` with outward FP32 safety pad.
;; Expects `acc-cell[2]` to hold `||q||_2` and writes the sound upper bound into `acc-cell[0]`.
(def (edvm-sgpt-dual-upper-dot/cell! (q : :f32vector) (qoff : :fixnum)
                                     (env : sgpt-head-block-env) (hd : :fixnum)
                                     (acc-cell : :f64vector)) => :void
  (declare (not safe))
  (using (e env :- sgpt-head-block-env)
    (if (##fx= e.populated-mask 0)
      (##f64vector-set! acc-cell 0 +inf.0)
      (let ((kmin e.k-min) (kmax e.k-max) (kctr e.k-center))
        (##f64vector-set! acc-cell 0 0.0)
        (##f64vector-set! acc-cell 6 0.0)
        (let lp ((d 0))
          (when (##fx< d hd)
            (let* ((qd (##f32vector-ref q (##fx+ qoff d)))
                   (p1 (##fl* qd (##f32vector-ref kmin d)))
                   (p2 (##fl* qd (##f32vector-ref kmax d))))
              (##f64vector-set! acc-cell 0 (##fl+ (##f64vector-ref acc-cell 0) (if (##fl>= p1 p2) p1 p2)))
              (##f64vector-set! acc-cell 6 (##fl+ (##f64vector-ref acc-cell 6) (##fl* qd (##f32vector-ref kctr d)))))
            (lp (##fx+ d 1))))
        (let* ((qn    (##f64vector-ref acc-cell 2))
               (ubox  (##f64vector-ref acc-cell 0))
               (uball (##fl+ (##f64vector-ref acc-cell 6) (##fl* qn e.k-radius)))
               (udual (if (##fl< uball ubox) uball ubox)))
          (##f64vector-set! acc-cell 0
            (##fl+ udual (##fl* 1.0e-4 (##fl* qn (##fl+ e.max-k-norm e.k-radius)))))))))
  (void))

(def (%edvm-vec-l2-norm (v : :f32vector) (off : :fixnum) (n : :fixnum)) => :flonum
  (flsqrt (flmax 0.0 (dot-f32 v off v off n))))

(def (%quantize-q4-into/cell! (src : :f32vector) (soff : :fixnum)
                              (dst-q4 : :s8vector) (doff : :fixnum) (hd : :fixnum)
                              (cell : :f64vector)) => :void
  (declare (not safe))
  (##f64vector-set! cell 6 0.0) ;; amax -> scale
  (let lp-max ((d 0))
    (when (##fx< d hd)
      (let ((av (##flabs (##f32vector-ref src (##fx+ soff d)))))
        (when (##fl> av (##f64vector-ref cell 6))
          (##f64vector-set! cell 6 av)))
      (lp-max (##fx+ d 1))))
  (let ((amax (##f64vector-ref cell 6)))
    (##f64vector-set! cell 6 (if (##fl> amax 1.0e-12) (##fl/ amax 7.0) 0.0))
    (##f64vector-set! cell 7 0.0) ;; err-sq -> err-l2
    (let ((sc (##f64vector-ref cell 6)))
      (let lp-q ((i 0))
        (when (##fx< i hd)
          (let* ((v  (##f32vector-ref src (##fx+ soff i)))
                 (qi (if (##fl> sc 0.0)
                       (let ((q0 (##flonum->fixnum (##flround (##fl/ v sc)))))
                         (if (##fx> q0 7) 7 (if (##fx< q0 -7) -7 q0)))
                       0))
                 (df (##fl- v (##fl* (##fixnum->flonum qi) sc))))
            (##s8vector-set! dst-q4 (##fx+ doff i) qi)
            (##f64vector-set! cell 7 (##fl+ (##f64vector-ref cell 7) (##fl* df df))))
          (lp-q (##fx+ i 1))))
      (##f64vector-set! cell 7 (##flsqrt (##f64vector-ref cell 7)))))
  (void))

(def (edvm-encode-head-block-env! (layer-envs : :vector) (pol : edvm-manifold-policy)
                                  (lslot : :fixnum) (bi : :fixnum) (si : :fixnum)
                                  (tpb : :fixnum) (nkv : :fixnum) (hd : :fixnum)
                                  (k-canon : :f32vector) (v-vec : :f32vector)
                                  (p-ingest : :fixnum) (rtheta : :flonum)
                                  (opt-k-rot #f) (opt-acc-cell #f))
  => :void
  (using (p pol :- edvm-manifold-policy)
    (let* ((ht    (vector-ref layer-envs lslot))
           (kvdim (##fx* nkv hd))
           (cell  (if (and (f64vector? opt-acc-cell) (##fx>= (##f64vector-length opt-acc-cell) 8))
                    opt-acc-cell (make-f64vector 8 0.0)))
           (k-rot (if p.canonical-pre-rope?
                    (let ((kr (if (and (f32vector? opt-k-rot)
                                       (##fx>= (##f32vector-length opt-k-rot) kvdim))
                                (begin
                                  (##subu8vector-move! k-canon 0 (##fxarithmetic-shift-left kvdim 2) opt-k-rot 0)
                                  opt-k-rot)
                                (f32vector-copy k-canon))))
                      (rope-neox-multi-head-f32! kr 0 nkv hd p-ingest rtheta)
                      kr)
                    k-canon))
           (sbit  (fxarithmetic-shift-left 1 si)))
      (let klp ((h 0))
        (when (fx< h nkv)
          (let* ((off (fx* h hd))
                 (key (fx+ (fx* bi nkv) h))
                 (env (or (hash-ref ht key #f)
                          (let ((ne (make-sgpt-head-block-env
                                      0 (make-f32vector hd +inf.0) (make-f32vector hd -inf.0)
                                      (make-f32vector hd 0.0) 0.0 0.0
                                      (make-s8vector (fx* tpb hd) 0) (make-f32vector tpb 0.0)
                                      (make-f32vector tpb 0.0) (make-s8vector (fx* tpb hd) 0)
                                      (make-f32vector tpb 0.0))))
                            (hash-put! ht key ne) ne))))
            (using (e env :- sgpt-head-block-env)
              (let ((was-empty? (##fx= e.populated-mask 0)))
                (set! e.populated-mask (fxior e.populated-mask sbit))
                (dot-f32/cell! k-canon off k-canon off hd cell)
                (let* ((kn0 (##flsqrt (if (##fl> (##f64vector-ref cell 0) 0.0) (##f64vector-ref cell 0) 0.0)))
                       (kn  (##fl+ (##fl* kn0 (##fl+ 1.0 p.outward-rel-pad)) p.outward-abs-pad)))
                  (when (##fl> kn e.max-k-norm) (set! e.max-k-norm kn))
                  (if was-empty?
                    (begin
                      (let clp ((d 0))
                        (when (##fx< d hd)
                          (##f32vector-set! e.k-center d (##f32vector-ref k-rot (##fx+ off d)))
                          (clp (##fx+ d 1))))
                      (set! e.k-radius (##fl+ (##fl* kn0 p.outward-rel-pad) p.outward-abs-pad)))
                    (begin
                      (##f64vector-set! cell 6 0.0)
                      (let distlp ((d 0))
                        (when (##fx< d hd)
                          (let ((df (##fl- (##f32vector-ref k-rot (##fx+ off d)) (##f32vector-ref e.k-center d))))
                            (##f64vector-set! cell 6 (##fl+ (##f64vector-ref cell 6) (##fl* df df))))
                          (distlp (##fx+ d 1))))
                      (let ((dist (##flsqrt (##f64vector-ref cell 6))))
                        (when (##fl> dist e.k-radius)
                          (let* ((new-r (##fl* 0.5 (##fl+ e.k-radius dist)))
                                 (step  (if (##fl> dist 1.0e-12) (##fl/ (##fl- dist e.k-radius) (##fl* 2.0 dist)) 0.0)))
                            (let shlp ((d 0))
                              (when (##fx< d hd)
                                (let ((c (##f32vector-ref e.k-center d)))
                                  (##f32vector-set! e.k-center d
                                    (##fl+ c (##fl* step (##fl- (##f32vector-ref k-rot (##fx+ off d)) c)))))
                                (shlp (##fx+ d 1))))
                            (set! e.k-radius
                              (##fl+ new-r (##fl+ (##fl* p.outward-rel-pad (##fl+ new-r e.max-k-norm))
                                                  p.outward-abs-pad))))))))))
              (let dlp ((d 0))
                (when (##fx< d hd)
                  (let* ((kv  (##f32vector-ref k-rot (##fx+ off d)))
                         (pad (##fl+ (##fl* (##flabs kv) p.outward-rel-pad) p.outward-abs-pad))
                         (lo  (##fl- kv pad)) (hi  (##fl+ kv pad)))
                    (when (##fl< lo (##f32vector-ref e.k-min d)) (##f32vector-set! e.k-min d lo))
                    (when (##fl> hi (##f32vector-ref e.k-max d)) (##f32vector-set! e.k-max d hi)))
                  (dlp (##fx+ d 1))))
              (let ((qoff (##fx* si hd)))
                (%quantize-q4-into/cell! k-rot off e.msb-k-q4 qoff hd cell)
                (##f32vector-set! e.msb-k-scales si (##f64vector-ref cell 6))
                (##f32vector-set! e.lsb-k-err-l2 si
                                  (##fl+ (##fl* (##f64vector-ref cell 7) (##fl+ 1.0 p.outward-rel-pad))
                                         p.outward-abs-pad))
                (%quantize-q4-into/cell! v-vec off e.msb-v-q4 qoff hd cell)
                (##f32vector-set! e.msb-v-scales si (##f64vector-ref cell 6)))))
          (klp (fx+ h 1))))))
  (void))
