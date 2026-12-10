;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; EMMU Closed-Loop Escape-Velocity Runtime & Marlin Agent Core Protocol Boundary
;;; (`server/actor-protocol/epistemic-mmu-agent-protocol.ss`, REQ-EMMU-15..16):
;;;   - Clean, frozen, versioned Agent Protocol contract inside Kontinuum ready
;;;     for Marlin Agent Core linkage (`kontinuum.emmu.agent-protocol.v1`):
;;;       * Transports aligned with `marlin-agent-protocol::ModelGatewayTransport`
;;;         (`'auto | 'sse | 'websocket | 'offheap-shm`).
;;;       * Correlation ID validation aligned with `ModelToolCallId` (1..256 chars,
;;;         zero control characters).
;;;       * Embeds canonical 6-field `emmu-interop-frame` (`REQ-EMMU-11`).
;;;       * Fail-closed demotion from `'cognitive-fast` to `'exact-0ulp` whenever
;;;         the Anti-Trap firewall is quarantined.
;;;       * Dual-metric `ADR-0073` telemetry (`raw-emitted-tok-s` strictly separate
;;;         from `effective-task-tok-s`, plus `escape-velocity-met?`).

(import :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/policy
        :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/frame
        :tao3k/kontinuum/server/actor-protocol/epistemic-mmu-coordinator)

(export +emmu-agent-protocol-version+
        +emmu-agent-valid-transports+
        +emmu-agent-valid-modes+
        (struct-out emmu-escape-budget)
        (struct-out emmu-escape-telemetry)
        (struct-out emmu-agent-request)
        (struct-out emmu-agent-response)
        emmu-agent-id-valid?
        emmu-agent-request-valid?
        emmu-agent-request->sexp
        sexp->emmu-agent-request
        emmu-agent-response->json-alist
        emmu-agent-protocol-handle)

(def +emmu-agent-protocol-version+ "kontinuum.emmu.agent-protocol.v1")
(def +emmu-agent-valid-transports+ '(auto sse websocket offheap-shm))
(def +emmu-agent-valid-modes+      '(exact-0ulp cognitive-fast))

(defstruct emmu-escape-budget
  ((max-draft-w               : :fixnum)   ; [1..63]
   (allow-plane-b-escape?     : :boolean)
   (allow-plane-a-jump?       : :boolean)
   (target-effective-tok-s    : :flonum))  ; e.g. 1200.0
  transparent: #t
  final: #t)

(defstruct emmu-escape-telemetry
  ((admitted?                 : :boolean)
   (effective-mode            : :symbol)   ; 'exact-0ulp | 'cognitive-fast
   (plane-b-used?             : :boolean)
   (plane-a-used?             : :boolean)
   (chosen-draft-w            : :fixnum)
   (think-elided-tokens       : :fixnum)
   (jump-fwd-tokens           : :fixnum)
   (neural-residual-tokens    : :fixnum)
   (prefill-saved-bps         : :fixnum)
   (s32-eligible-blocks       : :fixnum)
   (s32-pruned-blocks         : :fixnum)
   (s32-kept-blocks           : :fixnum)
   (escape-velocity-met?      : :boolean)
   (ghost-hit-found?          : :boolean)
   (raw-emitted-tok-s         : :flonum)
   (effective-task-tok-s      : :flonum)
   (ctrl-overhead-us          : :flonum))
  transparent: #t
  final: #t)

(defstruct emmu-agent-request
  ((protocol-version          : :string)
   (request-id                : :string)
   (model-profile-id          : :symbol)
   (transport                 : :symbol)   ; 'auto | 'sse | 'websocket | 'offheap-shm
   (execution-mode            : :symbol)   ; 'exact-0ulp | 'cognitive-fast
   (frame                     : emmu-interop-frame)
   (budget                    : emmu-escape-budget))
  transparent: #t
  final: #t)

(defstruct emmu-agent-response
  ((protocol-version          : :string)
   (request-id                : :string)
   (admitted?                 : :boolean)
   (status                    : :symbol)   ; 'ok | 'rejected-*
   (effective-mode            : :symbol)
   (telemetry                 : :t)        ; emmu-escape-telemetry or #f
   (next-frame                : :t))       ; emmu-interop-frame or #f
  transparent: #t
  final: #t)

;; Aligned with `marlin-agent-protocol::ModelToolCallId`: 1..256 chars, zero control chars.
(def (emmu-agent-id-valid? s)
  (and (string? s)
       (let ((n (string-length s)))
         (and (> n 0)
              (<= n 256)
              (let loop ((i 0))
                (if (= i n)
                  #t
                  (let ((c (char->integer (string-ref s i))))
                    (and (>= c 32) (not (= c 127)) (loop (+ i 1))))))))))

(def (emmu-agent-request-valid? req)
  (and (emmu-agent-request? req)
       (string=? (emmu-agent-request-protocol-version req)
                 +emmu-agent-protocol-version+)
       (emmu-agent-id-valid? (emmu-agent-request-request-id req))
       (symbol? (emmu-agent-request-model-profile-id req))
       (and (memq (emmu-agent-request-transport req) +emmu-agent-valid-transports+) #t)
       (and (memq (emmu-agent-request-execution-mode req) +emmu-agent-valid-modes+) #t)
       (emmu-frame-valid? (emmu-agent-request-frame req))
       (let ((b (emmu-agent-request-budget req)))
         (and (emmu-escape-budget? b)
              (>= (emmu-escape-budget-max-draft-w b) 1)
              (<= (emmu-escape-budget-max-draft-w b) 63)
              (> (emmu-escape-budget-target-effective-tok-s b) 0.0)))))

(def (emmu-agent-request->sexp (req : emmu-agent-request))
  (unless (emmu-agent-request-valid? req)
    (error "emmu-agent-request->sexp: invalid request" req))
  (let ((b (emmu-agent-request-budget req)))
    (list 'emmu-agent-request
          (list 'protocol-version (emmu-agent-request-protocol-version req))
          (list 'request-id       (emmu-agent-request-request-id req))
          (list 'model-profile-id (emmu-agent-request-model-profile-id req))
          (list 'transport        (emmu-agent-request-transport req))
          (list 'execution-mode   (emmu-agent-request-execution-mode req))
          (list 'frame            (emmu-frame->sexp (emmu-agent-request-frame req)))
          (list 'budget           (list (emmu-escape-budget-max-draft-w b)
                                        (emmu-escape-budget-allow-plane-b-escape? b)
                                        (emmu-escape-budget-allow-plane-a-jump? b)
                                        (emmu-escape-budget-target-effective-tok-s b))))))

(def (sexp->emmu-agent-request sx)
  (if (not (and (pair? sx) (eq? (car sx) 'emmu-agent-request)))
    #f
    (let* ((al  (cdr sx))
           (get (lambda (k) (let ((p (assq k al))) (and (pair? p) (pair? (cdr p)) (cadr p)))))
           (ver (get 'protocol-version))
           (rid (get 'request-id))
           (mid (get 'model-profile-id))
           (tr  (get 'transport))
           (md  (get 'execution-mode))
           (fr  (let ((fs (get 'frame))) (and fs (sexp->emmu-frame fs))))
           (bs  (get 'budget)))
      (if (not (and (string? ver) (string? rid) (symbol? mid) (symbol? tr) (symbol? md)
                    (emmu-interop-frame? fr) (list? bs) (= (length bs) 4)
                    (fixnum? (car bs)) (boolean? (cadr bs))
                    (boolean? (caddr bs)) (flonum? (cadddr bs))))
        #f
        (let ((req (make-emmu-agent-request
                    ver rid mid tr md fr
                    (make-emmu-escape-budget (car bs) (cadr bs) (caddr bs) (cadddr bs)))))
          (if (emmu-agent-request-valid? req) req #f))))))

(def (emmu-agent-response->json-alist (resp : emmu-agent-response))
  (let ((t (emmu-agent-response-telemetry resp)))
    (list (cons "protocol_version" (emmu-agent-response-protocol-version resp))
          (cons "request_id"       (emmu-agent-response-request-id resp))
          (cons "admitted"         (emmu-agent-response-admitted? resp))
          (cons "status"           (symbol->string (emmu-agent-response-status resp)))
          (cons "effective_mode"   (symbol->string (emmu-agent-response-effective-mode resp)))
          (cons "telemetry"
                (if (emmu-escape-telemetry? t)
                  (list (cons "plane_b_used"           (emmu-escape-telemetry-plane-b-used? t))
                        (cons "plane_a_used"           (emmu-escape-telemetry-plane-a-used? t))
                        (cons "chosen_draft_w"         (emmu-escape-telemetry-chosen-draft-w t))
                        (cons "think_elided_tokens"    (emmu-escape-telemetry-think-elided-tokens t))
                        (cons "jump_fwd_tokens"        (emmu-escape-telemetry-jump-fwd-tokens t))
                        (cons "neural_residual_tokens" (emmu-escape-telemetry-neural-residual-tokens t))
                        (cons "prefill_saved_bps"      (emmu-escape-telemetry-prefill-saved-bps t))
                        (cons "s32_pruned_blocks"      (emmu-escape-telemetry-s32-pruned-blocks t))
                        (cons "s32_eligible_blocks"    (emmu-escape-telemetry-s32-eligible-blocks t))
                        (cons "escape_velocity_met"    (emmu-escape-telemetry-escape-velocity-met? t))
                        (cons "raw_emitted_tok_s"      (emmu-escape-telemetry-raw-emitted-tok-s t))
                        (cons "effective_task_tok_s"   (emmu-escape-telemetry-effective-task-tok-s t))
                        (cons "ctrl_overhead_us"       (emmu-escape-telemetry-ctrl-overhead-us t)))
                  #f)))))

(def (%reject-agent-resp req status)
  (let ((rid (if (and (emmu-agent-request? req) (string? (emmu-agent-request-request-id req)))
               (emmu-agent-request-request-id req)
               "invalid")))
    (make-emmu-agent-response +emmu-agent-protocol-version+ rid #f status 'exact-0ulp #f #f)))

;; Execute one full Escape-Velocity Agent Protocol turn against a live `emmu-coordinator`.
(def (emmu-agent-protocol-handle
      (coord : emmu-coordinator)
      (req : :t)
      (target-slot : :fixnum)
      (query-ghost-sig : :t)
      (query-attn-f32 : :t)
      (s32-n-blocks : :fixnum)
      (s32-threshold : :flonum)
      (total-task-tokens : :fixnum)
      (candidate-think-elide : :fixnum)
      (candidate-jump-fwd : :fixnum)
      (prefill-total : :fixnum)
      (prefill-reused : :fixnum)
      (calibrated-raw-tok-s : :flonum))
  (if (not (emmu-agent-request-valid? req))
    (%reject-agent-resp req 'rejected-invalid-request)
    (let* ((fr    (emmu-agent-request-frame req))
           (bud   (emmu-agent-request-budget req))
           (pol   (emmu-coordinator-policy coord))
           (dom   (emmu-interop-frame-weaver-domain-tag fr))
           (req-f (if (eq? (emmu-agent-request-execution-mode req) 'cognitive-fast) 1 0))
           (pu    (make-u32vector 20 0))
           (pf    (make-f64vector 3 0.0))
           (kept  (make-u32vector (max 1 s32-n-blocks) 0))
           (ou    (make-u32vector 14 0))
           (of    (make-f64vector 3 0.0))
           (qg    (if (u8vector? query-ghost-sig) query-ghost-sig (make-u8vector 0)))
           (qa    (if (f32vector? query-attn-f32) query-attn-f32 (make-f32vector 0))))
      (u32vector-set! pu 0 dom)
      (u32vector-set! pu 1 target-slot)
      (u32vector-set! pu 2 req-f)
      (u32vector-set! pu 3 (if (emmu-escape-budget-allow-plane-b-escape? bud) 1 0))
      (u32vector-set! pu 4 (if (emmu-escape-budget-allow-plane-a-jump? bud) 1 0))
      (u32vector-set! pu 5 (emmu-escape-budget-max-draft-w bud))
      (u32vector-set! pu 6 1)
      (u32vector-set! pu 7 8)
      (u32vector-set! pu 8 16)
      (u32vector-set! pu 9 6)
      (u32vector-set! pu 10 1426000)
      (u32vector-set! pu 11 68000)
      (u32vector-set! pu 12 total-task-tokens)
      (u32vector-set! pu 13 candidate-think-elide)
      (u32vector-set! pu 14 candidate-jump-fwd)
      (u32vector-set! pu 15 prefill-total)
      (u32vector-set! pu 16 prefill-reused)
      (u32vector-set! pu 17 s32-n-blocks)
      (u32vector-set! pu 18 (emmu-model-policy-super32-sink-blocks pol))
      (u32vector-set! pu 19 (emmu-model-policy-super32-local-blocks pol))
      (f64vector-set! pf 0 s32-threshold)
      (f64vector-set! pf 1 calibrated-raw-tok-s)
      (f64vector-set! pf 2 (emmu-escape-budget-target-effective-tok-s bud))
      (if (not (= 1 (emmu-escape-execute-native!
                     (emmu-arena-ptr (emmu-coordinator-arena coord))
                     (emmu-super32-slab-ptr (emmu-coordinator-super32 coord))
                     qg qa pu pf kept ou of)))
        (%reject-agent-resp req 'rejected-engine-error)
        (let* ((adm?  (= (u32vector-ref ou 0) 1))
               (emode (if (= (u32vector-ref ou 1) 1) 'cognitive-fast 'exact-0ulp))
               (tel   (make-emmu-escape-telemetry
                       adm? emode
                       (= (u32vector-ref ou 2) 1)
                       (= (u32vector-ref ou 3) 1)
                       (u32vector-ref ou 4)
                       (u32vector-ref ou 5)
                       (u32vector-ref ou 6)
                       (u32vector-ref ou 7)
                       (u32vector-ref ou 8)
                       (u32vector-ref ou 9)
                       (u32vector-ref ou 10)
                       (u32vector-ref ou 11)
                       (= (u32vector-ref ou 12) 1)
                       (= (u32vector-ref ou 13) 1)
                       (f64vector-ref of 0)
                       (f64vector-ref of 1)
                       (f64vector-ref of 2)))
               (next-fr (and adm?
                             (make-emmu-interop-frame
                              (emmu-interop-frame-h-spine fr)
                              (emmu-interop-frame-h-dirty fr)
                              (emmu-interop-frame-role fr)
                              (emmu-interop-frame-def-use-spans fr)
                              (+ (emmu-interop-frame-verified-work-us fr)
                                 (inexact->exact (round (f64vector-ref of 2))))
                              dom))))
          (make-emmu-agent-response
           +emmu-agent-protocol-version+
           (emmu-agent-request-request-id req)
           adm?
           (if adm? 'ok 'rejected-tenant-or-dred)
           emode
           tel
           next-fr))))))
