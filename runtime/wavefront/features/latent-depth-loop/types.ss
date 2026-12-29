;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and Yuanxu Feature contract for `(wavefront +latent-depth-loop)`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol))

(export
  LatentDepthLoopFeatureContract
  (struct-out latent-depth-loop-gpu-ctx)
  (struct-out latent-depth-loop-receipt))

(define-type LatentDepthLoopFeatureContract
  (.cc (Record latent-depth-loop: [Symbol])
       identity: 'wavefront/latent-depth-loop-feature))

(defstruct latent-depth-loop-gpu-ctx
  (prog
   (hidden-dim      : :fixnum)
   (tap-dim         : :fixnum)
   (max-steps       : :fixnum)
   (trained-adapter? : :boolean)
   (max-drift-ratio : :flonum)
   (cycle-eps-sq    : :flonum)
   (calm-floor-mbits : :fixnum)
   (pso-tap         : :fixnum)
   (pso-gate        : :fixnum)
   (pso-drift       : :fixnum)
   (pso-vq-hot      : :fixnum)
   (pso-vq-demon    : :fixnum)
   (b-tap-ring      : :fixnum)
   (b-metrics       : :fixnum)
   (b-bellman       : :fixnum)
   (b-verdict       : :fixnum)
   (b-indir         : :fixnum)
   (tape-u8         : :u8vector)
   (bellman-u32     : :u32vector)
   (metrics-f32     : :f32vector)
   (verdict-u32     : :u32vector)
   (indir-u32       : :u32vector)
   (rms-anchor      : :flonum)
   (step-idx        : :fixnum)
   (total-steps     : :fixnum)
   (mcone-bifurcs   : :fixnum)
   (dflash-exits    : :fixnum)
   (sphere-fallbacks : :fixnum)
   (closed?         : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#latent-depth-loop-gpu-ctx)

(defstruct latent-depth-loop-receipt
  ((steps-executed       : :fixnum)
   (final-verdict-code   : :fixnum)
   (final-verdict-sym    : :symbol)
   (bifurcate-to-mcone?  : :boolean)
   (coordinates-frozen?  : :boolean)
   (gdn-ro-mode          : :fixnum)
   (rms-anchor           : :flonum)
   (rms-cur              : :flonum)
   (d1-sq                : :flonum)
   (d2-sq                : :flonum)
   (d3-sq                : :flonum)
   (indir-continue       : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#latent-depth-loop-receipt)
