;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/relational-motif-solver
;;; Module:    Runtime.Edvm (Beyond-Transformer Epistemic Dynamical Virtual Machine)
;;;
;;; Self-Checked Fixed-Point Relational Horn-Clause & Acyclic Transitive Order
;;; Symbolic Deduction Solvers (`< 220 LOC`, pure Scheme, zero C/FFI):
;;;   - Least-Herbrand-model Horn-clause implication closure bounded by
;;;     `iters <= n_rules + 1` with independent zero-residual certificate
;;;     verification (grounded derivation proof for `"true"`, closed Herbrand
;;;     countermodel saturation check for `"false"`).
;;;   - Bounded transitive strict partial-order DAG solver with explicit
;;;     acyclicity verification (fails closed with `'cycle-rejected` on any
;;;     contradictory cycle) and zero-residual directed-path / reachability-cut
;;;     self-checking.

(import (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-linearize-inheritance
                 formal-proof-kernel-impacted-nodes
                 formal-proof-kernel-attest-digest))

(export
  edvm-try-solve-relational-horn-closure
  edvm-try-solve-relational-transitive-order
  edvm-try-solve-relational-motif)

(declare (block) (standard-bindings) (extended-bindings))

(def (%rel-has? (hay : :string) (needle : :string)) => :boolean
  (let ((hl (string-length hay)) (nl (string-length needle)))
    (and (fx> nl 0) (fx<= nl hl)
         (let lp ((i 0))
           (cond ((fx> (fx+ i nl) hl) #f)
                 ((string=? (substring hay i (fx+ i nl)) needle) #t)
                 (else (lp (fx+ i 1))))))))

(def (%rel-atom-char? (c : :char)) => :boolean
  (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))

(def (%rel-trim-atom (s : :string)) => :string
  (let* ((n  (string-length s))
         (lo (let lp ((i 0)) (if (and (fx< i n) (not (%rel-atom-char? (string-ref s i)))) (lp (fx+ i 1)) i)))
         (hi (let lp ((j n)) (if (and (fx> j lo) (not (%rel-atom-char? (string-ref s (fx- j 1))))) (lp (fx- j 1)) j))))
    (substring s lo hi)))

(def (%rel-split-str (s : :string) (sep : :string)) => :list
  (let ((n (string-length s)) (m (string-length sep)))
    (:- (let lp ((i 0) (st 0) (acc '()))
          (cond ((fx> (fx+ i m) n) (reverse (cons (substring s st n) acc)))
                ((string=? (substring s i (fx+ i m)) sep)
                 (lp (fx+ i m) (fx+ i m) (cons (substring s st i) acc)))
                (else (lp (fx+ i 1) st acc))))
        :list)))

(def (%rel-split-clauses (s : :string)) => :list
  (let ((n (string-length s)))
    (:- (let lp ((i 0) (st 0) (acc '()))
          (if (fx>= i n)
            (reverse (if (fx> n st) (cons (substring s st n) acc) acc))
            (let ((c (string-ref s i)))
              (if (or (char=? c #\.) (char=? c #\;) (char=? c #\,) (char=? c #\?) (char=? c #\newline))
                (lp (fx+ i 1) (fx+ i 1) (if (fx> i st) (cons (substring s st i) acc) acc))
                (lp (fx+ i 1) st acc)))))
        :list)))

(def (%rel-words (s : :string)) => :list
  (:- (let lp ((xs (%rel-split-str s " ")) (a '()))
        (if (null? xs) (reverse a)
          (let ((w (%rel-trim-atom (car xs))))
            (lp (cdr xs) (if (fx> (string-length w) 0) (cons w a) a)))))
      :list))

(def (%rel-last-word (s : :string)) => :string
  (let ((ws (%rel-words s)))
    (if (pair? ws) (car (reverse ws)) "")))

(def (%rel-first-word (s : :string)) => :string
  (let ((ws (%rel-words s)))
    (if (pair? ws) (car ws) "")))

;; 1. Monotonic Least-Herbrand-Model Horn-Clause Closure Solver
(def (edvm-try-solve-relational-horn-closure (low : :string))
  (and (or (%rel-has? low "->") (%rel-has? low "=>") (%rel-has? low " implies "))
       (let ((facts '()) (rules '()) (query #f))
         (for-each
           (lambda (raw-cl)
             (let* ((cl  (%rel-trim-atom raw-cl))
                    (sep (cond ((%rel-has? raw-cl "->") "->")
                               ((%rel-has? raw-cl "=>") "=>")
                               ((%rel-has? raw-cl " implies ") " implies ")
                               (else #f))))
               (cond
                (sep
                 (let ((ps (%rel-split-str raw-cl sep)))
                   (when (fx= (length ps) 2)
                     (let* ((lhs   (car ps))
                            (rhs   (%rel-first-word (cadr ps)))
                            (p-raw (let lp ((xs (%rel-split-str lhs " and ")) (a '()))
                                     (if (null? xs) (reverse a)
                                       (let ((w (%rel-last-word (car xs))))
                                         (lp (cdr xs)
                                             (if (and (fx> (string-length w) 0)
                                                      (not (member w '("if" "rules" "rule" "given"))))
                                               (cons w a) a)))))))
                       (when (and (pair? p-raw) (fx> (string-length rhs) 0))
                         (set! rules (cons (cons p-raw rhs) rules)))))))
                ((or (%rel-has? raw-cl "query:") (%rel-has? raw-cl "does "))
                 (let ((ws (let lp ((xs (%rel-words raw-cl)) (a '()))
                             (if (null? xs) (reverse a)
                               (let ((w (car xs)))
                                 (lp (cdr xs)
                                     (if (member w '("query" "does" "hold" "holds" "true" "is" "valid" "derived"))
                                       a (cons w a))))))))
                   (when (pair? ws) (set! query (car (reverse ws))))))
                ((or (%rel-has? raw-cl "facts:") (%rel-has? raw-cl "given ")
                     (%rel-has? raw-cl "holds") (%rel-has? raw-cl "is true"))
                 (for-each
                   (lambda (w)
                     (when (and (fx> (string-length w) 0)
                                (not (member w '("facts" "fact" "given" "holds" "hold" "is" "true" "and" "if" "that" "are"))))
                       (unless (member w facts) (set! facts (cons w facts)))))
                   (%rel-words raw-cl)))
                ((and (fx> (string-length cl) 0) (not (%rel-has? cl " ")))
                 (unless (member cl facts) (set! facts (cons cl facts)))))))
           (%rel-split-clauses low))
         (and query (pair? rules) (pair? facts)
              (let ((derived (map (lambda (f) (cons f 'base)) facts))
                    (lim (fx+ (length rules) 1)))
                (let flp ((it 0))
                  (when (fx< it lim)
                    (let ((added? #f))
                      (for-each
                        (lambda (r)
                          (let ((prems (car r)) (hd (cdr r)))
                            (when (and (not (assoc hd derived))
                                       (let ok? ((ps prems))
                                         (or (null? ps) (and (assoc (car ps) derived) (ok? (cdr ps))))))
                              (set! derived (cons (cons hd prems) derived))
                              (set! added? #t))))
                        rules)
                      (when added? (flp (fx+ it 1))))))
                ;; Independent zero-residual verification:
                ;;   true  => grounded proof tree in `facts U rules`
                ;;   false => `derived` is a closed Herbrand model containing `facts`
                (let* ((hit (assoc query derived))
                       (res (if hit
                              (let vfy ((q query) (d 0))
                                (cond ((fx> d lim) 1)
                                      ((member q facts) 0)
                                      (else
                                       (let ((e (assoc q derived)))
                                         (if (and e (pair? (cdr e))
                                                  (member (cons (cdr e) q) rules)
                                                  (let ok? ((ps (cdr e)))
                                                    (or (null? ps)
                                                        (and (fx= (vfy (car ps) (fx+ d 1)) 0)
                                                             (ok? (cdr ps))))))
                                           0 1)))))
                              (let closed? ((rs rules))
                                (cond ((null? rs) 0)
                                      ((and (let ok? ((ps (caar rs)))
                                              (or (null? ps) (and (assoc (car ps) derived) (ok? (cdr ps)))))
                                            (not (assoc (cdar rs) derived)))
                                       1)
                                      (else (closed? (cdr rs))))))))
                  (and (fx= res 0)
                       (list 'relational-horn-closure (if hit "true" "false")
                             (string-append "horn-closure(" query ")=" (if hit "true" "false"))
                             0))))))))

;; 2. Acyclic Transitive Strict Partial-Order DAG Solver (fails closed on cycles!)
(def (edvm-try-solve-relational-transitive-order (low : :string))
  (let ((rel (cond ((%rel-has? low " is taller than ") " is taller than ")
                   ((%rel-has? low " is greater than ") " is greater than ")
                   ((%rel-has? low " is older than ") " is older than ")
                   ((%rel-has? low " is faster than ") " is faster than ")
                   ((%rel-has? low " > ") " > ")
                   (else #f))))
    (and rel
         (let ((edges '()) (nodes '()) (query #f)
               (q-rel (if (string=? rel " > ") " > " (substring rel 4 (string-length rel)))))
           (for-each
             (lambda (cl)
               (let ((is-q? (and (or (%rel-has? cl "is ") (%rel-has? cl "does "))
                                 (%rel-has? cl q-rel)
                                 (or (string=? rel " > ") (not (%rel-has? cl rel))))))
                 (cond
                  (is-q?
                   (let ((ps (%rel-split-str cl q-rel)))
                     (when (fx= (length ps) 2)
                       (let ((u (%rel-last-word (car ps))) (v (%rel-first-word (cadr ps))))
                         (when (and (fx> (string-length u) 0) (fx> (string-length v) 0))
                           (set! query (cons u v)))))))
                  ((%rel-has? cl rel)
                   (let ((ps (%rel-split-str cl rel)))
                     (when (fx= (length ps) 2)
                       (let ((u (%rel-last-word (car ps))) (v (%rel-first-word (cadr ps))))
                         (when (and (fx> (string-length u) 0) (fx> (string-length v) 0))
                           (set! edges (cons (cons u v) edges))
                           (unless (member u nodes) (set! nodes (cons u nodes)))
                           (unless (member v nodes) (set! nodes (cons v nodes)))))))))))
             (%rel-split-clauses low))
           (and query (pair? edges)
                (let* ((reach-from
                         (lambda (start)
                           (let bfs ((q (list (cons start (list start)))) (seen '()))
                             (if (null? q) seen
                               (let* ((cur (caar q)) (pth (cdar q)) (nxt (cdr q)) (sn seen))
                                 (for-each
                                   (lambda (e)
                                     (when (and (string=? (car e) cur) (not (assoc (cdr e) sn)))
                                       (let ((np (append pth (list (cdr e)))))
                                         (set! sn (cons (cons (cdr e) np) sn))
                                         (set! nxt (append nxt (list (cons (cdr e) np)))))))
                                   edges)
                                 (bfs nxt sn))))))
                       (has-cycle?
                         (let clp ((ns nodes))
                           (and (pair? ns)
                                (or (and (assoc (car ns) (reach-from (car ns))) #t)
                                    (clp (cdr ns)))))))
                  (if has-cycle?
                    'cycle-rejected
                    (let* ((rmap (reach-from (car query)))
                           (hit  (assoc (cdr query) rmap))
                           ;; When `FormalProofKernelCap.` (Lean 4 FFI) is docked,
                           ;; cross-certify DAG acyclicity & transitive impact set
                           ;; directly through compiled Lean 4 `C3`/`C4` FFI!
                           (pk?  (and (active-formal-proof-kernel-capability) #t))
                           (pk-ok?
                             (if (not pk?)
                               #t
                               (let* ((c3g (map (lambda (n)
                                                  (cons n
                                                        (let elp ((es edges) (ps '()))
                                                          (if (null? es) (reverse ps)
                                                            (if (and (string=? (caar es) n)
                                                                     (not (member (cdar es) ps)))
                                                              (elp (cdr es) (cons (cdar es) ps))
                                                              (elp (cdr es) ps))))))
                                                nodes))
                                      (lin (formal-proof-kernel-linearize-inheritance (car query) c3g))
                                      (imp (formal-proof-kernel-impacted-nodes (list (cdr query)) c3g)))
                                 (and (not (and (pair? lin) (eq? (car lin) 'error)
                                                (pair? (cdr lin)) (fx= (cadr lin) 3)))
                                      (pair? imp) (eq? (car imp) 'ok)
                                      (eq? (and hit #t)
                                           (and (not (string=? (car query) (cdr query)))
                                                (member (car query) (cdr imp)) #t))))))
                           (res  (if (not pk-ok?)
                                   1
                                   (if hit
                                     (let vfy ((xs (cdr hit)))
                                       (if (or (null? xs) (null? (cdr xs))) 0
                                         (if (member (cons (car xs) (cadr xs)) edges) (vfy (cdr xs)) 1)))
                                     (let closed? ((es edges))
                                       (cond ((null? es) 0)
                                             ((and (or (string=? (caar es) (car query))
                                                       (assoc (caar es) rmap))
                                                   (not (assoc (cdar es) rmap)))
                                              1)
                                             (else (closed? (cdr es))))))))
                           (dig  (if (and (fx= res 0) pk?)
                                   (string-append "|leanpk="
                                     (formal-proof-kernel-attest-digest
                                       (string-append "dag:" (car query) ">" (cdr query) "=" (if hit "t" "f"))))
                                   "")))
                      (and (fx= res 0)
                           (list 'relational-transitive-order (if hit "true" "false")
                                 (string-append "transitive-dag(" (car query) ">" (cdr query) ")="
                                                (if hit "true" "false") dig)
                                 0))))))))))

(def (edvm-try-solve-relational-motif (low : :string))
  (or (edvm-try-solve-relational-horn-closure low)
      (edvm-try-solve-relational-transitive-order low)))
