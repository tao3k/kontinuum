;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Unified Yuanxu `objects` role for `Reasoning.temporal-causality`:
;;; consolidates Bi-Temporal Fact Store (`store.ss`), Causal IR & Verifier,
;;; Context Ledger (`context-ledger.ss`), and Live `<think>` Ascent Deduction
;;; & Streaming Rewind (`think-deduction.ss`, `think-stream.ss`).
(import "store.ss"
        "causal-ir-kernel.ss"
        "causal-dag-planner.ss"
        "causal-abduction-loop.ss"
        "causal-cert-verifier.ss"
        "context-ledger.ss"
        "think-risk-semiring.ss"
        "think-deduction.ss"
        "think-stream.ss"
        "think-convergence-governor.ss"
        "think-stagnation-and-branch-governor.ss")
(export (import: "store.ss")
        (import: "causal-ir-kernel.ss")
        (import: "causal-dag-planner.ss")
        (import: "causal-abduction-loop.ss")
        (import: "causal-cert-verifier.ss")
        (import: "context-ledger.ss")
        (import: "think-risk-semiring.ss")
        (import: "think-deduction.ss")
        (import: "think-stream.ss")
        (import: "think-convergence-governor.ss")
        (import: "think-stagnation-and-branch-governor.ss"))
