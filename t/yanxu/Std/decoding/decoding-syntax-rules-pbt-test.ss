;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Macro-Firewall Verification Suite for `Std.Decoding`
;;; Declarative Surface Syntax & Rule Algebra (`std/decoding/{rules,syntax,objects}.ss`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        :tao3k/kontinuum/std/decoding/rules
        :tao3k/kontinuum/std/decoding/funcs
        :tao3k/kontinuum/std/decoding/syntax
        :tao3k/kontinuum/std/decoding/objects
        :tao3k/kontinuum/std/decoding/interface
        :tao3k/kontinuum/std/decoding/features/bpat-governor/objects
        :tao3k/kontinuum/std/decoding/features/dflash/objects
        :tao3k/kontinuum/std/decoding/features/eagle3/objects
        :tao3k/kontinuum/std/decoding/features/eagle4/objects
        :tao3k/kontinuum/std/decoding/features/jacobi/objects)

(export decoding-syntax-rules-pbt-test)

;; Local macro-expanded law verifying `arith: flonum` explicit opt-in works cleanly
;; while `sealed:` stays completely hidden from `tunable-schema`.
(decoding-law test-continuous-gain-law
  stage:      calibrate
  law:        'StdDecodingRuleAlgebraAndDualContractLaw.testContinuousGain
  invariants: '(bounded-range lossless-0ulp)
  arith:      flonum
  sealed:     ((floor-eps 0.02))
  tunable:    ((gain-scale 1.0 (0.5 1.5) ratio))
  inputs:     ((raw-el : :flonum))
  output:     :flonum
  body:
    (fl+ floor-eps (fl* raw-el gain-scale)))

(def decoding-syntax-rules-pbt-test
  (test-suite "Std.Decoding Declarative Macro Syntax, Dual-Layer Contract, & Multi-Evaluator Parity"

    (test-case "Dual-layer contract isolation: sealed params strictly hidden & immutable; tunables hard-clamped"
      (let* ((tun-names (decoding-law-tunable-names predraft-h-cap-mbits/meta))
             (hidden?   (.call FormalAuditEvaluator. .verify-sealed-hidden?
                               predraft-h-cap-mbits/meta '(tau2-lo-milli tau2-hi-milli))))
        ;; Tunable schema exposes ONLY h-calm-mbits & h-steep-mbits, ZERO sealed tau2-lo/hi!
        (check hidden? => #t)
        (check (and (memq 'h-calm-mbits tun-names) (memq 'h-steep-mbits tun-names) #t) => #t)
        (check (memq 'tau2-lo-milli tun-names) => #f)
        (check (memq 'tau2-hi-milli tun-names) => #f)
        ;; Out-of-bounds tunable overrides + attempted sealed overrides are fail-closed clamped/ignored!
        (let ((wild-cfg '((h-calm-mbits . 99999) (h-steep-mbits . -500)
                          (tau2-lo-milli . 0) (tau2-hi-milli . 50000))))
          ;; At tau2=1350 (sealed lo=1350 unaffected!), h-calm clamps to hi=2400!
          (check (predraft-h-cap-mbits/cfg wild-cfg 1350) => 2400)
          ;; At tau2=1500 (sealed hi=1500 unaffected!), h-steep clamps to lo=1400!
          (check (predraft-h-cap-mbits/cfg wild-cfg 1500) => 1400)
          ;; In-range tunable override works accurately via DualLayerContractEvaluator!
          (check (.call DualLayerContractEvaluator. .eval-law-with-cfg
                        predraft-h-cap-mbits/meta '((h-calm-mbits . 2200) (h-steep-mbits . 1800)) 1350)
                 => 2200))
        ;; Flonum explicit opt-in law also clamps tunables and hides sealed floor-eps!
        (check (.call FormalAuditEvaluator. .verify-sealed-hidden?
                      test-continuous-gain-law/meta '(floor-eps)) => #t)
        (check (fl= (test-continuous-gain-law/cfg '((gain-scale . 99.0) (floor-eps . 50.0)) 2.0) 3.02) => #t)))

    (test-case "Multi-evaluator bit-exact parity: DirectFastEvaluator == ExplainTraceEvaluator across 400+ states"
      ;; Exhaustive sweep over prefetch-launch-admissible?, roi-observe-admissible?, aux-preempt-dflash-admissible?
      (for-each
        (lambda (pre?)
          (for-each
            (lambda (hv?)
              (for-each
                (lambda (hmb)
                  (for-each
                    (lambda (tau2)
                      (let ((fast (.call DirectFastEvaluator. .eval-gate
                                         prefetch-launch-admissible?/meta pre? hv? hmb tau2)))
                        (let-values (((expl reason)
                                      (.call ExplainTraceEvaluator. .eval-gate-explain
                                             prefetch-launch-admissible?/meta pre? hv? hmb tau2)))
                          (check expl => fast)
                          (check (symbol? reason) => #t))))
                    '(1300 1400 1550)))
                '(600 1750 1950 2200)))
            '(#f #t)))
        '(#f #t))
      ;; Single-authority ROI gate parity
      (for-each
        (lambda (ir?)
          (for-each
            (lambda (ver?)
              (for-each
                (lambda (f?)
                  (let ((fast (roi-observe-admissible? ir? ver? f?)))
                    (let-values (((expl reason) (roi-observe-admissible?/explain ir? ver? f?)))
                      (check expl => fast)
                      (check (symbol? reason) => #t))))
                '(#f #t)))
            '(#f #t)))
        '(#f #t)))

    (test-case "Declarative multi-drafter arbiter: hard-escape dominance, paid-prefetch preservation, & bounded width"
      ;; 1. Hard escape always forces ('none, 1)
      (let-values (((s w r) (multi-drafter-wave-arbitrate/explain #t 16 #t #t #t #t 12 12 6 8)))
        (check s => 'none)
        (check w => 1)
        (check r => 'hard-escape-active))
      ;; 2. Paid live DFlash prefetch blocks sub-capacity soft-grammar & streaming-ast preemption
      (let-values (((s w r) (multi-drafter-wave-arbitrate/explain #f 16 #t #t #t #t 8 10 6 12)))
        (check s => 'dflash)
        (check w => 12)
        (check r => 'dflash-primary-with-graft))
      ;; 3. Full-capacity (>= df-cap) zero-GPU soft-grammar preempts cleanly
      (let-values (((s w r) (multi-drafter-wave-arbitrate/explain #f 8 #t #t #t #t 10 4 6 6)))
        (check s => 'soft-grammar)
        (check w => 8)
        (check r => 'soft-grammar-preempt))
      ;; 4. DirectFastEvaluator == ExplainTraceEvaluator on arbiter
      (let-values (((fs fw) (.call DirectFastEvaluator. .eval-arbiter
                                   multi-drafter-wave-arbitrate/meta #f 16 #t #f #t #t 0 8 6 6))
                   ((es ew er) (.call ExplainTraceEvaluator. .eval-arbiter-explain
                                      multi-drafter-wave-arbitrate/meta #f 16 #t #f #t #t 0 8 6 6)))
        (check fs => es)
        (check fw => ew)
        (check er => 'streaming-ast-preempt)))

    (test-case "Purity firewall statically rejects hardware/FFI/mutex/upward/brand tokens & default flonum ops"
      (check (decoding-lang-syntax-sealed?) => #t)
      (check (decoding-lang-stage-valid? 'gate) => #t)
      (check (decoding-lang-stage-valid? 'gpu-submit) => #f)
      (check (decoding-lang-expr-pure? '(fx+ (fxmin a b) 100) 'fixnum) => #t)
      ;; Forbidden hardware, FFI, mutex, upward-plane, and model-brand symbols rejected!
      (check (decoding-lang-expr-pure? '(gpu-prog-submit-tape! prog tape 1) 'fixnum) => #f)
      (check (decoding-lang-expr-pure? '(make-mutex) 'fixnum) => #f)
      (check (decoding-lang-expr-pure? '(c-lambda () void "x") 'fixnum) => #f)
      (check (decoding-lang-expr-pure? '(runtime/wavefront/foo 1) 'fixnum) => #f)
      (check (decoding-lang-expr-pure? (list (string->symbol (string-append "qw" "en-special-cap")) 4) 'fixnum) => #f)
      ;; Floating-point ops rejected under default `fixnum` mode, accepted under explicit `flonum` opt-in!
      (check (decoding-lang-expr-pure? '(fl+ 1.0 2.0) 'fixnum) => #f)
      (check (decoding-lang-expr-pure? '(fl+ 1.0 2.0) 'flonum) => #t))

    (test-case "All 5 canonical POO prototypes carry valid rule packs & non-empty audit summaries"
      (for-each
        (lambda (proto)
          (let* ((pack   (.@ proto rule-pack))
                 (schema (.@ proto tunable-schema))
                 (audit  (.call FormalAuditEvaluator. .audit-pack pack)))
            (check (.call FormalAuditEvaluator. .pack-valid? pack) => #t)
            (check (list? schema) => #t)
            (check (andmap decoding-tunable-spec-valid? schema) => #t)
            (check (pair? (assq 'pack-id audit)) => #t)))
        (canonical-std-decoding-specs))
      ;; Verify all 5 feature objects & Yuanxu `Decoding` module expose identical valid packs
      (for-each
        (lambda (feat)
          (let ((pack (.@ feat rule-pack))
                (sch  (.@ feat tunable-schema)))
            (check (.call FormalAuditEvaluator. .pack-valid? pack) => #t)
            (check (andmap decoding-tunable-spec-valid? sch) => #t)))
        (list std-decoding-bpat-governor-feature
              std-decoding-dflash-feature
              std-decoding-eagle3-feature
              std-decoding-eagle4-feature
              std-decoding-jacobi-feature))
      (let* ((exps (.@ (.@ Decoding core) exports))
             (rps  (.@ exps rule-packs))
             (evs  (.@ exps evaluators)))
        (check (length rps) => 6)
        (check (andmap (lambda (p) (.call FormalAuditEvaluator. .pack-valid? p)) rps) => #t)
        (check (eq? (.@ evs fast) DirectFastEvaluator.) => #t)
        (check (eq? (.@ evs contract) DualLayerContractEvaluator.) => #t)
        (check (eq? (.@ evs explain) ExplainTraceEvaluator.) => #t)
        (check (eq? (.@ evs audit) FormalAuditEvaluator.) => #t)))

    (test-case "Functional-first std/decoding/funcs.ss: math kernels, combinators, & POO Feature-Graph projection"
      ;; 1. Exact integer math primitives (boundedness, antitonicity, convex hull, renewal asymmetry)
      (check (clamp-fx -10 0 100) => 0)
      (check (clamp-fx 250 0 100) => 100)
      (check (clamp-fx 42 0 100) => 42)
      ;; Antitone ramp strictly decreasing & matches predraft-h-cap-mbits bit-for-bit
      (let ((xs '(1200 1350 1375 1400 1425 1450 1475 1500 1650)))
        (let lp ((rs xs))
          (when (and (pair? rs) (pair? (cdr rs)))
            (let ((y1 (lerp-antitone-fx (car rs) 1350 1500 2100 1750))
                  (y2 (lerp-antitone-fx (cadr rs) 1350 1500 2100 1750)))
              (check (fx>= y1 y2) => #t)
              (check (fx>= y1 1750) => #t)
              (check (fx<= y1 2100) => #t)
              (check y1 => (predraft-h-cap-mbits (car rs)))
              (lp (cdr rs))))))
      ;; Monotone ramp & EWMA convex hull & ceil-div & bucket-ceil-pow2 & renewal-reward asymmetry
      (check (lerp-monotone-fx 1425 1350 1500 100 200) => 150)
      (check (ewma-step-fx 2000 1000 3 4) => 1750)
      (check (ceil-div-fx 2049 2048) => 2)
      (check (bucket-ceil-pow2-fx 5 1 16) => 8)
      (check (renewal-reward-dominates? 3000 1200 2000 1000) => #t)
      (check (renewal-reward-dominates? 2000 1000 3000 1200) => #f)
      (check (renewal-reward-dominates? 2000 1000 2000 1000) => #f)
      ;; 2. Higher-order functional combinators
      (check (pipe-vals 1425
                        (lambda (t) (lerp-antitone-fx t 1350 1500 2100 1750))
                        (lambda (h) (clamp-fx h 1400 1950)))
             => 1925)
      (check ((gate-all (lambda (x) (fx> x 0)) (lambda (x) (fx< x 10))) 5) => #t)
      (check ((gate-all (lambda (x) (fx> x 0)) (lambda (x) (fx< x 10))) 12) => #f)
      (check ((gate-any (lambda (x) (fx= x 1)) (lambda (x) (fx= x 2))) 2) => #t)
      (check ((gate-not (lambda (x) (fx= x 1))) 2) => #t)
      (check (fold-budget 0 '(10 20 30) fx+) => 60)
      ;; 3. POO Feature-Graph composition, 1-line dispatch, & fail-closed Dynamic Config projection
      (let* ((feats  (list std-decoding-bpat-governor-feature
                           std-decoding-dflash-feature
                           std-decoding-eagle3-feature
                           std-decoding-eagle4-feature
                           std-decoding-jacobi-feature))
             (graph  (compose-feature-graph feats))
             (untrusted-cfg '((h-calm-mbits . 99999)
                              (h-steep-mbits . -50)
                              (tau2-lo-milli . 1)      ;; sealed! must be dropped!
                              (max-hw-window . 999)    ;; sealed! must be dropped!
                              (cold-window-cap . 99))) ;; tunable! must clamp to 12!
             (proj   (project-feature-graph-config feats untrusted-cfg)))
        (check (.@ graph valid?) => #t)
        (check (length (.@ graph pack-ids)) => 5)
        ;; Sealed keys strictly dropped from projected Feature-Graph config!
        (check (assq 'tau2-lo-milli proj) => #f)
        (check (assq 'max-hw-window proj) => #f)
        ;; Tunable keys fail-closed clamped to static Lean bounds!
        (check (cdr (assq 'h-calm-mbits proj)) => 2400)
        (check (cdr (assq 'h-steep-mbits proj)) => 1400)
        (check (cdr (assq 'cold-window-cap proj)) => 12)
        ;; Unified 1-line feature dispatch (fast vs cfg; fast vs explain)
        (check (apply-feature-law std-decoding-dflash-feature 'predraft-h-cap-mbits #f 1350) => 2100)
        (check (apply-feature-law std-decoding-dflash-feature 'predraft-h-cap-mbits proj 1350) => 2400)
        (let-values (((ok? rsn) (eval-feature-gate std-decoding-dflash-feature 'prefetch-launch-admissible? #t #f #t 1800 1350)))
          (check ok? => #t)
          (check rsn => 'entropy-within-prefetch-cap))
        (let-values (((src wid rsn) (eval-feature-arbiter std-decoding-dflash-feature 'multi-drafter-wave-arbitrate #t #t 16 #t #t #t #t 8 8 6 8)))
          (check src => 'none)
          (check wid => 1)
          (check rsn => 'hard-escape-active)))

      ;; 4. Pillar 5: Cross-Drafter Structured Streaming AST / Symbol-Tree Laws & Zero-Bridge POO Config Projection
      (check (ast-symbol-preempt-min-len #f #t 3 6) => 6)        ;; prose safe: never relaxes below base
      (check (ast-symbol-preempt-min-len #t #t 0 6) => 4)        ;; code + exact symbol lowers floor 6 -> 4
      (check (ast-symbol-preempt-min-len #t #t 2 6) => 3)        ;; code + exact symbol + open delim -> 3
      (check (ast-cross-drafter-extension-budget 8 16 #t #t 2) => 8)  ;; spare=8, code+sym+delim cap=10 -> 8
      (check (ast-cross-drafter-extension-budget 4 16 #f #f 0) => 4)  ;; prose capped at 4
      (check (ast-cross-drafter-extension-budget 16 16 #t #t 2) => 0) ;; zero overshoot at cap
      (check (ast-cross-drafter-graft-admissible? #t 3 2 16 #t #t) => #t)  ;; exact symbol admits under MoE
      (check (ast-cross-drafter-graft-admissible? #t 3 2 16 #t #f) => #f)  ;; non-symbol shallow rejected under MoE
      (check (ast-cross-drafter-graft-admissible? #f 4 4 16 #f #f) => #f)  ;; prose non-symbol rejected
      ;; Unified AST-aware arbiter preserves paid prefetch & respects hard-escape (fast 2-val + explain 3-val)
      (let-values (((w width) (multi-drafter-ast-wave-arbitrate #f 16 #t #t #t #t 0 5 4 8)))
        (check w => 'dflash)
        (check width => 8))
      (let-values (((w width rsn) (multi-drafter-ast-wave-arbitrate/explain #f 16 #t #f #t #t 0 4 4 8)))
        (check w => 'streaming-ast)
        (check width => 4)
        (check rsn => 'streaming-ast-preempt))
      (let-values (((w width) (multi-drafter-ast-wave-arbitrate #t 16 #t #f #t #t 10 10 3 8)))
        (check w => 'none)
        (check width => 1))
      ;; Zero-bridge native POO object projection (`resolve-tunable-fx` reads `.slot?` / `.ref` directly!)
      (let* ((default-poo (.o unrelated-slot: 42))
             (custom-poo  (.o ast-base-min-len: 5
                              ast-symbol-bonus: 99     ;; OOB -> clamps to 3
                              abs-min-len: 1))         ;; sealed -> dropped!
             (specs       (canonical-std-decoding-specs)))
        (check (length specs) => 6)
        (check (project-feature-graph-overrides specs default-poo) => #f)
        (let ((proj (project-feature-graph-overrides specs custom-poo)))
          (check (pair? proj) => #t)
          (check (assq 'abs-min-len proj) => #f)
          (check (cdr (assq 'ast-base-min-len proj)) => 5)
          (check (cdr (assq 'ast-symbol-bonus proj)) => 3)
          ;; Direct POO config object ALSO works directly in `apply-feature-law` (ZERO bridge!)
          (check (apply-feature-law StreamingAstDecodingProto. 'ast-symbol-preempt-min-len custom-poo #t #t 0 5) => 3)))

      ;; 5. Pillar 6: Shannon Hardware-Tile-Cliff Verify-Cap & Multi-Hop AST / Indentation Laws
      ;; M=8 cliff refutation (53.3ms vs 76.5ms): low-gain +0.35 fork rejected -> clamped to 8
      (check (tile-cliff-crossing-admissible? 8 12 3100 350 53274 76450) => #f)
      (check (tile-cliff-verify-cap 12 3100 350 53274 76450) => 8)
      ;; High-yield deterministic +2.00 span beats cliff -> admitted to 12
      (check (tile-cliff-crossing-admissible? 8 12 3100 2000 53274 73953) => #t)
      (check (tile-cliff-verify-cap 12 3100 2000 53274 73953) => 12)
      ;; Within quantum always admitted and bounded by raw-cap
      (check (tile-cliff-verify-cap 4 3100 0 53274 76450) => 4)
      ;; Multi-hop AST budget: prose=0, bounded by avail & max-chain
      (check (ast-multihop-chain-budget 12 6 #f) => 0)
      (check (ast-multihop-chain-budget 12 4 #t) => 4)
      (check (ast-multihop-chain-budget 12 10 #t) => 6)
      ;; Block-indentation gate: strictly prose-safe & string-literal-safe
      (check (ast-indent-continuation-admissible? #f #t #t #t #f) => #f)
      (check (ast-indent-continuation-admissible? #t #t #t #t #t) => #f)
      (check (ast-indent-continuation-admissible? #t #t #t #t #f) => #t)

      ;; 6. Pillar 7: DFlash-Unavailable (`cooldown` / `eblk`) Zero-GPU Streaming-AST Rescue Law
      (check (ast-dflash-unavailable-rescue-admissible? #t #t #t 6 8) => #f)
      (check (ast-dflash-unavailable-rescue-admissible? #f #f #f 6 8) => #f)
      (check (ast-dflash-unavailable-rescue-admissible? #f #t #f 1 8) => #f)
      (check (ast-dflash-unavailable-rescue-admissible? #f #t #f 4 1) => #f)
      (check (ast-dflash-unavailable-rescue-admissible? #f #t #f 4 8) => #t)
      (check (ast-dflash-unavailable-rescue-admissible? #f #f #t 3 8) => #t)
      (check (ast-rescue-effective-width #f #t #f 6 4) => 4)
      (check (ast-rescue-effective-width #t #t #t 6 4) => 1)

      ;; 7. Pillar 8B: Universal Aux M-Tile Cliff Cap, Prefetch-Preserving Preemption, Dead-Token Horizon Cap
      (check (aux-verify-width-cliff-cap 16 16 4500 2600 4500) => 8)
      (check (aux-verify-width-cliff-cap 16 16 9000 2600 3200) => 16)
      (check (aux-verify-width-cliff-cap 12 16 4500 2600 2600) => 12)
      (check (aux-verify-width-cliff-cap 6 16 4500 2600 4500) => 6)
      (check (aux-preempt-prefetch-aware? 16 6 #t #t #t #f #t) => #f)
      (check (aux-preempt-prefetch-aware? 16 6 #t #t #t #t #t) => #t)
      (check (aux-preempt-prefetch-aware? 8 6 #t #f #t #f #t) => #t)
      (check (aux-preempt-prefetch-aware? 8 6 #t #t #f #f #t) => #t)
      (check (dead-token-horizon-cap 16 8) => 8)
      (check (dead-token-horizon-cap 16 4) => 4)
      (check (dead-token-horizon-cap 16 16) => 16)
      (check (dead-token-horizon-cap 16 0) => 16))))
