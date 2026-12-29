;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/func
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Functional-first pure
;;;            control laws verified 1-to-1 against Lean 4 `DomainEquivalenceOracle`.

(import (only-in :clan/poo/object object?)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 engine-contract-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 quaternary-surgery-admissible?
                 quaternary-project-plasticity-trust-ball
                 quaternary-quiescent-plasticity-commit-admissible?)
        "./types.ss")

(export
  +quaternary-full-obligation-mask+
  +quaternary-plasticity-slot-mask+
  +quaternary-tau-cert-mnats+
  quaternary-sgpt-fault-dispatch-mode
  quaternary-cot-turn-compaction-plan
  quaternary-plasticity-commit-gate
  l0-serving-short-circuit-admissible?
  quaternary-manifold-contract-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(def +quaternary-full-obligation-mask+ #b1111)
(def +quaternary-plasticity-slot-mask+ #b1000)
(def +quaternary-tau-cert-mnats+       105)

;; Law 11 (`QGM-1`): Bit-exact mirror of Lean 4 `sgptFaultDispatchMode`.
;; Returns `0` on certified Cauchy-Schwarz Gramian SRAM hit (`0` KV fault workgroups),
;; or `1` when selective outward Super32 page-fault scanning is required.
(def (quaternary-sgpt-fault-dispatch-mode
       (gram-res : :fixnum) (v-max : :fixnum) (delta-tol : :fixnum)) => :fixnum
  (if (<= (* gram-res v-max) delta-tol) 0 1))

;; Law 12 (`QGM-3`): Bit-exact mirror of Lean 4 `cotTurnCompactionPlan`.
;; Returns `0` fail-closed when no `<think>` span exists, pre-`<think>` GPU slot
;; is invalid, or `think-start < unified-floor`.
;; Otherwise returns `1 + 2 * body-len` (`bit 0 = 1` admitted, upper bits = `body-len`,
;; structurally guaranteeing `reprefill_prompt_tokens == 0` & `retained_think_tokens == 0`).
(def (quaternary-cot-turn-compaction-plan
       (has-think-span? : :boolean) (slot-valid? : :boolean)
       (think-start : :fixnum) (unified-floor : :fixnum) (body-len : :fixnum)) => :fixnum
  (if (and has-think-span? slot-valid? (fx>= think-start unified-floor))
    (fx+ 1 (fx* 2 (fxmax 0 body-len)))
    0))

;; Law 13 (`QGM-2`): Bit-exact mirror of Lean 4 `plasticityQuiescentCommitGate`
;; and `Std.Contracts` `quaternary-quiescent-plasticity-commit-admissible?`.
(def (quaternary-plasticity-commit-gate
       (quiescent? : :boolean) (ascent-ok? : :boolean) (base-untouched? : :boolean)
       (risk-mnats : :fixnum) (tau-cert-mnats : :fixnum)
       (delta-norm-sq : :fixnum) (trust-radius-sq : :fixnum)
       (close-pending-mask : :fixnum) (full-obl-mask : :fixnum)) => :boolean
  (quaternary-quiescent-plasticity-commit-admissible?
    quiescent? ascent-ok? base-untouched?
    risk-mnats tau-cert-mnats
    delta-norm-sq trust-radius-sq
    close-pending-mask full-obl-mask))

;; Law 14 (`QGM-4`): Bit-exact mirror of Lean 4 `l0MorphismAdmissible`.
;; Enforces dual-epoch (`DRed` x `SI-Plasticity`), zero-residual, low-risk,
;; deterministic request firewall before permitting `0` GPU wakeups.
(def (l0-serving-short-circuit-admissible?
       (det-req? : :boolean) (no-stop-or-ban? : :boolean) (not-contam? : :boolean)
       (entry-dred-epoch : :fixnum) (live-dred-epoch : :fixnum)
       (entry-plast-epoch : :fixnum) (live-plast-epoch : :fixnum)
       (residual : :fixnum) (risk-mnats : :fixnum) (tau-cert-mnats : :fixnum)) => :boolean
  (and det-req?
       no-stop-or-ban?
       not-contam?
       (fx>= entry-dred-epoch live-dred-epoch)
       (fx>= entry-plast-epoch live-plast-epoch)
       (fx= residual 0)
       (fx>= risk-mnats 0)
       (fx<= risk-mnats tau-cert-mnats)))

(def (quaternary-manifold-contract-admissible?
       (proto :~ object? := QuaternaryGpuManifoldProto.)) => :boolean
  (and (object? proto)
       (engine-contract-admissible? proto #f)))
