;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
;;; Feature:   Scheduler admission ordering, bounded idle coalescing, pressure
;;;            preemption, decode step bounds firewall, unified 120Hz VSync
;;;            micro-quantum wave admission across plain and general decode
;;;            lanes, and post-decode token/clause application helpers.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/server/wire/http-json
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects decode-token-list gen-ids-hit-stop-tail?)
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/server/wire/metrics-hooks
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor
        :tao3k/kontinuum/compiler/ascent-scheduler/admission
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export compute-idle-coalesce-target
        compute-idle-coalesce-wait-s
        scheduler-decode-step-bounds-valid?
        scheduler-estimate-wave-slice-us
        scheduler-vsync-admit-wave!
        scheduler-record-bounds-rejection!
        scheduler-wave-vsync-metrics
        scheduler-governor-and-preemption-tick!
        scheduler-order-pending-requests
        scheduler-sweep-dropped-active!
        scheduler-exec-plain-decode-wave!
        scheduler-apply-decode-result!)

;; Lock-free VSync micro-quantum and decode bounds telemetry shared by both
;; the plain-decode fast lane and the general continuous-batching lane.
(def %sched-last-wave-slice-us  (make-atomic-fxbox 0))
(def %sched-plain-vsync-admits  (make-atomic-fxbox 0))
(def %sched-general-vsync-admits (make-atomic-fxbox 0))
(def %sched-vsync-deferrals     (make-atomic-fxbox 0))
(def %sched-bounds-rejections   (make-atomic-fxbox 0))

;; Strict bounds guard validated before any prompt vector read or GPU batch push.
(def (scheduler-decode-step-bounds-valid? (plen : :fixnum)
                                          (pvec-len : :fixnum)
                                          (pos : :fixnum)
                                          (max-seq-len : :fixnum)
                                          (in-tok : :fixnum)
                                          (vocab-size : :fixnum))
  => :boolean
  (and (fx> plen 0)
       (fx<= plen pvec-len)
       (fx>= pos 0)
       (fx< pos max-seq-len)
       (fx>= in-tok 0)
       (fx< in-tok vocab-size)))

;; Pure Epistemic Pareto wave slice estimator clamped into `[800, 1500] us`.
(def (scheduler-estimate-wave-slice-us (wlen : :fixnum)
                                       (need-dense? : :boolean)
                                       (overlapped-pf? : :boolean))
  => :fixnum
  (let* ((safe-w (fxmax 0 wlen))
         (raw    (fx+ 650
                      (fx* safe-w 45)
                      (if need-dense? 220 0)
                      (if overlapped-pf? 150 0))))
    (clamp-vsync-slice-us raw)))

;; Unified 120Hz VSync pre-wave micro-quantum admission across both plain and
;; general decode lanes. Feeds real `last-wave-slice-us` for >15% jitter yield
;; strictly outside any lock. Returns `(values admitted? granted-us yielded? no-alloc?)`.
(def (scheduler-vsync-admit-wave! (wlen : :fixnum)
                                  (need-dense? : :boolean)
                                  (overlapped-pf? : :boolean)
                                  (plain-direct-lane? : :boolean)
                                  (guard : vsync-pre-wave-guard := (default-vsync-pre-wave-guard)))
  (let* ((est-us  (scheduler-estimate-wave-slice-us wlen need-dense? overlapped-pf?))
         (last-us (atomic-fxbox-ref %sched-last-wave-slice-us (memory-order acquire))))
    (let-values (((ok? granted-us yielded? no-alloc?)
                  (vsync-pre-wave-admit! guard est-us last-us #t)))
      (if ok?
        (begin
          (atomic-fxbox-swap! %sched-last-wave-slice-us granted-us (memory-order acquire-release))
          (atomic-fxbox-fetch-add!
            (if plain-direct-lane? %sched-plain-vsync-admits %sched-general-vsync-admits)
            1 (memory-order relaxed)))
        (atomic-fxbox-fetch-add! %sched-vsync-deferrals 1 (memory-order relaxed)))
      (values ok? granted-us yielded? no-alloc?))))

(def (scheduler-record-bounds-rejection!) => :void
  (atomic-fxbox-fetch-add! %sched-bounds-rejections 1 (memory-order relaxed))
  (void))

(def (scheduler-wave-vsync-metrics) => :list
  (list (cons 'last-wave-slice-us (atomic-fxbox-ref %sched-last-wave-slice-us (memory-order acquire)))
        (cons 'plain-vsync-admits (atomic-fxbox-ref %sched-plain-vsync-admits (memory-order acquire)))
        (cons 'general-vsync-admits (atomic-fxbox-ref %sched-general-vsync-admits (memory-order acquire)))
        (cons 'vsync-deferrals (atomic-fxbox-ref %sched-vsync-deferrals (memory-order acquire)))
        (cons 'bounds-rejections (atomic-fxbox-ref %sched-bounds-rejections (memory-order acquire)))))

;;; Hardware-adaptive micro-coalescing target:
;;; delegates to `wave-arbiter-coalesce-target` so warn/critical
;;; pressure or an open residency circuit breaker collapses idle wait to `1..2`.
(def (compute-idle-coalesce-target (budget-mb : :fixnum) (max-batch : :fixnum)
                                   (pressure-code-opt #f)
                                   (breaker-open-opt #f))
  => :fixnum
  (let ((plvl (if (fixnum? pressure-code-opt)
                (:- pressure-code-opt :fixnum)
                (memory-governor-pressure-code)))
        (bopen? (if (boolean? breaker-open-opt)
                  breaker-open-opt
                  (not (memory-governor-admit-allowed?)))))
    (wave-arbiter-coalesce-target budget-mb max-batch plvl bopen?)))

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

(def %last-tuner-tick-ms-b   (make-atomic-fxbox 0))
(def %last-tuner-active-n-b  (make-atomic-fxbox -1))

(def (scheduler-governor-and-preemption-tick! (st : server-state) (active : :list)
                                              (now-opt : :integer := -1))
  => :list
  (using (s st :- server-state)
    (let ((now (if (>= now-opt 0) now-opt (now-ms))))
      (when (or (fx> (memory-governor-budget-mb) 0)
                (memory-governor-floor-governor))
        ;; Preserve the tiny (~512 KiB) CPU Lineage bigram pool across
        ;; Tier-2 hard memory reclaims so warm requests retain 0-ms Lineage drafting.
        (memory-governor-tick! s active now
          (lambda (st0 force?) (sweep-expired-sessions! st0 force? #f))))
      ;; Throttle online POO tuner patch derivation to 200 ms cadence during steady
      ;; `normal/soft` (`plvl < 2`) decode with unchanged active count; immediate on `hard >= 2`.
      ;; SRFI-230 atomic read/update eliminates Actor-Fanout data race on globals.
      (let* ((plvl (memory-governor-pressure-code))
             (n-act (length active))
             (prev-n  (atomic-fxbox-ref %last-tuner-active-n-b (memory-order acquire)))
             (prev-ms (atomic-fxbox-ref %last-tuner-tick-ms-b (memory-order acquire))))
        (if (or (fx>= plvl 2)
                (not (fx= n-act prev-n))
                (>= (- now prev-ms) 200))
          (begin
            (atomic-fxbox-swap! %last-tuner-tick-ms-b (if (fixnum? now) now 0) (memory-order acquire-release))
            (atomic-fxbox-swap! %last-tuner-active-n-b n-act (memory-order acquire-release))
            (online-profile-tuner-tick! s active now (has-active-vm-programs? s)))
          (scheduler-steady-lane-record-tuner-skip!))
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
                                     batch-emit?: (batch-emit? : :boolean := #f)
                                     greedy-ent-mbits: (greedy-ent-mbits : :fixnum := -1))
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
        (req-thinking-channel-on-token! s r nt lp-entry greedy-ent-mbits)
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
              ;; Actor-Fanout Zero-Bubble offload: decode & dispatch on worker core!
              (if batch-emit?
                (fanout-post-emit-token-nosig! s r nt)
                (fanout-post-emit-token! s r nt))))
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
;;; Enforces `scheduler-decode-step-bounds-valid?` on every active request
;;; before pushing into C11/Metal `s.bctx` (zero OOB pos/token corruption).
;;; Honors `scheduler-vsync-admit-wave!` `admitted?` return value; when
;;; 120Hz VSync frame quantum is exhausted, yields cooperatively without GPU overrun.
;;; Returns `(values next-active dc-ms)`.
(def (scheduler-exec-plain-decode-wave! (st : server-state) ds-pipe
                                        (active : :list) (wlen : :fixnum) (eos : :fixnum))
  (using (s st :- server-state)
    (let ((vocab-size (c-kont-model-vocab-size s.model))
          (valid-rev '())
          (valid-n 0))
      (c-kont-batch-reset s.bctx)
      (let push-lp ((xs active :- :list))
        (when (pair? xs)
          (let ((req (car xs)))
            (using (r req :- gen-req)
              (let ((pos (fx+ r.plen r.decode-step -1)))
                (if (and r.seq
                         (scheduler-decode-step-bounds-valid?
                           r.plen (vector-length r.pvec) pos s.max-seq-len r.last-tok vocab-size))
                  (begin
                    (c-kont-batch-push-unmasked s.bctx r.seq pos r.last-tok)
                    (set! valid-rev (cons req valid-rev))
                    (set! valid-n (fx+ valid-n 1)))
                  (begin
                    (scheduler-record-bounds-rejection!)
                    (.call (default-wave-residency-arbiter) record-oob-plain-reject!)
                    (finish-req! s r 'length))))))
          (push-lp (cdr xs))))
      (let ((valid-active (reverse valid-rev)))
        (if (fx<= valid-n 0)
          (values '() 0.0)
          (let-values (((vs-ok? _gr _yld _na) (scheduler-vsync-admit-wave! valid-n #f #f #t)))
            (if (not vs-ok?)
              (begin
                (.call (default-wave-residency-arbiter) record-vsync-deferral!)
                (host-thread-yield!)
                (values valid-active 0.0))
              (begin
                (dual-slot-begin! ds-pipe 1)
                (dual-slot-exec! ds-pipe 1 #f)
                (with-catch
                  (lambda (e) (dual-slot-abort! ds-pipe 1) (raise e))
                  (lambda ()
                    (let* ((t-sub (now-s))
                           (ticket (c-kont-engine-batch-submit-async
                                     s.engine s.bctx s.deterministic-gemm 1)))
                      (when ticket
                        (when (server-ingress-pending? s)
                          (scheduler-steady-lane-record-shadow-drain! (drain-server-ingress! s)))
                        (when (pair? s.pending-reqs)
                          (kv-disk-prefetch-pending-reqs! s kv-scope-composite-scope-key)))
                      (let* ((ran (if ticket (await-engine-ticket-coop! s ticket s.bctx) 0))
                             (dc-ms (* (- (now-s) t-sub) 1000.0))
                             (next-act valid-active))
                        (dual-slot-retire! ds-pipe 1)
                        (pareto-kdt-observe-wave! valid-n (inexact->exact (round (* dc-ms 1000.0))))
                        (if (not (fx= ran valid-n))
                          (for-each
                            (lambda ((r :- gen-req))
                              (set! next-act (remove-eq r next-act))
                              (finish-req! s r 'oom))
                            valid-active)
                          (let ((streamed? #f))
                            (record-plain-wave-feedback! valid-n dc-ms #t)
                            (dynamic-wind void
                              (lambda ()
                                (let apply-lp ((idx 0 :- :fixnum) (xs valid-active :- :list))
                                  (when (pair? xs)
                                    (let ((r (car xs))
                                          (nt (c-kont-batch-result-token s.bctx idx))
                                          (ge (c-kont-batch-result-entropy-mbits s.bctx idx)))
                                      (using (rr r :- gen-req)
                                        (when (and rr.stream? (not rr.contract))
                                          (set! streamed? #t)))
                                      (set! next-act
                                            (scheduler-apply-decode-result!
                                              s r idx nt #f dc-ms #f eos next-act
                                              batch-emit?: #t greedy-ent-mbits: ge)))
                                    (apply-lp (fx+ idx 1) (cdr xs)))))
                              (lambda ()
                                (when streamed? (fanout-post-egress-flush-signal! s))))))
                        (scheduler-steady-lane-record-plain-fast!)
                        (values next-act dc-ms)))))))))))))
