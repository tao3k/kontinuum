;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin HTTP/JSON transport adapter for `Server.http-gateway` (`/v1/evolution/*`
;;; and optional `causal_context` bypass on `/v1/completions` & `/v1/chat/completions`).
;;;
;;; Zero domain logic lives here: all state, atomic epoch transitions, isolated
;;; Metal 0-ULP qualification, Context-Graph anti-hallucination calibration,
;;; causal evidence storage, and bi-temporal cone checks are owned by the
;;; `Runtime` plane (`runtime/{temporal-causality,evidence,evolution}`).

(import :std/net/http/server
        "./http-json.ss"
        "../../runtime/temporal-causality/store.ss"
        "../../runtime/evidence/store.ss"
        "../../runtime/evolution/engine.ss")

(export make-evolution-gateway)

(def (%as-fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%as-bool v (d : :boolean)) => :boolean (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))

;;; Thin V1 Evolution HTTP/JSON Gateway:
;;;   1. `GET  /v1/evolution/epoch`     -> `evolution-engine-epoch-snapshot` + `evidence-store-count`
;;;   2. `POST /v1/evolution/admit`     -> `evolution-engine-admit!` (or `action: "reset_worker"`)
;;;   3. `POST /v1/evolution/calibrate` -> `calibrate-context-graph-evidence` (or `action: "seal"|"route"`)
;;;   4. `try-causal-bypass!`           -> `evidence-store-execute-or-bypass!`
(def (make-evolution-gateway (facts : fact-store))
  (let ((engine (make-live-evolution-engine 16 4))
        (estore (make-live-evidence-store)))
    (values
      (lambda ((req : Request) (resp : ResponseHandler))
        (if (string=? (Request-method req) "GET")
          (let ((ht (evolution-engine-epoch-snapshot engine)))
            (hash-put! ht "sealed_evidence_count" (evidence-store-count estore))
            (write-json-response! resp OK ht))
          (write-json-response! resp Method-Not-Allowed
                                (hash ("error" "use GET /v1/evolution/epoch")))))
      (lambda ((req : Request) (resp : ResponseHandler))
        (if (string=? (Request-method req) "POST")
          (let ((obj (read-request-json req)))
            (if (hash-table? obj)
              (let ((act (json-get obj "action")))
                (if (and (string? act) (string=? act "reset_worker"))
                  (write-json-response! resp OK (evolution-engine-reset-worker! engine))
                  (write-json-response! resp OK (evolution-engine-admit! engine obj))))
              (write-json-response! resp Bad-Request
                                    (hash ("error" "expected JSON CandidateEnvelope object")))))
          (write-json-response! resp Method-Not-Allowed
                                (hash ("error" "use POST /v1/evolution/admit")))))
      (lambda ((req : Request) (resp : ResponseHandler))
        (if (string=? (Request-method req) "POST")
          (let ((obj (read-request-json req)))
            (if (hash-table? obj)
              (let ((act (json-get obj "action")))
                (cond
                  ((and (string? act) (string=? act "seal"))
                   (let* ((scut (json-get obj "sealed_cut"))
                          (sv (if (hash-table? scut) (%as-fx (json-get scut "valid_time") 0) 0))
                          (sk (if (hash-table? scut) (%as-fx (json-get scut "knowledge_time") 0) 0))
                          (deps (let ((ks (json-get obj "dep_keys"))) (if (list? ks) ks '()))))
                     (write-json-response! resp OK
                       (evidence-store-seal!
                         estore
                         (%as-fx (json-get obj "query_digest") 0)
                         (hash->producer-digest (json-get obj "producer_digest"))
                         sv sk deps
                         (%as-bool (json-get obj "taint_clean") #f)
                         (%as-bool (json-get obj "from_0ulp") #f)
                         (%as-bool (json-get obj "policy_authorized") #t)
                         (%as-fx (json-get obj "thinking_tokens") 0)
                         (json-get obj "payload")))))
                  ((and (string? act) (string=? act "route"))
                   (write-json-response! resp OK (route-causal-query obj facts)))
                  (else
                   (write-json-response! resp OK (calibrate-context-graph-evidence obj)))))
              (write-json-response! resp Bad-Request
                                    (hash ("error" "expected JSON evolution calibration/evidence object")))))
          (write-json-response! resp Method-Not-Allowed
                                (hash ("error" "use POST /v1/evolution/calibrate")))))
      (lambda (cc-obj (prompt : :string) (max-toks : :fixnum) run-live-decode!)
        (evidence-store-execute-or-bypass! estore facts cc-obj prompt max-toks run-live-decode!)))))
