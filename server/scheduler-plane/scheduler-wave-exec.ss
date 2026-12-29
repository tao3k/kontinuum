;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/scheduler-wave-exec
;;; Feature:   Bounds-checked decode wave staging, parallel Gambit-Multicore
;;;            Byte-DFA bitset pre-staging, unified Epistemic Pareto `[800, 1500] us`
;;;            120Hz VSync pre-wave admission, async/sliced GPU dispatch,
;;;            parallel fan-out stochastic sampling, and deterministic wave
;;;            retirement.
;;;
;;; Strictly ZERO `Any` / `:t` types and ZERO custom fan-out lock abstractions.

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export scheduler-stage-decode-wave!
        scheduler-retire-decode-wave!)

;; Pre-stage 152k-vocab DFA + ban-bitset intersections concurrently across
;; Gambit-Multicore P-cores when batch cardinality meets the silicon cutoff.
(def (%prestage-fanout-step-bitsets! (s : server-state)
                                  (cand-vec : :vector)
                                  (n-cands : :fixnum)
                                  (vocab-size : :fixnum)
                                  (fanout-bs-vec : :vector)
                                  (fanout-pop-vec : :s32vector)
                                  (fanout-eligible : :vector))
  => :void
  (let ((jobs (make-vector n-cands #f))
        (any-constrained? #f)
        (any-cold-dfa? #f))
    (let plp ((i 0 :- :fixnum))
      (when (fx< i n-cands)
        (using (r (vector-ref cand-vec i) :- gen-req)
          (when (and (not r.in-thinking?)
                     (null? r.repair-rules)
                     (or (and r.dfa (fx>= r.dfa-state 0)) r.bitset))
            (when (and r.dfa (fx>= r.dfa-state 0)
                       (fx< (byte-dfa-cached-masks r.dfa)
                            (byte-dfa-num-states r.dfa)))
              (set! any-cold-dfa? #t))
            (let ((sbs (if (and r.dfa (fx>= r.dfa-state 0) r.bitset)
                         (or r.step-bitset
                             (let ((created (emmu-bitset-create vocab-size)))
                               (set! r.step-bitset created)
                               created))
                         #f)))
              (vector-set! jobs i (vector r.dfa r.dfa-state r.bitset sbs))
              (vector-set! fanout-eligible i #t)
              (set! any-constrained? #t))))
        (plp (fx+ i 1))))
    (when any-constrained?
      (if any-cold-dfa?
        (when (actor-exec-parallel-balanced!
                'cold-dfa n-cands
                (lambda (_tid _sbuf lo hi)
                  (let lp ((idx lo))
                    (when (fx< idx hi)
                      (let ((job (vector-ref jobs idx)))
                        (if (not job)
                          (begin (vector-set! fanout-bs-vec idx #f)
                                 (s32vector-set! fanout-pop-vec idx -1))
                          (let* ((dfa (vector-ref job 0))
                                 (ds  (:- (vector-ref job 1) :fixnum))
                                 (bbs (vector-ref job 2))
                                 (sbs (vector-ref job 3))
                                 (dbs (if (and dfa (fx>= ds 0))
                                        (emmu-dfa-get-state-mask dfa s.tok vocab-size ds)
                                        #f))
                                 (ebs (cond ((and dbs bbs sbs)
                                             (emmu-bitset-intersect! sbs dbs bbs)
                                             sbs)
                                            (dbs dbs)
                                            (else bbs))))
                            (vector-set! fanout-bs-vec idx ebs)
                            (s32vector-set! fanout-pop-vec idx
                                            (if ebs (emmu-bitset-has-any? ebs) -1)))))
                      (lp (fx+ idx 1)))))
                1 (actor-exec-cutoff 'cold-dfa) (actor-exec-pool-workers))
          (scheduler-steady-lane-record-cold-dfa-ws!))
        (fanout-stage-step-bitsets!
          jobs fanout-bs-vec fanout-pop-vec vocab-size s.tok
          (actor-exec-cutoff 'warm-dfa)
          (actor-exec-pool-workers)))))
  (void))

;; Stage and submit a decode wave on `s.bctx` (Slot 1 when overlapped with
;; prefill), validating prompt/position/token bounds before any vector read
;; or GPU batch push and enforcing Epistemic Pareto `[800, 1500] us` VSync
;; admission with real `last-wave-slice-us` jitter feedback.
;; Returns `(values next-active ordered-wave wlen dec-retire-thunk dec-async-overlap? dec-submit-s dec-slot-active? dec-slot-exec?)`.
(def (scheduler-stage-decode-wave! (st : server-state)
                                   ds-pipe
                                   (cands : :list)
                                   (active : :list)
                                   (pf-active? : :boolean)
                                   (dec-slot-active? : :boolean)
                                   (n-layers : :fixnum)
                                   (vocab-size : :fixnum)
                                   (loop-passes : :fixnum))
  (using (s st :- server-state)
    (if (not (pair? cands))
      (values active '() 0 #f #f 0.0 dec-slot-active? #f)
      (begin
        (c-kont-batch-reset s.bctx)
        (let* ((cand-vec (list->vector cands))
               (n-cands (vector-length cand-vec))
               (use-fanout-bs? (fx>= n-cands (actor-exec-cutoff 'cold-dfa)))
               (fanout-bs-vec (and use-fanout-bs? (make-vector n-cands #f)))
               (fanout-pop-vec (and use-fanout-bs? (make-s32vector n-cands -1)))
               (fanout-eligible (and use-fanout-bs? (make-vector n-cands #f)))
               (cur-active active)
               (wave '()))
          (when use-fanout-bs?
            (%prestage-fanout-step-bitsets!
              s cand-vec n-cands vocab-size
              (:- fanout-bs-vec :vector)
              (:- fanout-pop-vec :s32vector)
              (:- fanout-eligible :vector)))
          (let slp ((i 0 :- :fixnum))
            (when (fx< i n-cands)
              (using (r (vector-ref cand-vec i) :- gen-req)
                (let* ((plen r.plen)
                       (pvec-len (vector-length r.pvec))
                       (first-step? (fx< r.prefill-pos plen))
                       (pos (if first-step?
                              (fx- plen 1)
                              (fx+ plen r.decode-step -1)))
                       (in-tok (if first-step?
                                 (if (and (fx> plen 0) (fx<= plen pvec-len))
                                   (vector-ref r.pvec (fx- plen 1))
                                   -1)
                                 r.last-tok))
                       (bounds-ok?
                        (and r.seq
                             (scheduler-decode-step-bounds-valid?
                               plen pvec-len pos s.max-seq-len in-tok vocab-size)))
                       (from-fanout? (and use-fanout-bs? (vector-ref (:- fanout-eligible :vector) i)))
                       (bs (if bounds-ok?
                             (if from-fanout?
                               (vector-ref (:- fanout-bs-vec :vector) i)
                               (effective-step-bitset! s r))
                             #f))
                       (bs-pop (cond
                                 ((not bounds-ok?) -1)
                                 (from-fanout? (s32vector-ref (:- fanout-pop-vec :s32vector) i))
                                 (bs (emmu-bitset-has-any? bs))
                                 (else -1))))
                  (cond
                   ((not bounds-ok?)
                    (scheduler-record-bounds-rejection!)
                    (set! cur-active (remove-eq r cur-active))
                    (finish-req! s r 'length))
                   ((and bs (fx= bs-pop 0))
                    (when r.contract
                      (discard-sse-buf! s r)
                      (set! r.accepted? #f))
                    (set! cur-active (remove-eq r cur-active))
                    (finish-req! s r 'constraint_unsat))
                   (else
                    (when (and first-step? r.contract (not r.ckpt-saved?))
                      (save-clause-checkpoint! s r (fx- plen 1) in-tok (length cur-active)))
                    (if bs
                      (c-kont-batch-push s.bctx r.seq pos in-tok bs)
                      (c-kont-batch-push-unmasked s.bctx r.seq pos in-tok))
                    (set! wave (cons (vector r first-step? bs) wave))))))
              (slp (fx+ i 1))))
          (let* ((ow (reverse wave))
                 (wl (length ow)))
            (if (fx<= wl 0)
              (values cur-active '() 0 #f #f 0.0 dec-slot-active? #f)
              (let* ((need-dense?
                      (let lp ((ws ow :- :list))
                        => :boolean
                        (cond
                         ((null? ws) #f)
                         ((using (rr (vector-ref (car ws) 0) :- gen-req)
                            (or (req-needs-host-sampler? rr) rr.verify-logits?))
                          #t)
                         (else (lp (cdr ws))))))
                     (vs-admitted?
                      (let-values (((ok? _gr _yld _na)
                                    (scheduler-vsync-admit-wave! wl need-dense? pf-active? #f)))
                        ok?)))
                (if (not vs-admitted?)
                  (begin
                    ;; Honor 120Hz VSync frame quantum exhaustion cleanly
                    ;; outside any lock instead of overrunning the frame budget.
                    (.call (default-wave-residency-arbiter) record-vsync-deferral!)
                    (host-thread-yield!)
                    (values cur-active '() 0 #f #f 0.0 dec-slot-active? #f))
                  (let* ((sub-s (now-s))
                         (slot-act? (if dec-slot-active?
                                      #t
                                      (begin (dual-slot-begin! ds-pipe 1) #t)))
                         (_exec (dual-slot-exec! ds-pipe 1 pf-active?))
                         (want-l (if need-dense? 3 1))
                         (slice-cuts (and (not pf-active?)
                                          (or (fx> loop-passes 1)
                                              (fx> (memory-governor-rolling-cold-layers) 0))
                                          (active-layer-slice-cuts s.model s.engine))))
                    (if (and (list? slice-cuts) (pair? slice-cuts))
                      (let ((sran (execute-sliced-wave!
                                    s.engine s.bctx n-layers
                                    slice-cuts s.deterministic-gemm want-l 'decode)))
                        (values cur-active ow wl
                                (lambda () (if (fx>= sran 0) sran 0))
                                #f sub-s slot-act? #t))
                      (let ((ticket (c-kont-engine-batch-submit-async
                                      s.engine s.bctx s.deterministic-gemm want-l)))
                        (values cur-active ow wl
                                (if ticket
                                  (lambda () (await-engine-ticket-coop! s ticket s.bctx))
                                  (lambda () 0))
                                (and ticket #t) sub-s slot-act? #t)))))))))))))

;; Retire a staged decode wave, overlapping lock-free ingress drain and Tier-3
;; NVMe prefix prefetch behind the GPU-busy shadow window, then running parallel
;; Gambit-Multicore batch sampling and applying token/clause updates.
;; Returns `(values next-active dc-ms)`.
(def (scheduler-retire-decode-wave! (st : server-state)
                                    ds-pipe
                                    (ordered-wave : :list)
                                    (wlen : :fixnum)
                                    dec-retire-thunk
                                    (dec-async-overlap? : :boolean)
                                    (pf-active? : :boolean)
                                    (dec-submit-s : :flonum)
                                    (dec-slot-active? : :boolean)
                                    (eos : :fixnum)
                                    (active : :list))
  (using (s st :- server-state)
    (when dec-async-overlap?
      (when (server-ingress-pending? s)
        (scheduler-steady-lane-record-shadow-drain! (drain-server-ingress! s)))
      (when (pair? s.pending-reqs)
        (kv-disk-prefetch-pending-reqs! s kv-scope-composite-scope-key)))
    (if (not dec-retire-thunk)
      (values active 0.0)
      (let* ((t-dc0 (if pf-active? (now-s) dec-submit-s))
             (ran   (:- (dec-retire-thunk) :fixnum))
             (dc-ms (* (- (now-s) t-dc0) 1000.0))
             (cur-active active))
        (when dec-slot-active?
          (dual-slot-retire! ds-pipe 1))
        (pareto-kdt-observe-wave! wlen (inexact->exact (round (* dc-ms 1000.0))))
        (if (not (fx= ran wlen))
          (for-each
            (lambda (wv)
              (let ((r (vector-ref wv 0)))
                (set! cur-active (remove-eq r cur-active))
                (finish-req! s r 'oom)))
            ordered-wave)
          (begin
            (record-plain-wave-feedback! wlen dc-ms (not pf-active?))
            (let* ((n-host-workers
                    (let cnt-lp ((ws ordered-wave :- :list) (c 0 :- :fixnum))
                      => :fixnum
                      (if (null? ws)
                        c
                        (using (rr (vector-ref (car ws) 0) :- gen-req)
                          (cnt-lp (cdr ws) (if (req-needs-host-sampler? rr) (fx+ c 1) c))))))
                   (use-fanout-sample? (fx>= n-host-workers 2))
                   (fanout-row-slot (if use-fanout-sample? (make-s32vector wlen -1) '#s32()))
                   (fanout-toks     (if use-fanout-sample? (make-s32vector n-host-workers -1) '#s32()))
                   (fanout-clps     (if use-fanout-sample? (make-f64vector n-host-workers 0.0) '#f64()))
                   (fanout-tcnts    (if use-fanout-sample? (make-s32vector n-host-workers 0) '#s32()))
                   (fanout-tids     (if use-fanout-sample? (make-s32vector (fx* n-host-workers 20) 0) '#s32()))
                   (fanout-tlps     (if use-fanout-sample? (make-f64vector (fx* n-host-workers 20) 0.0) '#f64())))
              (when use-fanout-sample?
                (let ((s-jobs (make-vector n-host-workers #f)))
                  (let fill ((idx 0 :- :fixnum) (slot 0 :- :fixnum) (ws ordered-wave :- :list))
                    (when (pair? ws)
                      (let ((wv (car ws)))
                        (using (rr (vector-ref wv 0) :- gen-req)
                          (if (req-needs-host-sampler? rr)
                            (using (p rr.sampling :- sampling-params)
                              (s32vector-set! fanout-row-slot idx slot)
                              (vector-set! s-jobs slot
                                (vector idx (vector-ref wv 2) rr.gen-ids
                                        (sampling-params-needs-history? p)
                                        p.temperature p.top-p p.min-p p.top-k
                                        p.repetition-penalty p.presence-penalty p.frequency-penalty
                                        p.seed rr.decode-step
                                        (if p.logprobs? p.top-logprobs -1)
                                        p.bias-ids p.bias-vals p.bias-len))
                              (fill (fx+ idx 1) (fx+ slot 1) (cdr ws)))
                            (fill (fx+ idx 1) slot (cdr ws)))))))
                  (fanout-sample-batch!
                    s.engine s-jobs fanout-toks fanout-clps fanout-tcnts fanout-tids fanout-tlps
                    (actor-exec-cutoff 'sample) (actor-exec-pool-workers))))
              (let ((streamed? #f))
                (with-unwind-protect
                  (lambda ()
                    (let res-loop ((idx 0 :- :fixnum) (ws ordered-wave :- :list))
                      (when (pair? ws)
                        (let ((wv (car ws)))
                          (using (r (vector-ref wv 0) :- gen-req)
                            (let* ((first-step? (vector-ref wv 1))
                                   (step-bs (vector-ref wv 2))
                                   (pslot (if use-fanout-sample? (s32vector-ref fanout-row-slot idx) -1)))
                              (let-values (((nt lp-entry)
                                            (cond
                                              ((fx>= pslot 0)
                                               (let ((ptok (s32vector-ref fanout-toks pslot)))
                                                 (using (p r.sampling :- sampling-params)
                                                   (if (or (fx< ptok 0) (not p.logprobs?))
                                                     (values ptok #f)
                                                     (values ptok
                                                             (build-logprob-entry-from-arrays
                                                               s.tok ptok
                                                               (f64vector-ref fanout-clps pslot)
                                                               (s32vector-ref fanout-tcnts pslot)
                                                               fanout-tids fanout-tlps (fx* pslot 20)))))))
                                              ((req-needs-host-sampler? r)
                                               (sample-engine-batch-row!
                                                 s.engine s.tok idx step-bs r.gen-ids r.sampling r.decode-step))
                                              (else
                                               (values (c-kont-batch-result-token s.bctx idx) #f)))))
                                (when (and r.stream? (not r.contract)) (set! streamed? #t))
                                (set! cur-active
                                      (scheduler-apply-decode-result!
                                        s r idx nt lp-entry dc-ms first-step? eos cur-active
                                        batch-emit?: #t
                                        greedy-ent-mbits: (c-kont-batch-result-entropy-mbits s.bctx idx)))))))
                        (res-loop (fx+ idx 1) (cdr ws)))))
                  (lambda ()
                    (when streamed? (fanout-post-egress-flush-signal! s))))))))
        (values cur-active dc-ms)))))
