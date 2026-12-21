;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir
;;; Feature:   Open-Recursion POO Core `:gerbil-parser` Typed Structured IR Spine (`SG-1`..`SG-4`)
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
;;;        - Observes repeated structured output / KV-cached response templates,
;;;          enforces the two-hit amortized ROI gate (`grammar-synthesis-roi-admissible?`),
;;;          and dynamically compiles a conflict-free `:gerbil-parser` LALR(1)
;;;          grammar prototype (`compile-json-template-r1-grammar!`) for 0-DRAM R1 collapse.
;;;   3. Clean Sub-Boundary Separation:
;;;        - Loads ONLY core `:gerbil-parser` packs, registry, frontends, engine,
;;;          and `StreamingAstDrafter.` — ZERO CXL/RoCEv2/Ascend/Byzantine research baggage!
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/`, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o .@ .ref .slot? object? .mix)
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        "types.ss"
        "packs.ss"
        "registry.ss"
        "grammar-compiler-frontend.ss"
        "engine.ss"
        "streaming-ast-drafter.ss")

(export
  ;; Pure Lean-bound `SG-1..SG-2` Structured IR & Certificate Parity Laws
  ecc-structural-decode-cert-rank
  ecc-fused-forced-prefix-batch-cap
  structured-ir-source-admissible?
  structured-open-span-warm-continue?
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
  ;; Adaptive Repeated-Content / KV-Cache Self-Synthesizing Grammar Prototype
  AdaptiveKvGrammarSynthesizer.
  adaptive-kv-grammar-observe-and-synthesize!
  ;; Lightweight POO Core Structured IR Feature Exports
  StructuredIrCoreExports
  EnableStructuredIrCore)

;; ============================================================================
;; 1. Pure Lean-Bound `SG-1..SG-2` Policy Predicates
;; ============================================================================

(def (ecc-structural-decode-cert-rank
       (has-pdrv? : :boolean)
       (inram-strided? : :boolean)
       (df-active? : :boolean)
       (coal-ready? : :boolean)
       (is-recurrent? : :boolean)
       (caller-floor-rank : :fixnum)
       (prewired-min-rank : :fixnum)) => :fixnum
  (let* ((base-rk (if has-pdrv? (fxmax caller-floor-rank prewired-min-rank) caller-floor-rank))
         (asym-rk (if (and inram-strided? df-active? coal-ready? (fx= caller-floor-rank 0))
                    0
                    base-rk))
         (rec-fl  (if is-recurrent? 1 0)))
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

;; ============================================================================
;; 3. Adaptive KV-Cache / Repeated-Content Self-Synthesizing Grammar Prototype
;; ============================================================================

(def (%short-digest (s : :string)) => :string
  (let* ((raw (sha256-text s))
         (n   (string-length raw))
         (off (if (and (fx>= n 7) (string=? (substring raw 0 7) "sha256:")) 7 0)))
    (substring raw off (fxmin n (fx+ off 16)))))

;; Observe a repeated JSON/structured output or KV-cached response template:
;;   1. Records format observation frequency under `format-key`.
;;   2. Admits synthesis strictly when `grammar-synthesis-roi-admissible?` holds
;;      (two-hit / amortized ROI gate — zero one-shot compile waste!).
;;   3. Compiles a conflict-free `:gerbil-parser` LALR(1) grammar prototype from
;;      the observed JSON template (`compile-json-template-r1-grammar!`), returning
;;      `(values synthesized? grammar-id snapshot-opt)`.
(def (adaptive-kv-grammar-observe-and-synthesize!
       (format-key : :string)
       (sample-json-str : :string)
       expected-saved-tokens: (expected-saved-tokens : :fixnum := 64)
       synthesis-cost-tokens: (synthesis-cost-tokens : :fixnum := 96)
       promote-hard?:         (promote-hard? : :boolean := #f)
       reg:                   (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let* ((gid (string->symbol (string-append "kv_synth_" (%short-digest format-key))))
         (hit (pin-turn-grammar-snapshot gid 0 reg)))
    (if (grammar-turn-snapshot? hit)
      (values #t gid hit)
      (let ((seen (record-grammar-format-observation! format-key reg)))
        (if (not (grammar-synthesis-roi-admissible? seen expected-saved-tokens synthesis-cost-tokens))
          (values #f gid #f)
          (let-values (((ok? _r _e)
                        (compile-json-template-r1-grammar!
                          gid sample-json-str
                          mode: 'object
                          promote-hard?: promote-hard?
                          source-layer: 'evolution
                          reg: reg)))
            (let ((snap (and ok? (pin-turn-grammar-snapshot gid 0 reg))))
              (values (grammar-turn-snapshot? snap) gid snap))))))))

(.def (AdaptiveKvGrammarSynthesizer. self [AlgorithmEngineBase.])
  feature-name:        'adaptive-kv-cache-grammar-synthesizer
  implementation-name: 'roi-gated-gerbil-parser-self-synthesizing-grammar-prototype
  zero-ulp-exact?:     #t
  observe-and-synthesize!: adaptive-kv-grammar-observe-and-synthesize!
  roi-admissible?:     grammar-synthesis-roi-admissible?)

;; ============================================================================
;; 4. Lightweight POO Core Typed Structured IR Feature Exports
;; ============================================================================

(def StructuredIrCoreExports
  (.o (feature := 'decode-core-typed-structured-ir)
      (implementation := 'gerbil-parser-poo-lalr-and-streaming-ast-core)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/core-ir)
      (grammar-prototype := StructuredIrGrammarPrototype.)
      (pack-registry := StructuredIrPackRegistry.)
      (extend-pack-registry := structured-ir-registry-extend)
      (adaptive-kv-synthesizer := AdaptiveKvGrammarSynthesizer.)
      (grammar-registry := GrammarCatalogRegistry.)
      (lr-engine := LrStructuralZeroDramEngine.)
      (streaming-ast-drafter := StreamingAstDrafter.)
      (resolve-builtin-pack := resolve-builtin-structured-ir-pack)
      (compile-json-schema! := compile-json-schema-r1-grammar!)
      (compile-json-template! := compile-json-template-r1-grammar!)
      (compile-antlr4! := compile-antlr4-r1-grammar!)
      (compile-iso-bnf! := compile-iso-bnf-r1-grammar!)
      (pin-turn-snapshot := pin-turn-grammar-snapshot)
      (make-lr-oracle := make-lr-structural-oracle-iface)
      (structural-decode-cert-rank := ecc-structural-decode-cert-rank)
      (fused-forced-prefix-cap := ecc-fused-forced-prefix-batch-cap)
      (source-admissible? := structured-ir-source-admissible?)
      (open-span-warm-continue? := structured-open-span-warm-continue?)
      (create-streaming-ast-drafter := create-streaming-ast-drafter)
      (streaming-ast-admissible? := streaming-ast-draft-admissible?)
      (streaming-ast-grafted-total := streaming-ast-grafted-total-nodes)))

(def (EnableStructuredIrCore (inherited :~ object?))
  (.o (:: self inherited)
      (structured-ir-core := StructuredIrCoreExports)))
