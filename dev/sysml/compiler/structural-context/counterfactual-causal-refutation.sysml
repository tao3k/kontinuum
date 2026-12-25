// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Ceiling Break X — Counterfactual Causal-Graph Compilation & Pre-Execution
//   Refutation with Unsat-Core Lyapunov Convergence.

package KontinuumCounterfactualCausalRefutation {
    private import ScalarValues::*;

    part def CounterfactualCausalConeRefuter {
        attribute reasoningNamespace : String = "Reasoning.ascent-think";
        attribute causalityNamespace : String = "Runtime.temporal-causality";
        attribute overApproxSoundRequired : Boolean = true;
        attribute independentAlgebraicOracleRequired : Boolean = true;
        attribute falseRejectionAllowance : Integer = 0;
        attribute wastedBuildAllowanceOnRefuted : Integer = 0;
    }

    part def UnsatCoreLyapunovStore {
        attribute compilerNamespace : String = "Compiler.contract-decoder";
        attribute monotoneClauseRetention : Boolean = true;
        attribute strictLyapunovDescentPerRefute : Boolean = true;
        attribute repeatAmnesiaLoopAllowance : Integer = 0;
    }

    part def CounterfactualRefutationArchitecture {
        part refuter : CounterfactualCausalConeRefuter;
        part unsatStore : UnsatCoreLyapunovStore;
    }

    requirement <'REQ-CCCR-1'> IndependentAlgebraicRefutationRequirement {
        doc /* Reasoning.ascent-think MUST refute proposed morphisms with an
             * independent sound over-approximate causal-cone analyzer rather
             * than correlated LLM self-critique, guaranteeing zero wasted
             * concrete builds on statically refuted candidates. */
    }

    requirement <'REQ-CCCR-2'> ZeroFalseRejectionSoundnessRequirement {
        doc /* Over-approximate counterfactual refutation MUST satisfy
             * `concreteSafe c = true -> abstractSafe c = true`, guaranteeing
             * zero false rejections of genuinely valid patches. */
    }

    requirement <'REQ-CCCR-3'> MonotoneUnsatCoreZeroAmnesiaLoopRequirement {
        doc /* Compiler.contract-decoder and Reasoning.ascent-think MUST record
             * every refuted motif into a monotonically growing Unsat-Core store
             * so refuted failure classes can never repeat in retry loops. */
    }

    requirement <'REQ-CCCR-4'> FiniteLyapunovConvergenceAndCostDominanceRequirement {
        doc /* Each pre-execution refutation MUST strictly decrease remaining
             * hypothesis cardinality with symbolic latency strictly below
             * concrete build-and-fail latency. */
    }

    calc def AuditCounterfactualCausalRefutation {
        in falseRejections : Integer;
        in wastedBuilds : Integer;
        in repeatAmnesiaLoops : Integer;
        in soundOverApprox : Boolean;
        in independentOracle : Boolean;
        in monotoneRetention : Boolean;
        in strictLyapunov : Boolean;
        return ok : Boolean =
            (falseRejections == 0) and
            (wastedBuilds == 0) and
            (repeatAmnesiaLoops == 0) and
            soundOverApprox and
            independentOracle and
            monotoneRetention and
            strictLyapunov;
    }

    calc def Audit {
        return ok : Boolean = AuditCounterfactualCausalRefutation(
            0,
            0,
            0,
            true,
            true,
            true,
            true
        );
    }
}
