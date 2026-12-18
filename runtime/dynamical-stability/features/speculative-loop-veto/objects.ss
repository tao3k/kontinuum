;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature: Anti-Loop Speculative Acceptance Gate & `B > 1` Partial-Wave Causal Truncation
;;; (`runtime/dynamical-stability/features/speculative-loop-veto/objects.ss`, `ADS-7`).
;;;
;;; Architectural Highlights (`ADS-7` × `ADS-9`):
;;;   - ZERO modifications to `std/algorithms/suffix-automaton.ss`!
;;;   - Uses native POO `(:: self inherited)` C4 composition (`EnableAntiLoopSpeculativeVeto`)
;;;     to decorate `SuffixTreeDrafter.` cleanly inside `runtime/dynamical-stability/`.
;;;   - Prevents `RED-NEG-ADS-11` (Suffix-Automaton Death-Loop Turbocharger) by vetoing
;;;     speculative drafts (`admittedDraftLen = 0`) whenever a periodic generated tail is active.
;;;   - Enforces `ADS-7b` partial-wave causal truncation (`committedEgress <= basePos + haltOffset <= basePos + waveBatch`,
;;;     `kvEpoch == gdnEpoch`) when a `B > 1` verification batch halts mid-wave.

(import (only-in :clan/poo/object .def .o .@ object?)
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/runtime/dynamical-stability/types)

(declare (block) (standard-bindings) (extended-bindings))

(export
  admitted-speculative-draft-len
  info-bearing-accepted-tokens
  plan-partial-wave-causal-truncation
  detect-periodic-token-tail?
  EnableAntiLoopSpeculativeVeto
  AntiLoopSuffixDrafter.
  SpeculativeLoopVeto.
  SpeculativeLoopVetoExports
  EnableSpeculativeLoopVeto)

;; Bit-identical to Lean 4 `admittedSpeculativeDraftLen` (`ADS-7a`).
(def (admitted-speculative-draft-len
       (periodic-draft-span? : :boolean)
       (raw-draft-len : :fixnum)) => :fixnum
  (if periodic-draft-span? 0 (fxmax 0 raw-draft-len)))

;; Bit-identical to Lean 4 `infoBearingAcceptedTokens` (`RED-NEG-ADS-11`).
(def (info-bearing-accepted-tokens
       (periodic-draft-span? : :boolean)
       (raw-accepted : :fixnum)) => :fixnum
  (if periodic-draft-span? 0 (fxmax 0 raw-accepted)))

;; Bit-identical to Lean 4 `ADS-7b` partial-wave causal truncation planner.
(def (plan-partial-wave-causal-truncation
       (committed-egress : :fixnum)
       (base-pos : :fixnum)
       (halt-offset : :fixnum)
       (wave-batch : :fixnum)) => partial-wave-commit-plan
  (let ((ok? (and (fx<= committed-egress base-pos)
                  (fx>= halt-offset 0)
                  (fx>= wave-batch 1)
                  (fx<= halt-offset wave-batch))))
    (if ok?
      (let ((new-pos (fx+ base-pos halt-offset)))
        (make-partial-wave-commit-plan #t halt-offset new-pos new-pos new-pos))
      (make-partial-wave-commit-plan #f 0 base-pos base-pos base-pos))))

;; Zero-allocation `O(W_rec)` periodic suffix detector on an unboxed `s32vector` token buffer.
;; Enforces `ADS-SPEC-2` minimum sustained span (`p * eff-reps >= min-span`, default `8` tokens)
;; so doubled tokens (`p = 1, reps = 2..6` like C alignment spaces, `0x00`, `\n\n`, `**`) NEVER
;; false-trigger a limit cycle, while genuine loops (`p = 3, reps = 3` or `p = 4, reps = 3`) fire.
(def (detect-periodic-token-tail?
       (toks : :s32vector)
       (len : :fixnum)
       (max-period : :fixnum)
       (min-repeats : :fixnum := 2)
       (min-span : :fixnum := 8)) => :boolean
  (let ((base-reps (fxmax 2 min-repeats))
        (mp        (fxmax 1 max-period))
        (mspan     (fxmax 2 min-span)))
    (if (fx< len (fxmax base-reps mspan))
      #f
      (let try-p ((p 1))
        (if (fx> p mp)
          #f
          (let* ((need-reps (fxmax base-reps (fxquotient (fx+ mspan (fx- p 1)) p)))
                 (total     (fx* p need-reps)))
            (if (fx> total len)
              (try-p (fx+ p 1))
              (let ((span (fx* p (fx- need-reps 1)))
                    (base (fx- len total)))
                (let cmp ((i 0))
                  (cond
                    ((fx>= i span) #t)
                    ((fx= (s32vector-ref toks (fx+ base i))
                          (s32vector-ref toks (fx+ base (fx+ i p))))
                     (cmp (fx+ i 1)))
                    (else (try-p (fx+ p 1)))))))))))))

;; Native POO Mixin decorating `SuffixTreeDrafter.` (or any conforming drafter prototype)
;; via `(:: self inherited)` with zero edits to `std/algorithms/suffix-automaton.ss` (`ADS-9`)!
(def (EnableAntiLoopSpeculativeVeto (inherited :~ object?))
  (let ((base-propose-into! (.@ inherited propose-into!))
        (base-propose-tree  (.@ inherited propose-tree)))
    (.o (:: self inherited)
        (feature-name := 'antiloop-suffix-tree-drafter)
        (implementation-name := 'poo-decorated-antiloop-suffix-drafter)
        ;; Decorated linear draft proposal matching `SuffixTreeDrafter.propose-into!` parameter order:
        ;; `(sd max-gamma out-s32 periodic-draft-span? [out-off] [min-n-floor] [unique-short?])`
        ;; Vetoes (`0`) whenever `periodic-draft-span?` is active (`ADS-7a`).
        (propose-into-guarded! :=
          (lambda (sd max-gamma out-s32 periodic-draft-span? . rest)
            (if periodic-draft-span?
              0
              (let ((raw (apply base-propose-into! sd max-gamma out-s32 rest)))
                (admitted-speculative-draft-len #f raw)))))
        ;; Decorated speculative trie proposal: collapses to root-only (`1` node = cur-tok, 0 draft)
        ;; whenever `periodic-draft-span?` is active (`ADS-7a`).
        (propose-tree-guarded :=
          (lambda (sd cur-tok max-nodes max-branches toks-out pars-out periodic-draft-span? . rest)
            (if periodic-draft-span?
              (begin
                (s32vector-set! toks-out 0 cur-tok)
                (s32vector-set! pars-out 0 -1)
                1)
              (apply base-propose-tree sd cur-tok max-nodes max-branches toks-out pars-out rest)))))))

;; Ready-to-use POO prototype decorating Kontinuum's real `SuffixTreeDrafter.`!
(def AntiLoopSuffixDrafter.
  (EnableAntiLoopSpeculativeVeto SuffixTreeDrafter.))

(.def SpeculativeLoopVeto.
  feature-name:                  'dynamical-stability-speculative-loop-veto
  implementation-name:           'poo-decorated-antiloop-suffix-drafter-and-causal-truncation
  admitted-draft-len:            admitted-speculative-draft-len
  info-bearing-accepted-tokens:  info-bearing-accepted-tokens
  plan-partial-wave-truncation:  plan-partial-wave-causal-truncation
  detect-periodic-token-tail?:   detect-periodic-token-tail?
  decorate-drafter:              EnableAntiLoopSpeculativeVeto
  antiloop-drafter:              AntiLoopSuffixDrafter.)

(def SpeculativeLoopVetoExports
  (.o (feature := 'dynamical-stability-speculative-loop-veto)
      (implementation := 'poo-decorated-antiloop-suffix-drafter-and-causal-truncation)
      (library := 'tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/interface)
      (veto-prototype := SpeculativeLoopVeto.)
      (antiloop-drafter := AntiLoopSuffixDrafter.)
      (decorate-drafter := EnableAntiLoopSpeculativeVeto)
      (admitted-draft-len := admitted-speculative-draft-len)
      (info-bearing-accepted-tokens := info-bearing-accepted-tokens)
      (plan-partial-wave-truncation := plan-partial-wave-causal-truncation)
      (detect-periodic-token-tail? := detect-periodic-token-tail?)))

(def (EnableSpeculativeLoopVeto (inherited :~ object?))
  (.o (:: self inherited)
      (speculative-loop-veto := SpeculativeLoopVetoExports)))
