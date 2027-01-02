;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF Conformance, Attack Replay, Boundary & 8-Thread Concurrency
;;; Oracle for `profiles/inference/model-graph-contract.ss`
;;; (Target: `model-graph-contract-and-mop-admissibility-safety`).

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .o .call .@)
        (only-in :tao3k/kontinuum/std/contracts/protocols
                 engine-contract-admissible?
                 engine-capabilities
                 engine-diagnostics)
        :tao3k/kontinuum/profiles/inference/model-graph-contract)

(include "itf-harness.ss")

(def (itf-not-unsafe v msg) (when (eq? v #t) (error msg)))
(def (itf-assert-eq a b msg) (unless (equal? a b) (error msg a b)))
(def (itf-assert-true v msg) (unless v (error msg v)))
(def (itf-assert-false v msg) (when v (error msg v)))
(def (jstr obj key) (let ((v (jref obj key))) (if (string? v) v "")))

(def (verify-trace! path)
  (let ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (verify-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (itf-assert-true (pair? states) "trace must have at least one state")
        (for-each
          (lambda (st)
            (let ((ac (jint (jref st "admittedCount")))
                  (rj (jint (jref st "rejectedCount")))
                  (nk (jint (jref st "lastGdnNk")))
                  (nv (jint (jref st "lastGdnNv")))
                  (un (jref st "unsafeProfile")))
              (itf-not-unsafe un "unsafeProfile must remain false")
              (itf-assert-true (>= ac 1) "admittedCount >= 1")
              (itf-assert-true (>= rj 0) "rejectedCount >= 0")
              (itf-assert-true (>= nk 1) "lastGdnNk >= 1")
              (itf-assert-true (>= nv 1) "lastGdnNv >= 1")
              (itf-assert-eq (modulo nv nk) 0 "lastGdnNv divisible by lastGdnNk")))
          states)))))

(def (run-boundary-tests!)
  ;; 1. Base prototype + CLOS-MOP contract-and / policy-append methods
  (itf-assert-true (model-graph-contract-admissible? ModelGraphBase.) "base admissible")
  (itf-assert-true (engine-contract-admissible? ModelGraphBase. #f) "CLOS admissible")
  (let ((caps (engine-capabilities ModelGraphBase.))
        (diag (engine-diagnostics ModelGraphBase. #f)))
    (itf-assert-true (and (memq 'qwen caps) (memq 'gqa caps) (memq 'dense-swiglu caps) #t) "base caps")
    (itf-assert-eq (cdr (assq 'arch diag)) "qwen3" "base diag arch"))

  ;; 2. All valid closed-enum combinations + PLE enabled with non-empty tensor
  (let ((gemma (.call ModelGraphBase. .derive
                 (.o arch: "gemma4" family: "gemma" metadata-prefix: "gemma4"
                     residual-mode: "standard" attention-mode: "swa-global"
                     ffn-mode: "parallel-dense-moe-geglu" embed-scale-mode: "sqrt-h"
                     default-softcap: 30.0 chat-template: "gemma4-turn"
                     eos-ids: '(1 106) template-tokens: '(105 106 100))))
        (qwen4 (.call ModelGraphBase. .derive
                 (.o arch: "qwen4exp" family: "qwen" metadata-prefix: "qwen4exp"
                     residual-mode: "hc-4stream" attention-mode: "hybrid-gdn-qsa"
                     ffn-mode: "moe-shexp-swiglu" embed-scale-mode: "none"
                     ple-enabled: #t ple-tensor: "per_layer_token_embd.weight"
                     chat-template: "qwen4-chatml"
                     gdn-nk: 8 gdn-nv: 48 gdn-dk: 128
                     eos-ids: '(248046 248044) template-tokens: '(248045)))))
    (itf-assert-true (engine-contract-admissible? gemma #f) "gemma4 admissible")
    (itf-assert-true (engine-contract-admissible? qwen4 #f) "qwen4 admissible"))

  ;; 3. Fail-closed rejections across EVERY domain constraint
  (for-each
    (lambda (bad-override)
      (let ((m (.call ModelGraphBase. .derive bad-override)))
        (itf-assert-false (model-graph-contract-admissible? m) "bad override rejected directly")
        (itf-assert-false (engine-contract-admissible? m #f) "bad override rejected by CLOS-MOP")))
    (list (.o arch: "")
          (.o family: "")
          (.o metadata-prefix: "")
          (.o residual-mode: "bogus-res")
          (.o attention-mode: "bogus-attn")
          (.o ffn-mode: "bogus-ffn")
          (.o embed-scale-mode: "bogus-scale")
          (.o chat-template: "bogus-chat")
          (.o default-softcap: -1.0)
          (.o default-softcap: +nan.0)
          (.o default-softcap: +inf.0)
          (.o eos-ids: '(-1))
          (.o template-tokens: '(10 -5))
          (.o hc-streams: 0)
          (.o hc-low-rank: 0)
          (.o gdn-nk: 0)
          (.o gdn-nv: 0)
          (.o gdn-dk: 0)
          (.o gdn-nk: 16 gdn-nv: 30)
          (.o ple-heads: 0)
          (.o ple-head-dim: 0)
          (.o ple-dilation: 0)
          (.o ple-enabled: #t ple-tensor: "")))

  (emit-refute-probe! "boundary" "model-graph-contract-and-mop-admissibility-safety:closed-enums-softcap-tokens-gdn-and-ple"))

(def (run-concurrency-tests!)
  (let* ((n-threads 8)
         (threads
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid n-threads)
              (reverse acc)
              (let ((th (spawn
                          (lambda ()
                            (let ilp ((k 0))
                              (when (fx< k 15)
                                (let* ((ok-p (.call ModelGraphBase. .derive
                                               (.o gdn-nk: 8 gdn-nv: (* 8 (+ 1 (fxmodulo k 4)))
                                                   default-softcap: (exact->inexact (fx+ tid k)))))
                                       (bad-p (.call ModelGraphBase. .derive
                                                (.o gdn-nk: 16 gdn-nv: 30))))
                                  (unless (and (engine-contract-admissible? ok-p #f)
                                               (not (engine-contract-admissible? bad-p #f))
                                               (pair? (engine-capabilities ok-p))
                                               (pair? (engine-diagnostics ok-p #f)))
                                    (error "concurrent model-graph contract check failed" tid k)))
                                (ilp (fx+ k 1))))
                            #t))))
                (lp (fx+ tid 1) (cons th acc)))))))
    (for-each (lambda (th) (itf-assert-true (thread-join! th) "worker succeeded")) threads))
  (emit-refute-probe! "concurrency" "model-graph-contract-and-mop-admissibility-safety:concurrent-8thread-mop-admissibility-storm"))

(def (verify-attack-doc! doc)
  (let* ((steps (jlist (jref doc "steps")))
         (final-st (jref (car (reverse steps)) "state"))
         (un (jref final-st "unsafeProfile")))
    (itf-assert-true (eq? un #t) "attack trace final state must mark unsafeProfile=true")
    (let ((atk (.call ModelGraphBase. .derive
                 (.o attention-mode: "bogus" default-softcap: -5.0 gdn-nk: 16 gdn-nv: 30))))
      (itf-assert-false (engine-contract-admissible? atk #f) "attack profile rejected by CLOS-MOP"))
    (emit-refute-probe! "backward-refute" "model-graph-contract-and-mop-admissibility-safety:attack:bogus-mode-negative-softcap-or-indivisible-gdn-bypass")
    (displayln "[ATTACK-REJECTED] model-graph-contract-and-mop-admissibility-safety")
    (exit 1)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (verify-attack-doc! (call-with-input-string (read-file-string (cadr args)) read-json)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each verify-trace! (cdr args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK model-graph-contract-and-mop-admissibility-safety"))
   ((pair? args)
    (verify-trace! (car args))
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK model-graph-contract-and-mop-admissibility-safety"))
   (else
    (run-boundary-tests!)
    (run-concurrency-tests!)
    (displayln "CONFORMANCE-OK model-graph-contract-and-mop-admissibility-safety"))))
