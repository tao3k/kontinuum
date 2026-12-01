;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuous-Batching Metal GPU Scheduler Loop for `Server.http-gateway`:
;;;   - Double-buffered async Metal prefill/decode pipeline (Slot 0 / Slot 1)
;;;   - Exo-style prefix-lineage decode packing (`pack-decode-candidates`)
;;;   - Budget-aware joint cut admission (`choose-cut-policy`)
;;;   - Extent-captured clause continuations (`capture-clause-cut-k` / `resume-clause-cut-k`)
;;;   - Programmatic `submit-req-and-await!` for both HTTP routes and multi-branch trees.

(import :std/control
        :std/os/device
        :std/sync/atomic
        :std/sync/completion
        :std/time/timeout
        :kontinuum-substrate/ffi
        "../../kernel/tile-schedule/online-solver.ss"
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./joint-scheduler.ss"
        "./merge-contract.ss"
        "./plas-scheduler.ss")

(export scheduler-loop!
        encode-prompt-safe!
        make-pending-gen-req
        await-gen-req!
        submit-req-and-await!
        wake-scheduler!
        release-session-now!
        release-sessions-and-await!
        enqueue-live-session-releases!)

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
    (when (and r.stream? (not r.contract)
               (not (memq reason '(cancelled timeout oom)))
               (fx> (string-length r.stop-holdback) 0))
      (req-push-event! r (cons 'token r.stop-holdback))
      (set! r.stop-holdback ""))
    (let* ((ordered (reverse r.gen-ids))
           (n-gen (length ordered))
           (text (or r.stop-trimmed-text
                     (if r.stream? "" (decode-token-list s.tok ordered))))
           (tok-lps (reverse r.token-logprobs))
           (avg-lp (if (fx> n-gen 0) (fl/ r.sum-logprob (exact->inexact n-gen)) 0.0))
           (dfa-states (if r.dfa (c-kont-dfa-num-states r.dfa) 0))
           (dfa-accepted? (and r.dfa (fx>= r.dfa-state 0)
                               (= (c-kont-dfa-is-accept r.dfa r.dfa-state) 1)))
           (t-rel0 (now-s)))
      (maybe-pin-post-decode-ttl! s r ordered n-gen reason)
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
        (let ((done-ev
               (cons 'done
                     `((reason . ,reason)
                       (text . ,text)
                       (plen . ,r.plen)
                       (n-gen . ,n-gen)
                       (ttl-hit? . ,r.ttl-hit?)
                       (ttl-cached . ,r.ttl-cached)
                       (accepted? . ,r.accepted?)
                       (repairs . ,r.repairs-used)
                       (sum-logprob . ,r.sum-logprob)
                       (avg-logprob . ,avg-lp)
                       (token-logprobs . ,tok-lps)
                       (dfa-states . ,dfa-states)
                       (dfa-accepted? . ,dfa-accepted?)
                       (receipt-obj . ,receipt-obj))))
              (followers r.followers))
          (set! r.followers '())
          ;; Physical decode tokens are counted once for the single physical task.
          (atomic-fxbox-fetch-add! s.toks-generated n-gen (memory-order relaxed))
          (unless r.leader-detached?
            (cond
             ((eq? reason 'cancelled)
              (atomic-fxbox-fetch-add! s.reqs-cancelled 1 (memory-order relaxed)))
             ((eq? reason 'timeout)
              (atomic-fxbox-fetch-add! s.reqs-timed-out 1 (memory-order relaxed)))
             ((eq? reason 'oom)
              (atomic-fxbox-fetch-add! s.reqs-oom 1 (memory-order relaxed)))
             (else
              (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))))
            (unless r.stream?
              (atomic-fxbox-fetch-add! s.completion-fastpath-hits 1 (memory-order relaxed)))
            (req-push-event! r done-ev))
          ;; Store pure read-only completions into the bounded epoch-guarded result cache.
          (result-cache-store! s r reason text n-gen r.sum-logprob tok-lps)
          ;; Fan out the immutable completion result to all surviving coalesced followers.
          (for-each
            (lambda ((f :- gen-req))
              (cond
               ((eq? reason 'cancelled)
                (atomic-fxbox-fetch-add! s.reqs-cancelled 1 (memory-order relaxed)))
               ((eq? reason 'timeout)
                (atomic-fxbox-fetch-add! s.reqs-timed-out 1 (memory-order relaxed)))
               ((eq? reason 'oom)
                (atomic-fxbox-fetch-add! s.reqs-oom 1 (memory-order relaxed)))
               (else
                (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))))
              (unless f.stream?
                (atomic-fxbox-fetch-add! s.completion-fastpath-hits 1 (memory-order relaxed)))
              (req-push-event! f done-ev))
            followers))))))

;;; Single-writer scheduler handoff (`REQ-SINGLE-WRITER-LIVE-RECLAIM`):
;;; HTTP/Actor threads NEVER touch `s.session-seqs` or `s.radix` directly; they enqueue
;;; invalidated session IDs under `s.q-mutex` and wake the GPU scheduler thread,
;;; which drains them at the post-wave safe point while C11 COW refcounts protect
;;; any in-flight Metal request forks and surviving shared-prefix sessions.
(def (enqueue-live-session-releases! (st : server-state) (sids : :list))
  => :void
  (when (pair? sids)
    (using (s st :- server-state)
      (mutex-lock! s.q-mutex)
      (for-each
        (lambda (sid)
          (when (and (string? sid) (fx> (string-length sid) 0))
            (set! s.pending-session-releases (cons sid s.pending-session-releases))))
        sids)
      (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release))
      (condition-variable-signal! s.q-cv)
      (mutex-unlock! s.q-mutex))))

;;; Zero-sleep lock-free `:std/sync/completion` single-writer session reclaim receipt
;;; (`REQ-PHASE15-GERBIL-ACTOR-GAMBIT-SMP`): eliminates `thread-sleep! 0.005` and
;;; cross-thread `s.session-seqs` reads completely.
(def (release-sessions-and-await! (st : server-state) (sids : :list))
  => :void
  (when (pair? sids)
    (using (s st :- server-state)
      (let ((compl (make-completion 'session-reclaim)))
        (mutex-lock! s.q-mutex)
        (for-each
          (lambda (sid)
            (when (and (string? sid) (fx> (string-length sid) 0))
              (set! s.pending-session-releases (cons sid s.pending-session-releases))))
          sids)
        (set! s.pending-release-waiters (cons compl s.pending-release-waiters))
        (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release))
        (condition-variable-signal! s.q-cv)
        (mutex-unlock! s.q-mutex)
        (completion-wait! compl)
        (void)))))

(def (release-session-now! (st : server-state) (sid : :string))
  => :void
  (enqueue-live-session-releases! st (list sid)))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (direct-sid (or (and r.session-id (hash-get s.session-seqs r.session-id) r.session-id)
                           (and r.parent-session-id (hash-get s.session-seqs r.parent-session-id) r.parent-session-id)))
           (direct-reused (and direct-sid (hash-get s.session-seqs direct-sid))))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let-values (((reused reused-sid shared-len cross-tenant?)
                    (if direct-reused
                      (using (ps direct-reused :- pinned-session)
                        (if (and (< now ps.expire-ms)
                                 (or (and ps.seq (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))
                                     ps.offloaded))
                          (values direct-reused direct-sid (shared-prefix-len ps.pvec r.pvec) #f)
                          (let-values (((ct-ps ct-len) (find-cross-tenant-session s r now)))
                            (values ct-ps #f ct-len (if ct-ps #t #f)))))
                      (let-values (((ct-ps ct-len) (find-cross-tenant-session s r now)))
                        (values ct-ps #f ct-len (if ct-ps #t #f))))))
        ;; Proactively offload oldest idle HBM sessions to Host DRAM under arena pressure
        ;; so incoming requests and restored sessions never OOM.
        (let* ((start-pos (fxmin shared-len (fxmax 0 (fx- r.plen 1))))
               (tail-toks (fx+ (fxmax 1 (fx- r.plen start-pos)) r.max-tokens))
               (est-blks (fx+ (fxquotient (fx+ tail-toks s.tokens-per-block -1) s.tokens-per-block) 2)))
          (offload-idle-sessions-for-headroom! s est-blks (or reused-sid r.session-id r.parent-session-id))
          (let ((hbm-seq (and reused (fx> start-pos 0)
                              (ensure-session-hbm-resident! s reused-sid reused max-blks now))))
            (if hbm-seq
              (begin
                (set! r.ttl-hit? #t)
                (set! r.ttl-cached start-pos)
                (set! r.seq (c-kont-seq-fork hbm-seq))
                (set! r.prefill-pos start-pos)
                (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                (when cross-tenant?
                  (atomic-fxbox-fetch-add! s.cross-tenant-hits 1 (memory-order relaxed))))
              (begin
                (set! r.seq (c-kont-seq-create s.arena max-blks))
                (set! r.prefill-pos 0))))
          (bind-contract-watch-facts! s r))))))

(def (save-clause-checkpoint! (st : server-state) (req : gen-req) (pos : :fixnum) (tok-id : :fixnum) (active-count : :fixnum))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((clause-toks (fxmax 16 (fx+ r.plen r.decode-step)))
           (plan (choose-cut-plan
                   s.joint-cut-mode
                   (if r.contract #t #f)
                   (c-kont-exec-backend-name s.ectx)
                   s.arena-blocks
                   (c-kont-arena-live-blocks s.arena)
                   clause-toks
                   s.tokens-per-block
                   active-count
                   (c-kont-exec-ctx-inflight-slots s.ectx)
                   (live-prefill-us-per-tok s)
                   (live-decode-us-per-wave s)
                   s.prefill-chunk
                   (online-exec-plan-pack-group-width s.exec-plan)))
           (policy (online-exec-plan-cut-policy plan))
           (dw (online-exec-plan-dispatch-width plan))
           (saved-us (online-exec-plan-estimated-saved-us plan))
           (keep? (or (not r.ckpt-seq) (eq? policy 'keep))))
      (atomic-fxbox-fetch-add! s.solver-invocations 1 (memory-order relaxed))
      (cond
       ((eq? dw 'paired)
        (atomic-fxbox-fetch-add! s.solver-paired-decisions 1 (memory-order relaxed)))
       ((eq? dw 'wait-paired)
        (atomic-fxbox-fetch-add! s.solver-wait-decisions 1 (memory-order relaxed)))
       (else
        (atomic-fxbox-fetch-add! s.solver-serial-decisions 1 (memory-order relaxed))))
      (when (fx> saved-us 0)
        (atomic-fxbox-fetch-add! s.solver-saved-us (fxmin saved-us 10000000) (memory-order relaxed)))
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
            (set! r.ckpt-dfa-state r.dfa-state)
            (set! r.cut-generation next-gen)
            (set! r.ckpt-k (capture-clause-cut-k forked r.decode-step pos tok-id r.gen-ids next-gen))
            (atomic-fxbox-fetch-add! s.joint-cuts-kept 1 (memory-order relaxed))))
        (atomic-fxbox-fetch-add! s.joint-cuts-replayed 1 (memory-order relaxed))))))

(def (effective-step-bitset! (st : server-state) (req : gen-req))
  => (Maybe :foreign)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (base-bs
            (if (null? r.repair-rules)
              r.bitset
              (let* ((tail (decode-token-list s.tok (take-recent-ids r.gen-ids 16)))
                     (banned-digits (compute-contextual-banned-digits r.repair-rules tail)))
                (if (null? banned-digits)
                  r.bitset
                  (let ((sbs (or r.step-bitset
                                 (let ((created (c-kont-bitset-create V)))
                                   (set! r.step-bitset created)
                                   created))))
                    (apply-contextual-digit-mask! sbs r.bitset s.digit-table banned-digits)))))))
      (if (and r.dfa (fx>= r.dfa-state 0))
        (let ((dfa-bs (c-kont-dfa-get-state-mask r.dfa s.tok V r.dfa-state)))
          (atomic-fxbox-fetch-add! s.dfa-masked-steps 1 (memory-order relaxed))
          (if (and dfa-bs base-bs)
            (let ((sbs (or r.step-bitset
                           (let ((created (c-kont-bitset-create V)))
                             (set! r.step-bitset created)
                             created))))
              (c-kont-bitset-intersect sbs dfa-bs base-bs)
              sbs)
            (or dfa-bs base-bs)))
        base-bs))))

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
      (discard-sse-buf! s r)
      (fact-store-unbind-req! s.facts r.id)
      (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order release))
      (apply-repair-constraints! s r violation)
      (let ((t-rel0 (now-s)))
        (when r.seq (c-kont-seq-release-all r.seq))
        (set! r.release-ms (+ r.release-ms (* (- (now-s) t-rel0) 1000.0))))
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
        (set! r.dfa-state r.ckpt-dfa-state)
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

(def %gpu-wake-timeout (IOTimeout 1.0))
(def %gpu-wake-buf (make-u8vector 64))

(def (%drain-wake-pipe! wake-dev (buf : :u8vector))
  => :void
  (let lp ()
    (let ((n (device-read wake-dev buf 0 (u8vector-length buf))))
      (when (and (fixnum? n) (fx> n 0))
        (lp)))))

;;; Event-driven hardware-fence -> Gambit SMP native `##wait-for-io!` wakeup
;;; (`ActorSmpZeroSleepWakeup.lean` & `actor_smp_event_wakeup.qnt`):
;;; ZERO `thread-sleep!` polling, ZERO C-blocking GC safepoint stalls, ~47 us wakeup.
(def (await-exec-ticket-coop! (st : server-state) ticket (bctx : :foreign))
  => :fixnum
  (using (s st :- server-state)
    (let ((ectx s.ectx)
          (wdev s.wake-dev)
          (wbuf %gpu-wake-buf))
      (let wait ()
        (when (fx= (c-kont-exec-ticket-status ectx ticket) 1)
          (if wdev
            (begin
              ;; Proved lost-wakeup-free order: drain stale bytes BEFORE acquire-recheck.
              (%drain-wake-pipe! wdev wbuf)
              (when (fx= (c-kont-exec-ticket-status ectx ticket) 1)
                (device-wait-input! wdev %gpu-wake-timeout)
                (atomic-fxbox-fetch-add! s.io-wake-events 1 (memory-order relaxed))
                (%drain-wake-pipe! wdev wbuf)))
            (thread-yield!))
          (wait)))
      (c-kont-exec-batch-await ectx ticket bctx))))

(def (scheduler-loop! (st : server-state))
  => :void
  (using (s st :- server-state)
    (let ((active '())
          (prefill-rr 0)
          (eos (c-kont-tok-eos-id s.tok)))
      (let loop ()
        (mutex-lock! s.q-mutex)
        (when (and (null? active)
                   (null? s.pending-reqs)
                   (null? s.pending-session-releases)
                   (null? s.pending-release-waiters)
                   (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                   (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
          (mutex-unlock! s.q-mutex s.q-cv)
          (mutex-lock! s.q-mutex))
        (let ((force-clear? (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0))
              (pending-rel s.pending-session-releases)
              (pending-waiters s.pending-release-waiters))
          (when (pair? pending-rel)
            (set! s.pending-session-releases '()))
          (when (pair? pending-waiters)
            (set! s.pending-release-waiters '()))
          (when force-clear?
            (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release)))
          (atomic-fxbox-set! s.sweep-needed? 0 (memory-order release))
          ;; Single-writer drain of enqueued zombie-KV releases before sweep:
          (for-each
            (lambda ((sid :- :string))
              (let ((entry (hash-get s.session-seqs sid)))
                (when entry
                  (using (ps entry :- pinned-session)
                    (when (> ps.expire-ms 0)
                      (set! ps.expire-ms 0)
                      (atomic-fxbox-fetch-add! s.proactive-zombie-releases 1 (memory-order relaxed)))))))
            pending-rel)
          (sweep-expired-sessions! s force-clear?)
          ;; Resolve zero-sleep single-writer reclaim completions immediately post-sweep:
          (when (pair? pending-waiters)
            (for-each
              (lambda ((c :- Completion))
                (completion-try-post! c #t)
                (atomic-fxbox-fetch-add! s.zero-sleep-reclaims 1 (memory-order relaxed)))
              pending-waiters)))
        (let* ((now (now-ms))
               (now-sec (now-s))
               (plas? (string=? s.admission-policy "plas"))
               (fifo-rem s.pending-reqs)
               (ordered-pending (order-pending-for-admission s s.pending-reqs now-sec))
               (still-pending '()))
          (for-each
            (lambda ((r :- gen-req))
              (let ((dl r.deadline-ms))
                (cond
                 ((req-cancelled-now? r)
                  (set! fifo-rem (remove-eq r fifo-rem))
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'cancelled))
                 ((and dl (>= now dl))
                  (set! fifo-rem (remove-eq r fifo-rem))
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'timeout))
                 ((fx>= r.plen s.max-seq-len)
                  (set! fifo-rem (remove-eq r fifo-rem))
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (finish-req! s r 'oom))
                 ((in-flight-pin-leader? active s.session-seqs s.cross-tenant-dedup? r)
                  (atomic-fxbox-fetch-add! s.single-flight-defers 1 (memory-order relaxed))
                  (set! still-pending (append still-pending (list r))))
                 ((let ((cached (result-cache-lookup s r now)))
                    (if cached
                      (begin
                        (set! fifo-rem (remove-eq r fifo-rem))
                        (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                        (record-queue-wait! s r)
                        (finish-from-result-cache! s r cached)
                        #t)
                      #f))
                  (void))
                 ((let ((leader (find-coalesce-leader active s.cross-tenant-dedup? r)))
                    (if leader
                      (begin
                        (set! fifo-rem (remove-eq r fifo-rem))
                        (using (lo leader :- gen-req)
                          (set! lo.followers (append lo.followers (list r))))
                        (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                        (record-queue-wait! s r)
                        (atomic-fxbox-fetch-add! s.single-flight-coalesced 1 (memory-order relaxed))
                        #t)
                      #f))
                  (void))
                 ((can-admit-with-fastlane? s r (length active) now-sec)
                  (when (and plas?
                             (fx> s.short-reserve-slots 0)
                             (fx>= (length active) (fx- s.max-batch s.short-reserve-slots)))
                    (atomic-fxbox-fetch-add! s.fastlane-admissions 1 (memory-order relaxed)))
                  (when (and plas? (pair? fifo-rem) (not (eq? r (car fifo-rem))))
                    (atomic-fxbox-fetch-add! s.plas-reorders 1 (memory-order relaxed)))
                  (set! fifo-rem (remove-eq r fifo-rem))
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (record-queue-wait! s r)
                  (admit-req! s r)
                  (set! active (append active (list r))))
                 (else
                  (set! still-pending (append still-pending (list r)))))))
            ordered-pending)
          (set! s.pending-reqs still-pending))
        (mutex-unlock! s.q-mutex)

        (let ((now (now-ms))
              (survivors '()))
          (for-each
            (lambda ((r :- gen-req))
              (if (not (sweep-req-consumers! s r now))
                (finish-req! s r (if (and r.deadline-ms (>= now r.deadline-ms) (not (req-cancelled-now? r)))
                                   'timeout
                                   'cancelled))
                (begin
                  (let ((inv (req-consume-fact-invalidation! r)))
                    (when (and inv r.contract)
                      (set! r.fact-inv-count (fx+ r.fact-inv-count 1))
                      (if (and r.ckpt-seq
                               (fx< r.repairs-used (plan-contract-max-repairs r.contract)))
                        (trigger-plan-rollback! s r inv)
                        (begin
                          (fact-store-unbind-req! s.facts r.id)
                          (apply-repair-constraints! s r inv)))))
                  (set! survivors (cons r survivors)))))
            active)
          (set! active (reverse survivors)))
        (atomic-fxbox-set! s.active-reqs (length active) (memory-order release))

        (let* ((prefillers (let lp ((xs active :- :list) (acc '() :- :list))
                             => :list
                             (if (null? xs) (reverse acc)
                               (using (r (car xs) :- gen-req)
                                 (lp (cdr xs)
                                     (if (fx< r.prefill-pos (fx- r.plen 1))
                                       (cons r acc)
                                       acc))))))
               (pf-items '())
               (pf-reqs '())
               (pf-total 0)
               (pf-ticket #f)
               (ordered-wave '())
               (wlen 0)
               (dec-ticket #f)
               (dec-submit-failed? #f))
          ;; Multi-sequence coalesced suffix prefill packing: pack multiple
          ;; COW-hit sibling branches up to `s.prefill-chunk` rows into ONE
          ;; Metal prefill wave instead of 1 sequence per weight sweep.
          ;; Under PLAS, order active prefillers Shortest-Remaining-Prefill-First
          ;; (SRPF; Lean Theorem 13) so short interactive requests and COW-hit
          ;; branches finish prefill in 1 wave while remaining budget fills monoliths.
          (when (pair? prefillers)
            (let* ((plas-pf? (string=? s.admission-policy "plas"))
                   (ordered-pf (if plas-pf?
                                 (order-prefillers-srpf s prefillers)
                                 prefillers))
                   (npf (length ordered-pf))
                   (start-idx (if plas-pf? 0 (modulo prefill-rr npf))))
              (unless plas-pf?
                (set! prefill-rr (fx+ prefill-rr 1)))
              (c-kont-batch-reset s.bctx-pf)
              (let pack-pf ((k 0 :- :fixnum) (budget s.prefill-chunk :- :fixnum))
                (when (and (fx< k npf) (fx> budget 0))
                  (let ((r (list-ref ordered-pf (if plas-pf? k (modulo (fx+ start-idx k) npf)))))
                    (using (rr r :- gen-req)
                      (let* ((ppos rr.prefill-pos)
                             (rem (fx- (fx- rr.plen 1) ppos))
                             (cnt (fxmin budget rem)))
                        (if (and (fx> cnt 0) rr.seq)
                          (begin
                            (let fill ((i 0 :- :fixnum))
                              (when (fx< i cnt)
                                (c-kont-batch-push-unmasked
                                  s.bctx-pf rr.seq (fx+ ppos i) (vector-ref rr.pvec (fx+ ppos i)))
                                (fill (fx+ i 1))))
                            (set! pf-items (cons (list r ppos cnt) pf-items))
                            (set! pf-reqs (cons r pf-reqs))
                            (set! pf-total (fx+ pf-total cnt))
                            (pack-pf (fx+ k 1) (fx- budget cnt)))
                          (pack-pf (fx+ k 1) budget)))))))
              (set! pf-items (reverse pf-items))
              (when (fx> pf-total 0)
                (let ((ticket (c-kont-exec-batch-submit-async s.ectx s.bctx-pf s.deterministic-gemm 0)))
                  (if ticket
                    (set! pf-ticket ticket)
                    (begin
                      (for-each
                        (lambda (item)
                          (let ((r (car item)))
                            (set! active (remove-eq r active))
                            (finish-req! s r 'oom)))
                        pf-items)
                      (set! pf-items '())
                      (set! pf-reqs '())))))))

          (let ((stage-decode!
                 (lambda ((cands :- :list))
                   (when (pair? cands)
                     (let-values (((packed coalesced)
                                   (pack-decode-candidates
                                     cands s.prefix-pack?
                                     (online-exec-plan-pack-group-width s.exec-plan))))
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
                                   (using (sc r.scfg :- sample-cfg)
                                     (if bs
                                       (c-kont-batch-push-sampled
                                         s.bctx r.seq pos in-tok bs
                                         sc.temperature sc.top-p sc.top-k sc.seed)
                                       (c-kont-batch-push-unmasked-sampled
                                         s.bctx r.seq pos in-tok
                                         sc.temperature sc.top-p sc.top-k sc.seed)))
                                   (set! wave (cons (cons r first-step?) wave))))))
                           packed)
                         (let* ((ow (reverse wave))
                                (wl (length ow)))
                           (when (fx> wl 0)
                             (set! ordered-wave ow)
                             (set! wlen wl)
                             (let ((ticket (c-kont-exec-batch-submit-async s.ectx s.bctx s.deterministic-gemm 1)))
                               (if ticket
                                 (set! dec-ticket ticket)
                                 (set! dec-submit-failed? #t)))))))))))

            (let ((ready (let lp ((xs active :- :list) (acc '() :- :list))
                           => :list
                           (if (null? xs) (reverse acc)
                             (let ((r (car xs)))
                               (using (rr r :- gen-req)
                                 (lp (cdr xs)
                                     (if (and (not (memq r pf-reqs))
                                              (fx>= rr.prefill-pos (fx- rr.plen 1)))
                                       (cons r acc)
                                       acc))))))))
              (stage-decode! ready))

            (when pf-ticket
              (let* ((t-pf0 (now-s))
                     (ran-pf (await-exec-ticket-coop! s pf-ticket s.bctx-pf))
                     (pf-us (inexact->exact (round (* (- (now-s) t-pf0) 1000000.0)))))
                (atomic-fxbox-fetch-add! s.prefill-waves 1 (memory-order relaxed))
                (atomic-fxbox-fetch-add! s.prefill-tokens (fxmax 0 ran-pf) (memory-order relaxed))
                (atomic-fxbox-fetch-add! s.prefill-us (fxmax 0 pf-us) (memory-order relaxed))
                (if (fx= ran-pf pf-total)
                  (for-each
                    (lambda (item)
                      (using (rr (car item) :- gen-req)
                        (set! rr.prefill-pos (fx+ (cadr item) (caddr item)))))
                    pf-items)
                  (for-each
                    (lambda (item)
                      (let ((r (car item)))
                        (set! active (remove-eq r active))
                        (finish-req! s r 'oom)))
                    pf-items))))

            (when (and (pair? pf-items) (not dec-ticket) (not dec-submit-failed?))
              (let ((newly-ready
                     (let lp ((xs pf-items) (acc '()))
                       (if (null? xs)
                         (reverse acc)
                         (let ((r (caar xs)))
                           (using (rr r :- gen-req)
                             (lp (cdr xs)
                                 (if (and (memq r active)
                                          (fx>= rr.prefill-pos (fx- rr.plen 1)))
                                   (cons r acc)
                                   acc))))))))
                (when (pair? newly-ready)
                  (stage-decode! newly-ready))))

            (when (or dec-ticket dec-submit-failed?)
              (let* ((t-dec0 (now-s))
                     (ran (if dec-ticket
                            (await-exec-ticket-coop! s dec-ticket s.bctx)
                            0))
                     (dec-us (if dec-ticket
                               (inexact->exact (round (* (- (now-s) t-dec0) 1000000.0)))
                               0)))
                (when dec-ticket
                  (atomic-fxbox-fetch-add! s.decode-waves 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.decode-us (fxmax 0 dec-us) (memory-order relaxed)))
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
                               (tok-lp (c-kont-batch-result-logprob s.bctx idx))
                               (contract r.contract))
                          (when first-step?
                            (set! r.prefill-pos r.plen)
                            (atomic-fxbox-fetch-add! s.prefill-tokens 1 (memory-order relaxed))
                            (maybe-pin-radix-ttl! s r)
                            (when (and contract (not r.ckpt-seq))
                              (save-clause-checkpoint! s r (fx- r.plen 1)
                                                       (vector-ref r.pvec (fx- r.plen 1))
                                                       (length active))))
                          (when r.in-repair?
                            (set! r.recompute-toks (fx+ r.recompute-toks 1)))
                          (cond
                           ((not (sweep-req-consumers! s r (now-ms)))
                            (set! active (remove-eq r active))
                            (finish-req! s r
                              (if (and r.deadline-ms (>= (now-ms) r.deadline-ms) (not (req-cancelled-now? r)))
                                'timeout
                                'cancelled)))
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
                            (when (and r.dfa (fx>= r.dfa-state 0))
                              (set! r.dfa-state (c-kont-dfa-step-token r.dfa s.tok r.dfa-state nt)))
                            (set! r.sum-logprob (fl+ r.sum-logprob tok-lp))
                            (when (sample-cfg-return-logprobs? r.scfg)
                              (set! r.token-logprobs (cons tok-lp r.token-logprobs)))
                            (let* ((hit-len? (fx>= r.decode-step r.max-tokens))
                                   (stops (sample-cfg-stop-seqs r.scfg))
                                   (stream-stop? (and r.stream? (not contract) (pair? stops)))
                                   (piece (and (or r.stream? contract)
                                               (c-kont-tok-decode-piece s.tok nt)))
                                   (stop-cut
                                    (cond
                                     (stream-stop?
                                      (let* ((comb (string-append r.stop-holdback (or piece "")))
                                             (m (find-stop-seq-match comb stops)))
                                        (if m
                                          (begin
                                            (when (fx> (car m) 0)
                                              (req-push-event! r (cons 'token (substring comb 0 (car m)))))
                                            (set! r.stop-holdback "")
                                            (set! r.matched-stop (cdr m))
                                            (cons (car m) comb))
                                          (let* ((clen (string-length comb))
                                                 (keep (fxmin clen (fxmax 0 (fx- (max-stop-seq-len stops) 1))))
                                                 (emit-len (fx- clen keep)))
                                            (when (fx> emit-len 0)
                                              (req-push-event! r (cons 'token (substring comb 0 emit-len))))
                                            (set! r.stop-holdback (substring comb emit-len clen))
                                            #f))))
                                     ((pair? stops)
                                      (let* ((cur-txt (decode-token-list s.tok (reverse r.gen-ids)))
                                             (m (find-stop-seq-match cur-txt stops)))
                                        (if m
                                          (begin
                                            (set! r.matched-stop (cdr m))
                                            (cons (car m) cur-txt))
                                          #f)))
                                     (else #f))))
                              (when (and r.stream? piece (not stream-stop?) (not stop-cut))
                                (if contract
                                  (set! r.sse-buf (cons piece r.sse-buf))
                                  (req-push-event! r (cons 'token piece))))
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
                               (stop-cut
                                (unless stream-stop?
                                  (set! r.stop-trimmed-text (substring (cdr stop-cut) 0 (car stop-cut))))
                                (set! active (remove-eq r active))
                                (finish-req! s r 'stop))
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

(def (make-pending-gen-req (st : server-state)
                           (req-id : :string)
                           (prompt-str : :string)
                           (max-toks : :fixnum)
                           (stream? : :boolean)
                           (ban-substr :? :string)
                           (session-id :? :string)
                           (tool-ttl-ms :? :fixnum)
                           (timeout-ms :? :real)
                           (contract :? plan-contract)
                           (parent-session-id #f)
                           (scfg default-sample-cfg))
  => gen-req
  (using (s st :- server-state)
    (let* ((eff-scfg (or scfg default-sample-cfg))
           (pvec (encode-prompt-safe! s prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms))))))
      (let-values (((dfa dfa-owned?) (resolve-or-compile-dfa! s (sample-cfg-rf-spec eff-scfg))))
        (let ((dfa-start (if dfa (c-kont-dfa-start-state dfa) -1)))
          (make-gen-req
            req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
            (fxmax 1 max-toks) ban-substr session-id parent-session-id tool-ttl-ms dl stream? contract
            (make-atomic-fxbox 0)
            #f #f #f '() 0 0 0 '() #f 0
            #f 0 0 0 '() #f 0 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
            '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
            (fact-store-epoch s.facts) '() #f 0.0
            eff-scfg 0.0 '() #f "" #f dfa dfa-owned? dfa-start dfa-start
            (make-completion 'gen-req-done)
            (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f))))))

(def (wake-scheduler! (st : server-state))
  => :void
  (using (s st :- server-state)
    (mutex-lock! s.q-mutex)
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

(def (await-gen-req! (req : gen-req))
  (let wait-done ()
    (let ((ev (req-pop-event! req)))
      (cond
       ((not ev)
        `((reason . aborted) (text . "") (plen . 0) (n-gen . 0)
          (ttl-hit? . #f) (ttl-cached . 0) (accepted? . #f)
          (repairs . 0) (sum-logprob . 0.0) (avg-logprob . 0.0)
          (token-logprobs . ()) (receipt-obj . #f)))
       ((eq? (car ev) 'done)
        (cdr ev))
       (else (wait-done))))))

;;; Programmatic non-streaming submission used by multi-branch tree orchestration.
(def (submit-req-and-await! (st : server-state)
                            (req-id : :string)
                            (prompt-str : :string)
                            (max-toks : :fixnum)
                            (ban-substr :? :string)
                            (session-id :? :string)
                            (tool-ttl-ms :? :fixnum)
                            (timeout-ms :? :real)
                            (contract :? plan-contract)
                            (parent-session-id #f)
                            (scfg default-sample-cfg))
  (let ((req (make-pending-gen-req st req-id prompt-str max-toks #f
                                   ban-substr session-id tool-ttl-ms timeout-ms contract
                                   parent-session-id scfg)))
    (enqueue-request! st req)
    (await-gen-req! req)))
