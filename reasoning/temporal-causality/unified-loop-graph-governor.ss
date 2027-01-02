;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Dual-Timescale Epistemic Governor (`Reasoning.temporal-causality`):
;;; 12-outcome Evolution x Reasoning halt lattice, bounded-det scheduler,
;;; scale-invariant KV-discounted VOI, cumulative conformal risk ledger,
;;; dual surgical culprit rewind, Quarantine-Before-Recall, and AR01/AR05
;;; deterministic-verifier weighted quorum.
;;;
;;; Bound 1-to-1 with `UnifiedLoopGraphEpistemicEvolutionLaw.{Core,BusinessProtocols,StrengtheningAndItf}`
;;; (`DomainEquivalenceOracle` laws 175, 176, 178, 182, 183).
;;; Layer 6 pure Gerbil Scheme: ZERO `runtime/*` imports, ZERO C/FFI, ZERO OS mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o force-object)
        (only-in :std/list/list filter)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  UnifiedLoopGraphGovernorProto.
  +evolution-quorum-threshold+
  (struct-out unified-halt-inputs)
  (struct-out bounded-det-schedule-state)
  (struct-out conformal-risk-ledger)
  (struct-out dual-memory-partition)
  default-unified-loop-graph-governor-telemetry-sink
  unified-loop-graph-governor-metrics
  reset-unified-loop-graph-governor-metrics!
  unified-halt-action->code
  decide-unified-epistemic-halt
  step-bounded-det-schedule
  kv-discounted-turn-cost
  evolution-voi-continue?
  context-evidence-admitted?
  make-conformal-risk-ledger-init
  conformal-risk-ledger-admit?
  conformal-risk-ledger-admit!
  dual-surgical-culprit-rewind
  verifier-principal-weight
  verifier-principal-eligible?
  verifier-quorum-admitted?
  verifier-principal-mask-admitted?)

(def +evolution-quorum-threshold+ 5)

;; ── 1. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-unified-loop-graph-governor-telemetry-sink
  (make-still-telemetry-sink
    8
    '(ulge-halt-evals
      ulge-det-dispatches
      ulge-synth-dispatches
      ulge-risk-admits
      ulge-risk-rejects
      ulge-quorum-admits
      ulge-quorum-rejects
      ulge-surgical-rewinds)))

(def (%ulge-gov-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-unified-loop-graph-governor-telemetry-sink slot delta))
  (void))

(def (%ulge-gov-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-unified-loop-graph-governor-telemetry-sink slot)))
    s))

(def (reset-unified-loop-graph-governor-metrics!) => :void
  (telemetry-sink-reset! default-unified-loop-graph-governor-telemetry-sink)
  (void))

(def (unified-loop-graph-governor-metrics) => :list
  [['halt-evals        . (%ulge-gov-tel-ref 0)]
   ['det-dispatches    . (%ulge-gov-tel-ref 1)]
   ['synth-dispatches  . (%ulge-gov-tel-ref 2)]
   ['risk-admits       . (%ulge-gov-tel-ref 3)]
   ['risk-rejects      . (%ulge-gov-tel-ref 4)]
   ['quorum-admits     . (%ulge-gov-tel-ref 5)]
   ['quorum-rejects    . (%ulge-gov-tel-ref 6)]
   ['surgical-rewinds  . (%ulge-gov-tel-ref 7)]])

;; ── 2. Typed Transparent State & Input Records ───────────────────────────────

(defstruct unified-halt-inputs
  ((gov-healthy?             : :boolean)
   (admissible?              : :boolean)
   (goals-discharged?        : :boolean)
   (cyclic-scc?              : :boolean)
   (has-termination-contract? : :boolean)
   (strict-cycle-or-stutter? : :boolean)
   (ceiling-verified?        : :boolean)
   (target-infeasible?       : :boolean)
   (lyapunov-plateau?        : :boolean)
   (human-blocked?           : :boolean)
   (ready-det-tasks          : :integer)
   (det-consec-steps         : :integer)
   (max-det-consec           : :integer)
   (voi-dominated?           : :boolean)
   (ready-synth-holes        : :integer)
   (epoch-steps              : :integer)
   (epoch-fuse-cap           : :integer))
  transparent: #t
  final: #t)

(defstruct bounded-det-schedule-state
  ((consec-det     : :integer)
   (max-det-consec : :integer)
   (synth-steps    : :integer)
   (det-steps      : :integer))
  transparent: #t
  final: #t)

(defstruct conformal-risk-ledger
  ((tau-cert      : :integer)
   (admitted-risk : :integer)
   (stage-count   : :integer))
  transparent: #t
  final: #t)

(defstruct dual-memory-partition
  ((orth-lemmas      : :integer)
   (culprit-lemmas   : :integer)
   (orth-kv-slabs    : :integer)
   (culprit-kv-slabs : :integer))
  transparent: #t
  final: #t)

;; ── 3. Unified 12-Outcome Halt Lattice (Law 175) & Bounded-Det Scheduler ─────

(def (unified-halt-action->code (action : :symbol)) => :fixnum
  (match action
    ('halt-governance-blocked     0)
    ('halt-obligation-discharged  1)
    ('halt-cycle-oscillation      2)
    ('halt-theoretical-ceiling    3)
    ('halt-physical-infeasible    4)
    ('halt-lyapunov-plateau       5)
    ('halt-human-blocked          6)
    ('dispatch-deterministic-task 7)
    ('halt-voi-dominated          8)
    ('halt-frontier-quiescent     9)
    ('halt-epoch-safety-fuse      10)
    ('dispatch-synthesis-hole     11)
    (else (error "unknown unified epistemic halt action" action))))

;; Priority order: Governance > Discharged > Ungoverned-SCC/Cycle > Ceiling >
;; Infeasible > Admissibility-Guarded Plateau > Human-Blocked > Bounded-Det >
;; VOI-Dominated > Quiescent > Epoch-Scoped Fuse > Synthesis-Hole.
(def (decide-unified-epistemic-halt (in : unified-halt-inputs)) => :symbol
  (%ulge-gov-tel! 0 1)
  (def action
    (cond
      ((not in.gov-healthy?) 'halt-governance-blocked)
      ((and in.admissible? in.goals-discharged?) 'halt-obligation-discharged)
      ((or (and in.cyclic-scc? (not in.has-termination-contract?))
           in.strict-cycle-or-stutter?)
       'halt-cycle-oscillation)
      ((and in.admissible? in.ceiling-verified?) 'halt-theoretical-ceiling)
      ((and in.admissible? in.target-infeasible?) 'halt-physical-infeasible)
      ((and in.admissible? in.lyapunov-plateau?) 'halt-lyapunov-plateau)
      (in.human-blocked? 'halt-human-blocked)
      ((and (> in.ready-det-tasks 0) (< in.det-consec-steps in.max-det-consec))
       'dispatch-deterministic-task)
      (in.voi-dominated? 'halt-voi-dominated)
      ((= in.ready-synth-holes 0) 'halt-frontier-quiescent)
      ((>= in.epoch-steps in.epoch-fuse-cap) 'halt-epoch-safety-fuse)
      (else 'dispatch-synthesis-hole)))
  (match action
    ('dispatch-deterministic-task (%ulge-gov-tel! 1 1))
    ('dispatch-synthesis-hole     (%ulge-gov-tel! 2 1))
    (else (void)))
  action)

(def (step-bounded-det-schedule (st : bounded-det-schedule-state)
                                (ready-det? : :boolean)
                                (ready-synth? : :boolean))
  (cond
    ((and ready-det? (< st.consec-det st.max-det-consec))
     (values 'run-det
             (make-bounded-det-schedule-state
               (+ st.consec-det 1) st.max-det-consec st.synth-steps (+ st.det-steps 1))))
    (ready-synth?
     (values 'run-synth
             (make-bounded-det-schedule-state
               0 st.max-det-consec (+ st.synth-steps 1) st.det-steps)))
    (else (values 'run-det st))))

;; ── 4. Scale-Invariant KV-Discounted VOI (Law 176) & Evidence Gate (Law 178) ─

(def (kv-discounted-turn-cost (base-cost : :integer)
                              (prefill-unit : :integer)
                              (decode-unit : :integer)
                              (prompt-tokens : :integer)
                              (cached-tokens : :integer)
                              (gen-tokens : :integer)) => :integer
  (def eff-cached (min cached-tokens prompt-tokens))
  (+ base-cost
     (* prefill-unit (- prompt-tokens eff-cached))
     (* decode-unit gen-tokens)))

(def (evolution-voi-continue? (voi-gain : :integer)
                              (base-cost : :integer)
                              (prefill-unit : :integer)
                              (decode-unit : :integer)
                              (prompt-tokens : :integer)
                              (cached-tokens : :integer)
                              (gen-tokens : :integer)) => :boolean
  (> voi-gain
     (kv-discounted-turn-cost base-cost prefill-unit decode-unit
                              prompt-tokens cached-tokens gen-tokens)))

(def (context-evidence-admitted? (margin-bp : :integer)
                                 (min-margin-bp : :integer)
                                 (proposer-id : :integer)
                                 (endorser-id : :integer)
                                 (open-defeaters : :integer)
                                 (trusted-internal? : :boolean)
                                 (independent-endorsed? : :boolean)) => :boolean
  (and (>= margin-bp min-margin-bp)
       (not (= proposer-id endorser-id))
       (= open-defeaters 0)
       (or trusted-internal? independent-endorsed?)))

;; ── 5. Hardened Cumulative Conformal Risk Ledger (Law 182) & Surgical Rewind ─

(def (make-conformal-risk-ledger-init (tau-cert : :integer)) => conformal-risk-ledger
  (make-conformal-risk-ledger tau-cert 0 0))

(def (conformal-risk-ledger-admit? (ledger : conformal-risk-ledger)
                                   (stage-risk : :integer)) => :boolean
  (<= (+ ledger.admitted-risk stage-risk) ledger.tau-cert))

;; Rejects any split-stage sequence whose cumulative risk exceeds `tau-cert`.
(def (conformal-risk-ledger-admit! (ledger : conformal-risk-ledger)
                                   (stage-risk : :integer))
  (if (conformal-risk-ledger-admit? ledger stage-risk)
    (begin
      (%ulge-gov-tel! 3 1)
      (make-conformal-risk-ledger
        ledger.tau-cert
        (+ ledger.admitted-risk stage-risk)
        (+ ledger.stage-count 1)))
    (begin
      (%ulge-gov-tel! 4 1)
      #f)))

(def (dual-surgical-culprit-rewind (part : dual-memory-partition)) => dual-memory-partition
  (%ulge-gov-tel! 7 1)
  (make-dual-memory-partition part.orth-lemmas 0 part.orth-kv-slabs 0))

;; ── 6. AR01/AR05 Deterministic-Verifier Weighted Quorum (Law 183) ────────────

(def (verifier-principal-weight (principal : :symbol)) => :fixnum
  (match principal
    ('lean-poo-kernel         3)
    ('quint-bmc-model-checker 2)
    ('native-host-oracle      2)
    ('human-steward           3)
    ('ai-proposer             1)
    ('llm-judge               0)
    (else                     0)))

(def (verifier-principal-eligible? (principal : :symbol)) => :boolean
  (match principal
    ((or 'lean-poo-kernel 'quint-bmc-model-checker 'native-host-oracle 'human-steward) #t)
    (else #f)))

(def (%dedup-symbols (xs : :list)) => :list
  (let lp ((rest xs) (seen '()) (acc '()))
    (match rest
      ([] (reverse acc))
      ([p . tl]
       (if (memq p seen)
         (lp tl seen acc)
         (lp tl [p seen ...] [p acc ...]))))))

(def (verifier-quorum-admitted? (approvers : :list)) => :boolean
  (def eligible (filter verifier-principal-eligible? (%dedup-symbols approvers)))
  (def weight   (foldl (lambda (p acc) (+ acc (verifier-principal-weight p))) 0 eligible))
  (def ok?      (>= weight +evolution-quorum-threshold+))
  (%ulge-gov-tel! (if ok? 5 6) 1)
  ok?)

(def (verifier-principal-mask-admitted? (principal-mask : :integer)) => :boolean
  (def (bit? k) (not (zero? (bitwise-and (arithmetic-shift principal-mask (- k)) 1))))
  (def approvers
    (append (if (bit? 0) '(lean-poo-kernel) '())
            (if (bit? 1) '(quint-bmc-model-checker) '())
            (if (bit? 2) '(native-host-oracle) '())
            (if (bit? 3) '(human-steward) '())
            (if (bit? 4) '(ai-proposer) '())
            (if (bit? 5) '(llm-judge) '())))
  (verifier-quorum-admitted? approvers))

;; ── 7. Open `:clan/poo` CLOS-MOP Prototype ───────────────────────────────────

(.def (UnifiedLoopGraphGovernorProto. self)
  feature-name:           'unified-loop-graph-epistemic-governor
  implementation-name:    'dual-timescale-halt-lattice-conformal-quorum-governor
  quorum-threshold:       +evolution-quorum-threshold+
  decide-halt:            decide-unified-epistemic-halt
  step-bounded-det:       step-bounded-det-schedule
  voi-continue?:          evolution-voi-continue?
  admit-evidence?:        context-evidence-admitted?
  admit-conformal-risk!:  conformal-risk-ledger-admit!
  surgical-rewind:        dual-surgical-culprit-rewind
  quorum-admitted?:       verifier-quorum-admitted?)

(force-object UnifiedLoopGraphGovernorProto.)
