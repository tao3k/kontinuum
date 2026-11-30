;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP OpenAI HTTP/1.1 + SSE + C4 Graph-KV Inference Server
;;; (ADR-0005..0008): continuous batching, 0-ULP chunked prefill, hierarchical
;;; C4 Prefix-Tree COW sharing, Graph-Guided 0-ULP speculative COW verify,
;;; P4 Vyukov SMP post-step pipeline, and SRFI-226 verified plan rollback.

(import :std/control
        :std/sync/atomic
        :std/net/http/server
        :std/net/url
        :std/time/timeout
        :kontinuum-substrate/ffi
        :kontinuum-serve/http-json
        :kontinuum-serve/fact-store
        :kontinuum-serve/plan-repair
        :kontinuum-serve/graph-kv-serve
        :kontinuum-serve/serve-types
        :kontinuum-serve/kv-tiering
        :kontinuum-serve/spec-pipeline
        :kontinuum-serve/mode-selector
        :kontinuum-serve/spec-batch
        :kontinuum-serve/prefill-coalescer
        :kontinuum-serve/dfa-tools
        :kontinuum-serve/online-cut-policy
        :kontinuum-serve/metrics-routes
        :tao3k/kontinuum/kernel/tile-schedule/online-solver
        :tao3k/kontinuum/compiler/contract-decoder/tool-call-compiler
        :tao3k/kontinuum/runtime/evidence/store
        :tao3k/kontinuum/runtime/evolution/engine)
(export main)

(def %eff-serve-rollback (make-effect 'kont-serve-rollback))

(def (finish-req! (st : server-state) (req : gen-req) (reason : :symbol))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (fact-store-unbind-req! s.facts r.id)
    (cleanup-req-mode-state! r.id)
    (release-single-flight-req! r)
    (when r.in-repair?
      (set! r.recompute-ms (+ r.recompute-ms (* (- (now-s) r.repair-t0) 1000.0)))
      (set! r.in-repair? #f))
    (when (and r.contract (fx> r.repairs-used 0))
      (set! r.cow-copy-delta
            (max 0 (- (c-kont-arena-cow-copy-blocks s.arena) r.cow-copy-base))))
    (when (and r.stream? r.contract (pair? r.sse-buf))
      (if (and r.accepted? (not (memq reason '(cancelled timeout oom))))
        (flush-sse-buf! r)
        (discard-sse-buf! s r)))
    (let* ((ordered (reverse r.gen-ids))
           (n-gen (length ordered))
           (text (if r.stream? "" (decode-token-list s.tok ordered)))
           (dfa-meta (req-dfa-meta-alist r))
           (t-rel0 (now-s)))
      (let ((receipt-obj
             (and r.contract
                  (let* ((used-rb? (fx> r.repairs-used 0))
                         (rep-step (if used-rb? r.rb-ckpt-step r.ckpt-step))
                         (prefix-ids (reverse (if used-rb? r.rb-ckpt-gen-ids r.ckpt-gen-ids)))
                         (k (length prefix-ids))
                         (suffix-ids (let drop ((xs ordered :- :list) (i 0 :- :fixnum))
                                       => :list
                                       (if (or (null? xs) (fx>= i k)) xs (drop (cdr xs) (fx+ i 1)))))
                         (prefix-str (decode-token-list s.tok prefix-ids))
                         (suffix-str (decode-token-list s.tok suffix-ids)))
                    (reclaim-req-resources! r)
                    (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0)))
                    (build-repair-receipt-obj
                      `((accepted? . ,r.accepted?)
                        (repairs . ,r.repairs-used)
                        (ckpt-step . ,rep-step)
                        (prefix-preserved . ,prefix-str)
                        (repaired-suffix . ,suffix-str)
                        (violations . ,(reverse r.violations))
                        (plen . ,r.plen)
                        (n-gen . ,n-gen)
                        (recompute-toks . ,r.recompute-toks)
                        (cow-copy-blocks . ,r.cow-copy-delta)
                        (check-ms . ,r.check-ms)
                        (restore-ms . ,r.restore-ms)
                        (recompute-ms . ,r.recompute-ms)
                        (release-ms . ,r.release-ms)
                        (sse-transactional . ,r.stream?)
                        (sse-discarded-tokens . ,r.sse-discarded)
                        (fact-invalidations . ,r.fact-inv-count)
                        (external-writes-preserved . ,(fact-store-write-count s.facts))
                        (cut-policy . ,r.ckpt-cut-policy)))))))
        (unless r.contract
          (reclaim-req-resources! r))
        (publish-req-trajectory! r ordered reason)
        (cond
         ((eq? reason 'cancelled)
          (atomic-fxbox-fetch-add! s.reqs-cancelled 1 (memory-order relaxed)))
         ((eq? reason 'timeout)
          (atomic-fxbox-fetch-add! s.reqs-timed-out 1 (memory-order relaxed)))
         ((eq? reason 'oom)
          (atomic-fxbox-fetch-add! s.reqs-oom 1 (memory-order relaxed)))
         (else
          (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))))
        (atomic-fxbox-fetch-add! s.toks-generated n-gen (memory-order relaxed))
        (let* ((gpu-act (max 0.0 (- (c-kont-engine-gpu-active-ms-total s.engine) r.gpu-active-base)))
               (gpu-uni (max 0.0 (- (c-kont-engine-gpu-union-active-ms-total s.engine) r.gpu-union-base)))
               (gpu-gap (max 0.0 (- (c-kont-engine-gpu-gap-ms-total s.engine) r.gpu-gap-base)))
               (gpu-cmds (max 0 (- (c-kont-engine-gpu-cmd-count s.engine) r.gpu-cmds-base)))
               (peak-slabs (c-kont-arena-peak-live-blocks s.arena)))
          (smp-post-emit-done! s r
            (append
              dfa-meta
              `((req-id . ,r.id)
              (reason . ,reason)
              (text . ,text)
              (plen . ,r.plen)
              (n-gen . ,n-gen)
              (ttl-hit? . ,r.ttl-hit?)
              (ttl-cached . ,r.ttl-cached)
              (dram-restored? . ,r.dram-restored?)
              (dram-restore-ms . ,r.dram-restore-ms)
              (global-spine-hit? . ,r.global-spine-hit?)
              (producer-key . ,r.producer-key)
              (spec-w . ,r.speculative-w)
              (spec-branches . ,r.spec-branches)
              (adaptive-cutoff . ,r.adaptive-cutoff)
              (spec-drafted . ,r.spec-drafted)
              (spec-accepted . ,r.spec-accepted)
              (spec-rejects . ,r.spec-rejects)
              (spec-passes . ,r.spec-passes)
              (spec-tree-hits . ,r.spec-tree-hits)
              (spec-throttled . ,r.spec-throttled)
              (spec-propose-us . ,r.spec-propose-us)
              (spec-propose-calls . ,r.spec-propose-calls)
              (verify-logits? . ,r.verify-logits?)
              (logits-chain . ,r.logits-chain)
              (queue-wait-ms . ,r.queue-wait-ms)
              (prefill-ms . ,r.prefill-ms)
              (decode-ms . ,r.decode-ms)
              (pin-ms . ,r.pin-ms)
              (spec-verify-ms . ,r.spec-verify-ms)
              (gpu-active-ms . ,gpu-act)
              (gpu-union-ms . ,gpu-uni)
              (gpu-gap-ms . ,gpu-gap)
              (gpu-cmds . ,gpu-cmds)
              (cpu-sched-ms . ,r.cpu-sched-ms)
              (peak-slabs . ,peak-slabs)
              (receipt-obj . ,receipt-obj)))))))))

(def (maybe-pin-radix-ttl! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and (not r.disable-sharing?) r.session-id r.tool-ttl-ms (fx> r.tool-ttl-ms 0) r.seq)
      (let ((t-pin0 (now-s))
            (bid (c-kont-seq-block-at r.seq 0)))
        (when (fx>= bid 0)
          (let ((now (now-ms)))
            (c-kont-radix-insert s.radix r.phash bid now)
            (c-kont-radix-pin-ttl s.radix r.phash now r.tool-ttl-ms)
            (let ((old (hash-get s.session-seqs r.session-id)))
              (when old
                (release-pinned-entry! s old #t)))
            (let ((forked (c-kont-seq-fork r.seq)))
              (when forked
                (hash-put! s.session-seqs r.session-id
                           (make-hbm-pinned-session forked
                                                    r.pvec
                                                    r.phash
                                                    (+ now r.tool-ttl-ms)
                                                    r.producer-key
                                                    now
                                                    (c-kont-seq-block-count forked)))))
            (pin-global-spine! s r now)
            (atomic-fxbox-fetch-add! s.ttl-pins 1 (memory-order relaxed))))
        (set! r.pin-ms (+ r.pin-ms (* (- (now-s) t-pin0) 1000.0)))))))

(def (save-clause-checkpoint! (st : server-state) (req : gen-req)
                              (pos : :fixnum) (tok-id : :fixnum)
                              (active-count : :fixnum))
  => :void
  (using (r req :- gen-req)
    (let* ((plan (solve-clause-cut-policy! st req active-count))
           (pol (online-exec-plan-cut-policy plan)))
      (when r.ckpt-seq
        (c-kont-seq-release-all r.ckpt-seq)
        (set! r.ckpt-seq #f))
      (when (eq? pol 'keep)
        (set! r.ckpt-seq (and r.seq (c-kont-seq-fork r.seq))))
      (set! r.ckpt-saved? #t)
      (set! r.ckpt-cut-policy pol)
      (set! r.ckpt-step r.decode-step)
      (set! r.ckpt-pos pos)
      (set! r.ckpt-last-tok tok-id)
      (set! r.ckpt-gen-ids r.gen-ids)
      (set! r.ckpt-dfa-state r.dfa-state))))

(def (effective-step-bitset! (st : server-state) (req : gen-req))
  => (Maybe :foreign)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((base-bs
           (if (null? r.repair-rules)
             r.bitset
             (let* ((tail (decode-token-list s.tok (take-recent-ids r.gen-ids 16)))
                    (banned-digits (compute-contextual-banned-digits r.repair-rules tail)))
               (if (null? banned-digits)
                 r.bitset
                 (let ((sbs (or r.step-bitset
                                (let ((created (c-kont-bitset-create (c-kont-model-vocab-size s.model))))
                                  (set! r.step-bitset created)
                                  created))))
                   (apply-contextual-digit-mask! sbs r.bitset s.digit-table banned-digits)))))))
      (apply-dfa-to-step-bitset! s r base-bs))))

(def (apply-repair-constraints! (st : server-state) (req : gen-req) (violation : :list))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (bans (cdr (assq 'bans violation)))
           (ctx-rule (and r.contract (make-contextual-rule violation r.contract)))
           (t-bs0 (now-s)))
      (unless r.bitset
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (when r.bitset
        (apply-repair-bans! s.tok r.bitset bans))
      (when ctx-rule
        (set! r.repair-rules (cons ctx-rule r.repair-rules)))
      (set! r.check-ms (+ r.check-ms (* (- (now-s) t-bs0) 1000.0))))))

(def (validate-clause-full! (st : server-state) (req : gen-req) (txt : :string))
  => :pair
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((inv (req-consume-fact-invalidation! r)))
      (if inv
        (begin
          (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
          (cons #f inv))
        (let ((vres (validate-plan-text r.contract txt)))
          (if (not (car vres))
            vres
            (if (and r.contract (plan-contract-use-live-facts? r.contract))
              (let ((fres (fact-store-check-snapshot!
                            s.facts r.id (extract-quote-ids txt)
                            (plan-contract-max-budget r.contract))))
                (unless (car fres)
                  (set! r.fact-inv-count (fx+ r.fact-inv-count 1)))
                fres)
              vres)))))))

(def (trigger-plan-rollback! (st : server-state) (req : gen-req) (violation : :list))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((rule (cdr (assq 'rule violation)))
          (off (cdr (assq 'offending violation))))
      (when r.in-repair?
        (set! r.recompute-ms (+ r.recompute-ms (* (- (now-s) r.repair-t0) 1000.0))))
      (when (fx= r.repairs-used 0)
        (set! r.cow-copy-base (c-kont-arena-cow-copy-blocks s.arena)))
      ;; 0. Discard buffered tentative SSE tokens & clear tentative fact deps (never leak!)
      (discard-sse-buf! s r)
      (fact-store-unbind-req! s.facts r.id)
      (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order release))
      ;; 1. Compile/update static + contextual 151,936-vocab GPU repair bitset
      (apply-repair-constraints! s r violation)
      ;; 2. Release invalid suffix COW slabs
      (let ((t-rel0 (now-s)))
        (when r.seq
          (c-kont-seq-release-all r.seq)
          (set! r.seq #f))
        (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0))))
      ;; 3. Resume validated clause checkpoint via SRFI-226 handler:
      ;;    'keep -> O(1) COW fork restore; 'replay -> exact 0-ULP KV prefix rebuild.
      (let* ((t-rst0 (now-s))
             (had-ckpt-seq? (and r.ckpt-seq #t))
             (resumed
              (with-handler
                (((%eff-serve-rollback k payload)
                  (if payload
                    (resume-multishot k (c-kont-seq-fork payload))
                    (let ((ok? (replay-checkpoint-prefix! s r)))
                      (resume-multishot k (if ok? r.seq #f)))))
                 (return: (v) v))
                (perform %eff-serve-rollback r.ckpt-seq))))
        (set! r.restore-ms (+ r.restore-ms (* (- (now-s) t-rst0) 1000.0)))
        (if (not resumed)
          (begin
            (set! r.seq #f)
            #f)
          (begin
            (set! r.seq resumed)
            (set! r.decode-step r.ckpt-step)
            (set! r.last-tok r.ckpt-last-tok)
            (set! r.gen-ids r.ckpt-gen-ids)
            (set! r.dfa-state r.ckpt-dfa-state)
            (set! r.rb-ckpt-step r.ckpt-step)
            (set! r.rb-ckpt-gen-ids r.ckpt-gen-ids)
            (set! r.prefill-pos
                  (cond
                   ((fx> r.ckpt-step 0) r.plen)
                   (had-ckpt-seq? (fxmax 0 (fx- r.plen 1)))
                   (else 0)))
            (set! r.repairs-used (fx+ r.repairs-used 1))
            (set! r.violations
                  (cons `((rule . ,rule)
                          (offending . ,off)
                          (rollback-step . ,r.ckpt-step))
                        r.violations))
            (set! r.in-repair? #t)
            (set! r.repair-t0 (now-s))
            (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))
            #t))))))

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (eos (c-kont-tok-eos-id s.tok)))
      (let loop ()
        ;; 1. Admit pending requests (wait on condvar if completely idle)
        (mutex-lock! s.q-mutex)
        (when (and (null? active)
                   (null? s.pending-reqs)
                   (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0))
          (mutex-unlock! s.q-mutex s.q-cv)
          (mutex-lock! s.q-mutex))
        (let ((force-clear? (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)))
          (when force-clear?
            (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release))
            (when (null? active) (reset-prefill-coalescer-state!)))
          (sweep-expired-sessions! s force-clear?))
        (let ((now (now-ms))
              (still-pending '()))
          (for-each
            (lambda ((r :- gen-req))
              (let ((dl r.deadline-ms))
                (cond
                 ((req-cancelled-now? r)
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'cancelled))
                 ((and dl (>= now dl))
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'timeout))
                 ((fx>= r.plen s.max-seq-len)
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'oom))
                 ((fx< (length active) s.max-batch)
                  (let ((decision (admit-headroom-check! s r active now)))
                    (cond
                     ((eq? decision 'admit)
                      (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                      (admit-req-single-flight! s r)
                      (set! active (append active (list r))))
                     ((eq? decision 'oom)
                      (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                      (finish-req! s r 'oom))
                     (else
                      (set! still-pending (append still-pending (list r)))))))
                 (else
                  (set! still-pending (append still-pending (list r)))))))
            s.pending-reqs)
          (set! s.pending-reqs still-pending))
        (mutex-unlock! s.q-mutex)

        ;; 2. Sweep active requests for cancellation, timeout, or mid-flight fact invalidation BEFORE GPU dispatch
        (let ((now (now-ms))
              (survivors '()))
          (for-each
            (lambda ((r :- gen-req))
              (let ((dl r.deadline-ms))
                (cond
                 ((req-cancelled-now? r) (finish-req! s r 'cancelled))
                 ((and dl (>= now dl)) (finish-req! s r 'timeout))
                 (else
                  (let ((inv (req-consume-fact-invalidation! r))
                        (oom? #f))
                    (when (and inv r.contract)
                      (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
                      (if (and r.ckpt-saved?
                               (fx< r.repairs-used (plan-contract-max-repairs r.contract)))
                        (unless (trigger-plan-rollback! s r inv)
                          (set! oom? #t))
                        (begin
                          (fact-store-unbind-req! s.facts r.id)
                          (apply-repair-constraints! s r inv))))
                    (if oom?
                      (finish-req! s r 'oom)
                      (set! survivors (cons r survivors))))))))
            active)
          (set! active (reverse survivors)))
        ;; Promote waiting followers immediately if a leader was cancelled/timed-out above!
        (resolve-single-flight-waiters! s active)
        ;; Phase M1 GPU-quiescent pre-wave offload guard: spill cold cached KV to DRAM if
        ;; active requests need HBM headroom for the upcoming prefill/decode wave.
        (when (pair? active)
          (let ((wave-need (fx+ (fxquotient s.prefill-chunk (fxmax 1 s.tokens-per-block))
                                (length active) 4)))
            (when (fx< (fxmax 0 (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))) wave-need)
              (offload-cold-kv-for-headroom! s wave-need))))
        ;; Phase N2: drive disjoint-slab async DRAM->HBM prefetches so SMP copies overlap active GPU waves!
        (drive-async-prefetches! s active)
        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))

        ;; 3 & 4. Phase J/K Coalesced Multi-Request Prefill + Per-Slot Dual `buf_logits[2]` Overlap:
        ;; On dual-slot async backends (Metal/CUDA), Slot 0 (`compute_logits=2`) overlaps
        ;; directly with Decode Slot 1 (`compute_logits=1`) with zero `buf_logits` race
        ;; (Quint Spec #15 & Lean Thm 51). Single-slot synchronous CPU retires Slot 0 first.
        (let-values (((pf-entries pf-rows pf-fin-logits? pf-ticket act-pf)
                      (stage-coalesced-prefill-wave! s active finish-req!)))
          (set! active act-pf)
          (when (and pf-ticket pf-fin-logits?
                     (fx= (c-kont-engine-supports-async-pipeline s.engine) 0))
            (set! active
                  (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                  finish-req! maybe-pin-radix-ttl!))
            (resolve-single-flight-waiters! s active)
            (set! pf-entries '())
            (set! pf-ticket #f))

          (let ((ordered-wave '())
                (wlen 0)
                (dec-ticket #f)
                (dec-submit-s 0.0)
                (dec-submit-failed? #f))
            ;; Helper to stage and async-submit a decode wave on `s.bctx` (Slot 1 when overlapped).
            (let ((stage-decode!
                   (lambda ((cands :- :list))
                     (when (pair? cands)
                       (c-kont-batch-reset s.bctx)
                       (let ((wave '()))
                         (for-each
                           (lambda ((r :- gen-req))
                             (let* ((first-step? (fx< r.prefill-pos r.plen))
                                    (pos (if first-step?
                                           (fx- r.plen 1)
                                           (fx+ r.plen r.decode-step -1)))
                                    (in-tok (if first-step?
                                              (vector-ref r.pvec (fx- r.plen 1))
                                              r.last-tok))
                                    (bs (effective-step-bitset! s r)))
                               (if (or (fx>= pos s.max-seq-len) (not r.seq))
                                 (begin
                                   (set! active (remove-eq r active))
                                   (finish-req! s r 'length))
                                 (begin
                                   (if bs
                                     (c-kont-batch-push s.bctx r.seq pos in-tok bs)
                                     (c-kont-batch-push-unmasked s.bctx r.seq pos in-tok))
                                   (set! wave (cons (cons r first-step?) wave))))))
                           cands)
                         (let* ((ow (reverse wave))
                                (wl (length ow)))
                           (when (fx> wl 0)
                             (set! ordered-wave ow)
                             (set! wlen wl)
                             (set! dec-submit-s (now-s))
                             (let ((ticket (c-kont-engine-batch-submit-async s.engine s.bctx 1 1)))
                               (if ticket
                                 (set! dec-ticket ticket)
                                 (set! dec-submit-failed? #t))))))))))

              ;; Step 4a: Unified Phase G/I Cost-Driven Execution-Mode Wave Dispatch (M0..M3).
              (let ((in-pf?
                     (lambda (r)
                       (let lp ((es pf-entries :- :list))
                         => :boolean
                         (cond
                          ((null? es) #f)
                          ((eq? (vector-ref (car es) 0) r) #t)
                          (else (lp (cdr es)))))))
                    (ready '()))
                (for-each
                  (lambda ((r :- gen-req))
                    (let ((lim (if (or r.contract r.dfa) (fx- r.plen 1) r.plen)))
                      (when (and r.seq
                                 (not (req-single-flight-waiting? r))
                                 (not (in-pf? r))
                                 (fx>= r.prefill-pos lim))
                        (set! ready (cons r ready)))))
                  active)
                (set! active (dispatch-decode-wave! s (reverse ready) (and pf-ticket #t) active eos finish-req! stage-decode!))
                (when (and pf-ticket pf-fin-logits? dec-ticket)
                  (record-dual-slot-logits-overlap!)))

              ;; Step 3b: Retire Overlapped Prefill Slot 0 FIRST (strict FIFO epoch order)
              (when pf-ticket
                (set! active
                      (retire-coalesced-prefill-wave! s pf-entries pf-rows pf-ticket active eos
                                                      finish-req! maybe-pin-radix-ttl!))
                (resolve-single-flight-waiters! s active))

              ;; Contract/DFA fast-path: if masked prefill just reached final prompt token with no decode wave.
              (when (and (pair? pf-entries) (not dec-ticket) (not dec-submit-failed?))
                (let ((c-ready '()))
                  (for-each
                    (lambda (e)
                      (let ((r (vector-ref e 0)))
                        (when (and (memq r active)
                                   (using (rr r :- gen-req)
                                     (and (or rr.contract rr.dfa) (fx>= rr.prefill-pos (fx- rr.plen 1)))))
                          (set! c-ready (cons r c-ready)))))
                    pf-entries)
                  (when (pair? c-ready) (stage-decode! (reverse c-ready)))))

              ;; Step 4b: Retire Decode Slot 1 SECOND and commit/validate output tokens
            (when (or dec-ticket dec-submit-failed?)
              (let* ((t-dc0 (if pf-ticket (now-s) dec-submit-s))
                     (ran (if dec-ticket
                            (c-kont-engine-batch-await s.engine dec-ticket s.bctx)
                            0))
                     (dc-ms (* (- (now-s) t-dc0) 1000.0)))
                (if (not (fx= ran wlen))
                  (for-each
                    (lambda (pair)
                      (let ((r (car pair)))
                        (set! active (remove-eq r active))
                        (finish-req! s r 'oom)))
                    ordered-wave)
                  (begin
                    (record-plain-wave-feedback! wlen dc-ms (not pf-ticket))
                    (let res-loop ((idx 0 :- :fixnum) (ws ordered-wave :- :list))
                    (when (pair? ws)
                      (using (r (caar ws) :- gen-req)
                        (let* ((first-step? (cdar ws))
                               (nt (c-kont-batch-result-token s.bctx idx))
                               (contract r.contract))
                          (set! r.decode-ms (+ r.decode-ms dc-ms))
                          (set! r.spec-passes (fx+ r.spec-passes 1))
                          (when first-step?
                            (set! r.prefill-pos r.plen)
                            (maybe-pin-radix-ttl! s r)
                            (when (and contract (not r.ckpt-saved?))
                              (save-clause-checkpoint! s r (fx- r.plen 1)
                                                       (vector-ref r.pvec (fx- r.plen 1))
                                                       (length active))))
                          (when r.in-repair?
                            (set! r.recompute-toks (fx+ r.recompute-toks 1)))
                          (cond
                           ((req-cancelled-now? r)
                            (set! active (remove-eq r active))
                            (finish-req! s r 'cancelled))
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
                                    (set! active (remove-eq r active))
                                    (finish-req! s r 'stop))
                                  (if (fx< r.repairs-used (plan-contract-max-repairs contract))
                                    (unless (trigger-plan-rollback! s r (cdr vres))
                                      (set! active (remove-eq r active))
                                      (finish-req! s r 'oom))
                                    (begin
                                      (discard-sse-buf! s r)
                                      (set! r.accepted? #f)
                                      (set! active (remove-eq r active))
                                      (finish-req! s r 'stop)))))
                              (begin
                                (set! active (remove-eq r active))
                                (finish-req! s r 'stop))))
                           (else
                            (when r.verify-logits?
                              (set! r.logits-chain
                                    (fnv64-chain r.logits-chain
                                                 (c-kont-engine-batch-logits-fnv64 s.engine idx))))
                            (set! r.gen-ids (cons nt r.gen-ids))
                            (set! r.last-tok nt)
                            (set! r.decode-step (fx+ r.decode-step 1))
                            (advance-req-dfa! s r nt)
                            (let ((hit-len? (fx>= r.decode-step r.max-tokens))
                                  (piece (and contract
                                              (c-kont-tok-decode-piece s.tok nt))))
                              (unless (or contract hit-len?)
                                (maybe-publish-stream-chunk! r))
                              (when r.stream?
                                (if contract
                                  ;; Transactional SSE: buffer tentative piece until commit boundary!
                                  (when piece (set! r.sse-buf (cons piece r.sse-buf)))
                                  ;; P4 True-SMP Zero-Bubble offload: decode & dispatch on worker core!
                                  (smp-post-emit-token! s r nt)))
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
                               ((and contract (or hit-len?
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
                                      (unless (trigger-plan-rollback! s r (cdr vres))
                                        (set! active (remove-eq r active))
                                        (finish-req! s r 'oom))
                                      (when hit-len?
                                        (discard-sse-buf! s r)
                                        (set! r.accepted? #f)
                                        (set! active (remove-eq r active))
                                        (finish-req! s r 'length))))
                                   (else
                                    (flush-sse-buf! r)
                                    (fact-store-unbind-req! s.facts r.id)
                                    (bind-contract-watch-facts! s r)
                                    (save-clause-checkpoint!
                                      s r (fx+ r.plen r.decode-step -1) nt (length active))
                                    (when hit-len?
                                      (set! r.accepted? #t)
                                      (set! active (remove-eq r active))
                                      (finish-req! s r 'length))))))
                               (hit-len?
                                (set! active (remove-eq r active))
                                (finish-req! s r 'length))))))))
                      (res-loop (fx+ idx 1) (cdr ws)))))))))))

        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))
        (loop)))))

(def (gkv-receipt-opt? x)
  => :boolean
  (if (or (not x) (hash-table? x)) #t #f))

(def (submit-and-serve! (st : server-state)
                        (resp : ResponseHandler)
                        (is-chat? : :boolean)
                        (req-id : :string)
                        (prompt-str : :string)
                        (max-toks : :fixnum)
                        (stream? : :boolean)
                        (ban-substr :? :string)
                        (session-id :? :string)
                        (tool-ttl-ms :? :fixnum)
                        (timeout-ms :? :real)
                        (contract :? plan-contract)
                        (c4-receipt :~ gkv-receipt-opt?)
                        (producer-key : :string)
                        (spec-w : :fixnum)
                        (spec-b : :fixnum)
                        (ad-cut : :fixnum)
                        (verify-logits? : :boolean)
                        (disable-sharing? : :boolean)
                        (tool-spec #f)
                        (rf-spec #f)
                        (cdfa #f)
                        (dfa-owned? #f))
  => :void
  (using (s st :- server-state)
    ;; Phase N2: trigger predictive async DRAM->HBM prefetch BEFORE BPE tokenization so copy overlaps!
    (unless disable-sharing?
      (let ((sh (and c4-receipt (json-get c4-receipt "spine_hash"))))
        (kv-tiering-hint-prefetch! s session-id (and (integer? sh) sh))))
    (let-values (((req plen)
                  (build-gen-req s req-id prompt-str max-toks stream? ban-substr session-id
                                 tool-ttl-ms timeout-ms contract c4-receipt producer-key
                                 spec-w spec-b ad-cut verify-logits? disable-sharing? cdfa dfa-owned?)))
      (enqueue-request! s req)
      (if stream?
        (serve-sse-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec)
        (serve-sync-req! s resp is-chat? req-id req plen c4-receipt tool-spec rf-spec)))))

(def (make-http-router (st : server-state))
  => ServerMux
  (using (s st :- server-state)
    (def evo-engine (make-live-evolution-engine 16 4))
    (def ev-store (make-live-evidence-store))
    (def causal-bypass-hits (make-atomic-fxbox 0))
    (def (handle-health (_req : Request) (resp : ResponseHandler))
      => :void
      (let ((ep (evolution-engine-epoch-snapshot evo-engine)))
        (write-json-response! resp OK
          (build-health-payload s ep
            (evidence-store-count ev-store)
            (atomic-fxbox-ref causal-bypass-hits (memory-order acquire))))))

    (def (handle-models (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK (build-models-payload s)))

    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK (build-metrics-payload s)))

    (def (apply-fact-updates! items)
      (if (list? items) (apply-server-fact-updates! s items) '()))

    (def (compile-context-graph! graph-obj ep)
      (let* ((ep-id (let ((v (json-get ep "epoch_id"))) (if (fixnum? v) v 1)))
             (prod-key (epoch->producer-key ep))
             (healthy? (eq? (json-get ep "worker_healthy") #t))
             (retracted (fact-store-retracted-ids s.facts)))
        (graph-kv-compile-request!
          s.graph-kv graph-obj ep-id prod-key healthy? retracted)))

    ;; Sole Canonical Client Entrypoint (`POST /v1/chat/completions` & `POST /v1/completions`):
    ;; Unifies standard OpenAI generation, bi-temporal `fact_updates`, C4 `context_graph`
    ;; KV compilation, and `causal_context` Tier-0 Zero-Thinking Bypass behind a fail-closed
    ;; typed contract (`validate-canonical-generate-request`).
    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda ((req : Request) (resp : ResponseHandler))
        (let* ((ep (evolution-engine-epoch-snapshot evo-engine))
               (worker-healthy? (eq? (json-get ep "worker_healthy") #t)))
          (if (not worker-healthy?)
            (write-json-response! resp Service-Unavailable
              (hash ("error" "evolution_worker_unhealthy_fail_closed") ("epoch_id" (json-get ep "epoch_id"))))
            (let* ((obj (read-request-json req))
                   (contract-err (validate-canonical-generate-request obj)))
              (if contract-err
                (write-json-response! resp Bad-Request
                  (hash ("error" "canonical_entrypoint_contract_violation") ("detail" contract-err)))
                (let* ((live-prod-key (epoch->producer-key ep))
                       (fact-updates-raw (json-get obj "fact_updates"))
                       (applied-facts (if (list? fact-updates-raw) (apply-fact-updates! fact-updates-raw) '()))
                       (ctx-graph (json-get obj "context_graph"))
                       (msgs (json-get obj "messages"))
                       (raw-prompt (json-get obj "prompt"))
                       (mt-raw (json-get obj "max_tokens"))
                       (max-toks (if (and (real? mt-raw) (> mt-raw 0)) (inexact->exact (floor mt-raw)) 32))
                       (stream? (eq? (json-get obj "stream") #t))
                       (ban-raw (json-get obj "ban_substr")) (ban-substr (and (string? ban-raw) ban-raw))
                       (sid-raw (json-get obj "session_id")) (session-id (and (string? sid-raw) sid-raw))
                       (ttl-raw (json-get obj "tool_ttl_ms"))
                       (tool-ttl-ms (and (real? ttl-raw) (> ttl-raw 0) (inexact->exact (floor ttl-raw))))
                       (to-raw (json-get obj "timeout_ms")) (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
                       (contract (parse-plan-contract (json-get obj "plan_contract")))
                       (causal-ctx (json-get obj "causal_context"))
                       (custom-rid (json-get obj "request_id"))
                       (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
                       (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                                 custom-rid
                                 (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
                  (let-values (((dfa-err-tag dfa-err-msg tool-spec rf-spec cdfa dfa-owned?)
                                (parse-dfa-and-tools-for-request obj is-chat? contract)))
                    (if dfa-err-tag
                      (write-json-response! resp Bad-Request
                        (hash ("error" dfa-err-tag) ("message" dfa-err-msg)))
                      (let* ((tools-block (and tool-spec (tool-call-spec-tools-prompt-text tool-spec)))
                             (contract-dig (canonical-contract-digest tool-spec rf-spec))
                             (base-prompt (cond ((list? msgs) (format-chat-prompt msgs tools-block))
                                                ((string? raw-prompt) raw-prompt)
                                                (else "")))
                             (dfa-handed-off? #f))
                        (with-catch
                          (lambda (e)
                            (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                            (write-json-response! resp Bad-Request
                              (hash ("error" "canonical_entrypoint_compile_error")
                                    ("detail" (call-with-output-string (lambda (p) (display-exception e p)))))))
                          (lambda ()
                            (let-values (((prompt-str c4-receipt eff-sid eff-ttl contaminated?)
                                          (if (hash-table? ctx-graph)
                                            (let-values (((g-prompt g-rcpt) (compile-context-graph! ctx-graph ep)))
                                              (values
                                                (if (fx> (string-length base-prompt) 0) (string-append g-prompt base-prompt) g-prompt)
                                                g-rcpt
                                                (or session-id (json-get g-rcpt "session_id"))
                                                (or tool-ttl-ms 600000)
                                                (eq? (json-get g-rcpt "producer_contaminated") #t)))
                                            (values base-prompt #f session-id tool-ttl-ms #f)))
                                         ((spec-w spec-b ad-cut verify-logits? disable-sharing?)
                                          (parse-spec-options obj req-id)))
                              (let ((eff-disable-sharing? (or disable-sharing? contaminated?)))
                                (if (and (not stream?) (hash-table? causal-ctx))
                                  (let* ((gpu-info #f)
                                         (gpu-plen 0)
                                         (live-pd-obj (json-get ep "producer_digest"))
                                         (_ (unless (hash-table? (json-get causal-ctx "producer_digest"))
                                              (hash-put! causal-ctx "producer_digest" live-pd-obj)))
                                         ;; Axis-5 server-authoritative structured contract isolation
                                         (_ (hash-put! causal-ctx "contract_digest" contract-dig))
                                         (pd-matches-live?
                                          (producer-digest-equal?
                                            (hash->producer-digest (json-get causal-ctx "producer_digest"))
                                            (hash->producer-digest live-pd-obj)))
                                         (run-governed-decode!
                                          (lambda ((p-str : :string) (m-toks : :fixnum))
                                            (set! dfa-handed-off? #t)
                                            (let-values (((greq plen)
                                                          (build-gen-req s req-id p-str m-toks #f ban-substr eff-sid eff-ttl
                                                                         timeout-ms contract c4-receipt live-prod-key
                                                                         spec-w spec-b ad-cut verify-logits? eff-disable-sharing?
                                                                         cdfa dfa-owned?)))
                                              (set! gpu-plen plen)
                                              (enqueue-request! s greq)
                                              (let wait-loop ()
                                                (let ((ev (req-pop-event! greq)))
                                                  (cond
                                                    ((not ev) (values "" 0 #f))
                                                    ((eq? (car ev) 'done)
                                                     (let* ((info (cdr ev))
                                                            (rsn (cdr (assq 'reason info)))
                                                            (rcpt-p (assq 'receipt-obj info))
                                                            (rcpt (and rcpt-p (cdr rcpt-p)))
                                                            (contract-ok? (or (not rcpt) (eq? (cdr (assq 'accepted rcpt)) #t)))
                                                            (dfa-ac-p (assq 'dfa-accepted? info))
                                                            (dfa-ok? (or (not cdfa) (and dfa-ac-p (eq? (cdr dfa-ac-p) #t))))
                                                            (seal-ok? (and pd-matches-live?
                                                                           (not contaminated?)
                                                                           contract-ok?
                                                                           dfa-ok?
                                                                           (or (eq? rsn 'stop) (eq? rsn 'length)))))
                                                       (set! gpu-info info)
                                                       (values (cdr (assq 'text info)) (cdr (assq 'n-gen info)) seal-ok?)))
                                                    (else (wait-loop))))))))
                                         (cb (evidence-store-execute-or-bypass!
                                               ev-store s.facts causal-ctx prompt-str max-toks run-governed-decode!))
                                         (text (or (json-get cb "text") ""))
                                         (n-gen (let ((v (json-get cb "thinking_tokens"))) (if (fixnum? v) v 0)))
                                         (tier (or (json-get cb "selected_tier") "tier-full-cold"))
                                         (_ (when (string=? tier "tier-bypass")
                                              (atomic-fxbox-fetch-add! causal-bypass-hits 1 (memory-order relaxed))))
                                         (reason (cond ((string=? tier "tier-bypass") 'causal_bypass)
                                                       ((string=? tier "tier-decline") 'declined)
                                                       (gpu-info (cdr (assq 'reason gpu-info)))
                                                       (else 'stop)))
                                         (kont-meta (if gpu-info
                                                      (attach-dfa-meta!
                                                        (build-kont-response-meta gpu-info gpu-plen c4-receipt 0.0)
                                                        gpu-info rf-spec)
                                                      (let ((bm (hash ("batch_invariant_0ulp" #t) ("radix_ttl_hit" #f)
                                                                      ("radix_ttl_cached_tokens" 0) ("global_spine_hit" #f)
                                                                      ("producer_key" live-prod-key))))
                                                        (if (string=? tier "tier-bypass")
                                                          (attach-dfa-meta-from-bypass! bm rf-spec cdfa)
                                                          bm))))
                                         (tcalls (and is-chat? tool-spec
                                                      (extract-openai-tool-calls tool-spec req-id text))))
                                    (unless dfa-handed-off? (destroy-owned-dfa! cdfa dfa-owned?))
                                    (hash-put! kont-meta "epoch_id" (json-get ep "epoch_id"))
                                    (hash-put! kont-meta "producer_digest" (json-get ep "producer_digest"))
                                    (hash-put! kont-meta "fact_updates_applied" (length applied-facts))
                                    (hash-put! kont-meta "causal_bypass" cb)
                                    (when (and c4-receipt (not (hash-get kont-meta "c4_graph_kv")))
                                      (hash-put! kont-meta "c4_graph_kv" c4-receipt))
                                    (write-completion-response! resp is-chat? req-id s.model-name reason text gpu-plen n-gen kont-meta tcalls))
                                  (begin
                                    (set! dfa-handed-off? #t)
                                    (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream?
                                                       ban-substr eff-sid eff-ttl timeout-ms contract c4-receipt
                                                       live-prod-key spec-w spec-b ad-cut verify-logits?
                                                       eff-disable-sharing? tool-spec rf-spec cdfa dfa-owned?)))))))))))))))))

    (new-static-mux
      path: (assert-admitted-server-route! "/health") (new-closure-handler handle-health)
      path: (assert-admitted-server-route! "/v1/models") (new-closure-handler handle-models)
      path: (assert-admitted-server-route! "/metrics") (new-closure-handler handle-metrics)
      path: (assert-admitted-server-route! "/v1/chat/completions") (new-closure-handler (handle-generate #t))
      path: (assert-admitted-server-route! "/v1/completions") (new-closure-handler (handle-generate #f)))))

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (backend-req (or (getenv "KONTINUUM_BACKEND" #f) "auto"))
         (format-req (or (getenv "KONTINUUM_FORMAT" #f) "auto"))
         (dtype-req (or (getenv "KONTINUUM_DTYPE" #f) "q4_0"))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (arena-blocks (env-int "KONTINUUM_ARENA_BLOCKS" 1024))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 64))
         (pf-chunk-mode (or (getenv "KONTINUUM_PREFILL_CHUNK_MODE" #f) "adaptive"))
         (pf-chunk-max (if (string=? pf-chunk-mode "fixed")
                         prefill-chunk
                         (fxmax prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK_MAX" 256))))
         (gpu-batch (fxmax max-batch pf-chunk-max))
         (tok-path (or (getenv "KONTINUUM_TOKENIZER_PATH" #f)
                       (if (= (c-kont-format-probe model-dir) 2)
                         model-dir
                         (string-append model-dir "/tokenizer.json"))))
         (model-name (detect-model-name model-dir)))
    (unless (= (c-kont-backend-available backend-req) 1)
      (error "Requested inference backend unavailable" backend-req))
    (displayln "=== Kontinuum Backend-Agnostic True-SMP Inference Server ===")
    (displayln "  Loading " model-name " (format=" format-req " dtype=" dtype-req " backend=" backend-req
               ") from " model-dir
               " | max_batch=" max-batch " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len
               " arena_blocks=" arena-blocks " tpb=" tpb)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (c-kont-model-load model-dir format-req dtype-req tpb))
           (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create arena-blocks kv-bytes))
           (engine (c-kont-engine-create backend-req model arena gpu-batch max-seq-len))
           (bctx (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (bctx-pf (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (radix (c-kont-radix-create arena 256))
           (st (make-server-state
                 model-name model tok digit-tbl arena engine bctx bctx-pf radix
                 max-batch max-seq-len arena-blocks kv-bytes tpb prefill-chunk
                 (make-hash-table) (make-hash-table)
                 (make-live-fact-store)
                 (create-graph-kv-store)
                 #f
                 (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
                 (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (_ (start-smp-post-worker! st))
           (_ (start-kv-prefetch-worker!))
           (_ (calibrate-hardware-wave-curve! st))
           (_ (init-online-cut-solver! st))
           (httpd (new-http-server
                    (ServerConfig
                      mux: (make-http-router st)
                      log: (make-quiet-http-log-sink)
                      listen: (list (string-append "inet4:127.0.0.1:" (number->string port-num)))
                      max-connections: 512
                      request-timeout: (IOTimeout 30)
                      response-timeout: (IOTimeout 300)))))
      (Server-start! httpd)
      (displayln "  READY on http://127.0.0.1:" port-num
                 " (Gerbil :std/net/http/server + v0.19 Typed MOP)"
                 " | Backend: " (c-kont-engine-backend-name engine)
                 " | Device: " (c-kont-engine-device-name engine)
                 " | Dtype: " (c-kont-dtype-name (c-kont-model-weight-dtype model))
                 " | Plan: " (c-kont-engine-active-plan-id engine)
                 " | RSS: " (quotient (c-kont-process-rss-kb) 1024) " MB"
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (scheduler-loop! st))))
