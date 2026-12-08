;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheduler Admission Ordering, Idle Coalescing, Pressure Preemption, and
;;; Post-Decode Token/Clause Application Helpers (`server/scheduler-plane/scheduler-admission.ss`,
;;; split from `server/scheduler-plane/scheduler-core.ss`).
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/fact-store
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/server/scheduler-plane/scheduler-credit
        :tao3k/kontinuum/server/scheduler-plane/dual-slot-pipeline
        :tao3k/kontinuum/server/scheduler-plane/pareto-kdt-governor
        :tao3k/kontinuum/server/scheduler-plane/mode-selector
        :tao3k/kontinuum/server/kv-tiering-plane/kv-tiering
        :tao3k/kontinuum/server/kv-tiering-plane/memory-governor
        :tao3k/kontinuum/server/speculative-plane/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/prefill-coalescer
        :tao3k/kontinuum/server/epistemic-plane/dfa-tools
        :tao3k/kontinuum/server/kv-tiering-plane/moe-strata-cache
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/server/http-plane/metrics-routes
        :tao3k/kontinuum/server/continuation-plane/rollback-engine
        :tao3k/kontinuum/server/actor-protocol/semantic-repair-actor
        :tao3k/kontinuum/compiler/ascent-scheduler/admission)

(export compute-idle-coalesce-target
        compute-idle-coalesce-wait-s
        scheduler-governor-and-preemption-tick!
        scheduler-order-pending-requests
        scheduler-sweep-dropped-active!
        scheduler-exec-plain-decode-wave!
        scheduler-apply-decode-result!)

;;; Stage XX: Target burst size for bounded idle-wakeup micro-coalescing.
;;; Tight decoupled-SSM envelopes (`<= 4700 MiB`, e.g. 4.5 GB) match the `R=2`
;;; admission gate so `R=2` bursts exit the instant request #2 arrives; wider
;;; envelopes wait for up to `4` concurrent requests (`16x32` CLUT AMX).
(def (compute-idle-coalesce-target (budget-mb : :fixnum) (max-batch : :fixnum))
  => :fixnum
  (let ((cap (if (and (fx> budget-mb 0) (fx<= budget-mb 4700)) 2 4)))
    (fxmax 1 (fxmin max-batch cap))))

;;; Stage XX: Bounded pure-condvar idle-wakeup micro-coalesce wait (seconds).
;;; Returns `0.0` unless a decoupled-SSM scheduler is idle (`n-active == 0`) with
;;; `1 <= n-pending < target-batch`, not shutting down, and `remaining-s > 0.0`.
;;; Strictly clamped to `[0.0, 0.008]` (8 ms max, zero `thread-sleep!`, deadlock-free).
(def (compute-idle-coalesce-wait-s (ssm-decoupled? : :boolean)
                                   (n-active : :fixnum)
                                   (n-pending : :fixnum)
                                   (target-batch : :fixnum)
                                   (shutting-down? : :boolean)
                                   (remaining-s : :flonum))
  => :flonum
  (if (and ssm-decoupled?
           (fx= n-active 0)
           (fx>= n-pending 1)
           (fx< n-pending target-batch)
           (not shutting-down?)
           (> remaining-s 0.0))
    (if (> remaining-s 0.008) 0.008 remaining-s)
    0.0))

(def %last-tuner-tick-ms   0)
(def %last-tuner-active-n -1)

(def (scheduler-governor-and-preemption-tick! (st : server-state) (active : :list)
                                              (now-opt : :integer := -1))
  => :list
  (using (s st :- server-state)
    (let ((now (if (>= now-opt 0) now-opt (now-ms))))
      (when (fx> (memory-governor-budget-mb) 0)
        ;; Stage XVII-3: Preserve the tiny (~512 KiB) CPU Lineage bigram pool across
        ;; Tier-2 hard memory reclaims so warm requests retain 0-ms Lineage drafting.
        (memory-governor-tick! s active now
          (lambda (st0 force?) (sweep-expired-sessions! st0 force? #f))))
      ;; Throttle online POO tuner patch derivation to 200 ms cadence during steady
      ;; `normal/soft` (`plvl < 2`) decode with unchanged active count; immediate on `hard >= 2`.
      (let* ((plvl (memory-governor-pressure-code))
             (n-act (length active)))
        (if (or (fx>= plvl 2)
                (not (fx= n-act %last-tuner-active-n))
                (>= (- now %last-tuner-tick-ms) 200))
          (begin
            (set! %last-tuner-tick-ms now)
            (set! %last-tuner-active-n n-act)
            (online-profile-tuner-tick! s active now (has-active-vm-programs? s)))
          (scheduler-fastpath-record-tuner-skip!))
        (cond
         ((and (fx>= plvl 2) (pair? active) (not (server-shutting-down?)))
          (preempt-low-priority-reqs-on-pressure! active plvl))
         ((and (fx< plvl 2) (fx> (online-tuner-preempted-count) 0))
          (resume-preempted-reqs-if-headroom! active plvl))
         ((and (null? active) (fx< plvl 3) (fx> (online-tuner-preempted-count) 0)
               (not (server-shutting-down?)))
          (resume-preempted-reqs-if-headroom! active 1 1))
         (else active))))))

(def (scheduler-order-pending-requests (st : server-state) (now : :integer))
  => :list
  (using (s st :- server-state)
    (if (and (pair? s.pending-reqs) (pair? (cdr s.pending-reqs)))
      (let* ((pvec-reqs (list->vector s.pending-reqs))
             (n-p (vector-length pvec-reqs))
             (cands
              (let lp ((i 0 :- :fixnum) (acc '() :- :list))
                (if (fx>= i n-p)
                  (reverse acc)
                  (using (rr (vector-ref pvec-reqs i) :- gen-req)
                    (let* ((warm-p
                            (cond
                             ((fx> rr.spine-tok-len 0) rr.spine-tok-len)
                             ((and rr.session-id (hash-get s.session-seqs rr.session-id))
                              (fxquotient rr.plen 2))
                             (else 0)))
                           (enq-ms (inexact->exact (floor (* rr.t-enqueue-s 1000.0)))))
                      (lp (fx+ i 1)
                          (cons (make-admission-candidate
                                  i rr.enqueue-seq enq-ms rr.deadline-ms
                                  (fx+ rr.plen rr.max-tokens) warm-p rr.priority-boost)
                                acc))))))))
        (let-values (((ord reord urg) (ascent-order-pending-candidates cands now)))
          (record-ascent-admission-stats! reord urg)
          (map (lambda ((c :- admission-candidate))
                 (vector-ref pvec-reqs (admission-candidate-req-idx c)))
               ord)))
      s.pending-reqs)))

(def (scheduler-apply-decode-result! (st : server-state)
                                     (req : gen-req)
                                     (idx : :fixnum)
                                     (nt : :fixnum)
                                     lp-entry
                                     (dc-ms : :flonum)
                                     (first-step? : :boolean)
                                     (eos : :fixnum)
                                     (active : :list)
                                     batch-emit?: (batch-emit? : :boolean := #f))
  => :list
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((contract r.contract))
      (set! r.decode-ms (+ r.decode-ms dc-ms))
      (set! r.spec-passes (fx+ r.spec-passes 1))
      (when first-step?
        (set! r.prefill-pos r.plen)
        (maybe-pin-radix-ttl! s r))
      (when r.in-repair?
        (set! r.recompute-toks (fx+ r.recompute-toks 1)))
      (cond
       ((req-cancelled-now? r)
        (finish-req! s r 'cancelled)
        (remove-eq r active))
       ((fx< nt 0)
        ;; Unsatisfiable constraint intersection (empty bitset -> argmax -1):
        ;; fail closed immediately without pushing -1 or feeding OOB token to GPU.
        (when contract
          (discard-sse-buf! s r)
          (set! r.accepted? #f))
        (finish-req! s r 'constraint_unsat)
        (remove-eq r active))
       ((fx= nt eos)
        (if contract
          (let* ((t-c0 (now-s))
                 (txt (decode-token-list s.tok (reverse r.gen-ids)))
                 (vres (validate-clause-full! s r txt)))
            (set! r.check-ms (+ r.check-ms (* (- (now-s) t-c0) 1000.0)))
            (if (car vres)
              (begin
                (flush-sse-buf! r)
                (set! r.accepted? #t)
                (finish-req! s r 'stop)
                (remove-eq r active))
              (if (fx< r.repairs-used (plan-contract-max-repairs contract))
                (if (trigger-plan-rollback! s r (cdr vres))
                  active
                  (begin
                    (finish-req! s r 'oom)
                    (remove-eq r active)))
                (begin
                  (discard-sse-buf! s r)
                  (set! r.accepted? #f)
                  (finish-req! s r 'stop)
                  (remove-eq r active)))))
          (begin
            (finish-req! s r 'stop)
            (remove-eq r active))))
       (else
        (when r.verify-logits?
          (set! r.logits-chain
                (fnv64-chain r.logits-chain
                             (c-kont-engine-batch-logits-fnv64 s.engine idx))))
        (set! r.gen-ids (cons nt r.gen-ids))
        (when lp-entry
          (set! r.logprob-entries (cons lp-entry r.logprob-entries)))
        (set! r.last-tok nt)
        (set! r.decode-step (fx+ r.decode-step 1))
        (advance-req-dfa! s r nt)
        (let* ((hit-len? (fx>= r.decode-step r.max-tokens))
               (hit-stop? (and (pair? r.stop-seqs)
                               (gen-ids-hit-stop-tail? s.tok r.gen-ids r.stop-seqs)))
               (piece (and contract
                           (c-kont-tok-decode-piece s.tok nt))))
          (unless (or contract hit-len? hit-stop?)
            (maybe-publish-stream-chunk! r))
          (when r.stream?
            (if contract
              ;; Transactional SSE: buffer tentative piece until commit boundary!
              (when piece (set! r.sse-buf (cons piece r.sse-buf)))
              ;; True-SMP Zero-Bubble offload: decode & dispatch on worker core!
              (if batch-emit?
                (smp-post-emit-token-nosig! s r nt)
                (smp-post-emit-token! s r nt))))
          ;; Dynamic live fact dependency binding as quote IDs emerge mid-clause
          (when (and contract piece (plan-contract-use-live-facts? contract)
                     (or (string-contains? piece "\"")
                         (string-contains? piece ",")
                         (string-contains? piece "}")
                         (string-contains? piece "\n")))
            (let ((recent-txt (decode-token-list s.tok (take-recent-ids r.gen-ids 12))))
              (for-each
                (lambda ((qid :- :string))
                  (when (fact-store-get s.facts qid)
                    (bind-req-fact-dep! s r qid)))
                (extract-quote-ids recent-txt))))
          (cond
           ((and contract (or hit-len? hit-stop?
                              (and (fx>= r.decode-step 4)
                                   piece
                                   (clause-boundary-piece? piece))))
            (let* ((t-c0 (now-s))
                   (txt (decode-token-list s.tok (reverse r.gen-ids)))
                   (vres (validate-clause-full! s r txt)))
              (set! r.check-ms (+ r.check-ms (* (- (now-s) t-c0) 1000.0)))
              (cond
               ((not (car vres))
                (if (fx< r.repairs-used (plan-contract-max-repairs contract))
                  (if (trigger-plan-rollback! s r (cdr vres))
                    active
                    (begin
                      (finish-req! s r 'oom)
                      (remove-eq r active)))
                  (if (or hit-len? hit-stop?)
                    (begin
                      (discard-sse-buf! s r)
                      (set! r.accepted? #f)
                      (finish-req! s r (if hit-stop? 'stop 'length))
                      (remove-eq r active))
                    active)))
               (else
                (flush-sse-buf! r)
                (fact-store-unbind-req! s.facts r.id)
                (bind-contract-watch-facts! s r)
                (save-clause-checkpoint!
                  s r (fx+ r.plen r.decode-step -1) nt (length active))
                (if (or hit-len? hit-stop?)
                  (begin
                    (set! r.accepted? #t)
                    (finish-req! s r (if hit-stop? 'stop 'length))
                    (remove-eq r active))
                  active)))))
           (hit-stop?
            (finish-req! s r 'stop)
            (remove-eq r active))
           (hit-len?
            (finish-req! s r 'length)
            (remove-eq r active))
           (else active))))))))

;;; Cold-path sweep invoked only when the zero-alloc pre-scan detects a cancel,
;;; timeout, or mid-flight fact invalidation. Returns `(values survivors n-act has-fanout? has-need-pf? has-sf-wait?)`.
(def (scheduler-sweep-dropped-active! (st : server-state) (active : :list) (now-ms-val : :integer))
  (using (s st :- server-state)
    (let ((survivors '()) (n-act 0) (has-fanout? #f) (has-need-pf? #f) (has-sf-wait? #f))
      (for-each
        (lambda ((r :- gen-req))
          (let ((dl r.deadline-ms))
            (cond
             ((req-cancelled-now? r) (finish-req! s r 'cancelled))
             ((and dl (>= now-ms-val dl)) (finish-req! s r 'timeout))
             (else
              (let ((inv (req-consume-fact-invalidation! r)) (oom? #f))
                (when (and inv r.contract)
                  (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
                  (if (and r.ckpt-saved?
                           (fx< r.repairs-used (plan-contract-max-repairs r.contract)))
                    (unless (trigger-plan-rollback! s r inv) (set! oom? #t))
                    (begin (fact-store-unbind-req! s.facts r.id)
                           (apply-repair-constraints! s r inv))))
                (if oom?
                  (finish-req! s r 'oom)
                  (begin
                    (set! n-act (fx+ n-act 1))
                    (when r.fanout (set! has-fanout? #t))
                    (when (fx< r.prefill-pos r.plen) (set! has-need-pf? #t))
                    (when (req-single-flight-waiting? r) (set! has-sf-wait? #t))
                    (set! survivors (cons r survivors)))))))))
        active)
      (values (reverse survivors) n-act has-fanout? has-need-pf? has-sf-wait?))))

;;; Zero-alloc steady-state plain-decode GPU wave executor (overlaps ingress drain
;;; and Lane-B Tier-3 NVMe prefix hydrate prefetch inside the active GPU shadow window).
;;; Returns `(values next-active dc-ms)`.
(def (scheduler-exec-plain-decode-wave! (st : server-state) ds-pipe
                                        (active : :list) (wlen : :fixnum) (eos : :fixnum))
  (using (s st :- server-state)
    (c-kont-batch-reset s.bctx)
    (let push-lp ((xs active :- :list))
      (when (pair? xs)
        (using (r (car xs) :- gen-req)
          (c-kont-batch-push-unmasked s.bctx r.seq (fx+ r.plen r.decode-step -1) r.last-tok))
        (push-lp (cdr xs))))
    (dual-slot-live-begin! ds-pipe 1)
    (dual-slot-live-exec! ds-pipe 1 #f)
    (with-catch
      (lambda (e) (dual-slot-live-abort! ds-pipe 1) (raise e))
      (lambda ()
        (let* ((t-sub (now-s))
               (ticket (c-kont-engine-batch-submit-async
                         s.engine s.bctx s.deterministic-gemm 1)))
          (when ticket
            (when (server-ingress-pending? s)
              (scheduler-fastpath-record-shadow-drain! (drain-server-ingress! s)))
            (when (pair? s.pending-reqs)
              (kv-disk-prefetch-pending-reqs! s kv-scope-composite-scope-key)))
          (let* ((ran (if ticket (await-engine-ticket-coop! s ticket s.bctx) 0))
                 (dc-ms (* (- (now-s) t-sub) 1000.0))
                 (next-act active))
            (dual-slot-live-retire! ds-pipe 1)
            (live-pareto-kdt-observe-wave! wlen (inexact->exact (round (* dc-ms 1000.0))))
            (if (not (fx= ran wlen))
              (for-each
                (lambda ((r :- gen-req))
                  (set! next-act (remove-eq r next-act))
                  (finish-req! s r 'oom))
                active)
              (let ((streamed? #f))
                (record-plain-wave-feedback! wlen dc-ms #t)
                (dynamic-wind void
                  (lambda ()
                    (let apply-lp ((idx 0 :- :fixnum) (xs active :- :list))
                      (when (pair? xs)
                        (let ((r (car xs))
                              (nt (c-kont-batch-result-token s.bctx idx)))
                          (using (rr r :- gen-req)
                            (when (and rr.stream? (not rr.contract))
                              (set! streamed? #t)))
                          (set! next-act
                                (scheduler-apply-decode-result!
                                  s r idx nt #f dc-ms #f eos next-act batch-emit?: #t)))
                        (apply-lp (fx+ idx 1) (cdr xs)))))
                  (lambda ()
                    (when streamed? (smp-post-egress-flush-signal! s))))))
            (scheduler-fastpath-record-plain-fast!)
            (values next-act dc-ms)))))))
