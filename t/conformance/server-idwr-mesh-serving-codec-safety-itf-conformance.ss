;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `server/http-plane/features/cluster-gateway/standard-serving-codec.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec)

(include "conformance-funflow-runner.ss")

(.def (ServerIdwrMeshServingCodecSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "server-idwr-mesh-serving-codec-safety"
  source-path:          "server/http-plane/features/cluster-gateway/standard-serving-codec.ss"
  boundary-probe-id:    "server-idwr-mesh-serving-codec-safety:bounds"
  concurrency-probe-id: "server-idwr-mesh-serving-codec-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Seal, limits, and O(1) deprecation route count
    (cf-assert-true! "codec-sealed" (standard-serving-codec-sealed?))
    (cf-assert-eq!   "depr-count"   (standard-deprecation-route-count) 7)
    (cf-assert-eq!   "max-toks"     +standard-max-output-tokens+ 32768)
    (cf-assert-eq!   "max-prompt"   +standard-max-prompt-bytes+ 262144)
    (cf-assert-eq!   "max-id"       +standard-max-id-length+ 128)
    (cf-assert-eq!   "max-ckey"     +standard-max-cache-key-length+ 256)

    ;; 2. Zero-alloc ASCII family detection & alias canonicalization
    (cf-assert-eq!    "fam-gemma-up" (standard-model-family "GEMMA-4-26B") "gemma")
    (cf-assert-eq!    "fam-gemma-lo" (standard-model-family "my-gemma-model") "gemma")
    (cf-assert-eq!    "fam-qwen"     (standard-model-family "qwen4-35b-a3b") "qwen")
    (cf-assert-eq!    "fam-non-str"  (standard-model-family 42) "qwen")
    (cf-assert-eq!    "alias-gemma"  (standard-model-alias-resolve "GeMmA") "gemma-4-26b-a4b")
    (cf-assert-eq!    "alias-qwen"   (standard-model-alias-resolve "QWEN")  "qwen4-35b-a3b")
    (cf-assert-false! "alias-custom" (standard-model-alias-resolve "deepseek-v3"))
    (cf-assert-false! "alias-nonstr" (standard-model-alias-resolve #f))
    (cf-assert-eq!    "canon-gemma"  (standard-canonical-model "GEMMA") "gemma-4-26b-a4b")
    (cf-assert-eq!    "canon-custom" (standard-canonical-model "custom-v1") "custom-v1")
    (cf-assert-true!  "canon-empty"  (fx> (string-length (standard-canonical-model "")) 0))

    ;; 3. Fail-closed path extraction, sleep level, error hash, and response builder
    (cf-assert-eq! "path-ok"     (standard-extract-req-path "GET /v1/8d/telemetry?x=1 HTTP/1.1") "/v1/8d/telemetry")
    (cf-assert-eq! "path-nonstr" (standard-extract-req-path #f) "")
    (cf-assert-eq! "sleep-obj"   (standard-parse-sleep-level "POST /sleep HTTP/1.1" (list->hash-table '(("level" . 2)))) 2)
    (cf-assert-eq! "sleep-rl"    (standard-parse-sleep-level "POST /sleep?level=2 HTTP/1.1" #f) 2)
    (cf-assert-eq! "sleep-nonstr"(standard-parse-sleep-level #f #f) 1)

    (let* ((eh  (standard-openai-error-hash #f #f #f))
           (err (hash-get eh "error")))
      (cf-assert-eq! "err-type" (hash-get err "type") "invalid_request_error")
      (cf-assert-eq! "err-code" (hash-get err "code") "invalid_request"))

    (let ((rh (standard-build-openai-response-hash
                '((id . "resp_1") (previous-response-id . #f)
                  (input-tokens . -5) (output-tokens . 4) (cached-tokens . -1)
                  (output-text . "ok")))))
      (cf-assert-eq!    "resp-id"     (hash-get rh "id") "resp_1")
      (cf-assert-false! "resp-noprev" (hash-key? rh "previous_response_id"))
      (let ((u (hash-get rh "usage")))
        (cf-assert-eq! "resp-in"  (hash-get u "input_tokens") 1)
        (cf-assert-eq! "resp-out" (hash-get u "output_tokens") 4)
        (cf-assert-eq! "resp-tot" (hash-get u "total_tokens") 5)))

    ;; 4. O(1) RFC 8594 deprecation header LUT
    (cf-assert-eq! "depr-non"   (standard-deprecation-headers "GET /v1/responses HTTP/1.1") '())
    (cf-assert-eq! "depr-nonstr"(standard-deprecation-headers 123) '())
    (let ((h-tel (standard-deprecation-headers "GET /v1/8d/telemetry?fmt=json HTTP/1.1"))
          (h-cmp (standard-deprecation-headers "POST /v1/8d/emmu/compact HTTP/1.1"))
          (h-unk (standard-deprecation-headers "POST /v1/8d/other HTTP/1.1")))
      (cf-assert-eq! "depr-tel" (cdr (assoc "Link" h-tel)) "</get_server_info>; rel=\"successor-version\"")
      (cf-assert-eq! "depr-cmp" (cdr (assoc "Link" h-cmp)) "</flush_cache>; rel=\"successor-version\"")
      (cf-assert-eq! "depr-unk" (cdr (assoc "Link" h-unk)) "</v1/responses>; rel=\"successor-version\""))

    ;; 5. Fail-closed response-ID, cache-key, and request payload firewall
    (cf-assert-true!  "rid-ok"      (standard-protocol-valid-response-id? "resp_abc-123.v1"))
    (cf-assert-false! "rid-empty"   (standard-protocol-valid-response-id? ""))
    (cf-assert-false! "rid-dotdot"  (standard-protocol-valid-response-id? "resp..escape"))
    (cf-assert-false! "rid-slash"   (standard-protocol-valid-response-id? "resp/1"))
    (cf-assert-false! "rid-bslash"  (standard-protocol-valid-response-id? "resp\\1"))
    (cf-assert-false! "rid-space"   (standard-protocol-valid-response-id? "resp 1"))
    (cf-assert-false! "rid-over"    (standard-protocol-valid-response-id? (make-string 129 #\a)))
    (cf-assert-true!  "ckey-ok"     (standard-protocol-valid-cache-key? "tenant:key-1"))
    (cf-assert-false! "ckey-crlf"   (standard-protocol-valid-cache-key? "bad\r\nkey"))
    (cf-assert-false! "ckey-over"   (standard-protocol-valid-cache-key? (make-string 257 #\x)))

    (let ((ok-obj (list->hash-table '(("max_output_tokens" . 64)))))
      (let-values (((ok? r) (standard-protocol-validate-response-request ok-obj "hello" "resp_1" "ck_1")))
        (cf-assert-true! "req-ok" ok?)
        (cf-assert-eq!   "req-ok-r" r 'ok))
      (let-values (((ok? r) (standard-protocol-validate-response-request ok-obj "hello" 12345 "")))
        (cf-assert-false! "req-rej-int-prev" ok?)
        (cf-assert-eq!    "req-rej-int-prev-r" r "invalid_previous_response_id"))
      (let-values (((ok? r) (standard-protocol-validate-response-request ok-obj "hello" "" '(bad))))
        (cf-assert-false! "req-rej-list-ckey" ok?)
        (cf-assert-eq!    "req-rej-list-ckey-r" r "invalid_prompt_cache_key"))
      (let-values (((ok? r) (standard-protocol-validate-response-request ok-obj "hello" "" "bad\r\nkey")))
        (cf-assert-false! "req-rej-crlf-ckey" ok?)
        (cf-assert-eq!    "req-rej-crlf-ckey-r" r "invalid_prompt_cache_key"))
      (let-values (((ok? r) (standard-protocol-validate-response-request ok-obj "hello" "resp..bad" "")))
        (cf-assert-false! "req-rej-dd-prev" ok?)
        (cf-assert-eq!    "req-rej-dd-prev-r" r "invalid_previous_response_id"))
      (let-values (((ok? r) (standard-protocol-validate-response-request
                              (list->hash-table '(("max_output_tokens" . 999999))) "hello" "" "")))
        (cf-assert-false! "req-rej-toks" ok?)
        (cf-assert-eq!    "req-rej-toks-r" r "invalid_max_output_tokens"))))

  state-check!:
  (lambda (st _idx)
    (let* ((toks (cf-jint  (cf-jref st "maxOutTokens")))
           (pb   (cf-jint  (cf-jref st "promptBytes")))
           (dd   (cf-jbool (cf-jref st "hasDotDot")))
           (dr   (cf-jint  (cf-jref st "deprRoutes")))
           (cs   (cf-jbool (cf-jref st "codecSealed")))
           (uo   (cf-jbool (cf-jref st "unsafeObserved")))
           (obj  (list->hash-table `(("max_output_tokens" . ,toks)))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-false! "st-no-dd"     dd)
      (cf-assert-true!  "st-sealed"    (and cs (standard-serving-codec-sealed?)))
      (cf-assert-eq!    "st-depr"      dr (standard-deprecation-route-count))
      (let-values (((ok? _r) (standard-protocol-validate-response-request obj "ok" "resp_ok" "ck-ok")))
        (cf-assert-true! "st-req-ok" (and ok? (fx<= pb +standard-max-prompt-bytes+))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((obj (list->hash-table `(("max_output_tokens" . ,(fx+ 1 (fxmodulo (fx+ wid it) 1024))))))
           (hdr (standard-deprecation-headers "GET /v1/8d/telemetry HTTP/1.1")))
      (cf-assert-true! "w-sealed" (standard-serving-codec-sealed?))
      (cf-assert-eq!   "w-alias"  (standard-model-alias-resolve "GEMMA") "gemma-4-26b-a4b")
      (cf-assert-eq!   "w-link"   (cdr (assoc "Link" hdr)) "</get_server_info>; rel=\"successor-version\"")
      (let-values (((ok? _r) (standard-protocol-validate-response-request obj "hello" "resp_ok" "ck_1")))
        (cf-assert-true! "w-valid" ok?))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((toks (cf-jint  (cf-jref final-st "maxOutTokens")))
           (dd   (cf-jbool (cf-jref final-st "hasDotDot")))
           (bad-obj (list->hash-table `(("max_output_tokens" . ,toks)))))
      (cf-assert-true!  "atk-dd-flag" dd)
      (cf-assert-false! "atk-rid-dd"  (standard-protocol-valid-response-id? "resp..pwn"))
      (let-values (((ok? r) (standard-protocol-validate-response-request bad-obj "hello" "" "")))
        (cf-assert-false! "atk-tok-rej" ok?)
        (cf-assert-eq!    "atk-tok-r"   r "invalid_max_output_tokens")))))

(def (main . args)
  (conformance-funflow-main! ServerIdwrMeshServingCodecSafetySpec. args))
