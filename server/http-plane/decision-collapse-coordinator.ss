;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.HttpPlane
;;; Feature:   DecisionCollapseCoordinator
;;;
;;; Pure-Scheme Decision-Collapse Coordinator
;;; (`server/http-plane/decision-collapse-coordinator.ss`):
;;;   1. Cross-Plane Bi-Temporal Fact-Mutation Observer (`REQ-UDEP-1`):
;;;      couples the epistemic serving bridge `on-fact-mutation!` / `reverify-cone!`
;;;      directly to `epistemic-decision-collapse` using identical 52-bit cones.
;;;   2. Automatic Tier-1 -> Tier-2 Prefix-Anchored Escalation (`REQ-UDEP-2`):
;;;      when `win-p < min-conf` and `auto_escalate: #t`, immediately runs
;;;      autoregressive synthesis from the epoch-validated prefix
;;;      anchor with `</think>` de-echo (JSON + SSE streaming) and
;;;      strictly zero L0 sealing.
;;;   3. Durable Cold-Start A/B PackStore Persistence (`REQ-UDEP-3`):
;;;      persists and hydrates certified L0 verdicts via `EpistemicDecisionPackStore.`.
;;;
;;; Strictly ZERO direct C/FFI imports; native `:clan/poo/type` sealed contracts.

(import (only-in :clan/poo/object .cc .def .mix .o force-object)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool Object Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse
        :tao3k/kontinuum/std/algorithms/epistemic-decision-packstore
        :tao3k/kontinuum/std/algorithms/proof-carrying-skill-cartridge
        :tao3k/kontinuum/reasoning/decision-head/decision-head
        :tao3k/kontinuum/server/wire/http-json
        (except-in :tao3k/kontinuum/server/http-plane/features/decision-stream/types
                   resolve-model-architecture-profile)
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects
        :tao3k/kontinuum/server/http-plane/features/escalation-stream/objects
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving-bridge/bridge)

(export
  +DCC-DEFAULT-ESCALATION-MAX-TOKENS+
  decision-collapse-attach-bridge-observer!
  decision-collapse-detach-bridge-observer!
  decision-collapse-build-escalation-wire
  decision-collapse-run-l2-escalation-locked!
  decision-collapse-run-l2-escalation-sliced!
  decision-collapse-persist-l0-packstore!
  decision-collapse-hydrate-l0-packstore!
  decision-collapse-attach-cartridge-bank!
  decision-collapse-seed-from-cartridge!
  decision-collapse-revoke-foreign-cartridges!
  DecisionCollapseCoordinatorContract
  derive-decision-collapse-coordinator
  DecisionCollapseCoordinator.)

(def +DCC-DEFAULT-ESCALATION-MAX-TOKENS+ 64)

;; 1. Cross-Plane Bi-Temporal Fact-Mutation Observer (`REQ-UDEP-1`).
;; Caller supplies `mu`, `dc` (`epistemic-decision-collapse`), `closed-fn` (`() -> boolean`),
;; and optional `on-event-fn` (`(op) -> void`) for telemetry accounting.
(def (decision-collapse-attach-bridge-observer! (obs-id : :symbol)
                                                mu
                                                (dc : epistemic-decision-collapse)
                                                (closed-fn : :procedure)
                                                (on-event-fn #f))
  (epistemic-register-fact-observer!
    obs-id
    (lambda (op mask _fact-id _world-ep)
      (when (or (eq? op 'policy-bump)
                (and (fixnum? mask) (fx> mask 0)))
        (serving-guarded-observer-dispatch!
          mu
          closed-fn
          (lambda ()
            (cond
              ((eq? op 'retract)
               (epistemic-decision-collapse-retract-facts! dc mask)
               (when (procedure? on-event-fn) (on-event-fn 'retract)))
              ((or (eq? op 'commit-fact-change) (eq? op 'mutate))
               (epistemic-decision-collapse-commit-fact-change! dc mask)
               (when (procedure? on-event-fn) (on-event-fn 'commit-fact-change)))
              ((eq? op 'reverify-mutated)
               (epistemic-decision-collapse-reverify-facts! dc mask #t)
               (when (procedure? on-event-fn) (on-event-fn 'reverify-mutated)))
              ((eq? op 'reverify)
               (epistemic-decision-collapse-reverify-facts! dc mask #f)
               (when (procedure? on-event-fn) (on-event-fn 'reverify)))
              ((eq? op 'policy-bump)
               (epistemic-decision-collapse-bump-policy-epoch! dc)
               (when (procedure? on-event-fn) (on-event-fn 'policy-bump)))))))))
  obs-id)

(def (decision-collapse-detach-bridge-observer! (obs-id : :symbol))
  (epistemic-unregister-fact-observer! obs-id)
  (void))

;; 2. Build deterministic Tier-2 escalation chat wire continuing from the epistemic wire anchor.
(def (decision-collapse-build-escalation-wire (state-a : :t)
                                              (question : :string)
                                              (options : :list)
                                              (top-opt : :string)
                                              (top-prob : :flonum)
                                              (custom-prompt #f)) => :string
  (let* ((full-s (if (pair? state-a) (string-append (car state-a) (cdr state-a)) state-a))
         (opts-s (let lp ((xs options) (i 0) (acc ""))
                   (if (null? xs)
                     acc
                     (lp (cdr xs) (fx+ i 1)
                         (string-append acc (if (fx> i 0) "; " "")
                                        "[" (number->string i) "] " (car xs))))))
         (ask    (if (and (string? custom-prompt) (fx> (string-length custom-prompt) 0))
                   custom-prompt
                   (string-append
                     "Tier-1 decision confidence was below threshold (top candidate: "
                     top-opt " at p=" (number->string top-prob)
                     "). Provide a concise, grounded resolution choosing among: "
                     opts-s))))
    (string-append
      +dh-system-prompt+
      "\x01;user\x02;State:\n" full-s "\n\nQuestion:\n" question "\n\n" ask)))

;; 3. Automatic Tier-1 -> Tier-2 Prefix-Anchored Autoregressive Escalation (`REQ-UDEP-2`).
;; Caller MUST hold `rt.mu`. Uses epoch-validated prefix anchor when `pcache`
;; is provided, applies `</think>` de-echo, and streams chunks when `writer` is non-#f.
;; Returns `(values full-text prompt-toks saved-toks n-gen decode-ms)`.
(def (decision-collapse-run-l2-escalation-locked! sess
                                                  pcache
                                                  (state-a : :t)
                                                  (question : :string)
                                                  (options : :list)
                                                  (top-opt : :string)
                                                  (top-prob : :flonum)
                                                  (world-epoch : :fixnum)
                                                  (policy-epoch : :fixnum)
                                                  (enable-thinking? : :boolean)
                                                  (max-toks : :fixnum)
                                                  (custom-prompt #f)
                                                  (writer #f)
                                                  (req-id : :string := "")
                                                  (model-name : :string := "")
                                                  (is-chat? : :boolean := #t))
  (let* ((t0   (now-s))
         (wire (decision-collapse-build-escalation-wire
                 state-a question options top-opt top-prob custom-prompt))
         (lim  (fxmax 1 (fxmin 512 max-toks))))
    (let-values (((ptoks saved-toks)
                  (if (decision-head-prefix-cache? pcache)
                    (decision-head-prefix-cache-continue-chat!
                      pcache wire enable-thinking? world-epoch policy-epoch)
                    (values (model-session-begin-chat-ex! sess wire enable-thinking?) 0))))
      (let ((out-u8 (make-u8vector 256 0))
            (meta4  (make-u32vector 4 0))
            (parts  '())
            (n-gen  0))
        (let-values (((m19-step! m19-flush! _m19-st)
                      (make-sse-m19-deecho-filter (not enable-thinking?))))
          (let lp ((step 0))
            (when (fx< step lim)
              (let ((plen (model-session-next-piece! sess 0.0 (fx+ 200 step) out-u8 meta4)))
                (when (fx>= plen 0)
                  (let* ((is-eos? (not (fx= (u32vector-ref meta4 1) 0)))
                         (raw-s   (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) "")))
                    (unless is-eos?
                      (let ((clean (m19-step! raw-s)))
                        (set! n-gen (fx+ n-gen 1))
                        (when (fx> (string-length clean) 0)
                          (set! parts (cons clean parts))
                          (when writer
                            (write-sse-chunk! writer req-id clean model-name 0 is-chat?))))
                      (lp (fx+ step 1))))))))
          (let ((tail (m19-flush!)))
            (when (fx> (string-length tail) 0)
              (set! parts (cons tail parts))
              (when writer
                (write-sse-chunk! writer req-id tail model-name 0 is-chat?))))
          (let ((full-text (apply string-append (reverse parts)))
                (dt-ms     (* (- (now-s) t0) 1000.0)))
            (values full-text ptoks saved-toks n-gen dt-ms)))))))

;; REQ-DELC-66: Off-lock sliced L2 autoregressive escalation.
;; Acquires the caller's runtime lock ONLY for prefill and bounded compute slices
;; (`<= 4` tokens), releasing the lock BEFORE every SSE socket write and yield.
;; Returns `(values full-text prompt-toks saved-toks n-gen decode-ms)`.
(def (decision-collapse-run-l2-escalation-sliced! (with-compute-lock-fn : :procedure)
                                                  (live-sess-fn : :procedure)
                                                  pcache
                                                  (state-a : :t)
                                                  (question : :string)
                                                  (options : :list)
                                                  (top-opt : :string)
                                                  (top-prob : :flonum)
                                                  (world-epoch : :fixnum)
                                                  (policy-epoch : :fixnum)
                                                  (enable-thinking? : :boolean)
                                                  (max-toks : :fixnum)
                                                  (custom-prompt #f)
                                                  (writer #f)
                                                  (req-id : :string := "")
                                                  (model-name : :string := "")
                                                  (is-chat? : :boolean := #t))
  (let* ((t0     (now-s))
         (wire   (decision-collapse-build-escalation-wire
                   state-a question options top-opt top-prob custom-prompt))
         (lim    (fxmax 1 (fxmin 512 max-toks)))
         (out-u8 (make-u8vector 256 0))
         (meta4  (make-u32vector 4 0))
         (parts  '())
         (n-gen  0))
    (let-values (((m19-step! m19-flush! _m19-st)
                  (make-sse-m19-deecho-filter (not enable-thinking?))))
      (let-values (((ptoks saved-toks _steps _ch)
                    (execute-off-lock-l2-escalation!
                      with-compute-lock-fn
                      (lambda ()
                        (let ((sess (live-sess-fn)))
                          (if (not sess)
                            (values 0 0 0)
                            (let-values (((pt sv)
                                          (if (decision-head-prefix-cache? pcache)
                                            (decision-head-prefix-cache-continue-chat!
                                              pcache wire enable-thinking? world-epoch policy-epoch)
                                            (values (model-session-begin-chat-ex! sess wire enable-thinking?) 0))))
                              (values pt sv lim)))))
                      (lambda (channel cur-step slice-lim)
                        (let ((sess (live-sess-fn)))
                          (if (not sess)
                            (values #f #f 0)
                            (let lp ((k 0) (cont? #t))
                              (if (or (not cont?) (fx>= k slice-lim))
                                (values cont? #f k)
                                (let ((plen (model-session-next-piece! sess 0.0 (fx+ 200 (fx+ cur-step k)) out-u8 meta4)))
                                  (if (and (fx>= plen 0) (fx= (u32vector-ref meta4 1) 0))
                                    (let* ((raw-s (if (fx> plen 0) (utf8->string (subu8vector out-u8 0 plen)) ""))
                                           (clean (m19-step! raw-s)))
                                      (set! n-gen (fx+ n-gen 1))
                                      (when (fx> (string-length clean) 0)
                                        (set! parts (cons clean parts))
                                        (decoupled-sse-enqueue-chunk! channel 'delta clean))
                                      (lp (fx+ k 1) #t))
                                    (lp k #f))))))))
                      (lambda (chunk)
                        (let ((kind (decoupled-sse-chunk-kind chunk))
                              (pay  (decoupled-sse-chunk-payload chunk)))
                          (cond
                            ((and (eq? kind 'delta) (string? pay))
                             (when writer
                               (write-sse-chunk! writer req-id pay model-name 0 is-chat?)))
                            ((eq? kind 'done)
                             (let ((tail (m19-flush!)))
                               (when (fx> (string-length tail) 0)
                                 (set! parts (cons tail parts))
                                 (when writer
                                   (write-sse-chunk! writer req-id tail model-name 0 is-chat?)))))))))))
        (let ((full-text (apply string-append (reverse parts)))
              (dt-ms     (* (- (now-s) t0) 1000.0)))
          (values full-text ptoks saved-toks n-gen dt-ms))))))

;; 4. Durable Cold-Start A/B PackStore Persist & Hydrate Wrappers (`REQ-UDEP-3`).
(def (decision-collapse-persist-l0-packstore! (store-dir : :string)
                                              (dc : epistemic-decision-collapse)
                                              (model-id : :string)
                                              (head-kind : :string))
  (decision-packstore-commit! store-dir dc model-id head-kind))

(def (decision-collapse-hydrate-l0-packstore! (store-dir : :string)
                                              (dc : epistemic-decision-collapse)
                                              (model-id : :string)
                                              (head-kind : :string))
  (decision-packstore-hydrate! store-dir dc model-id head-kind))

;; 5. Proof-Carrying Skill-Cartridge Bank Coupling (`REQ-LCRC-1`).
(def (decision-collapse-attach-cartridge-bank! (bank : skill-cartridge-bank)
                                               (dc : epistemic-decision-collapse))
  (skill-cartridge-bank-attach-collapse! bank dc)
  (.o attached: #t foreign-rev-epoch: (skill-cartridge-bank-foreign-revocation-epoch bank)))

(def (decision-collapse-seed-from-cartridge! (bank : skill-cartridge-bank)
                                             (decision-key : :fixnum)
                                             (dc : epistemic-decision-collapse)) => :boolean
  (skill-cartridge-bank-seed-collapse! bank decision-key dc))

(def (decision-collapse-revoke-foreign-cartridges! (bank : skill-cartridge-bank)) => :fixnum
  (skill-cartridge-bank-revoke-foreign! bank))

;; ============================================================================
;; Native `:clan/poo/type` Sealed Record + Function. + `.mix` Contract
;; ============================================================================

(define-type (DccCommitReceiptType @ Type.)
  .element?: decision-packstore-commit-receipt?)

(define-type (DccHydrateReceiptType @ Type.)
  .element?: decision-packstore-hydrate-receipt?)

(define-type DecisionCollapseCoordinatorContract
  (.cc (Record coordinator-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               default-escalation-max-tokens: [Integer]
               detach-observer!: [(.cc Function. inputs: [Symbol] outputs: [Object])]
               persist-l0!: [(.cc Function. inputs: [String EpistemicDecisionCollapseSlabType String String] outputs: [DccCommitReceiptType])]
               hydrate-l0!: [(.cc Function. inputs: [String EpistemicDecisionCollapseSlabType String String] outputs: [DccHydrateReceiptType])]
               attach-cartridge-bank!: [(.cc Function. inputs: [SkillCartridgeBankType EpistemicDecisionCollapseSlabType] outputs: [Object])]
               seed-from-cartridge!: [(.cc Function. inputs: [SkillCartridgeBankType Integer EpistemicDecisionCollapseSlabType] outputs: [Bool])]
               revoke-foreign!: [(.cc Function. inputs: [SkillCartridgeBankType] outputs: [Integer])])
       identity: 'server/http-plane/decision-collapse-coordinator-contract
       sealed: #t))

(.def DecisionCollapseCoordinator.
  coordinator-id: 'unified-decision-collapse-coordinator
  zero-ffi?: #t
  default-escalation-max-tokens: +DCC-DEFAULT-ESCALATION-MAX-TOKENS+
  detach-observer!: (lambda (id) (decision-collapse-detach-bridge-observer! id) (.o detached: #t))
  persist-l0!: decision-collapse-persist-l0-packstore!
  hydrate-l0!: decision-collapse-hydrate-l0-packstore!
  attach-cartridge-bank!: decision-collapse-attach-cartridge-bank!
  seed-from-cartridge!: decision-collapse-seed-from-cartridge!
  revoke-foreign!: decision-collapse-revoke-foreign-cartridges!)

(force-object DecisionCollapseCoordinator.)

(def (derive-decision-collapse-coordinator (overrides :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overrides DecisionCollapseCoordinator.)))
    (unless (element? DecisionCollapseCoordinatorContract derived)
      (error "derive-decision-collapse-coordinator: derived object violates sealed contract" derived))
    (force-object derived)
    derived))
