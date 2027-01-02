;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types & Scope Contract for Top-Level `Reasoning.evolution` Feature
;;; `(evolution +causal-anti-collapse)`
;;; (`reasoning/evolution/features/causal-anti-collapse/types.ss`).
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `runtime/*` imports, ZERO `server/*` imports.

(import (only-in :clan/poo/type define-type Type.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(declare (block) (standard-bindings) (extended-bindings))

(export
  (struct-out causal-anti-collapse-session)
  (struct-out causal-anti-collapse-verdict)
  CausalAntiCollapseSessionType
  CausalAntiCollapseVerdictType
  CausalAntiCollapseFeatureContract)

;; Live per-turn Causal Anti-Collapse Reasoning State uniting all four top-level
;; `reasoning/` strata (`temporal-causality -> evidence -> lineage -> evolution`).
(defstruct causal-anti-collapse-session
  ((wave                   : :fixnum)
   (in-think?              : :boolean)
   (premise-key            : :symbol)
   (premise-ver            : :fixnum)
   (k-max                  : :fixnum)
   (known-k                : :fixnum)
   (hardness               : :fixnum)
   (loop-core              : :fixnum)
   (lyap-state             : :t)       ;; `epistemic-lyapunov-state`
   (ban-store              : :t)       ;; `axiom-ban-store`
   (confidence-grad        : :t)       ;; `evidence-confidence-gradient`
   (prov60                 : :integer) ;; unboxed 60-bit `(epoch12, cutPos16, risk32)`
   (consec-stalls          : :fixnum)
   (last-transition-wave   : :fixnum)
   (last-damping-delta     : :flonum)
   (clause-buf             : :string)
   (seen-exact-ht          : :t)       ;; hash-table: fnv1a-64 -> count
   (seen-skeleton-ht       : :t)       ;; hash-table: skeleton-fnv1a-64 -> count
   (decaying-bans          : :list)    ;; list of `(tok-id age-waves premise-ver)`
   ;; Live telemetry counters
   (novel-clauses          : :fixnum)
   (duplicate-clauses      : :fixnum)
   (skeleton-loops         : :fixnum)
   (lyapunov-admitted      : :fixnum)
   (lyapunov-stalls        : :fixnum)
   (bans-rehabilitated     : :fixnum)
   (hysteresis-suppressed  : :fixnum)
   (clause-novel-this-wave? : :boolean)
   (clause-dup-this-wave?  : :boolean)
   (clause-skel-this-wave? : :boolean)
   ;; Rolling Shannon token-trigram novelty & non-resettable collapse-debt state
   (tok-ring               : :s32vector)
   (tok-ring-len           : :fixnum)
   (tok-ring-pos           : :fixnum)
   (clause-toks-rev        : :list)
   (rolling-d3-bp          : :fixnum)
   (collapse-debt          : :fixnum)
   (fuzzy-loops            : :fixnum)
   (subspace-escapes       : :fixnum)
   (clause-fuzzy-this-wave? : :boolean)
   ;; Pre-collapse tendency, recent-32 liveness, online self-adaptation & clean-history checkpoint
   (recent32-d3-bp         : :fixnum)
   (prev-d3-bp             : :fixnum)
   (echo-hit-bits          : :fixnum)
   (echo-rate-bp           : :fixnum)
   (regime                 : :symbol)
   (live-margin-nats       : :flonum)
   (clean-kv-pos           : :fixnum)
   (excises-used           : :fixnum)
   ;; Zero-alloc stamped open-addressed scratch (`512` slots) + `tok-ring-len` d3/r32 cache
   (scratch-keys           : :s64vector)
   (scratch-stamps         : :u32vector)
   (scratch-stamp          : :fixnum)
   (cached-d3-ring-len     : :fixnum)
   (cached-d3-bp           : :fixnum)
   (cached-r32-bp          : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-anti-collapse-session)

;; Single-wave verdict emitted by `CausalAntiCollapseGovernor.` (`extraGpuWaves == 0`).
(defstruct causal-anti-collapse-verdict
  ((stagnant?               : :boolean)
   (skeleton-loop?          : :boolean)
   (lyapunov-admitted?      : :boolean)
   (novel-clause?           : :boolean)
   (rehabilitated?          : :boolean)
   (close-think-recommended? : :boolean)
   (unrecoverable-stop?     : :boolean)
   (damping-delta           : :flonum)
   (active-damped-toks      : :list)
   (risk-milli              : :integer)
   (culprit-cut-pos         : :fixnum)
   (consec-stalls           : :fixnum)
   (rolling-d3-bp           : :fixnum)
   (collapse-debt           : :fixnum)
   (subspace-ban-toks       : :list)
   (recent32-d3-bp          : :fixnum)
   (regime                  : :symbol)
   (excise-to-pos           : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-anti-collapse-verdict)

(define-type (CausalAntiCollapseSessionType @ Type.)
  .element?: causal-anti-collapse-session?)

(define-type (CausalAntiCollapseVerdictType @ Type.)
  .element?: causal-anti-collapse-verdict?)

(def CausalAntiCollapseFeatureContract
  (make-feature-scope-contract
    'reasoning/evolution/causal-anti-collapse-feature
    'causal-anti-collapse
    'causal-anti-collapse
    'four-stratum-reasoning-causal-anti-collapse-governor
    required-export-slot: 'create-session))
