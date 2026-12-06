;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Epistemic Elastic Wavefront Metal 3 AMX MoE Engine
;;; (`server/idwr-mesh/elastic-wavefront-moe.ss`, `REQ-IDWR-59`).
;;;   Gerbil-POO interface around `csrc/core/idwr_elastic_wavefront_moe.c`
;;;   fusing 3 paradigm-breaking techniques simultaneously:
;;;     1. Zero-Copy Direct-From-GGUF Strata (`0 B` `MAP_ANON`, `0 B` `pread`, `0 B` copy)
;;;     2. Epistemic Cumulative-Mass Elastic Top-K Pruning (`tau_milli ∈ [500, 1000]`)
;;;     3. Layer-Major Multi-Branch / Speculative Wavefront Expert-Union Coalescing
;;;        (`B_wave = 1..64`) + E-Core Async Double-Buffered Banks (`mtlAlloc <= 64 MiB`).

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/actor-protocol/idwr-engine-mesh)

(export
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

(.def (EpistemicElasticWavefront. self [EpistemicEngine.])
  engine-id:    'epistemic-elastic-wavefront
  role:         'zerocopy-elastic-layer-major-wavefront
  model-label:  ""
  total-layers: 0
  wave-tokens:  32
  max-top-k:    8
  handle-box:   #f)

(def (open-elastic-wavefront! p-pager p-label p-layers p-wave p-max-k)
  (let ((h (c-kont-idwr-elastic-wavefront-open p-pager p-layers p-wave p-max-k)))
    (unless h
      (error "kont_idwr_elastic_wavefront_open failed" p-label p-wave p-max-k))
    (.o (:: @ EpistemicElasticWavefront.)
      model-label:  p-label
      total-layers: p-layers
      wave-tokens:  p-wave
      max-top-k:    p-max-k
      handle-box:   (box h))))

(def (close-elastic-wavefront! ew)
  (let ((h (unbox (.@ ew handle-box))))
    (when h
      (c-kont-idwr-elastic-wavefront-close h)
      (set-box! (.@ ew handle-box) #f))))

(def (run-elastic-wavefront! ew eids-u32 wts-f32 k-max k-min tau-milli
                             (release-pages? #t) (out-act-f32 #f))
  (let* ((h   (unbox (.@ ew handle-box)))
         (_   (unless h (error "EpistemicElasticWavefront already closed" (.@ ew model-label))))
         (f6  (make-f64vector 6 0.0))
         (u12 (make-u64vector 12 0))
         (abuf (or out-act-f32 (make-f32vector 1 0.0)))
         (acap (if out-act-f32 (f32vector-length out-act-f32) 0))
         (ok  (c-kont-idwr-elastic-wavefront-run
                h eids-u32 wts-f32 k-max k-min tau-milli
                (if release-pages? 1 0) abuf acap f6 u12)))
    (unless (= ok 1)
      (error "kont_idwr_elastic_wavefront_run failed" (.@ ew model-label) tau-milli))
    `((model-label            . ,(.@ ew model-label))
      (layers-executed        . ,(u64vector-ref u12 0))
      (wave-tokens            . ,(u64vector-ref u12 1))
      (peak-phys-mb           . ,(u64vector-ref u12 2))
      (peak-mtl-mb            . ,(u64vector-ref u12 3))
      (post-phys-mb           . ,(u64vector-ref u12 11))
      (anon-weight-slab-bytes . ,(u64vector-ref u12 4))
      (cpu-copy-bytes         . ,(u64vector-ref u12 5))
      (naive-expert-loads     . ,(u64vector-ref u12 6))
      (coalesced-unique-loads . ,(u64vector-ref u12 7))
      (pruned-slots           . ,(u64vector-ref u12 8))
      (total-weight-bytes     . ,(u64vector-ref u12 9))
      (nan-inf                . ,(u64vector-ref u12 10))
      (wall-ms                . ,(f64vector-ref f6 0))
      (gpu-ms                 . ,(f64vector-ref f6 1))
      (wait-ms                . ,(f64vector-ref f6 2))
      (l2-norm                . ,(f64vector-ref f6 3))
      (tok-per-sec            . ,(f64vector-ref f6 4))
      (load-amortization-x    . ,(f64vector-ref f6 5)))))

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
