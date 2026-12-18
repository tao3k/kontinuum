;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/wire/http-json.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/wire/http-json)

(include "conformance-funflow-runner.ss")

(def %p8-sample-msgs
  (list (hash ("role" "developer") ("content" "be concise"))
        (hash ("role" "user") ("content" (list (hash ("type" "text") ("text" "hello")))))
        (hash ("role" "assistant")
              ("content" "")
              ("tool_calls" (list (hash ("function" (hash ("name" "ping") ("arguments" "{}")))))))
        (hash ("role" "tool") ("content" "pong"))))

(.def (ServerWireHttpJsonSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-wire-http-json-safety"
  source-path:          "server/wire/http-json.ss"
  boundary-probe-id:    "server-wire-http-json-safety:bounds"
  concurrency-probe-id: "server-wire-http-json-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO facade & string / stop-sequence helpers
    (cf-assert-true!  "sealed"    (http-json-wire-sealed?))
    (cf-assert-true!  "facade"    (object? HttpJsonWire.))
    (cf-assert-true!  "contains1" (string-contains? "hello world" "world"))
    (cf-assert-true!  "contains0" (string-contains? "abc" ""))
    (cf-assert-false! "containsn" (string-contains? "ab" "abcd"))
    (cf-assert-true!  "prefix1"   (string-prefix? "kontinuum-v2" "kont"))
    (cf-assert-false! "prefix0"   (string-prefix? "hi" "hello"))
    (cf-assert-true!  "suffix1"   (string-suffix? "kontinuum-v2" "-v2"))
    (cf-assert-false! "suffix0"   (string-suffix? "hi" "hello"))

    ;; Stop sequences (string, capped >4 list, empty, non-hash) & trimming
    (cf-assert-true! "stops-str"  (equal? (parse-stop-sequences (hash ("stop" "END"))) '("END")))
    (cf-assert-true! "stops-cap4" (equal? (parse-stop-sequences (hash ("stop" '("a" "" "b" "c" "d" "e")))) '("a" "b" "c" "d")))
    (cf-assert-true! "stops-nil"  (null? (parse-stop-sequences 'not-a-hash)))
    (cf-assert-eq!   "stop-idx"   (find-earliest-stop-index "abcSTOPdefEND" '("END" "STOP")) 3)
    (cf-assert-false! "stop-none" (find-earliest-stop-index "abcdef" '("XYZ")))
    (cf-assert-true! "trim-ok"    (string=? (trim-at-stop-sequences "abcSTOPdef" '("STOP")) "abc"))
    (cf-assert-true! "trim-empty" (string=? (trim-at-stop-sequences "abc" '()) "abc"))

    ;; Salted vs unsalted FNV-1a hashes
    (let ((h0 (hash-bytes-fnv1a #(1 2 3 4)))
          (h1 (hash-bytes-fnv1a-salted #(1 2 3 4) "prod-a"))
          (h2 (hash-bytes-fnv1a-salted #(1 2 3 4) "prod-b")))
      (cf-assert-true! "fnv-pos"  (> h0 0))
      (cf-assert-true! "fnv-salt" (not (= h1 h2))))

    ;; 2. Strict RFC-8259 JSON validation & atomic fault counter accounting
    (reset-http-json-fault-count!)
    (cf-assert-eq!    "fc-0"     (http-json-fault-count) 0)
    (cf-assert-true!  "json-ok"  (strict-json-object-valid? "{\"a\":1}"))
    (cf-assert-eq!    "fc-still" (http-json-fault-count) 0)
    (cf-assert-false! "json-arr" (strict-json-object-valid? "[1,2]"))
    (cf-assert-false! "json-bad" (strict-json-object-valid? "{broken"))
    (cf-assert-true!  "fc-inc"   (>= (http-json-fault-count) 1))
    (reset-http-json-fault-count!)
    (cf-assert-eq!    "fc-rst"   (http-json-fault-count) 0)
    (cf-assert-eq!    "jget-ok"  (json-get (hash ("k" 7)) "k") 7)
    (cf-assert-false! "jget-no"  (json-get 'bad "k"))

    ;; 3. Atomic-COW dialect & gen-suffix registries + fail-closed empty arch-key
    (cf-assert-true! "empty-arch-err"
      (cf-rejects-error? (lambda () (register-chat-dialect! "" +chat-dialect-chatml+))))
    (let ((custom (make-chat-dialect "custom-w65" "<BOS>" "[" "]\n" "</T>\n" "tool" "<R>" "</R>")))
      (register-chat-dialect! "custom-w65" custom)
      (cf-assert-true! "res-custom" (string=? (chat-dialect-name (resolve-chat-dialect "custom-w65")) "custom-w65")))
    (cf-assert-true! "res-fallback" (string=? (chat-dialect-name (resolve-chat-dialect "")) "chatml"))
    (cf-assert-true! "res-llama3"   (string=? (chat-dialect-name (resolve-chat-dialect "llama3")) "llama3"))
    (cf-assert-true! "sfx-qwen35"   (string-contains? (resolve-chat-dialect-gen-suffix "qwen35") "<think>"))
    (cf-assert-true! "sfx-chatml"   (string=? (resolve-chat-dialect-gen-suffix "chatml") ""))

    ;; 4. Chat prompt formatting (developer->system, tools-block, tool_calls, tool response, qwen35 suffix)
    (let ((p-q35 (format-chat-prompt %p8-sample-msgs "TOOLS_SPEC" "qwen35"))
          (p-l3  (format-chat-prompt %p8-sample-msgs "TOOLS_SPEC" "llama3")))
      (cf-assert-true!  "fmt-sys"   (string-contains? p-q35 "<|im_start|>system\nbe concise\n\nTOOLS_SPEC"))
      (cf-assert-false! "fmt-nomatch" (string-contains? p-q35 "<|NONEXISTENT|>"))
      (cf-assert-true!  "fmt-tc"    (string-contains? p-q35 "{\"name\":\"ping\",\"arguments\":{}}"))
      (cf-assert-true! "fmt-tr"    (string-contains? p-q35 "<tool_response>\npong\n</tool_response>"))
      (cf-assert-true! "fmt-sfx"   (string-suffix?   p-q35 "<think>\n\n</think>\n\n"))
      (cf-assert-true! "fmt-l3bos" (string-prefix?   p-l3  "<|begin_of_text|>"))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (http-json-wire-sealed?))
    (cf-assert-true! "p8-json"   (strict-json-object-valid? "{\"ok\":true}"))
    (let ((arch (if (fx= (fxmodulo (fx+ wid iter) 2) 0) "qwen35" "llama3")))
      (let ((p (format-chat-prompt %p8-sample-msgs #f arch)))
        (cf-assert-true! "p8-fmt" (fx> (string-length p) 20)))))

  check-state!:
  (lambda (st tag)
    (let ((fa    (cf-state-int  st "faultsAccounted"))
          (bad?  (cf-state-bool st "silentFaultOrEmptyDialectObserved"))
          (seal? (cf-state-bool st "httpWireSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-true!  (string-append tag ":fa-nonneg") (fx>= fa 0))
      (cf-assert-false! (string-append tag ":no-bad") bad?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (http-json-wire-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! ServerWireHttpJsonSafetySpec. args))
