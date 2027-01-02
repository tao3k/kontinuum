;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Property-Based Test Suite for Constitutional Law 34 (`FG-1a..1e`
;;; + `RED-NEG-FG-1..8`): Prefix-Monotonic C4 Causal-Cut LCP Delta Mounting,
;;; Model-Native Grounded Empty-Thought Closure & Defeat-Fenced ORG/GQL
;;; Fact-Skeleton Copula-Bridge OOPP Speculative Drafter.

(import :std/test
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-fact-skeleton-drafter)

(export epistemic-fact-skeleton-drafter-pbt-test)

;; Deterministic synthetic tokenizer for hermetic PBT (zero external model I/O!)
(def (%make-synth-encoder)
  (let ((ht (make-hash-table))
        (next 100))
    (let ((intern! (lambda (w)
                     (or (hash-get ht w)
                         (let ((id next))
                           (set! next (fx+ next 1))
                           (hash-put! ht w id)
                           id)))))
      (lambda (text)
        (let ((n (string-length text))
              (out '()))
          (let lp ((i 0) (st 0))
            (cond
              ((fx>= i n)
               (when (fx> i st)
                 (set! out (cons (intern! (substring text st i)) out)))
               (reverse out))
              ((let ((c (string-ref text i)))
                 (or (char=? c #\space) (char=? c #\:) (char=? c #\,)
                     (char=? c #\;) (char=? c #\newline) (char=? c #\.)))
               (when (fx> i st)
                 (set! out (cons (intern! (substring text st i)) out)))
               (let ((c (string-ref text i)))
                 (unless (char=? c #\space)
                   (set! out (cons (intern! (string c)) out))))
               (lp (fx+ i 1) (fx+ i 1)))
              (else (lp (fx+ i 1) st)))))))))

(def (%tree-valid? (toks : :s32vector) (pars : :s32vector) (n : :fixnum) (cap : :fixnum)) => :boolean
  (and (fx>= n 1)
       (fx<= n cap)
       (fx= (s32vector-ref pars 0) -1)
       (let lp ((i 1))
         (if (fx>= i n)
           #t
           (let ((pi (s32vector-ref pars i))
                 (ti (s32vector-ref toks i)))
             (and (fx>= pi 0)
                  (fx< pi i)
                  (fx>= ti 0)
                  (let dup ((j 1))
                    (cond
                      ((fx>= j i) (lp (fx+ i 1)))
                      ((and (fx= (s32vector-ref pars j) pi)
                            (fx= (s32vector-ref toks j) ti)) #f)
                      (else (dup (fx+ j 1)))))))))))

(def +sample-org-focal+
  (string-append
    "* ACTIVE Reactor Core Baseline Spec [#A]\n"
    ":PROPERTIES:\n"
    ":ID: sec-reactor-spec\n"
    ":TENANT_DOMAIN: tenant-a\n"
    ":END:\n"
    "Verified Reactor Core Baseline: reactor bus voltage is 340 Volts and coolant flow rate is 14.5 mg/s.\n"
    "- Entry 1: airlock gasket torque check nominal.\n"
    "- Entry 2: deck ballast torque check nominal.\n"))

(def epistemic-fact-skeleton-drafter-pbt-test
  (test-suite "Constitutional Law 34: Fact-Seeded OOPP, Empty-Thought & LCP Delta Mount (FG-1a..1e)"

    (test-case "FG-1a & RED-NEG-FG-1/2: Prefix-Monotonic C4 LCP Delta Mount & Digest/Defeat/Epoch Fence"
      (let* ((e0 (make-cut-prefix-entry "sec-a" 1111 1 554 0))
             (e1 (make-cut-prefix-entry "sec-b" 2222 1 1112 1))
             (mounted (list e0 e1)))
        ;; Append delta section -> full prefix reuse (`lcp = 2`, 0 redundant ancestor prefill)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 1111 #f #f)
                       (vector "sec-b" 2222 #f #f)
                       (vector "sec-c" 3333 #f #f))
                 1 require-gdn-slot?: #t)
               => 2)
        ;; Branch switch `[A, B] -> [A, C]` -> reuses `[A]` (`lcp = 1`)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 1111 #f #f)
                       (vector "sec-c" 3333 #f #f))
                 1 require-gdn-slot?: #t)
               => 1)
        ;; RED-NEG-FG-1: Mutated digest breaks LCP fail-closed (`lcp = 0`)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 9999 #f #f)
                       (vector "sec-b" 2222 #f #f))
                 1)
               => 0)
        ;; RED-NEG-FG-2: Defeated or shadowed head breaks LCP (`lcp = 0`)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 1111 #t #f))
                 1)
               => 0)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 1111 #f #t))
                 1)
               => 0)
        ;; Epoch bump breaks LCP (`lcp = 0`)
        (check (fg-compute-lcp-len
                 mounted
                 (list (vector "sec-a" 1111 #f #f))
                 2)
               => 0)
        ;; Missing GDN slot on `e1` backs off cleanly to `e0` (`lcp = 1`)
        (check (fg-compute-lcp-len
                 (list e0 (make-cut-prefix-entry "sec-b" 2222 1 1112 -1))
                 (list (vector "sec-a" 1111 #f #f)
                       (vector "sec-b" 2222 #f #f))
                 1 require-gdn-slot?: #t)
               => 1)))

    (test-case "FG-1b & RED-NEG-FG-3/4: Model-Native Grounded Empty-Thought Closure Fence & Idempotency"
      (let* ((s-think    '(10 11 12 13 14 20 21))
             (s-nothink  '(10 11 12 13 14 20 21 22))
             (gemma-q    '(1 2 3 10 11 12 13 14))
             (raw-role-q '(1 2 3 99 13 14))
             (closed-q   '(1 2 3 10 11 12 13 14 20 21 22))
             (closed-raw '(1 2 3 99 13 14 20 21 22))
             (plain-q    '(1 2 3 40 41)))
        ;; Grounded clean cut + thinking disabled -> exact closure delta `(20 21 22)`!
        (check (fg-empty-thought-closure-delta #t 0 #f s-think s-nothink gemma-q)
               => '(20 21 22))
        ;; Contiguous role-header slice (`["model", nl] = (13 14)`) -> exact closure delta `(20 21 22)`!
        (check (fg-empty-thought-closure-delta #t 0 #f s-think s-nothink raw-role-q)
               => '(20 21 22))
        ;; Idempotent when prompt ALREADY closed (native OR raw role form)!
        (check (fg-empty-thought-closure-delta #t 0 #f s-think s-nothink closed-q)
               => '())
        (check (fg-empty-thought-closure-delta #t 0 #f s-think s-nothink closed-raw)
               => '())
        ;; Plain prompt (non-matching prefix) -> ZERO false positive!
        (check (fg-empty-thought-closure-delta #t 0 #f s-think s-nothink plain-q)
               => '())
        ;; Non-thinking ChatML model (suffix ends right at role header `(13 14)`!) -> ZERO delta!
        (check (fg-empty-thought-closure-delta #t 0 #f '(10 11 12 13 14) '(10 11 12 13 14) gemma-q)
               => '())
        ;; Model whose template closes thinking on both `#t`/`#f` (`s-think == s-nothink` with tail `(20 21 22)`):
        ;; still emits exact closure delta `(20 21 22)` when prompt stops at role header `(13 14)`!
        (check (fg-empty-thought-closure-delta #t 0 #f s-nothink s-nothink raw-role-q)
               => '(20 21 22))
        ;; RED-NEG-FG-3: `enable-thinking? = #t` -> FAIL CLOSED!
        (check (fg-empty-thought-closure-delta #t 0 #t s-think s-nothink gemma-q)
               => '())
        ;; RED-NEG-FG-4: `stale-in-cut > 0` or `cut-admitted? = #f` -> FAIL CLOSED!
        (check (fg-empty-thought-closure-delta #t 1 #f s-think s-nothink gemma-q)
               => '())
        (check (fg-empty-thought-closure-delta #f 0 #f s-think s-nothink gemma-q)
               => '())))

    (test-case "FG-1c..1e & RED-NEG-FG-5..8: Defeat-Fenced Fact-Skeleton, Copula-Bridge, Tree Safety & Maxwell Circuit"
      (let* ((enc   (%make-synth-encoder))
             (drv   (create-epistemic-fact-skeleton-drafter
                      active-tenant: "tenant-a" has-rec?: #t has-moe?: #f))
             (toks  (make-s32vector 16 0))
             (pars  (make-s32vector 16 -1)))
        ;; RED-NEG-FG-5: Defeated, shadowed, foreign-tenant, and non-focal nodes rejected!
        (check (epistemic-fact-skeleton-index-focal-node! drv "tenant-b" #t #f #f +sample-org-focal+ enc) => #f)
        (check (epistemic-fact-skeleton-index-focal-node! drv "tenant-a" #t #t #f +sample-org-focal+ enc) => #f)
        (check (epistemic-fact-skeleton-index-focal-node! drv "tenant-a" #t #f #t +sample-org-focal+ enc) => #f)
        (check (epistemic-fact-skeleton-index-focal-node! drv "tenant-a" #f #f #f +sample-org-focal+ enc) => #f)
        (check (epistemic-fact-skeleton-drafter-n-facts drv) => 0)
        ;; Admit clean focal node -> extracts 2 clauses (`340 Volts`, `14.5 mg/s`), skipping `:PROPERTIES:` & `- Entry`!
        (check (epistemic-fact-skeleton-index-focal-node! drv "tenant-a" #t #f #f +sample-org-focal+ enc) => #t)
        (check (epistemic-fact-skeleton-drafter-n-facts drv) => 2)
        ;; Mode 1 (Turn-0): proposes multi-branch tree (`|V| <= 8` on GDN, strictly valid!)
        (let ((colon (car (enc ":"))))
          (let-values (((n1 br1 src1) (epistemic-fact-skeleton-propose-tree! drv colon toks pars 16)))
            (check (eq? src1 'fact-skeleton-turn0) => #t)
            (check (fx> n1 2) => #t)
            (check (fx<= n1 8) => #t)
            (check (fx>= br1 1) => #t)
            (check (%tree-valid? toks pars n1 8) => #t)))
        ;; Simulate committed `"Reactor bus voltage:"` (`n-acc = 4` -> hit resets miss-streak!)
        (let* ((lead (enc "Reactor bus voltage:"))
               (lsv  (make-s32vector (length lead) 0)))
          (let lp ((xs lead) (i 0))
            (when (pair? xs) (s32vector-set! lsv i (car xs)) (lp (cdr xs) (fx+ i 1))))
          (epistemic-fact-skeleton-observe-committed! drv lsv (s32vector-length lsv))
          ;; Mode 2 (Copula-Bridge on `:` after `voltage`): proposes `" 340 Volts"`!
          (let ((colon (car (enc ":"))))
            (let-values (((n2 _br2 src2) (epistemic-fact-skeleton-propose-tree! drv colon toks pars 8)))
              (check (eq? src2 'fact-skeleton-copula) => #t)
              (check (fx> n2 2) => #t)
              (check (%tree-valid? toks pars n2 8) => #t))))
        ;; Simulate committed `" 340 Volts;"` -> marks Fact 0 emitted!
        (let* ((v0  (enc " 340 Volts;"))
               (vsv (make-s32vector (length v0) 0)))
          (let lp ((xs v0) (i 0))
            (when (pair? xs) (s32vector-set! vsv i (car xs)) (lp (cdr xs) (fx+ i 1))))
          (epistemic-fact-skeleton-observe-committed! drv vsv (s32vector-length vsv))
          ;; Mode 3 (Next un-emitted fact on `;`): proposes Fact 1 (`14.5 mg/s` / `coolant flow rate:`)!
          (let ((semi (car (enc ";"))))
            (let-values (((n3 _br3 src3) (epistemic-fact-skeleton-propose-tree! drv semi toks pars 8)))
              (check (eq? src3 'fact-skeleton-next) => #t)
              (check (fx> n3 2) => #t)
              (check (%tree-valid? toks pars n3 8) => #t))))
        ;; RED-NEG-FG-8: Two consecutive misses (`n-acc = 1`) trip Maxwell's Demon circuit-breaker!
        (epistemic-fact-skeleton-begin-turn! drv)
        (let ((colon (car (enc ":")))
              (miss1 (s32vector 999)))
          (epistemic-fact-skeleton-propose-tree! drv colon toks pars 8)
          (epistemic-fact-skeleton-observe-committed! drv miss1 1)
          (check (epistemic-fact-skeleton-drafter-circuit-open? drv) => #f)
          (epistemic-fact-skeleton-propose-tree! drv colon toks pars 8)
          (epistemic-fact-skeleton-observe-committed! drv miss1 1)
          (check (epistemic-fact-skeleton-drafter-circuit-open? drv) => #t)
          (let-values (((n4 _br4 src4) (epistemic-fact-skeleton-propose-tree! drv colon toks pars 8)))
            (check n4 => 1)
            (check (eq? src4 'none) => #t)))))))
