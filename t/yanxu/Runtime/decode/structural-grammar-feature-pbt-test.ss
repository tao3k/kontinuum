;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Red-Blue PBT & Yuanxu Feature Contract Verification for
;;; `(decode +structural-grammar)` & `GrammarCatalogConfigDomain.` (`grammars:`):
;;;   1. Yuanxu Feature contract & `EpistemicCollapse` refinement (`(decode +structural-grammar)`),
;;;      plus Dynamic Config `grammars:` domain default boot, hot-reload, alias/tombstone,
;;;      cold-slot protection, safety-invariant fail-closed rejection, and rollback.
;;;   2. Bounded compilation sandbox (state/production limits, malformed IR fail-closed)
;;;      and two-hit / amortized ROI gate blocking one-shot synthesis waste.
;;;   3. Two-stage promotion firewall (`'r1-soft-shadow` -> `SpecComplete` / signed
;;;      `'r1-hard-certified`), multi-token persistent `lr-checkpoint` forced chains,
;;;      and exact BPE roundtrip guard (`decode(encode(S)) == S`) fail-closed rejection.
;;;   4. Turn-pinned immutable snapshot immunity to mid-turn grammar hot-reload,
;;;      O(1) persistent branch fork, and full 6-guard unified incremental CST R0 matrix
;;;      (including live bi-temporal invalidation).
;;;   5. Preloaded turn-boundary `ASP` scoped symbol frontier in R1-Soft + Pass-0 seeds,
;;;      zero hot-path IPC, zero full-vocab scans, and `<= 50 us` cached LR step bound.
;;;   6. Canonical cross-campaign flush ordering (`early-exit-tail -> r1-lazy-sync ->
;;;      bifurcation-wave`) and live leaf delegation from `structural-cone-oracle.ss`.

(import :std/test
        :clan/poo/object
        :clan/poo/type
        (only-in :gerbil-parser/src/runtime/identity sha256-text)
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/active-snapshot
        :tao3k/kontinuum/runtime/epistemic-collapse/interface
        :tao3k/kontinuum/runtime/epistemic-collapse/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/packs
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/registry
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ast
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-ascent-coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-wy-fold
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/thought-graph-mcone-actor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/objects
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-grammar/interface sgf.)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
        :tao3k/kontinuum/reasoning/temporal-causality/bitemporal-cone-eval
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/structural-cone-spec/oracle)

(export structural-grammar-feature-pbt-test)

;; Deterministic character-level exact BPE codec for testing exact roundtrip.
(def (%make-exact-char-bpe-codec)
  (make-closure-bpe-codec-iface
    (lambda ((s : :string))
      (let ((n (string-length s)))
        (let lp ((i 0) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (lp (fx+ i 1) (cons (fx+ 100 (char->integer (string-ref s i))) acc))))))
    (lambda ((toks : :list))
      (list->string
        (map (lambda (t) (integer->char (fxmax 0 (fx- (:- t :fixnum) 100)))) toks)))))

;; Deliberately broken BPE codec that drops characters on decode to test
;; fail-closed BPE boundary mismatch rejection in R1-Hard.
(def (%make-mismatched-bpe-codec)
  (make-closure-bpe-codec-iface
    (lambda ((s : :string))
      (let ((n (string-length s)))
        (let lp ((i 0) (acc '()))
          (if (fx>= i n)
            (reverse acc)
            (lp (fx+ i 1) (cons (fx+ 100 (char->integer (string-ref s i))) acc))))))
    (lambda ((_toks : :list))
      "CORRUPT_BPE_SPLIT")))

;; Build a clean dynamic `gerbil-parser.grammar-ir.v1` S-expr for testing
;; runtime meta-grammar self-synthesis without compile-time macros.
(def (%make-custom-kv-grammar-ir (keyword-lit : :string))
  `((schema . "gerbil-parser.grammar-ir.v1")
    (grammar . custom-kv-grammar)
    (syntax-kinds
      (KvDoc node (key val))
      (Whitespace token (text))
      (Identifier token (text))
      (Number token (text))
      (Punctuation token (text))
      (Unknown token (text)))
    (terminals
      (whitespace Whitespace)
      (identifier Identifier)
      (number Number)
      (punctuation Punctuation)
      (unknown Unknown))
    (lexical-rules
      (whitespace (whitespace+))
      (number (decimal-digit+))
      (identifier (identifier))
      (punctuation (literals "{" "}" "=" ";"))
      (unknown (fallback)))
    (rules
      (kv-doc
        (alias KvDoc
               (sequence
                 (literal ,keyword-lit)
                 (literal "{")
                 (field key (token identifier))
                 (literal "=")
                 (field val (token number))
                 (literal ";")
                 (literal "}")))))
    (extras (whitespace))
    (keywords ,keyword-lit)
    (parser-entrypoints (kv-doc parse pure))
    (recoveries)
    (conflict-policy . reject)
    (case-insensitive? . #f)
    (flow (source lexical) (lexical parser) (parser cst))))

(def (%s32-contains? (vec : :s32vector) (n : :fixnum) (target : :fixnum)) => :boolean
  (let lp ((i 0))
    (cond
      ((fx>= i n) #f)
      ((fx= (s32vector-ref vec i) target) #t)
      (else (lp (fx+ i 1))))))

(def structural-grammar-feature-pbt-test
  (test-suite "Runtime.Decode `(decode +structural-grammar)` & `GrammarCatalogConfigDomain.` Red-Blue PBT"

    ;; ------------------------------------------------------------------------
    ;; 1. Yuanxu Feature Contract + Dynamic Config `grammars:` Domain
    ;; ------------------------------------------------------------------------
    (test-case "Yuanxu feature contract & Dynamic Config grammars domain reload/fail-closed/rollback"
      ;; Verify `(decode +structural-grammar)` Feature contract and refinement
      (check (and (memq 'structural-grammar (.@ EpistemicCollapse features)) #t) => #t)
      (let* ((core-exports (.@ (.@ EpistemicCollapse core) exports))
             (refined      ((.@ sgf.Feature refine) core-exports)))
        (check (element? EpistemicCollapseScopeType refined) => #t)
        (check (element? DecodeStructuralGrammarFeatureContract refined) => #t)
        (check (.@ (.@ refined structural-grammar) feature) => 'decode-single-authority-structural-grammar))

      ;; Verify Dynamic Config `grammars:` 5th domain mount, alias, tombstone, hot-reload & rollback
      (let ((rt (make-dynamic-config-runtime DefaultConfigInterface.)))
        (check (and (memq 'grammars (dynamic-config-domain-ids rt)) #t) => #t)
        (let-values (((kind canon _entry _notes) (resolve-config-domain-entry DefaultConfigInterface. 'grammar-catalog)))
          (check kind => 'active)
          (check canon => 'grammars))
        (let-values (((kind _canon _entry _notes) (resolve-config-domain-entry DefaultConfigInterface. 'regex-dfa-grammar)))
          (check kind => 'retired))

        (let ((d0 (dynamic-config-active-desc rt 'grammars)))
          (check (grammar-catalog-desc? d0) => #t)
          (check (grammar-catalog-desc-default-grammar-id d0) => 'json-object)
          (check (grammar-catalog-desc-max-lr-states d0) => 4096)
          (check (grammar-catalog-desc-max-compile-ms d0) => 50)
          (check (grammar-catalog-desc-min-seen-for-auto-synthesis d0) => 2)
          (check (grammar-catalog-desc-require-spec-complete-for-r1-hard d0) => #t)
          (check (grammar-catalog-desc-require-bpe-roundtrip-for-r1-hard d0) => #t)
          (check (grammar-catalog-desc-turn-pin-grammar-snapshot d0) => #t)
          (check (grammar-catalog-desc-zero-hot-path-ipc d0) => #t))

        ;; Valid hot-reload of hot slots
        (dynamic-config-reload-json! rt 'grammars
          "{\"max-compile-ms\": 25, \"min-seen-for-auto-synthesis\": 3, \"cached-lr-step-max-us\": 30}")
        (refresh-serve-dynamic-config-cache! rt)
        (check (active-grammar-max-compile-ms 50) => 25)
        (check (active-grammar-min-seen-for-auto-synthesis 2) => 3)
        (check (active-grammar-cached-lr-step-max-us 50) => 30)

        ;; Fail-closed rejection when attempting to weaken safety invariants or exceed bounds
        (for-each
          (lambda (bad-json)
            (let-values (((ok? _gen _msg) (dynamic-config-reload-json! rt 'grammars bad-json)))
              (check ok? => #f)))
          '("{\"require-spec-complete-for-r1-hard\": false}"
            "{\"require-bpe-roundtrip-for-r1-hard\": false}"
            "{\"turn-pin-grammar-snapshot\": false}"
            "{\"zero-hot-path-ipc\": false}"
            "{\"max-compile-ms\": 200}"
            "{\"min-seen-for-auto-synthesis\": 1}"
            "{\"cached-lr-step-max-us\": 250}"
            "{\"max-lr-states\": 2048}"))

        ;; Clean rollback restores baseline values
        (dynamic-config-rollback! rt 'grammars)
        (refresh-serve-dynamic-config-cache! rt)
        (check (active-grammar-max-compile-ms 99) => 50)
        (check (active-grammar-min-seen-for-auto-synthesis 99) => 2)
        (refresh-serve-dynamic-config-cache! #f)))

    ;; ------------------------------------------------------------------------
    ;; 2. Bounded Compilation Sandbox & Two-Hit / Amortized ROI Gate
    ;; ------------------------------------------------------------------------
    (test-case "Bounded compilation sandbox rejects oversized/malformed grammars and one-shot ROI waste"
      (reset-grammar-catalog-telemetry!)
      (let* ((reg   (create-grammar-catalog-registry))
             (ep0   (grammar-registry-current-epoch reg))
             (kv-ir (%make-custom-kv-grammar-ir "record")))

        ;; Oversized LR state limit fails closed with ZERO registry mutation
        (let ((out-st (compile-grammar-ir-sandboxed 'too-big-st kv-ir 'evolution 4 1024 50)))
          (check (grammar-compile-outcome-admitted? out-st) => #f)
          (check (grammar-compile-outcome-reason out-st) => 'state-limit-exceeded)
          (check (grammar-registry-current-epoch reg) => ep0))

        ;; Oversized production limit fails closed
        (let ((out-pr (compile-grammar-ir-sandboxed 'too-big-pr kv-ir 'evolution 4096 1 50)))
          (check (grammar-compile-outcome-admitted? out-pr) => #f)
          (check (grammar-compile-outcome-reason out-pr) => 'production-limit-exceeded))

        ;; Malformed IR fails closed cleanly
        (let ((out-bad (compile-grammar-ir-sandboxed 'bad-ir '((not-valid . #t)) 'evolution 4096 1024 50)))
          (check (grammar-compile-outcome-admitted? out-bad) => #f)
          (check (grammar-compile-outcome-reason out-bad) => 'compile-error))

        ;; One-shot ephemeral format (seen=1) blocked by 2-hit ROI gate
        (check (record-grammar-format-observation! "fp-record-v1" reg) => 1)
        (let-values (((ok1 why1 _e1)
                      (register-synthesized-grammar! 'record-dsl "fp-record-v1" kv-ir 64 96 reg)))
          (check ok1 => #f)
          (check why1 => 'roi-gate-rejected)
          (check (grammar-registry-lookup 'record-dsl reg) => #f))

        ;; Second hit (seen=2, 2*64 = 128 > 96) passes ROI gate and compiles into shadow stage
        (check (record-grammar-format-observation! "fp-record-v1" reg) => 2)
        (let-values (((ok2 why2 entry2)
                      (register-synthesized-grammar! 'record-dsl "fp-record-v1" kv-ir 64 96 reg)))
          (check ok2 => #t)
          (check why2 => 'registered-r1-soft-shadow)
          (check (compiled-grammar-entry? entry2) => #t)
          (check (compiled-grammar-entry-promotion-stage entry2) => 'r1-soft-shadow)
          (check (fx> (compiled-grammar-entry-state-count entry2) 0) => #t)
          (check (fx> (grammar-registry-current-epoch reg) ep0) => #t))))

    ;; ------------------------------------------------------------------------
    ;; 3. Two-Stage Promotion Firewall, Multi-Token Forced Chains & BPE Roundtrip
    ;; ------------------------------------------------------------------------
    (test-case "Two-stage promotion firewall, persistent multi-token forced chain, and BPE roundtrip guard"
      (reset-lr-structural-telemetry!)
      (let* ((reg   (create-grammar-catalog-registry))
             (codec (%make-exact-char-bpe-codec))
             (badc  (%make-mismatched-bpe-codec))
             (kv-ir (%make-custom-kv-grammar-ir "record")))

        ;; Register operator grammar -> MUST start in `'r1-soft-shadow`
        (let-values (((ok _why _e) (register-operator-grammar! 'custom-kv kv-ir 'domain-json reg)))
          (check ok => #t))

        ;; In `'r1-soft-shadow`: probe-forced-span! MUST return 0; probe-closed-set! emits GPU-verified candidates
        (let* ((snap-soft (pin-turn-grammar-snapshot 'custom-kv 7 reg)))
          (check (grammar-turn-snapshot-promotion-stage snap-soft) => 'r1-soft-shadow)
          (let-values (((oif _raw) (make-lr-structural-oracle-iface snap-soft codec)))
            (let ((out-f (make-s32vector 32 0))
                  (out-s (make-s32vector 16 0)))
              (check (StructuralGrammarOracleIface-probe-forced-span! oif -1 out-f 32) => 0)
              (check (fx> (StructuralGrammarOracleIface-probe-closed-set! oif -1 out-s 16) 0) => #t))))

        ;; Unverified promotion (empty corpus, no signature) fails closed
        (let-values (((pok0 pwhy0 _pe0) (promote-grammar-to-r1-hard! 'custom-kv '() "" "" reg)))
          (check pok0 => #f)
          (check pwhy0 => 'promotion-firewall-rejected))

        ;; Failing corpus sample fails closed
        (let-values (((pok1 pwhy1 _pe1) (promote-grammar-to-r1-hard! 'custom-kv '("bad syntax") "" "" reg)))
          (check pok1 => #f)
          (check pwhy1 => 'promotion-firewall-rejected))

        ;; SpecComplete corpus verification promotes cleanly to `'r1-hard-certified`
        (let-values (((pok2 pwhy2 pe2)
                      (promote-grammar-to-r1-hard!
                        'custom-kv '("record { alpha = 42; }" "record { beta = 7; }") "" "" reg)))
          (check pok2 => #t)
          (check pwhy2 => 'promoted-r1-hard)
          (check (compiled-grammar-entry-spec-complete? pe2) => #t))

        ;; After promotion: multi-token forced chain `"record{"` emits exact roundtripped tokens
        (let* ((snap-hard (pin-turn-grammar-snapshot 'custom-kv 7 reg)))
          (check (grammar-turn-snapshot-promotion-stage snap-hard) => 'r1-hard-certified)
          (let-values (((oif raw) (make-lr-structural-oracle-iface snap-hard codec)))
            (let* ((out-f (make-s32vector 32 0))
                   (n     (StructuralGrammarOracleIface-probe-forced-span! oif -1 out-f 32))
                   (toks  (let lp ((i 0) (acc '()))
                            (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (s32vector-ref out-f i) acc)))))
                   (dec   (BpeCodecIface-decode-tokens codec toks)))
              (check dec => "record{")
              ;; Persistent checkpoint was NOT mutated by probing!
              (check (lr-structural-oracle-state raw) => 0)))

          ;; Broken BPE codec fails closed (`0` forced tokens) and records reject telemetry
          (let-values (((oif-bad _raw-bad) (make-lr-structural-oracle-iface snap-hard badc)))
            (let ((out-b (make-s32vector 32 0)))
              (check (StructuralGrammarOracleIface-probe-forced-span! oif-bad -1 out-b 32) => 0)
              (check (fx> (cdr (assq 'bpe-roundtrip-rejects (lr-structural-telemetry-snapshot))) 0) => #t))))

        ;; Built-in `plan-dsl` extracts 4-literal deterministic chain `"plan{budget="`
        (let* ((snap-plan (pin-turn-grammar-snapshot 'plan-dsl 1 reg)))
          (let-values (((oif _raw) (make-lr-structural-oracle-iface snap-plan codec)))
            (let* ((out-p (make-s32vector 32 0))
                   (n     (StructuralGrammarOracleIface-probe-forced-span! oif -1 out-p 32))
                   (toks  (let lp ((i 0) (acc '()))
                            (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (s32vector-ref out-p i) acc))))))
              (check (BpeCodecIface-decode-tokens codec toks) => "plan{budget="))))))

    ;; ------------------------------------------------------------------------
    ;; 4. Turn-Pinned Snapshot, O(1) Persistent Fork & Full 6-Guard CST R0 Matrix
    ;; ------------------------------------------------------------------------
    (test-case "Turn-pinned snapshot immunity to hot-reload, O(1) fork, and 6-guard unified CST R0 matrix"
      (let* ((reg      (create-grammar-catalog-registry))
             (codec    (%make-exact-char-bpe-codec))
             (snap-old (pin-turn-grammar-snapshot 'plan-dsl 5 reg))
             (dig-old  (grammar-turn-snapshot-grammar-digest snap-old)))

        ;; Hot-reload `plan-dsl` with a different grammar mid-turn
        (let-values (((ok _why _e)
                      (register-operator-grammar! 'plan-dsl (%make-custom-kv-grammar-ir "v2plan") 'user-scheme reg)))
          (check ok => #t))
        (let* ((snap-new (pin-turn-grammar-snapshot 'plan-dsl 5 reg))
               (dig-new  (grammar-turn-snapshot-grammar-digest snap-new)))
          ;; New turns see the new digest; pinned in-flight turn retains old immutable digest!
          (check (not (string=? dig-old dig-new)) => #t)
          (check (grammar-turn-snapshot-grammar-digest snap-old) => dig-old))

        ;; O(1) persistent fork diverges child branch without mutating parent checkpoint
        (let-values (((_p-oif parent) (make-lr-structural-oracle-iface snap-old codec)))
          (check (lr-structural-oracle-advance-lexeme! parent "plan {") => #t)
          (let ((st-parent-before (lr-structural-oracle-state parent)))
            (let-values (((_c-oif child) (lr-structural-oracle-fork parent)))
              (check (lr-structural-oracle-advance-lexeme! child "budget = 100;") => #t)
              (check (lr-structural-oracle-state parent) => st-parent-before)
              (check (not (fx= (lr-structural-oracle-state child) st-parent-before)) => #t))))

        ;; Full 6-guard unified incremental CST R0 adversarial matrix
        (let* ((ov-clean (make-asp-marlin-turn-overlay-iface '() 11 200 3 5 '() '() '()))
               (base-rcp (make-cst-r0-reuse-receipt
                           "cone-main" dig-old "cst-hash-1" #t #t #t 3 5 11 100 200 '#s32(101 102 103))))
          ;; All 6 guards clean -> admitted
          (let ((v-ok (verify-six-guard-cst-r0-reuse base-rcp snap-old ov-clean)))
            (check (cst-r0-reuse-verdict-admitted? v-ok) => #t)
            (check (cst-r0-reuse-verdict-reason v-ok) => 'admitted)
            (check (s32vector-length (cst-r0-reuse-verdict-tokens v-ok)) => 3))

          ;; Guard 1: spec-incomplete
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" dig-old "h" #f #t #t 3 5 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-spec-incomplete)
          ;; Guard 2a: dirty CST subtree
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" dig-old "h" #t #f #t 3 5 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-dirty-cst-subtree)
          ;; Guard 2b: non-0ulp provenance
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" dig-old "h" #t #t #f 3 5 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-non-0ulp-provenance)
          ;; Guard 2c: dirty cone or tainted cone
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     base-rcp snap-old
                     (make-asp-marlin-turn-overlay-iface '() 11 200 3 5 '("cone-main") '() '())))
                 => 'guard-cone-dirty)
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     base-rcp snap-old
                     (make-asp-marlin-turn-overlay-iface '() 11 200 3 5 '() '("cone-main") '())))
                 => 'guard-tainted-cone)
          ;; Guard 3: world-epoch mismatch
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" dig-old "h" #t #t #t 99 5 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-world-epoch-mismatch)
          ;; Guard 4: policy-epoch mismatch
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" dig-old "h" #t #t #t 3 99 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-policy-epoch-mismatch)
          ;; Guard 5: grammar-digest mismatch (stale CST after hot-reload)
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     (make-cst-r0-reuse-receipt "cone-main" "sha256:stale" "h" #t #t #t 3 5 11 100 200 '#s32(1))
                     snap-old ov-clean))
                 => 'guard-grammar-digest-mismatch)
          ;; Guard 6a: stale ASP generation
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     base-rcp snap-old
                     (make-asp-marlin-turn-overlay-iface '() 12 200 3 5 '() '() '())))
                 => 'guard-asp-generation-stale)
          ;; Guard 6b: late knowledgeTime retraction
          (check (cst-r0-reuse-verdict-reason
                   (verify-six-guard-cst-r0-reuse
                     base-rcp snap-old
                     (make-asp-marlin-turn-overlay-iface '() 11 201 3 5 '() '() '())))
                 => 'guard-late-knowledge-retraction)
          ;; Guard 6c: live bi-temporal invalidation event (validTime=150 > sealed-vt=100) + malformed event fail-closed
          (let* ((ev (cons 150 180))
                 (ov-ev (make-asp-marlin-turn-overlay-iface
                          '() 11 200 3 5 '() '() (list (cons "cone-main" (list ev)))))
                 (ov-bad (make-asp-marlin-turn-overlay-iface
                           '() 11 200 3 5 '() '() (list (cons "cone-main" (list 'malformed-ev))))))
            (check (cst-r0-reuse-verdict-reason
                     (verify-six-guard-cst-r0-reuse base-rcp snap-old ov-ev))
                   => 'guard-bitemporal-invalidated)
            (check (cst-r0-reuse-verdict-reason
                     (verify-six-guard-cst-r0-reuse base-rcp snap-old ov-bad))
                   => 'guard-bitemporal-invalidated)))))

    ;; ------------------------------------------------------------------------
    ;; 5. ASP Scoped Symbol Frontier in R1-Soft, Pass-0 Seeds & <= 50 us Latency
    ;; ------------------------------------------------------------------------
    (test-case "ASP scoped symbol frontier feeds R1-Soft and Pass-0 seeds with 0 IPC, 0 vocab scans, <= 50 us"
      (reset-lr-structural-telemetry!)
      (let* ((reg     (create-grammar-catalog-registry))
             (codec   (%make-exact-char-bpe-codec))
             (snap    (pin-turn-grammar-snapshot 'plan-dsl 1 reg))
             (overlay (make-asp-marlin-turn-overlay-iface
                        '(("plan-body" . ("fetch" "verify" "commit")))
                        4 100 1 1)))
        (let-values (((oif raw) (make-lr-structural-oracle-iface snap codec overlay "plan-body")))
          ;; Advance to `step <identifier>` position where LR expects `(terminal token identifier)`
          (check (lr-structural-oracle-advance-lexeme! raw "plan { budget = 100; step") => #t)
          (let ((out-f (make-s32vector 16 0))
                (out-s (make-s32vector 16 0)))
            ;; R1-Hard MUST NOT force open identifiers even when ASP provides candidates!
            (check (StructuralGrammarOracleIface-probe-forced-span! oif -1 out-f 16) => 0)
            ;; R1-Soft + Pass-0 seeds MUST contain first tokens of "fetch" ('f'), "verify" ('v'), "commit" ('c')
            (let ((n (StructuralGrammarOracleIface-probe-closed-set! oif -1 out-s 16)))
              (check (fx>= n 3) => #t)
              (check (%s32-contains? out-s n (fx+ 100 (char->integer #\f))) => #t)
              (check (%s32-contains? out-s n (fx+ 100 (char->integer #\v))) => #t)
              (check (%s32-contains? out-s n (fx+ 100 (char->integer #\c))) => #t))
            ;; Pass-0 seeds helper matches R1-Soft frontier
            (let ((seeds (lr-structural-oracle-pass0-seeds raw 16)))
              (check (fx>= (s32vector-length seeds) 3) => #t))
            ;; Cached hot-path benchmark across 500 probes: 0 IPC, 0 full-vocab scans, avg <= 50 us
            (let ((t0 (time->seconds (current-time))))
              (do ((i 0 (fx+ i 1))) ((fx>= i 500))
                (StructuralGrammarOracleIface-probe-closed-set! oif -1 out-s 16))
              (let* ((elapsed-us (fl* (fl- (time->seconds (current-time)) t0) 1000000.0))
                     (avg-us     (fl/ elapsed-us 500.0))
                     (tel        (lr-structural-telemetry-snapshot)))
                (check (fl<= avg-us 50.0) => #t)
                (check (cdr (assq 'hot-path-ipc-calls tel)) => 0)
                (check (cdr (assq 'full-vocab-scans tel)) => 0)))))))

    ;; ------------------------------------------------------------------------
    ;; 6. Canonical Cross-Campaign Flush Ordering & Live Leaf Adapter in Server
    ;; ------------------------------------------------------------------------
    (test-case "Canonical flush ordering (tail -> r1-lazy-sync -> wave) & thin leaf server adapter"
      (let ((plan (compute-canonical-flush-plan 100 4 6 8)))
        (check (canonical-flush-plan-valid? plan) => #t)
        (check (canonical-flush-plan-next-pos plan) => 118)
        (let ((stages (canonical-flush-plan-stages plan)))
          (check (map canonical-flush-stage-kind stages)
                 => '(early-exit-tail r1-lazy-sync bifurcation-wave))
          (check (map canonical-flush-stage-pos0 stages) => '(100 104 110))
          (check (verify-canonical-flush-order stages 100) => #t)
          ;; Out-of-order flush (r1-lazy-sync before early-exit-tail) MUST fail closed!
          (check (verify-canonical-flush-order
                   (list (make-canonical-flush-stage 'r1-lazy-sync 100 6)
                         (make-canonical-flush-stage 'early-exit-tail 106 4))
                   100)
                 => #f)
          ;; Overlapping positions MUST fail closed!
          (check (verify-canonical-flush-order
                   (list (make-canonical-flush-stage 'early-exit-tail 100 4)
                         (make-canonical-flush-stage 'r1-lazy-sync 103 6))
                   100)
                 => #f)))

      ;; Coding fence request via server/actor-protocol/features/epistemic-control leaf adapter now returns
      ;; live `gerbil-parser` LR(1) shadow oracle (NOT inert passive -1!)
      (let* ((codec (%make-exact-char-bpe-codec))
             (oif   (compile-request-structural-oracle
                      #f
                      (lambda (s) (BpeCodecIface-encode-text codec s))
                      #t
                      (lambda (toks) (BpeCodecIface-decode-tokens codec toks)))))
        (check (SpanOracleIface? oif) => #t)
        (let ((out-f (make-s32vector 16 0))
              (out-s (make-s32vector 16 0)))
          ;; Shadow mode: 0 forced tokens (100% 0-ULP safe), >0 live expected LR continuations!
          (check (SpanOracleIface-probe-forced-span! oif -1 out-f 16) => 0)
          (check (fx> (SpanOracleIface-probe-closed-set! oif -1 out-s 16) 0) => #t))))

    ;; ------------------------------------------------------------------------
    ;; 7. RFC-0004 ThoughtGraphAST Native `:gerbil-parser` Public Surface PBT
    ;; ------------------------------------------------------------------------
    (test-case "RFC-0004 ThoughtGraphAST native gerbil-parser LanguageLoader, Unparser, UTF-8 SpanEdit, GraphQuery & R0 repair"
      (let* ((reg   (create-grammar-catalog-registry))
             (codec (%make-exact-char-bpe-codec))
             (snap  (pin-turn-grammar-snapshot 'thought-graph-ast 1 reg))
             (ov    (make-asp-marlin-turn-overlay-iface '() 1 100 1 1 '() '() '())))
        ;; 1. Built-in `thought-graph-ast` (`repeat1` + `comma-sep`) forces 0-DRAM chain `"thought{hole"`
        (check (grammar-turn-snapshot-promotion-stage snap) => 'r1-hard-certified)
        (let-values (((oif _raw) (make-lr-structural-oracle-iface snap codec)))
          (let* ((out-f (make-s32vector 32 0))
                 (n     (StructuralGrammarOracleIface-probe-forced-span! oif -1 out-f 32))
                 (toks  (let lp ((i 0) (acc '()))
                          (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (s32vector-ref out-f i) acc))))))
            (check (BpeCodecIface-decode-tokens codec toks) => "thought{hole")))

        ;; 2. Official `thought-graph-language`, `defsyntax-corpus`, `ThoughtGraphProjection`, & ISO-BNF R1 promotion
        (check (fx>= (string-length +thought-graph-projection-digest+) 64) => #t)
        (check (fx>= (string-length +thought-graph-iso-bnf-digest+) 64) => #t)
        (let-values (((ok why entry) (compile-thought-graph-ast-r1-grammar! 'thought-ast-iso reg: reg)))
          (check ok => #t)
          (check why => 'promoted-r1-hard)
          (check (compiled-grammar-entry-spec-complete? entry) => #t))

        ;; 3. Native `ThoughtGraphUnparserPolicy.` roundtrip + UTF-8 `[syntax-node-start, syntax-node-end)` spans
        (let-values (((utf8-doc utf8-spanned)
                      (render-thought-graph-ast-document
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved  "分母 x ≠ 0 ∧ ΔlnZ = 0")
                              (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'culprit "零除冲突 ⊥")
                              (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'solved  "上界收敛 ≤ 152KiB"))
                        'g4 '(g2 g3))))
          ;; UTF-8 byte length strictly exceeds character length (`byte-end > string-length` prefix!)
          (check (fx> (u8vector-length (string->utf8 utf8-doc)) (string-length utf8-doc)) => #t)
          (check (string=? (verify-thought-graph-roundtrip! utf8-doc) utf8-doc) => #t)
          (let ((g2-utf8 (list-ref utf8-spanned 1))
                (g3-utf8 (list-ref utf8-spanned 2)))
            (let-values (((ed-ok? _st _dl _rep ed-res)
                          (apply-thought-ast-culprit-edit/verified
                            utf8-doc
                            g2-utf8
                            (make-thought-ast-hole 'g2 '(g1) 2 #f 0 0 'solved "非零见证 x ≠ 0"))))
              (check ed-ok? => #t)
              (check (.@ ed-res verified?) => #t)
              (let-values (((re-holes gid gdeps _cst)
                            (parse-thought-graph->holes (.@ ed-res source) utf8-spanned)))
                (check gid => 'g4)
                (check gdeps => '(g2 g3))
                (check (thought-ast-hole-status (list-ref re-holes 1)) => 'solved)
                (check (thought-ast-hole-payload (list-ref re-holes 2)) => (thought-ast-hole-payload g3-utf8))))))

        ;; 4. `:gerbil-parser/graph-support/query` transitive lineage & `M-Cone` wave packing
        (let* ((dag-holes (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved  "x_dom")
                                (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                                (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'culprit "div_zero")
                                (make-thought-ast-hole 'g4 '(g3)   8 #f 0 0 'solved  "mid_step")
                                (make-thought-ast-hole 'g5 '(g2 g4) 16 #f 0 0 'solved "two_hop_dep")))
               (waves (partition-thought-ast-mcone-waves
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved  "x_dom")
                              (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'pending "")
                              (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'pending "")
                              (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'pending "")
                              (make-thought-ast-hole 'g5 '(g1)   4 #f 0 0 'pending "")))))
          (check (map (lambda (w) (map thought-ast-hole-id w)) waves) => '((g2 g3 g4) (g5)))
          ;; Multi-hop diamond DAG lineage `g3 -> g4 -> g5` detected by `graph-query-lineage?` & `graph-query-select`!
          (check (thought-hole-depends-transitively? dag-holes 'g3 'g5) => #t)
          (check (thought-hole-depends-transitively? dag-holes 'g2 'g4) => #f)
          (check (map thought-ast-hole-id (select-thought-culprit-descendants dag-holes 'g3 'solved))
                 => '(g4 g5))
          (check (fx> (string-length (thought-culprit-cone-query-source 'g3)) 20) => #t))

        ;; 5. Bi-directional incremental CST `R0` culprit-only repair preserves BOTH prefix & orthogonal suffix
        ;;    and rejects BOTH bitmask-overlapping AND 2-hop transitive-lineage suffix dependencies!
        (let-values (((doc spanned)
                      (render-thought-graph-ast-document
                        (list (make-thought-ast-hole 'g1 '(root) 1 #f 0 0 'solved  "x_dom")
                              (make-thought-ast-hole 'g2 '(g1)   2 #f 0 0 'solved  "lo_ok")
                              (make-thought-ast-hole 'g3 '(g1)   4 #f 0 0 'culprit "div_zero")
                              (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'solved  "hi_ok"))
                        'g5 '(g2 g3 g4))))
          (let* ((g3-culprit   (list-ref spanned 2))
                 (g4-clean     (list-ref spanned 3))
                 (g4-overlap   (make-thought-ast-hole 'g4 '(g1) 4 #f 0 0 'solved "hi_dirty"))
                 (g4-mid       (make-thought-ast-hole 'g4 '(g3) 8 #f 0 0 'solved "mid_from_g3"))
                 (g5-trans     (make-thought-ast-hole 'g5 '(g4) 16 #f 0 0 'solved "two_hop_from_g3"))
                 (rep-hole     (make-thought-ast-hole 'g3 '(g1) 4 #f 0 0 'solved "x_ne_0"))
                 (plan-ok      (repair-thought-ast-culprit-r0
                                 thought-graph-ast-parser doc g3-culprit rep-hole
                                 (list g4-clean) snap codec ov "thought-cone"
                                 all-holes: spanned))
                 (plan-ovl     (repair-thought-ast-culprit-r0
                                 thought-graph-ast-parser doc g3-culprit rep-hole
                                 (list g4-overlap) snap codec ov "thought-cone"))
                 (plan-trans   (repair-thought-ast-culprit-r0
                                 thought-graph-ast-parser doc g3-culprit rep-hole
                                 (list g5-trans) snap codec ov "thought-cone"
                                 all-holes: (list g3-culprit g4-mid g5-trans))))
            (check (thought-ast-r0-splice-plan-prefix-admitted? plan-ok) => #t)
            (check (thought-ast-r0-splice-plan-suffix-admitted? plan-ok) => #t)
            (check (thought-ast-r0-splice-plan-reject-reason plan-ok) => 'bi-directional-r0-admitted)
            (check (fx> (thought-ast-r0-splice-plan-reused-prefix-tokens plan-ok) 0) => #t)
            (check (fx> (thought-ast-r0-splice-plan-preserved-suffix-tokens plan-ok) 0) => #t)
            ;; Direct bitmask overlap on suffix hole `g4` blocks suffix R0 reuse fail-closed!
            (check (thought-ast-r0-splice-plan-prefix-admitted? plan-ovl) => #t)
            (check (thought-ast-r0-splice-plan-suffix-admitted? plan-ovl) => #f)
            (check (thought-ast-r0-splice-plan-reject-reason plan-ovl) => 'suffix-cone-overlaps-culprit)
            ;; 2-hop transitive DAG dependency `g3 -> g4 -> g5` ALSO blocks suffix R0 reuse fail-closed!
            (check (thought-ast-r0-splice-plan-prefix-admitted? plan-trans) => #t)
            (check (thought-ast-r0-splice-plan-suffix-admitted? plan-trans) => #f)
            (check (thought-ast-r0-splice-plan-reject-reason plan-trans) => 'suffix-cone-overlaps-culprit)))))

    ;; ------------------------------------------------------------------------
    ;; 8. Zero-CST `fold-graph`, `defregion-plan`, Parser Actor & 60-Bit ASCENT CEGAR Closed Loop
    ;; ------------------------------------------------------------------------
    (test-case "Zero-CST fold-graph, defregion-plan, parser actor & 60-bit ASCENT conformal CEGAR closed loop"
      (let* ((reg     (create-grammar-catalog-registry))
             (codec   (%make-exact-char-bpe-codec))
             (snap    (pin-turn-grammar-snapshot 'thought-graph-ast 1 reg))
             (ov      (make-asp-marlin-turn-overlay-iface '() 1 100 1 1 '() '() '()))
             (utf8-doc
               (string-append
                 "thought {\n"
                 "  hole g1 = [root] : solved(\"denom:nonzero:true\");\n"
                 "  hole g2 = [g1] : solved(\"denom:zero:冲突⊥{a};[b]\");\n"
                 "  hole g3 = [g2] : solved(\"mid:derived:二级污染\");\n"
                 "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
                 "  goal g5 = [g1, g4];\n"
                 "}")))
        ;; 1. `defregion-plan` O(1) quote-and-pair-aware scanner skips `{a};[b]` inside UTF-8 string!
        (check (length (scan-thought-clause-regions-fast utf8-doc)) => 5)
        ;; 2. Zero-CST `fold-thought-source->holes` equals `parse-thought-graph->holes` bit-for-bit!
        (let-values (((cst-holes cst-gid cst-gdeps _root) (parse-thought-graph->holes utf8-doc))
                     ((fld-holes fld-gid fld-gdeps _bndl) (fold-thought-source->holes utf8-doc)))
          (check (equal? cst-holes fld-holes) => #t)
          (check cst-gid => fld-gid)
          (check (equal? cst-gdeps fld-gdeps) => #t))
        ;; 3. Supervised `:gerbil-parser/execution/actor` roundtrips multi-byte UTF-8 document!
        (let* ((act (spawn-thought-graph-parser-actor))
               (art (thought-graph-actor-parse act utf8-doc)))
          (stop-thought-graph-parser-actor! act)
          (check (string=? (unparse-thought-graph-artifact art) utf8-doc) => #t))
        ;; 4. Two-wave `ThoughtGraphAST <-> ASCENT` 60-bit Conformal CEGAR closed loop:
        (let* ((spec  (make-ascent-think-spec
                        '()
                        '((within certified_bound))
                        '((nonzero zero))
                        '((denom nonzero true) (bound certified_bound 152KiB))))
               (profs (list (make-thought-hole-risk-profile 'g1 0.99 0.005 80)
                            (make-thought-hole-risk-profile 'g2 0.72 0.030 190)
                            (make-thought-hole-risk-profile 'g3 0.85 0.020 120)
                            (make-thought-hole-risk-profile 'g4 0.98 0.005 90)))
               ;; Unified irreversible floor above `g2.byte-start` blocks rewind fail-closed!
               (out-fl (execute-thought-graph-ascent-cegar-step!
                         utf8-doc spec
                         risk-profiles: profs
                         unified-floor-byte: 500
                         lineage-epoch: 1))
               ;; Wave 1: localizes `g2`, invalidates 2-hop `g3`, preserves orthogonal `(g1 g4)`, bumps epoch 1 -> 2
               (out1   (execute-thought-graph-ascent-cegar-step!
                         utf8-doc spec
                         risk-profiles: profs
                         lineage-epoch: 1)))
          (check (thought-ascent-cegar-outcome-action out-fl) => 'floor-or-irreversible-blocked)
          (check (thought-ascent-cegar-outcome-action out1) => 'cegar-culprit-repaired)
          (check (thought-ascent-cegar-outcome-culprit-id out1) => 'g2)
          (check (thought-ascent-cegar-outcome-invalidated-descendant-ids out1) => '(g3))
          (check (thought-ascent-cegar-outcome-preserved-orthogonal-ids out1) => '(g1 g4))
          (check (thought-ascent-cegar-outcome-new-lineage-epoch out1) => 2)
          ;; Wave 2 on `repaired-source` at epoch 2: `R^LCB = 42 <= 105` -> `'short-circuit-think`!
          (let* ((src2 (thought-ascent-cegar-outcome-repaired-source out1))
                 (ep2  (thought-ascent-cegar-outcome-new-lineage-epoch out1))
                 (out2 (execute-thought-graph-ascent-cegar-step!
                         src2 spec
                         risk-profiles: profs
                         lineage-epoch: ep2)))
            (check (thought-ascent-cegar-outcome-action out2) => 'short-circuit-think)
            (check (<= (ascent-conformal-report-total-risk-milli
                         (thought-ascent-cegar-outcome-conformal-report out2))
                       105) => #t)
            (check (thought-ascent-cegar-outcome-preserved-orthogonal-ids out2) => '(g1 g4))))
        ;; 5. Leaf culprit (zero descendants) also derives full Bi-Directional 6-Guard `R0` splice plan!
        (let* ((ascii-doc
                 (string-append
                   "thought {\n"
                   "  hole g0 = [root] : solved(\"premise:ready:true\");\n"
                   "  hole g1 = [g0] : solved(\"denom:nonzero:true\");\n"
                   "  hole g2 = [g1] : solved(\"denom:zero:bad\");\n"
                   "  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n"
                   "  goal g5 = [g1, g4];\n"
                   "}"))
               (spec  (make-ascent-think-spec
                        '() '((within certified_bound)) '((nonzero zero))
                        '((denom nonzero true) (bound certified_bound 152KiB))))
               (profs (list (make-thought-hole-risk-profile 'g0 0.99 0.005 70)
                            (make-thought-hole-risk-profile 'g1 0.99 0.005 80)
                            (make-thought-hole-risk-profile 'g2 0.72 0.030 190)
                            (make-thought-hole-risk-profile 'g4 0.98 0.005 90)))
               (meta  (list (make-thought-ast-hole 'g0 '(root) 1 #f 0 0 'solved "")
                            (make-thought-ast-hole 'g1 '(g0)   2 #f 0 0 'solved "")
                            (make-thought-ast-hole 'g2 '(g1)   4 #f 0 0 'solved "")
                            (make-thought-ast-hole 'g4 '(g1)   8 #f 0 0 'solved "")))
               (out-r0 (execute-thought-graph-ascent-cegar-step!
                         ascii-doc spec
                         meta-holes: meta
                         risk-profiles: profs
                         pinned-snapshot: snap
                         bpe-codec: codec
                         overlay: ov)))
          (check (thought-ascent-cegar-outcome-action out-r0) => 'cegar-culprit-repaired)
          (let ((plan (thought-ascent-cegar-outcome-r0-splice-plan out-r0)))
            (check (thought-ast-r0-splice-plan? plan) => #t)
            (check (thought-ast-r0-splice-plan-prefix-admitted? plan) => #t)
            (check (thought-ast-r0-splice-plan-suffix-admitted? plan) => #t)))))

    ;; ------------------------------------------------------------------------
    ;; 9. Ternary `WY-Fold`, `think-trap/governor`, `L2->L0` Firewall & Multi-Wave `M-Cone` Actor
    ;; ------------------------------------------------------------------------
    (test-case "Ternary WY-Fold 0-ULP vs Conv1D mutant, think-trap governor, L2->L0 firewall & M-Cone Actor"
      ;; 1. Post-softcap `mu_C^(2)` preserves mass past softcap `gamma=30`, unlike pre-softcap `rb1b`!
      (let ((mu2 (compute-post-softcap-boltzmann-mu2 160 0.40 50.0 30.0)))
        (check (fl> (apply-softcap-with-post-mu2 50.0 mu2 30.0) 30.0) => #t)
        (check (fl< (apply-softcap-with-pre-ln-naive 50.0 160 30.0) 30.0) => #t))
      ;; 2. Ternary `WY-Fold` achieves 0.0 float diff against clean reference; omitting `R_c^conv` (`rb2b`) leaks!
      (let* ((root   (make-thought-ternary-cut-root 6 4 64 1 10))
             (saved  (snapshot-thought-ternary-cut root))
             (clean  (snapshot-thought-ternary-cut root))
             (dirty  (snapshot-thought-ternary-cut root))
             (d-vec  (f32vector 0.9 -0.7 0.5 -0.4 0.8 -0.6))
             (l-vecs (list (f32vector 0.2 0.3 -0.1 0.4 0.1 -0.2)
                           (f32vector -0.1 0.2 0.4 -0.2 0.3 0.1))))
        (do ((t 0 (fx+ t 1))) ((fx>= t 24)) (step-thought-ternary-cut! dirty d-vec))
        (for-each (lambda (v) (step-thought-ternary-cut! clean v)) l-vecs)
        (let* ((wf  (condense-certified-subgoal-wy-fold! saved 24 l-vecs 32 unified-floor-byte: 32))
               (mut (restore-gdn-only-without-conv-mutant saved dirty)))
          (for-each (lambda (v) (step-thought-ternary-cut! mut v)) l-vecs)
          (check (thought-wy-fold-outcome-admitted? wf) => #t)
          (check (thought-wy-fold-outcome-reclaimed-kv-slots wf) => 22)
          (check (fl= (max-f32-abs-diff (thought-ternary-cut-state-gdn-state (thought-wy-fold-outcome-folded-cut wf))
                                        (thought-ternary-cut-state-gdn-state clean)) 0.0) => #t)
          (check (fl> (max-f32-abs-diff (thought-ternary-cut-state-gdn-state mut)
                                        (thought-ternary-cut-state-gdn-state clean)) 1e-4) => #t)))
      ;; 3. Online `think-trap/governor` + `L2 -> L0` 7-Gate Firewall + Multi-Wave `M-Cone` Actor
      (let* ((pol  (make-certified-shortcircuit-think-policy 32 3))
             (sess (make-initial-think-trap-session pol))
             (emmu (make-short-circuit-emmu-instance "test-mcone-l0" 32))
             (spec (make-ascent-think-spec '() '((within certified_bound)) '((nonzero zero))
                     '((denom nonzero true) (bound certified_bound 152KiB))))
             (doc-hi "thought {\n  hole g1 = [root] : solved(\"denom:nonzero:true\");\n  hole g4 = [g1] : solved(\"bound:within:152KiB\");\n  goal g5 = [g1, g4];\n}")
             (bad-p (list (make-thought-hole-risk-profile 'g1 0.65 0.04 200)
                          (make-thought-hole-risk-profile 'g4 0.70 0.04 200)))
             (ok-p  (list (make-thought-hole-risk-profile 'g1 0.99 0.004 70)
                          (make-thought-hole-risk-profile 'g4 0.99 0.004 80))))
        (do ((i 0 (fx+ i 1))) ((fx>= i 32)) (think-trap-session-record-step! sess 'ans-a))
        (check (thought-trap-governed-outcome-action
                 (govern-thought-graph-trap-step! sess doc-hi spec 'ans-a risk-profiles: bad-p))
               => 'blocked-by-ascent-conformal-risk)
        (let ((gov-ok (govern-thought-graph-trap-step! sess doc-hi spec 'ans-a risk-profiles: ok-p)))
          (check (thought-trap-governed-outcome-force-close-think? gov-ok) => #t)
          (check (thought-trap-governed-outcome-close-text gov-ok) => "</think>\n\n")
          (let ((rep (thought-ascent-cegar-outcome-conformal-report (thought-trap-governed-outcome-cegar-outcome gov-ok))))
            (check (thought-l0-graduation-outcome-reason
                     (promote-certified-thought-to-emmu-l0!
                       emmu 0 (make-eva 11 1 1 3 (u64vector 1 2 3 4) 2 #f) values rep 2 1))
                   => 'stale-lineage-epoch-mismatch)
            (check (thought-l0-graduation-outcome-graduated-l0?
                     (promote-certified-thought-to-emmu-l0!
                       emmu 0 (make-eva 11 1 1 3 (u64vector 1 2 3 4) 2 #f) values rep 2 2))
                   => #t)))
        (let ((rows (benchmark-thought-graph-mcone-topologies)))
          (check (length rows) => 4)
          (for-each (lambda (r)
                      (check (fx>= (thought-mcone-bench-row-max-ascend-meff-rows r) 16) => #t)
                      (check (fx> (thought-mcone-bench-row-token-compression-x100 r) 800) => #t)
                      (check (fx> (thought-mcone-bench-row-wave-speedup-x100 r) 200) => #t))
                    rows))))))
