;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-annihilation-plane/objects
;;; Feature:   EpistemicAnnihilationPlane (`A5`)
;;;
;;; Mounts all five opt-in runtime decode annihilation / coalescing / quotient /
;;; Trace-JIT engines into `DecodeEngine`'s sealed POO scope while preserving
;;; bit-identical default decode behavior when disabled (Lean 4 Theorem 55).
;;;
;;; Strictly ZERO C/FFI imports, ZERO raw mutexes, ZERO `server/*` imports.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        :tao3k/kontinuum/runtime/wavefront/device-cps-annihilation-driver
        :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
        :tao3k/kontinuum/runtime/wavefront/mimo-wave-coalescer
        "../../canonical-quotient-verifier.ss"
        "../../epistemic-trace-jit.ss")

(export
  EpistemicAnnihilationPlaneExports
  EnableEpistemicAnnihilationPlane)

(declare (block) (standard-bindings) (extended-bindings))

(def EpistemicAnnihilationPlaneExports
  (.o (feature := 'epistemic-annihilation-plane)
      (implementation := 'opt-in-super32-cps-mimo-quotient-trace-jit-plane)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-annihilation-plane/interface)
      (policy-base := EpistemicAnnihilationPolicyBase.)
      ;; 1. Device CPS FFN & Super32 GQA Annihilation Driver
      (super32-cumulative-cutoff := super32-cumulative-cutoff)
      (cps-sram-bytes := device-cps-sram-bytes)
      (cps-ffn-admit? := device-cps-ffn-admit?)
      (cps-ffn-create! := device-cps-ffn-create!)
      (cps-ffn-exec! := device-cps-ffn-exec!)
      (cps-ffn-stats := device-cps-ffn-stats)
      (gqa-super32-admit? := device-gqa-super32-admit?)
      (gqa-super32-f16-admit? := device-gqa-super32-f16-admit?)
      (gqa-super32-create! := device-gqa-super32-create!)
      (gqa-super32-free! := device-gqa-super32-free!)
      (gqa-super32-sync-envelopes! := device-gqa-super32-sync-envelopes!)
      (gqa-super32-exec! := device-gqa-super32-exec!)
      (gqa-super32-stats := device-gqa-super32-stats)
      (wave-cps-super32-admit-plan := device-wave-cps-super32-admit-plan)
      ;; 2. Multi-Layer Super32 Graph Rewriter
      (super32-bank-create! := super32-layer-bank-create!)
      (super32-bank-discover! := super32-layer-bank-discover!)
      (super32-bank-free! := super32-layer-bank-free!)
      (super32-bank-prepare-wave! := super32-layer-bank-prepare-wave!)
      (super32-bank-install-rewriter! := super32-layer-bank-install-rewriter!)
      (super32-bank-restore-rewriter! := super32-layer-bank-restore-rewriter!)
      (with-super32-rewriter := with-super32-graph-rewriter)
      (super32-bank-stats := super32-layer-bank-stats)
      ;; 3. Continuous-Queue Heterogeneous MIMO Coalescer
      (mimo-coalescer := MimoWaveCoalescer.)
      (mimo-discover-min-kv-cap := mimo-discover-min-kv-cap)
      (mimo-plan-admissible? := mimo-coalesce-plan-admissible?)
      (mimo-run-continuous-queue! := mimo-coalescer-run-continuous-queue!)
      (mimo-run-heterogeneous-sessions! := mimo-coalescer-run-heterogeneous-sessions!)
      ;; 4. Idempotent-First Canonical Quotient Verifier
      (make-strict-quotient-session := make-strict-quotient-session)
      (make-bpe-quotient-session := make-bpe-quotient-session)
      (quotient-session-active? := quotient-session-active?)
      (quotient-admit-token-match! := quotient-admit-token-match!)
      (quotient-project-draft-tree! := quotient-project-draft-tree!)
      (quotient-session-stats := quotient-session-stats)
      (canonical-quotient-normalizer := BpeCanonicalQuotientNormalizer.)
      ;; 5. Bounded LRU / Distinct-Session Epistemic Trace-JIT
      (epistemic-trace-jit := EpistemicTraceJit.)
      (create-trace-jit := create-epistemic-trace-jit)
      (trace-jit-record-verified-span! := trace-jit-record-verified-span!)
      (trace-jit-propose-macro-draft := trace-jit-propose-macro-draft)
      (trace-jit-verify-macro-wave! := trace-jit-verify-macro-wave!)
      (trace-jit-admit-gossip-frame! := trace-jit-admit-gossip-frame!)
      (trace-jit-stats := trace-jit-stats)))

(def (EnableEpistemicAnnihilationPlane (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-annihilation-plane := EpistemicAnnihilationPlaneExports)))
