;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Embedding-Free P-Core L2 Latent Micro-Propagator + Closed-Form Rank-1
;;; Sherman-Morrison RLS + Persistent Overlap Actor (`runtime/decode/l2-latent-propagator.ss`).
;;;
;;; Formal Feature Name:        `l2-latent-micro-propagator`
;;; Formal Implementation Name: `embedding-free-l2-rls-propagator-with-srfi226-phase-overlap`
;;;
;;; Algorithmic core (`LatentMicroPropagatorBase.`) is converged into top-level
;;; Yuanxu `:tao3k/kontinuum/std/algorithms/latent-micro-propagator` with:
;;;   - Zero per-step scratch allocations (`latent-propagator-propose-into!`)
;;;   - Zero-copy offset hidden-state slicing (`latent-sketch-hidden-slice-into!`)
;;;   - Persistent reusable async P-Core Overlap Actor (zero per-wave thread spawn)
;;;   - Flat 64 KiB L2 bigram transition prior (`0.0 GB/s` external DRAM, `0-ULP` exact)
;;; This module binds platform-admitted Engram tables and GPU-program UMA mid-layer reads.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/algorithms/latent-micro-propagator
        "device-program.ss"
        "platform-profile.ss"
        "engram-prior.ss")

(export
  +l2-default-latent-dim+
  +l2-default-active-cap+
  l2-propagator-state?
  l2-propagator-state-has-prev-sketch?
  l2-propagator-state-total-drafts
  l2-propagator-state-bigram-hits
  l2-propagator-state-ov-spawns
  l2-propagator-state-total-overlap-ms
  l2-overlap-handle?
  LatentMicroPropagatorBase.
  L2LatentMicroPropagator.
  make-l2-latent-propagator
  l2-propagator-reset!
  l2-sketch-hidden-into!
  l2-sketch-hidden-slice-into!
  l2-propagator-observe-verified!
  l2-propagator-propose-into!
  l2-propagator-propose
  l2-propagator-select-midlayer-spine
  l2-propagator-launch-overlap!
  l2-propagator-join-overlap!
  l2-propagator-close-overlap!
  l2-propagator-memory-bytes)

(def +l2-default-latent-dim+ +latent-default-dim+)
(def +l2-default-active-cap+ +latent-default-active-cap+)

(def l2-propagator-state?                 latent-propagator-state?)
(def l2-propagator-state-has-prev-sketch? latent-propagator-state-has-prev-sketch?)
(def l2-propagator-state-total-drafts     latent-propagator-state-total-drafts)
(def l2-propagator-state-bigram-hits      latent-propagator-state-bigram-hits)
(def l2-propagator-state-ov-spawns        latent-propagator-state-ov-spawns)
(def l2-propagator-state-total-overlap-ms latent-propagator-state-total-overlap-ms)
(def l2-overlap-handle?                   latent-overlap-handle?)

(def (make-l2-latent-propagator (latent-dim +l2-default-latent-dim+)
                                (active-cap +l2-default-active-cap+)
                                (profile #f))
  (let* ((prof (or profile (active-accelerator-profile)))
         (eng  (let-values (((tbl _rep) (make-engram-table-admitted prof 65536 0 0 0 0 4 2)))
                 tbl)))
    (make-latent-propagator-core latent-dim active-cap eng)))

(def l2-propagator-memory-bytes      latent-propagator-memory-bytes)
(def l2-propagator-reset!            latent-propagator-reset!)
(def l2-sketch-hidden-into!          latent-sketch-hidden-into!)
(def l2-sketch-hidden-slice-into!    latent-sketch-hidden-slice-into!)
(def l2-propagator-observe-verified! latent-propagator-observe-verified!)
(def l2-propagator-propose-into!     latent-propagator-propose-into!)
(def l2-propagator-propose           latent-propagator-propose)
(def l2-propagator-launch-overlap!   latent-propagator-launch-overlap!)
(def l2-propagator-join-overlap!     latent-propagator-join-overlap!)
(def l2-propagator-close-overlap!    latent-propagator-close-overlap!)

;; Mid-layer (`L_mid`) P-Core dead-branch selector for Pillar 2 (`mid-layer-compacted-wave!`):
;; Reads flat mid-layer hidden states from UMA once into reusable `scratch-h`, then delegates
;; directly to zero-copy `latent-propagator-select-prefix-spine`.
(def (l2-propagator-select-midlayer-spine (st : latent-propagator-state)
                                          prog live-buf live-stride
                                          toks parents (W : :fixnum)
                                          (target-m : :fixnum) (has-rec? : :boolean))
  (let ((m (fxmax 1 (fxmin W target-m))))
    (if (or has-rec? (not parents) (fx= m W))
      (latent-propagator-select-prefix-spine st #f live-stride toks parents W m has-rec?)
      (let* ((tot-f (fx* W live-stride))
             (hbuf  (if (fx>= (f32vector-length (latent-propagator-state-scratch-h st)) tot-f)
                      (latent-propagator-state-scratch-h st)
                      (let ((nb (make-f32vector tot-f 0.0)))
                        (set! (latent-propagator-state-scratch-h st) nb)
                        nb))))
        (gpu-prog-read-f32! prog live-buf 0 hbuf tot-f)
        (latent-propagator-select-prefix-spine st hbuf live-stride toks parents W m #f)))))

(.def (L2LatentMicroPropagator. self [LatentMicroPropagatorBase.])
  feature-name:        'l2-latent-micro-propagator
  implementation-name: 'embedding-free-l2-rls-propagator-with-srfi226-phase-overlap
  zero-ulp-exact?:     #t
  create:              make-l2-latent-propagator
  select-spine:        l2-propagator-select-midlayer-spine
  .create:             make-l2-latent-propagator
  .reset!:             l2-propagator-reset!
  .observe!:           l2-propagator-observe-verified!
  .propose-into!:      l2-propagator-propose-into!
  .propose:            l2-propagator-propose
  .select-spine:       l2-propagator-select-midlayer-spine
  .launch-overlap!:    l2-propagator-launch-overlap!
  .join-overlap!:      l2-propagator-join-overlap!
  .close-overlap!:     l2-propagator-close-overlap!
  .memory-bytes:       l2-propagator-memory-bytes)
