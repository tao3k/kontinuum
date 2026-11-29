;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP OpenAI-Compatible HTTP/1.1 + SSE Inference Server
;;; built on Gerbil v0.19 `:std/net/http/server`, `:std/encoding/json`, and
;;; compiler-integrated typed structs/contracts (ADR-0005), featuring Step-Level
;;; Continuous Batching, 0-ULP Chunked Causal Prefill, Prefix-Extending Radix-TTL
;;; COW Sessions, Immediate Client-Disconnect Cancellation, Per-Request Timeouts,
;;; and In-Engine SRFI-226 Verified Tool-Plan Clause Rollback & Contextual 152k
;;; GPU Bitset Repair.
;;;
;;; Endpoints:
;;;   GET    /health               — Readiness, Metal GPU info, batch/context limits
;;;   GET    /v1/models            — Standard OpenAI model listing
;;;   GET    /metrics              — Live/peak COW KV slabs, copy bytes, RSS, repairs, counters
;;;   POST   /v1/chat/completions  — OpenAI Chat Completions (JSON & SSE `stream: true`)
;;;                                  + optional `"ban_substr"`, `"session_id"`, `"tool_ttl_ms"`, `"timeout_ms"`, `"plan_contract"`
;;;   POST   /v1/completions       — OpenAI Completions (JSON & SSE)
;;;   POST   /v1/plan/generate     — Verified Tool-Plan Generation with Transactional SSE & SRFI-226 Rollback
;;;   GET    /v1/facts             — Inspect live resident POO-indexed fact store & active dependents
;;;   POST   /v1/facts/update      — Mid-flight fact mutation & selective invalidation of dependent branches
;;;   DELETE /v1/facts             — Administrative reset of test facts (optional `?clear_writes=1`)
;;;   GET    /v1/writes            — List committed idempotent external tool-write receipts
;;;   POST   /v1/writes/commit     — Commit an idempotent external tool-write receipt (monotonic across rollback)
;;;   DELETE /v1/sessions          — Release all pinned Radix-TTL session COW handles cleanly

(import :std/control
        :std/sync/atomic
        :std/net/http/server
        (only-in :std/net/uri form-url-decode)
        (only-in :std/string/uuid uuid->string random-uuid)
        :std/net/url
        :std/time/timeout
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-owner.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./joint-scheduler.ss")
(export main)

(def %eff-serve-rollback (make-effect 'kont-serve-rollback))

(def (finish-req! (st : server-state) (req : gen-req) (reason : :symbol))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (fact-store-unbind-req! s.facts r.id)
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
        (req-push-event! r
          (cons 'done
                `((reason . ,reason)
                  (text . ,text)
                  (plen . ,r.plen)
                  (n-gen . ,n-gen)
                  (ttl-hit? . ,r.ttl-hit?)
                  (ttl-cached . ,r.ttl-cached)
                  (receipt-obj . ,receipt-obj))))))))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((now (now-ms))
          (tbl s.session-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sid (entry :- pinned-session))
          (when (or force-all? (>= now entry.expire-ms))
            (set! to-del (cons (cons sid entry.seq) to-del))))
        tbl)
      (for-each
        (lambda (pair)
          (c-kont-seq-release-all (cdr pair))
          (hash-remove! tbl (car pair)))
        to-del)
      (c-kont-radix-evict-lru s.radix (if force-all? (+ now 86400000) now) 256)
      (void))))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (reused (and r.session-id (hash-get s.session-seqs r.session-id))))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let ((can-reuse?
             (and reused
                  (using (ps reused :- pinned-session)
                    (and (< now ps.expire-ms)
                         (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0)
                         (let ((saved-len (vector-length ps.pvec)))
                           (and (fx<= saved-len r.plen)
                                (fx= (shared-prefix-len ps.pvec r.pvec) saved-len))))))))
        (if can-reuse?
          (using (ps reused :- pinned-session)
            (let* ((saved-len (vector-length ps.pvec))
                   (exact? (fx= saved-len r.plen))
                   (start-pos (if exact? (fxmax 0 (fx- saved-len 1)) saved-len)))
              (set! r.ttl-hit? #t)
              (set! r.ttl-cached start-pos)
              (set! r.seq (c-kont-seq-fork ps.seq))
              (set! r.prefill-pos start-pos)
              (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))))
          (begin
            (set! r.seq (c-kont-seq-create s.arena max-blks))
            (set! r.prefill-pos 0)))
        (bind-contract-watch-facts! s r)))))

(def (maybe-pin-radix-ttl! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.session-id r.tool-ttl-ms (fx> r.tool-ttl-ms 0) (not r.ttl-hit?) r.seq)
      (let ((bid (c-kont-seq-block-at r.seq 0)))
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
            (atomic-fxbox-fetch-add! s.ttl-pins 1 (memory-order relaxed))))))))

(def (save-clause-checkpoint! (st : server-state) (req : gen-req) (pos : :fixnum) (tok-id : :fixnum) (active-count : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((policy (choose-cut-policy s.joint-cut-mode
                                      (if r.contract #t #f)
                                      s.arena-blocks
                                      (c-kont-arena-live-blocks s.arena)
                                      active-count))
           ;; Always anchor the initial prompt cut so recovery remains valid;
           ;; subsequent mid-clause cuts honor the joint budget-aware keep/replay policy.
           (keep? (or (not r.ckpt-seq) (eq? policy 'keep))))
      (if (and keep? r.seq)
        (begin
          (when r.ckpt-seq
            (c-kont-seq-release-all r.ckpt-seq))
          (let* ((forked (c-kont-seq-fork r.seq))
                 (next-gen (fx+ r.cut-generation 1)))
            (set! r.ckpt-seq forked)
            (set! r.ckpt-step r.decode-step)
            (set! r.ckpt-pos pos)
            (set! r.ckpt-last-tok tok-id)
            (set! r.ckpt-gen-ids r.gen-ids)
            (set! r.cut-generation next-gen)
            ;; Capture the SRFI-226 delimited continuation AT the original clause extent!
            (set! r.ckpt-k (capture-clause-cut-k forked r.decode-step pos tok-id r.gen-ids next-gen))
            (atomic-fxbox-fetch-add! s.joint-cuts-kept 1 (memory-order relaxed))))
        (atomic-fxbox-fetch-add! s.joint-cuts-replayed 1 (memory-order relaxed))))))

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
      ;; 3. Resume extent-captured SRFI-226 clause continuation (or fallback handler)
      (let* ((t-rst0 (now-s))
             (next-gen (fx+ r.cut-generation 1))
             (bundle
              (if r.ckpt-k
                (resume-clause-cut-k r.ckpt-k next-gen)
                (with-handler
                  (((%eff-serve-rollback k payload)
                    (resume-multishot k (vector (c-kont-seq-fork payload)
                                                r.ckpt-step r.ckpt-pos r.ckpt-last-tok
                                                r.ckpt-gen-ids r.cut-generation next-gen)))
                   (return: (v) v))
                  (perform %eff-serve-rollback r.ckpt-seq))))
             (resumed (vector-ref bundle 0)))
        (set! r.restore-ms (+ r.restore-ms (* (- (now-s) t-rst0) 1000.0)))
        (set! r.seq resumed)
        (set! r.decode-step (vector-ref bundle 1))
        (set! r.last-tok (vector-ref bundle 3))
        (set! r.gen-ids (vector-ref bundle 4))
        (set! r.cut-generation next-gen)
        (set! r.rb-ckpt-step (vector-ref bundle 1))
        (set! r.rb-ckpt-gen-ids (vector-ref bundle 4))
        (set! r.prefill-pos (if (fx= (vector-ref bundle 1) 0) (fxmax 0 (fx- r.plen 1)) r.plen))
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
                    (let ((ticket (c-kont-metal-batch-submit-async s.mctx s.bctx-pf 1 0)))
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
          ;; Applies Exo-style `pack-decode-candidates` so shared-prefix families land in
          ;; contiguous 8-row Split-8 FlashGQA groups (0-ULP batch-invariant).
          (let ((stage-decode!
                 (lambda ((cands :- :list))
                   (when (pair? cands)
                     (let-values (((packed coalesced) (pack-decode-candidates cands s.prefix-pack?)))
                       (when (fx> coalesced 0)
                         (atomic-fxbox-fetch-add! s.prefix-packed-waves 1 (memory-order relaxed))
                         (atomic-fxbox-fetch-add! s.prefix-coalesced-rows coalesced (memory-order relaxed)))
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
                           packed)
                         (let* ((ow (reverse wave))
                                (wl (length ow)))
                           (when (fx> wl 0)
                             (set! ordered-wave ow)
                             (set! wlen wl)
                             (let ((ticket (c-kont-metal-batch-submit-async s.mctx s.bctx 1 1)))
                               (if ticket
                                 (set! dec-ticket ticket)
                                 (set! dec-submit-failed? #t)))))))))))

            ;; Step 4a: Overlap Slot 1 decode wave for all disjoint ready requests while Slot 0 runs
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
              (stage-decode! ready))

            ;; Step 3b: Retire Prefill Slot 0 FIRST (strict FIFO epoch order)
            (when pf-ticket
              (let ((ran-pf (c-kont-metal-batch-await s.mctx pf-ticket s.bctx-pf)))
                (using (rr pf-req :- gen-req)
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
              (let ((ran (if dec-ticket
                           (c-kont-metal-batch-await s.mctx dec-ticket s.bctx)
                           0)))
                (if (not (fx= ran wlen))
                  (for-each
                    (lambda (pair)
                      (let ((r (car pair)))
                        (set! active (remove-eq r active))
                        (finish-req! s r 'oom)))
                    ordered-wave)
                  (let res-loop ((idx 0 :- :fixnum) (ws ordered-wave :- :list))
                    (when (pair? ws)
                      (using (r (caar ws) :- gen-req)
                        (let* ((first-step? (cdar ws))
                               (nt (c-kont-batch-result-token s.bctx idx))
                               (contract r.contract))
                          (when first-step?
                            (set! r.prefill-pos r.plen)
                            (maybe-pin-radix-ttl! s r)
                            (when (and contract (not r.ckpt-seq))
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
                            (set! r.gen-ids (cons nt r.gen-ids))
                            (set! r.last-tok nt)
                            (set! r.decode-step (fx+ r.decode-step 1))
                            (let ((hit-len? (fx>= r.decode-step r.max-tokens))
                                  (piece (and (or r.stream? contract)
                                              (c-kont-tok-decode-piece s.tok nt))))
                              (when (and r.stream? piece)
                                (if contract
                                  ;; Transactional SSE: buffer tentative piece until commit boundary!
                                  (set! r.sse-buf (cons piece r.sse-buf))
                                  (req-push-event! r (cons 'token piece))))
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
                                      s r (fx+ r.plen r.decode-step -1) nt (length active))
                                    (when hit-len?
                                      (set! r.accepted? #t)
                                      (set! active (remove-eq r active))
                                      (finish-req! s r 'length))))))
                               (hit-len?
                                (set! active (remove-eq r active))
                                (finish-req! s r 'length))))))))
                      (res-loop (fx+ idx 1) (cdr ws)))))))))

        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))
        (loop)))))

(def (encode-prompt-safe! (st : server-state) (prompt-str : :string))
  => :vector
  (using (s st :- server-state)
    (mutex-lock! s.tok-mutex)
    (let ((res (with-catch
                 (lambda (e)
                   (mutex-unlock! s.tok-mutex)
                   (raise e))
                 (lambda () (encode-to-vector s.tok prompt-str)))))
      (mutex-unlock! s.tok-mutex)
      res)))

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
                        (contract :? plan-contract))
  => :void
  (using (s st :- server-state)
    (let* ((pvec (encode-prompt-safe! s prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms)))))
           (req (make-gen-req
                  req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
                  (fxmax 1 max-toks) ban-substr session-id tool-ttl-ms dl stream? contract
                  (make-atomic-fxbox 0)
                  #f #f #f '() 0 0 0 '() #f 0
                  #f 0 0 0 '() #f 0 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                  '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                  (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f)))
      (enqueue-request! s req)
      (if stream?
        (let ((writer (begin-sse-stream! resp)))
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
                      (write-sse-chunk! writer req-id (cdr ev))
                      (sloop))
                     ((eq? (car ev) 'done)
                      (let* ((info (cdr ev))
                             (reason (cdr (assq 'reason info)))
                             (receipt-obj (cdr (assq 'receipt-obj info))))
                        (when receipt-obj
                          (write-sse-meta-chunk!
                            writer req-id reason
                            (hash ("plan_verification" receipt-obj)
                                  ("batch_invariant_0ulp" #t))))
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
                     (ttl-hit? (cdr (assq 'ttl-hit? info)))
                     (ttl-cached (cdr (assq 'ttl-cached info)))
                     (receipt-obj (cdr (assq 'receipt-obj info)))
                     (kont-meta
                      (let ((ht (hash ("radix_ttl_hit" ttl-hit?)
                                      ("radix_ttl_cached_tokens" ttl-cached)
                                      ("batch_invariant_0ulp" #t))))
                        (when receipt-obj
                          (hash-put! ht "plan_verification" receipt-obj))
                        ht)))
                (write-completion-response! resp is-chat? req-id s.model-name
                                            reason text plen n-gen kont-meta)))
             (else (wait-done)))))))))

(def (make-http-router (st : server-state))
  => ServerMux
  (using (s st :- server-state)
    (def plan-owner (make-plan-owner s.facts))
    (def (handle-plans update?)
      (lambda ((req : Request) (resp : ResponseHandler))
        (def method (Request-method req))
        (def result
          (with-catch
           (lambda (_) (hash ("status" 400) ("body" (hash ("error" "invalid plan request")))))
           (lambda ()
             (cond
              ((string=? method "POST")
               (let (body (read-request-json req))
                 (if update?
                   (plan-owner-call plan-owner "update" (json-get body "plan_id") body)
                   (plan-owner-call plan-owner "create" (uuid->string (random-uuid)) body))))
              ((and (not update?) (member method '("GET" "DELETE")))
               (let* ((params (form-url-decode (or (URL-query (Request-url req)) "")))
                      (id (assoc "id" params))
                      (revision (assoc "revision" params))
                      (n (and revision (cdr revision) (string->number (cdr revision)))))
                 (if (and id (string? (cdr id))
                          (or (not revision) (and (exact-integer? n) (> n 0)
                                                  (string=? method "GET"))))
                   (plan-owner-call plan-owner (if (string=? method "GET") "read" "close")
                                    (cdr id) (if n (hash ("revision" n)) (hash)))
                   (hash ("status" 400) ("body" (hash ("error" "invalid plan id or revision")))))))
              (else (hash ("status" 405) ("body" (hash ("error" "unsupported method")))))))))
        (write-json-response! resp (status-code->status (hash-ref result "status"))
                              (hash-ref result "body"))))

    (def (handle-health (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK
        (hash ("status" "ok")
              ("engine" "kontinuum")
              ("http_stack" "gerbil-std-net-http-server")
              ("backend" "metal")
              ("device" (c-kont-metal-device-name))
              ("model" s.model-name)
              ("continuous_batching" #t)
              ("max_batch" s.max-batch)
              ("max_seq_len" s.max-seq-len)
              ("zero_copy_cow" #t)
              ("batch_invariant_0ulp" #t)
              ("async_metal_pipeline" #t)
              ("prefix_lineage_packing" s.prefix-pack?)
              ("joint_cut_policy" s.joint-cut-mode)
              ("extent_captured_continuations" #t))))

    (def (handle-models (_req : Request) (resp : ResponseHandler))
      => :void
      (write-json-response! resp OK
        (hash ("object" "list")
              ("data" (list (hash ("id" s.model-name)
                                  ("object" "model")
                                  ("owned_by" "kontinuum")))))))

    (def (handle-metrics (_req : Request) (resp : ResponseHandler))
      => :void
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
              ("semantic_bitset_guards" (atomic-fxbox-ref s.bitset-guards (memory-order acquire)))
              ("plan_repairs" (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
              ("sse_discarded_tokens" (atomic-fxbox-ref s.sse-discarded-t (memory-order acquire)))
              ("prefix_packed_waves" (atomic-fxbox-ref s.prefix-packed-waves (memory-order acquire)))
              ("prefix_coalesced_rows" (atomic-fxbox-ref s.prefix-coalesced-rows (memory-order acquire)))
              ("joint_cuts_kept" (atomic-fxbox-ref s.joint-cuts-kept (memory-order acquire)))
              ("joint_cuts_replayed" (atomic-fxbox-ref s.joint-cuts-replayed (memory-order acquire)))
              ("fact_mutations" (fact-store-mutation-count s.facts))
              ("selective_fact_invalidations" (fact-store-selective-invalidations s.facts))
              ("external_writes_committed" (fact-store-write-count s.facts))
              ("inflight_gpu_slots" (c-kont-metal-ctx-inflight-slots s.mctx))
              ("rss_kb" (c-kont-process-rss-kb))
              ("peak_rss_kb" (c-kont-process-peak-rss-kb)))))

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
               (fid (json-get obj "id"))
               (v-raw (json-get obj "valid"))
               (valid? (if (boolean? v-raw) v-raw #t))
               (p-raw (json-get obj "price"))
               (price (and (real? p-raw) p-raw))
               (l-raw (json-get obj "label"))
               (label (and (string? l-raw) l-raw)))
          (if (and (string? fid) (fx> (string-length fid) 0))
            (let ((res (fact-store-upsert! s.facts fid valid? price label)))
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
          (atomic-fxbox-set! s.clear-sessions? 1 (memory-order release))
          (mutex-lock! s.q-mutex)
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex)
          (write-json-response! resp OK (hash ("status" "sessions_clearing"))))
        (write-json-response! resp Method-Not-Allowed (hash ("error" "use DELETE /v1/sessions")))))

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
               (custom-rid (json-get obj "request_id"))
               (seq-n (atomic-fxbox-fetch-add! s.req-seq 1 (memory-order relaxed)))
               (req-id (if (and (string? custom-rid) (fx> (string-length custom-rid) 0))
                         custom-rid
                         (string-append "kont-" (number->string (now-ms)) "-" (number->string seq-n)))))
          (submit-and-serve! s resp is-chat? req-id prompt-str max-toks stream?
                             ban-substr session-id tool-ttl-ms timeout-ms contract))))

    (new-static-mux
      path: "/health" (new-closure-handler handle-health)
      path: "/v1/models" (new-closure-handler handle-models)
      path: "/metrics" (new-closure-handler handle-metrics)
      path: "/v1/sessions" (new-closure-handler handle-sessions)
      path: "/v1/facts" (new-closure-handler handle-facts)
      path: "/v1/facts/update" (new-closure-handler handle-facts-update)
      path: "/v1/writes" (new-closure-handler handle-writes)
      path: "/v1/writes/commit" (new-closure-handler handle-writes-commit)
      path: "/v1/chat/completions" (new-closure-handler (handle-generate #t))
      path: "/v1/completions" (new-closure-handler (handle-generate #f))
      path: "/v1/plans" (new-closure-handler (handle-plans #f))
      path: "/v1/plans/facts" (new-closure-handler (handle-plans #t))
      path: "/v1/plan/generate" (new-closure-handler (handle-generate #t)))))

(def (main . _args)
  (let* ((port-num (env-int "KONTINUUM_PORT" 8080))
         (model-dir (or (getenv "KONTINUUM_MODEL_DIR" #f) ".cache/models/Qwen2.5-0.5B-Instruct"))
         (use-q4? (equal? (getenv "KONTINUUM_QUANT" "q4") "q4"))
         (max-seq-len (env-int "KONTINUUM_MAX_SEQ_LEN" 4096))
         (max-batch (env-int "KONTINUUM_MAX_BATCH" 16))
         (tpb (env-int "KONTINUUM_TOKENS_PER_BLOCK" 16))
         (arena-blocks (env-int "KONTINUUM_ARENA_BLOCKS" 1024))
         (prefill-chunk (env-int "KONTINUUM_PREFILL_CHUNK" 64))
         (prefix-pack? (not (fx= (env-int "KONTINUUM_PREFIX_PACK" 1) 0)))
         (joint-cut-mode (or (getenv "KONTINUUM_JOINT_POLICY" #f) "auto"))
         (gpu-batch (fxmax max-batch prefill-chunk))
         (tok-path (string-append model-dir "/tokenizer.json"))
         (model-name (detect-model-name model-dir)))
    (unless (= (c-kont-metal-available) 1) (error "Metal GPU backend unavailable"))
    (displayln "=== Kontinuum Continuous-Batching True-SMP Metal Inference Server ===")
    (displayln "  Loading " model-name " (" (if use-q4? "Q4_0" "FP16") ") from " model-dir
               " | max_batch=" max-batch " prefill_chunk=" prefill-chunk " max_seq=" max-seq-len " arena_blocks=" arena-blocks " tpb=" tpb)
    (let* ((t0 (now-s))
           (tok (c-kont-tok-load tok-path))
           (model (if use-q4?
                    (c-kont-model-load-hf-dir-q4 model-dir tpb)
                    (c-kont-model-load-hf-dir model-dir tpb)))
           (digit-tbl (build-digit-token-table tok (c-kont-model-vocab-size model)))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (c-kont-arena-create arena-blocks kv-bytes))
           (mctx (c-kont-metal-ctx-create model arena gpu-batch max-seq-len))
           (bctx (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (bctx-pf (c-kont-batch-ctx-create model gpu-batch max-seq-len))
           (radix (c-kont-radix-create arena 256))
           (st (make-server-state
                 model-name model tok digit-tbl arena mctx bctx bctx-pf radix
                 max-batch max-seq-len arena-blocks tpb prefill-chunk
                 prefix-pack? joint-cut-mode
                 (make-hash-table)
                 (make-live-fact-store)
                 (make-mutex 'kont-tok)
                 (make-mutex 'kont-q) (make-condition-variable 'kont-q) '()
                 (make-atomic-fxbox 0) (make-atomic-fxbox 1)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                 (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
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
                 " (Gerbil :std/net/http/server + v0.19 Typed MOP) | GPU: " (c-kont-metal-device-name)
                 " | RSS: " (quotient (c-kont-process-rss-kb) 1024) " MB"
                 " | Loaded in " (inexact->exact (round (* (- (now-s) t0) 1000.0))) " ms")
      (force-output)
      (scheduler-loop! st))))
