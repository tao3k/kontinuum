;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Per-Turn Multi-Turn Telemetry, Physical Server KV Usage Capture &
;;; Library-Grade C4 KV Buffer Synchronization for `Evolution.Optimizing`
;;; (`reasoning/evolution/features/optimizer/turn-telemetry.ss`).
;;;
;;; Directly consumes `tao3k/agentic-ai-lab/modules/graph-engine/interface`
;;; (`ge.kv-buffer-create`, `ge.kv-buffer-sync`, `ge.make-epistemic-turn-observation`,
;;; `ge.epistemic-summarize-turn-trajectory`, `ge.format-epistemic-turn-trajectory-table`).
;;; Strictly Layer 6 (`Reasoning.evolution`): ZERO `runtime/*` imports, ZERO C/FFI.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        (only-in :clan/poo/object .@ .ref)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/testing/operator-bench
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
        "types.ss"
        "causal-context.ss")

(export
  opt-record-llm-http-usage!
  opt-observe-turn!
  opt-session-turn-observations
  opt-session-turn-trajectory-summary
  opt-format-multi-turn-observation-table)

;; Bounded eq?-keyed telemetry state per `opt-session` (avoids mutating `opt-session` struct layout)
;; Entry vector: `#(kv-buf last-http-usage-or-#f observations-rev)`
(def *opt-session-telemetry-ht* (make-hash-table-eq))
(def %tt-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%tt-now-us)
  (inexact->exact (round (fl* (host-clock-now-s) 1000000.0))))

(def (%tt-ensure-state! (sess : opt-session))
  (or (hash-get *opt-session-telemetry-ht* sess)
      (let ((st (vector (ge.kv-buffer-create max-bytes: 524288 max-entries: 256)
                        #f
                        '())))
        (when (fx>= (hash-length *opt-session-telemetry-ht*) 64)
          (hash-clear! *opt-session-telemetry-ht*))
        (hash-put! *opt-session-telemetry-ht* sess st)
        st)))

(def (%tt-messages-stats msgs)
  (let ((chars 0)
        (n     0)
        (org-parts '()))
    (when (list? msgs)
      (for-each
       (lambda (m)
         (set! n (fx+ n 1))
         (let ((c (and (hash-table? m) (hash-get m "content"))))
           (when (string? c)
             (set! chars (fx+ chars (string-length c)))
             (when (and (fx> (string-length c) 0)
                        (not (equal? (hash-get m "role") "system")))
               (set! org-parts (cons c org-parts))))))
       msgs))
    (values n chars
            (if (pair? org-parts)
              (let lp ((xs (reverse org-parts)) (acc ""))
                (if (null? xs) acc
                  (lp (cdr xs) (if (fx= (string-length acc) 0)
                                 (car xs)
                                 (string-append acc "\n\n" (car xs))))))
              ""))))

;;; Captures physical server `usage` (`prompt_tokens`, `prompt_tokens_details.cached_tokens`,
;;; `completion_tokens`) + wall-clock ms + C4 KV buffer sync from an OpenAI-compatible HTTP response!
(def (opt-record-llm-http-usage!
       (sess : opt-session)
       (raw-body : :string)
       (wall-ms : :real)
       (msgs : :list)) => :void
  (let* ((st (:- (%tt-ensure-state! sess) :vector))
         (pt 0) (ct 0) (gt 0))
    (with-catch
      (lambda (_e) (void))
      (lambda ()
        (let* ((obj   (string->json raw-body %tt-json-opts))
               (usage (and (hash-table? obj) (hash-get obj "usage")))
               (det   (and (hash-table? usage) (hash-get usage "prompt_tokens_details"))))
          (when (hash-table? usage)
            (let ((p (hash-get usage "prompt_tokens"))
                  (g (hash-get usage "completion_tokens"))
                  (c (or (and (hash-table? det) (hash-get det "cached_tokens"))
                         (hash-get usage "cached_tokens"))))
              (when (integer? p) (set! pt (max 0 p)))
              (when (integer? g) (set! gt (max 0 g)))
              (when (integer? c) (set! ct (max 0 c))))))))
    (let-values (((mc chars org-doc) (%tt-messages-stats msgs)))
      (let* ((spec  (opt-session-spec sess))
             (dkey  (symbol->string (.@ spec operator-name)))
             (c4-tot 0) (c4-hit 0) (c4-ev 0) (c4-r 0.0))
        (when (fx> (string-length org-doc) 0)
          (with-catch
            (lambda (_e) (void))
            (lambda ()
              (let-values (((nb rc) (ge.kv-buffer-sync (vector-ref st 0) org-doc doc-key: dkey)))
                (vector-set! st 0 nb)
                (set! c4-tot (.ref rc 'total-blocks))
                (set! c4-hit (.ref rc 'hit-count))
                (set! c4-ev  (.ref rc 'evicted-count))
                (set! c4-r   (.ref rc 'hit-ratio))))))
        (vector-set! st 1
                     (vector mc chars pt ct gt c4-tot c4-hit c4-ev c4-r (exact->inexact wall-ms))))))
  (void))

;;; Records one structured `EpistemicTurnObservation.` after a deterministic or
;;; oracle evolution step, measuring live GQL cone query latency in microseconds!
(def (opt-observe-turn!
       (sess : opt-session)
       (step-kind : :symbol)
       (epoch : :fixnum)
       (lyapunov-us : :real)
       (frontier-remaining : :fixnum)
       (calibrated-voi : :real)
       (promoted? : :boolean)
       (wall-ms : :real := 0.0))
  (let* ((st    (:- (%tt-ensure-state! sess) :vector))
         (idx   (opt-session-causal-index sess))
         (iter  (opt-session-iteration sess))
         (t0    (%tt-now-us))
         (gids  (if idx
                  (epistemic-index-sexpr-select-node-ids
                    idx +causal-opt-grounded-cone-sexpr+ (causal-opt-mvcc-ctx iter))
                  '()))
         (t1    (%tt-now-us))
         (gql-us (max 0 (- t1 t0)))
         (dred-n (+ (length (causal-opt-retracted-incumbents sess))
                    (length (causal-opt-retracted-taboos sess))))
         (hu    (vector-ref st 1))
         (mc    (if hu (vector-ref hu 0) 0))
         (chars (if hu (vector-ref hu 1) 0))
         (pt    (if hu (vector-ref hu 2) 0))
         (ct    (if hu (vector-ref hu 3) 0))
         (gt    (if hu (vector-ref hu 4) 0))
         (c4t   (if hu (vector-ref hu 5) 0))
         (c4h   (if hu (vector-ref hu 6) 0))
         (c4e   (if hu (vector-ref hu 7) 0))
         (c4r   (if hu (vector-ref hu 8) 0.0))
         (wms   (if hu (vector-ref hu 9) (exact->inexact wall-ms)))
         (obs   (ge.make-epistemic-turn-observation
                 iter
                 step-kind: step-kind
                 epoch: epoch
                 prompt-chars: chars
                 message-count: mc
                 prompt-tokens: pt
                 cached-tokens: ct
                 completion-tokens: gt
                 c4-total-blocks: c4t
                 c4-hit-blocks: c4h
                 c4-evicted-blocks: c4e
                 c4-hit-ratio: c4r
                 gql-query-us: gql-us
                 gql-matched-count: (length gids)
                 dred-retracted-count: dred-n
                 lyapunov-us: lyapunov-us
                 frontier-remaining: frontier-remaining
                 calibrated-voi: calibrated-voi
                 wall-ms: wms
                 promoted?: promoted?)))
    (vector-set! st 1 #f)
    (vector-set! st 2 (cons obs (vector-ref st 2)))
    obs))

(def (opt-session-turn-observations (sess : opt-session)) => :list
  (let ((st (hash-get *opt-session-telemetry-ht* sess)))
    (if st (reverse (vector-ref st 2)) '())))

(def (opt-session-turn-trajectory-summary (sess : opt-session))
  (ge.epistemic-summarize-turn-trajectory (opt-session-turn-observations sess)))

(def (opt-format-multi-turn-observation-table (label : :string) (sess : opt-session)) => :string
  (ge.format-epistemic-turn-trajectory-table label (opt-session-turn-observations sess)))
