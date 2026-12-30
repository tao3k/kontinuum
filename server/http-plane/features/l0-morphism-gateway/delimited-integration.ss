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

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .has? object?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-hw-vm-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-rpc-client
                 remote-moe-full-tier1-probe!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/features/epistemic-federation/interface efed.)
        "./types.ss"
        "./func.ss"
        "./objects.ss"
        "./federated-boot.ss")

(export
  delimited-gateway-l0-revoke-dred!
  delimited-gateway-l0-record-gpu-dispatch!
  delimited-gateway-bind-worker-tier1-verifier!
  delimited-gateway-sync-worker-accel-trim!
  delimited-gateway-record-decoded-tokens!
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

(def %b3-cadence-cut-seq-af (make-atomic-fxbox 0))

;; Bind the isolated GPU worker's `+op-idwr-full-tier1-probe+` (`WTC-1`) RPC behind
;; Lean Law `CHF-2` (`make-daemon-guarded-tier1-margin-fn`) so the `0-MB-GPU` coordinator
;; verifies cross-vocab `Bucket-1` frames on the real loaded worker strictly while idle,
;; and monotonically merges returned worker `cold_expert_trim` stats (`WTC-2`).
(def (delimited-gateway-bind-worker-tier1-verifier!
       gw sess
       gateway:        (gw-l0-opt #f)
       force?:         (force? : :boolean := #f)
       vm-pressure-fn: (pr-fn : :t := #f)) => :boolean
  (let ((peer (active-live-federation-peer)))
    (if (not (and (efed.epistemic-federation-peer? peer)
                  (object? gw) (object? sess)
                  (or force? (live-federation-uses-default-stub-verifier?))))
      #f
      (let* ((gw-l0    (if (l0-morphism-gateway? gw-l0-opt) gw-l0-opt (default-l0-morphism-gateway)))
             (infl-fn  (lambda ()
                         (if (.has? gw in-flight-atomic)
                           (:- (atomic-fxbox-ref (.@ gw in-flight-atomic) (memory-order acquire)) :fixnum)
                           0)))
             (sd-fn    (lambda ()
                         (or (and (.has? sess closed-box)
                                  (atomic-box-ref (.@ sess closed-box) (memory-order acquire))
                                  #t)
                             (and (.has? gw hibernated-atomic)
                                  (atomic-box-ref (.@ gw hibernated-atomic) (memory-order acquire))
                                  #t))))
             (probe-fn (lambda (prompt-utf8 lemma-utf8)
                         (let ((client (and (.has? sess client-box)
                                            (atomic-box-ref (.@ sess client-box) (memory-order acquire)))))
                           (if (not client)
                             0
                             (with-catch
                               (lambda (e)
                                 (let ((ep (host-console-error-port)))
                                   (display "[delimited-l0-tier1] probe fault: " ep)
                                   (display-exception e ep)
                                   (force-output ep))
                                 0)
                               (lambda ()
                                 (let* ((res (remote-moe-full-tier1-probe!
                                               client 0 prompt-utf8 lemma-utf8
                                               eps-hw-milli: (live-federation-eps-hw-milli)))
                                        (st  (let ((p (assq 'status res))) (and p (cdr p))))
                                        (tr  (let ((p (assq 'cold-expert-trim res))) (and p (cdr p)))))
                                   (when (pair? tr)
                                     (update-remote-cold-expert-trim-snapshot! tr))
                                   (if (eq? st 'executed)
                                     (let ((g (lambda (k d) (let ((p (assq k res))) (if p (cdr p) d)))))
                                       (qsm.make-cross-vocab-seq-verify-result
                                         (g 'verdict-sym 'reject-drop)
                                         (g 'min-margin-milli 0)
                                         (g 'tokens-total 0)
                                         (g 'tokens-checked 0)
                                         (g 'waves-saved 0)
                                         (and (g 'short-circuited? #f) #t)
                                         (g 'total-tgs-dispatched 0)))
                                     0))))))))
             (guarded  (make-daemon-guarded-tier1-margin-fn
                         tier1-probe-fn:   probe-fn
                         shutting-down-fn: sd-fn
                         vm-pressure-fn:   (if (procedure? pr-fn)
                                             pr-fn
                                             (lambda () (:- (host-hw-vm-pressure-level) :fixnum)))
                         active-reqs-fn:   infl-fn
                         inflight-gpu-fn:  infl-fn
                         max-bg-active:    0)))
        (l0-morphism-gateway-attach-federation-peer! gw-l0 peer guarded)
        (mark-live-federation-verifier-upgraded!)
        #t))))

;; Merge worker-resident `cold_expert_trim` stats piggybacked in stream `acceleration` JSON (`WTC-2`).
(def (delimited-gateway-sync-worker-accel-trim! accel-opt) => :boolean
  (if (not (hash-table? accel-opt))
    #f
    (let ((tr (hash-ref accel-opt "cold_expert_trim" #f)))
      (if (hash-table? tr)
        (update-remote-cold-expert-trim-snapshot! tr)
        #f))))

;; Drive live `Bucket-3` Split-Merkle cut-set cadence (`WTC-3` + `BFL-2` + `CHF-3`)
;; from real multi-turn GPU decode emissions on `delimited-gateway`.
;; `O(1)` no-op when federation is detached. Returns count of `Bucket-3` cuts emitted.
(def (delimited-gateway-record-decoded-tokens!
       (emitted-tokens : :fixnum)
       (dirty-bytes : :fixnum := 0)
       (vocab-digest : :fixnum := 0)
       gateway: (gw-opt #f)) => :fixnum
  (let ((b3c (active-live-bucket3-cadence-controller)))
    (if (or (fx<= emitted-tokens 0) (not (efed.epistemic-bucket3-cadence-controller? b3c)))
      0
      (let* ((st       (efed.bucket3-cadence-stats b3c))
             (g        (lambda (k) (let ((p (assq k st))) (if (and p (fixnum? (cdr p))) (:- (cdr p) :fixnum) 0))))
             (packed   (qsm.gateway-bucket3-cadence-step
                         (g 'tokens-since-cut) (g 'cut-interval) (g 'tail-limit) emitted-tokens)))
        (if (fx<= packed 0)
          0
          (let ((peer   (active-live-federation-peer))
                (gw     (if (l0-morphism-gateway? gw-opt) gw-opt (default-l0-morphism-gateway)))
                (per-tk (fxmax 1 (fxquotient (fxmax 0 dirty-bytes) (fxmax 1 emitted-tokens))))
                (cuts   0))
            (do ((i 0 (fx+ i 1))) ((fx>= i emitted-tokens))
              (when (eq? (efed.bucket3-cadence-record-token! b3c per-tk) 'emit-cutset)
                (let ((cgen (fx+ 1 (:- (atomic-fxbox-fetch-add! %b3-cadence-cut-seq-af 1 (memory-order acquire-release)) :fixnum))))
                  (when (efed.epistemic-federation-peer? peer)
                    (let ((slab (qsm.gpu-cutset-pack-cadence-slab
                                  (fx* cgen (g 'cut-interval))
                                  (l0-morphism-gateway-dred-epoch gw)
                                  (l0-morphism-gateway-plasticity-epoch gw)
                                  vocab-digest
                                  dirty-bytes
                                  cgen)))
                      (efed.epistemic-federation-publish-cutset-slab! peer slab))))
                (efed.bucket3-cadence-mark-cut-emitted! b3c)
                (set! cuts (fx+ cuts 1))))
            cuts))))))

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
