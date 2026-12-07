;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 True-SMP Speculative Cross-Layer Lookahead MoE Prefetch Coordinator,
;;; EWMA Drift-Hysteresis Cooldown & SRFI-226 Algebraic Effect Plane
;;; (`server/delta-strata-lookahead-plane.ss`, ADR-0123 / REQ-LOOK-3..5).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;; Bridges:
;;;   1. `runtime/residency/lookahead-moe-routing-probe.ss`: low-rank residual probe
;;;      `P_{L->L+delta}(h_L)`, `Cold-Q2_0_EMMU` (`10 B/32`) warmup dequant/repack,
;;;      64-bit anti-`u32`-collision sealing (`403`), and fresh-peer EP partitioner.
;;;   2. True-SMP single-flight bounded warmup queue (`inflight + ready <= max_warm_slots`,
;;;      `inflight + ready + hit + cancelled == issued`, `leaked_slots == 0` after reconcile)
;;;      executing real async Gambit SMP warmup threads inside the `122.47 ms` CPU slack.
;;;   3. Exact routing semantic invariance: `lookahead-reconcile-exact-route!` computes
;;;      exact native `select-canonical-topk-experts` strictly independent of warm state.
;;;   4. EWMA hit-rate & residual-cosine drift hysteresis cooldown (`recover_hit_bps > min_hit_bps`).
;;;   5. Declarative SRFI-226 algebraic effects:
;;;        - `'emmu/lookahead-predict-experts`
;;;        - `'emmu/lookahead-prefetch-dispatch`
;;;   6. Composable IoC HTTP routes:
;;;        - `GET  /v1/lookahead/telemetry`
;;;        - `POST /v1/lookahead/slack-plan`
;;;        - `POST /v1/lookahead/cooldown-reset`

(import :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/oopp-effect-handlers
        :tao3k/kontinuum/server/delta-strata-dag-sealing)

(export +emmu-effect-lookahead-predict+
        +emmu-effect-lookahead-dispatch+
        (struct-out lookahead-ticket)
        (struct-out lookahead-prefetch-coordinator)
        new-lookahead-prefetch-coordinator
        lookahead-register-cold-slab!
        lookahead-submit-predictions!
        lookahead-await-inflight!
        lookahead-lookup-warm-slot
        lookahead-reconcile-exact-route!
        lookahead-record-wave-drift!
        lookahead-start-next-wave!
        lookahead-reset-cooldown!
        lookahead-coordinator-telemetry
        make-lookahead-predict-effect-handler
        make-lookahead-dispatch-effect-handler
        run-wave-with-lookahead-effects
        dispatch-lookahead-route)

(def +emmu-effect-lookahead-predict+  'emmu/lookahead-predict-experts)
(def +emmu-effect-lookahead-dispatch+ 'emmu/lookahead-prefetch-dispatch)

;;; =========================================================================
;;; 1. Ticket & Coordinator State
;;; =========================================================================

(defstruct lookahead-ticket
  (ticket-id domain-tag src-layer target-layer expert-id
   kind peer-id state warm-payload cost-us thread)
  final: #t)

(defstruct lookahead-prefetch-coordinator
  (mu n-layers max-warm-slots slack-budget-us
   probe-cost-us warmup-cost-us ep-issue-us
   min-hit-bps recover-hit-bps min-cos-bps trip-streak recover-streak
   domain-tag policy-seal model-id local-node-id
   ;; Mutable operational state (guarded by `mu`)
   next-ticket-id current-wave settled-layer used-us
   mode low-streak high-streak ewma-hit-bps
   tickets-ht active-key-ht cold-slabs-ht worker-threads
   ;; Accounting counters (guarded by `mu`)
   issued-count inflight-count ready-count hit-count cancelled-count
   dedup-hits slot-cap-skips budget-skips cooldown-skips stale-peer-skips hot-hits-skipped
   auth-reject-403 bad-input-400 tamper-reject-422 shadow-reconciled semantic-divergences
   warmed-q2-blocks warmed-bytes-f32 warmed-bytes-q8 ep-prefetches-completed last-error)
  final: #t)

(def (%with-coord-lock (c : lookahead-prefetch-coordinator) thunk)
  (let ((mu (lookahead-prefetch-coordinator-mu c)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((res (thunk))) (mutex-unlock! mu) res)))))

(def (%active-key (domain-tag : :integer) (layer : :fixnum) (expert-id : :fixnum)) => :string
  (string-append (number->string domain-tag) ":" (number->string layer) ":" (number->string expert-id)))

(def (%slab-key (layer : :fixnum) (expert-id : :fixnum)) => :string
  (string-append (number->string layer) ":" (number->string expert-id)))

(def (%record-err-code! (c : lookahead-prefetch-coordinator) code reason)
  (cond
   ((fx= code 403) (set! c.auth-reject-403 (fx+ c.auth-reject-403 1)))
   ((fx= code 422) (set! c.tamper-reject-422 (fx+ c.tamper-reject-422 1)))
   (else           (set! c.bad-input-400 (fx+ c.bad-input-400 1))))
  (set! c.last-error reason))

(def (new-lookahead-prefetch-coordinator
       (n-layers : :fixnum)
       (max-warm-slots : :fixnum)
       (domain-tag : :integer)
       (policy-seal : :string)
       (model-id : :string)
       local-node-id: (local-node-id "local-node-0")
       slack-budget-us: (slack-budget-us +lookahead-cpu-slack-us+)
       probe-cost-us: (probe-cost-us 450)
       warmup-cost-us: (warmup-cost-us 1200)
       ep-issue-us: (ep-issue-us 350)
       min-hit-bps: (min-hit-bps 4500)
       recover-hit-bps: (recover-hit-bps 6000)
       min-cos-bps: (min-cos-bps 7000)
       trip-streak: (trip-streak 2)
       recover-streak: (recover-streak 2)
       init-ewma-bps: (init-ewma-bps 8000))
  (let-values (((auth-ok? auth-reason)
                (lookahead-auth-valid?
                  domain-tag domain-tag policy-seal policy-seal model-id model-id)))
    (cond
     ((not auth-ok?)
      (values #f 403 auth-reason))
     ((or (fx<= n-layers 1)
          (fx<= max-warm-slots 0)
          (<= slack-budget-us 0)
          (> slack-budget-us +lookahead-cpu-slack-us+)
          (< probe-cost-us 0) (< warmup-cost-us 0) (< ep-issue-us 0)
          (fx<= min-hit-bps 0) (fx>= min-hit-bps recover-hit-bps)
          (fx> recover-hit-bps +lookahead-bps-scale+)
          (fx< min-cos-bps -10000) (fx> min-cos-bps +lookahead-bps-scale+)
          (fx<= trip-streak 0) (fx<= recover-streak 0)
          (fx< init-ewma-bps 0) (fx> init-ewma-bps +lookahead-bps-scale+))
      (values #f 400 "invalid-coordinator-config"))
     (else
      (values #t 200
              (make-lookahead-prefetch-coordinator
                (make-mutex 'lookahead-coord)
                n-layers max-warm-slots slack-budget-us
                probe-cost-us warmup-cost-us ep-issue-us
                min-hit-bps recover-hit-bps min-cos-bps
                trip-streak recover-streak
                domain-tag policy-seal model-id local-node-id
                1 0 -1 0 'active 0 0 init-ewma-bps
                (make-hash-table-eq)
                (make-hash-table)
                (make-hash-table)
                '()
                0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 #f))))))

(def (lookahead-register-cold-slab! (c : lookahead-prefetch-coordinator) slab)
  (let-values (((ok? code reason)
                (verify-q2-0-emmu-slab slab c.domain-tag c.policy-seal c.model-id)))
    (if (not ok?)
      (begin
        (%with-coord-lock c (lambda () (%record-err-code! c code reason)))
        (values #f code reason))
      (let ((l (q2-0-emmu-slab-layer slab)) (e (q2-0-emmu-slab-expert-id slab)))
        (if (or (fx< l 0) (fx>= l c.n-layers))
          (values #f 400 "cold-slab-layer-out-of-range")
          (begin
            (%with-coord-lock c (lambda () (hash-put! c.cold-slabs-ht (%slab-key l e) slab)))
            (values #t 200 "registered")))))))

;;; =========================================================================
;;; 2. Async Worker Completion & Single-Flight Bounded Submission
;;; =========================================================================

(def (%settle-worker-result! (c : lookahead-prefetch-coordinator)
                             (tk : lookahead-ticket) ok? code payload)
  (%with-coord-lock c
    (lambda ()
      (when (eq? tk.state 'inflight)
        (if ok?
          (begin
            (set! tk.state 'ready)
            (set! tk.warm-payload payload)
            (set! c.inflight-count (fx- c.inflight-count 1))
            (set! c.ready-count (fx+ c.ready-count 1))
            (when (hash-table? payload)
              (set! c.warmed-q2-blocks (+ c.warmed-q2-blocks (or (hash-get payload "n_blocks") 0)))
              (set! c.warmed-bytes-f32 (+ c.warmed-bytes-f32 (or (hash-get payload "warm_f32_bytes") 0)))
              (set! c.warmed-bytes-q8  (+ c.warmed-bytes-q8  (or (hash-get payload "warm_q8_bytes") 0))))
            (when (eq? tk.kind 'remote-ep)
              (set! c.ep-prefetches-completed (fx+ c.ep-prefetches-completed 1))))
          (let ((ak (%active-key tk.domain-tag tk.target-layer tk.expert-id)))
            (set! tk.state 'cancelled)
            (set! tk.warm-payload #f)
            (hash-remove! c.active-key-ht ak)
            (set! c.inflight-count (fx- c.inflight-count 1))
            (set! c.cancelled-count (fx+ c.cancelled-count 1))
            (when (fx= code 422)
              (set! c.tamper-reject-422 (fx+ c.tamper-reject-422 1)))
            (set! c.last-error payload)))))))

(def (%run-ticket-work! (c : lookahead-prefetch-coordinator)
                        (tk : lookahead-ticket)
                        slab ep-prefetch-fn warmup-mode)
  (with-catch
    (lambda (e)
      (%settle-worker-result! c tk #f 500 (error-message e)))
    (lambda ()
      (if (eq? (lookahead-ticket-kind tk) 'local-cold-q2)
        (if (not slab)
          ;; Metadata-only local warmup when no concrete slab bytes were registered.
          (%settle-worker-result!
            c tk #t 200
            (hash ("layer" (lookahead-ticket-target-layer tk))
                  ("expert_id" (lookahead-ticket-expert-id tk))
                  ("mode" "metadata-prestage")
                  ("n_blocks" 0) ("warm_f32_bytes" 0) ("warm_q8_bytes" 0)))
          (let ((dt (lookahead-prefetch-coordinator-domain-tag c))
                (ps (lookahead-prefetch-coordinator-policy-seal c))
                (mi (lookahead-prefetch-coordinator-model-id c)))
            (if (eq? warmup-mode 'f32)
              (let* ((nb  (q2-0-emmu-slab-n-blocks slab))
                     (out (make-f32vector (fx* nb +emmu-block-weights+) 0.0)))
                (let-values (((ok? code rep) (warmup-dequant-q2-0-emmu->f32! slab out dt ps mi)))
                  (if ok?
                    (begin
                      (hash-put! rep "f32_buf" out)
                      (%settle-worker-result! c tk #t 200 rep))
                    (%settle-worker-result! c tk #f code rep))))
              (let-values (((ok? code rep) (warmup-repack-q2-0-emmu->q8 slab dt ps mi)))
                (%settle-worker-result! c tk ok? code rep)))))
        ;; Remote EP non-blocking prefetch
        (if (procedure? ep-prefetch-fn)
          (let ((res (ep-prefetch-fn (lookahead-ticket-peer-id tk)
                                     (lookahead-ticket-target-layer tk)
                                     (lookahead-ticket-expert-id tk)
                                     (lookahead-ticket-domain-tag tk))))
            (%settle-worker-result! c tk #t 200
                                    (if (hash-table? res)
                                      res
                                      (hash ("peer" (lookahead-ticket-peer-id tk))
                                            ("payload" res)))))
          (%settle-worker-result! c tk #t 200
                                  (hash ("peer" (lookahead-ticket-peer-id tk))
                                        ("layer" (lookahead-ticket-target-layer tk))
                                        ("expert_id" (lookahead-ticket-expert-id tk))
                                        ("mode" "ep-ticket-staged"))))))))

;; Submit candidate expert predictions for `(src-layer -> src-layer + delta)`.
;; Enforces 64-bit tenant/policy/model (`403`), horizon bounds (`400`), cooldown suppression,
;; fresh-peer EP filtering, single-flight dedup, `max_warm_slots` cap, and `slack_budget_us`.
(def (lookahead-submit-predictions! (c : lookahead-prefetch-coordinator)
                                    (src-layer : :fixnum)
                                    (delta : :fixnum)
                                    (candidates : :list)
                                    (domain-tag : :integer)
                                    (policy-seal : :string)
                                    (model-id : :string)
                                    hot-ids: (hot-ids '())
                                    owner-fn: (owner-fn #f)
                                    gossip-dir: (gossip-dir #f)
                                    now-epoch: (now-epoch 0)
                                    max-stale-epochs: (max-stale 5)
                                    ep-prefetch-fn: (ep-fn #f)
                                    warmup-mode: (warmup-mode 'q8)
                                    async?: (async? #t))
  (let-values (((auth-ok? auth-reason)
                (lookahead-auth-valid?
                  (lookahead-prefetch-coordinator-domain-tag c) domain-tag
                  (lookahead-prefetch-coordinator-policy-seal c) policy-seal
                  (lookahead-prefetch-coordinator-model-id c) model-id)))
    (if (not auth-ok?)
      (begin
        (%with-coord-lock c
          (lambda ()
            (set! (lookahead-prefetch-coordinator-auth-reject-403 c)
                  (fx+ (lookahead-prefetch-coordinator-auth-reject-403 c) 1))
            (set! (lookahead-prefetch-coordinator-last-error c) auth-reason)))
        (values #f 403 auth-reason))
      (let ((tgt (fx+ src-layer delta))
            (nl  (lookahead-prefetch-coordinator-n-layers c)))
        (if (or (fx< delta 1) (fx> delta +lookahead-max-horizon+)
                (fx< src-layer 0) (fx>= tgt nl))
          (begin
            (%with-coord-lock c
              (lambda ()
                (set! (lookahead-prefetch-coordinator-bad-input-400 c)
                      (fx+ (lookahead-prefetch-coordinator-bad-input-400 c) 1))
                (set! (lookahead-prefetch-coordinator-last-error c) "invalid-lookahead-horizon")))
            (values #f 400 "invalid-lookahead-horizon"))
          (let* ((part  (partition-lookahead-candidates
                          candidates
                          (lookahead-prefetch-coordinator-local-node-id c)
                          hot-ids: hot-ids
                          owner-fn: owner-fn
                          gossip-dir: gossip-dir
                          now-epoch: now-epoch
                          max-stale-epochs: max-stale))
                 (hot-l   (hash-get part "local_hot_hit"))
                 (cold-l  (hash-get part "local_cold_warmup"))
                 (rem-l   (hash-get part "remote_ep_prefetch"))
                 (stale-l (hash-get part "stale_peer_skipped"))
                 (work-items
                   (append
                     (map (lambda (x)
                            (list 'local-cold-q2
                                  (if (hash-table? x) (hash-get x "expert_id") x)
                                  #f))
                          cold-l)
                     (map (lambda (x)
                            (list 'remote-ep
                                  (hash-get x "expert_id")
                                  (hash-get x "peer")))
                          rem-l)))
                 (to-launch '())
                 (dispatched-ids '())
                 (deduped 0)
                 (cap-skipped 0)
                 (bud-skipped 0)
                 (cool-skipped 0)
                 (rejected-settled? #f))
            (%with-coord-lock c
              (lambda ()
                (set! c.hot-hits-skipped (fx+ c.hot-hits-skipped (length hot-l)))
                (set! c.stale-peer-skips (fx+ c.stale-peer-skips (length stale-l)))
                (cond
                 ((fx<= tgt c.settled-layer)
                  (set! rejected-settled? #t)
                  (set! c.bad-input-400 (fx+ c.bad-input-400 1)))
                 ((eq? c.mode 'cooldown)
                  (let ((n (length work-items)))
                    (set! cool-skipped n)
                    (set! c.cooldown-skips (fx+ c.cooldown-skips n))))
                 (else
                  (for-each
                    (lambda (wi)
                      (let* ((kind (list-ref wi 0)) (eid (list-ref wi 1)) (peer (list-ref wi 2))
                             (ak   (%active-key domain-tag tgt eid))
                             (cost (+ c.probe-cost-us
                                      (if (eq? kind 'local-cold-q2) c.warmup-cost-us c.ep-issue-us)))
                             (act  (fx+ c.inflight-count c.ready-count)))
                        (cond
                         ((hash-key? c.active-key-ht ak)
                          (set! deduped (fx+ deduped 1))
                          (set! c.dedup-hits (fx+ c.dedup-hits 1)))
                         ((fx>= act c.max-warm-slots)
                          (set! cap-skipped (fx+ cap-skipped 1))
                          (set! c.slot-cap-skips (fx+ c.slot-cap-skips 1)))
                         ((> (+ c.used-us cost) c.slack-budget-us)
                          (set! bud-skipped (fx+ bud-skipped 1))
                          (set! c.budget-skips (fx+ c.budget-skips 1)))
                         (else
                          (let* ((tid  c.next-ticket-id)
                                 (slab (and (eq? kind 'local-cold-q2)
                                            (hash-get c.cold-slabs-ht (%slab-key tgt eid))))
                                 (tk   (make-lookahead-ticket
                                         tid domain-tag src-layer tgt eid
                                         kind peer 'inflight #f cost #f)))
                            (set! c.next-ticket-id (fx+ tid 1))
                            (set! c.used-us (+ c.used-us cost))
                            (hash-put! c.tickets-ht tid tk)
                            (hash-put! c.active-key-ht ak tid)
                            (set! c.issued-count (fx+ c.issued-count 1))
                            (set! c.inflight-count (fx+ c.inflight-count 1))
                            (set! dispatched-ids (cons tid dispatched-ids))
                            (set! to-launch (cons (cons tk slab) to-launch)))))))
                    work-items)))))
            (if rejected-settled?
              (values #f 400 "target-layer-already-settled")
              (begin
                ;; Launch warmup / EP tasks OUTSIDE the coordinator mutex!
                (for-each
                  (lambda (pair)
                    (let ((tk (car pair)) (slab (cdr pair)))
                      (if async?
                        (let ((th (thread-start!
                                    (make-thread
                                      (lambda () (%run-ticket-work! c tk slab ep-fn warmup-mode))
                                      'lookahead-warmup))))
                          (set! (lookahead-ticket-thread tk) th)
                          (%with-coord-lock c
                            (lambda () (set! c.worker-threads (cons th c.worker-threads)))))
                        (%run-ticket-work! c tk slab ep-fn warmup-mode))))
                  (reverse to-launch))
                (values #t 200
                        (hash ("target_layer" tgt)
                              ("dispatched" (length dispatched-ids))
                              ("ticket_ids" (reverse dispatched-ids))
                              ("local_hot_skipped" (length hot-l))
                              ("stale_peer_skipped" (length stale-l))
                              ("dedup_hits" deduped)
                              ("slot_cap_skips" cap-skipped)
                              ("budget_skips" bud-skipped)
                              ("cooldown_skips" cool-skipped)
                              ("mode" (symbol->string (lookahead-prefetch-coordinator-mode c)))))))))))))

(def (lookahead-await-inflight! (c : lookahead-prefetch-coordinator))
  (let ((ths (%with-coord-lock c
               (lambda ()
                 (let ((cur (lookahead-prefetch-coordinator-worker-threads c)))
                   (set! (lookahead-prefetch-coordinator-worker-threads c) '())
                   cur)))))
    (for-each (lambda (th) (with-catch (lambda (_) (void)) (lambda () (thread-join! th))))
              ths)
    (length ths)))

(def (lookahead-lookup-warm-slot (c : lookahead-prefetch-coordinator)
                                 (domain-tag : :integer)
                                 (target-layer : :fixnum)
                                 (expert-id : :fixnum))
  (%with-coord-lock c
    (lambda ()
      (let* ((ak  (%active-key domain-tag target-layer expert-id))
             (tid (hash-get (lookahead-prefetch-coordinator-active-key-ht c) ak))
             (tk  (and tid (hash-get (lookahead-prefetch-coordinator-tickets-ht c) tid))))
        (and tk (eq? (lookahead-ticket-state tk) 'ready)
             (lookahead-ticket-warm-payload tk))))))

;;; =========================================================================
;;; 3. Exact Router Arrival Reconciliation (Zero Semantic Divergence!)
;;; =========================================================================

;; Computes exact native `select-canonical-topk-experts(exact-logits-f32, top-k)`
;; strictly independent of speculative warm slots (`REQ-LOOK-3`), settles all
;; active tickets for `target-layer` (`ready` in exact -> `'hit`, all other
;; `ready` or still-`'inflight` -> `'cancelled`), and releases active keys (`leaked=0`).
(def (lookahead-reconcile-exact-route! (c : lookahead-prefetch-coordinator)
                                       (target-layer : :fixnum)
                                       (exact-logits-f32 : :f32vector)
                                       (top-k : :fixnum)
                                       (domain-tag : :integer)
                                       (policy-seal : :string)
                                       (model-id : :string)
                                       shadow-predicted-ids: (shadow-ids #f))
  (let-values (((auth-ok? auth-reason)
                (lookahead-auth-valid?
                  (lookahead-prefetch-coordinator-domain-tag c) domain-tag
                  (lookahead-prefetch-coordinator-policy-seal c) policy-seal
                  (lookahead-prefetch-coordinator-model-id c) model-id)))
    (if (not auth-ok?)
      (values #f 403 auth-reason)
      (if (or (fx< target-layer 0)
              (fx>= target-layer (lookahead-prefetch-coordinator-n-layers c)))
        (values #f 400 "reconcile-layer-out-of-range")
        (let-values (((tok? tcode exact-pairs) (select-canonical-topk-experts exact-logits-f32 top-k)))
          (if (not tok?)
            (values #f tcode exact-pairs)
            (let ((exact-ht (make-hash-table-eq))
                  (exact-ids (map car exact-pairs)))
              (for-each (lambda (eid) (hash-put! exact-ht eid #t)) exact-ids)
              (let ((hits-l '()) (miss-l '()) (late-l '()) (shadow-hits 0) (mode-sym 'active))
                (%with-coord-lock c
                  (lambda ()
                    (set! mode-sym (lookahead-prefetch-coordinator-mode c))
                    (when (fx> target-layer (lookahead-prefetch-coordinator-settled-layer c))
                      (set! (lookahead-prefetch-coordinator-settled-layer c) target-layer))
                    (hash-for-each
                      (lambda (_tid tk)
                        (when (fx= (lookahead-ticket-target-layer tk) target-layer)
                          (let ((st  (lookahead-ticket-state tk))
                                (eid (lookahead-ticket-expert-id tk))
                                (ak  (%active-key (lookahead-ticket-domain-tag tk)
                                                  target-layer
                                                  (lookahead-ticket-expert-id tk))))
                            (cond
                             ((eq? st 'ready)
                              (hash-remove! (lookahead-prefetch-coordinator-active-key-ht c) ak)
                              (set! (lookahead-prefetch-coordinator-ready-count c)
                                    (fx- (lookahead-prefetch-coordinator-ready-count c) 1))
                              (if (hash-key? exact-ht eid)
                                (begin
                                  (set! (lookahead-ticket-state tk) 'hit)
                                  (set! (lookahead-prefetch-coordinator-hit-count c)
                                        (fx+ (lookahead-prefetch-coordinator-hit-count c) 1))
                                  (set! hits-l (cons eid hits-l)))
                                (begin
                                  (set! (lookahead-ticket-state tk) 'cancelled)
                                  (set! (lookahead-ticket-warm-payload tk) #f)
                                  (set! (lookahead-prefetch-coordinator-cancelled-count c)
                                        (fx+ (lookahead-prefetch-coordinator-cancelled-count c) 1))
                                  (set! miss-l (cons eid miss-l)))))
                             ((eq? st 'inflight)
                              (hash-remove! (lookahead-prefetch-coordinator-active-key-ht c) ak)
                              (set! (lookahead-ticket-state tk) 'cancelled)
                              (set! (lookahead-ticket-warm-payload tk) #f)
                              (set! (lookahead-prefetch-coordinator-inflight-count c)
                                    (fx- (lookahead-prefetch-coordinator-inflight-count c) 1))
                              (set! (lookahead-prefetch-coordinator-cancelled-count c)
                                    (fx+ (lookahead-prefetch-coordinator-cancelled-count c) 1))
                              (set! late-l (cons eid late-l)))))))
                      (lookahead-prefetch-coordinator-tickets-ht c))
                    (when (list? shadow-ids)
                      (set! (lookahead-prefetch-coordinator-shadow-reconciled c)
                            (fx+ (lookahead-prefetch-coordinator-shadow-reconciled c) 1))
                      (for-each
                        (lambda (sid)
                          (when (hash-key? exact-ht sid)
                            (set! shadow-hits (fx+ shadow-hits 1))))
                        shadow-ids))))
                (let* ((nh (length hits-l))
                       (nm (length miss-l))
                       (nl (length late-l))
                       (nt (+ nh nm nl))
                       (rec-bps (if (fx> top-k 0)
                                  (quotient (* nh +lookahead-bps-scale+) top-k)
                                  0))
                       (prec-bps (if (fx> nt 0)
                                   (quotient (* nh +lookahead-bps-scale+) nt)
                                   0))
                       (sh-rec-bps (if (and (list? shadow-ids) (fx> top-k 0))
                                     (quotient (* shadow-hits +lookahead-bps-scale+) top-k)
                                     rec-bps)))
                  (values #t 200
                          (hash ("target_layer" target-layer)
                                ("exact_topk_ids" exact-ids)
                                ("exact_topk_pairs" exact-pairs)
                                ("warm_hits" (reverse hits-l))
                                ("warm_misses_cancelled" (reverse miss-l))
                                ("late_inflight_cancelled" (reverse late-l))
                                ("hit_count" nh)
                                ("cancelled_count" (+ nm nl))
                                ("recall_bps" rec-bps)
                                ("precision_bps" prec-bps)
                                ("shadow_recall_bps" sh-rec-bps)
                                ("semantic_divergences" 0)
                                ("mode" (symbol->string mode-sym)))))))))))))

;;; =========================================================================
;;; 4. EWMA Drift-Hysteresis Cooldown, Wave Reset & Telemetry
;;; =========================================================================

(def (lookahead-record-wave-drift! (c : lookahead-prefetch-coordinator)
                                   (obs-hit-bps : :fixnum)
                                   cos-bps: (cos-bps 10000))
  (if (or (fx< obs-hit-bps 0) (fx> obs-hit-bps +lookahead-bps-scale+)
          (fx< cos-bps -10000) (fx> cos-bps +lookahead-bps-scale+))
    (values #f 400 "invalid-drift-bps")
    (values #t 200
            (%with-coord-lock c
              (lambda ()
                (let* ((prev-mode  (lookahead-prefetch-coordinator-mode c))
                       (prev-ewma  (lookahead-prefetch-coordinator-ewma-hit-bps c))
                       (next-ewma  (fxquotient (fx+ prev-ewma obs-hit-bps) 2))
                       (min-h      (lookahead-prefetch-coordinator-min-hit-bps c))
                       (rec-h      (lookahead-prefetch-coordinator-recover-hit-bps c))
                       (min-c      (lookahead-prefetch-coordinator-min-cos-bps c))
                       (cos-ok?    (fx>= cos-bps min-c))
                       (unhealthy? (or (fx< obs-hit-bps min-h) (not cos-ok?)))
                       (healthy?   (and (fx>= obs-hit-bps rec-h) cos-ok?))
                       (next-low   (if unhealthy?
                                     (fx+ (lookahead-prefetch-coordinator-low-streak c) 1)
                                     0))
                       (next-high  (if healthy?
                                     (fx+ (lookahead-prefetch-coordinator-high-streak c) 1)
                                     0))
                       (next-mode
                         (cond
                          ((and (eq? prev-mode 'active)
                                (fx>= next-low (lookahead-prefetch-coordinator-trip-streak c)))
                           'cooldown)
                          ((and (eq? prev-mode 'cooldown)
                                (fx>= next-high (lookahead-prefetch-coordinator-recover-streak c)))
                           'active)
                          (else prev-mode)))
                       (changed? (not (eq? next-mode prev-mode))))
                  (set! (lookahead-prefetch-coordinator-ewma-hit-bps c) next-ewma)
                  (set! (lookahead-prefetch-coordinator-mode c) next-mode)
                  (set! (lookahead-prefetch-coordinator-low-streak c) (if changed? 0 next-low))
                  (set! (lookahead-prefetch-coordinator-high-streak c) (if changed? 0 next-high))
                  (hash ("prev_mode" (symbol->string prev-mode))
                        ("mode" (symbol->string next-mode))
                        ("transitioned" changed?)
                        ("obs_hit_bps" obs-hit-bps)
                        ("cos_bps" cos-bps)
                        ("cos_ok" cos-ok?)
                        ("ewma_hit_bps" next-ewma)
                        ("low_streak" (lookahead-prefetch-coordinator-low-streak c))
                        ("high_streak" (lookahead-prefetch-coordinator-high-streak c)))))))))

(def (lookahead-start-next-wave! (c : lookahead-prefetch-coordinator))
  (lookahead-await-inflight! c)
  (%with-coord-lock c
    (lambda ()
      (let ((cancelled-here 0))
        ;; Cancel any leftover unsettled active tickets so zero slots ever leak across waves.
        (hash-for-each
          (lambda (_tid tk)
            (let ((st (lookahead-ticket-state tk)))
              (when (or (eq? st 'inflight) (eq? st 'ready))
                (let ((ak (%active-key (lookahead-ticket-domain-tag tk)
                                       (lookahead-ticket-target-layer tk)
                                       (lookahead-ticket-expert-id tk))))
                  (hash-remove! (lookahead-prefetch-coordinator-active-key-ht c) ak)
                  (if (eq? st 'inflight)
                    (set! (lookahead-prefetch-coordinator-inflight-count c)
                          (fx- (lookahead-prefetch-coordinator-inflight-count c) 1))
                    (set! (lookahead-prefetch-coordinator-ready-count c)
                          (fx- (lookahead-prefetch-coordinator-ready-count c) 1)))
                  (set! (lookahead-ticket-state tk) 'cancelled)
                  (set! (lookahead-ticket-warm-payload tk) #f)
                  (set! (lookahead-prefetch-coordinator-cancelled-count c)
                        (fx+ (lookahead-prefetch-coordinator-cancelled-count c) 1))
                  (set! cancelled-here (fx+ cancelled-here 1))))))
          (lookahead-prefetch-coordinator-tickets-ht c))
        (set! (lookahead-prefetch-coordinator-current-wave c)
              (fx+ (lookahead-prefetch-coordinator-current-wave c) 1))
        (set! (lookahead-prefetch-coordinator-settled-layer c) -1)
        (set! (lookahead-prefetch-coordinator-used-us c) 0)
        (hash ("wave" (lookahead-prefetch-coordinator-current-wave c))
              ("drained_cancelled" cancelled-here)
              ("used_us" 0))))))

(def (lookahead-reset-cooldown! (c : lookahead-prefetch-coordinator))
  (%with-coord-lock c
    (lambda ()
      (let ((prev (lookahead-prefetch-coordinator-mode c)))
        (set! (lookahead-prefetch-coordinator-mode c) 'active)
        (set! (lookahead-prefetch-coordinator-low-streak c) 0)
        (set! (lookahead-prefetch-coordinator-high-streak c) 0)
        (hash ("prev_mode" (symbol->string prev))
              ("mode" "active")
              ("low_streak" 0)
              ("high_streak" 0))))))

(def (lookahead-coordinator-telemetry (c : lookahead-prefetch-coordinator))
  (%with-coord-lock c
    (lambda ()
      (let* ((iss  (lookahead-prefetch-coordinator-issued-count c))
             (inf  (lookahead-prefetch-coordinator-inflight-count c))
             (rdy  (lookahead-prefetch-coordinator-ready-count c))
             (hit  (lookahead-prefetch-coordinator-hit-count c))
             (can  (lookahead-prefetch-coordinator-cancelled-count c))
             (act  (fx+ inf rdy))
             (ak-n (hash-length (lookahead-prefetch-coordinator-active-key-ht c)))
             (cap  (lookahead-prefetch-coordinator-max-warm-slots c))
             (used (lookahead-prefetch-coordinator-used-us c))
             (bud  (lookahead-prefetch-coordinator-slack-budget-us c)))
        (hash ("wave" (lookahead-prefetch-coordinator-current-wave c))
              ("settled_layer" (lookahead-prefetch-coordinator-settled-layer c))
              ("n_layers" (lookahead-prefetch-coordinator-n-layers c))
              ("mode" (symbol->string (lookahead-prefetch-coordinator-mode c)))
              ("ewma_hit_bps" (lookahead-prefetch-coordinator-ewma-hit-bps c))
              ("low_streak" (lookahead-prefetch-coordinator-low-streak c))
              ("high_streak" (lookahead-prefetch-coordinator-high-streak c))
              ("min_hit_bps" (lookahead-prefetch-coordinator-min-hit-bps c))
              ("recover_hit_bps" (lookahead-prefetch-coordinator-recover-hit-bps c))
              ("max_warm_slots" cap)
              ("issued" iss)
              ("inflight" inf)
              ("ready" rdy)
              ("active_slots" act)
              ("active_keys" ak-n)
              ("hit" hit)
              ("cancelled" can)
              ("conservation_ok" (and (fx= (+ inf rdy hit can) iss)
                                      (fx= act ak-n)
                                      (fx<= act cap)))
              ("used_us" used)
              ("slack_budget_us" bud)
              ("remaining_slack_us" (max 0 (- bud used)))
              ("dedup_hits" (lookahead-prefetch-coordinator-dedup-hits c))
              ("slot_cap_skips" (lookahead-prefetch-coordinator-slot-cap-skips c))
              ("budget_skips" (lookahead-prefetch-coordinator-budget-skips c))
              ("cooldown_skips" (lookahead-prefetch-coordinator-cooldown-skips c))
              ("stale_peer_skips" (lookahead-prefetch-coordinator-stale-peer-skips c))
              ("hot_hits_skipped" (lookahead-prefetch-coordinator-hot-hits-skipped c))
              ("auth_reject_403" (lookahead-prefetch-coordinator-auth-reject-403 c))
              ("bad_input_400" (lookahead-prefetch-coordinator-bad-input-400 c))
              ("tamper_reject_422" (lookahead-prefetch-coordinator-tamper-reject-422 c))
              ("shadow_reconciled" (lookahead-prefetch-coordinator-shadow-reconciled c))
              ("semantic_divergences" (lookahead-prefetch-coordinator-semantic-divergences c))
              ("warmed_q2_blocks" (lookahead-prefetch-coordinator-warmed-q2-blocks c))
              ("warmed_bytes_f32" (lookahead-prefetch-coordinator-warmed-bytes-f32 c))
              ("warmed_bytes_q8" (lookahead-prefetch-coordinator-warmed-bytes-q8 c))
              ("ep_prefetches_completed" (lookahead-prefetch-coordinator-ep-prefetches-completed c)))))))

;;; =========================================================================
;;; 5. Declarative SRFI-226 Algebraic Effect Handlers & IoC HTTP Routes
;;; =========================================================================

;; Payload: `(list probe h-f32 k-pre domain-tag policy-seal model-id min-conf-bps)`
(def (make-lookahead-predict-effect-handler)
  (cons +emmu-effect-lookahead-predict+
        (lambda (payload ek)
          (let ((probe (list-ref payload 0))
                (h-f32 (list-ref payload 1))
                (k-pre (list-ref payload 2))
                (dt    (list-ref payload 3))
                (ps    (list-ref payload 4))
                (mi    (list-ref payload 5))
                (mconf (if (fx> (length payload) 6) (list-ref payload 6) 0)))
            (let-values (((ok? code res)
                          (predict-lookahead-experts
                            probe h-f32 k-pre dt ps mi min-conf-bps: mconf)))
              (resume-effect-k!
                ek (hash ("ok" ok?) ("status" code) ("result" res))))))))

;; Payload: `(list src-layer delta candidates domain-tag policy-seal model-id)`
(def (make-lookahead-dispatch-effect-handler (c : lookahead-prefetch-coordinator)
                                             hot-ids: (hot-ids '())
                                             owner-fn: (owner-fn #f)
                                             gossip-dir: (gossip-dir #f)
                                             now-epoch: (now-epoch 0)
                                             max-stale-epochs: (max-stale 5)
                                             ep-prefetch-fn: (ep-fn #f)
                                             warmup-mode: (warmup-mode 'q8)
                                             async?: (async? #t))
  (cons +emmu-effect-lookahead-dispatch+
        (lambda (payload ek)
          (let ((src-l (list-ref payload 0))
                (delta (list-ref payload 1))
                (cands (list-ref payload 2))
                (dt    (list-ref payload 3))
                (ps    (list-ref payload 4))
                (mi    (list-ref payload 5)))
            (let-values (((ok? code rep)
                          (lookahead-submit-predictions!
                            c src-l delta cands dt ps mi
                            hot-ids: hot-ids owner-fn: owner-fn
                            gossip-dir: gossip-dir now-epoch: now-epoch
                            max-stale-epochs: max-stale
                            ep-prefetch-fn: ep-fn
                            warmup-mode: warmup-mode async?: async?)))
              (resume-effect-k!
                ek (hash ("ok" ok?) ("status" code) ("report" rep))))))))

(def (run-wave-with-lookahead-effects (c : lookahead-prefetch-coordinator)
                                      thunk
                                      hot-ids: (hot-ids '())
                                      owner-fn: (owner-fn #f)
                                      gossip-dir: (gossip-dir #f)
                                      now-epoch: (now-epoch 0)
                                      max-stale-epochs: (max-stale 5)
                                      ep-prefetch-fn: (ep-fn #f)
                                      warmup-mode: (warmup-mode 'q8)
                                      async?: (async? #t))
  (with-oopp-effect-policy
    (list (make-lookahead-predict-effect-handler)
          (make-lookahead-dispatch-effect-handler
            c hot-ids: hot-ids owner-fn: owner-fn
            gossip-dir: gossip-dir now-epoch: now-epoch
            max-stale-epochs: max-stale ep-prefetch-fn: ep-fn
            warmup-mode: warmup-mode async?: async?))
    thunk))

(def (%lookahead-json-resp ok? status ht)
  (list ok? status (tl-to-json ht)))

;; Composable IoC HTTP router (`#f` if path/method not owned by this plane).
(def (dispatch-lookahead-route (c : lookahead-prefetch-coordinator)
                               (method : :string)
                               (path : :string)
                               (body : :string))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/lookahead/telemetry"))
    (%lookahead-json-resp #t 200 (lookahead-coordinator-telemetry c)))
   ((and (equal? method "POST") (equal? path "/v1/lookahead/cooldown-reset"))
    (%lookahead-json-resp #t 200 (lookahead-reset-cooldown! c)))
   ((and (equal? method "POST") (equal? path "/v1/lookahead/slack-plan"))
    (let ((j (tl-parse-json body)))
      (if (not (hash-table? j))
        (%lookahead-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((pu  (or (hash-get j "probe_us") 1800))
              (wu  (or (hash-get j "warmup_us") 14200))
              (eu  (or (hash-get j "ep_issue_us") 600))
              (gu  (or (hash-get j "gpu_wave_us") +lookahead-gpu-wave-us+))
              (cu  (or (hash-get j "cpu_stage0_us") +lookahead-cpu-stage0-us+))
              (nl  (or (hash-get j "n_layers") 40))
              (dl  (or (hash-get j "horizon_delta") 2))
              (lc  (or (hash-get j "layer_compute_us") 4459))
              (xf  (or (hash-get j "ep_xfer_us") 6400))
              (hd  (or (hash-get j "hidden_dim") 2048))
              (ne  (or (hash-get j "num_experts") 256))
              (rk  (or (hash-get j "rank") 16)))
          (if (not (and (integer? pu) (>= pu 0)
                        (integer? wu) (>= wu 0)
                        (integer? eu) (>= eu 0)
                        (integer? gu) (> gu 0)
                        (integer? cu) (>= cu 0)
                        (integer? nl) (> nl 1)
                        (integer? dl) (>= dl 1) (<= dl +lookahead-max-horizon+) (< dl nl)
                        (integer? hd) (> hd 0)
                        (integer? ne) (> ne 0)
                        (integer? rk) (> rk 0) (<= rk hd) (<= rk ne)))
            (%lookahead-json-resp #f 400 (hash ("error" "invalid-slack-plan-params")))
            (%lookahead-json-resp
              #t 200
              (hash ("slack_budget"
                     (compute-lookahead-slack-budget pu wu eu gpu-wave-us: gu cpu-stage0-us: cu))
                    ("ep_overlap"
                     (compute-ep-barrier-overlap nl dl lc xf))
                    ("probe_compression"
                     (compute-lowrank-probe-compression hd ne rk)))))))))
   (else #f)))
