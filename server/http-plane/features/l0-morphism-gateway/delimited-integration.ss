;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/delimited-integration
;;; Feature:   `(http-plane +l0-morphism-gateway)` — Unified Multi-GB GGUF
;;;            Delimited-Gateway Pre-GPU Short-Circuit Cascade (`AFG-3`).
;;;
;;; Keeps all `L0` Morphism TLB interception, fail-closed `AFG-3` guards, and
;;; dual-epoch DRed revocation cleanly owned by `+l0-morphism-gateway` and
;;; consumed from `delimited-gateway` strictly via `(prefix-in ... l0gw.)`.
;;; Zero extra HTTP routes, zero C/FFI, `< 120 LOC`.

(import (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        "./types.ss"
        "./func.ss"
        "./objects.ss")

(export
  delimited-gateway-l0-revoke-dred!
  delimited-gateway-l0-record-gpu-dispatch!
  try-delimited-gateway-l0-short-circuit!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%req-has-defeaters? req) => :boolean
  (and (hash-table? req)
       (let ((cg (hash-get req "context_graph")))
         (and (hash-table? cg)
              (let ((defs (hash-get cg "defeats")))
                (and (list? defs) (pair? defs)))))))

(def (%req-is-waterfill? req) => :boolean
  (and (hash-table? req)
       (pair? (hash-get req "waterfill_prompts"))))

(def (%req-has-tools? req) => :boolean
  (and (hash-table? req)
       (pair? (hash-get req "tools"))))

(def (%req-opt-out? req) => :boolean
  (and (hash-table? req)
       (hash-key? req "epistemic_short_circuit")
       (eq? (hash-get req "epistemic_short_circuit") #f)))

;; Atomically bump the global `L0` Morphism TLB DRed epoch whenever delimited-gateway
;; receives fact defeats, rollback, reverify, or worker hibernation.
(def (delimited-gateway-l0-revoke-dred! (gw-opt #f)) => :fixnum
  (let ((gw (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway))))
    (l0-morphism-gateway-retract-dred-epoch! gw)))

;; Record a GPU worker wave dispatch for unified `L0` vs GPU observability.
(def (delimited-gateway-l0-record-gpu-dispatch! (gw-opt #f)) => :fixnum
  (let ((gw (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway))))
    (l0-morphism-gateway-record-gpu-dispatch! gw)))

;; Evaluate Lean Law `AFG-3` (`delimited-gateway-pre-gpu-route`) and attempt
;; dual-epoch fenced local/federated `L0` short-circuit before waking the GPU worker.
;; Returns `#t` iff the request was served completely with `0` GPU waves.
(def (try-delimited-gateway-l0-short-circuit!
       conn req (model-id : :string) (temp : :flonum) (stream? : :boolean)
       (send-json! : :procedure)
       (send-sse-json! : :procedure)
       (send-sse-done! : :procedure)
       (send-sse-delta! : :procedure)
       gateway: (gw-opt #f)) => :boolean
  (if (not (hash-table? req))
    #f
    (let-values (((det-flag? no-stop-ban? not-contam?) (l0-gateway-request-flags req #f)))
      (let* ((opt-out?      (%req-opt-out? req))
             (has-tools?    (%req-has-tools? req))
             (is-waterfill? (%req-is-waterfill? req))
             (has-def?      (%req-has-defeaters? req))
             (det-req?      (and det-flag? (fl<= temp 0.0)))
             (pre-route     (qsm.delimited-gateway-pre-gpu-route
                              opt-out? has-tools? is-waterfill? has-def?
                              det-req? (and no-stop-ban? not-contam?) #t #f)))
        (if (not (fx= pre-route 1))
          #f
          (let ((gw (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway))))
            (let-values (((hit? ans mk cache-hit? ns)
                          (l0-morphism-gateway-try-resolve! gw req contaminated?: #f)))
              (if (or (not hit?)
                      (not (fx= (qsm.delimited-gateway-pre-gpu-route
                                  opt-out? has-tools? is-waterfill? has-def?
                                  det-req? (and no-stop-ban? not-contam?) #t #f)
                                1)))
                #f
                (let* ((dr   (l0-morphism-gateway-dred-epoch gw))
                       (pl   (l0-morphism-gateway-plasticity-epoch gw))
                       (prov (if (or (eq? mk 'bucket1-federated-tier0)
                                     (eq? mk 'bucket1-federated-tier1))
                               mk
                               'local-symbolic-distiller)))
                  (if stream?
                    (begin
                      (send-sse-delta! conn "chatcmpl-kont-l0gw" (:- ans :string) model-id)
                      (send-sse-json!
                        conn
                        (hash ("id" "chatcmpl-kont-l0gw")
                              ("object" "chat.completion.chunk")
                              ("created" (host-clock-now-s))
                              ("model" model-id)
                              ("choices" (list (hash ("index" 0)
                                                     ("delta" (hash))
                                                     ("finish_reason" "stop"))))
                              ("kontinuum"
                               (hash ("epistemic_short_circuit" #t)
                                     ("tier" "l0-morphism-tlb")
                                     ("provenance" (symbol->string prov))
                                     ("cache_hit" cache-hit?)
                                     ("gpu_invoked" #f)
                                     ("gpu_wave_dispatches" 0)
                                     ("dred_epoch" dr)
                                     ("plasticity_epoch" pl)
                                     ("latency_ns" ns)))))
                      (send-sse-done! conn))
                    (send-json!
                      conn "200 OK"
                      (l0-gateway-build-openai-payload
                        "chatcmpl-kont-l0gw" model-id #t (:- ans :string) mk
                        cache-hit? dr pl ns provenance: prov)))
                  #t)))))))))
