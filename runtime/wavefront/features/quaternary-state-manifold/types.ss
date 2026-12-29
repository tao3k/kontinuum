;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/types
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Data types & POO prototype
;;;            for live GPU Quaternary State Manifold `Σ_c^(4)`, `SGPT` Attention-as-Page-Fault,
;;;            Cone-Isolated `SI-Plasticity`, Chunked-WY Seam Surgery & Hybrid-SSM CoT Compaction.

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 QuaternaryStateManifoldMixin.
                 ShannonSourceChannelContractMixin.
                 ThermodynamicContinuumMixin.))

(export
  QuaternaryGpuManifoldProto.
  (struct-out quaternary-gpu-manifold)
  (struct-out si-plasticity-gpu-cone)
  (struct-out skill-cartridge-record)
  (struct-out cot-pre-think-gpu-checkpoint)
  (struct-out sgpt-gpu-gate-result))

(declare (block) (standard-bindings) (extended-bindings))

;; Composable POO Prototype directly inheriting all three `Std.Contracts` pillars.
(.def (QuaternaryGpuManifoldProto. self
        [QuaternaryStateManifoldMixin.
         ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:           'wavefront-quaternary-gpu-state-manifold
  implementation-name:    'live-gpu-sgpt-si-plasticity-wy-cot-manifold
  zero-ulp-exact?:        #t
  substrate-id:           'gpu-256b-blind-tape-quaternary-manifold
  full-obligation-mask:   #b1111
  plasticity-bit-mask:    #b1000
  obligation-dep-masks:   '(#b0001 #b0010 #b0100 #b1000)
  conv-seam-prefix-taps:  3
  max-low-rank-plasticity: 16
  trust-radius-sq-ceiling: 625
  tau-cert-mnats-ceiling: 105
  immutable-shared-base?: #t)

(force-object QuaternaryGpuManifoldProto.)

(defstruct quaternary-gpu-manifold
  (prog
   gdn-pool
   (pso-sgpt             : :fixnum)
   (pso-lora             : :fixnum)
   (pso-refold           : :fixnum)
   (plasticity-epoch     : :fixnum)
   (dred-epoch           : :fixnum)
   (trust-radius-q       : :fixnum)
   (tau-cert-mnats       : :fixnum)
   cones-tbl
   (cartridges           : :list)
   (tape-u8              : :u8vector)
   (sgpt-sram-hits       : :fixnum)
   (sgpt-page-faults     : :fixnum)
   (lora-dispatches      : :fixnum)
   (cones-aborted        : :fixnum)
   (cartridges-committed : :fixnum)
   (wy-refolds           : :fixnum)
   (cot-compactions      : :fixnum)
   (refold-cap           : :fixnum)
   refold-bufs
   (lora-cap             : :fixnum)
   lora-bufs)
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#quaternary-gpu-manifold)

(defstruct si-plasticity-gpu-cone
  ((cone-id       : :fixnum)
   (dim           : :fixnum)
   (rank          : :fixnum)
   (b-u           : :fixnum)
   (b-v           : :fixnum)
   (accumulated-q : :fixnum)
   (mutated?      : :boolean)
   (aborted?      : :boolean)
   (committed?    : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#si-plasticity-gpu-cone)

(defstruct skill-cartridge-record
  ((cartridge-id       : :fixnum)
   (cone-id            : :fixnum)
   (plasticity-epoch   : :fixnum)
   (risk-mnats         : :fixnum)
   (delta-norm-sq      : :fixnum)
   (close-pending-mask : :fixnum)
   (dim                : :fixnum)
   (rank               : :fixnum))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#skill-cartridge-record)

(defstruct cot-pre-think-gpu-checkpoint
  ((slot-id         : :fixnum)
   (think-start-pos : :fixnum)
   (epoch           : :fixnum)
   (next-in-tok     : :fixnum)
   (unified-floor   : :fixnum)
   (active?         : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#cot-pre-think-gpu-checkpoint)

(defstruct sgpt-gpu-gate-result
  ((mode           : :symbol)
   (fault-count    : :fixnum)
   (fault-page-ids : :list)
   (indir-x        : :fixnum)
   (indir-y        : :fixnum)
   (indir-z        : :fixnum)
   (gpu-ms         : :flonum))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/wavefront#sgpt-gpu-gate-result)
