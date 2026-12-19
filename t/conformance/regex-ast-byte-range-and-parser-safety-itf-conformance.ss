;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/regex_ast_byte_range_and_parser_safety_spec.qnt`
;;; to REAL `compiler/contract-decoder/regex-ast.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/compiler/contract-decoder/regex-ast)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (ranges-safe-json? rs)
  (let lp ((xs rs))
    (if (null? xs)
      #t
      (let ((lo (caar xs)) (hi (cdar xs)))
        (and (fx>= lo 32) (fx<= hi 126)
             (not (and (fx<= lo 34) (fx>= hi 34)))
             (not (and (fx<= lo 92) (fx>= hi 92)))
             (lp (cdr xs)))))))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((js  (eq? (jref st "jsonSafe") #t))
                   (lo  (itf-int (jref st "lastByteLo")))
                   (hi  (itf-int (jref st "lastByteHi")))
                   (mn  (itf-int (jref st "lastMinRepeat")))
                   (mx  (itf-int (jref st "lastMaxRepeat")))
                   (unsafe? (eq? (jref st "unsafeLeak") #t))
                   (norm (normalize-ranges (list (cons lo hi))))
                   (rep  (re-repeat (re-byte lo) mn mx)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-norm-single norm (list (cons lo hi)))
              (when js (assert-true! 'itf-json-safe (ranges-safe-json? norm)))
              (assert-true! 'itf-repeat-pair (pair? rep))))
          states)))))

(def (run-boundary-probes!)
  ;; 1. Sorting & dedup-sorted-fixnums (including leading -1 sentinel bug!)
  ;; Test multi-element sort first so inverted base-case mutants fail fast via assertion instead of recursing on empty lists.
  (assert-eq! 'sort-multi (sort-list '(5 1 4 1 3 2) fx<) '(1 1 2 3 4 5))
  (assert-eq! 'sort-empty (sort-list '() fx<) '())
  (assert-eq! 'sort-one   (sort-list '(7) fx<) '(7))
  (assert-eq! 'dedup-neg1 (dedup-sorted-fixnums '(-1 -1 0 1 1 2)) '(-1 0 1 2))
  (assert-eq! 'dedup-empty (dedup-sorted-fixnums '()) '())
  (assert-eq! 'utf8-bytes (string->utf8-bytes "AB") '(65 66))

  ;; 2. canonical-json-string & %hget
  (assert-eq! 'cjson-bools (list (canonical-json-string #t) (canonical-json-string #f) (canonical-json-string (void)))
              '("true" "false" "null"))
  (assert-eq! 'cjson-list (canonical-json-string (list 1 "a" #t)) "[1,\"a\",true]")
  (assert-eq! 'cjson-hash (canonical-json-string (hash ("b" 2) ("a" 1))) "{\"a\":1,\"b\":2}")
  (assert-true! 'cjson-nan-rejects (raises? (lambda () (canonical-json-string +nan.0))))
  (assert-true! 'cjson-inf-rejects (raises? (lambda () (canonical-json-string +inf.0))))
  (assert-true! 'cjson-ninf-rejects (raises? (lambda () (canonical-json-string -inf.0))))
  (assert-eq! 'hget-hit (let ((h (hash ("k" 42)))) (%hget h "k")) 42)
  (assert-eq! 'hget-miss (let ((h (hash ("k" 42)))) (%hget h "missing")) #f)
  (assert-eq! 'hget-nonhash (%hget '(not-a-hash) "k") #f)

  ;; 3. Byte-range algebra: normalize, invert, intersect
  (assert-eq! 'norm-merge (normalize-ranges '((10 . 20) (5 . 9) (21 . 25) (30 . 28) (-5 . 2) (250 . 300)))
              '((0 . 2) (5 . 25) (250 . 255)))
  (assert-eq! 'inv-full (invert-ranges '((0 . 255))) '())
  (assert-eq! 'inv-mid  (invert-ranges '((10 . 20))) '((0 . 9) (21 . 255)))
  (assert-eq! 'inv-empty (invert-ranges '()) '((0 . 255)))
  (assert-eq! 'inter-hit (intersect-ranges '((0 . 10) (20 . 30)) '((5 . 25))) '((5 . 10) (20 . 25)))
  (assert-eq! 'inter-disjoint (intersect-ranges '((0 . 5)) '((6 . 10))) '())

  ;; 4. AST constructors: re-byte, re-repeat, re-seq, re-alt, re-star/plus/opt, re-literal
  (assert-eq! 're-byte-0   (re-byte 0) '(ranges ((0 . 0))))
  (assert-eq! 're-byte-255 (re-byte 255) '(ranges ((255 . 255))))
  (assert-true! 're-byte-neg-rejects (raises? (lambda () (re-byte -1))))
  (assert-true! 're-byte-256-rejects (raises? (lambda () (re-byte 256))))
  (assert-eq! 're-seq-empty (re-seq (re-empty)) '(empty))
  (assert-eq! 're-alt-empty (re-alt) '(empty))
  (assert-eq! 're-star-empty (re-star (re-empty)) '(empty))
  (assert-eq! 're-plus-empty (re-plus (re-empty)) '(empty))
  (assert-eq! 're-opt-empty  (re-opt (re-empty)) '(empty))
  (assert-eq! 're-lit-empty  (re-literal "") '(empty))
  (assert-true! 're-lit-hi (pair? (re-literal "hi")))
  (assert-true! 're-rep-0-64 (pair? (re-repeat (re-byte 65) 0 64)))
  (assert-true! 're-rep-open (pair? (re-repeat (re-byte 65) 2 #f)))
  (assert-true! 're-rep-neg-min-rejects (raises? (lambda () (re-repeat (re-byte 65) -1 2))))
  (assert-true! 're-rep-max-lt-min-rejects (raises? (lambda () (re-repeat (re-byte 65) 4 2))))
  (assert-true! 're-rep-gt64-min-rejects (raises? (lambda () (re-repeat (re-byte 65) 65 #f))))
  (assert-true! 're-rep-gt64-max-rejects (raises? (lambda () (re-repeat (re-byte 65) 1 65))))

  ;; 5. parse-regex-string: JSON-safe clamping closes quote/backslash/newline bypasses!
  (let ((cls-ast (parse-regex-string "[a-z\"\\\\\\n]" #t))
        (lit-q   (parse-regex-string "\"" #t))
        (lit-bs  (parse-regex-string "\\\\" #t))
        (lit-nl  (parse-regex-string "\\n" #t))
        (dot-ast (parse-regex-string "." #t))
        (neg-ast (parse-regex-string "[^0-9]" #t)))
    (assert-eq! 'cls-tag (car cls-ast) 'ranges)
    (assert-true! 'cls-json-safe (ranges-safe-json? (cadr cls-ast)))
    (assert-eq! 'lit-q-clamped (cadr lit-q) '())
    (assert-eq! 'lit-bs-clamped (cadr lit-bs) '())
    (assert-eq! 'lit-nl-clamped (cadr lit-nl) '())
    (assert-true! 'dot-json-safe (ranges-safe-json? (cadr dot-ast)))
    (assert-true! 'neg-json-safe (ranges-safe-json? (cadr neg-ast))))

  ;; Valid regex forms + malformed rejections
  (assert-true! 'parse-group (pair? (parse-regex-string "^(?:ab|cd){1,3}\\d+\\w*\\s?$" #t)))
  (assert-true! 'parse-exact-rep (pair? (parse-regex-string "a{3}" #f)))
  (assert-true! 'parse-open-rep (pair? (parse-regex-string "a{2,}" #f)))
  (assert-true! 'parse-dangling-bs-rejects (raises? (lambda () (parse-regex-string "abc\\"))))
  (assert-true! 'parse-unterm-cc-rejects (raises? (lambda () (parse-regex-string "[abc"))))
  (assert-true! 'parse-unmatched-lp-rejects (raises? (lambda () (parse-regex-string "(abc"))))
  (assert-true! 'parse-trailing-rp-rejects (raises? (lambda () (parse-regex-string "abc)"))))
  (assert-true! 'parse-inverted-range-rejects (raises? (lambda () (parse-regex-string "[z-a]"))))
  (assert-true! 'parse-class-range-endpoint-rejects (raises? (lambda () (parse-regex-string "[a-\\d]"))))
  (assert-true! 'parse-rep-cap-rejects (raises? (lambda () (parse-regex-string "a{65}"))))
  (assert-true! 'parse-rep-huge-overflow-rejects (raises? (lambda () (parse-regex-string "a{99999999999999999999}"))))
  (assert-true! 'parse-rep-inv-rejects (raises? (lambda () (parse-regex-string "a{5,2}"))))
  (emit-refute-probe! "boundary" "regex-ast-byte-range-and-parser-safety:byte-range-repeat-cap-and-json-safe-clamping"))

(def (run-concurrency-probes!)
  (let ((threads
         (let lp ((i 0) (acc '()))
           (if (fx>= i 8)
             acc
             (lp (fx+ i 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let jlp ((j 0))
                         (when (fx< j 40)
                           (let* ((ast (parse-regex-string "^(?:[a-z0-9\"\\\\]+|\\d{1,4})$" #t))
                                  (js  (canonical-json-string (hash ("k" j) ("ok" #t))))
                                  (dd  (dedup-sorted-fixnums '(-1 -1 0 2 2 5))))
                             (assert-true! 'conc-ast (pair? ast))
                             (assert-true! 'conc-js (string? js))
                             (assert-eq! 'conc-dd dd '(-1 0 2 5))
                             (assert-true! 'conc-re-byte-bad (raises? (lambda () (re-byte 256))))
                             (assert-true! 'conc-nan-bad (raises? (lambda () (canonical-json-string +nan.0)))))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "regex-ast-byte-range-and-parser-safety:concurrent-8thread-regex-parse-and-json-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (unsafe? (eq? (jref st "unsafeLeak") #t))
               (hi (itf-int (jref st "lastByteHi")))
               (mn (itf-int (jref st "lastMinRepeat"))))
          (when (or unsafe? (fx> hi 255) (fx< mn 0))
            (let ((q-clamped (null? (cadr (parse-regex-string "\"" #t))))
                  (oob-b     (raises? (lambda () (re-byte hi))))
                  (neg-r     (raises? (lambda () (re-repeat (re-byte 65) mn 4)))))
              (when (and q-clamped oob-b neg-r)
                (emit-refute-probe! "backward-refute" "regex-ast-byte-range-and-parser-safety:attack:json-safe-quote-leak-or-oob-repeat-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED hi=" hi " mn=" mn)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (run-boundary-probes!)
    (for-each replay-one-itf-trace! (cdr args))
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (run-boundary-probes!)
    (for-each replay-one-itf-trace! args)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi regex-ast-byte-range-and-parser-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
