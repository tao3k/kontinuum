;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-super-topm
;;;
;;; Single-Source-of-Truth Closed-Loop Attachment of Automatic Batched (`B=1..16`)
;;; Single-CB `SuperTopM` (with Batched IEEE-754 Dead-Block Annihilation,
;;; Sublinear Tier-Tracked Top-M Adaptation, and Zero-Stall Inter-Wave Water-Filling)
;;; onto `EpistemicChatSession.` (`epistemic-chat-driver`).
;;;
;;; Grounded in `EndToEndTraceJitSuperTopMSafety.lean` (`[RED-NEG 131..136]`):
;;;   - Uses `epistemic-chat-driver-c4-stack` as the single authority (`SSOT`) so
;;;     `SuperTopM` composes deterministically above `super32`, `pvm`, and `q4gpu`.
;;;   - Installs `graph-tape-set-pre-submit-hook!` automatically so EVERY `B = 1`
;;;     decode step AND `B = 2..16` `Trace-JIT` / speculative wave runs Single-CB
;;;     `SuperTopM` with zero manual caller hooks.
;;;   - Detach + free is strictly idempotent (`0` leaked Metal buffers).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO host paths.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super-topm-rewriter
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session)

(export
  epistemic-chat-super-topm-bank
  epistemic-chat-attach-super-topm!
  epistemic-chat-detach-super-topm!
  epistemic-chat-super-topm-stats
  with-epistemic-chat-super-topm
  EpistemicChatSuperTopM.)

;; Return the active `super-topm-bank` attached to `drv`'s C4 rewriter stack, or `#f`.
(def (epistemic-chat-super-topm-bank (drv : epistemic-chat-driver))
  (let ((b (c4-rewriter-stack-super-topm-bank (epistemic-chat-driver-c4-stack drv))))
    (and (super-topm-bank? b) (not (super-topm-bank-freed? (:- b super-topm-bank))) b)))

;; Attach (or reconfigure) automatic batched (`B = 1..16`) Single-CB `SuperTopM`
;; onto `drv`'s shared `graph-tape-encoder` via its declarative `C4RewriterStack.`.
;; Returns the active `super-topm-bank`, or `#f` if the model has zero Global FP16 layers.
(def (epistemic-chat-attach-super-topm!
       (drv : epistemic-chat-driver)
       routing-track:      (track : :symbol := 'star-causal-routed-top-m)
       base-top-m:         (base-m : :fixnum := 16)
       max-top-m:          (max-m : :fixnum := +super-topm-default-max-m+)
       tau-l1:             (tau-l1 : :flonum := 1.20)
       ucb-beta:           (ucb-beta : :flonum := 0.15)
       cutoff:             (cutoff : :flonum := +default-super32-cutoff-f32+)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int : :fixnum := 16)
       sink-blocks:        (sink-blks : :fixnum := 2)
       local-blocks:       (local-blks : :fixnum := 2))
  (using (d drv :- epistemic-chat-driver)
    (let* ((prog (jacobi-device-driver-prog d.jdrv))
           (tenc (jacobi-device-driver-tenc d.jdrv))
           (cur  (epistemic-chat-super-topm-bank drv))
           (bank (or cur
                     (super-topm-bank-discover!
                       prog
                       default-top-m: base-m
                       max-top-m:     max-m
                       routing-track: track
                       ucb-beta:      ucb-beta
                       tau-l1:        tau-l1
                       cutoff:        cutoff
                       sink-blocks:   sink-blks
                       local-blocks:  local-blks))))
      (if (or (not (super-topm-bank? bank))
              (fx<= (vector-length (super-topm-bank-layers (:- bank super-topm-bank))) 0))
        (begin
          (when (and (not cur) (super-topm-bank? bank))
            (super-topm-bank-free! (:- bank super-topm-bank)))
          #f)
        (let ((b (:- bank super-topm-bank)))
          (super-topm-bank-set-track! b track)
          (super-topm-bank-set-tau! b tau-l1)
          (super-topm-bank-set-ucb-beta! b ucb-beta)
          (super-topm-bank-set-cutoff! b cutoff)
          (super-topm-bank-configure-auto!
            b auto-sublinear?: auto-sub? base-top-m: base-m waterfill-interval: wf-int)
          (c4-rewriter-stack-set-super-topm! d.c4-stack tenc b)
          b)))))

;; Idempotently detach `SuperTopM` from `drv`'s C4 stack and release its Metal buffers.
(def (epistemic-chat-detach-super-topm! (drv : epistemic-chat-driver)) => :void
  (using (d drv :- epistemic-chat-driver)
    (let ((b    (c4-rewriter-stack-super-topm-bank d.c4-stack))
          (tenc (jacobi-device-driver-tenc d.jdrv)))
      (when (super-topm-bank? b)
        (c4-rewriter-stack-set-super-topm! d.c4-stack tenc #f)
        (super-topm-bank-free! (:- b super-topm-bank)))))
  (void))

;; Live telemetry snapshot of `drv`'s attached `SuperTopM` bank, or `#f` if detached.
(def (epistemic-chat-super-topm-stats (drv : epistemic-chat-driver))
  (let ((b (epistemic-chat-super-topm-bank drv)))
    (and b
         (cons (cons 'auto-sublinear? (super-topm-bank-auto-sublinear? (:- b super-topm-bank)))
               (cons (cons 'auto-waves (super-topm-bank-auto-waves (:- b super-topm-bank)))
                     (super-topm-bank-stats (:- b super-topm-bank)))))))

;; Scoped resource-safe `SuperTopM` attachment guaranteeing idempotent cleanup.
(def (with-epistemic-chat-super-topm
       (drv : epistemic-chat-driver)
       thunk
       routing-track:      (track : :symbol := 'star-causal-routed-top-m)
       base-top-m:         (base-m : :fixnum := 16)
       tau-l1:             (tau-l1 : :flonum := 1.20)
       ucb-beta:           (ucb-beta : :flonum := 0.15)
       cutoff:             (cutoff : :flonum := +default-super32-cutoff-f32+)
       auto-sublinear?:    (auto-sub? : :boolean := #t)
       waterfill-interval: (wf-int : :fixnum := 16))
  (let ((bank (epistemic-chat-attach-super-topm!
                drv routing-track: track base-top-m: base-m
                tau-l1: tau-l1 ucb-beta: ucb-beta cutoff: cutoff
                auto-sublinear?: auto-sub? waterfill-interval: wf-int)))
    (try
      (thunk bank)
      (finally
        (when bank (epistemic-chat-detach-super-topm! drv))))))

(.def (EpistemicChatSuperTopM. self [AlgorithmEngineBase.])
  feature-name:        'residency-epistemic-chat-auto-super-topm
  implementation-name: 'single-cb-batched-annihilation-and-sublinear-topm-session-bridge
  zero-ulp-exact?:     #t
  attach!:             epistemic-chat-attach-super-topm!
  detach!:             epistemic-chat-detach-super-topm!
  stats:               epistemic-chat-super-topm-stats)
