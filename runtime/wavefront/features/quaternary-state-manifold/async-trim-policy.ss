;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/async-trim-policy
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Pure functional laws
;;;            for Async Single-Writer Cold-Expert Trim Dispatch (`AFG-1`),
;;;            Rotating Stride Span Partition (`AFG-2`), Unified Delimited-Gateway
;;;            Pre-GPU Short-Circuit Cascade (`AFG-3`), and Canonical Single-Step
;;;            32-Bit FNV-64 DAG Digest Admission (`AFG-4`).
;;;
;;; Strictly ZERO side effects, ZERO C/FFI, `< 100 LOC`.

(export
  cold-expert-trim-dispatch-mode
  cold-expert-stride-selected-count
  cold-expert-stride-select-spans
  delimited-gateway-pre-gpu-route
  dag-desc-digest-match-admitted?)

(declare (block) (standard-bindings) (extended-bindings))

;; Law 31 (`AFG-1`): Bit-exact mirror of Lean 4 `coldExpertTrimDispatchMode`.
;; Returns `0=no-trim`, `1=sync-normal-trim`, `2=sync-urgent-trim`, `3=async-actor-strided-trim`.
(def (cold-expert-trim-dispatch-mode
       (base-action : :fixnum)
       (has-async-actor? : :boolean)
       (vm-pressure-level : :fixnum)
       (rss-mib : :fixnum)
       (rss-soft-cap-mib : :fixnum)) => :fixnum
  (cond
    ((or (fx<= base-action 0) (fx> base-action 2)) 0)
    ((or (fx= base-action 2)
         (fx>= vm-pressure-level 1)
         (and (fx> rss-soft-cap-mib 0) (fx>= rss-mib rss-soft-cap-mib)))
     2)
    (has-async-actor? 3)
    (else 1)))

;; Law 32 (`AFG-2`): Bit-exact mirror of Lean 4 `coldExpertStrideSelectedCount`.
(def (cold-expert-stride-selected-count
       (total-spans : :fixnum)
       (stride-k : :fixnum)
       (epoch-idx : :fixnum)
       (is-urgent? : :boolean)) => :fixnum
  (cond
    ((fx<= total-spans 0) 0)
    ((or is-urgent? (fx<= stride-k 1)) total-spans)
    (else
     (let* ((k     (fxmin stride-k 8))
            (phase (fxmodulo (fxmax 0 epoch-idx) k))
            (q     (fxquotient total-spans k))
            (r     (fxmodulo total-spans k)))
       (fx+ q (if (fx< phase r) 1 0))))))

;; Partition `spans` deterministically into rotating cohort `i % k == epoch % k`
;; under calm pressure, or return 100% of `spans` when urgent or `stride-k <= 1`.
(def (cold-expert-stride-select-spans
       (spans : :list)
       (stride-k : :fixnum)
       (epoch-idx : :fixnum)
       (is-urgent? : :boolean)) => :list
  (if (or (null? spans) is-urgent? (fx<= stride-k 1))
    spans
    (let* ((k     (fxmin stride-k 8))
           (phase (fxmodulo (fxmax 0 epoch-idx) k)))
      (let lp ((xs spans) (idx 0) (acc '()))
        (if (null? xs)
          (reverse acc)
          (lp (cdr xs)
              (fx+ idx 1)
              (if (fx= (fxmodulo idx k) phase)
                (cons (car xs) acc)
                acc)))))))

;; Law 33 (`AFG-3`): Bit-exact mirror of Lean 4 `delimitedGatewayPreGpuRoute`.
;; Returns `0=gpu-worker`, `1=l0-morphism-gateway`, `2=ecc-fwht-l0`,
;; `3=waterfill`, `4=tool-loop`.
(def (delimited-gateway-pre-gpu-route
       (opt-out? : :boolean)
       (has-tools? : :boolean)
       (is-waterfill? : :boolean)
       (has-defeaters? : :boolean)
       (det-req? : :boolean)
       (no-stop-ban? : :boolean)
       (l0-morphism-hit? : :boolean)
       (ecc-l0-hit? : :boolean)) => :fixnum
  (cond
    (has-tools? 4)
    (is-waterfill? 3)
    ((or opt-out? has-defeaters? (not det-req?) (not no-stop-ban?)) 0)
    (l0-morphism-hit? 1)
    (ecc-l0-hit? 2)
    (else 0)))

;; Law 34 (`AFG-4`): Bit-exact mirror of Lean 4 `dagDescDigestMatchAdmitted`.
(def (dag-desc-digest-match-admitted?
       lowered-digest computed-digest
       flags known-mask require-0ulp-bit fast-only-mask
       (req0? : :boolean)) => :boolean
  (and (> lowered-digest 0)
       (= lowered-digest computed-digest)
       (= (bitwise-and flags known-mask) flags)
       (or (not req0?)
           (and (not (= (bitwise-and flags require-0ulp-bit) 0))
                (= (bitwise-and flags fast-only-mask) 0)))))
