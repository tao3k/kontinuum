;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Static 4-Mode Delimited Prompt Specializer & Sound `Frame Demand Descriptor`
;;; AST Compiler (`runtime/concurrency/prompt-compiler.ss`, C5 Compiler Pass C).
;;;
;;; Zero-FFI pure module mirroring `ContinuationEpochHeaderSafety.lean`:
;;;   - Thm 5 (`static_prompt_mode_lattice_sound`): 4-point `k`-usage lattice
;;;       `absent` (abort-only) | `tail-once` (tail-resumptive) |
;;;       `linear-once` (one-shot) | `multi` (multi-shot COW / loop / escape)
;;;     with exact lexical shadowing awareness (`let`/`let*`/`letrec`/`lambda`).
;;;   - Thm 6 (`static_frame_demand_sound_and_indirect_widening`): conservative
;;;     AST read-set + positioned `(key . pos)` extraction; ANY indirect call,
;;;     `apply`, `eval`, `c-kont-*` FFI call, or unwhitelisted callee
;;;     automatically widens `opaque-top? = #t` (zero silent read misses!).
;;;   - C5 Thm 6 (`frame-migration-admitted?`): deterministic FNV-1a 64-bit
;;;     `code-digest` over canonical S-expression AST + handler mode signatures.

(import "./continuation-core.ss")

(export +default-pure-scheme-primitives+
        kuse-join
        kuse-seq
        kuse-non-tail
        kuse-repeat-or-escape
        kuse->prompt-mode
        classify-handler-expr
        classify-handler-clause
        classify-handler-table-kind
        strip-tail-k-call
        analyze-frame-demand-ast
        compile-static-frame-descriptor
        compute-frame-ast-digest)

;; ============================================================================
;; 1. Four-Mode `k`-Usage Lattice (`ContinuationEpochHeaderSafety.lean` Thm 5)
;; ============================================================================

(def (kuse-join (a : :symbol) (b : :symbol)) => :symbol
  (cond
   ((eq? a 'absent) b)
   ((eq? b 'absent) a)
   ((or (eq? a 'multi) (eq? b 'multi)) 'multi)
   ((and (eq? a 'tail-once) (eq? b 'tail-once)) 'tail-once)
   (else 'linear-once)))

(def (kuse-seq (a : :symbol) (b : :symbol)) => :symbol
  (cond
   ((eq? a 'absent) b)
   ((and (eq? b 'absent) (or (eq? a 'tail-once) (eq? a 'linear-once))) 'linear-once)
   (else 'multi)))

(def (kuse-non-tail (u : :symbol)) => :symbol
  (if (eq? u 'tail-once) 'linear-once u))

(def (kuse-repeat-or-escape (u : :symbol)) => :symbol
  (if (eq? u 'absent) 'absent 'multi))

(def (kuse->prompt-mode (u : :symbol)) => :symbol
  (case u
    ((absent)      'abort-only)
    ((tail-once)   'tail-resumptive)
    ((linear-once) 'one-shot)
    (else          'multi-shot)))

(def (%formals-bind? formals (sym : :symbol)) => :boolean
  (cond
   ((symbol? formals) (eq? formals sym))
   ((pair? formals)
    (let ((hd (car formals)))
      (or (cond
           ((symbol? hd) (eq? hd sym))
           ((and (pair? hd) (symbol? (car hd))) (eq? (car hd) sym))
           (else #f))
          (%formals-bind? (cdr formals) sym))))
   (else #f)))

(def (%binding-var b)
  (cond
   ((and (pair? b) (symbol? (car b))) (car b))
   ((and (pair? b) (pair? (car b)) (symbol? (caar b))) (caar b))
   (else #f)))

(def (%classify-seq (k-sym : :symbol) (forms : :list) (in-tail? : :boolean)) => :symbol
  (cond
   ((null? forms) 'absent)
   ((null? (cdr forms)) (classify-handler-expr k-sym (car forms) in-tail?))
   (else
    (let ((u1 (kuse-non-tail (classify-handler-expr k-sym (car forms) #f))))
      (if (eq? u1 'multi)
        'multi
        (kuse-seq u1 (%classify-seq k-sym (cdr forms) in-tail?)))))))

(def (%classify-all-nontail (k-sym : :symbol) (forms : :list)) => :symbol
  (let lp ((xs forms :- :list) (acc 'absent :- :symbol))
    => :symbol
    (cond
     ((null? xs) acc)
     ((eq? acc 'multi) 'multi)
     (else
      (lp (cdr xs)
          (kuse-seq acc (kuse-non-tail (classify-handler-expr k-sym (car xs) #f))))))))

(def (%classify-let* (k-sym : :symbol) (bindings : :list) (body : :list) (in-tail? : :boolean))
  => :symbol
  (if (null? bindings)
    (%classify-seq k-sym body in-tail?)
    (let* ((b   (car bindings))
           (var (%binding-var b))
           (rhs (if (and (pair? b) (pair? (cdr b))) (cadr b) #f))
           (ur  (kuse-non-tail (classify-handler-expr k-sym rhs #f))))
      (cond
       ((eq? ur 'multi) 'multi)
       ((eq? var k-sym) ur) ;; inner bindings and body shadow `k-sym`
       (else (kuse-seq ur (%classify-let* k-sym (cdr bindings) body in-tail?)))))))

(def (classify-handler-expr (k-sym : :symbol) expr (in-tail? : :boolean := #t)) => :symbol
  (cond
   ((symbol? expr)
    (if (eq? expr k-sym) 'multi 'absent)) ;; bare variable escape of `k`
   ((not (pair? expr)) 'absent)
   (else
    (let ((hd (car expr))
          (tl (cdr expr)))
      (case hd
        ((quote quasiquote) 'absent)
        ((begin) (%classify-seq k-sym tl in-tail?))
        ((if)
         (if (or (null? tl) (null? (cdr tl)))
           'multi
           (let* ((uc (kuse-non-tail (classify-handler-expr k-sym (car tl) #f)))
                  (ut (classify-handler-expr k-sym (cadr tl) in-tail?))
                  (ue (if (pair? (cddr tl))
                        (classify-handler-expr k-sym (caddr tl) in-tail?)
                        'absent)))
             (kuse-seq uc (kuse-join ut ue)))))
        ((when unless)
         (if (null? tl)
           'absent
           (let ((uc (kuse-non-tail (classify-handler-expr k-sym (car tl) #f)))
                 (ub (%classify-seq k-sym (cdr tl) #f)))
             ;; `when`/`unless` returns void on the skipped arm -> non-tail safe conservative bound.
             (kuse-seq uc (kuse-join 'absent (kuse-non-tail ub))))))
        ((cond)
         (let lp ((cs tl :- :list) (u-tests 'absent :- :symbol) (u-arms 'absent :- :symbol))
           => :symbol
           (if (null? cs)
             (kuse-seq u-tests u-arms)
             (let ((cl (car cs)))
               (if (not (pair? cl))
                 'multi
                 (let* ((test (car cl))
                        (arm  (cdr cl))
                        (ut   (if (eq? test 'else)
                                'absent
                                (kuse-non-tail (classify-handler-expr k-sym test #f))))
                        (ua   (cond
                               ((null? arm) 'absent)
                               ((and (pair? arm) (eq? (car arm) '=>) (pair? (cdr arm)))
                                (if (eq? (cadr arm) k-sym)
                                  (if in-tail? 'tail-once 'linear-once)
                                  (kuse-repeat-or-escape
                                    (classify-handler-expr k-sym (cadr arm) #f))))
                               (else (%classify-seq k-sym arm in-tail?)))))
                   (lp (cdr cs) (kuse-seq u-tests ut) (kuse-join u-arms ua))))))))
        ((case)
         (if (null? tl)
           'absent
           (let ((uk (kuse-non-tail (classify-handler-expr k-sym (car tl) #f))))
             (let lp ((cs (cdr tl) :- :list) (u-arms 'absent :- :symbol))
               => :symbol
               (if (null? cs)
                 (kuse-seq uk u-arms)
                 (let ((cl (car cs)))
                   (if (not (pair? cl))
                     'multi
                     (lp (cdr cs) (kuse-join u-arms (%classify-seq k-sym (cdr cl) in-tail?))))))))))
        ((and or)
         (let lp ((xs tl :- :list) (acc 'absent :- :symbol))
           => :symbol
           (cond
            ((null? xs) acc)
            ((null? (cdr xs))
             ;; Short-circuit: final operand is conditional tail; join with skip ('absent).
             (kuse-seq acc (kuse-join 'absent (classify-handler-expr k-sym (car xs) in-tail?))))
            (else
             (lp (cdr xs)
                 (kuse-seq acc (kuse-non-tail (classify-handler-expr k-sym (car xs) #f))))))))
        ((let)
         (cond
          ((null? tl) 'absent)
          ;; Named-`let` is a loop: any non-shadowed occurrence of `k` promotes to `'multi`!
          ((and (symbol? (car tl)) (pair? (cdr tl)) (list? (cadr tl)))
           (let* ((lname (car tl))
                  (binds (cadr tl))
                  (body  (cddr tl))
                  (inits (map (lambda (b) (if (and (pair? b) (pair? (cdr b))) (cadr b) #f)) binds))
                  (ui    (%classify-all-nontail k-sym inits))
                  (shad? (or (eq? lname k-sym)
                             (ormap (lambda (b) (eq? (%binding-var b) k-sym)) binds)))
                  (ub    (if shad? 'absent (kuse-repeat-or-escape (%classify-seq k-sym body #f)))))
             (kuse-seq ui ub)))
          ((list? (car tl))
           (let* ((binds (car tl))
                  (body  (cdr tl))
                  (inits (map (lambda (b) (if (and (pair? b) (pair? (cdr b))) (cadr b) #f)) binds))
                  (ui    (%classify-all-nontail k-sym inits))
                  (shad? (ormap (lambda (b) (eq? (%binding-var b) k-sym)) binds))
                  (ub    (if shad? 'absent (%classify-seq k-sym body in-tail?))))
             (kuse-seq ui ub)))
          (else 'multi)))
        ((let*)
         (if (and (pair? tl) (list? (car tl)))
           (%classify-let* k-sym (car tl) (cdr tl) in-tail?)
           'multi))
        ((letrec letrec*)
         (if (and (pair? tl) (list? (car tl)))
           (let* ((binds (car tl))
                  (body  (cdr tl))
                  (shad? (ormap (lambda (b) (eq? (%binding-var b) k-sym)) binds)))
             (if shad?
               'absent
               (let* ((inits (map (lambda (b) (if (and (pair? b) (pair? (cdr b))) (cadr b) #f)) binds))
                      (ui    (kuse-repeat-or-escape (%classify-all-nontail k-sym inits)))
                      (ub    (%classify-seq k-sym body in-tail?)))
                 (kuse-seq ui ub))))
           'multi))
        ((lambda)
         (if (pair? tl)
           (if (%formals-bind? (car tl) k-sym)
             'absent
             (kuse-repeat-or-escape (%classify-seq k-sym (cdr tl) #f)))
           'multi))
        ((resume-effect-k!)
         ;; Direct explicit continuation resume `(resume-effect-k! k arg)`!
         (if (and (pair? tl) (eq? (car tl) k-sym) (pair? (cdr tl)) (null? (cddr tl)))
           (let ((ua (kuse-non-tail (classify-handler-expr k-sym (cadr tl) #f)))
                 (us (if in-tail? 'tail-once 'linear-once)))
             (kuse-seq ua us))
           (%classify-all-nontail k-sym tl)))
        ((clone-effect-k! try-clone-effect-k! fork-effect-k!)
         (if (and (pair? tl) (eq? (car tl) k-sym))
           'multi
           (%classify-all-nontail k-sym tl)))
        (else
         (if (eq? hd k-sym)
           ;; Direct `(k arg)` form!
           (if (and (pair? tl) (null? (cdr tl)))
             (let ((ua (kuse-non-tail (classify-handler-expr k-sym (car tl) #f)))
                   (us (if in-tail? 'tail-once 'linear-once)))
               (kuse-seq ua us))
             'multi)
           (kuse-seq (kuse-non-tail (classify-handler-expr k-sym hd #f))
                     (%classify-all-nontail k-sym tl)))))))))

;;; Classify a handler clause `(k-sym body-forms)` into one of the 4 verified C5 modes:
;;; `'abort-only | 'tail-resumptive | 'one-shot | 'multi-shot`.
(def (classify-handler-clause (k-sym : :symbol) (body-forms : :list)) => :symbol
  (let ((u (%classify-seq k-sym body-forms #t)))
    ;; Strictly require EVERY branch to tail-call `k` before eliminating the prompt
    ;; via `tail-effect-handler` (if one arm aborts without calling `k`, keep `'one-shot`).
    (if (and (eq? u 'tail-once) (%always-tail-calls-k? k-sym body-forms))
      'tail-resumptive
      (if (eq? u 'tail-once)
        'one-shot
        (kuse->prompt-mode u)))))

(def (%always-tail-calls-k? (k-sym : :symbol) (forms : :list)) => :boolean
  (if (null? forms)
    #f
    (let lp ((xs forms :- :list))
      => :boolean
      (if (null? (cdr xs))
        (%expr-always-tail-calls-k? k-sym (car xs))
        (lp (cdr xs))))))

(def (%expr-always-tail-calls-k? (k-sym : :symbol) expr) => :boolean
  (and (pair? expr)
       (let ((hd (car expr)) (tl (cdr expr)))
         (cond
          ((and (eq? hd k-sym) (pair? tl) (null? (cdr tl))) #t)
          ((and (eq? hd 'resume-effect-k!) (pair? tl) (eq? (car tl) k-sym)
                (pair? (cdr tl)) (null? (cddr tl))) #t)
          ((eq? hd 'begin) (%always-tail-calls-k? k-sym tl))
          ((and (eq? hd 'if) (pair? tl) (pair? (cdr tl)) (pair? (cddr tl)))
           (and (%expr-always-tail-calls-k? k-sym (cadr tl))
                (%expr-always-tail-calls-k? k-sym (caddr tl))))
          ((and (eq? hd 'let) (pair? tl) (list? (car tl))
                (not (ormap (lambda (b) (eq? (%binding-var b) k-sym)) (car tl))))
           (%always-tail-calls-k? k-sym (cdr tl)))
          ((and (eq? hd 'let*) (pair? tl) (list? (car tl))
                (not (ormap (lambda (b) (eq? (%binding-var b) k-sym)) (car tl))))
           (%always-tail-calls-k? k-sym (cdr tl)))
          ((eq? hd 'cond)
           (let clp ((cs tl :- :list) (saw-else? #f :- :boolean))
             => :boolean
             (cond
              ((null? cs) saw-else?)
              ((not (pair? (car cs))) #f)
              ((eq? (caar cs) 'else) (%always-tail-calls-k? k-sym (cdar cs)))
              ((%always-tail-calls-k? k-sym (cdar cs)) (clp (cdr cs) saw-else?))
              (else #f))))
          (else #f)))))

;;; Rewrite a verified `'tail-resumptive` clause body so tail `(k expr)` /
;;; `(resume-effect-k! k expr)` becomes direct `expr` (Koka zero-capture lowering!).
(def (strip-tail-k-call (k-sym : :symbol) expr)
  (if (not (pair? expr))
    expr
    (let ((hd (car expr)) (tl (cdr expr)))
      (cond
       ((and (eq? hd k-sym) (pair? tl) (null? (cdr tl))) (car tl))
       ((and (eq? hd 'resume-effect-k!) (pair? tl) (eq? (car tl) k-sym)
             (pair? (cdr tl)) (null? (cddr tl)))
        (cadr tl))
       ((eq? hd 'begin)
        (cons 'begin (%strip-tail-seq k-sym tl)))
       ((and (eq? hd 'if) (pair? tl) (pair? (cdr tl)) (pair? (cddr tl)))
        (list 'if (car tl) (strip-tail-k-call k-sym (cadr tl)) (strip-tail-k-call k-sym (caddr tl))))
       ((and (memq hd '(let let*)) (pair? tl) (list? (car tl)))
        (cons hd (cons (car tl) (%strip-tail-seq k-sym (cdr tl)))))
       ((eq? hd 'cond)
        (cons 'cond (map (lambda (cl) (cons (car cl) (%strip-tail-seq k-sym (cdr cl)))) tl)))
       (else expr)))))

(def (%strip-tail-seq (k-sym : :symbol) (forms : :list)) => :list
  (cond
   ((null? forms) '())
   ((null? (cdr forms)) (list (strip-tail-k-call k-sym (car forms))))
   (else (cons (car forms) (%strip-tail-seq k-sym (cdr forms))))))

(def (classify-handler-table-kind (modes : :list)) => :symbol
  (cond
   ((ormap (lambda (m) (or (eq? m 'one-shot) (eq? m 'multi-shot))) modes) 'full)
   ((ormap (lambda (m) (eq? m 'abort-only)) modes) 'fast-abort)
   (else 'tail)))

;; ============================================================================
;; 2. Sound Static `Frame Demand Descriptor` Extractor (`Thm 6`)
;; ============================================================================

(def +default-pure-scheme-primitives+
  '(+ - * / fx+ fx- fx* fxquotient fxremainder fx= fx< fx<= fx> fx>= fxand fxior fxxor
    fxmax fxmin fxnot = < <= > >= eq? eqv? equal? not null? pair? list? boolean?
    symbol? number? fixnum? integer? string? vector? box?
    cons car cdr cadr caddr caar cdar list length append reverse assoc assq memq memv member
    vector vector-ref vector-length list->vector vector->list
    string=? string<? string-length string-append substring number->string symbol->string
    void values unbox perform! try-perform!
    with-demand-reads with-demand-read-at with-frame-watermarks with-frame-code-stamp
    with-commit-barrier with-continuation-resource))

(def (%extract-literal-datum expr)
  (cond
   ((or (string? expr) (number? expr) (boolean? expr)) (cons #t expr))
   ((and (pair? expr) (eq? (car expr) 'quote) (pair? (cdr expr))) (cons #t (cadr expr)))
   (else (cons #f #f))))

(def (%sym-starts-with-ckont? s) => :boolean
  (and (symbol? s)
       (let ((txt (symbol->string s)))
         (and (fx>= (string-length txt) 7)
              (string=? (substring txt 0 7) "c-kont-")))))

;;; Analyze `body-forms` conservatively:
;;;   - Collects literal fact read keys & optional `(key . pos)` entries from
;;;     `(with-demand-reads '(...) ...)`, `(with-demand-read-at 'k pos ...)`,
;;;     and `(read-fact 'k)` / `(read-fact 'k pos)`.
;;;   - ANY indirect call `((f) x)`, `apply`, `eval`, `c-kont-*` FFI call,
;;;     `with-opaque-foreign-effect`, non-literal dynamic read key, or callee
;;;     not in `pure-syms` automatically sets `opaque-top? = #t`!
;;; Returns `(values dedup-reads dep-positions opaque-top?)`.
(def (analyze-frame-demand-ast (body-forms : :list)
                               (extra-pure-syms : :list := '()))
  (let ((pure-ht (make-hash-table-eq))
        (reads   '())
        (dpos    '())
        (opaque? #f))
    (for-each (lambda (s) (when (symbol? s) (hash-put! pure-ht s #t)))
              +default-pure-scheme-primitives+)
    (for-each (lambda (s) (when (symbol? s) (hash-put! pure-ht s #t)))
              extra-pure-syms)
    (def (add-read! k (pos : :fixnum))
      (unless (member k reads)
        (set! reads (cons k reads)))
      (let ((hit (assoc k dpos)))
        (if hit
          (set! dpos (map (lambda (pr)
                            (if (equal? (car pr) k)
                              (cons k (fxmin pos (:- (cdr pr) :fixnum)))
                              pr))
                          dpos))
          (set! dpos (cons (cons k pos) dpos)))))
    (def (walk! expr)
      (when (pair? expr)
        (let ((hd (car expr)) (tl (cdr expr)))
          (cond
           ((memq hd '(quote quasiquote)) (void))
           ((eq? hd 'with-opaque-foreign-effect)
            (set! opaque? #t)
            (for-each walk! tl))
           ((eq? hd 'with-demand-reads)
            (if (pair? tl)
              (let ((lit (%extract-literal-datum (car tl))))
                (if (and (car lit) (list? (cdr lit)))
                  (for-each (lambda (k) (add-read! k 0)) (:- (cdr lit) :list))
                  (set! opaque? #t))
                (for-each walk! (cdr tl)))
              (set! opaque? #t)))
           ((eq? hd 'with-demand-read-at)
            (if (and (pair? tl) (pair? (cdr tl)))
              (let ((klit (%extract-literal-datum (car tl)))
                    (plit (%extract-literal-datum (cadr tl))))
                (if (and (car klit) (car plit) (fixnum? (cdr plit)))
                  (add-read! (cdr klit) (fxmax 0 (:- (cdr plit) :fixnum)))
                  (begin
                    (when (car klit) (add-read! (cdr klit) 0))
                    (unless (car klit) (set! opaque? #t))))
                (for-each walk! (cddr tl)))
              (set! opaque? #t)))
           ((eq? hd 'read-fact)
            (if (pair? tl)
              (let ((klit (%extract-literal-datum (car tl)))
                    (plit (if (pair? (cdr tl)) (%extract-literal-datum (cadr tl)) (cons #t 0))))
                (if (car klit)
                  (add-read! (cdr klit)
                             (if (and (car plit) (fixnum? (cdr plit)))
                               (fxmax 0 (:- (cdr plit) :fixnum))
                               0))
                  (set! opaque? #t)))
              (set! opaque? #t)))
           ((memq hd '(begin if when unless and or))
            (for-each walk! tl))
           ((eq? hd 'cond)
            (for-each (lambda (cl) (when (pair? cl) (for-each walk! cl))) tl))
           ((eq? hd 'case)
            (when (pair? tl)
              (walk! (car tl))
              (for-each (lambda (cl) (when (pair? cl) (for-each walk! (cdr cl)))) (cdr tl))))
           ((memq hd '(let let* letrec letrec*))
            (let* ((named? (and (eq? hd 'let) (pair? tl) (symbol? (car tl))))
                   (rest   (if named? (cdr tl) tl)))
              (when (and (pair? rest) (list? (car rest)))
                (for-each (lambda (b) (when (and (pair? b) (pair? (cdr b))) (walk! (cadr b))))
                          (car rest))
                (for-each walk! (cdr rest)))))
           ((eq? hd 'lambda)
            (when (pair? tl) (for-each walk! (cdr tl))))
           ;; Indirect call `((get-fn) ...)` -> MUST widen to `opaque-top? = #t`!
           ((not (symbol? hd))
            (set! opaque? #t)
            (walk! hd)
            (for-each walk! tl))
           ((or (memq hd '(apply eval load))
                (%sym-starts-with-ckont? hd)
                (not (hash-get pure-ht hd)))
            (set! opaque? #t)
            (for-each walk! tl))
           (else
            (for-each walk! tl))))))
    (for-each walk! body-forms)
    (values (reverse reads) dpos opaque?)))

;; ============================================================================
;; 3. Deterministic FNV-1a 64-Bit Canonical AST `code-digest` (`C5` Thm 6)
;; ============================================================================

(def +fnv64-offset+ #xCBF29CE484222325)
(def +fnv64-prime+  1099511628211)
(def +u64-mask+     #xFFFFFFFFFFFFFFFF)

(def (compute-frame-ast-digest datum) => :string
  (let* ((s (call-with-output-string (lambda (p) (write datum p))))
         (n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h +fnv64-offset+))
      => :string
      (if (fx>= i n)
        (let* ((hx (number->string h 16))
               (pad (fxmax 0 (fx- 16 (string-length hx)))))
          (string-append "fnv64:" (make-string pad #\0) hx))
        (let* ((b  (fxand (char->integer (string-ref s i)) #xFF))
               (h2 (bitwise-and (* (bitwise-xor h b) +fnv64-prime+) +u64-mask+)))
          (lp (fx+ i 1) h2))))))

(def (compile-static-frame-descriptor (body-forms : :list)
                                      (schema-epoch : :fixnum := 1)
                                      (extra-reads : :list := '())
                                      (extra-pure-syms : :list := '()))
  => frame-demand-descriptor
  (let-values (((reads dpos opaque?) (analyze-frame-demand-ast body-forms extra-pure-syms)))
    (let ((all-reads reads)
          (all-dpos  dpos))
      (for-each
        (lambda (k)
          (unless (member k all-reads)
            (set! all-reads (append all-reads (list k))))
          (unless (assoc k all-dpos)
            (set! all-dpos (cons (cons k 0) all-dpos))))
        extra-reads)
      (make-frame-demand-descriptor
        all-reads
        opaque?
        0 0 0
        (compute-frame-ast-digest body-forms)
        (fxmax 0 schema-epoch)
        '()
        all-dpos))))
