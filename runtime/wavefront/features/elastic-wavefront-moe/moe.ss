;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-authority Epistemic Elastic Wavefront MoE Engine
;;; (`runtime/wavefront/features/elastic-wavefront-moe/moe.ss`).

(import :std/sync/atomic :std/interface
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        "types.ss"
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/wavefront/features/expert-planner/planner
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/wavefront/features/wavefront-runtime/runtime)

(export
  (import: "types.ss")
  make-elastic-wavefront-moe-iface
  idwr-elastic-wavefront-admitted?
  EpistemicElasticWavefront.
  open-elastic-wavefront!
  close-elastic-wavefront!
  run-elastic-wavefront!
  f32vector-cosine-sim-milli)

(def (idwr-elastic-wavefront-admitted? anon-b copy-b peak-mtl-mb amort-x pruned-slots
                                       cos-milli layers max-ab nan-inf)
  (= 1 (c-kont-idwr-elastic-wavefront-admitted
         anon-b copy-b peak-mtl-mb amort-x pruned-slots cos-milli
         layers max-ab nan-inf)))

(.def (EpistemicElasticWavefront. self)
  engine-id:    'epistemic-elastic-wavefront
  role:         'scheme-foundation-elastic-layer-major-wavefront
  model-label:  ""
  total-layers: 0
  wave-tokens:  32
  max-top-k:    8
  sw-box:       #f)

(def (open-elastic-wavefront! p-pager p-label p-layers p-wave p-max-k)
  (let ((sw (open-spine-lda-wavefront! p-pager p-label p-layers p-wave p-max-k 0)))
    (.o (:: @ EpistemicElasticWavefront.)
      model-label:  p-label
      total-layers: p-layers
      wave-tokens:  p-wave
      max-top-k:    p-max-k
      sw-box:       (make-atomic-box sw))))

(def (close-elastic-wavefront! ew)
  (let ((sw (atomic-box-take! (.@ ew sw-box))))
    (when sw
      (close-spine-lda-wavefront! sw))))

(def (run-elastic-wavefront! ew eids-u32 wts-f32 k-max k-min tau-milli
                             (release-pages? #t) (out-act-f32 #f))
  (let* ((sw  (atomic-box-ref (.@ ew sw-box)))
         (_   (unless sw (error "EpistemicElasticWavefront already closed" (.@ ew model-label))))
         (res (scheme-run-wavefront-range!
                sw eids-u32 wts-f32
                k-max: k-max k-min: k-min tau-milli: tau-milli
                max-cold: +preplan-max-cold+
                align-mode: +align-none+
                release-cold?: release-pages?
                out-act-f32: out-act-f32))
         (get (lambda (k) (cdr (assq k res)))))
    `((model-label            . ,(.@ ew model-label))
      (layers-executed        . ,(get 'layers-executed))
      (wave-tokens            . ,(get 'wave-tokens))
      (peak-phys-mb           . ,(get 'peak-phys-mb))
      (peak-mtl-mb            . ,(get 'peak-mtl-mb))
      (post-phys-mb           . ,(get 'end-phys-mb))
      (anon-weight-slab-bytes . ,(get 'anon-weight-slab-bytes))
      (cpu-copy-bytes         . ,(get 'cpu-copy-bytes))
      (naive-expert-loads     . ,(get 'naive-expert-loads))
      (coalesced-unique-loads . ,(get 'total-unique-loads))
      (pruned-slots           . ,(get 'pruned-slots))
      (total-weight-bytes     . 0)
      (nan-inf                . ,(get 'nan-inf))
      (wall-ms                . ,(get 'wall-ms))
      (gpu-ms                 . ,(get 'gpu-ms))
      (wait-ms                . ,(get 'wait-ms))
      (l2-norm                . ,(get 'l2-norm))
      (tok-per-sec            . ,(get 'tok-per-sec))
      (load-amortization-x    . ,(get 'load-amortization-x)))))

(def (f32vector-cosine-sim-milli a b)
  (let ((n (min (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (dot 0.0) (na 0.0) (nb 0.0))
      (if (>= i n)
        (let ((den (* (sqrt na) (sqrt nb))))
          (if (<= den 1e-12)
            0
            (inexact->exact (round (* 1000.0 (max 0.0 (min 1.0 (/ dot den))))))))
        (let ((va (f32vector-ref a i))
              (vb (f32vector-ref b i)))
          (lp (+ i 1) (+ dot (* va vb)) (+ na (* va va)) (+ nb (* vb vb))))))))

(defstruct elastic-wavefront-moe-adapter () final: #t)

(defmethod {open-wavefront! elastic-wavefront-moe-adapter}
  (lambda (_self pager label layers wave max-k)
    (open-elastic-wavefront! pager label layers wave max-k)))

(defmethod {close-wavefront! elastic-wavefront-moe-adapter}
  (lambda (_self ew)
    (close-elastic-wavefront! ew)))

(defmethod {run-wavefront! elastic-wavefront-moe-adapter}
  (lambda (_self ew eids-u32 wts-f32 k-max k-min tau-milli release-pages? out-act-f32)
    (run-elastic-wavefront! ew eids-u32 wts-f32 k-max k-min tau-milli release-pages? out-act-f32)))

(defmethod {cosine-sim-milli elastic-wavefront-moe-adapter}
  (lambda (_self a b)
    (f32vector-cosine-sim-milli a b)))

(defmethod {contract-admitted? elastic-wavefront-moe-adapter}
  (lambda (_self anon-b copy-b peak-mtl-mb amort-x pruned-slots cos-milli layers max-ab nan-inf)
    (idwr-elastic-wavefront-admitted?
      anon-b copy-b peak-mtl-mb amort-x pruned-slots cos-milli layers max-ab nan-inf)))

(def (make-elastic-wavefront-moe-iface)
  (ElasticWavefrontMoeIface (make-elastic-wavefront-moe-adapter)))
