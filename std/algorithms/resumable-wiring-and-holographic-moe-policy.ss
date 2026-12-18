;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Resumable Quiescent Weight PTE-Wiring & Holographic MoE Lifecycle Policy
;;; (`std/algorithms/resumable-wiring-and-holographic-moe-policy.ss`).
;;;
;;; Formal Proofs:
;;;   - Quint: `dev/proofs/quint/resumable_wiring_and_holographic_moe_spec.qnt`
;;;   - Lean 4: `dev/proofs/lean/ResumableWiringAndHolographicMoeSafety.lean`
;;;
;;; Pure SSOT decision algebra (zero FFI, zero mutable state, zero raw sync):
;;;   1. Idempotent single-shot turn-slot release (`turn-release-once-next`)
;;;      preventing double-decrement underflow between post-turn quiescent work
;;;      and `finally` unwind;
;;;   2. Generation-guarded resumable quiescent `MADV_WILLNEED` PTE wiring
;;;      (`wiring-resume-admissible?`, `wiring-cursor-advance`) continuing from
;;;      the paused cursor once `active-turns == 0` while failing closed after
;;;      slot-swap cancellation or low RAM headroom;
;;;   3. Quiescent MoE-only `HolographicRouterTap` + `HolographicMoeCoRouter`
;;;      admission (`holographic-moe-attach-admissible?`, bounded `<= 64 KiB`
;;;      metadata budget, `0 B` on dense models);
;;;   4. Leak-free teardown ordering (`holographic-teardown-complete?`) proving
;;;      all holographic GPU buffers are released BEFORE `model-session-close!`;
;;;   5. Zero-bleed turn isolation (`holographic-turn-isolation-valid?`).

(import (only-in :clan/poo/object .def force-object))

(export
  +wiring-resume-ram-headroom-mb+
  +holographic-moe-max-buf-bytes+
  turn-release-once-next
  wiring-resume-admissible?
  wiring-cursor-advance
  holographic-moe-attach-admissible?
  holographic-teardown-complete?
  holographic-turn-isolation-valid?
  ResumableWiringAndHolographicMoePolicy.)

(def +wiring-resume-ram-headroom-mb+ 512)
(def +holographic-moe-max-buf-bytes+ 65536)

;; Idempotent turn-count release: decrements `active-turns` at most once and
;; clamps strictly at `>= 0`. Returns `(values next-released? next-active-turns)`.
(def (turn-release-once-next (already-released? : :boolean)
                             (active-turns : :fixnum))
  (let ((safe-turns (fxmax 0 active-turns)))
    (if already-released?
      (values #t safe-turns)
      (values #t (fxmax 0 (fx- safe-turns 1))))))

;; Admits resuming paused MAP_SHARED MADV_WILLNEED PTE wiring ONLY when:
;;   - the current slot's GGUF path is still bound (`has-gguf? = #t`),
;;   - zero background wiring threads are active (`active-threads == 0`),
;;   - zero inference turns are active (`active-turns == 0`),
;;   - available RAM clears `floor-ram-mb + 512 MiB` headroom,
;;   - `0 <= cursor-mb < total-mb` (`total-mb > 0`).
(def (wiring-resume-admissible? (has-gguf? : :boolean)
                                (active-threads : :fixnum)
                                (active-turns : :fixnum)
                                (avail-ram-mb : :fixnum)
                                (floor-ram-mb : :fixnum)
                                (cursor-mb : :fixnum)
                                (total-mb : :fixnum)) => :boolean
  (and has-gguf?
       (fx= active-threads 0)
       (fx= active-turns 0)
       (fx>= floor-ram-mb 0)
       (fx>= avail-ram-mb (fx+ floor-ram-mb +wiring-resume-ram-headroom-mb+))
       (fx> total-mb 0)
       (fx>= cursor-mb 0)
       (fx< cursor-mb total-mb)))

;; Monotonic bounded PTE-wiring cursor advance in `[0, max(0, total-mb)]`.
(def (wiring-cursor-advance (cursor-mb : :fixnum)
                            (slice-mb : :fixnum)
                            (total-mb : :fixnum)) => :fixnum
  (let ((tot (fxmax 0 total-mb))
        (cur (fxmax 0 cursor-mb))
        (slc (fxmax 0 slice-mb)))
    (fxmin tot (fx+ cur slc))))

;; Admits quiescent attachment of `HolographicRouterTap` + `HolographicMoeCoRouter`
;; strictly on MoE models with zero active turns, RAM headroom, and bounded
;; GPU metadata allocation (`1 .. 65536 B`). Dense models (`has-moe? = #f`)
;; ALWAYS fail closed (`0 B` allocation).
(def (holographic-moe-attach-admissible? (has-moe? : :boolean)
                                         (already-attached? : :boolean)
                                         (active-turns : :fixnum)
                                         (avail-ram-mb : :fixnum)
                                         (floor-ram-mb : :fixnum)
                                         (total-buf-bytes : :fixnum)) => :boolean
  (and has-moe?
       (not already-attached?)
       (fx= active-turns 0)
       (fx>= floor-ram-mb 0)
       (fx>= avail-ram-mb (fx+ floor-ram-mb +wiring-resume-ram-headroom-mb+))
       (fx> total-buf-bytes 0)
       (fx<= total-buf-bytes +holographic-moe-max-buf-bytes+)))

;; Teardown safety invariant: a model session may only be closed once BOTH
;; `HolographicRouterTap` and `HolographicMoeCoRouter` GPU buffers are freed.
(def (holographic-teardown-complete? (tap-live? : :boolean)
                                     (corouter-live? : :boolean)
                                     (session-open? : :boolean)) => :boolean
  (or session-open?
      (and (not tap-live?) (not corouter-live?))))

;; Zero-bleed turn isolation: when an active turn runs with MoE holographic
;; co-routing attached, the 2-wave rolling SLC ring MUST have been cleared at
;; turn entry before decode waves read Plane 1/2.
(def (holographic-turn-isolation-valid? (corouter-attached? : :boolean)
                                        (turn-active? : :boolean)
                                        (slc-cleared-for-turn? : :boolean)) => :boolean
  (or (not corouter-attached?)
      (not turn-active?)
      slc-cleared-for-turn?))

(.def ResumableWiringAndHolographicMoePolicy.
  ram-headroom-mb: +wiring-resume-ram-headroom-mb+
  max-buf-bytes: +holographic-moe-max-buf-bytes+
  (turn-release-once-next := turn-release-once-next)
  (wiring-resume-admissible? := wiring-resume-admissible?)
  (wiring-cursor-advance := wiring-cursor-advance)
  (holographic-moe-attach-admissible? := holographic-moe-attach-admissible?)
  (holographic-teardown-complete? := holographic-teardown-complete?)
  (holographic-turn-isolation-valid? := holographic-turn-isolation-valid?))

(force-object ResumableWiringAndHolographicMoePolicy.)
