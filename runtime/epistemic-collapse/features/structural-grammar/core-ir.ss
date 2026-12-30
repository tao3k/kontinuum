;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
;;; Feature:   Open-Recursion POO Core `:gerbil-parser` Typed Structured IR Spine (`SG-1`..`SG-7`)
;;;
;;; Architectural Purity & Low-Maintenance Extensibility:
;;;   1. Open-Recursion POO Prototypes (`.def` / `.o` / `.mix`):
;;;        - `StructuredIrGrammarPrototype.` models any typed grammar/parser pack
;;;          (JSON-Schema prototype, `deflanguage` pack, ANTLR4, ISO-BNF, or
;;;          KV-cache self-synthesized grammar) with ZERO rigid `cond` switches!
;;;        - `StructuredIrPackRegistry.` maps declarative pack symbols onto POO
;;;          grammar prototypes so adding a new language or JSON prototype is a
;;;          single `.mix` refinement.
;;;   2. Adaptive Repeated-Content / KV-Cache Self-Synthesizing Grammar (`AdaptiveKvGrammarSynthesizer.`):
;;;        - Observes repeated unschema'd JSON/structured outputs keyed by shared
;;;          KV prompt prefix, enforces the two-hit amortized ROI gate
;;;          (`kv-synth-grammar-admissible?`), and dynamically compiles a conflict-free
;;;          `:gerbil-parser` LALR(1) grammar prototype (`compile-json-template-r1-grammar!`)
;;;          strictly in `0-ULP` soft-shadow speculative mode (`hard-r1? = #f`)!
;;;   3. Clean Sub-Boundary Separation:
;;;        - Loads ONLY core `:gerbil-parser` packs, registry, frontends, engine,
;;;          and `StreamingAstDrafter.` — ZERO CXL/RoCEv2/Ascend/Byzantine research baggage!
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/`, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o .@ .ref .slot? object? .mix force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        "types.ss"
        "packs.ss"
        "registry.ss"
        "grammar-compiler-frontend.ss"
        "engine.ss"
        "streaming-ast-drafter.ss"
        "core-ir-adaptive-kv.ss")

(export
  ;; Pure Lean-bound `SG-1..SG-6` Structured IR, Certificate, KV-Synth & Speculative Laws
  ecc-structural-decode-cert-rank
  ecc-fused-forced-prefix-batch-cap
  structured-ir-source-admissible?
  structured-open-span-warm-continue?
  kv-synth-grammar-admissible?
  kv-synth-execution-hard-force?
  spec-multi-field-admissible?
  spec-multi-field-rewind-pos
  open-span-retained-prefix-len
  open-span-rewind-target-pos
  ;; Pure Lean-bound `SG-8` Grouped-Shortlist, Continuous Open-Span & Prefix-Invariant KV Laws
  grouped-shortlist-fused-batch-cap
  grouped-shortlist-field-regime-cap
  multi-field-grouped-wave-admissible?
  open-span-dflash-continuity-sync-needed?
  open-span-opening-quote-retained?
  kv-synth-prefix-invariant-field-admissible?
  soft-shadow-bypass-dflash-admissible?
  ;; Pure Lean-bound `SG-9` Phase-Scoped Dual-Certificate & Canonical Merged-Delimiter Tail Laws
  structural-phase-cert-rank
  open-span-merged-tail-admissible?
  open-span-merged-rewind-target-pos
  open-span-contiguous-chain-encode?
  ;; Pure Lean-bound `SMH-2b` Recurrent + Native MTP Universal Open-Span & `0-ULP` Rewind Laws
  open-span-wave-runner-admissible?
  recurrent-open-span-rewind-action
  ;; Pure Lean-bound Recurrent GDN-Snapshot Multi-Field Collapse Laws (`B1`..`B2`)
  recur-multi-field-replay-action
  ;; Open-Recursion POO Typed Structured IR Prototypes
  StructuredIrGrammarPrototype.
  JsonObjectIrPrototype.
  ToolCallJsonIrPrototype.
  PlanDslIrPrototype.
  SexprCodeIrPrototype.
  ThoughtGraphAstIrPrototype.
  StructuredIrPackRegistry.
  structured-ir-registry-extend
  resolve-builtin-structured-ir-pack
  ;; Adaptive Repeated-Content / KV-Cache Self-Synthesizing Grammar Prototype (`SG-5`)
  AdaptiveKvGrammarSynthesizer.
  adaptive-kv-extract-json-object-snippet
  adaptive-kv-shared-prefix-len
  adaptive-kv-prompt-prefix-key
  adaptive-kv-grammar-observe-and-synthesize!
  adaptive-kv-grammar-observe-turn!
  adaptive-kv-grammar-lookup-for-prompt
  adaptive-kv-grammar-stats
  reset-adaptive-kv-grammar-bank!
  make-gerbil-parser-jepa-synthesizer-port
  GerbilParserJepaSynthesizerPort.
  ;; Lightweight POO Core Structured IR Feature Exports & Contract (`SG-7`)
  StructuredIrCoreFeatureContract
  StructuredIrCoreExports
  EnableStructuredIrCore)

;; ============================================================================
;; 1. Pure Lean-Bound `SG-1..SG-6` Policy Predicates
;; ============================================================================

(def (ecc-structural-decode-cert-rank
       (has-pdrv? : :boolean)
       (inram-strided? : :boolean)
       (df-active? : :boolean)
       (coal-ready? : :boolean)
       (is-recurrent? : :boolean)
       (caller-floor-rank : :fixnum)
       (prewired-min-rank : :fixnum)) => :fixnum
  (let* ((base-rk (if (and has-pdrv? inram-strided?)
                    (fxmax caller-floor-rank prewired-min-rank)
                    caller-floor-rank))
         (asym-rk (if (and inram-strided? df-active? coal-ready? (fx= caller-floor-rank 0))
                    0
                    base-rk))
         (rec-fl  (if (and is-recurrent? inram-strided?) 1 0)))
    (fxmax rec-fl asym-rk)))

(def (ecc-fused-forced-prefix-batch-cap
       (raw-pend : :fixnum) (hw-max-batch : :fixnum)) => :fixnum
  (fxmin raw-pend (fxmin hw-max-batch 16)))

(def (structured-ir-source-admissible?
       (is-json-schema? : :boolean)
       (is-regex? : :boolean)
       (is-builtin-pack? : :boolean)
       (is-antlr4? : :boolean)
       (valid-normalized? : :boolean)) => :boolean
  (and (or is-json-schema? is-regex? is-builtin-pack? is-antlr4?)
       valid-normalized?))

(def (structured-open-span-warm-continue? (field-idx : :fixnum)) => :boolean
  (fx> field-idx 0))

;; `SG-5` predicates (`kv-synth-grammar-admissible?`, `kv-synth-execution-hard-force?`)
;; live in `core-ir-adaptive-kv.ss` and are re-exported above.

;; `SG-6a` (`specMultiFieldAdmissible`): non-recurrent pure-attention, `2 <= B <= 16`, `F >= 2`.
(def (spec-multi-field-admissible?
       (is-recurrent? : :boolean)
       (batch-len : :fixnum)
       (fields-packed : :fixnum)) => :boolean
  (and (not is-recurrent?)
       (fx>= batch-len 2)
       (fx<= batch-len 16)
       (fx>= fields-packed 2)))

;; `SG-6a` (`specMultiFieldRewindPos`): exact bounded KV rewind on mismatch at `row-idx`.
(def (spec-multi-field-rewind-pos
       (pos0 : :fixnum) (batch-len : :fixnum) (row-idx : :fixnum)
       (legal-alt-matched? : :boolean)) => :fixnum
  (fxmin (fx+ pos0 batch-len)
         (fx+ pos0 (fx+ row-idx (if legal-alt-matched? 1 0)))))

;; `SG-6b` (`openSpanRetainedPrefixLen`): matched already-verified post-delimiter tokens.
(def (open-span-retained-prefix-len
       (verified-tail-len : :fixnum) (next-forced-len : :fixnum)
       (matched-prefix : :fixnum)) => :fixnum
  (fxmin matched-prefix (fxmin verified-tail-len next-forced-len)))

;; `SG-6b` (`openSpanRewindTargetPos`): exact KV rewind retaining `retained-match` tokens.
(def (open-span-rewind-target-pos
       (pos-before : :fixnum) (body-toks : :fixnum) (close-toks : :fixnum)
       (retained-match : :fixnum) (pos-after : :fixnum)) => :fixnum
  (fxmin pos-after
         (fx+ pos-before (fx+ 1 (fx+ body-toks (fx+ close-toks retained-match))))))

;; `SG-8a` (`groupedShortlistFusedBatchCap`): capability-derived fused forced-prefix +
;; shortlist batch cap (In-RAM Grouped-GEMM up to `min(gg-cap, lean-cap)`, Over-RAM `<= coal-cap`).
(def (grouped-shortlist-fused-batch-cap
       (inram-strided? : :boolean)
       (gg-batch-cap : :fixnum)
       (lean-batch-cap : :fixnum)
       (coal-batch-cap : :fixnum)) => :fixnum
  (let ((eff-coal (fxmax 1 coal-batch-cap)))
    (if (and inram-strided? (fx> gg-batch-cap coal-batch-cap))
      (fxmin gg-batch-cap (fxmin lean-batch-cap (fxmax eff-coal gg-batch-cap)))
      (fxmin lean-batch-cap eff-coal))))

;; `SG-8a` Two-Regime Field-Amortized Cap: keeps `F < min-gg-fields` (`F <= 2`) strictly in
;; `coal-ind` (`<= 16`), unlocking Grouped-GEMM 1-CB (`<= 64`) when `F >= min-gg-fields` (`F >= 3`).
(def (grouped-shortlist-field-regime-cap
       (inram-strided? : :boolean)
       (field-cnt : :fixnum)
       (min-gg-fields : :fixnum)
       (gg-batch-cap : :fixnum)
       (lean-batch-cap : :fixnum)
       (coal-batch-cap : :fixnum)) => :fixnum
  (if (fx>= field-cnt min-gg-fields)
    (grouped-shortlist-fused-batch-cap inram-strided? gg-batch-cap lean-batch-cap coal-batch-cap)
    (fxmin lean-batch-cap (fxmax 1 coal-batch-cap))))

;; `SG-8b` + `B1` (`multiFieldRecurrentWaveAdmissible`):
;; Multi-field grouped shortlist wave admission for both pure-attention and snapshot-guarded
;; recurrent GDN models (`recur-snap-ready? = #t`, `!oopp-compacted?`, `max-batch <= 64`).
(def (multi-field-grouped-wave-admissible?
       (is-recurrent? : :boolean)
       (batch-n : :fixnum)
       (field-cnt : :fixnum)
       (max-batch : :fixnum)
       (u-cnt : :fixnum)
       (sl-max-u : :fixnum)
       (recur-snap-ready? : :boolean := #f)
       (oopp-compacted? : :boolean := #f)) => :boolean
  (and (or (not is-recurrent?)
           (and recur-snap-ready?
                (not oopp-compacted?)
                (fx<= max-batch 64)))
       (fx>= field-cnt 2)
       (fx>= batch-n 2)
       (fx<= batch-n max-batch)
       (fx>= u-cnt 2)
       (fx<= u-cnt sl-max-u)))

;; `B2` (`recurMultiFieldReplayAction`): exact 0-ULP GDN state conservation action
;; across full match (`'none`), zero-prefix rewind (`'restore-only`), and partial prefix
;; match (`'restore-and-replay`).
(def (recur-multi-field-replay-action
       (is-recurrent? : :boolean)
       (pos0 : :fixnum)
       (batch-n : :fixnum)
       (r-tgt : :fixnum)) => :symbol
  (cond
    ((or (not is-recurrent?) (fx>= r-tgt (fx+ pos0 batch-n))) 'none)
    ((fx<= r-tgt pos0) 'restore-only)
    (else 'restore-and-replay)))

;; `SG-8c` (`openSpanDflashContinuitySyncNeeded`): eager per-pass sync keeps `gap <= last-tap-rows`.
(def (open-span-dflash-continuity-sync-needed?
       (has-df? : :boolean)
       (kv-pos : :fixnum)
       (df-abs-end : :fixnum)
       (last-tap-rows : :fixnum)) => :boolean
  (and has-df?
       (fx> kv-pos df-abs-end)
       (fx<= (fx- kv-pos df-abs-end) last-tap-rows)))

;; `SG-8c` (`openSpanOpeningQuoteRetained`): Stage C1 opening quote matched in verified tail.
(def (open-span-opening-quote-retained?
       (extra-len : :fixnum)
       (chain-len : :fixnum)
       (open-q-len : :fixnum)
       (matched-len : :fixnum)) => :boolean
  (and (fx> extra-len 0)
       (fx> open-q-len 0)
       (fx= matched-len (fx+ chain-len open-q-len))))

;; `SG-8d` (`kv-synth-prefix-invariant-field-admissible?`) lives in `core-ir-adaptive-kv.ss`.

;; `SG-8e` (`softShadowBypassDflashAdmissible`): direct GPU verify of deterministic soft-shadow chain.
(def (soft-shadow-bypass-dflash-admissible?
       (has-soft-gram? : :boolean)
       (hard-r1? : :boolean)
       (branch-nodes : :fixnum)
       (min-bypass-nodes : :fixnum)) => :boolean
  (and has-soft-gram?
       (not hard-r1?)
       (fx>= branch-nodes (fxmax 2 min-bypass-nodes))))

;; `SG-9a` (`structuralPhaseCertRank`): phase-scoped certificate rank selector.
;; shortlist & forced-prefix delta prefill require `ZeroUlpExact` (`2`) on In-RAM
;; strided backends (protecting `Row B-1`, `row_j > 0`, and `tap_mh_f16`), whereas ;; open-span speculative tree verification restores `clamp(decode-cert-rank, 0, 2)` so
;; `Row 0` stays `0-ULP` exact while `Row 1..B-1` keeps wave-union, 16K `FR-Spec`, and `lane 0` `tau`.
(def (structural-phase-cert-rank
       (phase-stage : :symbol)
       (decode-cert-rank : :fixnum)
       (inram-strided? : :boolean)) => :fixnum
  (let ((clamped (fxmax 0 (fxmin 2 decode-cert-rank))))
    (cond
      ((eq? phase-stage 'stage-c-open-span) clamped)
      (inram-strided? 2)
      (else clamped))))

;; `SG-9b` (`openSpanMergedTailAdmissible`): fail-closed merged-delimiter tail retention.
(def (open-span-merged-tail-admissible?
       (after-len : :fixnum)
       (target-len : :fixnum)
       (after-prefix-match? : :boolean)) => :boolean
  (and after-prefix-match?
       (fx>= after-len 0)
       (fx<= after-len target-len)))

;; `SG-9b` (`openSpanMergedRewindTargetPos`): bounded KV position retaining `t_close` + `retained-extra`.
(def (open-span-merged-rewind-target-pos
       (pos0 : :fixnum) (body-n : :fixnum) (close-toks : :fixnum)
       (retained-extra : :fixnum) (pos1 : :fixnum)) => :fixnum
  (fxmin pos1
         (fx+ pos0 (fx+ 1 (fx+ body-n (fx+ close-toks retained-extra))))))

;; `SG-9c` (`openSpanContiguousChainEncode`): fuse forced chain + Stage C1 opening `"`
;; into ONE contiguous BPE encode whenever no verified `tail-ctx` precedes Stage C1.
(def (open-span-contiguous-chain-encode?
       (is-str? : :boolean)
       (has-tail-ctx? : :boolean)
       (chain-len : :fixnum)) => :boolean
  (and is-str? (not has-tail-ctx?) (fx> chain-len 0)))

;; `SMH-2b` (`openSpanWaveRunnerAdmissible`): greedy Stage-C open-span wave-session admission
;; for BOTH pure-attention DFlash (`Gemma-4-26B`) AND recurrent/non-recurrent native MTP (`Qwen4-35B-A3B`).
(def (open-span-wave-runner-admissible?
       (temp-milli : :fixnum)
       (has-dflash? : :boolean)
       (has-recurrent? : :boolean)
       (has-mtp-slot? : :boolean)) => :boolean
  (and (fx<= temp-milli 0)
       (or (and (not has-recurrent?) has-dflash?)
           has-mtp-slot?)))

;; `SMH-2b` (`recurrentOpenSpanRewindAction`): bit-for-bit `0-ULP` Stage-C boundary rewind dispatcher.
;; Strictly forbids `'kv-only` when `has-rec? = #t`, mandating exact recurrent restore/replay
;; (`'recur-restore-zero` / `'recur-restore-replay`) or `'fail-closed` on out-of-bounds/missing inputs.
(def (recurrent-open-span-rewind-action
       (has-rec? : :boolean)
       (w-pos0 : :fixnum)
       (pos1 : :fixnum)
       (rtgt : :fixnum)
       (inputs-saved? : :boolean)
       (wave-B : :fixnum)) => :symbol
  (cond
    ((fx> rtgt pos1) 'fail-closed)
    ((fx= rtgt pos1) 'none)
    ((not has-rec?) 'kv-only)
    ((fx< rtgt w-pos0) 'fail-closed)
    (else
     (let ((keep (fx- rtgt w-pos0)))
       (cond
         ((fx= keep 0) 'recur-restore-zero)
         ((and inputs-saved? (fx< keep wave-B)) 'recur-restore-replay)
         (else 'fail-closed))))))

;; ============================================================================
;; 2. Open-Recursion POO Typed Structured IR Prototypes (ZERO `cond` Switches!)
;; ============================================================================

(.def (StructuredIrGrammarPrototype. self [AlgorithmEngineBase.])
  feature-name:        'typed-structured-ir-grammar-prototype
  implementation-name: 'gerbil-parser-poo-open-recursion-lalr-prototype
  zero-ulp-exact?:     #t
  grammar-id:          'json-object
  pack-name:           "json-object"
  source-kind:         'builtin-deflanguage
  pin-snapshot:
    (lambda ((reg : grammar-catalog-registry := default-grammar-catalog-registry))
      (pin-turn-grammar-snapshot (.@ self grammar-id) 0 reg)))

(.def (JsonObjectIrPrototype. self [StructuredIrGrammarPrototype.])
  grammar-id: 'json-object
  pack-name:  "json-object")

(.def (ToolCallJsonIrPrototype. self [StructuredIrGrammarPrototype.])
  grammar-id: 'tool-call-json
  pack-name:  "tool-call-json")

(.def (PlanDslIrPrototype. self [StructuredIrGrammarPrototype.])
  grammar-id: 'plan-dsl
  pack-name:  "plan-dsl")

(.def (SexprCodeIrPrototype. self [StructuredIrGrammarPrototype.])
  grammar-id: 'sexpr-code
  pack-name:  "sexpr-code")

(.def (ThoughtGraphAstIrPrototype. self [StructuredIrGrammarPrototype.])
  grammar-id: 'thought-graph-ast
  pack-name:  "thought-graph-ast")

;; Open POO pack registry: every built-in or user-mixed prototype is a first-class
;; POO slot (looked up dynamically via `.slot?` / `.ref`, extensible via `.mix`!).
(.def (StructuredIrPackRegistry. self)
  json-object:       JsonObjectIrPrototype.
  tool-call-json:    ToolCallJsonIrPrototype.
  plan-dsl:          PlanDslIrPrototype.
  sexpr-code:        SexprCodeIrPrototype.
  thought-graph-ast: ThoughtGraphAstIrPrototype.)

;; Extend any POO pack registry with an overlay prototype object (`(.mix overlay base)`).
(def (structured-ir-registry-extend (overlay :~ object?)
                                    (base :~ object? := StructuredIrPackRegistry.))
  (.mix overlay base))

;; Resolve a pack name (`"plan-dsl"`, `"sexpr-code"`, etc.) via open POO slot lookup
;; on `pack-reg` (default `StructuredIrPackRegistry.`), returning a pinned
;; `grammar-turn-snapshot` or failing closed (`#f`) if unregistered.
(def (resolve-builtin-structured-ir-pack
       (pack-name : :string)
       (pack-reg :~ object? := StructuredIrPackRegistry.)
       (cat-reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (if (fx<= (string-length pack-name) 0)
    #f
    (let ((sym (string->symbol pack-name)))
      (and (.slot? pack-reg sym)
           (let ((proto (.ref pack-reg sym)))
             (and (object? proto)
                  ((.@ proto pin-snapshot) cat-reg)))))))

;; Section 3 (`AdaptiveKvGrammarSynthesizer.`, `adaptive-kv-*`, and
;; `GerbilParserJepaSynthesizerPort.`) lives in `core-ir-adaptive-kv.ss` and
;; is re-exported above.

;; ============================================================================
;; 4. Lightweight POO Core Typed Structured IR Feature Exports & Contract (`SG-7`)
;; ============================================================================

(def StructuredIrCoreFeatureContract
  (make-feature-scope-contract
    'decode/structured-ir-core-feature
    'structured-ir-core
    'decode-core-typed-structured-ir
    'gerbil-parser-poo-lalr-and-streaming-ast-core
    required-export-slot: 'pack-registry))

(def StructuredIrCoreExports
  (.o (feature := 'decode-core-typed-structured-ir)
      (implementation := 'gerbil-parser-poo-lalr-and-streaming-ast-core)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-interface)
      (grammar-prototype := StructuredIrGrammarPrototype.)
      (pack-registry := StructuredIrPackRegistry.)
      (extend-pack-registry := structured-ir-registry-extend)
      (adaptive-kv-synthesizer := AdaptiveKvGrammarSynthesizer.)
      (jepa-synthesizer-port := GerbilParserJepaSynthesizerPort.)
      (make-jepa-synthesizer-port := make-gerbil-parser-jepa-synthesizer-port)
      (kv-observe-turn! := adaptive-kv-grammar-observe-turn!)
      (kv-shared-prefix-len := adaptive-kv-shared-prefix-len)
      (kv-lookup-for-prompt := adaptive-kv-grammar-lookup-for-prompt)
      (kv-stats := adaptive-kv-grammar-stats)
      (kv-reset-bank! := reset-adaptive-kv-grammar-bank!)
      (grammar-registry := GrammarCatalogRegistry.)
      (lr-engine := LrStructuralZeroDramEngine.)
      (streaming-ast-drafter := StreamingAstDrafter.)
      (resolve-builtin-pack := resolve-builtin-structured-ir-pack)
      (compile-json-schema! := compile-json-schema-r1-grammar!)
      (compile-json-template! := compile-json-template-r1-grammar!)
      (compile-antlr4! := compile-antlr4-r1-grammar!)
      (compile-iso-bnf! := compile-iso-bnf-r1-grammar!)
      (pin-turn-snapshot := pin-turn-grammar-snapshot)
      (make-bpe-codec := make-closure-bpe-codec-iface)
      (make-lr-oracle := make-lr-structural-oracle-iface)
      (structural-decode-cert-rank := ecc-structural-decode-cert-rank)
      (fused-forced-prefix-cap := ecc-fused-forced-prefix-batch-cap)
      (source-admissible? := structured-ir-source-admissible?)
      (open-span-warm-continue? := structured-open-span-warm-continue?)
      (kv-synth-admissible? := kv-synth-grammar-admissible?)
      (kv-synth-hard-force? := kv-synth-execution-hard-force?)
      (spec-multi-field-admissible? := spec-multi-field-admissible?)
      (spec-multi-field-rewind-pos := spec-multi-field-rewind-pos)
      (open-span-retained-prefix-len := open-span-retained-prefix-len)
      (open-span-rewind-target-pos := open-span-rewind-target-pos)
      (grouped-shortlist-fused-batch-cap := grouped-shortlist-fused-batch-cap)
      (grouped-shortlist-field-regime-cap := grouped-shortlist-field-regime-cap)
      (multi-field-grouped-wave-admissible? := multi-field-grouped-wave-admissible?)
      (recur-multi-field-replay-action := recur-multi-field-replay-action)
      (open-span-dflash-continuity-sync-needed? := open-span-dflash-continuity-sync-needed?)
      (open-span-opening-quote-retained? := open-span-opening-quote-retained?)
      (kv-synth-prefix-invariant-field-admissible? := kv-synth-prefix-invariant-field-admissible?)
      (soft-shadow-bypass-dflash-admissible? := soft-shadow-bypass-dflash-admissible?)
      (structural-phase-cert-rank := structural-phase-cert-rank)
      (open-span-merged-tail-admissible? := open-span-merged-tail-admissible?)
      (open-span-merged-rewind-target-pos := open-span-merged-rewind-target-pos)
      (open-span-contiguous-chain-encode? := open-span-contiguous-chain-encode?)
      (create-streaming-ast-drafter := create-streaming-ast-drafter)
      (streaming-ast-reset! := streaming-ast-drafter-reset!)
      (streaming-ast-begin-turn! := streaming-ast-drafter-begin-turn!)
      (streaming-ast-seed-prompt! := streaming-ast-drafter-seed-prompt!)
      (streaming-ast-observe-token! := streaming-ast-drafter-observe-token!)
      (streaming-ast-admissible? := streaming-ast-draft-admissible?)
      (streaming-ast-grafted-total := streaming-ast-grafted-total-nodes)))

(def (EnableStructuredIrCore (inherited :~ object?))
  (.o (:: self inherited)
      (structured-ir-core := StructuredIrCoreExports)))
