;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object
        (only-in "../../funflow/formal-contract/objects.ss"
                 make-formal-proof-funflow))
(export FormatMmapParserSafetyDescriptor
        FormatMmapParserSafetyFunflow)

(.def FormatMmapParserSafetyDescriptor
  model-id: 'format-mmap-parser-safety
  spec-file: "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety.qnt"
  adversarial-file: "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety_adversarial.qnt"
  invariants: '(invStHdrSafe
                invGgufCursorSafe
                invGgufAlignPow2
                invShardPathSafe
                invFanoutSpansDisjoint
                invAll))

(def FormatMmapParserSafetyFunflow
  (make-formal-proof-funflow
    identity: 'format-mmap-parser-safety
    scope-paths: '("csrc/formats/gguf.c"
                   "csrc/formats/safetensors.c"
                   "csrc/formats/safetensors_common.c"
                   "models/oracles/spec-batch-oracles.ss"
                   "server/compute-plane/batch-prep.ss")
    quint-spec: "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety.qnt"
    quint-adversarial: "dev/proofs/quint/format-mmap-parser-safety/format_mmap_parser_safety_adversarial.qnt"
    quint-invariant: "invAll"
    lean-suites: '("dev/proofs/lean/FormatMmapParserAndSpanFanoutSafety.lean")
    cbmc-harnesses: '("dev/proofs/cbmc/format-mmap-parser-c11/harness.c")))
