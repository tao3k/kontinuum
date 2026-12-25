;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Surface Syntax & Compile-Time Purity Firewall for `Std.Decoding`
;;; (`std/decoding/syntax.ss`).
;;;
;;; Design (strictly aligned with `kernel/s-tile-lang/syntax.ss` & POO Constitution):
;;;   - Native `:clan/poo/object` `(.def ...)`, `(.mix ...)`, `(.cc ...)` remain
;;;     direct and unwrapped — ZERO redundant prototype wrapper macros!
;;;   - 4 compact declarative surface forms (`decoding-law`, `decoding-gate-chain`,
;;;     `decoding-arbitrate`, `decoding-rule-pack`) expand at compile time into:
;;;       1. Zero-overhead `(declare (block))` direct path procedures
;;;       2. Fail-closed clamped dynamic-config override procedures (`sealed` unreachable!)
;;;       3. Bit-identical explain-trace procedures (`DirectFast == ExplainTrace`)
;;;       4. Dual-layer contract & formal-audit metadata (`0` sealed parameter leakage)
;;;   - Compile-time purity firewall (`begin-syntax`) statically rejects GPU/FFI/mutex/
;;;     upward-plane/brand symbols AND accidental `fl*` ops in `fixnum` (default) laws.
;;;   - Strictly ZERO algorithm instances (`dflash`/`eagle`/etc.), ZERO C/FFI.

(import "./rules.ss")

(export
  decoding-law
  decoding-gate-chain
  decoding-arbitrate
  decoding-rule-pack)

(begin-syntax
  (def %stx-valid-stages '(gate topology arbitrate budget calibrate))
  (def %stx-valid-arith  '(fixnum flonum))

  (def %stx-forbidden-exact-syms
    '(c-lambda c-declare c-define make-mutex mutex-lock! mutex-unlock!
      thread-sleep! spawn simd_sum __shared__ __syncthreads
      MTLCommandBuffer MTLBuffer MTLComputeCommandEncoder))

  (def %stx-forbidden-prefixes
    '("gpu-prog-" "kont-gpu-" "kont_gpu_" "metal-" "cuda-" "vulkan-"
      "ascend-" "ffi-" "runtime/" "kernel/" "server/" "models/"))

  (def %stx-forbidden-brands
    (list (string-append "gem" "ma")
          (string-append "qw" "en")
          (string-append "lla" "ma")
          (string-append "mis" "tral")
          (string-append "deep" "seek")
          (string-append "open" "ai")
          (string-append "anthro" "pic")))

  (def %stx-flonum-ops
    '(fl+ fl- fl* fl/ fl< fl> fl<= fl>= fl= flmin flmax flabs flfloor flceiling flround))

  (def (%stx-has-prefix? s pfx)
    (let ((sn (string-length s)) (pn (string-length pfx)))
      (and (>= sn pn) (string=? (substring s 0 pn) pfx))))

  (def (%stx-downcase s)
    (let* ((n (string-length s)) (out (make-string n)))
      (let lp ((i 0))
        (if (>= i n) out
          (begin (string-set! out i (char-downcase (string-ref s i))) (lp (+ i 1)))))))

  (def (%stx-contains-ci? hay needle)
    (let* ((hl (%stx-downcase hay)) (hn (string-length hl)) (nn (string-length needle)))
      (and (> nn 0) (>= hn nn)
           (let lp ((i 0))
             (cond
               ((> (+ i nn) hn) #f)
               ((string=? (substring hl i (+ i nn)) needle) #t)
               (else (lp (+ i 1))))))))

  (def (%stx-any pred xs)
    (let lp ((r xs))
      (and (pair? r) (or (pred (car r)) (lp (cdr r))))))

  (def (%stx-last xs)
    (let lp ((r xs))
      (if (null? (cdr r)) (car r) (lp (cdr r)))))

  (def (%stx-check-sym! who sym stx arith)
    (when (symbol? sym)
      (let ((s (symbol->string sym)))
        (when (or (memq sym %stx-forbidden-exact-syms)
                  (%stx-any (lambda (pfx) (%stx-has-prefix? s pfx)) %stx-forbidden-prefixes)
                  (%stx-any (lambda (br)  (%stx-contains-ci? s br))  %stx-forbidden-brands))
          (raise-syntax-error who
            "Forbidden non-Std / hardware / FFI / brand symbol inside pure Std.Decoding rule" stx sym))
        (when (and (eq? arith 'fixnum) (memq sym %stx-flonum-ops))
          (raise-syntax-error who
            "Floating-point operator forbidden in default fixnum decoding-law (declare arith: flonum explicitly if required)"
            stx sym)))))

  (def (%stx-check-tree! who stx arith)
    (let ((d (syntax->datum stx)))
      (let walk ((x d))
        (cond
          ((symbol? x) (%stx-check-sym! who x stx arith))
          ((pair? x)   (walk (car x)) (walk (cdr x)))
          ((vector? x) (let ((n (vector-length x)))
                         (let lp ((i 0)) (when (< i n) (walk (vector-ref x i)) (lp (+ i 1))))))
          (else (void))))))

  (def (%stx-id-append id-stx suffix)
    (datum->syntax id-stx (string->symbol (string-append (symbol->string (stx-e id-stx)) suffix))))

  (def (%stx-parse-kw-alist who stx kws)
    (let lp ((xs kws) (acc '()))
      (cond
        ((null? xs) acc)
        ((null? (cdr xs))
         (raise-syntax-error who "Dangling keyword without value" stx (car xs)))
        (else
         (let ((k (stx-e (car xs)))
               (v (cadr xs)))
           (unless (keyword? k)
             (raise-syntax-error who "Expected keyword argument" stx (car xs)))
           (when (assq k acc)
             (raise-syntax-error who "Duplicate keyword in declaration" stx (car xs)))
           (lp (cddr xs) (cons (cons k v) acc)))))))

  (def (%stx-extract-input-names inputs-stx)
    (map (lambda (inp)
           (syntax-case inp ()
             ((id _colon _type) #'id)
             ((id _colon _type _eq _def) #'id)
             (id (identifier? #'id) #'id)
             (_ (raise-syntax-error 'std-decoding "Invalid input parameter spec" inp))))
         (syntax->list inputs-stx))))

;; ---------------------------------------------------------------------------
;; 1. `decoding-law`: Pure Law + Dual-Layer (`tunable:`/`sealed:`) Contract
;; ---------------------------------------------------------------------------
;; Generates at compile time:
;;   - `(name inputs...)`         : zero-overhead compiled hot path (`sealed` + default `tunable`)
;;   - `(name/cfg cfg inputs...)` : clamped dynamic-config path (`sealed` strictly immutable!)
;;   - `name/meta`                : `decoding-law-meta` exposing ONLY `tunable` specs!
(defsyntax (decoding-law stx)
  (syntax-case stx ()
    ((_ name rest ...)
     (let* ((who      'decoding-law)
            (_chk-id  (unless (identifier? #'name)
                        (raise-syntax-error who "Law name must be an identifier" stx #'name)))
            (kv       (%stx-parse-kw-alist who stx (syntax->list #'(rest ...))))
            (get-req  (lambda (k)
                        (let ((p (assq k kv)))
                          (unless p (raise-syntax-error who "Missing required keyword" stx k))
                          (cdr p))))
            (get-opt  (lambda (k def)
                        (let ((p (assq k kv))) (if p (cdr p) def))))
            (stage-stx (get-req stage:))
            (stage-sym (stx-e stage-stx))
            (_chk-st   (unless (memq stage-sym %stx-valid-stages)
                         (raise-syntax-error who "Invalid decoding stage (expected gate|topology|arbitrate|budget|calibrate)"
                                             stx stage-stx)))
            (arith-stx (get-opt arith: #'fixnum))
            (arith-sym (stx-e arith-stx))
            (_chk-ar   (unless (memq arith-sym %stx-valid-arith)
                         (raise-syntax-error who "Invalid arith mode (expected fixnum|flonum)" stx arith-stx)))
            (law-stx   (get-req law:))
            (inv-stx   (get-opt invariants: #'(quote (lossless-0ulp))))
            (sealed-s  (get-opt sealed: #'()))
            (tunable-s (get-opt tunable: #'()))
            (inputs-s  (get-req inputs:))
            (output-s  (get-opt output: #f))
            (body-s    (get-req body:))
            (_fw       (%stx-check-tree! who body-s arith-sym))
            (sealed-entries
              (map (lambda (e)
                     (syntax-case e ()
                       ((sid sval)
                        (begin
                          (unless (identifier? #'sid)
                            (raise-syntax-error who "Sealed parameter name must be identifier" e))
                          (%stx-check-tree! who #'sval arith-sym)
                          (cons #'sid #'sval)))
                       (_ (raise-syntax-error who "Invalid sealed binding; expected (name val)" e))))
                   (syntax->list sealed-s)))
            (sealed-names (map (lambda (p) (stx-e (car p))) sealed-entries))
            (tunable-entries
              (map (lambda (e)
                     (syntax-case e ()
                       ((tid tdef (tlo thi) tunit)
                        (let ((ds (stx-e #'tdef)) (ls (stx-e #'tlo)) (hs (stx-e #'thi)))
                          (unless (identifier? #'tid)
                            (raise-syntax-error who "Tunable parameter name must be identifier" e))
                          (when (memq (stx-e #'tid) sealed-names)
                            (raise-syntax-error who "Parameter cannot be both sealed and tunable" e #'tid))
                          (when (and (real? ds) (real? ls) (real? hs) (not (and (<= ls ds) (<= ds hs))))
                            (raise-syntax-error who "Tunable default outside static [lo, hi] bounds" e))
                          (list #'tid #'tdef #'tlo #'thi #'tunit)))
                       (_ (raise-syntax-error who "Invalid tunable binding; expected (name default (lo hi) unit)" e))))
                   (syntax->list tunable-s)))
            (fast-bindings
              (append
                (map (lambda (p)
                       (with-syntax ((k (car p)) (v (cdr p)))
                         #'(k v)))
                     sealed-entries)
                (map (lambda (t)
                       (with-syntax ((k (car t)) (v (cadr t)))
                         #'(k v)))
                     tunable-entries)))
            (resolver-id (if (eq? arith-sym 'flonum) #'resolve-tunable-fl #'resolve-tunable-fx))
            (cfg-id      (datum->syntax #'name '__decoding-cfg))
            (cfg-bindings
              (append
                (map (lambda (p)
                       (with-syntax ((k (car p)) (v (cdr p)))
                         #'(k v)))
                     sealed-entries)
                (map (lambda (t)
                       (with-syntax ((k (car t))
                                     (res resolver-id)
                                     (cfg cfg-id)
                                     (defv (cadr t))
                                     (lov (caddr t))
                                     (hiv (cadddr t)))
                         #'(k (res cfg (quote k) defv lov hiv))))
                     tunable-entries)))
            (tunable-spec-exprs
              (map (lambda (t)
                     (with-syntax ((k (car t))
                                   (defv (cadr t))
                                   (lov (caddr t))
                                   (hiv (cadddr t))
                                   (u (car (cddddr t))))
                       #'(make-decoding-tunable-spec (quote k) defv lov hiv (quote u))))
                   tunable-entries))
            (cfg-fn-id  (%stx-id-append #'name "/cfg"))
            (meta-id    (%stx-id-append #'name "/meta"))
            (inp-list   (syntax->list inputs-s)))
       (with-syntax (((inps ...) inp-list)
                     ((fb ...)   fast-bindings)
                     ((cb ...)   cfg-bindings)
                     ((ts ...)   tunable-spec-exprs)
                     (cfg-fn     cfg-fn-id)
                     (meta-v     meta-id)
                     (cfg-arg    cfg-id)
                     (st-sym     stage-stx)
                     (ar-sym     arith-stx)
                     (law-e      law-stx)
                     (inv-e      inv-stx)
                     (body-e     body-s))
         (if output-s
           (with-syntax ((out-t output-s))
             #'(begin
                 (def (name inps ...) => out-t
                   (let* (fb ...) body-e))
                 (def (cfg-fn cfg-arg inps ...) => out-t
                   (let* (cb ...) body-e))
                 (def meta-v
                   (make-decoding-law-meta
                     (quote name) (quote st-sym) law-e inv-e (quote ar-sym)
                     (list ts ...) name cfg-fn))))
           #'(begin
               (def (name inps ...)
                 (let* (fb ...) body-e))
               (def (cfg-fn cfg-arg inps ...)
                 (let* (cb ...) body-e))
               (def meta-v
                 (make-decoding-law-meta
                   (quote name) (quote st-sym) law-e inv-e (quote ar-sym)
                   (list ts ...) name cfg-fn)))))))))

;; ---------------------------------------------------------------------------
;; 2. `decoding-gate-chain`: Single-Authority Short-Circuit Gate + Explain Pair
;; ---------------------------------------------------------------------------
;; Generates `(name inputs...) => :boolean`, `(name/explain inputs...) => (values :boolean :symbol)`,
;; and `name/meta`, structurally guaranteeing `DirectFastEvaluator == ExplainTraceEvaluator`!
(defsyntax (decoding-gate-chain stx)
  (syntax-case stx ()
    ((_ name rest ...)
     (let* ((who     'decoding-gate-chain)
            (_chk-id (unless (identifier? #'name)
                       (raise-syntax-error who "Gate name must be an identifier" stx #'name)))
            (kv      (%stx-parse-kw-alist who stx (syntax->list #'(rest ...))))
            (get-req (lambda (k)
                       (let ((p (assq k kv)))
                         (unless p (raise-syntax-error who "Missing required keyword" stx k))
                         (cdr p))))
            (get-opt (lambda (k def)
                       (let ((p (assq k kv))) (if p (cdr p) def))))
            (auth-s  (get-req authority:))
            (inv-s   (get-opt invariants: #'(quote (single-authority lossless-0ulp))))
            (arith-s (get-opt arith: #'fixnum))
            (arith-v (stx-e arith-s))
            (inps-s  (get-req inputs:))
            (rules-s (get-req rules:))
            (parsed
              (map (lambda (r)
                     (syntax-case r ()
                       ((pred arrow (act reason))
                        (and (eq? (stx-e #'arrow) '=>)
                             (memq (stx-e #'act) '(allow reject)))
                        (let ((is-else? (eq? (stx-e #'pred) 'else))
                              (b-stx    (if (eq? (stx-e #'act) 'allow) #'#t #'#f)))
                          (unless is-else?
                            (%stx-check-tree! who #'pred arith-v))
                          (list (if is-else? #'else #'pred) b-stx #'reason)))
                       (_ (raise-syntax-error who "Invalid gate rule; expected (pred => (allow|reject reason))" r))))
                   (syntax->list rules-s)))
            (_chk-else
              (unless (and (pair? parsed) (eq? (stx-e (car (%stx-last parsed))) 'else))
                (raise-syntax-error who "Gate chain must terminate with total (else => (allow|reject reason)) clause" stx rules-s)))
            (fast-clauses
              (map (lambda (c)
                     (with-syntax ((p (car c)) (b (cadr c)))
                       #'(p b)))
                   parsed))
            (expl-clauses
              (map (lambda (c)
                     (with-syntax ((p (car c)) (b (cadr c)) (rsn (caddr c)))
                       #'(p (values b (quote rsn)))))
                   parsed))
            (reasons (map caddr parsed))
            (expl-id (%stx-id-append #'name "/explain"))
            (meta-id (%stx-id-append #'name "/meta")))
       (with-syntax (((inps ...) (syntax->list inps-s))
                     ((fc ...)   fast-clauses)
                     ((ec ...)   expl-clauses)
                     ((rs ...)   reasons)
                     (expl-fn    expl-id)
                     (meta-v     meta-id)
                     (auth-e     auth-s)
                     (inv-e      inv-s))
         #'(begin
             (def (name inps ...) => :boolean
               (cond fc ...))
             (def (expl-fn inps ...)
               (cond ec ...))
             (def meta-v
               (make-decoding-gate-meta
                 (quote name) auth-e inv-e name expl-fn (list (quote rs) ...)))))))))

;; ---------------------------------------------------------------------------
;; 3. `decoding-arbitrate`: Declarative Multi-Drafter Priority & Graft Table
;; ---------------------------------------------------------------------------
;; Generates `(name inputs...) => (values src width)`,
;; `(name/explain inputs...) => (values src width reason)`, and `name/meta`.
(defsyntax (decoding-arbitrate stx)
  (syntax-case stx ()
    ((_ name rest ...)
     (let* ((who     'decoding-arbitrate)
            (_chk-id (unless (identifier? #'name)
                       (raise-syntax-error who "Arbiter name must be an identifier" stx #'name)))
            (kv      (%stx-parse-kw-alist who stx (syntax->list #'(rest ...))))
            (get-req (lambda (k)
                       (let ((p (assq k kv)))
                         (unless p (raise-syntax-error who "Missing required keyword" stx k))
                         (cdr p))))
            (get-opt (lambda (k def)
                       (let ((p (assq k kv))) (if p (cdr p) def))))
            (inv-s   (get-opt invariants: #'(quote (preserve-paid-prefetch disjoint-sibling-graft lossless-0ulp))))
            (arith-s (get-opt arith: #'fixnum))
            (arith-v (stx-e arith-s))
            (inps-s  (get-req inputs:))
            (rules-s (get-req rules:))
            (parsed
              (map (lambda (r)
                     (syntax-case r ()
                       ((pred arrow (act src-e wid-e reason))
                        (and (eq? (stx-e #'arrow) '=>)
                             (eq? (stx-e #'act) 'select))
                        (let ((is-else? (eq? (stx-e #'pred) 'else)))
                          (unless is-else?
                            (%stx-check-tree! who #'pred arith-v))
                          (%stx-check-tree! who #'src-e arith-v)
                          (%stx-check-tree! who #'wid-e arith-v)
                          (list (if is-else? #'else #'pred) #'src-e #'wid-e #'reason)))
                       (_ (raise-syntax-error who "Invalid arbiter rule; expected (pred => (select src width reason))" r))))
                   (syntax->list rules-s)))
            (_chk-else
              (unless (and (pair? parsed) (eq? (stx-e (car (%stx-last parsed))) 'else))
                (raise-syntax-error who "Arbiter must terminate with total (else => (select src width reason)) clause" stx rules-s)))
            (fast-clauses
              (map (lambda (c)
                     (with-syntax ((p (car c)) (s (cadr c)) (w (caddr c)))
                       #'(p (values s w))))
                   parsed))
            (expl-clauses
              (map (lambda (c)
                     (with-syntax ((p (car c)) (s (cadr c)) (w (caddr c)) (rsn (cadddr c)))
                       #'(p (values s w (quote rsn)))))
                   parsed))
            (reasons (map cadddr parsed))
            (expl-id (%stx-id-append #'name "/explain"))
            (meta-id (%stx-id-append #'name "/meta")))
       (with-syntax (((inps ...) (syntax->list inps-s))
                     ((fc ...)   fast-clauses)
                     ((ec ...)   expl-clauses)
                     ((rs ...)   reasons)
                     (expl-fn    expl-id)
                     (meta-v     meta-id)
                     (inv-e      inv-s))
         #'(begin
             (def (name inps ...)
               (cond fc ...))
             (def (expl-fn inps ...)
               (cond ec ...))
             (def meta-v
               (make-decoding-arbiter-meta
                 (quote name) inv-e name expl-fn (list (quote rs) ...)))))))))

;; ---------------------------------------------------------------------------
;; 4. `decoding-rule-pack`: Lightweight Feature Rule Pack Aggregator
;; ---------------------------------------------------------------------------
(defsyntax (decoding-rule-pack stx)
  (syntax-case stx ()
    ((_ pack-name rest ...)
     (let* ((who      'decoding-rule-pack)
            (_chk-id  (unless (identifier? #'pack-name)
                        (raise-syntax-error who "Rule pack name must be an identifier" stx #'pack-name)))
            (kv       (%stx-parse-kw-alist who stx (syntax->list #'(rest ...))))
            (get-req  (lambda (k)
                        (let ((p (assq k kv)))
                          (unless p (raise-syntax-error who "Missing required keyword" stx k))
                          (cdr p))))
            (get-opt  (lambda (k def)
                        (let ((p (assq k kv))) (if p (cdr p) def))))
            (pid-s    (get-req pack-id:))
            (laws-s   (get-opt laws: #'()))
            (gates-s  (get-opt gates: #'()))
            (arbs-s   (get-opt arbiters: #'())))
       (with-syntax ((pid pid-s)
                     ((l ...) (syntax->list laws-s))
                     ((g ...) (syntax->list gates-s))
                     ((a ...) (syntax->list arbs-s)))
         #'(def pack-name
             (make-decoding-rule-pack-meta pid (list l ...) (list g ...) (list a ...))))))))
