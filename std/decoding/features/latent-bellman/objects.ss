;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Tier-1 `Std.Decoding` Feature Pack for RFC-0009 / RFC-0011 /
;;; RFC-0018 / RFC-0023 (`FLFS-4a`):
;;; Two-Sided Adaptive Depth Spine Lockstep, Division-Free Bellman Latent Loop
;;; Stopping, and Certificate-Gated Incremental `SGPT` x `DFlash` Delta Faulting
;;; (`std/decoding/features/latent-bellman/objects.ss`).
;;;
;;; Strictly ZERO ASCII digits in exported symbols, ZERO upward imports, ZERO C/FFI.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "../../types.ss"
        "../../rules.ss"
        "../../funcs.ss"
        "../../syntax.ss")

(export
  bellman-latent-step-admissible?
  bellman-latent-step-admissible?/explain
  bellman-latent-step-admissible?/meta
  two-sided-depth-spine-admissible?
  two-sided-depth-spine-admissible?/explain
  two-sided-depth-spine-admissible?/meta
  dflash-midstep-delta-fault-required?
  dflash-midstep-delta-fault-required?/explain
  dflash-midstep-delta-fault-required?/meta
  latent-bellman-horizon-cap
  latent-bellman-horizon-cap/cfg
  latent-bellman-horizon-cap/meta
  LatentBellmanRulePack.
  LatentBellmanDecodingProto.
  std-decoding-latent-bellman-feature
  EnableStdDecodingLatentBellman)

(declare (block) (standard-bindings) (extended-bindings))

;; `BEL-2` vs `BEL-F2b`: Exact division-free Bellman stopping criterion:
;; `(verify + latent + step) / (acc + gain) < (verify + latent) / acc`
;; iff `step * acc < gain * (verify + latent)`.
(decoding-gate-chain bellman-latent-step-admissible?
  authority:  'bellman-latent-control
  invariants: '(division-free-bellman-knee strict-amortized-cost-drop bounded-block-width)
  inputs:     ((verify-wave-cost : :fixnum)
               (current-latent-cost : :fixnum)
               (sram-step-cost : :fixnum)
               (current-accepted : :fixnum)
               (marginal-token-gain : :fixnum)
               (block-width : :fixnum))
  rules:
    (((fx<= current-accepted 0)
      => (reject zero-accepted-baseline))
     ((fx<= marginal-token-gain 0)
      => (reject zero-marginal-horizon-gain))
     ((fx> (fx+ current-accepted marginal-token-gain) block-width)
      => (reject exceeds-dflash-block-width))
     ((not (< (* sram-step-cost current-accepted)
              (* marginal-token-gain (+ verify-wave-cost current-latent-cost))))
      => (reject past-bellman-stopping-knee))
     (else
      => (allow bellman-latent-step-beneficial))))

;; `BEL-1` / `EDVM-F2a` / `BEL-F2a`: Two-sided adaptive depth coordinate lockstep gate.
;; Intermediate continuous latent passes MUST run with `gdn-ro-mode == 1`, and sub-depth
;; MoE early exit (`exit-layer < total-layers`) MUST preserve the upper recurrent spine.
(decoding-gate-chain two-sided-depth-spine-admissible?
  authority:  'two-sided-depth-spine
  invariants: '(gdn-ro-mode-coordinate-freeze upper-recurrent-spine-lockstep)
  inputs:     ((total-layers : :fixnum)
               (exit-layer : :fixnum)
               (latent-iters : :fixnum)
               (gdn-ro-mode : :fixnum)
               (preserve-upper-spine? : :boolean))
  rules:
    (((fx<= total-layers 0)
      => (reject non-positive-total-layers))
     ((or (fx<= exit-layer 0) (fx> exit-layer total-layers))
      => (reject exit-layer-out-of-range))
     ((and (fx> latent-iters 1) (not (fx= gdn-ro-mode 1)))
      => (reject latent-loop-requires-readonly-gdn))
     ((and (fx< exit-layer total-layers) (not preserve-upper-spine?))
      => (reject sub-depth-drops-upper-recurrent-spine))
     (else
      => (allow two-sided-depth-coordinates-locked))))

;; `RFC-0023 FLFS-4a`: Certificate-gated incremental `SGPT` delta-fault trigger during
;; `DFlash` block denoising whenever mid-step query drift exceeds `seed-plan-radius-milli`.
(decoding-gate-chain dflash-midstep-delta-fault-required?
  authority:  'dflash-incremental-sgpt-drift
  invariants: '(zero-multihop-unmask-miss bounded-delta-fault-pages)
  inputs:     ((step-query-drift-milli : :fixnum)
               (seed-plan-radius-milli : :fixnum)
               (seed-mounted-blocks : :fixnum)
               (total-prefix-blocks : :fixnum))
  rules:
    (((fx<= seed-plan-radius-milli 0)
      => (allow uncertified-zero-radius-must-fault))
     ((fx<= step-query-drift-milli seed-plan-radius-milli)
      => (reject seed-plan-radius-covers-step-query))
     ((fx>= seed-mounted-blocks total-prefix-blocks)
      => (reject all-prefix-blocks-already-mounted))
     (else
      => (allow midstep-drift-requires-sgpt-delta-fault))))

;; Adaptive continuous latent priming loop cap driven by live Shannon entropy
;; (`clamp-fx` bounded inside `[min-steps..max-steps]`, zero hardcoded step count).
(decoding-law latent-bellman-horizon-cap
  stage:      budget
  law:        'TwoSidedDepthBellman.latentBellmanHorizonCap
  invariants: '(bounded-latent-depth monotone-in-entropy bellman-knee-safe)
  sealed:     ((abs-min-steps 1)
               (abs-max-steps 8))
  tunable:    ((calm-steps    1 (1 2)   steps)
               (diffuse-steps 6 (2 8)   steps)
               (calm-floor    900 (400 1400) mbits)
               (diffuse-ceil  3200 (1800 5000) mbits))
  inputs:     ((live-entropy-mbits : :fixnum))
  output:     :fixnum
  body:
    (let ((target (lerp-monotone-fx live-entropy-mbits calm-floor diffuse-ceil
                                    calm-steps diffuse-steps)))
      (clamp-fx target abs-min-steps abs-max-steps)))

(decoding-rule-pack LatentBellmanRulePack.
  pack-id:  'latent-bellman
  laws:     (latent-bellman-horizon-cap/meta)
  gates:    (bellman-latent-step-admissible?/meta
             two-sided-depth-spine-admissible?/meta
             dflash-midstep-delta-fault-required?/meta)
  arbiters: ())

(.def (LatentBellmanDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:               'latent-bellman
  paper-family:               'adaptive-spacetime-bellman-dflash
  owner-plane:                'std
  verification-mode:          'tri-epoch-dflash-verify
  lossless-exact?:            #t
  zero-ffi?:                  #t
  max-draft-width:            32
  bellman-step-admit?:        bellman-latent-step-admissible?
  two-sided-spine-admit?:     two-sided-depth-spine-admissible?
  midstep-delta-fault?:       dflash-midstep-delta-fault-required?
  latent-horizon-cap:         latent-bellman-horizon-cap
  rule-pack:                  LatentBellmanRulePack.
  tunable-schema:             (decoding-rule-pack-tunable-schema LatentBellmanRulePack.))

(validate-decoding-algorithm! LatentBellmanDecodingProto.)

(def %lb-proto LatentBellmanDecodingProto.)
(def %lb-bellman? bellman-latent-step-admissible?)
(def %lb-spine? two-sided-depth-spine-admissible?)
(def %lb-delta-fault? dflash-midstep-delta-fault-required?)
(def %lb-horizon-cap latent-bellman-horizon-cap)

(.def std-decoding-latent-bellman-feature
  feature: 'std-decoding-latent-bellman
  implementation: 'bellman-latent-loop-and-dflash-handoff-spec
  (LatentBellmanDecodingProto. := %lb-proto)
  (bellman-latent-step-admissible? := %lb-bellman?)
  (two-sided-depth-spine-admissible? := %lb-spine?)
  (dflash-midstep-delta-fault-required? := %lb-delta-fault?)
  (latent-bellman-horizon-cap := %lb-horizon-cap)
  (rule-pack := (.@ %lb-proto rule-pack))
  (tunable-schema := (.@ %lb-proto tunable-schema)))

(def (EnableStdDecodingLatentBellman (inherited :~ object?))
  (.o (:: self inherited)
      (latent-bellman := std-decoding-latent-bellman-feature)))
