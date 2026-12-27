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

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :std/encoding/json read-json write-json)
        (only-in :std/encoding/json/util json->alist)
        (only-in :std/list/walist WAList? walist)
        (only-in :clan/poo/object .def .o .@ .ref .slot? object? .mix force-object)
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        (only-in :tao3k/kontinuum/runtime/jepa/selective-discharge JepaGrammarSynthesizerPort.)
        "types.ss"
        "packs.ss"
        "registry.ss"
        "grammar-compiler-frontend.ss"
        "engine.ss"
        "streaming-ast-drafter.ss")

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

;; `SG-5` (`kvSynthGrammarAdmissible`): two-hit amortized ROI admission strictly on
;; unschema'd requests (`explicit-schema? = #f`).
(def (kv-synth-grammar-admissible?
       (explicit-schema? : :boolean)
       (seen-count : :fixnum)
       (expected-saved-toks : :fixnum)
       (synthesis-cost-toks : :fixnum)) => :boolean
  (and (not explicit-schema?)
       (fx>= seen-count 2)
       (>= (* seen-count expected-saved-toks) synthesis-cost-toks)))

;; `SG-5` (`kvSynthExecutionHardForce`): auto-synthesized grammars NEVER hard-force (`#f`).
(def (kv-synth-execution-hard-force? (is-auto-synthesized? : :boolean)) => :boolean
  (not is-auto-synthesized?))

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

;; `SG-8d` (`kvSynthPrefixInvariantFieldAdmissible`): empirical prefix-invariant scalar `const`
;; strictly in soft-shadow (`hard-r1? = #f`) when absent from both variable turn suffixes.
(def (kv-synth-prefix-invariant-field-admissible?
       (val-eq-t1-t2? : :boolean)
       (is-scalar? : :boolean)
       (in-suffix-t1? : :boolean)
       (in-suffix-t2? : :boolean)
       (hard-r1? : :boolean)) => :boolean
  (and val-eq-t1-t2? is-scalar? (not in-suffix-t1?) (not in-suffix-t2?) (not hard-r1?)))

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

;; ============================================================================
;; 3. Adaptive KV-Cache / Repeated-Content Self-Synthesizing Grammar Prototype (`SG-5`)
;; ============================================================================

(def +adaptive-kv-prompt-grammars+ (make-atomic-box (make-concurrent-table 64 equal? equal?-hash)))
(def +adaptive-kv-turn1-samples+   (make-atomic-box (make-concurrent-table 64 equal? equal?-hash)))
(def +adaptive-kv-max-entries+     64)
(def *adaptive-kv-synth-count*     (make-atomic-fxbox 0))
(def *adaptive-kv-lookup-count*    (make-atomic-fxbox 0))
(def *adaptive-kv-hit-count*       (make-atomic-fxbox 0))

(def (%kv-bank-tbl) (atomic-box-ref +adaptive-kv-prompt-grammars+))
(def (%kv-t1-tbl)   (atomic-box-ref +adaptive-kv-turn1-samples+))

(def (%short-digest (s : :string)) => :string
  (let* ((raw (sha256-text s))
         (n   (string-length raw))
         (off (if (and (fx>= n 7) (string=? (substring raw 0 7) "sha256:")) 7 0)))
    (substring raw off (fxmin n (fx+ off 16)))))

(def (%trim-ws (s : :string)) => :string
  (let* ((n (string-length s))
         (lo (let lp ((i 0)) (if (and (fx< i n) (char-whitespace? (string-ref s i))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n)) (if (and (fx> j lo) (char-whitespace? (string-ref s (fx- j 1)))) (lp (fx- j 1)) j))))
    (substring s lo hi)))

(def (%strip-json-fence (s : :string)) => :string
  (let* ((t (%trim-ws s))
         (n (string-length t)))
    (if (and (fx>= n 6) (string=? (substring t 0 3) "```"))
      (let ((nl (let lp ((i 3))
                  (cond ((fx>= i n) -1)
                        ((char=? (string-ref t i) #\newline) i)
                        (else (lp (fx+ i 1)))))))
        (if (fx< nl 0)
          t
          (let* ((body (%trim-ws (substring t (fx+ nl 1) n)))
                 (bn   (string-length body)))
            (if (and (fx>= bn 3) (string=? (substring body (fx- bn 3) bn) "```"))
              (%trim-ws (substring body 0 (fx- bn 3)))
              body))))
      t)))

(def (%json-val-type-tag v) => :string
  (cond
    ((or (WAList? v) (hash-table? v)) "O")
    ((list? v)    "A")
    ((boolean? v) "B")
    ((number? v)  "N")
    ((string? v)  "S")
    (else         "X")))

(def (%extract-first-json-object (s : :string)) => :string
  (let ((n (string-length s)))
    (let find-start ((i 0))
      (cond
        ((fx>= i n) "")
        ((char=? (string-ref s i) #\{)
         (let scan ((j i) (depth 0) (in-q? #f) (esc? #f))
           (if (fx>= j n)
             ""
             (let ((c (string-ref s j)))
               (cond
                 (in-q?
                  (cond
                    (esc? (scan (fx+ j 1) depth #t #f))
                    ((char=? c #\\) (scan (fx+ j 1) depth #t #t))
                    ((char=? c #\") (scan (fx+ j 1) depth #f #f))
                    (else (scan (fx+ j 1) depth #t #f))))
                 ((char=? c #\") (scan (fx+ j 1) depth #t #f))
                 ((char=? c #\{) (scan (fx+ j 1) (fx+ depth 1) #f #f))
                 ((char=? c #\})
                  (let ((nd (fx- depth 1)))
                    (if (fx= nd 0)
                      (substring s i (fx+ j 1))
                      (scan (fx+ j 1) nd #f #f))))
                 (else (scan (fx+ j 1) depth #f #f)))))))
        (else (find-start (fx+ i 1)))))))

;; Fast pure-Scheme JSON object snippet & structural shape signature extractor.
;; Extracts the first balanced top-level `{ ... }` JSON object (`<= 4096` chars)
;; with >= 2 string keys, returning `(values clean-json-str shape-sig)` or `(values #f #f)`.
(def (adaptive-kv-extract-json-object-snippet (raw-text : :string))
  (let ((len (string-length raw-text)))
    (if (or (fx< len 8) (fx> len 4096))
      (values #f #f)
      (let* ((clean (%extract-first-json-object (%strip-json-fence raw-text)))
             (cn    (string-length clean)))
        (if (fx< cn 8)
          (values #f #f)
          (with-catch
            (lambda (_e) (values #f #f))
            (lambda ()
              (let ((val (read-json (open-input-string clean))))
                (let ((al (cond ((WAList? val) (:- (json->alist val) :list))
                                ((hash-table? val) (hash->list val))
                                (else #f))))
                  (if (or (not (list? al)) (fx< (length al) 2))
                    (values #f #f)
                    (let ((out (open-output-string)))
                      (let lp ((xs al) (first? #t))
                        (if (null? xs)
                          (values clean (get-output-string out))
                          (let ((p (car xs)))
                            (if (not (and (pair? p) (string? (car p))))
                              (values #f #f)
                              (begin
                                (unless first? (write-char #\, out))
                                (display (car p) out)
                                (write-char #\: out)
                                (display (%json-val-type-tag (cdr p)) out)
                                (lp (cdr xs) #f)))))))))))))))))

;; Shared KV-prefix length (`min(16, max(4, 2/3 * len))`) used consistently for
;; both `adaptive-kv-prompt-prefix-key` and variable suffix extraction (`SG-8d`).
(def (adaptive-kv-shared-prefix-len (prompt-ids : :list)) => :fixnum
  (let ((n (length prompt-ids)))
    (fxmin n (fxmax 4 (fxmin 16 (fxquotient (fx* n 2) 3))))))

;; Stable KV-prefix fingerprint over leading shared prompt tokens (`min(16, 2/3 * len)`),
;; so repeated agent/KV-cached requests sharing the same system/instruction prefix
;; resolve to the same O(1) adaptive grammar slot while differing only in variable suffix.
(def (adaptive-kv-prompt-prefix-key (prompt-ids : :list)) => :string
  (let* ((take (adaptive-kv-shared-prefix-len prompt-ids))
         (out  (open-output-string)))
    (let lp ((xs prompt-ids) (i 0))
      (when (and (pair? xs) (fx< i take))
        (when (fx> i 0) (write-char #\, out))
        (display (car xs) out)
        (lp (cdr xs) (fx+ i 1))))
    (%short-digest (get-output-string out))))

(def (%kv-str-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%kv-str-contains-ci? (hay-lc : :string) (needle : :string)) => :boolean
  (let* ((nd (%kv-str-downcase needle))
         (hn (string-length hay-lc))
         (nn (string-length nd)))
    (if (or (fx<= nn 0) (fx> nn hn))
      #f
      (let lp ((i 0))
        (cond
          ((fx> (fx+ i nn) hn) #f)
          ((let chk ((j 0))
             (or (fx>= j nn)
                 (and (char=? (string-ref hay-lc (fx+ i j)) (string-ref nd j))
                      (chk (fx+ j 1)))))
           #t)
          (else (lp (fx+ i 1))))))))

(def (%kv-scalar->needle v) => :string
  (cond
    ((string? v)    v)
    ((number? v)    (number->string v))
    ((boolean? v)   (if v "true" "false"))
    ((eq? v #!void) "null")
    (else           "")))

(def (%kv-json-val->open-schema v)
  (cond
    ((or (WAList? v) (hash-table? v))
     (let* ((al   (if (WAList? v) (:- (json->alist v) :list) (hash->list v)))
            (keys (map car al))
            (prps (walist (map (lambda (p) (cons (car p) (%kv-json-val->open-schema (cdr p)))) al))))
       (walist (list (cons "type" "object") (cons "properties" prps) (cons "required" keys)))))
    ((boolean? v) (walist (list (cons "type" "boolean"))))
    ((number? v)  (walist (list (cons "type" "integer"))))
    ((string? v)  (walist (list (cons "type" "string"))))
    (else         (walist (list (cons "type" "null"))))))

;; Build a soft-shadow JSON Schema projecting empirically prefix-invariant scalar fields
;; (`val_t1 == val_t2`, absent from both variable turn suffixes -> `I(V_f; S_t | P_shared) == 0`)
;; to `"const"` while keeping suffix-dependent or varying fields open (`SG-8d`, `0-ULP` soft-shadow!).
(def (%kv-build-prefix-invariant-schema-json (al1 : :list) (al2 : :list)
                                             (sfx1-lc : :string) (sfx2-lc : :string)) => :string
  (let* ((keys (map car al2))
         (props
           (walist
             (map (lambda (p2)
                    (let* ((k    (:- (car p2) :string))
                           (v2   (cdr p2))
                           (p1   (assoc k al1))
                           (v1   (if p1 (cdr p1) #f))
                           (sc?  (or (string? v2) (number? v2) (boolean? v2)))
                           (eqv? (and p1 sc? (equal? v1 v2)))
                           (ndl  (if eqv? (%kv-scalar->needle v2) ""))
                           (in1? (and eqv? (fx> (string-length ndl) 0) (%kv-str-contains-ci? sfx1-lc ndl)))
                           (in2? (and eqv? (fx> (string-length ndl) 0) (%kv-str-contains-ci? sfx2-lc ndl))))
                      (cons k
                            (if (kv-synth-prefix-invariant-field-admissible? eqv? sc? in1? in2? #f)
                              (walist (list (cons "const" v2)))
                              (%kv-json-val->open-schema v2)))))
                  al2))))
    (:- (write-json 'string
          (walist (list (cons "type" "object")
                        (cons "properties" props)
                        (cons "required" keys))))
        :string)))

;; Observe a repeated JSON/structured output or KV-cached response template:
;;   1. Records format observation frequency under `format-key`.
;;   2. Admits synthesis strictly when `kv-synth-grammar-admissible?` holds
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
       explicit-schema?:      (explicit-schema? : :boolean := #f)
       reg:                   (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let* ((gid (string->symbol (string-append "kv_synth_" (%short-digest format-key))))
         (hit (pin-turn-grammar-snapshot gid 0 reg)))
    (if (grammar-turn-snapshot? hit)
      (values #t gid hit)
      (let ((seen (record-grammar-format-observation! format-key reg)))
        (if (not (kv-synth-grammar-admissible? explicit-schema? seen expected-saved-tokens synthesis-cost-tokens))
          (values #f gid #f)
          (let-values (((ok? _r _e)
                        (compile-json-template-r1-grammar!
                          gid sample-json-str
                          mode: 'object
                          ;; `SG-5` invariant: auto-synthesized KV grammars NEVER hard-force
                          ;; unschema'd requests unless caller explicitly passed a hard contract.
                          promote-hard?: (and promote-hard? (kv-synth-execution-hard-force? #t))
                          source-layer: 'evolution
                          reg: reg)))
            (let ((snap (and ok? (pin-turn-grammar-snapshot gid 0 reg))))
              (values (grammar-turn-snapshot? snap) gid snap))))))))

(def (%list-lcp-len (a : :list) (b : :list)) => :fixnum
  (let lp ((xs a) (ys b) (n 0 :- :fixnum)) => :fixnum
    (if (and (pair? xs) (pair? ys) (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum)))
      (lp (cdr xs) (cdr ys) (fx+ n 1))
      n)))

(def (%list-drop-n (xs : :list) (k : :fixnum)) => :list
  (:- (let lp ((cur xs) (i k))
        (if (or (fx<= i 0) (null? cur)) cur (lp (cdr cur) (fx- i 1))))
      :list))

;; End-of-turn adaptive observer for unschema'd KV-cached requests (`SG-5` + `SG-8d`).
;; Computes exact `lcp(p1, p2)` between Turn 1 & Turn 2 prompt tokens when `decode-toks-opt`
;; is supplied so ONLY genuinely varying suffix tokens (`I(V_f; S_t | P_shared) > 0`) block
;; soft-shadow `const` projection. Returns `(values synthesized? prompt-key snapshot-opt)`.
(def (adaptive-kv-grammar-observe-turn!
       (prompt-ids : :list)
       (emitted-text : :string)
       (explicit-schema? : :boolean := #f)
       (suffix-text-opt #f)
       (decode-toks-opt #f)
       reg: (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (if (or explicit-schema? (null? prompt-ids))
    (values #f #f #f)
    (let-values (((clean-json shape-sig) (adaptive-kv-extract-json-object-snippet emitted-text)))
      (if (not (and (string? clean-json) (string? shape-sig)))
        (values #f #f #f)
        (let* ((pkey   (adaptive-kv-prompt-prefix-key prompt-ids))
               (fkey   (string-append pkey ":" shape-sig))
               (sfx-lc (if (string? suffix-text-opt) (%kv-str-downcase suffix-text-opt) ""))
               (cur-al (with-catch (lambda (_e) #f)
                         (lambda ()
                           (let ((v (read-json (open-input-string clean-json))))
                             (cond ((WAList? v) (:- (json->alist v) :list))
                                   ((hash-table? v) (hash->list v))
                                   (else #f))))))
               (t1-tbl (%kv-t1-tbl))
               (t1-rec (concurrent-table-ref t1-tbl fkey #f)))
          (when (and (not t1-rec) (list? cur-al))
            (when (fx>= (concurrent-table-size t1-tbl) +adaptive-kv-max-entries+)
              (set! t1-tbl (make-concurrent-table 64 equal? equal?-hash))
              (atomic-box-set! +adaptive-kv-turn1-samples+ t1-tbl))
            (concurrent-table-set! t1-tbl fkey (vector cur-al sfx-lc prompt-ids)))
          (let-values (((ok? _gid snap)
                        (if (and (vector? t1-rec) (list? cur-al)
                                 (or (procedure? decode-toks-opt)
                                     (and (string? suffix-text-opt) (fx> (string-length sfx-lc) 0))))
                          (let* ((gid (string->symbol (string-append "kv_synth_" (%short-digest fkey))))
                                 (hit (pin-turn-grammar-snapshot gid 0 reg)))
                            (if (grammar-turn-snapshot? hit)
                              (values #t gid hit)
                              (let ((seen (record-grammar-format-observation! fkey reg)))
                                (if (not (kv-synth-grammar-admissible? #f seen 64 96))
                                  (values #f gid #f)
                                  (let-values (((eff-s1 eff-s2)
                                                (if (and (procedure? decode-toks-opt)
                                                         (fx>= (vector-length t1-rec) 3)
                                                         (list? (vector-ref t1-rec 2)))
                                                  (let* ((p1  (:- (vector-ref t1-rec 2) :list))
                                                         (lcp (%list-lcp-len p1 prompt-ids))
                                                         (t1s (%list-drop-n p1 lcp))
                                                         (t2s (%list-drop-n prompt-ids lcp)))
                                                    (values
                                                      (if (pair? t1s) (%kv-str-downcase (:- (decode-toks-opt t1s) :string)) "")
                                                      (if (pair? t2s) (%kv-str-downcase (:- (decode-toks-opt t2s) :string)) "")))
                                                  (values (:- (vector-ref t1-rec 1) :string) sfx-lc))))
                                    (let ((sjson (%kv-build-prefix-invariant-schema-json
                                                   (:- (vector-ref t1-rec 0) :list) cur-al
                                                   eff-s1 eff-s2)))
                                      (let-values (((cok? _r _e)
                                                    (compile-json-schema-r1-grammar!
                                                      gid sjson
                                                      mode: 'object
                                                      promote-hard?: #f
                                                      source-layer: 'evolution
                                                      reg: reg)))
                                        (let ((sn (and cok? (pin-turn-grammar-snapshot gid 0 reg))))
                                          (values (grammar-turn-snapshot? sn) gid sn)))))))))
                          (adaptive-kv-grammar-observe-and-synthesize!
                            fkey clean-json
                            promote-hard?: #f
                            explicit-schema?: #f
                            reg: reg))))
            (when (and ok? (grammar-turn-snapshot? snap))
              (let ((tbl (%kv-bank-tbl)))
                (unless (concurrent-table-ref tbl pkey #f)
                  (when (fx>= (concurrent-table-size tbl) +adaptive-kv-max-entries+)
                    (set! tbl (make-concurrent-table 64 equal? equal?-hash))
                    (atomic-box-set! +adaptive-kv-prompt-grammars+ tbl))
                  (atomic-fxbox-fetch-add! *adaptive-kv-synth-count* 1 (memory-order relaxed)))
                (concurrent-table-set! tbl pkey snap)))
            (values (and ok? (grammar-turn-snapshot? snap)) pkey snap)))))))

;; O(1) lock-free lookup of a soft-shadow KV-synthesized grammar snapshot for `prompt-ids`.
(def (adaptive-kv-grammar-lookup-for-prompt (prompt-ids : :list))
  (let ((tbl (%kv-bank-tbl)))
    (if (or (null? prompt-ids) (fx= (concurrent-table-size tbl) 0))
      #f
      (begin
        (atomic-fxbox-fetch-add! *adaptive-kv-lookup-count* 1 (memory-order relaxed))
        (let* ((pkey (adaptive-kv-prompt-prefix-key prompt-ids))
               (hit  (concurrent-table-ref tbl pkey #f)))
          (when (grammar-turn-snapshot? hit)
            (atomic-fxbox-fetch-add! *adaptive-kv-hit-count* 1 (memory-order relaxed)))
          (and (grammar-turn-snapshot? hit) hit))))))

(def (adaptive-kv-grammar-stats)
  (list (cons 'synthesized (atomic-fxbox-ref *adaptive-kv-synth-count* (memory-order acquire)))
        (cons 'lookups     (atomic-fxbox-ref *adaptive-kv-lookup-count* (memory-order acquire)))
        (cons 'hits        (atomic-fxbox-ref *adaptive-kv-hit-count* (memory-order acquire)))
        (cons 'cached-keys (concurrent-table-size (%kv-bank-tbl)))))

(def (reset-adaptive-kv-grammar-bank!) => :void
  (atomic-box-set! +adaptive-kv-prompt-grammars+ (make-concurrent-table 64 equal? equal?-hash))
  (atomic-box-set! +adaptive-kv-turn1-samples+ (make-concurrent-table 64 equal? equal?-hash))
  (atomic-fxbox-set! *adaptive-kv-synth-count* 0 (memory-order release))
  (atomic-fxbox-set! *adaptive-kv-lookup-count* 0 (memory-order release))
  (atomic-fxbox-set! *adaptive-kv-hit-count* 0 (memory-order release))
  (void))

(.def (AdaptiveKvGrammarSynthesizer. self [AlgorithmEngineBase.])
  feature-name:        'adaptive-kv-cache-grammar-synthesizer
  implementation-name: 'roi-gated-gerbil-parser-self-synthesizing-grammar-prototype
  zero-ulp-exact?:     #t
  extract-json-shape:      adaptive-kv-extract-json-object-snippet
  shared-prefix-len:       adaptive-kv-shared-prefix-len
  prompt-prefix-key:       adaptive-kv-prompt-prefix-key
  observe-and-synthesize!: adaptive-kv-grammar-observe-and-synthesize!
  observe-turn!:           adaptive-kv-grammar-observe-turn!
  lookup-for-prompt:       adaptive-kv-grammar-lookup-for-prompt
  stats:                   adaptive-kv-grammar-stats
  reset-bank!:             reset-adaptive-kv-grammar-bank!
  roi-admissible?:         kv-synth-grammar-admissible?
  prefix-invariant-admissible?: kv-synth-prefix-invariant-field-admissible?)

;; Unidirectional POO Port mounting `:gerbil-parser` adaptive LALR(1) synthesis
;; into Kontinuum's independent `Runtime.Jepa` framework (`EpistemicCollapse -> Runtime.Jepa`).
(def (make-gerbil-parser-jepa-synthesizer-port
       (reg : grammar-catalog-registry := default-grammar-catalog-registry))
  (let ((p (.mix (.o synthesizer-id: 'gerbil-parser-poo-lalr-synthesizer
                     extract-shape-fn: adaptive-kv-extract-json-object-snippet
                     observe-and-synthesize-fn:
                       (lambda (format-key clean-json)
                         (adaptive-kv-grammar-observe-and-synthesize!
                           format-key clean-json
                           promote-hard?: #f
                           explicit-schema?: #f
                           reg: reg))
                     hard-force-fn: kv-synth-execution-hard-force?)
                 JepaGrammarSynthesizerPort.)))
    (force-object p)
    p))

(def GerbilParserJepaSynthesizerPort.
  (make-gerbil-parser-jepa-synthesizer-port default-grammar-catalog-registry))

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
