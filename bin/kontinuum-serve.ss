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
        :kontinuum-serve/spec-pipeline
        :kontinuum-serve/mode-selector
        :kontinuum-serve/spec-batch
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
                        (external-writes-preserved . ,(fact-store-write-count s.facts))))))))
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
            `((req-id . ,r.id)
              (reason . ,reason)
              (text . ,text)
              (plen . ,r.plen)
              (n-gen . ,n-gen)
              (ttl-hit? . ,r.ttl-hit?)
              (ttl-cached . ,r.ttl-cached)
              (global-spine-hit? . ,r.global-spine-hit?)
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
              (receipt-obj . ,receipt-obj))))))))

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
                (using (ps old :- pinned-session)
                  (c-kont-seq-release-all ps.seq))))
            (hash-put! s.session-seqs r.session-id
                       (make-pinned-session (c-kont-seq-fork r.seq)
                                            r.pvec
                                            r.phash
                                            (+ now r.tool-ttl-ms)))
            (pin-global-spine! s r now)
            (atomic-fxbox-fetch-add! s.ttl-pins 1 (memory-order relaxed))))
        (set! r.pin-ms (+ r.pin-ms (* (- (now-s) t-pin0) 1000.0)))))))

(def (save-clause-checkpoint! (req : gen-req) (pos : :fixnum) (tok-id : :fixnum))
  => :void
  (using (r req :- gen-req)
    (when r.ckpt-seq
      (c-kont-seq-release-all r.ckpt-seq))
    (set! r.ckpt-seq (and r.seq (c-kont-seq-fork r.seq)))
    (set! r.ckpt-step r.decode-step)
    (set! r.ckpt-pos pos)
    (set! r.ckpt-last-tok tok-id)
    (set! r.ckpt-gen-ids r.gen-ids)))

(def (effective-step-bitset! (st : server-state) (req : gen-req))
  => (Maybe :foreign)
  (using ((s st :- server-state)
          (r req :- gen-req))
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
  => :void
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
        (when r.seq (c-kont-seq-release-all r.seq))
        (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0))))
      ;; 3. Resume validated clause checkpoint via SRFI-226 handler + COW fork
      (let* ((t-rst0 (now-s))
             (resumed
              (with-handler
                (((%eff-serve-rollback k payload)
                  (resume-multishot k (c-kont-seq-fork payload)))
                 (return: (v) v))
                (perform %eff-serve-rollback r.ckpt-seq))))
        (set! r.restore-ms (+ r.restore-ms (* (- (now-s) t-rst0) 1000.0)))
        (set! r.seq resumed)
        (set! r.decode-step r.ckpt-step)
        (set! r.last-tok r.ckpt-last-tok)
        (set! r.gen-ids r.ckpt-gen-ids)
        (set! r.rb-ckpt-step r.ckpt-step)
        (set! r.rb-ckpt-gen-ids r.ckpt-gen-ids)
        (set! r.prefill-pos (if (fx= r.ckpt-step 0) (fxmax 0 (fx- r.plen 1)) r.plen))
        (set! r.repairs-used (fx+ r.repairs-used 1))
        (set! r.violations
              (cons `((rule . ,rule)
                      (offending . ,off)
                      (rollback-step . ,r.ckpt-step))
                    r.violations))
        (set! r.in-repair? #t)
        (set! r.repair-t0 (now-s))
        (atomic-fxbox-fetch-add! s.plan-repairs 1 (memory-order relaxed))))))

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (prefill-rr 0)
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
            (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release)))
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
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (admit-req! s r)
                  (set! active (append active (list r))))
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
                  (let ((inv (req-consume-fact-invalidation! r)))
                    (when (and inv r.contract)
                      (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
                      (if (and r.ckpt-seq
                               (fx< r.repairs-used (plan-contract-max-repairs r.contract)))
                        (trigger-plan-rollback! s r inv)
                        (begin
                          (fact-store-unbind-req! s.facts r.id)
                          (apply-repair-constraints! s r inv)))))
                  (set! survivors (cons r survivors))))))
            active)
          (set! active (reverse survivors)))
        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))

        ;; 3 & 4. Quint-verified Double-Buffered Async Metal Pipeline (`async_metal_pipeline.qnt`):
        ;; Submit Slot 0 (chunked causal prefill on `s.bctx-pf`), immediately overlap Slot 1
        ;; (coalesced decode wave on `s.bctx` for disjoint ready requests), then retire both
        ;; GPU completion fences in strict FIFO epoch order (`invDeterministicOrderPreserved`).
        (let* ((prefillers (let lp ((xs active :- :list) (acc '() :- :list))
                             => :list
                             (if (null? xs) (reverse acc)
                               (using (r (car xs) :- gen-req)
                                 (lp (cdr xs)
                                     (if (fx< r.prefill-pos (fx- r.plen 1))
                                       (cons r acc)
                                       acc))))))
               (pf-req #f)
               (pf-ppos 0)
               (pf-cnt 0)
               (pf-ticket #f)
               (ordered-wave '())
               (wlen 0)
               (dec-ticket #f)
               (dec-submit-failed? #f))
          ;; Step 3a: Async submit Slot 0 (prefill chunk, compute_logits = 0)
          (when (pair? prefillers)
            (let ((r (list-ref prefillers (modulo prefill-rr (length prefillers)))))
              (using (rr r :- gen-req)
                (let* ((ppos rr.prefill-pos)
                       (rem (fx- (fx- rr.plen 1) ppos))
                       (cnt (fxmin s.prefill-chunk rem)))
                  (set! prefill-rr (fx+ prefill-rr 1))
                  (when (and (fx> cnt 0) rr.seq)
                    (c-kont-batch-reset s.bctx-pf)
                    (let fill ((i 0 :- :fixnum))
                      (when (fx< i cnt)
                        (c-kont-batch-push-unmasked
                          s.bctx-pf rr.seq (fx+ ppos i) (vector-ref rr.pvec (fx+ ppos i)))
                        (fill (fx+ i 1))))
                    (let ((ticket (c-kont-engine-batch-submit-async s.engine s.bctx-pf 1 0)))
                      (if ticket
                        (begin
                          (set! pf-req r)
                          (set! pf-ppos ppos)
                          (set! pf-cnt cnt)
                          (set! pf-ticket ticket))
                        (begin
                          (set! active (remove-eq r active))
                          (finish-req! s r 'oom)))))))))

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
                           (let ((ticket (c-kont-engine-batch-submit-async s.engine s.bctx 1 1)))
                             (if ticket
                               (set! dec-ticket ticket)
                               (set! dec-submit-failed? #t))))))))))

            ;; Step 4a: Unified Phase G Cost-Driven Execution-Mode Wave Dispatch (M0..M3).
            (let ((ready (let lp ((xs active :- :list) (acc '() :- :list))
                           => :list
                           (if (null? xs) (reverse acc)
                             (let ((r (car xs)))
                               (using (rr r :- gen-req)
                                 (lp (cdr xs)
                                     (if (and (not (eq? r pf-req))
                                              (fx>= rr.prefill-pos (fx- rr.plen 1)))
                                       (cons r acc)
                                       acc))))))))
              (set! active (dispatch-decode-wave! s ready (and pf-ticket #t) active eos finish-req! stage-decode!)))

            ;; Step 3b: Retire Prefill Slot 0 FIRST (strict FIFO epoch order)
            (when pf-ticket
              (let* ((t-pf0 (now-s))
                     (ran-pf (c-kont-engine-batch-await s.engine pf-ticket s.bctx-pf))
                     (pf-ms (* (- (now-s) t-pf0) 1000.0)))
                (using (rr pf-req :- gen-req)
                  (set! rr.prefill-ms (+ rr.prefill-ms pf-ms))
                  (if (fx= ran-pf pf-cnt)
                    (set! rr.prefill-pos (fx+ pf-ppos pf-cnt))
                    (begin
                      (set! active (remove-eq pf-req active))
                      (finish-req! s pf-req 'oom))))))

            ;; Single-request fast-path: if prefill just reached final prompt token and no
            ;; concurrent decode wave was active, launch the first decode token immediately.
            (when (and pf-req (not dec-ticket) (not dec-submit-failed?) (memq pf-req active))
              (using (rr pf-req :- gen-req)
                (when (fx>= rr.prefill-pos (fx- rr.plen 1))
                  (stage-decode! (list pf-req)))))

            ;; Step 4b: Retire Decode Slot 1 SECOND and commit/validate output tokens
            (when (or dec-ticket dec-submit-failed?)
              (let* ((t-dc0 (now-s))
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
                    (record-plain-wave-feedback! wlen dc-ms)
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
                            (when (and contract (not r.ckpt-seq))
                              (save-clause-checkpoint! r (fx- r.plen 1)
                                                       (vector-ref r.pvec (fx- r.plen 1)))))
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
                                    (trigger-plan-rollback! s r (cdr vres))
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
                            (let ((hit-len? (fx>= r.decode-step r.max-tokens))
                                  (piece (and contract
                                              (c-kont-tok-decode-piece s.tok nt))))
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
                                      (trigger-plan-rollback! s r (cdr vres))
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
                                      r (fx+ r.plen r.decode-step -1) nt)
                                    (when hit-len?
                                      (set! r.accepted? #t)
                                      (set! active (remove-eq r active))
                                      (finish-req! s r 'length))))))
                               (hit-len?
                                (set! active (remove-eq r active))
                                (finish-req! s r 'length))))))))
                      (res-loop (fx+ idx 1) (cdr ws))))))))))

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
                        (spec-w : :fixnum)
                        (spec-b : :fixnum)
                        (ad-cut : :fixnum)
                        (verify-logits? : :boolean)
                        (disable-sharing? : :boolean))
  => :void
  (using (s st :- server-state)
    ;; Lock-free stateless BPE encoding runs concurrently across all SMP HTTP threads.
    (let* ((t-tok0 (now-s))
           (pvec (encode-to-vector s.tok prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (s-hash (if (and c4-receipt (integer? (json-get c4-receipt "spine_hash")))
                     (json-get c4-receipt "spine_hash") 0))
           (s-clen (if (and c4-receipt (fixnum? (json-get c4-receipt "spine_char_len")))
                     (json-get c4-receipt "spine_char_len") 0))
           (s-tlen (if (and (> s-hash 0) (fx> s-clen 0) (fx<= s-clen (string-length prompt-str)))
                     (vector-length (encode-to-vector s.tok (substring prompt-str 0 s-clen)))
                     0))
           (p-entries (extract-stratum-prefix-entries s.tok prompt-str c4-receipt))
           (tok-ms (* (- (now-s) t-tok0) 1000.0))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms)))))
           (req (make-gen-req
                  req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
                  (fxmax 1 max-toks) ban-substr session-id tool-ttl-ms dl stream? contract
                  (make-atomic-fxbox 0)
                  #f #f #f '() 0 0 0 '() #f 0 s-hash s-tlen p-entries #f
                  (fxmax -2 spec-w) (fxmax 1 spec-b) (fxmax 0 ad-cut)
                  verify-logits? disable-sharing?
                  0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
                  (now-s) 0.0 tok-ms 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                  #f 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                  '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                  (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f)))
      (enqueue-request! s req)
      (if stream?
        (let ((writer (begin-sse-stream! resp))
              (sse-ms 0.0))
          (with-catch
            (lambda (_e)
              (req-cancel! req)
              (void))
            (lambda ()
              (let sloop ()
                (let ((ev (req-pop-event-timeout! req 0.25)))
                  (when ev
                    (cond
                     ((eq? (car ev) 'timeout)
                      (write-sse-keepalive! writer)
                      (sloop))
                     ((eq? (car ev) 'token)
                      (let ((tw0 (now-s)))
                        (write-sse-chunk! writer req-id (cdr ev))
                        (set! sse-ms (+ sse-ms (* (- (now-s) tw0) 1000.0))))
                      (sloop))
                     ((eq? (car ev) 'done)
                      (let* ((info (cdr ev))
                             (reason (cdr (assq 'reason info)))
                             (kont-meta (build-kont-response-meta info plen c4-receipt sse-ms)))
                        (write-sse-meta-chunk! writer req-id reason kont-meta)
                        (write-sse-done! writer))))))))))
        (let wait-done ()
          (let ((ev (req-pop-event! req)))
            (cond
             ((not ev)
              (write-json-response! resp Internal-Server-Error (hash ("error" "aborted"))))
             ((eq? (car ev) 'done)
              (let* ((info (cdr ev))
                     (reason (cdr (assq 'reason info)))
                     (text (cdr (assq 'text info)))
                     (n-gen (cdr (assq 'n-gen info)))
                     (kont-meta (build-kont-response-meta info plen c4-receipt 0.0)))
                (write-completion-response! resp is-chat? req-id s.model-name
                                            reason text plen n-gen kont-meta)))
             (else (wait-done)))))))))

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
          (hash ("status" "ok")
                ("engine" "kontinuum")
                ("http_stack" "gerbil-std-net-http-server")
                ("backend" (c-kont-engine-backend-name s.engine))
                ("device" (c-kont-engine-device-name s.engine))
                ("dtype" (c-kont-dtype-name (c-kont-model-weight-dtype s.model)))
                ("arch" (c-kont-model-arch-name s.model))
                ("has_qk_norm" (= (c-kont-model-has-qk-norm s.model) 1))
                ("model" s.model-name)
                ("continuous_batching" #t)
                ("max_batch" s.max-batch)
                ("max_seq_len" s.max-seq-len)
                ("zero_copy_cow" (= (c-kont-engine-zero-copy-arena s.engine) 1))
                ("batch_invariant_0ulp" #t)
                ("async_pipeline" (= (c-kont-engine-supports-async-pipeline s.engine) 1))
                ("c4_graph_kv" #t)
                ("plan_id" (c-kont-engine-active-plan-id s.engine))
                ("epoch_id" (json-get ep "epoch_id"))
                ("producer_digest" (json-get ep "producer_digest"))
                ("sealed_evidence_count" (evidence-store-count ev-store))
                ("causal_bypass_hits" (atomic-fxbox-ref causal-bypass-hits (memory-order acquire)))))))

    (def (handle-models (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK
        (hash ("object" "list")
              ("data" (list (hash ("id" s.model-name)
                                  ("object" "model")
                                  ("owned_by" "kontinuum")))))))

    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      => :void
      (let* ((gpu-act (c-kont-engine-gpu-active-ms-total s.engine))
             (gpu-uni (c-kont-engine-gpu-union-active-ms-total s.engine))
             (gpu-ovl (c-kont-engine-gpu-overlap-ms-total s.engine))
             (gpu-win (c-kont-engine-gpu-window-ms-total s.engine))
             (gpu-gap (c-kont-engine-gpu-gap-ms-total s.engine))
             (gpu-cov (if (> gpu-win 0.0) (* 100.0 (/ gpu-uni gpu-win)) 0.0)))
        (write-json-response! resp OK
          (hash ("requests_served" (atomic-fxbox-ref s.reqs-served (memory-order acquire)))
                ("active_requests" (atomic-fxbox-ref s.active-reqs (memory-order acquire)))
                ("queued_requests" (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
                ("cancelled_requests" (atomic-fxbox-ref s.reqs-cancelled (memory-order acquire)))
                ("timed_out_requests" (atomic-fxbox-ref s.reqs-timed-out (memory-order acquire)))
                ("oom_rejected_requests" (atomic-fxbox-ref s.reqs-oom (memory-order acquire)))
                ("tokens_generated" (atomic-fxbox-ref s.toks-generated (memory-order acquire)))
                ("live_cow_slabs" (c-kont-arena-live-blocks s.arena))
                ("peak_cow_slabs" (c-kont-arena-peak-live-blocks s.arena))
                ("cow_copy_blocks" (c-kont-arena-cow-copy-blocks s.arena))
                ("cow_copy_bytes" (c-kont-arena-cow-copy-bytes s.arena))
                ("radix_ttl_hits" (atomic-fxbox-ref s.ttl-hits (memory-order acquire)))
                ("radix_ttl_pins" (atomic-fxbox-ref s.ttl-pins (memory-order acquire)))
                ("global_spine_hits" (atomic-fxbox-ref s.global-spine-hits (memory-order acquire)))
                ("active_shared_spines" (hash-length s.spine-seqs))
                ("speculative_drafted_tokens" (atomic-fxbox-ref s.spec-drafted-t (memory-order acquire)))
                ("speculative_accepted_tokens" (atomic-fxbox-ref s.spec-accepted-t (memory-order acquire)))
                ("speculative_verify_passes" (atomic-fxbox-ref s.spec-passes-t (memory-order acquire)))
                ("speculative_tree_branch_hits" (atomic-fxbox-ref s.spec-tree-hits-t (memory-order acquire)))
                ("speculative_throttled_steps" (atomic-fxbox-ref s.spec-throttled-t (memory-order acquire)))
                ("coalesced_spec_waves" (coalesced-spec-waves-count))
                ("coalesced_spec_reqs" (coalesced-spec-reqs-count))
                ("mode_selector" (mode-selector-metrics))
                ("lineage_draft_pool" (lineage-pool-metrics))
                ("gpu_cmd_count" (c-kont-engine-gpu-cmd-count s.engine))
                ("gpu_active_ms_total" gpu-act)
                ("gpu_active_union_ms_total" gpu-uni)
                ("gpu_overlap_ms_total" gpu-ovl)
                ("gpu_window_ms_total" gpu-win)
                ("gpu_idle_gap_ms_total" gpu-gap)
                ("gpu_host_wait_ms_total" (c-kont-engine-gpu-host-wait-ms-total s.engine))
                ("gpu_cmd_time_coverage_pct" gpu-cov)
                ("gpu_utilization_pct" gpu-cov)
                ("lineage_gqa_batches" (c-kont-engine-lineage-gqa-batches s.engine))
                ("lineage_shared_slabs_saved" (c-kont-engine-lineage-slabs-saved s.engine))
                ("lineage_kv_bytes_saved" (c-kont-engine-lineage-kv-bytes-saved s.engine))
                ("smp_post_pipeline" #t)
                ("semantic_bitset_guards" (atomic-fxbox-ref s.bitset-guards (memory-order acquire)))
                ("plan_repairs" (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
                ("sse_discarded_tokens" (atomic-fxbox-ref s.sse-discarded-t (memory-order acquire)))
                ("fact_mutations" (fact-store-mutation-count s.facts))
                ("selective_fact_invalidations" (fact-store-selective-invalidations s.facts))
                ("external_writes_committed" (fact-store-write-count s.facts))
                ("inflight_engine_slots" (c-kont-engine-inflight-slots s.engine))
                ("c4_graph_kv" (graph-kv-store-stats s.graph-kv))
                ("rss_kb" (c-kont-process-rss-kb))
                ("peak_rss_kb" (c-kont-process-peak-rss-kb))))))

    (def (handle-facts (req : Request) (resp : ResponseHandler))
      => :void
      (let ((m (Request-method req)))
        (cond
         ((string=? m "GET")
          (write-json-response! resp OK (hash ("facts" (fact-store-list-facts s.facts)))))
         ((string=? m "DELETE")
          (let ((q (URL-query (Request-url req))))
            (fact-store-reset! s.facts (and (string? q) (string-contains? q "clear_writes=1")))
            (write-json-response! resp OK (hash ("status" "facts_cleared")))))
         (else
          (write-json-response! resp Method-Not-Allowed (hash ("error" "use GET or DELETE /v1/facts")))))))

    (def (handle-facts-update (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (fid-raw (or (json-get obj "id") (json-get obj "subject_key")))
               (fid (cond
                     ((string? fid-raw) fid-raw)
                     ((fixnum? fid-raw) (number->string fid-raw))
                     ((integer? fid-raw) (number->string fid-raw))
                     (else #f)))
               (v-raw (json-get obj "valid"))
               (ret-raw (json-get obj "retract"))
               (valid? (cond
                        ((boolean? v-raw) v-raw)
                        ((eq? ret-raw #t) #f)
                        (else #t)))
               (p-raw (json-get obj "price"))
               (price (and (real? p-raw) p-raw))
               (l-raw (json-get obj "label"))
               (label (and (string? l-raw) l-raw))
               (vt-raw (json-get obj "valid_time"))
               (vt (and (fixnum? vt-raw) vt-raw))
               (kt-raw (json-get obj "knowledge_time"))
               (kt (and (fixnum? kt-raw) kt-raw)))
          (if (and (string? fid) (fx> (string-length fid) 0))
            (let ((res (fact-store-upsert! s.facts fid valid? price label vt kt)))
              (clear-lineage-pool!)
              (mutex-lock! s.q-mutex)
              (condition-variable-signal! s.q-cv)
              (mutex-unlock! s.q-mutex)
              (write-json-response! resp OK res))
            (write-json-response! resp Bad-Request (hash ("error" "missing fact id")))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use POST /v1/facts/update")))))

    (def (handle-writes (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "GET")
        (write-json-response! resp OK (hash ("writes" (fact-store-list-writes s.facts))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use GET /v1/writes")))))

    (def (handle-writes-commit (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (wid (json-get obj "write_id"))
               (rid (or (json-get obj "request_id") "external"))
               (sid-raw (json-get obj "session_id"))
               (sid (and (string? sid-raw) sid-raw))
               (tool (or (json-get obj "tool") "tool_write"))
               (fid-raw (json-get obj "fact_id"))
               (fid (and (string? fid-raw) fid-raw)))
          (if (and (string? wid) (fx> (string-length wid) 0))
            (let ((res (fact-store-commit-write! s.facts wid rid sid tool fid)))
              (write-json-response! resp OK
                (hash ("committed" #t) ("created" (car res)) ("receipt" (cdr res)))))
            (write-json-response! resp Bad-Request (hash ("error" "missing write_id")))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use POST /v1/writes/commit")))))

    (def (handle-sessions (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "DELETE")
        (begin
          (graph-kv-store-clear! s.graph-kv)
          (c-kont-engine-gpu-timeline-reset s.engine)
          (c-kont-arena-reset-stats s.arena)
          (reset-mode-selector-stats!)
          (clear-lineage-pool!)
          (atomic-fxbox-set! s.clear-sessions? 1 (memory-order release))
          (mutex-lock! s.q-mutex)
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex)
          (write-json-response! resp OK (hash ("status" "sessions_clearing"))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use DELETE /v1/sessions")))))

    (def (handle-graph-stats (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK (graph-kv-store-stats s.graph-kv)))

    (def (handle-graph-execute (req : Request) (resp : ResponseHandler))
      => :void
      (if (string=? (Request-method req) "POST")
        (let* ((obj (read-request-json req))
               (mt-raw (json-get obj "max_tokens"))
               (max-toks (if (and (real? mt-raw) (> mt-raw 0))
                           (inexact->exact (floor mt-raw))
                           24))
               (stream? (eq? (json-get obj "stream") #t))
               (ban-raw (json-get obj "ban_substr"))
               (ban-substr (and (string? ban-raw) ban-raw))
               (ttl-raw (json-get obj "tool_ttl_ms"))
               (tool-ttl-ms (if (and (real? ttl-raw) (> ttl-raw 0))
                              (inexact->exact (floor ttl-raw))
                              600000))
               (to-raw (json-get obj "timeout_ms"))
               (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
               (contract (parse-plan-contract (json-get obj "plan_contract")))
               (custom-rid (json-get obj "request_id"))
               (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
               (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                         custom-rid
                         (string-append "kont-gkv-" (number->string (now-ms)) "-" (number->string seq-n)))))
          (let-values (((spec-w spec-b ad-cut verify-logits? disable-sharing?) (parse-spec-options obj req-id)))
            (with-catch
              (lambda (e)
                (write-json-response! resp Bad-Request
                  (hash ("error" "c4_graph_compile_error")
                        ("detail" (call-with-output-string (lambda (p) (display-exception e p)))))))
              (lambda ()
                (let-values (((prompt-str c4-receipt) (graph-kv-compile-request! s.graph-kv obj)))
                  (let ((sid (json-get c4-receipt "session_id")))
                    (submit-and-serve! s resp #f req-id prompt-str max-toks stream?
                                       ban-substr sid tool-ttl-ms timeout-ms contract c4-receipt
                                       spec-w spec-b ad-cut verify-logits? disable-sharing?)))))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use POST /v1/graph/execute")))))

    (def (run-live-decode-sync! (prompt-str : :string) (max-toks : :fixnum))
      (let* ((seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
             (req-id (string-append "causal-" (number->string (now-ms)) "-" (number->string seq-n)))
             (pvec (encode-to-vector s.tok prompt-str))
             (plen (fxmax 1 (vector-length pvec)))
             (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
             (req (make-gen-req
                    req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
                    (fxmax 1 max-toks) #f #f #f #f #f #f
                    (make-atomic-fxbox 0)
                    #f #f #f '() 0 0 0 '() #f 0 0 0 '() #f
                    0 1 0 #f #f
                    0 0 0 0 0 2000 0 0 0.0 0 14695981039346656037
                    (now-s) 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                    #f 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                    '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                    (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f)))
        (enqueue-request! s req)
        (let wait-loop ()
          (let ((ev (req-pop-event! req)))
            (cond
              ((not ev) (values "" 0))
              ((eq? (car ev) 'done)
               (let ((info (cdr ev)))
                 (values (cdr (assq 'text info)) (cdr (assq 'n-gen info)))))
              (else (wait-loop)))))))

    (def (handle-generate (is-chat? : :boolean))
      => :procedure
      (lambda ((req : Request) (resp : ResponseHandler))
        (let* ((obj (read-request-json req))
               (msgs (json-get obj "messages"))
               (raw-prompt (json-get obj "prompt"))
               (prompt-str (cond
                            ((list? msgs) (format-chat-prompt msgs))
                            ((string? raw-prompt) raw-prompt)
                            (else "")))
               (mt-raw (json-get obj "max_tokens"))
               (max-toks (if (and (real? mt-raw) (> mt-raw 0))
                           (inexact->exact (floor mt-raw))
                           32))
               (stream? (eq? (json-get obj "stream") #t))
               (ban-raw (json-get obj "ban_substr"))
               (ban-substr (and (string? ban-raw) ban-raw))
               (sid-raw (json-get obj "session_id"))
               (session-id (and (string? sid-raw) sid-raw))
               (ttl-raw (json-get obj "tool_ttl_ms"))
               (tool-ttl-ms (and (real? ttl-raw) (> ttl-raw 0)
                                 (inexact->exact (floor ttl-raw))))
               (to-raw (json-get obj "timeout_ms"))
               (timeout-ms (and (real? to-raw) (> to-raw 0) to-raw))
               (contract (parse-plan-contract (json-get obj "plan_contract")))
               (causal-ctx (json-get obj "causal_context"))
               (custom-rid (json-get obj "request_id"))
               (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
               (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                         custom-rid
                         (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
          (if (and (not stream?) (hash-table? causal-ctx))
            (let* ((ep (evolution-engine-epoch-snapshot evo-engine))
                   (_ (unless (hash-table? (json-get causal-ctx "producer_digest"))
                        (hash-put! causal-ctx "producer_digest" (json-get ep "producer_digest"))))
                   (cb (evidence-store-execute-or-bypass!
                         ev-store s.facts causal-ctx prompt-str max-toks run-live-decode-sync!))
                   (text (or (json-get cb "text") ""))
                   (n-gen (let ((v (json-get cb "thinking_tokens"))) (if (fixnum? v) v 0)))
                   (tier (or (json-get cb "selected_tier") "tier-full-cold"))
                   (_ (when (string=? tier "tier-bypass")
                        (atomic-fxbox-fetch-add! causal-bypass-hits 1 (memory-order relaxed))))
                   (reason (cond
                            ((string=? tier "tier-bypass") 'causal_bypass)
                            ((string=? tier "tier-decline") 'declined)
                            (else 'stop)))
                   (kont-meta (hash ("batch_invariant_0ulp" #t)
                                    ("epoch_id" (json-get ep "epoch_id"))
                                    ("producer_digest" (json-get ep "producer_digest"))
                                    ("causal_bypass" cb))))
              (write-completion-response! resp is-chat? req-id s.model-name
                                          reason text 0 n-gen kont-meta))
            (let-values (((spec-w spec-b ad-cut verify-logits? disable-sharing?) (parse-spec-options obj req-id)))
              (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream?
                                 ban-substr session-id tool-ttl-ms timeout-ms contract #f
                                 spec-w spec-b ad-cut verify-logits? disable-sharing?))))))

    (new-static-mux
      path: "/health" (new-closure-handler handle-health)
      path: "/v1/models" (new-closure-handler handle-models)
      path: "/metrics" (new-closure-handler handle-metrics)
      path: "/v1/sessions" (new-closure-handler handle-sessions)
      path: "/v1/facts" (new-closure-handler handle-facts)
      path: "/v1/facts/update" (new-closure-handler handle-facts-update)
      path: "/v1/writes" (new-closure-handler handle-writes)
      path: "/v1/writes/commit" (new-closure-handler handle-writes-commit)
      path: "/v1/graph/execute" (new-closure-handler handle-graph-execute)
      path: "/v1/graph/stats" (new-closure-handler handle-graph-stats)
      path: "/v1/chat/completions" (new-closure-handler (handle-generate #t))
      path: "/v1/completions" (new-closure-handler (handle-generate #f))
      path: "/v1/plan/generate" (new-closure-handler (handle-generate #t)))))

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
         (gpu-batch (fxmax max-batch prefill-chunk))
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
                 max-batch max-seq-len arena-blocks tpb prefill-chunk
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
           (_ (calibrate-hardware-wave-curve! st))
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
