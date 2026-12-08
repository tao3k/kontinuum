;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generic Model-Profile-Driven Pure-Scheme Non-Autoregressive Decision Head
;;; Session Orchestrator, M23/M29 Monotonic Ping-Pong Prefix-Anchor Cache,
;;; M27 Factored Option Wave, M30 Queue-Ordered Async Metal Handoff & M25
;;; Canonical `'decision-head` ASCENT Bridge
;;; (`reasoning/temporal-causality/decision-head.ss`, Ceilings XXIX-XXXII).
;;;
;;; Re-exports all core structs, safetensors loader, and multi-kind CPU
;;; evaluator from `decision-head-core.ss` with strictly ZERO direct C/FFI.

(import :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool
        :tao3k/kontinuum/runtime/concurrency/atomic
        "decision-head-core.ss"
        "think-deduction.ss"
        "think-stream.ss")

(export
  (import: "decision-head-core.ss")
  (struct-out decision-head-prefix-cache)
  +dh-system-prompt+
  decision-head-prefix-cache-new
  decision-head-prefix-cache-release!
  decision-head-prefix-cache-stats
  decision-head-prefix-cache-continue-chat!
  decision-head-handoff-stats
  decision-head-reset-handoff-stats!
  decision-head-score-session!
  decision-head-project-to-ascent!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) (* (time->seconds (current-time)) 1000.0))

(def *dh-zero-copy-handoffs*  (make-fx-counter 0))
(def *dh-async-handoffs*      (make-fx-counter 0))
(def *dh-host-roundtrips*     (make-fx-counter 0))
(def *dh-resident-evals*      (make-fx-counter 0))
(def *dh-lmhead-calls*        (make-fx-counter 0))
(def *dh-opt-lcp-saved*       (make-fx-counter 0))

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
;; M23 + M29: Monotonic Ping-Pong M15 GDN Pool Prefix-Anchor Cache
;; ============================================================================

(defstruct decision-head-prefix-cache
  (sess pool slot-id prefix-toks hits misses tokens-saved promotions)
  final: #t)

(def (decision-head-prefix-cache-new sess)
  (let ((pool (model-session-gdn-pool sess)))
    (make-decision-head-prefix-cache sess pool -1 '() 0 0 0 0)))

(def (decision-head-prefix-cache-release! cache)
  (when (decision-head-prefix-cache? cache)
    (let ((sid (decision-head-prefix-cache-slot-id cache)))
      (when (fx>= sid 0)
        (gdn-pool-release-slot! (decision-head-prefix-cache-pool cache) sid)
        (set! (decision-head-prefix-cache-slot-id cache) -1)
        (set! (decision-head-prefix-cache-prefix-toks cache) '())))))

(def (decision-head-prefix-cache-stats cache)
  (list (cons 'slot-id      (decision-head-prefix-cache-slot-id cache))
        (cons 'prefix-len   (length (decision-head-prefix-cache-prefix-toks cache)))
        (cons 'hits         (decision-head-prefix-cache-hits cache))
        (cons 'misses       (decision-head-prefix-cache-misses cache))
        (cons 'promotions   (decision-head-prefix-cache-promotions cache))
        (cons 'tokens-saved (decision-head-prefix-cache-tokens-saved cache))))

(def (%toks-prefix? pfx full)
  (let lp ((a pfx) (b full))
    (cond
      ((null? a) #t)
      ((null? b) #f)
      ((fx= (car a) (car b)) (lp (cdr a) (cdr b)))
      (else #f))))

(def (%toks-lcp-len a b)
  (let lp ((x a) (y b) (n 0))
    (if (and (pair? x) (pair? y) (fx= (car x) (car y)))
      (lp (cdr x) (cdr y) (fx+ n 1))
      n)))

(def (%toks-take xs n)
  (let lp ((ls xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? ls))
      (reverse acc)
      (lp (cdr ls) (fx- k 1) (cons (car ls) acc)))))

(def (%toks-drop xs n)
  (let lp ((ls xs) (k n))
    (if (or (fx<= k 0) (null? ls))
      ls
      (lp (cdr ls) (fx- k 1)))))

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

;; M29: Continue a natural-language chat turn (e.g., Turn-5 final synthesis)
;; directly from the promoted M15 prefix anchor without resetting GPU state.
;; Returns `(values total-prompt-toks saved-toks)`.
(def (decision-head-prefix-cache-continue-chat! cache turns-wire (enable-thinking? #t))
  (let ((sess (decision-head-prefix-cache-sess cache))
        (pool (decision-head-prefix-cache-pool cache))
        (sid  (decision-head-prefix-cache-slot-id cache))
        (ptoks (decision-head-prefix-cache-prefix-toks cache)))
    (if (and (fx>= sid 0) (pair? ptoks))
      (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot-async! pool sid 0)))
        (if (= rc 0)
          (let-values (((tot saved)
                        (model-session-begin-chat-with-prefix!
                          sess ptoks turns-wire enable-thinking?)))
            (gdn-pool-drain-tickets! pool)
            (when (fx> saved 0)
              (set! (decision-head-prefix-cache-hits cache)
                    (fx+ (decision-head-prefix-cache-hits cache) 1))
              (set! (decision-head-prefix-cache-tokens-saved cache)
                    (fx+ (decision-head-prefix-cache-tokens-saved cache) saved)))
            (values tot saved))
          (let ((tot (model-session-begin-chat-ex! sess turns-wire enable-thinking?)))
            (values tot 0))))
      (let ((tot (model-session-begin-chat-ex! sess turns-wire enable-thinking?)))
        (values tot 0)))))

;; ============================================================================
;; M22 + M23 + M27 + M29 + M30: Zero-Copy Pipelined Monotonic-Prefix Scoring
;; ============================================================================

(def +dh-system-prompt+
  "\x01;system\x02;You are a probabilistic decision model. Evaluate each candidate option against the state and question.")

(def (decision-head-score-session!
       head sess state-text question-text option-texts (prefix-cache #f))
  (let* ((t0       (%now-ms))
         (tok      (vector-ref sess 3))
         (H        (model-session-hidden-size sess))
         (_        (unless (fx= H (decision-head-input-dim head))
                     (error "decision-head-score-session!: backbone hidden-size != decision-head input-dim"
                            H (decision-head-input-dim head))))
         (K        (length option-texts))
         (anchor-s (if (pair? state-text) (car state-text) state-text))
         (full-s   (if (pair? state-text)
                     (string-append (car state-text) (cdr state-text))
                     state-text))
         (prefix-wire
          (string-append
            +dh-system-prompt+
            "\x01;user\x02;State:\n" full-s "\n\nQuestion:\n" question-text))
         (q-toks   (model-session-encode-chat-tokens sess prefix-wire #f))
         (pool     (model-session-gdn-pool sess))
         (q-row    0))
    ;; M23 + M29: Monotonic ping-pong prefix-anchor lookup, promotion, or fresh seed
    (if (decision-head-prefix-cache? prefix-cache)
      (let* ((sid        (decision-head-prefix-cache-slot-id prefix-cache))
             (ctoks      (decision-head-prefix-cache-prefix-toks prefix-cache))
             (clen       (length ctoks))
             ;; Exact end-of-anchor boundary (`car` when paired, full state when string)
             (state-wire (string-append +dh-system-prompt+
                                        "\x01;user\x02;State:\n" anchor-s "\n__ANCHOR_PROBE__"))
             (state-toks (model-session-encode-chat-tokens sess state-wire #f))
             (slen       (fxmin (fx- (length q-toks) 1) (%toks-lcp-len state-toks q-toks))))
        (if (and (fx>= sid 0) (fx> clen 0) (fx< clen (length q-toks))
                 (%toks-prefix? ctoks q-toks))
          ;; Cache HIT: restore asynchronously onto serial Metal queue (M30: 0 CPU wait!)
          (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot-async! pool sid 0)))
            (unless (= rc 0)
              (error "decision-head-score-session!: prefix-anchor restore failed" rc sid))
            (set! (decision-head-prefix-cache-hits prefix-cache)
                  (fx+ (decision-head-prefix-cache-hits prefix-cache) 1))
            (set! (decision-head-prefix-cache-tokens-saved prefix-cache)
                  (fx+ (decision-head-prefix-cache-tokens-saved prefix-cache) clen))
            ;; M29 Ping-Pong Promotion: when state grew monotonically (`slen > clen`),
            ;; forward ONLY the state delta, allocate a NEW M15 slot strictly BEFORE
            ;; releasing `sid`, commit promoted anchor, then forward ONLY the question!
            (if (fx> slen clen)
              (let ((delta-toks (%toks-take (%toks-drop q-toks clen) (fx- slen clen)))
                    (quest-toks (%toks-drop q-toks slen)))
                (model-session-forward-hidden! sess delta-toks)
                (let ((new-sid (gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
                  (when (fx>= new-sid 0)
                    (set! (decision-head-prefix-cache-slot-id prefix-cache) new-sid)
                    (set! (decision-head-prefix-cache-prefix-toks prefix-cache) (%toks-take q-toks slen))
                    (set! (decision-head-prefix-cache-promotions prefix-cache)
                          (fx+ (decision-head-prefix-cache-promotions prefix-cache) 1))
                    ;; Safe release strictly AFTER `new-sid` is pinned (`live-slot-overwrites == 0`)
                    (gdn-pool-release-slot! pool sid)))
                (let-values (((_hb r _hd) (model-session-forward-hidden! sess quest-toks)))
                  (set! q-row r)))
              (let-values (((_hb r _hd) (model-session-forward-hidden! sess (%toks-drop q-toks clen))))
                (set! q-row r))))
          ;; Cache MISS (first turn or non-monotonic branch/rewind): release old anchor & seed fresh
          (begin
            (decision-head-prefix-cache-release! prefix-cache)
            (set! (decision-head-prefix-cache-misses prefix-cache)
                  (fx+ (decision-head-prefix-cache-misses prefix-cache) 1))
            (model-session-reset! sess)
            (if (fx> slen 0)
              (let ((atoks (%toks-take q-toks slen))
                    (dtoks (%toks-drop q-toks slen)))
                (model-session-forward-hidden! sess atoks)
                (let ((nsid (gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
                  (when (fx>= nsid 0)
                    (set! (decision-head-prefix-cache-slot-id prefix-cache) nsid)
                    (set! (decision-head-prefix-cache-prefix-toks prefix-cache) atoks)))
                (let-values (((_hb r _hd) (model-session-forward-hidden! sess dtoks)))
                  (set! q-row r)))
              (let-values (((_hb r _hd) (model-session-forward-hidden! sess q-toks)))
                (set! q-row r))))))
      (begin
        (model-session-reset! sess)
        (let-values (((_hb r _hd) (model-session-forward-hidden! sess q-toks)))
          (set! q-row r))))
    ;; M22+M27+M30: Queue-ordered async GPU-to-GPU handoff of `q-hidden` BEFORE `opt-lcp`!
    (let* ((rfn    (decision-head-metal-resident-eval-fn head))
           (afn    (decision-head-metal-act-info-fn head))
           (m-info (and (procedure? rfn) (procedure? afn) (fx>= K 2)
                        (let-values (((mprog act-buf a-qh a-oh max-k) (afn)))
                          (and (eq? mprog (vector-ref sess 2)) (fx<= K max-k)
                               (vector act-buf a-qh a-oh)))))
           (q-buf  (if m-info #f (make-f32vector H 0.0))))
      (if m-info
        (let ((rc (model-session-blit-hidden-to-buf-async!
                    sess q-row (vector-ref m-info 0) (vector-ref m-info 1))))
          (unless (= rc 0)
            (error "decision-head-score-session!: async zero-copy q handoff failed" rc))
          (fx-counter-add! *dh-zero-copy-handoffs* 1)
          (fx-counter-add! *dh-async-handoffs* 1))
        (begin
          (gdn-pool-drain-tickets! pool)
          (model-session-read-hidden-f32! sess q-buf q-row)
          (fx-counter-add! *dh-host-roundtrips* 1)))
      (let* ((opt-toks-list (map (lambda (ot) (mg-tok-encode-list tok (string-append "\nOption: " ot))) option-texts))
             (opt-lcp-len   (%toks-list-common-prefix-len opt-toks-list)))
        (when (fx> opt-lcp-len 0)
          (model-session-forward-hidden! sess (%toks-take (car opt-toks-list) opt-lcp-len))
          (fx-counter-add! *dh-opt-lcp-saved* (fx* (fx- K 1) opt-lcp-len)))
        ;; M30: Async snapshot of `opt-slot` (0 CPU wait!)
        (let ((opt-slot (gdn-pool-alloc-and-snapshot-async! pool -1 1 (vector-ref sess 7))))
          (when (< opt-slot 0)
            (error "decision-head-score-session!: failed to allocate M15 GDN option-fork slot"))
          (unwind-protect
            (let ((opt-hs '()))
              (let lp ((otoks-xs opt-toks-list) (idx 0))
                (when (pair? otoks-xs)
                  ;; M27 + M30: Skip redundant restore on `idx == 0`; async queue-ordered restore for `idx > 0`!
                  (when (fx> idx 0)
                    (let-values (((rc _rpos _rep _rtok) (gdn-pool-restore-slot-async! pool opt-slot 0)))
                      (unless (= rc 0)
                        (error "decision-head-score-session!: async GDN restore failed" rc idx))))
                  (let-values (((_hb o-row _hd)
                                (model-session-forward-hidden! sess (%toks-drop (car otoks-xs) opt-lcp-len))))
                    (if m-info
                      (let ((crc (model-session-blit-hidden-to-buf-async!
                                   sess o-row (vector-ref m-info 0)
                                   (fx+ (vector-ref m-info 2) (fx* idx (fx* H 4))))))
                        (unless (= crc 0)
                          (error "decision-head-score-session!: async zero-copy opt handoff failed" crc idx))
                        (fx-counter-add! *dh-zero-copy-handoffs* 1)
                        (fx-counter-add! *dh-async-handoffs* 1))
                      (let ((o-buf (make-f32vector H 0.0)))
                        (gdn-pool-drain-tickets! pool)
                        (model-session-read-hidden-f32! sess o-buf o-row)
                        (fx-counter-add! *dh-host-roundtrips* 1)
                        (set! opt-hs (cons o-buf opt-hs)))))
                  (lp (cdr otoks-xs) (fx+ idx 1))))
              (if m-info
                (begin
                  (fx-counter-add! *dh-resident-evals* 1)
                  ;; Single final Metal decision-head fence on the serial queue, then drain async tickets!
                  (let-values (((best-idx probs logits head-ms) (rfn head K #f)))
                    (gdn-pool-drain-tickets! pool)
                    (values best-idx probs logits head-ms (- (%now-ms) t0))))
                (begin
                  (gdn-pool-drain-tickets! pool)
                  (let-values (((best-idx probs logits head-ms)
                                (decision-head-eval head q-buf (reverse opt-hs))))
                    (values best-idx probs logits head-ms (- (%now-ms) t0))))))
            (begin
              (gdn-pool-drain-tickets! pool)
              (gdn-pool-release-slot! pool opt-slot))))))))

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
