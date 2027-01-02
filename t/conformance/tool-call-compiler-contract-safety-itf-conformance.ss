;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/tool_call_compiler_contract_safety_spec.qnt` to
;;; REAL `compiler/contract-decoder/tool-call-compiler.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        :tao3k/kontinuum/compiler/contract-decoder/dfa-compiler
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (make-tool-def name desc)
  (hash ("type" "function")
        ("function" (hash ("name" name)
                          ("description" desc)
                          ("parameters"
                           (hash ("type" "object")
                                 ("properties" (hash ("city" (hash ("type" "string")))))
                                 ("required" (list "city"))))))))

(def (make-tools-n n)
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      (reverse acc)
      (lp (fx+ i 1)
          (cons (make-tool-def (string-append "fn_" (number->string i))
                               (string-append "desc " (number->string i)))
                acc)))))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((m-str (jstr st "mode"))
                   (par?  (eq? (jref st "parallel") #t))
                   (nt    (itf-int (jref st "declaredCount")))
                   (unsafe? (eq? (jref st "unsafeDispatch") #t))
                   (tools (make-tools-n nt))
                   (tc    (if (equal? m-str "forced")
                            (hash ("type" "function") ("function" (hash ("name" "fn_0"))))
                            m-str))
                   (spec  (parse-openai-tools-spec
                            (hash ("tools" tools)
                                  ("tool_choice" tc)
                                  ("parallel_tool_calls" par?)))))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-true! 'itf-spec-ok (tool-call-spec? spec))
              (assert-eq! 'itf-par-match (tool-call-spec-parallel? spec) par?)
              (assert-eq! 'itf-names-len (length (tool-call-spec-tool-names spec)) nt)
              (if (equal? m-str "none")
                (assert-eq! 'itf-none-ignores
                            (extract-openai-tool-calls spec "r0" "{\"name\":\"fn_0\",\"arguments\":{\"city\":\"Paris\"}}")
                            #f)
                (let ((calls (extract-openai-tool-calls
                               spec "r0" "{\"name\":\"fn_0\",\"arguments\":{\"city\":\"Paris\"}}")))
                  (assert-true! 'itf-extract-ok (and (list? calls) (fx= (length calls) 1)))))))
          states)))))

(def (run-boundary-probes!)
  (reset-tool-call-compiler-fault-count!)
  (assert-eq! 'fault-reset (tool-call-compiler-fault-count) 0)

  ;; 1. Empty / missing tools & tool_choice validation
  (assert-eq! 'no-tools-returns-false (parse-openai-tools-spec (hash)) #f)
  (assert-eq! 'empty-tools-auto-false (parse-openai-tools-spec (hash ("tools" '()) ("tool_choice" "auto"))) #f)
  (assert-eq! 'empty-tools-none-false (parse-openai-tools-spec (hash ("tools" '()) ("tool_choice" "none"))) #f)
  (assert-true! 'empty-tools-req-rejects
                (raises? (lambda () (parse-openai-tools-spec (hash ("tools" '()) ("tool_choice" "required"))))))
  (assert-true! 'non-list-tools-rejects
                (raises? (lambda () (parse-openai-tools-spec (hash ("tools" "bad"))))))
  (assert-true! 'non-hash-entry-rejects
                (raises? (lambda () (parse-openai-tools-spec (hash ("tools" (list 123)))))))
  (assert-true! 'bad-tool-type-rejects
                (raises? (lambda () (parse-openai-tools-spec
                                      (hash ("tools" (list (hash ("type" "code_interpreter")
                                                                 ("function" (hash ("name" "f")))))))))))
  (assert-true! 'empty-name-rejects
                (raises? (lambda () (parse-openai-tools-spec
                                      (hash ("tools" (list (hash ("type" "function")
                                                                 ("function" (hash ("name" "")))))))))))
  ;; Hardened: non-object parameters, duplicate tool names, non-boolean parallel_tool_calls
  (assert-true! 'non-hash-params-rejects
                (raises? (lambda () (parse-openai-tools-spec
                                      (hash ("tools" (list (hash ("type" "function")
                                                                 ("function" (hash ("name" "f")
                                                                                   ("parameters" "not-an-object")))))))))))
  (assert-true! 'dup-tool-name-rejects
                (raises? (lambda () (parse-openai-tools-spec
                                      (hash ("tools" (list (make-tool-def "dup" "a")
                                                           (make-tool-def "dup" "b"))))))))
  (assert-true! 'non-bool-parallel-rejects
                (raises? (lambda () (parse-openai-tools-spec
                                      (hash ("tools" (list (make-tool-def "f" "a")))
                                            ("parallel_tool_calls" "yes"))))))

  ;; 2. tool_choice modes & DFA response-format compilation
  (let* ((tools (list (make-tool-def "get_weather" "weather")
                      (make-tool-def "lookup_order" "order")))
         (s-none   (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "none"))))
         (s-auto   (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "auto"))))
         (s-req    (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "required"))))
         (s-req-p  (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "required") ("parallel_tool_calls" #t))))
         (s-forced (parse-openai-tools-spec
                     (hash ("tools" tools)
                           ("tool_choice" (hash ("type" "function")
                                                ("function" (hash ("name" "get_weather"))))))))
         (s-forc-p (parse-openai-tools-spec
                     (hash ("tools" tools)
                           ("parallel_tool_calls" #t)
                           ("tool_choice" (hash ("type" "function")
                                                ("function" (hash ("name" "get_weather")))))))))
    (assert-eq! 'mode-none (tool-call-spec-mode s-none) 'none)
    (assert-eq! 'mode-auto (tool-call-spec-mode s-auto) 'auto)
    (assert-eq! 'mode-req  (tool-call-spec-mode s-req)  'required)
    (assert-eq! 'mode-forc (tool-call-spec-mode s-forced) 'forced)
    (assert-eq! 'forced-name (tool-call-spec-forced-name s-forced) "get_weather")
    (assert-eq! 'none-no-dfa (tool-call-spec-dfa-rf-spec s-none) #f)
    (assert-eq! 'auto-no-dfa (tool-call-spec-dfa-rf-spec s-auto) #f)
    (assert-true! 'req-has-dfa (response-format-spec? (tool-call-spec-dfa-rf-spec s-req)))
    (assert-true! 'req-par-has-dfa (response-format-spec? (tool-call-spec-dfa-rf-spec s-req-p)))
    (assert-true! 'forc-has-dfa (response-format-spec? (tool-call-spec-dfa-rf-spec s-forced)))
    (assert-true! 'forc-par-has-dfa (response-format-spec? (tool-call-spec-dfa-rf-spec s-forc-p)))
    ;; COW prefix invariance & non-empty description emission into prompt text
    (assert-eq! 'cow-prompt-equal (tool-call-spec-tools-prompt-text s-none)
                (tool-call-spec-tools-prompt-text s-auto))
    (assert-true! 'prompt-includes-desc
                  (let ((pt (tool-call-spec-tools-prompt-text s-auto)))
                    (and (string? pt) (string-contains pt "- get_weather: weather") #t)))
    ;; Invalid tool_choice rejected
    (assert-true! 'bad-tc-str-rejects
                  (raises? (lambda () (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "bogus"))))))
    (assert-true! 'bad-tc-type-rejects
                  (raises? (lambda () (parse-openai-tools-spec
                                        (hash ("tools" tools)
                                              ("tool_choice" (hash ("type" "other") ("name" "get_weather"))))))))
    (assert-true! 'undeclared-forced-rejects
                  (raises? (lambda () (parse-openai-tools-spec
                                        (hash ("tools" tools)
                                              ("tool_choice" (hash ("type" "function")
                                                                   ("function" (hash ("name" "ghost"))))))))) )

    ;; 3. Extraction: tagged multi-call, raw JSON object, parallel array (<= 4), forced mismatch, bad args, >4 array, non-parallel required array
    (let ((multi (extract-openai-tool-calls
                   s-auto "rq1"
                   "hi <tool_call>{\"name\":\"get_weather\",\"arguments\":{\"city\":\"Tokyo\"}}</tool_call>\n<tool_call>{\"name\":\"lookup_order\",\"arguments\":{\"id\":7}}</tool_call>")))
      (assert-true! 'multi-tag-2 (and (list? multi) (fx= (length multi) 2)))
      (assert-eq! 'multi-id0 (hash-ref (car multi) "id") "call_rq1_0")
      (assert-eq! 'multi-id1 (hash-ref (cadr multi) "id") "call_rq1_1"))
    ;; Forced rejects other declared tool
    (assert-eq! 'forced-rejects-other
                (extract-openai-tool-calls s-forced "rq2" "{\"name\":\"lookup_order\",\"arguments\":{}}")
                #f)
    ;; Undeclared tool rejected
    (assert-eq! 'undeclared-rejected
                (extract-openai-tool-calls s-auto "rq3" "{\"name\":\"drop_table\",\"arguments\":{}}")
                #f)
    ;; Non-object/non-string arguments rejected (hardened)
    (assert-eq! 'scalar-args-rejected
                (extract-openai-tool-calls s-auto "rq4" "{\"name\":\"get_weather\",\"arguments\":42}")
                #f)
    ;; Parallel array of 2 accepted when parallel? = #t, rejected when required + parallel? = #f
    (let ((arr2 "[{\"name\":\"get_weather\",\"arguments\":{\"city\":\"A\"}},{\"name\":\"lookup_order\",\"arguments\":{\"city\":\"B\"}}]"))
      (assert-true! 'par-req-accepts-arr2 (fx= (length (extract-openai-tool-calls s-req-p "rq5" arr2)) 2))
      (assert-eq! 'nonpar-req-rejects-arr2 (extract-openai-tool-calls s-req "rq6" arr2) #f))
    ;; Parallel array of 5 (> maxItems 4) rejected fail-closed
    (let ((arr5 "[{\"name\":\"get_weather\",\"arguments\":{}},{\"name\":\"get_weather\",\"arguments\":{}},{\"name\":\"get_weather\",\"arguments\":{}},{\"name\":\"get_weather\",\"arguments\":{}},{\"name\":\"get_weather\",\"arguments\":{}}]"))
      (assert-eq! 'excess-par-5-rejected (extract-openai-tool-calls s-req-p "rq7" arr5) #f))
    ;; Malformed JSON increments atomic fault counter
    (let ((f0 (tool-call-compiler-fault-count)))
      (assert-eq! 'bad-json-false (extract-openai-tool-calls s-auto "rq8" "{broken json") #f)
      (assert-eq! 'fault-inc (tool-call-compiler-fault-count) (fx+ f0 1)))
    ;; Single tool required mode (no anyOf wrapper)
    (let ((s-single (parse-openai-tools-spec (hash ("tools" (list (make-tool-def "only_fn" "")))
                                                   ("tool_choice" "required")))))
      (assert-true! 'single-req-dfa (response-format-spec? (tool-call-spec-dfa-rf-spec s-single)))))
  (emit-refute-probe! "boundary" "tool-call-compiler-contract-safety:unique-tools-bounded-parallel-and-modes"))

(def (run-concurrency-probes!)
  (reset-tool-call-compiler-fault-count!)
  (let* ((tools (list (make-tool-def "get_weather" "weather")
                      (make-tool-def "lookup_order" "order")))
         (spec (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "required") ("parallel_tool_calls" #t))))
         (threads
          (let lp ((i 0) (acc '()))
            (if (fx>= i 8)
              acc
              (lp (fx+ i 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let jlp ((j 0))
                          (when (fx< j 25)
                            (let ((ok  (extract-openai-tool-calls
                                         spec "c"
                                         "[{\"name\":\"get_weather\",\"arguments\":{\"city\":\"NYC\"}}]"))
                                  (bad (extract-openai-tool-calls spec "c" "{not_json")))
                              (assert-true! 'conc-ok (and (list? ok) (fx= (length ok) 1)))
                              (assert-eq! 'conc-bad bad #f))
                            (jlp (fx+ j 1))))))
                    acc))))))
    (for-each thread-join! threads)
    (assert-eq! 'conc-fault-total (tool-call-compiler-fault-count) 200))
  (emit-refute-probe! "concurrency" "tool-call-compiler-contract-safety:concurrent-8thread-parse-extract-and-fault-storm"))

(def (run-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (tools (list (make-tool-def "get_weather" "weather")
                      (make-tool-def "lookup_order" "order")))
         (s-req (parse-openai-tools-spec (hash ("tools" tools) ("tool_choice" "required")))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (ec (itf-int (jref st "extractedCount")))
               (unsafe? (eq? (jref st "unsafeDispatch") #t)))
          (when (or unsafe? (fx> ec 4))
            ;; Verify REAL production code rejects BOTH duplicate tool names AND >4 parallel array / non-parallel array
            (let ((dup-rej? (raises? (lambda () (parse-openai-tools-spec
                                                  (hash ("tools" (list (make-tool-def "get_weather" "a")
                                                                       (make-tool-def "get_weather" "b"))))))))
                  (arr-res  (extract-openai-tool-calls
                              s-req "atk"
                              "[{\"name\":\"get_weather\",\"arguments\":{}},{\"name\":\"lookup_order\",\"arguments\":{}}]")))
              (when (and dup-rej? (eq? arr-res #f))
                (emit-refute-probe! "backward-refute" "tool-call-compiler-contract-safety:attack:duplicate-tool-or-unbounded-parallel-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED ec=" ec)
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
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi tool-call-compiler-contract-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
