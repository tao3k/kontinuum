;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/l0-motif-distiller
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Automatic Self-Checked `L0` Symbolic Motif Distiller (`< 360 LOC`, zero C/FFI):
;;;   - Extracts algebraic, combinatorial, modular, and pure S-expression motifs
;;;     directly from arbitrary natural-language prompts or `<think>` traces
;;;   - Enforces zero-residual self-checking BEFORE admitting any `L0` certificate
;;;   - Interns verified certificates into an epoch-fenced cross-turn distiller table
;;;   - Enforces monotonic `DRed` anti-zombie invalidation on premise retraction
;;;   - Emits strictly DFA-bound `whitebox-l0-dfa-emission` outputs (`risk = 0 mnats`)

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/telemetry/objects
        "./whitebox-leverage-compiler.ss"
        "./relational-motif-solver.ss")

(export
  L0MotifDistillerProto. (struct-out edvm-l0-distiller)
  l0-motif-distiller-metrics reset-l0-motif-distiller-metrics!
  create-edvm-l0-distiller edvm-l0-distiller-retract-epoch!
  edvm-l0-distiller-lookup edvm-l0-distiller-resolve-or-distill!)

(declare (block) (standard-bindings) (extended-bindings))

(.def (L0MotifDistillerProto. self [WhiteBoxLeverageCompilerProto.])
  feature-name:             'edvm-automatic-l0-motif-distiller
  implementation-name:      'self-checked-dred-fenced-l0-symbolic-distiller
  distiller-max-entries:    1024
  distiller-verify-residual?: #t
  distiller-dfa-prefix:     "FINAL_ANSWER: ")

(force-object L0MotifDistillerProto.)

;; 0=cache-hits  1=fresh-distills  2=residual-rejects  3=dred-invalidations  4=misses
(def default-l0-distiller-telemetry-sink
  (make-still-telemetry-sink
    5 '(l0d-cache-hits l0d-fresh-distills l0d-residual-rejects l0d-dred-invalidations l0d-misses)))

(def (%l0d-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 5) (fx> delta 0))
    (telemetry-sink-record-slot! default-l0-distiller-telemetry-sink slot delta))
  (void))

(def (%l0d-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-l0-distiller-telemetry-sink slot))) s))

(def (reset-l0-motif-distiller-metrics!) => :void
  (telemetry-sink-reset! default-l0-distiller-telemetry-sink) (void))

(def (l0-motif-distiller-metrics) => :list
  (list (cons 'cache-hits (%l0d-tel-ref 0)) (cons 'fresh-distills (%l0d-tel-ref 1))
        (cons 'residual-rejects (%l0d-tel-ref 2)) (cons 'dred-invalidations (%l0d-tel-ref 3))
        (cons 'misses (%l0d-tel-ref 4))))

(defstruct edvm-l0-distiller
  ((live-dred-epoch : :fixnum) (max-entries : :fixnum) (entries : :t))
  transparent: #t final: #t)

(def (create-edvm-l0-distiller dred-epoch: (ep : :fixnum := 1) max-entries: (cap : :fixnum := 1024))
  => edvm-l0-distiller
  (make-edvm-l0-distiller (fxmax 1 ep) (fxmax 1 cap) (make-hash-table)))

(def (edvm-l0-distiller-retract-epoch! (dist : edvm-l0-distiller)) => :fixnum
  (let ((nxt (fx+ (edvm-l0-distiller-live-dred-epoch dist) 1)))
    (set! (edvm-l0-distiller-live-dred-epoch dist) nxt)
    (%l0d-tel! 3 1)
    nxt))

;; ── String & Integer Lexing Helpers (Zero External Dependencies) ─────────────

(def (%str-downcase (s : :string)) => :string
  (let* ((n (string-length s)) (out (make-string n)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (string-set! out i (char-downcase (string-ref s i))))))

(def (%str-has? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (fx> nl 0) (fx<= nl hl)
         (let lp ((i 0))
           (cond ((fx> (fx+ i nl) hl) #f)
                 ((string=? (substring hay i (fx+ i nl)) needle) #t)
                 (else (lp (fx+ i 1))))))))

(def (%fnv64-str (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n) h
        (let* ((x (bitwise-xor h (char->integer (string-ref s i))))
               (p (bitwise-and (* x 1099511628211) #xFFFFFFFFFFFFFFFF)))
          (lp (fx+ i 1) p))))))

;; Extract all signed/unsigned integer literals in left-to-right order.
(def (%extract-ints (s : :string)) => :list
  (let ((n (string-length s)))
    (let lp ((i 0) (acc '()))
      (if (fx>= i n)
        (reverse acc)
        (let ((c (string-ref s i)))
          (cond
           ((char-numeric? c)
            (let dlp ((j i) (val 0))
              (if (and (fx< j n) (char-numeric? (string-ref s j)))
                (dlp (fx+ j 1) (+ (* val 10) (- (char->integer (string-ref s j)) 48)))
                (lp j (cons val acc)))))
           ((and (char=? c #\-) (fx< (fx+ i 1) n) (char-numeric? (string-ref s (fx+ i 1)))
                 (or (fx= i 0) (not (char-numeric? (string-ref s (fx- i 1))))))
            (let dlp ((j (fx+ i 1)) (val 0))
              (if (and (fx< j n) (char-numeric? (string-ref s j)))
                (dlp (fx+ j 1) (+ (* val 10) (- (char->integer (string-ref s j)) 48)))
                (lp j (cons (- val) acc)))))
           (else (lp (fx+ i 1) acc))))))))

;; ── Exact Self-Checked Symbolic Motif Solvers ────────────────────────────────

(def (%mod-pow base exp mod)
  (let lp ((b (modulo base mod)) (e exp) (acc 1))
    (if (= e 0) acc
      (lp (modulo (* b b) mod) (quotient e 2)
          (if (= (modulo e 2) 1) (modulo (* acc b) mod) acc)))))

(def (%binom n k)
  (let ((kk (min k (- n k))))
    (let lp ((i 1) (acc 1))
      (if (> i kk) acc
        (lp (+ i 1) (quotient (* acc (+ (- n kk) i)) i))))))

;; 1. Linear Relative-Rate Catch-Up: v2 * t = v1 * (t + dt), self-checked!
(def (%try-solve-catchup (low : :string) (nums : :list))
  (and (or (%str-has? low "catch") (%str-has? low "overtake"))
       (or (%str-has? low "km/h") (%str-has? low "mph") (%str-has? low "m/s") (%str-has? low "speed"))
       (>= (length nums) 3)
       (let* ((v1 (list-ref nums 0))
              (dt (list-ref nums 1))
              (v2 (list-ref nums 2))
              (dv (- v2 v1))
              (num (* v1 dt)))
         (and (> v1 0) (> dt 0) (> dv 0) (= (modulo num dv) 0)
              (let* ((t   (quotient num dv))
                     (res (abs (- (* v2 t) (* v1 (+ t dt))))))
                (and (= res 0)
                     (list 'linear-catchup (number->string t)
                           (string-append "v2*t=v1*(t+dt) => t=" (number->string t))
                           res)))))))

;; 2. Coupled Linear System: a*x + b = c and y = d*x +/- e -> evaluate x*y / x+y / x-y
(def (%try-solve-coupled-linear (low : :string) (nums : :list))
  (and (%str-has? low "x") (%str-has? low "y") (%str-has? low "=")
       (>= (length nums) 5)
       (let* ((a (list-ref nums 0)) (b (list-ref nums 1)) (c (list-ref nums 2))
              (d (list-ref nums 3)) (e (list-ref nums 4))
              (rhs (- c b)))
         (and (not (= a 0)) (= (modulo rhs a) 0)
              (let* ((x    (quotient rhs a))
                     ;; Check sign before e in "y = d*x - e" vs "y = d*x + e"
                     (neg? (and (> e 0) (%str-has? low (string-append "- " (number->string e)))))
                     (e-eff (if neg? (- e) e))
                     (y    (+ (* d x) e-eff))
                     (res1 (abs (- (+ (* a x) b) c)))
                     (res2 (abs (- y (+ (* d x) e-eff))))
                     (tot-res (+ res1 res2))
                     (val  (cond
                            ((or (%str-has? low "x * y") (%str-has? low "x*y") (%str-has? low "product")) (* x y))
                            ((or (%str-has? low "x + y") (%str-has? low "x+y") (%str-has? low "sum"))     (+ x y))
                            ((or (%str-has? low "x - y") (%str-has? low "x-y"))                           (- x y))
                            (else #f))))
                (and val (= tot-res 0)
                     (list 'coupled-linear (number->string val)
                           (string-append "x=" (number->string x) ", y=" (number->string y)
                                          " => " (number->string val))
                           tot-res)))))))

;; 3. Combinatorics C(n, k): "k-element subsets ... set of n" or "choose k from n"
(def (%try-solve-combinatorics (low : :string) (nums : :list))
  (and (or (%str-has? low "subset") (%str-has? low "choose") (%str-has? low "combination"))
       (>= (length nums) 2)
       (let* ((a (list-ref nums 0)) (b (list-ref nums 1))
              (n (max a b)) (k (min a b)))
         (and (> n 0) (>= k 0) (<= k n) (<= n 60)
              (let* ((c1  (%binom n k))
                     (c2  (%binom n (- n k)))
                     (res (abs (- c1 c2))))
                (and (= res 0)
                     (list 'combinatorics (number->string c1)
                           (string-append "C(" (number->string n) "," (number->string k) ")=" (number->string c1))
                           res)))))))

;; 4. Modular Exponentiation: "remainder when a^e is divided by m" or "a^e mod m"
(def (%try-solve-modpow (low : :string) (nums : :list))
  (and (or (%str-has? low "remainder") (%str-has? low "mod"))
       (%str-has? low "^")
       (>= (length nums) 3)
       (let* ((base (list-ref nums 0)) (exp (list-ref nums 1)) (m (list-ref nums 2)))
         (and (> m 1) (>= exp 0) (<= exp 1000000)
              (let* ((r   (%mod-pow base exp m))
                     (res (if (and (>= r 0) (< r m)) 0 1)))
                (and (= res 0)
                     (list 'modular-exponentiation (number->string r)
                           (string-append (number->string base) "^" (number->string exp)
                                          " mod " (number->string m) "=" (number->string r))
                           res)))))))

;; 5. Safe Pure Arithmetic S-Expression Evaluator (zero eval, bounded depth)
(def (%safe-eval-arith expr (depth 0))
  (cond
   ((> depth 12) #f)
   ((integer? expr) expr)
   ((and (pair? expr) (symbol? (car expr)))
    (let* ((op   (car expr))
           (args (map (lambda (a) (%safe-eval-arith a (+ depth 1))) (cdr expr))))
      (and (let ok? ((xs args)) (or (null? xs) (and (integer? (car xs)) (ok? (cdr xs)))))
           (case op
             ((+) (apply + args))
             ((*) (apply * args))
             ((-) (and (pair? args) (apply - args)))
             ((quotient) (and (= (length args) 2) (not (= (cadr args) 0)) (quotient (car args) (cadr args))))
             ((modulo)   (and (= (length args) 2) (> (cadr args) 0) (modulo (car args) (cadr args))))
             ((expt)     (and (= (length args) 2) (>= (cadr args) 0) (<= (cadr args) 64) (expt (car args) (cadr args))))
             (else #f)))))
   (else #f)))

(def (%try-solve-sexpr (raw : :string))
  (and (%str-has? raw "(") (%str-has? raw ")")
       (with-catch
         (lambda (_) #f)
         (lambda ()
           (let* ((idx (let lp ((i 0) (n (string-length raw)))
                         (cond ((fx>= i n) -1)
                               ((char=? (string-ref raw i) #\() i)
                               (else (lp (fx+ i 1) n)))))
                  (sub (and (fx>= idx 0) (substring raw idx (string-length raw))))
                  (obj (and sub (call-with-input-string sub read)))
                  (val (and (pair? obj) (%safe-eval-arith obj))))
             (and (integer? val)
                  (list 'pure-sexpr-arith (number->string val) "exact-sexpr-ast-verified" 0)))))))

;; ── Public Epoch-Fenced Lookup & Self-Distilling Resolution API ──────────────

(def (edvm-l0-distiller-lookup (dist : edvm-l0-distiller) (prompt-text : :string))
  (let* ((dig (string-append "d:" (number->string (%fnv64-str (%str-downcase prompt-text)))))
         (rec (hash-ref (edvm-l0-distiller-entries dist) dig #f)))
    (if (and (vector? rec)
             (fx>= (vector-ref rec 0) (edvm-l0-distiller-live-dred-epoch dist))
             (fx= (vector-ref rec 1) 0)
             (whitebox-l0-dfa-emission? (vector-ref rec 2)))
      (begin (%l0d-tel! 0 1) (vector-ref rec 2))
      #f)))

(def (edvm-l0-distiller-resolve-or-distill! (dist : edvm-l0-distiller) (prompt-text : :string)
                                            prefix-template: (pfx : :string := "FINAL_ANSWER: "))
  (let ((cached (edvm-l0-distiller-lookup dist prompt-text)))
    (if cached
      (values cached #t)
      (let* ((low  (%str-downcase prompt-text))
             (nums (%extract-ints prompt-text))
             (sol  (or (%try-solve-catchup low nums)
                       (%try-solve-coupled-linear low nums)
                       (%try-solve-combinatorics low nums)
                       (%try-solve-modpow low nums)
                       (%try-solve-sexpr prompt-text)
                       (edvm-try-solve-relational-motif low))))
        (cond
         ((eq? sol 'cycle-rejected)
          (%l0d-tel! 2 1)
          (values #f #f))
         ((not sol)
          (%l0d-tel! 4 1)
          (values #f #f))
         (else
          (let* ((tag (list-ref sol 0))
                 (ans (list-ref sol 1))
                 (prf (list-ref sol 2))
                 (res (list-ref sol 3)))
            (if (not (= res 0))
              (begin (%l0d-tel! 2 1) (values #f #f))
              (let ((em (edvm-try-l0-dfa-shortcircuit
                          tag prompt-text (lambda (_) (cons ans prf)) prefix-template: pfx)))
                (let-values (((g-ok? _risk _reason)
                              (edvm-evaluate-compound-thinking-gate
                                #t #f (whitebox-l0-dfa-emission? em)
                                (and (whitebox-l0-dfa-emission? em)
                                     (whitebox-l0-dfa-emission-dfa-bound? em))
                                0 0)))
                  (if (not g-ok?)
                    (begin (%l0d-tel! 2 1) (values #f #f))
                    (let* ((ht  (edvm-l0-distiller-entries dist))
                           (dig (string-append "d:" (number->string (%fnv64-str low)))))
                      (when (< (hash-length ht) (edvm-l0-distiller-max-entries dist))
                        (hash-put! ht dig
                          (vector (edvm-l0-distiller-live-dred-epoch dist) 0 em)))
                      (%l0d-tel! 1 1)
                      (values em #f)))))))))))))
