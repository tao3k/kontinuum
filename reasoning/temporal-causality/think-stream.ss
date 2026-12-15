;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `ascent-think` (ADR-0073 Plane B):
;;; Supervised Actor-Fanout `:std/actor` Lane-B Co-Processor, Incremental `<think>`
;;; Clause Extractor, and Lock-Free SRFI-230 Verdict Handoff
;;; (`reasoning/temporal-causality/think-stream.ss`).
;;;
;;; Strictly ZERO dependency on `server/` — serving adapters only attach/detach
;;; request IDs and pass a tokenizer decode/encode closure.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-find-sub)
        :std/sync/completion
        :tao3k/kontinuum/std/ops/completion-gate
        "store.ss"
        "think-risk-semiring.ss"
        "think-deduction.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-receive host-thread-send host-thread-spawn/name))

(export (struct-out ascent-think-stream)
        proto:/kontinuum-ascent-think
        spawn-ascent-think-coprocessor!
        stop-ascent-think-coprocessor!
        ascent-think-probe-async
        install-ascent-think-coprocessor!
        shutdown-ascent-think-coprocessor!
        ascent-extract-clause-facts
        attach-req-ascent-think-stream!
        detach-req-ascent-think-stream!
        lookup-req-ascent-think-stream
        ascent-think-set-frontier!
        ascent-think-advance-floors!
        ascent-think-unified-rewind-floor
        ascent-think-last-culprit-cut-pos
        ascent-think-bump-lineage-epoch!
        ascent-think-request-rewind!
        ascent-think-sync-effect-ledger!
        ascent-think-guarded-rewind-with-ledger!
        ascent-think-emit-certified-handoff
        ascent-think-consume-pending-rewind!
        temporal-causality-retract-and-rewind-think!
        ascent-think-observe-certified-fact!
        ascent-think-observe-conformal-fact!
        ascent-think-observe-piece!
        ascent-think-observe-token!
        ascent-think-stage-forced-drafts!
        ascent-think-await-pending!
        ascent-think-coprocessor-telemetry
        reset-ascent-think-coprocessor-metrics! think-stream-fault-count reset-think-stream-fault-count!)

(def *think-stream-fault-count* (make-atomic-fxbox 0))
(def (think-stream-fault-count) => :fixnum (atomic-fxbox-ref *think-stream-fault-count* (memory-order acquire)))
(def (reset-think-stream-fault-count!) => :void (atomic-fxbox-set! *think-stream-fault-count* 0 (memory-order release)) (void))
(def (%think-stream-record-fault! _e) (atomic-fxbox-fetch-add! *think-stream-fault-count* 1 (memory-order relaxed)) (void))

(def *at-stream-clauses*    (make-fx-counter 0))
(def *at-stream-injects*    (make-fx-counter 0))
(def *at-stream-rewinds*    (make-fx-counter 0))
(def *at-rewinds-consumed* (make-fx-counter 0))
(def *at-stream-mu*         (make-completion-fifo-gate 'kont-ascent-think-live))
(def *at-stream-actor-box*  (make-atomic-box #f))
(def *at-streams-mu*      (make-completion-fifo-gate 'kont-ascent-think-streams))
(def *at-streams*         (make-hash-table))
(def *at-streams-count*   (make-fx-counter 0))

;; Per-request live `<think>` streaming state machine with per-stream completion-gate
;; and lock-free SRFI-230 Lane-B verdict handoff (`pending-state`: 0=idle, 1=running-lane-b, 2=ready).
(defstruct ascent-think-stream
  ((mu                  :  :object)
   (spec                :  ascent-think-spec)
   (audit-0ulp?         :  :boolean)
   (in-think?           :- :boolean)
   (closed?             :- :boolean)
   (buf                 :- :string)
   (extracted-facts     :- :list)
   (pending-state       :  :object)
   (pending-verdict     :- :object)
   (pending-comp        :- :object)
   (forced-inject-toks  :- :list)
   (rewind-requested?   :- :boolean)
   (last-verdict        :- :object)
   ;; C5 x C7 x C8 formal invariants (CALM frontier, opaque frame, immutable floor, rewind rank):
   (frontier-closed?    :- :boolean)
   (opaque-frame?       :- :boolean)
   (sse-flushed-pos     :- :fixnum)
   (committed-tool-pos  :- :fixnum)
   (rewinds-used        :- :fixnum)
   (max-rewinds         :- :fixnum)
   (lineage-epoch       :- :fixnum)
   (last-culprit-cut-pos :- :fixnum))
  final: #t
  id: tao3k/kontinuum#ascent-think-stream)

(def (reset-ascent-think-coprocessor-metrics!) => :void
  (reset-ascent-think-deduction-metrics!)
  (fx-counter-set! *at-stream-clauses* 0)
  (fx-counter-set! *at-stream-injects* 0)
  (fx-counter-set! *at-stream-rewinds* 0)
  (fx-counter-set! *at-rewinds-consumed* 0)
  (void))

;;; =========================================================================
;;; 1. Supervised Actor-Fanout `:std/actor` Lane-B Co-Processor
;;; =========================================================================

(def proto:/kontinuum-ascent-think "/tao3k/kontinuum/reasoning/temporal-causality/v1")

(def (%dispatch-coprocessor-msg msg)
  (match msg
    (['probe spec clause-facts audit-0ulp?]
     (ascent-deduce-think-state
       (:- spec ascent-think-spec) (:- clause-facts :list) (:- audit-0ulp? :boolean)))
    (['probe spec clause-facts audit-0ulp? frontier-closed? opaque-frame? rewinds-used max-rewinds]
     (ascent-deduce-think-state
       (:- spec ascent-think-spec) (:- clause-facts :list) (:- audit-0ulp? :boolean)
       (:- frontier-closed? :boolean) (:- opaque-frame? :boolean)
       (:- rewinds-used :fixnum) (:- max-rewinds :fixnum)))
    (['decide universe pos neg q]
     (ascent-decide-from-receipts
       (:- universe :list) (:- pos :list) (:- neg :list) (:- q :list)))
    (['probe-stream st-obj clause-facts]
     (using (st (:- st-obj ascent-think-stream) :- ascent-think-stream)
       ;; Snapshot full C5 x C7 x C8 frontier/opaque/rewind state under `st.mu`!
       (let-values (((fc? opq? rused rmax)
                     (with-completion-fifo-gate st.mu
                       (values st.frontier-closed? st.opaque-frame? st.rewinds-used st.max-rewinds))))
         (let ((vd (with-catch
                     (lambda (_e)
                       (fx-counter-cas! st.pending-state 1 0)
                       #f)
                     (lambda ()
                       (ascent-deduce-think-state
                         st.spec (:- clause-facts :list) st.audit-0ulp?
                         fc? opq? rused rmax)))))
           (when vd
             (set! st.pending-verdict vd)
             (fx-counter-set! st.pending-state 2))
           (or vd 'error)))))
    (_ 'stopped)))

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/sync/atomic) #t))
  (import :std/actor)
  (def (%actor-call-async peer msg proto timeout: (timeo 5.0))
    (actor-call-async (:- peer Peer) msg proto timeout: timeo))

  (def (spawn-ascent-think-coprocessor!)
    (let* ((ready (make-completion 'ascent-think-coprocessor-ready))
           (th
            (host-thread-spawn/name 'kont-ascent-think
              (lambda ()
                (completion-try-post! ready #t)
                (let loop ()
                  (<- protocol: proto:/kontinuum-ascent-think
                      ('stop
                       (--> 'stopped))
                      (msg
                       (--> (%dispatch-coprocessor-msg msg))
                       (loop))))))))
      (completion-wait! ready)
      (LocalActor th)))

  (def (stop-ascent-think-coprocessor! actor-ref) => :symbol
    (when actor-ref
      (with-catch %think-stream-record-fault!
        (lambda ()
          (actor-call (:- actor-ref Peer) 'stop proto:/kontinuum-ascent-think timeout: 5.0))))
    'stopped))
 (else
  (def (%actor-call-async peer msg _proto timeout: (_timeo 5.0))
    (let ((c (make-completion 'ascent-think-async)))
      (host-thread-send peer (cons msg c))
      c))

  (def (spawn-ascent-think-coprocessor!)
    (let* ((ready (make-completion 'ascent-think-coprocessor-ready))
           (th
            (host-thread-spawn/name 'kont-ascent-think
              (lambda ()
                (completion-post! ready #t)
                (let loop ()
                  (let* ((env (host-thread-receive))
                         (msg (car env))
                         (rep (cdr env)))
                    (if (eq? msg 'stop)
                      (completion-post! rep 'stopped)
                      (begin
                        (completion-post! rep (%dispatch-coprocessor-msg msg))
                        (loop)))))))))
      (completion-wait! ready)
      th))

  (def (stop-ascent-think-coprocessor! actor-ref) => :symbol
    (when actor-ref
      (with-catch %think-stream-record-fault!
        (lambda ()
          (let ((c (make-completion 'ascent-think-stop)))
            (host-thread-send actor-ref (cons 'stop c))
            (completion-wait! c)))))
    'stopped)))

(def (ascent-think-probe-async actor-ref (spec : ascent-think-spec)
                               (clause-facts : :list)
                               (audit-0ulp? : :boolean := #f)
                               (frontier-closed? : :boolean := #t)
                               (opaque-frame? : :boolean := #f)
                               (rewinds-used : :fixnum := 0)
                               (max-rewinds : :fixnum := 3))
  (%actor-call-async actor-ref
                     ['probe spec clause-facts audit-0ulp?
                             frontier-closed? opaque-frame? rewinds-used max-rewinds]
                     proto:/kontinuum-ascent-think timeout: 5.0))

(def (install-ascent-think-coprocessor!) => :boolean
  (if (atomic-box-ref *at-stream-actor-box* (memory-order acquire))
    #t
    (:- (with-completion-fifo-gate *at-stream-mu*
          (unless (atomic-box-ref *at-stream-actor-box* (memory-order acquire))
            (atomic-box-set! *at-stream-actor-box*
                             (spawn-ascent-think-coprocessor!)
                             (memory-order release)))
          #t)
        :boolean)))

(def (shutdown-ascent-think-coprocessor!) => :symbol
  (let ((a (with-completion-fifo-gate *at-stream-mu*
             (atomic-box-swap! *at-stream-actor-box* #f (memory-order acquire-release)))))
    (stop-ascent-think-coprocessor! a)))

;;; =========================================================================
;;; 2. Live Streaming `<think>` Clause Extractor & Lock-Free Verdict Handoff
;;; =========================================================================

(def (%str-find-sub (hay : :string) (needle : :string) (start : :fixnum := 0)) => :fixnum
  (let ((hlen (string-length hay))
        (nlen (string-length needle)))
    (if (or (fx<= nlen 0) (fx< start 0) (fx> (fx+ start nlen) hlen))
      -1
      (let ((r (str-find-sub hay needle start)))
        (if (fixnum? r) r -1)))))

(def (%trim-atom (s : :string)) => :string
  (let* ((n (string-length s))
         (a (let lp ((i 0))
              (if (and (fx< i n) (or (char-whitespace? (string-ref s i))
                                     (char=? (string-ref s i) #\")))
                (lp (fx+ i 1))
                i)))
         (b (let lp ((i n))
              (if (and (fx> i a) (or (char-whitespace? (string-ref s (fx- i 1)))
                                     (char=? (string-ref s (fx- i 1)) #\")))
                (lp (fx- i 1))
                i))))
    (substring s a b)))

(def (%split-comma-3 (body : :string)) => :list
  (let ((n (string-length body)))
    (let lp ((i 0) (seg 0) (acc '()))
      (cond
       ((fx>= i n)
        (let ((parts (reverse (cons (%trim-atom (substring body seg n)) acc))))
          (if (and (fx= (length parts) 3)
                   (fx> (string-length (car parts)) 0)
                   (fx> (string-length (cadr parts)) 0)
                   (fx> (string-length (caddr parts)) 0))
            (list (string->symbol (car parts))
                  (string->symbol (cadr parts))
                  (string->symbol (caddr parts)))
            '())))
       ((char=? (string-ref body i) #\,)
        (lp (fx+ i 1) (fx+ i 1) (cons (%trim-atom (substring body seg i)) acc)))
       (else (lp (fx+ i 1) seg acc))))))

;;; Extract structured `(subj pred obj)` logical facts from `<think>` prose clauses
;;; (`fact(s, p, o)` or `assert(s, p, o)`). Pure deterministic O(len) scanner.
(def (ascent-extract-clause-facts (text : :string)) => :list
  (let lp ((pos 0) (acc '()))
    (let* ((p1 (%str-find-sub text "fact(" pos))
           (p2 (%str-find-sub text "assert(" pos))
           (hit (cond ((and (fx>= p1 0) (fx>= p2 0)) (if (fx< p1 p2) (cons p1 5) (cons p2 7)))
                      ((fx>= p1 0) (cons p1 5))
                      ((fx>= p2 0) (cons p2 7))
                      (else #f))))
      (if (not hit)
        (reverse acc)
        (let* ((open-end (fx+ (car hit) (cdr hit)))
               (close-i  (%str-find-sub text ")" open-end)))
          (if (fx< close-i 0)
            (reverse acc)
            (let ((triple (%split-comma-3 (substring text open-end close-i))))
              (lp (fx+ close-i 1)
                  (if (pair? triple) (cons triple acc) acc)))))))))

(def (attach-req-ascent-think-stream! (req-id : :string)
                                      (spec : ascent-think-spec)
                                      (audit-0ulp? : :boolean := #f)
                                      (max-rewinds : :fixnum := 4))
  => ascent-think-stream
  (let ((st (make-ascent-think-stream
              (make-completion-fifo-gate 'kont-ascent-think-stream)
              spec audit-0ulp? #f #f "" '()
              (make-fx-counter 0) #f #f '() #f #f
              #t #f 0 0 0 (fxmax 0 max-rewinds) 1 0)))
    (with-completion-fifo-gate *at-streams-mu*
      (unless (hash-get *at-streams* req-id)
        (fx-counter-add! *at-streams-count* 1))
      (hash-put! *at-streams* req-id st))
    st))

;; C7 x C5 CALM & opaque-frame (`desc.isTop`) control:
;; Plane B non-monotone early `</think>` closure fires ONLY when `frontier-closed? == #t`
;; and `opaque-frame? == #f` (`EscapeVelocityComposition.lean` Seam C7 x C5).
(def (ascent-think-set-frontier! (req-id : :string)
                                 (frontier-closed? : :boolean)
                                 (opaque-frame? : :boolean := #f)) => :boolean
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      #f
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (set! s.frontier-closed? frontier-closed?)
              (set! s.opaque-frame? opaque-frame?)
              #t)
            :boolean)))))

;; C5 x C8 Unified Immutable Rewind Floor (`max(sseFlushed, maxCommittedToolPos)`):
;; monotonically advances both floors so external tool writes buffered inside `<think>`
;; prior to SSE flush are NEVER replayed on rewind.
(def (ascent-think-advance-floors! (req-id : :string)
                                   (sse-pos : :fixnum)
                                   (tool-pos : :fixnum)) => :fixnum
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      0
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (when (fx> sse-pos s.sse-flushed-pos)
                (set! s.sse-flushed-pos sse-pos))
              (when (fx> tool-pos s.committed-tool-pos)
                (set! s.committed-tool-pos tool-pos))
              (fxmax s.sse-flushed-pos s.committed-tool-pos))
            :fixnum)))))

(def (ascent-think-unified-rewind-floor (req-id : :string)) => :fixnum
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      0
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (fxmax s.sse-flushed-pos s.committed-tool-pos))
            :fixnum)))))

;; C5 x C8 Checked Surgical Rewind Request:
;; Enforces `not s.closed?`, `p_min >= max(sseFlushed, maxCommittedToolPos)`,
;; AND C8 ranking function `maxRewinds - bRewinds > 0` atomically under `s.mu`.
(def (ascent-think-request-rewind! (req-id : :string) (target-pos : :fixnum)) => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      'none
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (let ((floor (fxmax s.sse-flushed-pos s.committed-tool-pos)))
                (cond
                 (s.closed? 'unresolved)
                 ((fx< target-pos floor) 'unresolved)
                 ((fx>= s.rewinds-used s.max-rewinds) 'unresolved)
                 (else
                  (set! s.rewinds-used (fx+ s.rewinds-used 1))
                  (set! s.rewind-requested? #t)
                  (fx-counter-add! *at-stream-rewinds* 1)
                  'rewind-admitted))))
            :symbol)))))

;; Joint M10 x M15 x M18b: Sync `committed-tool-pos` floor directly from
;; `ToolEffectLedger.` irreversible tool watermark.
(def (ascent-think-sync-effect-ledger! (req-id : :string) ledger) => :fixnum
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (or (not (ascent-think-stream? st))
            (not (tool-effect-ledger? ledger)))
      0
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (let ((irrev-fl (:- (tool-effect-ledger-irreversible-floor ledger) :fixnum)))
                (when (fx> irrev-fl s.committed-tool-pos)
                  (set! s.committed-tool-pos irrev-fl))
                (fxmax s.sse-flushed-pos s.committed-tool-pos)))
            :fixnum)))))

;; Joint M10 x M15 x M18b Guarded Surgical Rewind + Atomic Inverse Compensation:
;; 1. Fails closed (`'unresolved`) if stream is already closed.
;; 2. Checks unified floor `max(sse-flushed-pos, irreversible-floor)` and rejects
;;    any overlap with `irreversible-mask` fail-closed (`'unresolved`).
;; 3. Atomically compensates targeted compensable tools in `ledger` BEFORE
;;    admitting the GDN/Lineage rewind request.
(def (ascent-think-guarded-rewind-with-ledger! (req-id : :string)
                                               ledger
                                               (target-pos : :fixnum)
                                               (rewind-mask : :fixnum)) => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (or (not (ascent-think-stream? st))
            (not (tool-effect-ledger? ledger)))
      'none
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (let ((irrev-fl (:- (tool-effect-ledger-irreversible-floor ledger) :fixnum)))
                (when (fx> irrev-fl s.committed-tool-pos)
                  (set! s.committed-tool-pos irrev-fl))
                (let ((floor (fxmax s.sse-flushed-pos s.committed-tool-pos)))
                  (cond
                   (s.closed? 'unresolved)
                   ((fx< target-pos floor) 'unresolved)
                   ((fx>= s.rewinds-used s.max-rewinds) 'unresolved)
                   ((not (tool-effect-ledger-guarded-rewind-compensate!
                           ledger target-pos s.sse-flushed-pos rewind-mask))
                    'unresolved)
                   (else
                    (set! s.rewinds-used (fx+ s.rewinds-used 1))
                    (set! s.rewind-requested? #t)
                    (fx-counter-add! *at-stream-rewinds* 1)
                    'rewind-admitted)))))
            :symbol)))))

;; Joint M11 x M16 x M18a: Emit a typed constant-size Causal-Contract Handoff
;; Envelope whose `think-closed?` flag strictly reflects `s.closed?` (so any
;; mid-`<think>` handoff is blocked fail-closed by downstream firewalls).
(def (ascent-think-emit-certified-handoff (req-id : :string)
                                          firewall
                                          (ledger #f)
                                          (fact-subset #f)
                                          (payload-slots : :fixnum := 1))
  (let* ((st (lookup-req-ascent-think-stream req-id))
         (closed? (if (ascent-think-stream? st)
                    (using (s st :- ascent-think-stream)
                      (with-completion-fifo-gate s.mu s.closed?))
                    #f)))
    (causal-handoff-emit-envelope
      firewall ledger fact-subset payload-slots #t closed?)))

;; M17: Bounded-wave rewind consumer called from `spec-batch.ss` after each decode wave.
;; Atomically checks & clears `rewind-requested?` under `s.mu` so zero rewind signals are dropped.
(def (ascent-think-consume-pending-rewind! (req-id : :string)) => :boolean
  (if (fx<= (fx-counter-ref *at-streams-count*) 0)
    #f
    (let ((st (lookup-req-ascent-think-stream req-id)))
      (if (not (ascent-think-stream? st))
        #f
        (using (s st :- ascent-think-stream)
          (:- (with-completion-fifo-gate s.mu
                (if s.rewind-requested?
                  (begin
                    (set! s.rewind-requested? #f)
                    (fx-counter-add! *at-rewinds-consumed* 1)
                    #t)
                  #f))
              :boolean))))))

;; Unified Bi-Temporal Causality x Live `<think>` Bridge:
;; Retracts `fact-id` in `fs` at `(valid-time, knowledge-time)`, computes upstream
;; TMS reverse-dependency invalidation closure, and if the affected cone is non-empty
;; (or the retracted fact matches), admits a checked surgical rewind on `req-id`
;; respecting `unified-rewind-floor` and `max-rewinds`!
;; Returns `(values fact-resp affected-conclusions rewind-verdict)`.
(def (temporal-causality-retract-and-rewind-think!
       (fs : fact-store)
       (req-id : :string)
       (fact-id : :string)
       (target-pos : :fixnum)
       (label : :string := "retracted")
       (valid-time : :fixnum := 0)
       (knowledge-time : :fixnum := 0))
  (let* ((resp     (fact-store-upsert! fs fact-id #f 0.0 label valid-time knowledge-time))
         (tms-plan (and (hash-table? resp) (hash-get resp "invalidation_plan")))
         (affected (if (hash-table? tms-plan)
                     (or (hash-get tms-plan "affected_conclusion_identities") '())
                     '()))
         (verdict  (ascent-think-request-rewind! req-id target-pos)))
    (values resp affected verdict)))

;; M13 + M14: Certified sidecar / Byte-DFA / tool-boundary fact ingestion.
;; Bypasses free-prose regex completely, checks certified projection mode +
;; strict net-gain short-circuit gating, and stages clean `</think>\n\n` tokens.
(def (ascent-think-observe-certified-fact! (req-id : :string)
                                           (fact-triple : :list)
                                           (projection-mode : :symbol)
                                           (est-remaining : :fixnum)
                                           (inject-cost : :fixnum)
                                           (answer-overhead : :fixnum)
                                           (encode-fn #f)) => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      'none
      (using (s st :- ascent-think-stream)
        (let-values (((closed? facts fc? opq? rused rmax)
                      (with-completion-fifo-gate s.mu
                        (if s.closed?
                          (values #t '() #f #f 0 0)
                          (begin
                            (when (not s.in-think?) (set! s.in-think? #t))
                            (set! s.extracted-facts (append s.extracted-facts (list fact-triple)))
                            (fx-counter-add! *at-stream-clauses* 1)
                            (values #f s.extracted-facts s.frontier-closed? s.opaque-frame?
                                    s.rewinds-used s.max-rewinds))))))
          (if closed?
            'closed
            (let ((vd (ascent-deduce-certified-think-state
                        s.spec facts projection-mode
                        est-remaining inject-cost answer-overhead
                        s.audit-0ulp? fc? opq? rused rmax)))
              (%apply-stream-verdict! s vd encode-fn))))))))

(def (ascent-think-last-culprit-cut-pos (req-id : :string)) => :fixnum
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      0
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu s.last-culprit-cut-pos) :fixnum)))))

(def (ascent-think-bump-lineage-epoch! (req-id : :string)) => :fixnum
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      0
      (using (s st :- ascent-think-stream)
        (:- (with-completion-fifo-gate s.mu
              (set! s.lineage-epoch (bitwise-and (fx+ s.lineage-epoch 1) #xFFF))
              (when (fx= s.lineage-epoch 0) (set! s.lineage-epoch 1))
              s.lineage-epoch)
            :fixnum)))))

;; RFC-0004 Axiom III+: Live Conformal-Semiring Fact Ingestion & Culprit-Directed Surgical Rewind.
(def (ascent-think-observe-conformal-fact!
       (req-id : :string)
       (fact-tuple : :list)
       (projection-mode : :symbol)
       (est-remaining : :fixnum)
       (inject-cost : :fixnum)
       (answer-overhead : :fixnum)
       tau-cert-milli:       (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       completeness-witness?: (completeness-witness? : :boolean := #t)
       omit-risk-milli:      (omit-risk-milli : :integer := 280)
       encode-fn:            (encode-fn #f))
  => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      'none
      (using (s st :- ascent-think-stream)
        (let-values (((closed? facts fc? opq? rused rmax ep floor)
                      (with-completion-fifo-gate s.mu
                        (if s.closed?
                          (values #t '() #f #f 0 0 1 0)
                          (begin
                            (when (not s.in-think?) (set! s.in-think? #t))
                            (set! s.extracted-facts (append s.extracted-facts (list fact-tuple)))
                            (fx-counter-add! *at-stream-clauses* 1)
                            (values #f s.extracted-facts s.frontier-closed? s.opaque-frame?
                                    s.rewinds-used s.max-rewinds s.lineage-epoch
                                    (fxmax s.sse-flushed-pos s.committed-tool-pos)))))))
          (if closed?
            'closed
            (let-values (((vd rep)
                          (ascent-deduce-conformal-think-state
                            s.spec facts projection-mode
                            est-remaining inject-cost answer-overhead
                            lineage-epoch: ep
                            tau-cert-milli: tau-cert-milli
                            completeness-witness?: completeness-witness?
                            omit-risk-milli: omit-risk-milli
                            audit-0ulp?: s.audit-0ulp?
                            frontier-closed?: fc?
                            opaque-frame?: opq?
                            rewinds-used: rused
                            max-rewinds: rmax)))
              (using (r rep :- ascent-conformal-report)
                (when r.unsat?
                  (with-completion-fifo-gate s.mu
                    (set! s.last-culprit-cut-pos (fxmax floor r.culprit-cut-pos))))
                (let ((act (%apply-stream-verdict! s vd encode-fn)))
                  (when (eq? act 'early-rewind-contradiction)
                    (ascent-think-bump-lineage-epoch! req-id))
                  act)))))))))

(def (detach-req-ascent-think-stream! (req-id : :string)) => :void
  (when (fx> (fx-counter-ref *at-streams-count*) 0)
    (with-completion-fifo-gate *at-streams-mu*
      (when (hash-get *at-streams* req-id)
        (hash-remove! *at-streams* req-id)
        (fx-counter-add! *at-streams-count* -1))))
  (void))

(def (lookup-req-ascent-think-stream (req-id : :string))
  ;; O(1) lock-free fast-path when no requests carry an active Plane-B think-stream.
  (if (fx<= (fx-counter-ref *at-streams-count*) 0)
    #f
    (with-completion-fifo-gate *at-streams-mu*
      (hash-get *at-streams* req-id))))

(def (%apply-stream-verdict! (st : ascent-think-stream) (vd : ascent-think-verdict) encode-fn) => :symbol
  (using ((s st :- ascent-think-stream)
          (v vd :- ascent-think-verdict))
    (let-values (((res eff-kind)
                  (with-completion-fifo-gate s.mu
                    (set! s.last-verdict vd)
                    (cond
                     ((eq? v.action 'short-circuit-think)
                      ;; CALM + C7 x C5 guard: never close non-monotone `<think>` early while frontier is open or frame is opaque (`isTop`).
                      (if (or (not s.frontier-closed?) s.opaque-frame?)
                        (values 'frontier-open-deferred #f)
                        (begin
                          (set! s.closed? #t)
                          (set! s.in-think? #f)
                          (fx-counter-add! *at-stream-injects* 1)
                          (when (and (procedure? encode-fn) (fx> (string-length v.conclusion-text) 0))
                            (let ((tvec (encode-fn v.conclusion-text)))
                              (when (and (vector? tvec) (fx> (vector-length tvec) 0))
                                (set! s.forced-inject-toks (vector->list tvec)))))
                          (values 'short-circuit-think 'ascent-subgoal-solved))))
                     ((eq? v.action 'early-rewind-contradiction)
                      (if (or s.closed? (fx>= s.rewinds-used s.max-rewinds))
                        (values 'unresolved #f)
                        (begin
                          (set! s.rewinds-used (fx+ s.rewinds-used 1))
                          (set! s.rewind-requested? #t)
                          (fx-counter-add! *at-stream-rewinds* 1)
                          (values 'early-rewind-contradiction 'ascent-contradiction))))
                     (else (values v.action #f))))))
      ;; Dispatch effect strictly OUTSIDE `s.mu` so handlers cannot deadlock!
      (when eff-kind
        (ascent-think-dispatch-effect! eff-kind vd (lambda () vd)))
      (:- res :symbol))))

(def (%harvest-ready-stream-verdict! (st : ascent-think-stream) encode-fn) => :symbol
  (using (s st :- ascent-think-stream)
    (if (fx= (fx-counter-ref s.pending-state) 2)
      (let ((vd (with-completion-fifo-gate s.mu
                  (let ((cur s.pending-verdict))
                    (set! s.pending-verdict #f)
                    (set! s.pending-comp #f)
                    (fx-counter-set! s.pending-state 0)
                    cur))))
        (if (ascent-think-verdict? vd)
          (%apply-stream-verdict! s vd encode-fn)
          'continue))
      'continue)))

(def (ascent-think-await-pending! (req-id : :string) (encode-fn #f)) => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      'none
      (using (s st :- ascent-think-stream)
        (let ((comp (with-completion-fifo-gate s.mu s.pending-comp)))
          (when comp
            (with-catch
              (lambda (_e)
                ;; Reset wedged `pending-state == 1` on actor timeout/failure!
                (with-completion-fifo-gate s.mu
                  (when (fx= (fx-counter-cas! s.pending-state 1 0) 1)
                    (set! s.pending-comp #f))))
              (lambda () (completion-wait! comp))))
          (%harvest-ready-stream-verdict! s encode-fn))))))

;;; Feed one decoded text piece into request `req-id`'s live `<think>` stream.
(def (ascent-think-observe-piece! (req-id : :string) (piece : :string) (encode-fn #f)) => :symbol
  (let ((st (lookup-req-ascent-think-stream req-id)))
    (if (not (ascent-think-stream? st))
      'none
      (using (s st :- ascent-think-stream)
        (let ((h-act (%harvest-ready-stream-verdict! s encode-fn)))
          (cond
           ((or (eq? h-act 'short-circuit-think) (eq? h-act 'early-rewind-contradiction))
            h-act)
           (else
            (let-values (((tag facts fc? opq? rused rmax)
                          (with-completion-fifo-gate s.mu
                            (if s.closed?
                              (values 'closed '() #f #f 0 0)
                              (let ((next-buf (string-append s.buf piece)))
                                (when (and (not s.in-think?) (fx>= (%str-find-sub next-buf "<think>" 0) 0))
                                  (set! s.in-think? #t))
                                (when (and s.in-think? (fx>= (%str-find-sub next-buf "</think>" 0) 0))
                                  (set! s.in-think? #f)
                                  (set! s.closed? #t))
                                (let ((facts (if s.in-think? (ascent-extract-clause-facts next-buf) '())))
                                  (if (pair? facts)
                                    (begin
                                      (set! s.buf "")
                                      (set! s.extracted-facts (append s.extracted-facts facts))
                                      (fx-counter-add! *at-stream-clauses* (length facts))
                                      (values 'probe s.extracted-facts s.frontier-closed? s.opaque-frame?
                                              s.rewinds-used s.max-rewinds))
                                    (begin
                                      (let ((blen (string-length next-buf)))
                                        (set! s.buf (if (fx> blen 256) (substring next-buf (fx- blen 256) blen) next-buf)))
                                      (values 'continue '() #f #f 0 0)))))))))
              (cond
               ((eq? tag 'closed) 'closed)
               ((eq? tag 'continue) 'continue)
               (else
                (let ((actor (atomic-box-ref *at-stream-actor-box* (memory-order acquire))))
                  (if (and actor
                           (fx= (fx-counter-cas! s.pending-state 0 1) 0))
                    (let ((comp (with-catch
                                  (lambda (_e)
                                    ;; Reset `pending-state` 1 -> 0 if dispatch fails!
                                    (fx-counter-cas! s.pending-state 1 0)
                                    #f)
                                  (lambda ()
                                    (%actor-call-async actor
                                                       ['probe-stream s facts]
                                                       proto:/kontinuum-ascent-think timeout: 5.0)))))
                      (if comp
                        (begin
                          (with-completion-fifo-gate s.mu (set! s.pending-comp comp))
                          'probe-dispatched)
                        (let ((vd (ascent-deduce-think-state
                                    s.spec facts s.audit-0ulp? fc? opq? rused rmax)))
                          (%apply-stream-verdict! s vd encode-fn))))
                    (let ((vd (ascent-deduce-think-state
                                s.spec facts s.audit-0ulp? fc? opq? rused rmax)))
                      (%apply-stream-verdict! s vd encode-fn))))))))))))))

;;; Serving-agnostic decode-loop adapter: accepts `(decode-piece-fn tok-id)` and `(encode-text-fn txt)`.
(def (ascent-think-observe-token! (req-id : :string) (tok-id : :fixnum)
                                       (decode-piece-fn : :procedure)
                                       (encode-text-fn : :procedure)) => :symbol
  (if (or (fx<= (fx-counter-ref *at-streams-count*) 0)
          (fx< tok-id 0))
    'none
    (let ((piece (decode-piece-fn tok-id)))
      (ascent-think-observe-piece!
        req-id
        (if (string? piece) piece "")
        encode-text-fn))))

;;; Pop up to `max-w` forced-closure tokens (`</think>` / verified conclusion) into `out-s32buf`.
(def (ascent-think-stage-forced-drafts! (req-id : :string) (max-w : :fixnum) (out-s32buf : :s32vector)) => :fixnum
  (if (or (fx<= max-w 0)
          (fx<= (fx-counter-ref *at-streams-count*) 0))
    0
    (let ((st (lookup-req-ascent-think-stream req-id)))
      (if (not (ascent-think-stream? st))
        0
        (using (s st :- ascent-think-stream)
          (:- (with-completion-fifo-gate s.mu
                (let ((toks s.forced-inject-toks))
                  (if (null? toks)
                    0
                    (let ((cap (fxmin max-w (s32vector-length out-s32buf))))
                      (let lp ((xs toks) (i 0))
                        (if (or (null? xs) (fx>= i cap))
                          (begin
                            (set! s.forced-inject-toks xs)
                            i)
                          (begin
                            (s32vector-set! out-s32buf i (:- (car xs) :fixnum))
                            (lp (cdr xs) (fx+ i 1)))))))))
              :fixnum))))))

(def (ascent-think-coprocessor-telemetry)
  (let ((live? (not (not (atomic-box-ref *at-stream-actor-box* (memory-order acquire))))))
    (hash ("domain"           "reasoning/temporal-causality")
          ("hot_path_wired"   #t)
          ("live_actor"       live?)
          ("active_streams"   (fx-counter-ref *at-streams-count*))
          ("live_clauses"     (fx-counter-ref *at-stream-clauses*))
          ("live_injects"     (fx-counter-ref *at-stream-injects*))
          ("live_rewinds"     (fx-counter-ref *at-stream-rewinds*))
          ("rewinds_consumed" (fx-counter-ref *at-rewinds-consumed*))
          ("probes"           (fx-counter-ref *at-probes*))
          ("short_circuits"   (fx-counter-ref *at-short-circuits*))
          ("early_rewinds"    (fx-counter-ref *at-early-rewinds*))
          ("audit_blocks"            (fx-counter-ref *at-audit-blocks*))
          ("frontier_blocks"         (fx-counter-ref *at-frontier-blocks*))
          ("rewind_budget_exhausted" (fx-counter-ref *at-rewind-budget-exhausted*))
          ("uncertified_blocks"      (fx-counter-ref *at-uncertified-blocks*))
          ("net_negative_blocks"     (fx-counter-ref *at-net-negative-blocks*))
          ("conformal_risk_blocks"   (fx-counter-ref *at-conformal-risk-blocks*))
          ("culprit_rewinds"         (fx-counter-ref *at-culprit-rewinds*))
          ("receipt_hits"            (fx-counter-ref *at-receipt-hits*))
          ("receipt_misses"   (fx-counter-ref *at-receipt-misses*))
          ("receipt_ambig"    (fx-counter-ref *at-receipt-ambig*)))))
