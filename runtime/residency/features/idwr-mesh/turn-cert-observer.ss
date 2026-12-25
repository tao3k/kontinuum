;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-cert-observer
;;;
;;; Decoupled Per-Token Stream Span & Certificate Bridge Observer for Live Turns.
;;; Keeps `full-rt-rpc.ss`'s token frame emitter strictly transport-only while
;;; owning `stream-span-tracker` transitions, protected-span snapping, and
;;; think-close certificate resets in one dedicated runtime helper.
;;;
;;; Strictly ZERO C/FFI, ZERO `server/` imports, ZERO model hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 make-initial-stream-span-tracker
                 stream-span-tracker-advance
                 stream-span-tracker-exit-thought
                 stream-span-tracker-protected?)
        (only-in :tao3k/kontinuum/runtime/wavefront/entropy-certificate-bridge
                 entropy-certificate-bridge-reset!
                 entropy-certificate-bridge-set-protected-span!))

(export
  (struct-out turn-cert-observer)
  create-turn-cert-observer
  turn-cert-observer-on-think-close!
  turn-cert-observer-on-piece!)

(defstruct turn-cert-observer
  ((span-pt?        : :boolean)
   (span-pc?        : :boolean)
   (span-tr-box     : :t)
   (cb-box          : :t)
   (ans-cert-box    : :t)
   (think-closed-box : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/runtime/residency#turn-cert-observer)

(def (create-turn-cert-observer (think-val : :boolean)
                                (span-pt? : :boolean)
                                (span-pc? : :boolean)
                                cb-box
                                ans-cert-box) => turn-cert-observer
  (make-turn-cert-observer
    span-pt?
    span-pc?
    (make-atomic-box (make-initial-stream-span-tracker (and think-val span-pt?)))
    cb-box
    ans-cert-box
    (make-atomic-fxbox 0)))

;; Atomic once-only think-close transition (`ActorCertCausalityColdGuAndQ8VectorLaw.lean`): Stage 1 fires synchronously at wave boundary (0-wave lag), while Stage 3's
;; subsequent `emit-token!` sees `think-closed-box == 1` and performs 0 duplicate resets.
(def (turn-cert-observer-on-think-close! (obs : turn-cert-observer)) => :void
  (using (o obs :- turn-cert-observer)
    (when (fx= (atomic-fxbox-swap! o.think-closed-box 1 (memory-order acquire-release)) 0)
      (let* ((nxt-tr (stream-span-tracker-exit-thought (atomic-box-ref o.span-tr-box)))
             (cb-c   (atomic-box-ref o.cb-box))
             (ac     (atomic-box-ref o.ans-cert-box)))
        (atomic-box-set! o.span-tr-box nxt-tr)
        (when cb-c
          (entropy-certificate-bridge-set-protected-span!
            cb-c
            (stream-span-tracker-protected? nxt-tr o.span-pt? o.span-pc?))
          (when ac
            (entropy-certificate-bridge-reset! cb-c ac))))))
  (void))

(def (turn-cert-observer-on-piece! (obs : turn-cert-observer) (piece : :string)) => :void
  (using (o obs :- turn-cert-observer)
    (when (fx> (string-length piece) 0)
      (let* ((nxt-tr (stream-span-tracker-advance (atomic-box-ref o.span-tr-box) piece))
             (cb-cur (atomic-box-ref o.cb-box)))
        (atomic-box-set! o.span-tr-box nxt-tr)
        (when cb-cur
          (entropy-certificate-bridge-set-protected-span!
            cb-cur
            (stream-span-tracker-protected? nxt-tr o.span-pt? o.span-pc?))))))
  (void))
