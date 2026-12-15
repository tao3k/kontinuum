;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Model-Profile-Driven Pure-Scheme Non-Autoregressive Decision Head
;;; Session Orchestrator, M23/M29 Monotonic Ping-Pong Watermark/Epoch-Bound
;;; Prefix-Anchor Cache, M27 Factored Option Wave, M29b Exclusive Metal UMA
;;; Mount Lease, M30 Queue-Ordered Async Metal Handoff & M25 Canonical
;;; `'decision-head` ASCENT Bridge
;;; (`reasoning/decision-head/decision-head.ss`).
;;;
;;; Re-exports all core structs, safetensors loader, and multi-kind CPU
;;; evaluator from `decision-head-core.ss` with strictly ZERO direct C/FFI.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/decision-head-session-capability
                 dh-session-tok-encode-list
                 dh-session-encode-chat-tokens
                 dh-session-begin-chat-ex!
                 dh-session-begin-chat-with-prefix!
                 dh-session-forward-hidden!
                 dh-session-read-hidden-f32!
                 dh-session-blit-hidden-to-buf-async!
                 dh-session-hidden-size
                 dh-session-gdn-pool
                 dh-session-reset!)
        (only-in :tao3k/kontinuum/std/contracts/decision-head-device-capability
                 dh-gdn-pool-release-slot!
                 dh-gdn-pool-slot-info
                 dh-gdn-pool-soft-slot-limit
                 dh-gdn-pool-restore-slot-async!
                 dh-gdn-pool-drain-tickets!
                 dh-gdn-pool-alloc-and-snapshot-async!)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        "decision-head-core.ss"
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        (only-in :tao3k/kontinuum/reasoning/evidence/semantic-speech-act-router
                 register-semantic-decision-head-scorer!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  (import: "decision-head-core.ss")
  (struct-out decision-head-prefix-cache)
  +dh-system-prompt+
  decision-head-prefix-cache-new
  decision-head-prefix-cache-release!
  decision-head-prefix-cache-validate!
  decision-head-prefix-cache-stats
  decision-head-prefix-cache-continue-chat!
  decision-head-handoff-stats
  decision-head-reset-handoff-stats!
  decision-head-star-root-encode-user-body
  decision-head-star-root-cache-hits
  decision-head-score-session!
  decision-head-project-to-ascent!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) (* (host-clock-now-s) 1000.0))

(def *dh-zero-copy-handoffs*  (make-fx-counter 0))
(def *dh-async-handoffs*      (make-fx-counter 0))
(def *dh-host-roundtrips*     (make-fx-counter 0))
(def *dh-resident-evals*      (make-fx-counter 0))
(def *dh-lmhead-calls*        (make-fx-counter 0))
(def *dh-opt-lcp-saved*       (make-fx-counter 0))
(def *dh-star-root-hits*      (make-fx-counter 0))
;; REQ-DELC-71: Lock-free COW Star-Root pre-encoded system-prompt token cache keyed by tokenizer.
(def %dh-star-root-cache-box  (make-atomic-box '()))

(def (decision-head-star-root-cache-hits) => :fixnum
  (fx-counter-ref *dh-star-root-hits*))

(def (%dh-star-root-lookup tok)
  (let lp ((xs (atomic-box-ref %dh-star-root-cache-box (memory-order acquire))))
    (cond
      ((null? xs) #f)
      ((eq? (caar xs) tok) (cdar xs))
      (else (lp (cdr xs))))))

(def (%dh-star-root-cache-put! tok entry)
  (let lp ()
    (let* ((old (atomic-box-ref %dh-star-root-cache-box (memory-order acquire)))
           (nxt (cons (cons tok entry) old)))
      (unless (eq? (atomic-box-compare-and-swap! %dh-star-root-cache-box old nxt (memory-order acquire-release)) old)
        (lp)))))

;; Self-certifying Star-Root prefix/suffix token cache: verifies exact BPE
;; roundtrip identity once per tokenizer; hits skip re-tokenizing `+dh-system-prompt+`.
(def (decision-head-star-root-encode-user-body sess user-body)
  (let* ((tok (vector-ref sess 3))
         (cached (%dh-star-root-lookup tok)))
    (if cached
      (if (eq? cached 'fallback)
        (dh-session-encode-chat-tokens
          sess (string-append +dh-system-prompt+ "\x01;user\x02;" user-body) #f)
        (begin
          (fx-counter-add! *dh-star-root-hits* 1)
          (append (car cached) (dh-session-tok-encode-list tok user-body) (cdr cached))))
      (let* ((probe-body "__STAR_ROOT_PROBE__")
             (t-empty (dh-session-encode-chat-tokens
                        sess (string-append +dh-system-prompt+ "\x01;user\x02;") #f))
             (t-probe (dh-session-encode-chat-tokens
                        sess (string-append +dh-system-prompt+ "\x01;user\x02;" probe-body) #f))
             (lcp     (%toks-lcp-len t-empty t-probe))
             (pfx     (%toks-take t-empty lcp))
             (sfx     (%toks-drop t-empty lcp))
             (exact?  (equal? (append pfx (dh-session-tok-encode-list tok probe-body) sfx) t-probe)))
        (if exact?
          (begin
            (%dh-star-root-cache-put! tok (cons pfx sfx))
            (append pfx (dh-session-tok-encode-list tok user-body) sfx))
          (begin
            (%dh-star-root-cache-put! tok 'fallback)
            (dh-session-encode-chat-tokens
              sess (string-append +dh-system-prompt+ "\x01;user\x02;" user-body) #f)))))))

(def (decision-head-handoff-stats)
  (list (cons 'zero-copy-handoffs  (fx-counter-ref *dh-zero-copy-handoffs*))
        (cons 'async-handoffs      (fx-counter-ref *dh-async-handoffs*))
        (cons 'host-roundtrips     (fx-counter-ref *dh-host-roundtrips*))
        (cons 'resident-evals      (fx-counter-ref *dh-resident-evals*))
        (cons 'lmhead-vocab-calls  (fx-counter-ref *dh-lmhead-calls*))
        (cons 'opt-lcp-toks-saved  (fx-counter-ref *dh-opt-lcp-saved*))))

(def (decision-head-reset-handoff-stats!)
  (fx-counter-set! *dh-zero-copy-handoffs* 0)
  (fx-counter-set! *dh-async-handoffs* 0)
  (fx-counter-set! *dh-host-roundtrips* 0)
  (fx-counter-set! *dh-resident-evals* 0)
  (fx-counter-set! *dh-lmhead-calls* 0)
  (fx-counter-set! *dh-opt-lcp-saved* 0))

;; ============================================================================
;; M23 + M29/M29c: Monotonic Ping-Pong Watermark & Epoch-Bound Prefix-Anchor Cache
;; ============================================================================

(defstruct decision-head-prefix-cache
  (sess pool slot-id prefix-toks hits misses tokens-saved promotions
   bound-slot-epoch bound-world-epoch bound-policy-epoch lease-slab gate)
  constructor: :init!
  final: #t)

(defmethod {:init! decision-head-prefix-cache}
  (lambda (self sess pool slot-id prefix-toks hits misses tokens-saved promotions
           bound-slot-epoch bound-world-epoch bound-policy-epoch lease-slab
           (gate (make-completion-fifo-gate 'dh-prefix-cache)))
    (struct-instance-init! self sess pool slot-id prefix-toks hits misses tokens-saved promotions
                           bound-slot-epoch bound-world-epoch bound-policy-epoch lease-slab gate)))

(def (decision-head-prefix-cache-new sess (lease-slab #f))
  (let ((pool (dh-session-gdn-pool sess))
        (ls   (if (decision-head-uma-lease? lease-slab) lease-slab (uma-lease-create))))
    (make-decision-head-prefix-cache sess pool -1 '() 0 0 0 0 0 0 0 ls
                                     (make-completion-fifo-gate 'dh-prefix-cache))))

(def (decision-head-prefix-cache-release! cache)
  (let ((sid (with-completion-fifo-gate (decision-head-prefix-cache-gate cache)
               (let ((cur (decision-head-prefix-cache-slot-id cache)))
                 (when (fx>= cur 0)
                   (set! (decision-head-prefix-cache-slot-id cache) -1)
                   (set! (decision-head-prefix-cache-prefix-toks cache) '())
                   (set! (decision-head-prefix-cache-bound-slot-epoch cache) 0)
                   (set! (decision-head-prefix-cache-bound-world-epoch cache) 0)
                   (set! (decision-head-prefix-cache-bound-policy-epoch cache) 0))
                 cur))))
    (when (fx>= sid 0)
      (dh-gdn-pool-release-slot! (decision-head-prefix-cache-pool cache) sid))))

(def (%dh-bind-anchor! cache pool sid toks world-epoch policy-epoch)
  (let* ((sinfo (dh-gdn-pool-slot-info pool sid))
         (sep   (if (pair? sinfo) (cdr (assq 'epoch sinfo)) 1)))
    (with-completion-fifo-gate (decision-head-prefix-cache-gate cache)
      (set! (decision-head-prefix-cache-slot-id cache) sid)
      (set! (decision-head-prefix-cache-prefix-toks cache) toks)
      (set! (decision-head-prefix-cache-bound-slot-epoch cache) sep)
      (set! (decision-head-prefix-cache-bound-world-epoch cache) world-epoch)
      (set! (decision-head-prefix-cache-bound-policy-epoch cache) policy-epoch))
    (uma-lease-record-prefix-seed! (decision-head-prefix-cache-lease-slab cache)
                                   sid sep world-epoch policy-epoch)))

;; M29c Fail-Closed Watermark / ABA / Epoch Prefix-Anchor Validator:
;; Evicts and releases the cached GDN slot immediately whenever `slot-id >= soft-limit`,
;; the slot is unallocated/reused (ABA epoch drift), or `world-epoch` / `policy-epoch` drifted.
(def (decision-head-prefix-cache-validate! cache (world-epoch 1) (policy-epoch 1))
  (let-values (((sid bsep bwep bpep)
                (with-completion-fifo-gate (decision-head-prefix-cache-gate cache)
                  (values (decision-head-prefix-cache-slot-id cache)
                          (decision-head-prefix-cache-bound-slot-epoch cache)
                          (decision-head-prefix-cache-bound-world-epoch cache)
                          (decision-head-prefix-cache-bound-policy-epoch cache)))))
    (let* ((pool  (decision-head-prefix-cache-pool cache))
           (ls    (decision-head-prefix-cache-lease-slab cache))
           (slim  (dh-gdn-pool-soft-slot-limit pool))
           (sinfo (if (fx>= sid 0) (dh-gdn-pool-slot-info pool sid) #f))
           (alloc? (and (pair? sinfo) (cdr (assq 'allocated? sinfo)) #t))
           (cur-ep (if (pair? sinfo) (cdr (assq 'epoch sinfo)) 0))
           (v     (uma-lease-check-prefix-anchor!
                   ls sid slim alloc? cur-ep
                   bsep world-epoch bwep policy-epoch bpep)))
      (unless (eq? v 'hit-clean)
        (decision-head-prefix-cache-release! cache))
      v)))

(def (decision-head-prefix-cache-stats cache)
  (append
    (with-completion-fifo-gate (decision-head-prefix-cache-gate cache)
      (list (cons 'slot-id      (decision-head-prefix-cache-slot-id cache))
            (cons 'prefix-len   (length (decision-head-prefix-cache-prefix-toks cache)))
            (cons 'hits         (decision-head-prefix-cache-hits cache))
            (cons 'misses       (decision-head-prefix-cache-misses cache))
            (cons 'promotions   (decision-head-prefix-cache-promotions cache))
            (cons 'tokens-saved (decision-head-prefix-cache-tokens-saved cache))))
    (uma-lease-telemetry (decision-head-prefix-cache-lease-slab cache))))

(def (%toks-prefix? pfx full)
  (let lp ((a pfx) (b full))
    (cond ((null? a) #t) ((null? b) #f) ((fx= (car a) (car b)) (lp (cdr a) (cdr b))) (else #f))))

(def (%toks-lcp-len a b)
  (let lp ((x a) (y b) (n 0))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y))) (lp (cdr x) (cdr y) (fx+ n 1)) n)))

(def (%toks-take xs n)
  (let lp ((ls xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? ls)) (reverse acc) (lp (cdr ls) (fx- k 1) (cons (car ls) acc)))))

(def (%toks-drop xs n)
  (let lp ((ls xs) (k n))
    (if (or (fx<= k 0) (null? ls)) ls (lp (cdr ls) (fx- k 1)))))

(def (%toks-list-common-prefix-len toks-list)
  (if (or (null? toks-list) (null? (cdr toks-list)))
    0
    (let* ((first (car toks-list))
           (lcp   (let lp ((xs (cdr toks-list)) (best (fx- (length first) 1)))
                    (if (or (null? xs) (fx<= best 0))
                      (fxmax 0 best)
                      (let* ((cur (car xs))
                             (m   (fxmin (fx- (length cur) 1) (%toks-lcp-len first cur))))
                        (lp (cdr xs) (fxmin best m)))))))
      lcp)))

;; M29 + M29c: Continue a natural-language chat turn directly from the validated
;; promoted M15 prefix anchor without resetting GPU state.
;; Returns `(values total-prompt-toks saved-toks)`.
(def (decision-head-prefix-cache-continue-chat!
       cache turns-wire (enable-thinking? #t) (world-epoch 1) (policy-epoch 1))
  (let* ((sid0 (decision-head-prefix-cache-slot-id cache))
         (_val (when (fx>= sid0 0)
                 (decision-head-prefix-cache-validate! cache world-epoch policy-epoch)))
         (sess (decision-head-prefix-cache-sess cache))
         (pool (decision-head-prefix-cache-pool cache))
         (sid  (decision-head-prefix-cache-slot-id cache))
         (ptoks (decision-head-prefix-cache-prefix-toks cache)))
    (if (and (fx>= sid 0) (pair? ptoks))
      (let-values (((rc _rpos _rep _rtok) (dh-gdn-pool-restore-slot-async! pool sid 0)))
        (if (= rc 0)
          (let-values (((tot saved)
                        (dh-session-begin-chat-with-prefix!
                          sess ptoks turns-wire enable-thinking?)))
            (dh-gdn-pool-drain-tickets! pool)
            (when (fx> saved 0)
              (with-completion-fifo-gate (decision-head-prefix-cache-gate cache)
                (set! (decision-head-prefix-cache-hits cache)
                      (fx+ (decision-head-prefix-cache-hits cache) 1))
                (set! (decision-head-prefix-cache-tokens-saved cache)
                      (fx+ (decision-head-prefix-cache-tokens-saved cache) saved))))
            (values tot saved))
          (let ((tot (dh-session-begin-chat-ex! sess turns-wire enable-thinking?)))
            (values tot 0))))
      (let ((tot (dh-session-begin-chat-ex! sess turns-wire enable-thinking?)))
        (values tot 0)))))

;; ============================================================================
;; M22 + M23 + M27 + M29/M29b/M29c + M30: Pipelined Monotonic-Prefix Scoring
;; ============================================================================

(def +dh-system-prompt+
  "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question.")

(def (decision-head-score-session!
       head sess state-text question-text option-texts (prefix-cache #f)
       (world-epoch 1) (policy-epoch 1))
  (let* ((t0       (%now-ms))
         (tok      (vector-ref sess 3))
         (H        (dh-session-hidden-size sess))
         (_        (unless (fx= H (decision-head-input-dim head))
                     (error "decision-head-score-session!: backbone hidden-size != decision-head input-dim"
                            H (decision-head-input-dim head))))
         (K        (length option-texts))
         (anchor-s (if (pair? state-text) (car state-text) state-text))
         (full-s   (if (pair? state-text)
                     (string-append (car state-text) (cdr state-text))
                     state-text))
         (q-toks   (decision-head-star-root-encode-user-body
                     sess (string-append "State:\n" full-s "\n\nQuestion:\n" question-text)))
         (pool     (dh-session-gdn-pool sess))
         (q-row    0))
    ;; M23 + M29 + M29c: Watermark/epoch-validated monotonic ping-pong prefix-anchor cache
    (if (decision-head-prefix-cache? prefix-cache)
      (let* ((sid0       (decision-head-prefix-cache-slot-id prefix-cache))
             (_val       (when (fx>= sid0 0)
                           (decision-head-prefix-cache-validate! prefix-cache world-epoch policy-epoch)))
             (sid        (decision-head-prefix-cache-slot-id prefix-cache))
             (ctoks      (decision-head-prefix-cache-prefix-toks prefix-cache))
             (clen       (length ctoks))
             (state-toks (decision-head-star-root-encode-user-body
                           sess (string-append "State:\n" anchor-s "\n__ANCHOR_PROBE__")))
             (slen       (fxmin (fx- (length q-toks) 1) (%toks-lcp-len state-toks q-toks))))
        (if (and (fx>= sid 0) (fx> clen 0) (fx< clen (length q-toks))
                 (%toks-prefix? ctoks q-toks))
          ;; Cache HIT: restore asynchronously onto serial Metal queue (M30: 0 CPU wait!)
          (let-values (((rc _rpos _rep _rtok) (dh-gdn-pool-restore-slot-async! pool sid 0)))
            (unless (= rc 0)
              (error "decision-head-score-session!: prefix-anchor restore failed" rc sid))
            (with-completion-fifo-gate (decision-head-prefix-cache-gate prefix-cache)
              (set! (decision-head-prefix-cache-hits prefix-cache)
                    (fx+ (decision-head-prefix-cache-hits prefix-cache) 1))
              (set! (decision-head-prefix-cache-tokens-saved prefix-cache)
                    (fx+ (decision-head-prefix-cache-tokens-saved prefix-cache) clen)))
            ;; M29 Ping-Pong Promotion: allocate NEW M15 slot strictly BEFORE releasing `sid`
            (if (fx> slen clen)
              (let ((delta-toks (%toks-take (%toks-drop q-toks clen) (fx- slen clen)))
                    (quest-toks (%toks-drop q-toks slen)))
                (dh-session-forward-hidden! sess delta-toks)
                (let ((new-sid (dh-gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
                  (when (fx>= new-sid 0)
                    (%dh-bind-anchor! prefix-cache pool new-sid (%toks-take q-toks slen)
                                      world-epoch policy-epoch)
                    (with-completion-fifo-gate (decision-head-prefix-cache-gate prefix-cache)
                      (set! (decision-head-prefix-cache-promotions prefix-cache)
                            (fx+ (decision-head-prefix-cache-promotions prefix-cache) 1)))
                    (dh-gdn-pool-release-slot! pool sid)))
                (let-values (((_hb r _hd) (dh-session-forward-hidden! sess quest-toks)))
                  (set! q-row r)))
              (let-values (((_hb r _hd) (dh-session-forward-hidden! sess (%toks-drop q-toks clen))))
                (set! q-row r))))
          ;; Cache MISS: release old anchor & seed fresh
          (begin
            (decision-head-prefix-cache-release! prefix-cache)
            (with-completion-fifo-gate (decision-head-prefix-cache-gate prefix-cache)
              (set! (decision-head-prefix-cache-misses prefix-cache)
                    (fx+ (decision-head-prefix-cache-misses prefix-cache) 1)))
            (dh-session-reset! sess)
            (if (fx> slen 0)
              (let ((atoks (%toks-take q-toks slen))
                    (dtoks (%toks-drop q-toks slen)))
                (dh-session-forward-hidden! sess atoks)
                (let ((nsid (dh-gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
                  (when (fx>= nsid 0)
                    (%dh-bind-anchor! prefix-cache pool nsid atoks world-epoch policy-epoch)))
                (let-values (((_hb r _hd) (dh-session-forward-hidden! sess dtoks)))
                  (set! q-row r)))
              (let-values (((_hb r _hd) (dh-session-forward-hidden! sess q-toks)))
                (set! q-row r))))))
      (begin
        (dh-session-reset! sess)
        (let-values (((_hb r _hd) (dh-session-forward-hidden! sess q-toks)))
          (set! q-row r))))
    ;; M22+M27+M29b+M30: Exclusive device lease spanning queue-ordered async q-hidden blit + K option blits + resident eval!
    (let* ((rfn    (decision-head-device-resident-eval-fn head))
           (afn    (decision-head-device-act-info-fn head))
           (lfn    (decision-head-device-lease-fn head))
           (m-info (and (procedure? rfn) (procedure? afn) (fx>= K 2)
                        (let-values (((mprog act-buf a-qh a-oh max-k) (afn)))
                          (and (eq? mprog (vector-ref sess 2)) (fx<= K max-k)
                               (vector act-buf a-qh a-oh)))))
           (run-body
            (lambda (aid lgen)
              (let ((q-buf (if m-info #f (make-f32vector H 0.0))))
                (if m-info
                  (let ((rc (dh-session-blit-hidden-to-buf-async!
                              sess q-row (vector-ref m-info 0) (vector-ref m-info 1))))
                    (unless (= rc 0)
                      (error "decision-head-score-session!: async zero-copy q handoff failed" rc))
                    (fx-counter-add! *dh-zero-copy-handoffs* 1)
                    (fx-counter-add! *dh-async-handoffs* 1))
                  (begin
                    (dh-gdn-pool-drain-tickets! pool)
                    (dh-session-read-hidden-f32! sess q-buf q-row)
                    (fx-counter-add! *dh-host-roundtrips* 1)))
                (let* ((opt-toks-list (map (lambda (ot) (dh-session-tok-encode-list tok (string-append "\nOption: " ot))) option-texts))
                       (opt-lcp-len   (%toks-list-common-prefix-len opt-toks-list)))
                  (when (fx> opt-lcp-len 0)
                    (dh-session-forward-hidden! sess (%toks-take (car opt-toks-list) opt-lcp-len))
                    (fx-counter-add! *dh-opt-lcp-saved* (fx* (fx- K 1) opt-lcp-len)))
                  (let ((opt-slot (dh-gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
                    (when (< opt-slot 0)
                      (error "decision-head-score-session!: failed to allocate M15 GDN option-fork slot"))
                    (unwind-protect
                      (let ((opt-hs '()))
                        (let lp ((otoks-xs opt-toks-list) (idx 0))
                          (when (pair? otoks-xs)
                            (when (fx> idx 0)
                              (let-values (((rc _rpos _rep _rtok) (dh-gdn-pool-restore-slot-async! pool opt-slot 0)))
                                (unless (= rc 0)
                                  (error "decision-head-score-session!: async GDN restore failed" rc idx))))
                            (let-values (((_hb o-row _hd)
                                          (dh-session-forward-hidden! sess (%toks-drop (car otoks-xs) opt-lcp-len))))
                              (if m-info
                                (let ((crc (dh-session-blit-hidden-to-buf-async!
                                             sess o-row (vector-ref m-info 0)
                                             (fx+ (vector-ref m-info 2) (fx* idx (fx* H 4))))))
                                  (unless (= crc 0)
                                    (error "decision-head-score-session!: async zero-copy opt handoff failed" crc idx))
                                  (fx-counter-add! *dh-zero-copy-handoffs* 1)
                                  (fx-counter-add! *dh-async-handoffs* 1))
                                (let ((o-buf (make-f32vector H 0.0)))
                                  (dh-gdn-pool-drain-tickets! pool)
                                  (dh-session-read-hidden-f32! sess o-buf o-row)
                                  (fx-counter-add! *dh-host-roundtrips* 1)
                                  (set! opt-hs (cons o-buf opt-hs)))))
                            (lp (cdr otoks-xs) (fx+ idx 1))))
                        (if m-info
                          (begin
                            (fx-counter-add! *dh-resident-evals* 1)
                            (let-values (((best-idx probs logits head-ms) (rfn head K #f aid lgen)))
                              (dh-gdn-pool-drain-tickets! pool)
                              (values best-idx probs logits head-ms (- (%now-ms) t0))))
                          (begin
                            (dh-gdn-pool-drain-tickets! pool)
                            (let-values (((best-idx probs logits head-ms)
                                          (decision-head-eval head q-buf (reverse opt-hs))))
                              (values best-idx probs logits head-ms (- (%now-ms) t0))))))
                      (begin
                        (dh-gdn-pool-drain-tickets! pool)
                        (dh-gdn-pool-release-slot! pool opt-slot)))))))))
      (if (and m-info (procedure? lfn))
        (lfn run-body)
        (run-body #f #f)))))

;; Certified M13 + M25 Bridge into `Reasoning.temporal-causality` (`:gerbil-ascent`).
(def (decision-head-project-to-ascent!
       head sess req-id state-text question-text option-specs
       min-confidence est-remaining inject-cost answer-overhead encode-fn
       (prefix-cache #f))
  (let ((opt-texts (map car option-specs)))
    (let-values (((best-idx probs _logits head-ms total-ms)
                  (decision-head-score-session!
                    head sess state-text question-text opt-texts prefix-cache)))
      (let* ((best-prob (f64vector-ref probs best-idx))
             (win-fact  (cdr (list-ref option-specs best-idx)))
             (verdict
              (if (fl>= best-prob (exact->inexact min-confidence))
                (ascent-think-observe-certified-fact!
                  req-id win-fact 'decision-head
                  est-remaining inject-cost answer-overhead encode-fn)
                'below-confidence-threshold)))
        (values verdict best-idx best-prob probs head-ms total-ms)))))

;; Register live scorer hook into lower-layer `semantic-speech-act-router`.
(register-semantic-decision-head-scorer! decision-head-score-session!)
