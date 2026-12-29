;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: 4D Epistemic Depth x Width Early-Exit Wavefront &
;;; Zero-Recompute Continuation Escalation (`server/http-plane/features/cluster-gateway/depth-width-wavefront.ss`,
;;; `REQ-IDWR-62`).

(import :std/sync/atomic (only-in :clan/poo/object .def .o .@ force-object)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime)

(export DepthWidthWavefrontController.
        depth-width-controller-params-valid?
        depth-width-early-exit-allowed?
        depth-width-tail-resume-valid?
        depth-width-io-status-ok?
        make-depth-width-controller
        run-depth-gated-wavefront!
        run-depth-gated-from-embd!
        escalate-zero-recompute-tail!
        f32vector-rel-ppm
        idwr-depth-width-admitted?)

(.def (DepthWidthWavefrontController. self)
  engine-id:             'depth-width-wavefront-controller
  role:                  'four-dimensional-epistemic-wavefront
  spine-wavefront:       #f
  total-layers:          0
  min-exit-layer:        24
  exit-conf-threshold:   850)

;; Eagerly materialize POO prototype at module load for tear-free multicore reads.
(force-object DepthWidthWavefrontController.)

(def (depth-width-controller-params-valid? p-layers p-min-exit p-conf-thresh) => :boolean
  (and (fixnum? p-layers)
       (fixnum? p-min-exit)
       (fixnum? p-conf-thresh)
       (fx> p-layers 0)
       (fx>= p-min-exit 0)
       (fx<= p-min-exit p-layers)
       (fx>= p-conf-thresh 0)
       (fx<= p-conf-thresh 1000)))

(def (depth-width-early-exit-allowed? conf-milli thresh-milli) => :boolean
  (and (fixnum? conf-milli)
       (fixnum? thresh-milli)
       (fx>= conf-milli 0)
       (fx<= conf-milli 1000)
       (fx>= thresh-milli 0)
       (fx<= thresh-milli 1000)
       (fx>= conf-milli thresh-milli)))

(def (depth-width-tail-resume-valid? exit-l tot-l par) => :boolean
  (and (fixnum? exit-l)
       (fixnum? tot-l)
       (fixnum? par)
       (fx> tot-l 0)
       (fx>= exit-l 0)
       (fx<= exit-l tot-l)
       (or (fx= par 0) (fx= par 1))))

(def (depth-width-io-status-ok? rc) => :boolean
  (and (fixnum? rc) (fx= rc 1)))

(def (make-depth-width-controller sw p-layers p-min-exit (p-conf-thresh 850))
  (unless (depth-width-controller-params-valid? p-layers p-min-exit p-conf-thresh)
    (error "make-depth-width-controller: invalid depth/exit/threshold parameters"
           p-layers p-min-exit p-conf-thresh))
  (let ((ctrl (.o (:: @ DepthWidthWavefrontController.)
                  spine-wavefront:     sw
                  total-layers:        p-layers
                  min-exit-layer:      p-min-exit
                  exit-conf-threshold: p-conf-thresh)))
    (force-object ctrl)
    ctrl))

;; REQ-IDWR-105: 100% AOT Scheme Depth-Gated Early-Exit & Continuation Tail Escalation!
(def (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                  start-l end-l min-exit conf-milli thresh-milli init-act? in-parity
                  release-cold? out-act-f32)
  (scheme-run-wavefront-range!
    (.@ ctrl spine-wavefront) eids-u32 wts-f32
    k-max: k-max k-min: k-min tau-milli: tau-milli max-cold: max-cold
    align-mode: align-mode
    start-layer: start-l end-layer: end-l min-exit-layer: min-exit
    allow-exit?: (depth-width-early-exit-allowed? conf-milli thresh-milli)
    init-act?: init-act? in-parity: in-parity
    release-cold?: release-cold? out-act-f32: out-act-f32))

(def (run-depth-gated-wavefront! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold
                                 align-mode openjev-conf-milli
                                 (release-cold? #t) (out-act-f32 #f))
  (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
               0 (.@ ctrl total-layers) (.@ ctrl min-exit-layer)
               openjev-conf-milli (.@ ctrl exit-conf-threshold)
               #t 0 release-cold? out-act-f32))

(def (%wavefront-upload-act! hw-handle active-tokens act-f32)
  (let ((n  (f32vector-length act-f32))
        (f1 (make-f64vector 1 0.0))
        (u3 (make-u64vector 3 0)))
    (unless (depth-width-io-status-ok?
              (slda-hw-act-io! hw-handle 1 active-tokens 0 act-f32 n f1 u3))
      (error "wavefront-upload-act! failed" active-tokens n))
    #t))

(def (run-depth-gated-from-embd! ctrl emb-f32 eids-u32 wts-f32 k-max k-min tau-milli max-cold
                                 align-mode openjev-conf-milli
                                 (release-cold? #t) (out-act-f32 #f))
  (let* ((sw (.@ ctrl spine-wavefront))
         (h  (atomic-box-ref (.@ sw handle-box))))
    (%wavefront-upload-act! h (.@ sw wave) emb-f32)
    (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                 0 (.@ ctrl total-layers) (.@ ctrl min-exit-layer)
                 openjev-conf-milli (.@ ctrl exit-conf-threshold)
                 #f 0 release-cold? out-act-f32)))

;; Zero-Recompute Delimited-Continuation Tail Escalation:
;;   Resumes ONLY `[exit-layer .. total-layers-1]` directly on the live GPU activation
;;   buffer left by an early-exited draft (`init-act? = #f`), guaranteeing `0` prefix
;;   recomputation and `0 ppm` bit-for-bit parity vs full-depth execution!
(def (escalate-zero-recompute-tail! ctrl draft-res eids-u32 wts-f32 k-max k-min
                                    tau-milli max-cold align-mode
                                    (release-cold? #t) (out-act-f32 #f))
  (unless (list? draft-res)
    (error "escalate-zero-recompute-tail!: malformed draft result" draft-res))
  (let* ((exit-p (assq 'final-layer-idx draft-res))
         (par-p  (assq 'final-parity draft-res))
         (exit-l (and (pair? exit-p) (cdr exit-p)))
         (par    (and (pair? par-p) (cdr par-p)))
         (tot-l  (.@ ctrl total-layers)))
    (unless (depth-width-tail-resume-valid? exit-l tot-l par)
      (error "escalate-zero-recompute-tail!: invalid continuation resume state"
             exit-l tot-l par))
    (%run-range! ctrl eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode
                 exit-l tot-l tot-l 0 1000 #f par release-cold? out-act-f32)))

;; Unboxed flonum relative L2 parity in parts-per-million with fail-closed length
;; and finite-value guards (rejecting NaN/Inf and silent length truncation).
(def (f32vector-rel-ppm (ref-v : :f32vector) (cand-v : :f32vector)) => :fixnum
  (let ((n-ref  (f32vector-length ref-v))
        (n-cand (f32vector-length cand-v)))
    (unless (fx= n-ref n-cand)
      (error "f32vector-rel-ppm: vector length mismatch" n-ref n-cand))
    (fx+ 0
      (let lp ((i 0) (num 0.0) (den 0.0))
        (if (fx= i n-ref)
          (if (fl<= den 1e-12)
            0
            (inexact->exact (flround (fl* 1e6 (fl/ (flsqrt num) (flsqrt den))))))
          (let ((a (f32vector-ref ref-v i))
                (b (f32vector-ref cand-v i)))
            (unless (and (flfinite? a) (flfinite? b))
              (error "f32vector-rel-ppm: non-finite activation element" i a b))
            (let ((d (fl- a b)))
              (lp (fx+ i 1) (fl+ num (fl* d d)) (fl+ den (fl* a a))))))))))

(def (idwr-depth-width-admitted? anon-bytes copy-bytes peak-mtl-mb ee-skipped
                                 ee-faster resume-prefix-recomp resume-parity-ppm
                                 hard-full-ok max-ab nan-inf) => :boolean
  (depth-width-io-status-ok?
    (c-kont-idwr-depth-width-admitted
      anon-bytes copy-bytes peak-mtl-mb ee-skipped ee-faster
      resume-prefix-recomp resume-parity-ppm hard-full-ok max-ab nan-inf)))
