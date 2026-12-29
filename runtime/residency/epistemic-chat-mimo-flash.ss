;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-mimo-flash
;;;
;;; Single-Source-of-Truth Closed-Loop Attachment of Dim-3 Exact Double-Tile
;;; MIMO GQA×Batch KV-Shared Split-K Flash-Decoding (`MimoFlashAttentionBank.`)
;;; onto `EpistemicChatSession.` (`epistemic-chat-driver`) and
;;; `EpistemicChatIcsBridge.` via their canonical three-plane `C4RewriterStack.`.
;;;
;;; Formal Proofs:
;;;   - `MimoKvSharedFlashDecodingSafety.lean` (14 theorems + `[RED-NEG 142..147]`)
;;;   - `MimoFlashStackAndDoubleTileSafety.lean` (12 theorems + `[RED-NEG-MF-1..6]`)
;;;
;;; Architectural Properties:
;;;   - 100% exact attention (`zero-ulp-exact?: #t`, `0` skipped blocks, `<= 8.04 MiB`
;;;     shared scratch across ALL Global FP16 layers combined).
;;;   - Composes deterministically inside `C4RewriterStack.` alongside
;;;     `Q4_0_GPU` Pareto arena, `PersistentMegakernelVM`, and `HolographicRouterTap.`
;;;     (`certified-super32 > super-topm > mimo-flash > super32 > pvm > q4gpu > ext`).
;;;   - Idempotent leak-free detach + free (`0` leaked GPU buffers).
;;;   - Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO host paths.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter
        :tao3k/kontinuum/runtime/wavefront/mimo-sparse-topm-driver
        :tao3k/kontinuum/runtime/wavefront/super-topm-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-session)

(export
  epistemic-chat-mimo-flash-bank
  epistemic-chat-attach-mimo-flash!
  epistemic-chat-detach-mimo-flash!
  epistemic-chat-mimo-flash-stats
  with-epistemic-chat-mimo-flash
  epistemic-chat-ics-attach-mimo-flash!
  epistemic-chat-ics-detach-mimo-flash!
  epistemic-chat-ics-mimo-flash-stats
  epistemic-chat-mimo-sparse-topm-bank
  epistemic-chat-attach-mimo-sparse-topm!
  epistemic-chat-detach-mimo-sparse-topm!
  epistemic-chat-mimo-sparse-topm-stats
  with-epistemic-chat-mimo-sparse-topm
  epistemic-chat-ics-attach-mimo-sparse-topm!
  epistemic-chat-ics-detach-mimo-sparse-topm!
  epistemic-chat-ics-mimo-sparse-topm-stats
  EpistemicChatMimoFlash.
  EpistemicChatMimoSparseTopm.)

;; Return the active `mimo-flash-bank` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-mimo-flash-bank (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-mimo-flash (epistemic-chat-driver-c4-stack drv)))

;; Attach (or reconfigure) Dim-3 exact `MimoFlashAttentionBank.` onto `drv`'s
;; declarative `C4RewriterStack.`. Returns the active `mimo-flash-bank`, or `#f`
;; if the loaded model has zero Global FP16 attention layers.
(def (epistemic-chat-attach-mimo-flash!
       (drv : epistemic-chat-driver)
       max-batch:    (max-batch    : :fixnum := +mimo-flash-max-batch+)
       max-splits:   (max-splits   : :fixnum := +mimo-flash-max-splits+)
       fixed-splits: (fixed-splits : :fixnum := 0))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-mimo-flash-bank drv))
           (bank (or cur
                     (mimo-flash-bank-discover!
                       prog
                       max-batch:    max-batch
                       max-splits:   max-splits
                       fixed-splits: fixed-splits))))
      (if (or (not (mimo-flash-bank? bank))
              (fx<= (vector-length (mimo-flash-bank-layers (:- bank mimo-flash-bank))) 0))
        (begin
          (when (and (not cur) (mimo-flash-bank? bank))
            (mimo-flash-bank-free! (:- bank mimo-flash-bank)))
          #f)
        (let ((b (:- bank mimo-flash-bank)))
          (mimo-flash-bank-set-fixed-splits! b fixed-splits tenc: tenc)
          (c4-rewriter-stack-set-mimo-flash! d.c4-stack tenc b)
          b)))))

;; Idempotently detach `MimoFlashAttentionBank.` from `drv`'s C4 stack and free GPU buffers.
(def (epistemic-chat-detach-mimo-flash! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((b    (c4-rewriter-stack-mimo-flash-bank d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (mimo-flash-bank? b)
        (c4-rewriter-stack-set-mimo-flash! d.c4-stack tenc #f)
        (mimo-flash-bank-free! (:- b mimo-flash-bank)))))
  (void))

;; Live telemetry snapshot of `drv`'s attached `MimoFlashAttentionBank.`, or `#f`.
(def (epistemic-chat-mimo-flash-stats (drv : epistemic-chat-driver))
  (let ((b (epistemic-chat-mimo-flash-bank drv)))
    (and b (mimo-flash-bank-stats (:- b mimo-flash-bank)))))

;; Scoped resource-safe `MimoFlashAttentionBank.` attachment with idempotent cleanup.
(def (with-epistemic-chat-mimo-flash
       (drv : epistemic-chat-driver)
       thunk
       max-batch:    (max-batch    : :fixnum := +mimo-flash-max-batch+)
       max-splits:   (max-splits   : :fixnum := +mimo-flash-max-splits+)
       fixed-splits: (fixed-splits : :fixnum := 0))
  (let ((bank (epistemic-chat-attach-mimo-flash!
                drv max-batch: max-batch max-splits: max-splits fixed-splits: fixed-splits)))
    (try
      (thunk bank)
      (finally
        (when bank (epistemic-chat-detach-mimo-flash! drv))))))

;; Closed-loop `EpistemicChatIcsBridge.` attachment for `MimoFlashAttentionBank.`.
(def (epistemic-chat-ics-attach-mimo-flash!
       (bridge : epistemic-chat-ics-bridge)
       max-batch:    (max-batch    : :fixnum := +mimo-flash-max-batch+)
       max-splits:   (max-splits   : :fixnum := +mimo-flash-max-splits+)
       fixed-splits: (fixed-splits : :fixnum := 0))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (if (not (epistemic-chat-driver? drv))
      #f
      (epistemic-chat-attach-mimo-flash!
        (:- drv epistemic-chat-driver)
        max-batch:    max-batch
        max-splits:   max-splits
        fixed-splits: fixed-splits))))

(def (epistemic-chat-ics-detach-mimo-flash! (bridge : epistemic-chat-ics-bridge)) => :void
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (when (epistemic-chat-driver? drv)
      (epistemic-chat-detach-mimo-flash! (:- drv epistemic-chat-driver))))
  (void))

(def (epistemic-chat-ics-mimo-flash-stats (bridge : epistemic-chat-ics-bridge))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (let ((d (:- drv epistemic-chat-driver)))
           `((c4-active-layers . ,(c4-rewriter-stack-active-layers (epistemic-chat-driver-c4-stack d)))
             (mimo-flash       . ,(epistemic-chat-mimo-flash-stats d)))))))

(.def (EpistemicChatMimoFlash. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-mimo-flash-stack
  implementation-name: 'dim-three-double-tile-kv-shared-splitk-c4-stack-bridge
  zero-ulp-exact?:     #t
  attach!:             epistemic-chat-attach-mimo-flash!
  detach!:             epistemic-chat-detach-mimo-flash!
  stats:               epistemic-chat-mimo-flash-stats
  attach-ics!:         epistemic-chat-ics-attach-mimo-flash!
  detach-ics!:         epistemic-chat-ics-detach-mimo-flash!
  ics-stats:           epistemic-chat-ics-mimo-flash-stats)

;; Return active `mimo-sparse-topm-bank` attached to `drv`'s C4 stack, or `#f`.
(def (epistemic-chat-mimo-sparse-topm-bank (drv : epistemic-chat-driver))
  (c4-rewriter-stack-active-mimo-sparse-topm (epistemic-chat-driver-c4-stack drv)))

;; Attach (or reconfigure) Fused Dim-1 × Dim-3 `MimoSparseTopmAttentionBank.`
;; onto `drv`'s canonical `C4RewriterStack.`.
(def (epistemic-chat-attach-mimo-sparse-topm!
       (drv : epistemic-chat-driver)
       routing-track:      (track     : :symbol  := 'star-causal-routed-top-m)
       base-top-m:         (base-m    : :fixnum  := 16)
       max-top-m:          (max-m     : :fixnum  := +super-topm-default-max-m+)
       tau-l1:             (tau-l1    : :flonum  := 1.20)
       adaptive-tau?:      (adap-tau? : :boolean := #t)
       tau-slope:          (tau-slope : :flonum  := +mimo-sparse-default-tau-slope+)
       tau-cap:            (tau-cap   : :flonum  := +mimo-sparse-default-tau-cap+)
       ucb-beta:           (ucb-beta  : :flonum  := 0.15)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int    : :fixnum  := 16)
       max-splits:         (max-sp    : :fixnum  := +mimo-flash-max-splits+)
       fixed-splits:       (fix-sp    : :fixnum  := 0))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-mimo-sparse-topm-bank drv))
           (bank (or cur
                     (mimo-sparse-topm-bank-discover!
                       prog
                       default-top-m: base-m
                       max-top-m:     max-m
                       routing-track: track
                       ucb-beta:      ucb-beta
                       tau-l1:        tau-l1
                       adaptive-tau?: adap-tau?
                       tau-slope:     tau-slope
                       tau-cap:       tau-cap
                       max-splits:    max-sp
                       fixed-splits:  fix-sp))))
      (if (or (not (mimo-sparse-topm-bank? bank))
              (fx<= (vector-length
                      (super-topm-bank-layers
                        (mimo-sparse-topm-bank-base (:- bank mimo-sparse-topm-bank))))
                    0))
        (begin
          (when (and (not cur) (mimo-sparse-topm-bank? bank))
            (mimo-sparse-topm-bank-free! (:- bank mimo-sparse-topm-bank)))
          #f)
        (let ((b (:- bank mimo-sparse-topm-bank)))
          (mimo-sparse-topm-bank-set-track! b track)
          (mimo-sparse-topm-bank-configure-adaptive-tau!
            b adaptive-tau?: adap-tau? tau-slope: tau-slope tau-cap: tau-cap tenc: tenc)
          (mimo-sparse-topm-bank-set-tau! b tau-l1 tenc: tenc)
          (mimo-sparse-topm-bank-set-ucb-beta! b ucb-beta tenc: tenc)
          (mimo-sparse-topm-bank-set-fixed-splits! b fix-sp tenc: tenc)
          (mimo-sparse-topm-bank-configure-auto!
            b auto-sublinear?: auto-sub? base-top-m: base-m waterfill-interval: wf-int)
          (c4-rewriter-stack-set-mimo-sparse-topm! d.c4-stack tenc b)
          b)))))

(def (epistemic-chat-detach-mimo-sparse-topm! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((b    (c4-rewriter-stack-mimo-sparse-topm d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (mimo-sparse-topm-bank? b)
        (c4-rewriter-stack-set-mimo-sparse-topm! d.c4-stack tenc #f)
        (mimo-sparse-topm-bank-free! (:- b mimo-sparse-topm-bank)))))
  (void))

(def (epistemic-chat-mimo-sparse-topm-stats (drv : epistemic-chat-driver))
  (let ((b (epistemic-chat-mimo-sparse-topm-bank drv)))
    (and b (mimo-sparse-topm-bank-stats (:- b mimo-sparse-topm-bank)))))

(def (with-epistemic-chat-mimo-sparse-topm
       (drv : epistemic-chat-driver)
       thunk
       routing-track:      (track     : :symbol  := 'star-causal-routed-top-m)
       base-top-m:         (base-m    : :fixnum  := 16)
       tau-l1:             (tau-l1    : :flonum  := 1.20)
       adaptive-tau?:      (adap-tau? : :boolean := #t)
       tau-slope:          (tau-slope : :flonum  := +mimo-sparse-default-tau-slope+)
       tau-cap:            (tau-cap   : :flonum  := +mimo-sparse-default-tau-cap+)
       ucb-beta:           (ucb-beta  : :flonum  := 0.15)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int    : :fixnum  := 16)
       fixed-splits:       (fix-sp    : :fixnum  := 0))
  (let ((bank (epistemic-chat-attach-mimo-sparse-topm!
                drv routing-track: track base-top-m: base-m tau-l1: tau-l1
                adaptive-tau?: adap-tau? tau-slope: tau-slope tau-cap: tau-cap
                ucb-beta: ucb-beta auto-sublinear?: auto-sub?
                waterfill-interval: wf-int fixed-splits: fix-sp)))
    (try
      (thunk bank)
      (finally
        (when bank (epistemic-chat-detach-mimo-sparse-topm! drv))))))

(def (epistemic-chat-ics-attach-mimo-sparse-topm!
       (bridge : epistemic-chat-ics-bridge)
       routing-track:      (track     : :symbol  := 'star-causal-routed-top-m)
       base-top-m:         (base-m    : :fixnum  := 16)
       tau-l1:             (tau-l1    : :flonum  := 1.20)
       adaptive-tau?:      (adap-tau? : :boolean := #t)
       tau-slope:          (tau-slope : :flonum  := +mimo-sparse-default-tau-slope+)
       tau-cap:            (tau-cap   : :flonum  := +mimo-sparse-default-tau-cap+)
       ucb-beta:           (ucb-beta  : :flonum  := 0.15)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int    : :fixnum  := 16)
       fixed-splits:       (fix-sp    : :fixnum  := 0))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (if (not (epistemic-chat-driver? drv))
      #f
      (epistemic-chat-attach-mimo-sparse-topm!
        (:- drv epistemic-chat-driver)
        routing-track: track base-top-m: base-m tau-l1: tau-l1
        adaptive-tau?: adap-tau? tau-slope: tau-slope tau-cap: tau-cap
        ucb-beta: ucb-beta auto-sublinear?: auto-sub?
        waterfill-interval: wf-int fixed-splits: fix-sp))))

(def (epistemic-chat-ics-detach-mimo-sparse-topm! (bridge : epistemic-chat-ics-bridge)) => :void
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (when (epistemic-chat-driver? drv)
      (epistemic-chat-detach-mimo-sparse-topm! (:- drv epistemic-chat-driver))))
  (void))

(def (epistemic-chat-ics-mimo-sparse-topm-stats (bridge : epistemic-chat-ics-bridge))
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (and (epistemic-chat-driver? drv)
         (let ((d (:- drv epistemic-chat-driver)))
           `((c4-active-layers . ,(c4-rewriter-stack-active-layers (epistemic-chat-driver-c4-stack d)))
             (mimo-sparse-topm . ,(epistemic-chat-mimo-sparse-topm-stats d)))))))

(.def (EpistemicChatMimoSparseTopm. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-mimo-sparse-topm-stack
  implementation-name: 'fused-dim-one-three-sparse-mimo-with-strict-fs-c4-stack-bridge
  zero-ulp-exact?:     #f
  attach!:             epistemic-chat-attach-mimo-sparse-topm!
  detach!:             epistemic-chat-detach-mimo-sparse-topm!
  stats:               epistemic-chat-mimo-sparse-topm-stats
  attach-ics!:         epistemic-chat-ics-attach-mimo-sparse-topm!
  detach-ics!:         epistemic-chat-ics-detach-mimo-sparse-topm!
  ics-stats:           epistemic-chat-ics-mimo-sparse-topm-stats)
