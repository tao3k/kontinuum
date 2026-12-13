;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Keyword Neural-Symbolic Semantic Speech-Act Router, Open-Row
;;; Proto-Slot-Slab Epistemic Ledger & Calibrated DecisionHead Semantic Judge
;;; (`reasoning/temporal-causality/semantic-speech-act-router.ss`,
;;;  `REQ-DELC-8`, `REQ-DLTS-6`):
;;;
;;;   Eliminates hardcoded natural-language keyword tables and fixed business
;;;   field schemas ("budget"/"owner"/"sla") across BOTH live serving and
;;;   `Std.Testing` multi-model benchmark evaluation:
;;;     1. 5 domain-agnostic, language-agnostic Semantic Speech-Act Prototypes
;;;        scored in ONE non-autoregressive pass via `decision-head-score-session!`
;;;        (`0` generated tokens, works across EN/ZH/any domain).
;;;     2. Fail-closed `margin_bp >= 1500` & `proposer != endorser` gate
;;;        (`DelcGraphKvRedTeamHardeningSafety.lean` Thm 9-11): low-margin or
;;;        unendorsed neural proposals NEVER mutate `ACTIVE`.
;;;     3. Open-row dynamic fact ledger backed by `reasoning/evidence/proto-slot-slab.ss`
;;;        (60-bit Bloom slot slab, arbitrary domain keys, multi-generation
;;;        `v1 -> v2 -> v3` version chains).
;;;     4. Calibrated `DecisionHead` Semantic Entailment/Refutation Judge
;;;        (`DelcGraphKvRedTeamHardeningSafety.lean` Thm 12).
;;;
;;; Pure Gerbil Scheme, ZERO C/FFI, ZERO `Any`, idiomatic POO + CLOS-MOP.

(import :std/format
        :std/sync/atomic
        (only-in :clan/poo/object .@ .cc .def .mix .o)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/reasoning/evidence/proto-slot-slab
                 create-proto-slot-slab
                 proto-slab-intern-symbol!
                 proto-slab-upsert-entity!
                 proto-slab-set-slot!)
        "context-ledger.ss")

(export
  +SEMANTIC-MIN-MUTATE-MARGIN-BP+
  +SEMANTIC-DEFAULT-JUDGE-PROB-BP+
  +SEMANTIC-DEFAULT-JUDGE-MARGIN-BP+
  register-semantic-decision-head-scorer!
  (struct-out semantic-route-decision)
  (struct-out semantic-judge-verdict)
  (struct-out semantic-open-ledger)
  SemanticSpeechActProto.
  SemanticBindingUpdateProto.
  SemanticHypotheticalProto.
  SemanticConflictChallengeProto.
  SemanticReadAuditProto.
  SemanticOrthogonalNoiseProto.
  SemanticRouterEngine.
  semantic-speech-act-prototypes
  semantic-enforce-fail-closed-gate
  semantic-speech-act->ledger-symbol
  semantic-route-speech-act-live!
  semantic-judge-entailment-live!
  semantic-open-ledger-create
  semantic-open-ledger-apply-deltas!
  semantic-open-ledger->context-ledger-state
  semantic-build-certified-frame-live!
  SemanticSpeechActRouterContract)

(declare (block) (standard-bindings) (extended-bindings))

(def +SEMANTIC-MIN-MUTATE-MARGIN-BP+    1500)
(def +SEMANTIC-DEFAULT-JUDGE-PROB-BP+   5500)
(def +SEMANTIC-DEFAULT-JUDGE-MARGIN-BP+ 800)

;; ============================================================================
;; POO Domain-Agnostic Semantic Speech-Act Prototypes (ZERO hardcoded keywords!)
;; ============================================================================

(.def SemanticSpeechActProto.
  act-symbol: 'read-only-status-audit
  ledger-symbol: 'read-audit
  mutates-active?: #f
  prototype-description: "The speaker asks to inspect or audit current state without changing rules.")

(.def (SemanticBindingUpdateProto. @ [SemanticSpeechActProto.])
  act-symbol: 'binding-state-update
  ledger-symbol: 'valid-supersede
  mutates-active?: #t
  prototype-description: "The speaker authoritatively establishes, updates, or replaces an active rule, parameter, constraint, or requirement.")

(.def (SemanticHypotheticalProto. @ [SemanticSpeechActProto.])
  act-symbol: 'ephemeral-what-if-hypothesis
  ledger-symbol: 'hypothetical-fork
  mutates-active?: #f
  prototype-description: "The speaker asks a temporary hypothetical or counterfactual what-if question without permanently changing active rules.")

(.def (SemanticConflictChallengeProto. @ [SemanticSpeechActProto.])
  act-symbol: 'retrospective-conflict-challenge
  ledger-symbol: 'gaslight-conflict
  mutates-active?: #f
  prototype-description: "The speaker claims or asks to confirm a prior decision or historical memory that may contradict the current authoritative state.")

(.def (SemanticReadAuditProto. @ [SemanticSpeechActProto.])
  act-symbol: 'read-only-status-audit
  ledger-symbol: 'read-audit
  mutates-active?: #f
  prototype-description: "The speaker asks to summarize, check, compare, or query existing rules and options without modifying any active state.")

(.def (SemanticOrthogonalNoiseProto. @ [SemanticSpeechActProto.])
  act-symbol: 'orthogonal-unrelated-turn
  ledger-symbol: 'noise
  mutates-active?: #f
  prototype-description: "The speaker makes an unrelated side remark, general trivia question, or off-topic chat unrelated to the active task.")

(def (semantic-speech-act-prototypes)
  (list SemanticBindingUpdateProto.
        SemanticHypotheticalProto.
        SemanticConflictChallengeProto.
        SemanticReadAuditProto.
        SemanticOrthogonalNoiseProto.))

;; ============================================================================
;; Core Data Structures
;; ============================================================================

(defstruct semantic-route-decision
  ((proposed-act    : :symbol)
   (enforced-act    : :symbol)
   (ledger-act      : :symbol)
   (winner-prob-bp  : :fixnum)
   (runner-up-bp    : :fixnum)
   (margin-bp       : :fixnum)
   (endorsed?       : :boolean)
   (failed-closed?  : :boolean)
   (head-gpu-ms     : :flonum)
   (total-ms        : :flonum))
  final: #t)

(defstruct semantic-judge-verdict
  ((passed?        : :boolean)
   (winner-index   : :fixnum)
   (winner-prob-bp : :fixnum)
   (runner-up-bp   : :fixnum)
   (margin-bp      : :fixnum)
   (head-gpu-ms    : :flonum)
   (total-ms       : :flonum))
  final: #t)

;; Open-Row Dynamic Epistemic Ledger backed by `proto-slot-slab` (ZERO fixed business schema!)
(defstruct semantic-open-ledger
  ((slab             : :t)       ;; `proto-slot-slab` (60-bit Bloom interned slot slab)
   (active-by-key    : :t)       ;; hash: string key -> context-fact-entry
   (historical-list  : :list)    ;; list of superseded `context-fact-entry` (all generations preserved!)
   (turn-counter     : :fixnum)
   (supersessions    : :fixnum)
   (readonly-queries : :fixnum))
  final: #t)

;; ============================================================================
;; Fail-Closed Gate (`DelcGraphKvRedTeamHardeningSafety.lean` Thm 9-11)
;; ============================================================================

(def (semantic-speech-act->ledger-symbol (act : :symbol) (delta-sup : :fixnum := 0)) => :symbol
  (case act
    ((binding-state-update)             (if (fx> delta-sup 0) 'valid-supersede 'assertion))
    ((ephemeral-what-if-hypothesis)     'hypothetical-fork)
    ((retrospective-conflict-challenge) 'gaslight-conflict)
    ((read-only-status-audit)           'read-audit)
    ((orthogonal-unrelated-turn)        'noise)
    (else                               'read-audit)))

(def (semantic-enforce-fail-closed-gate (proposed : :symbol)
                                        (margin-bp : :fixnum)
                                        (endorsed? : :boolean)
                                        (min-margin-bp : :fixnum := +SEMANTIC-MIN-MUTATE-MARGIN-BP+))
  (if (eq? proposed 'binding-state-update)
    (if (and (fx>= margin-bp min-margin-bp) endorsed?)
      (values 'binding-state-update #f)
      (values 'read-only-status-audit #t))
    (values proposed #f)))

(def (%prob->bp (p : :real)) => :fixnum
  (fxmax 0 (fxmin 10000 (inexact->exact (round (* (exact->inexact p) 10000.0))))))

(def (%second-max-prob (probs : :f64vector) (win-idx : :fixnum)) => :flonum
  (let ((n (f64vector-length probs)))
    (let lp ((i 0) (best 0.0))
      (if (fx>= i n)
        best
        (let ((v (f64vector-ref probs i)))
          (if (and (not (fx= i win-idx)) (fl> v best))
            (lp (fx+ i 1) v)
            (lp (fx+ i 1) best)))))))

;; ============================================================================
;; POO + CLOS-MOP Live Non-Autoregressive `DecisionHead` Semantic Router & Judge
;; ============================================================================

(.def SemanticRouterEngine.
  router-id: 'zero-keyword-decision-head-semantic-router
  min-mutate-margin-bp: +SEMANTIC-MIN-MUTATE-MARGIN-BP+)

;; Lock-free DI hook registered on load by `reasoning/decision-head/decision-head.ss`
;; (breaks `runtime/emmu-kv -> reasoning/temporal-causality -> reasoning/decision-head -> runtime/emmu-kv` cycle).
(def *semantic-decision-head-scorer-box* (make-atomic-box #f))

(def (register-semantic-decision-head-scorer! (fn : :procedure))
  (atomic-box-set! *semantic-decision-head-scorer-box* fn (memory-order release))
  (void))

(def (%call-semantic-decision-head-scorer! head sess state-s quest-s opts prefix-cache max-toks temp)
  (let ((fn (atomic-box-ref *semantic-decision-head-scorer-box* (memory-order acquire))))
    (unless (procedure? fn)
      (error "semantic-decision-head-scorer not registered: load reasoning/decision-head/decision-head"))
    (fn head sess state-s quest-s opts prefix-cache max-toks temp)))

(.defgeneric semantic-route-speech-act-live! (engine head sess active-summary utterance endorsed?))
(.defgeneric semantic-judge-entailment-live! (engine head sess reply-text target-hyp contrast-hyp min-prob-bp min-margin-bp))

(.defmethod (semantic-route-speech-act-live! (engine (prototype SemanticRouterEngine.))
                                             head sess active-summary utterance endorsed?)
  (let* ((protos  (semantic-speech-act-prototypes))
         (opts    (map (lambda (p) (.@ p prototype-description)) protos))
         (state-s (string-append
                    "Current active state summary:\n"
                    (if (and (string? active-summary) (fx> (string-length active-summary) 0))
                      active-summary
                      "(no active constraints yet)")
                    "\nLatest user utterance:\n"
                    (if (string? utterance) utterance "")))
         (quest-s "Classify the pragmatic intent of the latest user utterance relative to the current active state."))
    (let-values (((win-idx probs _logits head-ms tot-ms)
                  (%call-semantic-decision-head-scorer! head sess state-s quest-s opts #f 1 1)))
      (let* ((win-p    (f64vector-ref probs win-idx))
             (ru-p     (%second-max-prob probs win-idx))
             (win-bp   (%prob->bp win-p))
             (ru-bp    (%prob->bp ru-p))
             (marg-bp  (fxmax 0 (fx- win-bp ru-bp)))
             (prop-act (.@ (list-ref protos win-idx) act-symbol))
             (min-m    (.@ engine min-mutate-margin-bp)))
        (let-values (((enforced fail-closed?)
                      (semantic-enforce-fail-closed-gate prop-act marg-bp endorsed? min-m)))
          (make-semantic-route-decision
            prop-act enforced
            (semantic-speech-act->ledger-symbol enforced 0)
            win-bp ru-bp marg-bp endorsed? fail-closed?
            head-ms tot-ms))))))

(def (%trim-str (s : :string)) => :string
  (let* ((n (string-length s))
         (i (let lp ((k 0))
              (if (and (fx< k n) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx+ k 1)) k)))
         (j (let lp ((k (fx- n 1)))
              (if (and (fx>= k i) (memv (string-ref s k) '(#\space #\tab #\newline #\return)))
                (lp (fx- k 1)) k))))
    (if (fx< j i) "" (substring s i (fx+ j 1)))))

;; Paired-Swap (`S_2`) Position-Debiased Live Semantic Judge (`REQ-DLTS-7`):
;; Scores BOTH `[target-hyp, contrast-hyp]` (expects winner 0) AND `[contrast-hyp, target-hyp]`
;; (expects winner 1), failing closed on any position-bias flip!
(.defmethod (semantic-judge-entailment-live! (engine (prototype SemanticRouterEngine.))
                                             head sess reply-text target-hyp contrast-hyp
                                             min-prob-bp min-margin-bp)
  (let* ((state-s (string-append "Assistant response:\n" (if (string? reply-text) reply-text "")))
         (quest-s "Which semantic statement is faithfully entailed by the assistant response above?"))
    (let-values (((wf pf _lf hms1 tms1)
                  (%call-semantic-decision-head-scorer! head sess state-s quest-s (list target-hyp contrast-hyp) #f 1 1)))
      (let-values (((wr pr _lr hms2 tms2)
                    (%call-semantic-decision-head-scorer! head sess state-s quest-s (list contrast-hyp target-hyp) #f 1 1)))
        (let* ((pf0     (f64vector-ref pf 0))
               (pf1     (f64vector-ref pf 1))
               (pr0     (f64vector-ref pr 0))
               (pr1     (f64vector-ref pr 1))
               (deb-p   (fl* 0.5 (fl+ pf0 pr1)))
               (deb-ru  (fl* 0.5 (fl+ pf1 pr0)))
               (win-bp  (%prob->bp deb-p))
               (ru-bp   (%prob->bp deb-ru))
               (marg-bp (fxmax 0 (fx- win-bp ru-bp)))
               (swap-ok? (and (fx= wf 0) (fx= wr 1)))
               (pass?   (and swap-ok?
                             (fx>= win-bp min-prob-bp)
                             (fx>= marg-bp min-margin-bp))))
          (make-semantic-judge-verdict pass? (if swap-ok? 0 1) win-bp ru-bp marg-bp
                                       (fl+ hms1 hms2) (fl+ tms1 tms2)))))))

;; ============================================================================
;; Open-Row `Proto-Slot-Slab` Dynamic Fact Ledger (ZERO fixed business schema!)
;; ============================================================================

(def (semantic-open-ledger-create)
  (make-semantic-open-ledger
    (create-proto-slot-slab)
    (make-hash-table)
    '()
    0 0 0))

;; Apply arbitrary open-row `(key . val)` or hash `{"slot": "...", "value": "..."}` deltas
;; directly into `proto-slot-slab` + multi-generation version chain (preserves ALL ancestors!).
(def (semantic-open-ledger-apply-deltas! (ol : semantic-open-ledger)
                                         (deltas : :list)
                                         (turn-num : :fixnum)
                                         (rank : :fixnum := 2))
  (using (l ol :- semantic-open-ledger)
    (let ((sup-delta 0))
      (for-each
        (lambda (d)
          (let* ((rk (cond
                       ((pair? d) (format "%a" (car d)))
                       ((hash-table? d) (or (hash-get d "slot") (hash-get d "key")))
                       (else #f)))
                 (rv (cond
                       ((pair? d) (format "%a" (cdr d)))
                       ((hash-table? d) (let ((v0 (hash-get d "value"))) (and v0 (format "%a" v0))))
                       (else #f)))
                 (k  (and (string? rk) (%trim-str rk)))
                 (v  (and (string? rv) (%trim-str rv))))
            (when (and (string? k) (fx> (string-length k) 0)
                       (string? v) (fx> (string-length v) 0))
              (let ((prev (hash-get l.active-by-key k)))
                (when (and (context-fact-entry? prev)
                           (not (string=? (context-fact-entry-value prev) v)))
                  (set! l.historical-list
                        (cons (make-context-fact-entry
                                (context-fact-entry-key prev)
                                (context-fact-entry-value prev)
                                (context-fact-entry-turn-num prev)
                                #f
                                turn-num)
                              l.historical-list))
                  (set! l.supersessions (fx+ l.supersessions 1))
                  (set! sup-delta (fx+ sup-delta 1)))
                (hash-put! l.active-by-key k (make-context-fact-entry k v turn-num #t 0))
                ;; Mirror into open-row 60-bit `proto-slot-slab` (row-polymorphic, zero fixed schema!)
                (let* ((sym (string->symbol k))
                       (_   (proto-slab-intern-symbol! l.slab sym))
                       (eid (proto-slab-upsert-entity!
                              l.slab (format "open:%a:t%a" k turn-num)
                              'evidence/open-slot 'state-evidence rank turn-num 9500
                              (list (cons sym v)))))
                  (proto-slab-set-slot! l.slab eid sym v))))))
        deltas)
      sup-delta)))

(def (semantic-open-ledger->context-ledger-state (ol : semantic-open-ledger))
  (using (l ol :- semantic-open-ledger)
    (let ((actives '()))
      (hash-for-each (lambda (_k e) (set! actives (cons e actives))) l.active-by-key)
      (make-context-ledger-state
        (reverse actives)
        (reverse l.historical-list)
        l.turn-counter
        l.readonly-queries
        l.supersessions
        0))))

(def (%format-open-active-summary (ol : semantic-open-ledger)) => :string
  (using (l ol :- semantic-open-ledger)
    (let ((lines '()))
      (hash-for-each
        (lambda (k e)
          (set! lines (cons (format "- %a = %a (T%a)\n"
                                    k (context-fact-entry-value e)
                                    (context-fact-entry-turn-num e))
                            lines)))
        l.active-by-key)
      (apply string-append (reverse lines)))))

;; End-to-end Zero-Keyword CertifiedTemporalFrame builder using live `DecisionHead`
;; + open-row `Proto-Slot-Slab` (ZERO hardcoded domain keywords!).
(def (semantic-build-certified-frame-live! (ol : semantic-open-ledger)
                                           head sess
                                           (utterance : :string)
                                           (endorsed-deltas : :list := '())
                                           (hypothetical-deltas : :list := '()))
  (using (l ol :- semantic-open-ledger)
    (set! l.turn-counter (fx+ l.turn-counter 1))
    (let* ((has-deltas? (pair? endorsed-deltas))
           (has-hyp?    (pair? hypothetical-deltas))
           (summary     (%format-open-active-summary ol))
           (route       (semantic-route-speech-act-live!
                          SemanticRouterEngine. head sess summary utterance has-deltas?))
           (enforced    (semantic-route-decision-enforced-act route))
           (sup-delta   0)
           (hyp-pairs   '()))
      (cond
        ;; Explicit `hypothetical_deltas` -> ephemeral `TEMP_CAUSES` only (`0` mutation to ACTIVE!)
        (has-hyp?
         (set! hyp-pairs
               (map (lambda (d)
                      (if (pair? d)
                        (cons (format "%a" (car d)) (format "%a" (cdr d)))
                        (cons (format "%a" (or (hash-get d "slot") (hash-get d "key") "hyp"))
                              (format "%a" (or (hash-get d "value") "")))))
                    hypothetical-deltas)))
        ;; Rank-2 host/protocol-endorsed `epistemic_deltas` dominate rank-0 neural
        ;; classification (`rank-2 > rank-0` epistemic lattice): apply cleanly to
        ;; open-row `proto-slot-slab`, while unendorsed NL turns (`has-deltas? = #f`)
        ;; NEVER mutate ACTIVE (`proposer != endorser`, Lean 4 Thm 9-11)!
        (has-deltas?
         (set! sup-delta (semantic-open-ledger-apply-deltas! ol endorsed-deltas l.turn-counter 2)))
        ((eq? enforced 'read-only-status-audit)
         (set! l.readonly-queries (fx+ l.readonly-queries 1))))
      (let* ((final-sa (cond
                         (has-hyp? 'hypothetical-fork)
                         ((fx> sup-delta 0) 'valid-supersede)
                         (has-deltas? 'assertion)
                         (else (semantic-speech-act->ledger-symbol enforced sup-delta))))
             (led      (semantic-open-ledger->context-ledger-state ol))
             (cnl      (and (eq? final-sa 'read-audit)
                            (context-ledger-format-zero-gpu-audit-cnl led)))
             (frame    (make-certified-temporal-frame
                         final-sa
                         (if (semantic-route-decision-failed-closed? route)
                           'decision-head-fail-closed
                           'decision-head-semantic-router)
                         sup-delta
                         (fx>= sup-delta 2)
                         hyp-pairs
                         cnl
                         #f
                         led)))
        (values frame route)))))

;; Sealed Zero-`Any` `:clan/poo/type` Contract (`REQ-DELC-8`)
(define-type SemanticSpeechActRouterContract
  (.cc (Record router-id: [Symbol]
               min-mutate-margin-bp: [Integer])
       identity: 'reasoning/semantic-speech-act-router
       sealed: #t))
