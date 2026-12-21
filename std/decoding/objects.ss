;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Standard Decoding Algorithms & Shannon/BPAT Governance Core (`Std.Decoding`,
;;; `InramHeadroomQ4ArenaAndStdDecodingPurityLaw.lean` Theorems 9-15).
;;;
;;; Strictly ZERO upward imports (`Std` plane only), ZERO C/FFI, 1-to-1 with Lean 4.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/protocols/decoding-contract
        "types.ss")

(declare (block) (standard-bindings) (extended-bindings))

(export
  +std-decoding-quantum-4to8-max-bps+
  decoding-ratio-bps
  decoding-quantum-step-4-to-8-admitted?
  eagle-adaptive-tree-width
  bpat-renewal-reward-admits?
  jacobi-adaptive-window-width
  BpatGovernorDecodingProto.
  DflashDecodingProto.
  Eagle3DecodingProto.
  Eagle4DecodingProto.
  JacobiDecodingProto.
  canonical-std-decoding-specs)

(def +std-decoding-quantum-4to8-max-bps+ 11800)

;; Pure integer basis-point ratio (`ratioBps` in Lean 4).
(def (decoding-ratio-bps (num : :fixnum) (den : :fixnum)) => :fixnum
  (if (fx<= den 0)
    999999
    (fxquotient (fx* num 10000) den)))

;; Pure `4 -> 8` quantum fill admission (`quantumStep4To8Admitted` in Lean 4):
;; admits stepping from `B = 4` to `B = 8` iff `tau(8)/tau(4) <= 1.18` (`11800 bps`).
(def (decoding-quantum-step-4-to-8-admitted? (b4-us : :fixnum) (b8-us : :fixnum)) => :boolean
  (fx<= (decoding-ratio-bps b8-us b4-us) +std-decoding-quantum-4to8-max-bps+))

;; Pure EAGLE-3 / EAGLE-4 0-regret Shannon renewal-reward tree width governor
;; (`eagleAdaptiveTreeWidth` in Lean 4, Theorems 12-13):
;; collapses strictly to `B = 1` whenever `E[N(2)] <= tau(2)`, and bounds width
;; within `[1, min(max-draft-width, hw-cap)]`.
(def (eagle-adaptive-tree-width
       (exp-tokens-b2-milli : :fixnum)
       (tau2-milli : :fixnum)
       (desired-width : :fixnum)
       (max-draft-width : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmin max-draft-width hw-cap)))
    (cond
      ((fx<= cap 1) 1)
      ((fx<= exp-tokens-b2-milli tau2-milli) 1)
      (else (fxmax 2 (fxmin cap desired-width))))))

;; Pure Shannon/BPAT renewal-reward admission: admits speculative wave iff
;; expected committed tokens per wave strictly exceeds relative wave cost `tau(B)`.
(def (bpat-renewal-reward-admits?
       (exp-tokens-milli : :fixnum)
       (tau-milli : :fixnum)
       (margin-milli : :fixnum := 0)) => :boolean
  (fx> exp-tokens-milli (fx+ tau-milli (fxmax 0 margin-milli))))

;; Pure Jacobi fixed-point lookahead window sizing (0-regret bounded in `[1, cap]`).
(def (jacobi-adaptive-window-width
       (ngram-hit-len : :fixnum)
       (accept-streak : :fixnum)
       (hw-cap : :fixnum)) => :fixnum
  (let ((cap (fxmax 1 (fxmin 16 hw-cap))))
    (cond
      ((fx<= ngram-hit-len 0) 1)
      ((fx>= accept-streak 2) (fxmin cap (fx+ 1 ngram-hit-len)))
      (else (fxmin (fxmin 8 cap) (fx+ 1 ngram-hit-len))))))

;; Canonical POO Prototypes for Standard Exact Decoding Algorithms (all validated fail-closed).
(.def (BpatGovernorDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'bpat-governor
  paper-family:      'shannon-bpat
  owner-plane:       'std
  verification-mode: 'governor
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  admits?:           bpat-renewal-reward-admits?
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?)

(.def (DflashDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'dflash
  paper-family:      'block-diffusion
  owner-plane:       'std
  verification-mode: 'block-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  initial-active-block-size: (lambda ((eff-blk : :fixnum)) (if (fx>= eff-blk 8) 8 4))
  step-4-to-8?:      decoding-quantum-step-4-to-8-admitted?)

(.def (Eagle3DecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'eagle3
  paper-family:      'feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  tap-layer-count:   3
  select-width:      eagle-adaptive-tree-width)

;; EAGLE-4 extends EAGLE-3 via open-recursive POO inheritance (wider adaptive multi-branch tree).
(.def (Eagle4DecodingProto. self [Eagle3DecodingProto.])
  algorithm-id:      'eagle4
  paper-family:      'scalable-feature-tree-drafter
  owner-plane:       'std
  verification-mode: 'tree-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   32
  adaptive-depth?:   #t
  select-width:      eagle-adaptive-tree-width)

(.def (JacobiDecodingProto. self [DecodingAlgorithmBase.])
  algorithm-id:      'jacobi
  paper-family:      'fixed-point-jacobi
  owner-plane:       'std
  verification-mode: 'fixed-point-verify
  lossless-exact?:   #t
  zero-ffi?:         #t
  max-draft-width:   16
  select-width:      jacobi-adaptive-window-width)

(def (canonical-std-decoding-specs)
  (list DflashDecodingProto.
        Eagle3DecodingProto.
        Eagle4DecodingProto.
        JacobiDecodingProto.
        BpatGovernorDecodingProto.))

(for-each validate-decoding-algorithm! (canonical-std-decoding-specs))
