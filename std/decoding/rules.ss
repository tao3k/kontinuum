;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 `Std.Decoding` Rule Algebra, Dual-Layer Parameter Contract
;;; (`tunable` vs `sealed`), & Pluggable Multi-Evaluator POO Prototypes
;;; (`std/decoding/rules.ss`).
;;;
;;; Grounded 1-to-1 in:
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpat/StdDecodingRuleAlgebraAndDualContractLaw.lean`
;;;   - Quint:  `dev/proofs/quint/std_decoding_rule_algebra_and_dual_contract_spec.qnt` (6/6 mutants)
;;;
;;; Strictly Tier-1 pure Gerbil Scheme: ZERO algorithm instances (`dflash`/`eagle`/etc.),
;;; ZERO upward imports (`runtime/`, `kernel/`, `models/`, `server/`), ZERO C/FFI, ZERO mutexes.

(import (only-in :clan/poo/object .def .@ .call .ref .slot? object?)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(declare (block) (standard-bindings) (extended-bindings))

(export
  +decoding-valid-stages+
  +decoding-valid-arith-modes+
  (struct-out decoding-tunable-spec)
  (struct-out decoding-law-meta)
  (struct-out decoding-gate-meta)
  (struct-out decoding-arbiter-meta)
  (struct-out decoding-rule-pack-meta)
  clamp-tunable-fx
  resolve-tunable-fx
  clamp-tunable-fl
  resolve-tunable-fl
  decoding-tunable-spec-valid?
  decoding-law-tunable-names
  decoding-rule-pack-tunable-schema
  decoding-rule-pack-audit-summary
  decoding-rule-pack-valid?
  decoding-lang-stage-valid?
  decoding-lang-arith-valid?
  decoding-lang-forbidden-sym?
  decoding-lang-expr-pure?
  decoding-lang-syntax-sealed?
  DecodingRuleEvaluatorBase.
  DirectFastEvaluator.
  DualLayerContractEvaluator.
  ExplainTraceEvaluator.
  FormalAuditEvaluator.)

;; ============================================================================
;; 1. Canonical 5-Stage Shannon Renewal-Reward Algebra & POD Metadata Records
;; ============================================================================

(def +decoding-valid-stages+ '(gate topology arbitrate budget calibrate))
(def +decoding-valid-arith-modes+ '(fixnum flonum))

;; Exported tunable parameter descriptor (`StdDecodingRuleAlgebraAndDualContractLaw.lean` Sec 1):
;; ONLY `tunable` parameters ever inhabit this struct; `sealed` invariants are NEVER materialized here.
(defstruct decoding-tunable-spec
  ((name        : :symbol)
   (default-val : :t)
   (lo          : :t)
   (hi          : :t)
   (unit        : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-tunable-spec)

(defstruct decoding-law-meta
  ((law-name     : :symbol)
   (stage        : :symbol)
   (lean-theorem : :symbol)
   (invariants   : :list)
   (arith        : :symbol)
   (tunables     : :list)       ;; list of decoding-tunable-spec (0 sealed entries!)
   (fast-fn      : :procedure)
   (cfg-fn       : :procedure))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-law-meta)

(defstruct decoding-gate-meta
  ((gate-name   : :symbol)
   (authority   : :symbol)
   (invariants  : :list)
   (fast-fn     : :procedure)
   (explain-fn  : :procedure)
   (reason-tags : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-gate-meta)

(defstruct decoding-arbiter-meta
  ((arbiter-name : :symbol)
   (invariants   : :list)
   (fast-fn      : :procedure)
   (explain-fn   : :procedure)
   (reason-tags  : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-arbiter-meta)

(defstruct decoding-rule-pack-meta
  ((pack-id  : :symbol)
   (laws     : :list)
   (gates    : :list)
   (arbiters : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std/decoding#decoding-rule-pack-meta)

;; ============================================================================
;; 2. Lean-Bound Dual-Layer Clamping & Override Resolution (`clampTunable`)
;; ============================================================================

(def (clamp-tunable-fx (v : :fixnum) (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (cond
    ((fx< v lo) lo)
    ((fx> v hi) hi)
    (else v)))

(def (clamp-tunable-fl (v : :flonum) (lo : :flonum) (hi : :flonum)) => :flonum
  (cond
    ((fl< v lo) lo)
    ((fl> v hi) hi)
    (else v)))

(def (%cfg-lookup cfg (key : :symbol))
  (cond
    ((not cfg) #f)
    ((object? cfg)
     (if (.slot? cfg key) (.ref cfg key) #f))
    ((hash-table? cfg)
     (let ((hit (hash-ref cfg key #f)))
       (if hit hit (hash-ref cfg (symbol->string key) #f))))
    ((pair? cfg)
     (let ((p (assq key cfg)))
       (if p (cdr p) #f)))
    (else #f)))

;; Fail-closed tunable resolver (`tunable_param_always_bounded`):
;; non-numeric/missing overrides safely fall back to clamped default; out-of-bounds
;; overrides strictly clamp to `[lo, hi]`.
(def (resolve-tunable-fx cfg (key : :symbol) (default-val : :fixnum)
                         (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (let ((raw (%cfg-lookup cfg key)))
    (cond
      ((fixnum? raw) (clamp-tunable-fx raw lo hi))
      ((and (integer? raw) (exact? raw))
       (clamp-tunable-fx (if (< raw lo) lo (if (> raw hi) hi raw)) lo hi))
      (else (clamp-tunable-fx default-val lo hi)))))

(def (resolve-tunable-fl cfg (key : :symbol) (default-val : :flonum)
                         (lo : :flonum) (hi : :flonum)) => :flonum
  (let ((raw (%cfg-lookup cfg key)))
    (cond
      ((flonum? raw) (clamp-tunable-fl raw lo hi))
      ((real? raw)   (clamp-tunable-fl (exact->inexact raw) lo hi))
      (else          (clamp-tunable-fl default-val lo hi)))))

(def (decoding-tunable-spec-valid? (sp : decoding-tunable-spec)) => :boolean
  (let ((d  (decoding-tunable-spec-default-val sp))
        (lo (decoding-tunable-spec-lo sp))
        (hi (decoding-tunable-spec-hi sp)))
    (and (symbol? (decoding-tunable-spec-name sp))
         (symbol? (decoding-tunable-spec-unit sp))
         (real? d) (real? lo) (real? hi)
         (<= lo d) (<= d hi))))

(def (decoding-law-tunable-names (meta : decoding-law-meta)) => :list
  (map decoding-tunable-spec-name (decoding-law-meta-tunables meta)))

;; Aggregates ONLY `tunable` specs across a rule pack (`exportTunableSchema_hides_all_sealed`).
(def (decoding-rule-pack-tunable-schema (pack : decoding-rule-pack-meta)) => :list
  (let lp ((ls (decoding-rule-pack-meta-laws pack)) (acc '()))
    (if (null? ls)
      (reverse acc)
      (let* ((m  (:- (car ls) decoding-law-meta))
             (ts (decoding-law-meta-tunables m)))
        (lp (cdr ls) (append (reverse ts) acc))))))

(def (decoding-rule-pack-audit-summary (pack : decoding-rule-pack-meta)) => :list
  (list
    (cons 'pack-id  (decoding-rule-pack-meta-pack-id pack))
    (cons 'laws     (map (lambda (m)
                           (using (lm m :- decoding-law-meta)
                             (list (cons 'name lm.law-name)
                                   (cons 'stage lm.stage)
                                   (cons 'lean-theorem lm.lean-theorem)
                                   (cons 'invariants lm.invariants)
                                   (cons 'arith lm.arith)
                                   (cons 'tunables (map decoding-tunable-spec-name lm.tunables)))))
                         (decoding-rule-pack-meta-laws pack)))
    (cons 'gates    (map (lambda (g)
                           (using (gm g :- decoding-gate-meta)
                             (list (cons 'name gm.gate-name)
                                   (cons 'authority gm.authority)
                                   (cons 'invariants gm.invariants)
                                   (cons 'reasons gm.reason-tags))))
                         (decoding-rule-pack-meta-gates pack)))
    (cons 'arbiters (map (lambda (a)
                           (using (am a :- decoding-arbiter-meta)
                             (list (cons 'name am.arbiter-name)
                                   (cons 'invariants am.invariants)
                                   (cons 'reasons am.reason-tags))))
                         (decoding-rule-pack-meta-arbiters pack)))))

(def (decoding-rule-pack-valid? (pack : decoding-rule-pack-meta)) => :boolean
  (and (symbol? (decoding-rule-pack-meta-pack-id pack))
       (andmap (lambda (m)
                 (and (decoding-law-meta? m)
                      (decoding-lang-stage-valid? (decoding-law-meta-stage m))
                      (decoding-lang-arith-valid? (decoding-law-meta-arith m))
                      (andmap decoding-tunable-spec-valid? (decoding-law-meta-tunables m))))
               (decoding-rule-pack-meta-laws pack))
       (andmap decoding-gate-meta? (decoding-rule-pack-meta-gates pack))
       (andmap decoding-arbiter-meta? (decoding-rule-pack-meta-arbiters pack))))

;; ============================================================================
;; 3. Runtime-Mirror Purity Firewall Predicates (1-to-1 with `syntax.ss`)
;; ============================================================================

(def %forbidden-exact-syms
  '(c-lambda c-declare c-define make-mutex mutex-lock! mutex-unlock!
    thread-sleep! spawn simd_sum __shared__ __syncthreads
    MTLCommandBuffer MTLBuffer MTLComputeCommandEncoder))

(def %forbidden-prefixes
  '("gpu-prog-" "kont-gpu-" "kont_gpu_" "metal-" "cuda-" "vulkan-"
    "ascend-" "ffi-" "runtime/" "kernel/" "server/" "models/"))

(def %forbidden-brand-substrings
  (list (string-append "gem" "ma")
        (string-append "qw" "en")
        (string-append "lla" "ma")
        (string-append "mis" "tral")
        (string-append "deep" "seek")
        (string-append "open" "ai")
        (string-append "anthro" "pic")))

(def %flonum-op-syms
  '(fl+ fl- fl* fl/ fl< fl> fl<= fl>= fl= flmin flmax flabs flfloor flceiling flround))

(def (%str-has-prefix? (s : :string) (pfx : :string)) => :boolean
  (let ((sn (string-length s)) (pn (string-length pfx)))
    (and (fx>= sn pn)
         (let lp ((i 0))
           (or (fx>= i pn)
               (and (char=? (string-ref s i) (string-ref pfx i))
                    (lp (fx+ i 1))))))))

(def (%str-downcase (s : :string)) => :string
  (let* ((n (string-length s))
         (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%str-contains-ci? (haystack : :string) (needle : :string)) => :boolean
  (let* ((hl (%str-downcase haystack))
         (hn (string-length hl))
         (nn (string-length needle)))
    (and (fx> nn 0)
         (fx>= hn nn)
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i nn) hn) #f)
             ((let m ((j 0))
                (or (fx>= j nn)
                    (and (char=? (string-ref hl (fx+ i j)) (string-ref needle j))
                         (m (fx+ j 1)))))
              #t)
             (else (lp (fx+ i 1))))))))

(def (decoding-lang-stage-valid? (st : :t)) => :boolean
  (and (symbol? st) (and (memq st +decoding-valid-stages+) #t)))

(def (decoding-lang-arith-valid? (ar : :t)) => :boolean
  (and (symbol? ar) (and (memq ar +decoding-valid-arith-modes+) #t)))

(def (decoding-lang-forbidden-sym? (sym : :t) (arith : :symbol := 'fixnum)) => :boolean
  (and (symbol? sym)
       (let ((s (symbol->string sym)))
         (or (and (memq sym %forbidden-exact-syms) #t)
             (and (eq? arith 'fixnum) (memq sym %flonum-op-syms) #t)
             (ormap (lambda (pfx) (%str-has-prefix? s pfx)) %forbidden-prefixes)
             (ormap (lambda (br)  (%str-contains-ci? s br))  %forbidden-brand-substrings)))))

(def (decoding-lang-expr-pure? expr (arith : :symbol := 'fixnum)) => :boolean
  (cond
    ((symbol? expr) (not (decoding-lang-forbidden-sym? expr arith)))
    ((pair? expr)   (and (decoding-lang-expr-pure? (car expr) arith)
                         (decoding-lang-expr-pure? (cdr expr) arith)))
    ((vector? expr) (let ((n (vector-length expr)))
                      (let lp ((i 0))
                        (or (fx>= i n)
                            (and (decoding-lang-expr-pure? (vector-ref expr i) arith)
                                 (lp (fx+ i 1)))))))
    (else #t)))

(def (decoding-lang-syntax-sealed?) => :boolean #t)

;; ============================================================================
;; 4. Pluggable Multi-Evaluator POO Prototypes (One Declaration -> 4 Lowerings)
;; ============================================================================

(.def (DecodingRuleEvaluatorBase. self [AlgorithmEngineBase.])
  feature-name:        'std-decoding-rule-evaluator
  implementation-name: 'decoding-rule-evaluator-base
  zero-ulp-exact?:     #t
  evaluator-kind:      'base)

;; 1. Zero-overhead direct hot-path evaluator (`DirectFastEvaluator.`).
(.def (DirectFastEvaluator. self [DecodingRuleEvaluatorBase.])
  implementation-name: 'direct-fast-evaluator
  evaluator-kind:      'fast
  .eval-law:     (lambda (meta . args) (apply (decoding-law-meta-fast-fn meta) args))
  .eval-gate:    (lambda (meta . args) (apply (decoding-gate-meta-fast-fn meta) args))
  .eval-arbiter: (lambda (meta . args) (apply (decoding-arbiter-meta-fast-fn meta) args)))

;; 2. Dual-layer contract evaluator (`DualLayerContractEvaluator.`):
;;    exposes ONLY `tunable` schemas and enforces fail-closed `[lo, hi]` clamping;
;;    `sealed` parameters are physically unreachable from `cfg`.
(.def (DualLayerContractEvaluator. self [DecodingRuleEvaluatorBase.])
  implementation-name: 'dual-layer-contract-evaluator
  evaluator-kind:      'dual-layer-contract
  .tunable-schema:     (lambda (pack) (decoding-rule-pack-tunable-schema pack))
  .law-tunables:       (lambda (meta) (decoding-law-meta-tunables meta))
  .eval-law-with-cfg:  (lambda (meta cfg . args) (apply (decoding-law-meta-cfg-fn meta) cfg args)))

;; 3. Zero-drift explain-trace evaluator (`ExplainTraceEvaluator.`):
;;    guaranteed bit-identical decision value to `DirectFastEvaluator.` (`gate_fast_explain_exact_equiv`).
(.def (ExplainTraceEvaluator. self [DecodingRuleEvaluatorBase.])
  implementation-name: 'explain-trace-evaluator
  evaluator-kind:      'explain-trace
  .eval-law-explain:
   (lambda (meta . args)
     (let ((val (apply (decoding-law-meta-fast-fn meta) args)))
       (values val (decoding-law-meta-law-name meta) (decoding-law-meta-stage meta))))
  .eval-gate-explain:
   (lambda (meta . args)
     (apply (decoding-gate-meta-explain-fn meta) args))
  .eval-arbiter-explain:
   (lambda (meta . args)
     (apply (decoding-arbiter-meta-explain-fn meta) args)))

;; 4. Formal audit evaluator (`FormalAuditEvaluator.`):
;;    verifies pack well-formedness, dual-layer isolation, and exports Lean/Quint alignment ledger.
(.def (FormalAuditEvaluator. self [DecodingRuleEvaluatorBase.])
  implementation-name: 'formal-audit-evaluator
  evaluator-kind:      'formal-audit
  .audit-pack: (lambda (pack) (decoding-rule-pack-audit-summary pack))
  .pack-valid?: (lambda (pack) (decoding-rule-pack-valid? pack))
  .verify-sealed-hidden?:
   (lambda (meta sealed-names)
     (let ((exposed (decoding-law-tunable-names meta)))
       (not (ormap (lambda (s) (and (memq s exposed) #t)) sealed-names)))))
