;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export Ptq1Q2tB1TgLutCustodyDescriptor
        Ptq1Q2tB1TgLutCustodyFunflow)

(.def Ptq1Q2tB1TgLutCustodyDescriptor
  model-id: 'ptq1-q2t-b1-tglut-custody
  spec-file: "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody.qnt"
  adversarial-file: "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody_adversarial.qnt"
  invariants: '(invFastMathLibStrictlyIsolated
                invTgLutSramAndZeroExtraWeightRam
                invLutBijectionExact
                invSsmF32Ab0UlpAndAligned
                invFwhtSimdBitmask0Ulp
                invAudit0UlpNeverTouchedFastMath
                invAll))

(def Ptq1Q2tB1TgLutCustodyFunflow
  (make-formal-proof-funflow
    identity: 'ptq1-q2t-b1-tglut-custody
    scope-paths: '("kernel/tile-pipeline/features/unary-quant-ast/unary-quant-single-batch-fast-ast.ss"
                   "csrc/backends/metal/metal_runtime.m"
                   "csrc/backends/metal/metal_q2t.m"
                   "csrc/backends/metal/metal_q2t_mmap.m"
                   "csrc/backends/metal/metal_exec.m"
                   "kernel/tile-pipeline/features/decode-ssm-ast/hybrid-ssm-ast.ss"
                   "csrc/backends/metal/metal_hybrid_ssm.m"
                   "kernel/tile-pipeline/features/decode-ssm-ast/looped-depth-ast.ss")
    quint-spec: "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody.qnt"
    quint-adversarial: "dev/proofs/quint/ptq1-q2t-b1-tglut-custody/ptq1_q2t_b1_tglut_custody_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/Ptq1Q2tB1TgLutRoofline.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/ptq1-q2t-b1-tglut-c11/harness.c")))
