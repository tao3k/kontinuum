;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +structural-grammar)`.
;;; Exposes the single authoritative `gerbil-parser` grammar catalog registry,
;;; bounded compilation sandbox, two-stage promotion firewall, turn-pinned
;;; immutable snapshot store, persistent `lr-checkpoint` streaming oracle,
;;; 6-guard unified incremental CST R0 verifier, and canonical flush sequencer
;;; so serving layers invoke DecodeEngine strictly as leaf callers.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "registry.ss"
        "engine.ss"
        "grammar-frontends.ss")

(export DecodeStructuralGrammarExports
        EnableDecodeStructuralGrammar)

(def DecodeStructuralGrammarExports
  (.o (feature := 'decode-single-authority-structural-grammar)
      (implementation := 'decode-gerbil-parser-lr-structural-zero-dram-engine)
      (library := 'tao3k/kontinuum/runtime/decode/features/structural-grammar/interface)
      (grammar-registry := GrammarCatalogRegistry.)
      (lr-engine := LrStructuralZeroDramEngine.)
      (create-registry := create-grammar-catalog-registry)
      (default-registry := default-grammar-catalog-registry)
      (reset-registry! := reset-grammar-catalog-registry!)
      (registry-epoch := grammar-registry-current-epoch)
      (registry-lookup := grammar-registry-lookup)
      (registry-list-ids := grammar-registry-list-ids)
      (registry-stats := grammar-registry-stats)
      (compile-sandboxed := compile-grammar-ir-sandboxed)
      (synthesis-roi-admissible? := grammar-synthesis-roi-admissible?)
      (record-format-observation! := record-grammar-format-observation!)
      (register-synthesized! := register-synthesized-grammar!)
      (register-operator! := register-operator-grammar!)
      (promote-to-r1-hard! := promote-grammar-to-r1-hard!)
      (pin-turn-snapshot := pin-turn-grammar-snapshot)
      (make-bpe-codec := make-closure-bpe-codec-iface)
      (make-asp-marlin-overlay := make-asp-marlin-turn-overlay-iface)
      (verify-bpe-roundtrip := verify-bpe-roundtrip-forced-chain)
      (make-lr-oracle := make-lr-structural-oracle-iface)
      (fork-lr-oracle := lr-structural-oracle-fork)
      (pass0-seeds := lr-structural-oracle-pass0-seeds)
      (verify-six-guard-r0 := verify-six-guard-cst-r0-reuse)
      (compute-flush-plan := compute-canonical-flush-plan)
      (verify-flush-order := verify-canonical-flush-order)
      (registry-telemetry := grammar-catalog-telemetry-snapshot)
      (engine-telemetry := lr-structural-telemetry-snapshot)
      (parser-frontends := GerbilParserR1R0Frontends.)
      (compile-antlr4! := compile-antlr4-r1-grammar!)
      (compile-iso-bnf! := compile-iso-bnf-r1-grammar!)
      (compile-json-schema! := compile-json-schema-r1-grammar!)
      (compile-json-template! := compile-json-template-r1-grammar!)
      (derive-r0-receipt := derive-incremental-r0-cst-receipt)
      (derive-r0-spans := derive-incremental-r0-cst-spans)))

(def (EnableDecodeStructuralGrammar (inherited :~ object?))
  (.o (:: self inherited)
      (structural-grammar := DecodeStructuralGrammarExports)))
