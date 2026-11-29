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
        :std/sync/atomic
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss"
        "./serve-types.ss"
        "./joint-scheduler.ss")

(export scheduler-loop!
        encode-prompt-safe!
        make-pending-gen-req
        await-gen-req!
        submit-req-and-await!
        wake-scheduler!
        release-session-now!)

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
            (req-push-event! r done-ev))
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
              (req-push-event! f done-ev))
            followers))))))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((now (now-ms))
          (tbl s.session-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sid (entry :- pinned-session))
          (when (or force-all? (>= now entry.expire-ms))
            (set! to-del (cons (cons sid entry) to-del))))
        tbl)
      (for-each
        (lambda (pair)
          (let ((sid (car pair))
                (entry (cdr pair)))
            (using (ps entry :- pinned-session)
              (c-kont-seq-release-all ps.seq)
              (when (or force-all? (= ps.expire-ms 0))
                (let ((shared? #f))
                  (hash-for-each
                    (lambda (other-sid (other :- pinned-session))
                      (when (and (not (equal? other-sid sid))
                                 (= other.phash ps.phash))
                        (set! shared? #t)))
                    tbl)
                  (unless shared?
                    (c-kont-radix-release s.radix ps.phash))))
              (hash-remove! tbl sid))))
        to-del)
      (c-kont-radix-evict-lru s.radix (if force-all? (+ now 86400000) now) 256)
      (void))))

(def (release-session-now! (st : server-state) (sid : :string))
  => :void
  (using (s st :- server-state)
    (mutex-lock! s.q-mutex)
    (let ((entry (hash-get s.session-seqs sid)))
      (when entry
        (using (ps entry :- pinned-session)
          (set! ps.expire-ms 0))))
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

(def (req-uses-live-facts? (r : gen-req))
  => :boolean
  (using (rr r :- gen-req)
    (if (and rr.contract (plan-contract-use-live-facts? rr.contract)) #t #f)))

;;; Continuation Execution Tree Merge Contract (RFC 0002 Section 7):
;;; Cross-tenant COW prefix sharing is permitted ONLY when:
;;;   1. `s.cross-tenant-dedup?` is enabled,
;;;   2. The pinned entry is still live in both session map and radix cache,
;;;   3. Exact prefix token equality holds for >= 1 full KV block (`tokens-per-block`),
;;;   4. If the incoming request depends on live facts, its current `fact-epoch`
;;;      matches the pinned session's `ps.fact-epoch` (preventing cross-epoch merges).
(def (find-cross-tenant-session (st : server-state) (req : gen-req) (now : :integer))
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (not s.cross-tenant-dedup?)
      (values #f 0)
      (let ((best-ps #f)
            (best-len 0)
            (live-facts? (req-uses-live-facts? r))
            (cur-epoch (fact-store-epoch s.facts)))
        (hash-for-each
          (lambda (_sid (ps :- pinned-session))
            (when (and (< now ps.expire-ms)
                       (or (not live-facts?) (= ps.fact-epoch cur-epoch))
                       (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))
              (let ((slen (shared-prefix-len ps.pvec r.pvec)))
                (when (and (fx>= slen s.tokens-per-block) (fx> slen best-len))
                  (set! best-len slen)
                  (set! best-ps ps)))))
          s.session-seqs)
        (values best-ps best-len)))))

;;; Single-Flight In-Flight Pin-Leader Deduplication Contract:
;;; Defers a duplicate root pin waiter ONLY when `dedup?` is enabled, the
;;; in-flight leader is uncancelled, token vectors match bit-for-bit (guarding
;;; against hash collisions), and effect/guard classes (`ban-substr`, live-facts)
;;; are compatible.
(def (in-flight-pin-leader? (active : :list) (session-seqs :~ hash-table?) (dedup? : :boolean) (r : gen-req))
  => :boolean
  (using (rr r :- gen-req)
    (if (and dedup?
             rr.session-id
             (not (hash-get session-seqs rr.session-id))
             (fx>= rr.plen 32))
      (let ((rr-lf? (req-uses-live-facts? rr)))
        (let lp ((xs active))
          (if (null? xs)
            #f
            (using (o (car xs) :- gen-req)
              (if (and o.session-id
                       (not (req-cancelled-now? o))
                       (not (hash-get session-seqs o.session-id))
                       (= o.phash rr.phash)
                       (fx= o.plen rr.plen)
                       (fx= (shared-prefix-len o.pvec rr.pvec) rr.plen)
                       (equal? o.ban-substr rr.ban-substr)
                       (eq? (req-uses-live-facts? o) rr-lf?)
                       (fx< o.prefill-pos o.plen))
                #t
                (lp (cdr xs)))))))
      #f)))

;;; Full-Computation Single-Flight Coalescing Contract (RFC 0002 Section 7):
;;; Allows multiple identical pure non-pinning logical requests to share ONE
;;; physical in-flight GPU task when all 6 axes of `ContinuationMergeKey` match:
;;;   (model/quant, exact token vector, pure effect class, fact_epoch,
;;;    sampling/max_tokens/ban_substr, 0-ULP policy).
(def (find-coalesce-leader (active : :list) (dedup? : :boolean) (r : gen-req))
  (using (rr r :- gen-req)
    (if (and dedup?
             (not rr.session-id)
             (not rr.stream?)
             (not rr.contract))
      (let lp ((xs active))
        (if (null? xs)
          #f
          (using (o (car xs) :- gen-req)
            (if (and (not o.session-id)
                     (not o.stream?)
                     (not o.contract)
                     (or (not o.leader-detached?) (pair? o.followers))
                     (= o.phash rr.phash)
                     (fx= o.plen rr.plen)
                     (fx= o.max-tokens rr.max-tokens)
                     (fx= o.fact-epoch rr.fact-epoch)
                     (equal? o.ban-substr rr.ban-substr)
                     (fx= (shared-prefix-len o.pvec rr.pvec) rr.plen))
              o
              (lp (cdr xs))))))
      #f)))

(def (finish-detached-consumer! (st : server-state) (req : gen-req) (reason : :symbol))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (eq? reason 'timeout)
      (atomic-fxbox-fetch-add! s.reqs-timed-out 1 (memory-order relaxed))
      (atomic-fxbox-fetch-add! s.reqs-cancelled 1 (memory-order relaxed)))
    (req-push-event! r
      (cons 'done
            `((reason . ,reason)
              (text . "")
              (plen . ,r.plen)
              (n-gen . 0)
              (ttl-hit? . #f)
              (ttl-cached . 0)
              (accepted? . #f)
              (repairs . 0)
              (receipt-obj . #f))))))

;;; Consumer-Tracked Abort Safety (Theorem 3, ContinuationTreeContract.lean):
;;; Sweeps cancelled/timed-out followers and detaches a cancelled leader while
;;; followers remain live. Returns `#t` iff >= 1 live consumer still needs this
;;; physical GPU task; returns `#f` ONLY when live_consumers == 0.
(def (sweep-req-consumers! (st : server-state) (req : gen-req) (now : :integer))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (pair? r.followers)
      (let ((live-f '()))
        (for-each
          (lambda ((f :- gen-req))
            (let ((dl f.deadline-ms))
              (cond
               ((req-cancelled-now? f) (finish-detached-consumer! s f 'cancelled))
               ((and dl (>= now dl)) (finish-detached-consumer! s f 'timeout))
               (else (set! live-f (cons f live-f))))))
          r.followers)
        (set! r.followers (reverse live-f))))
    (let* ((dl r.deadline-ms)
           (leader-dead? (or r.leader-detached?
                             (req-cancelled-now? r)
                             (and dl (>= now dl)))))
      (cond
       ((not leader-dead?) #t)
       ((pair? r.followers)
        (unless r.leader-detached?
          (set! r.leader-detached? #t)
          (finish-detached-consumer! s r (if (req-cancelled-now? r) 'cancelled 'timeout)))
        #t)
       (else #f)))))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (direct-reused
            (or (and r.session-id (hash-get s.session-seqs r.session-id))
                (and r.parent-session-id (hash-get s.session-seqs r.parent-session-id)))))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (c-kont-bitset-create V)))
          (c-kont-bitset-set-all bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let-values (((reused shared-len cross-tenant?)
                    (if direct-reused
                      (using (ps direct-reused :- pinned-session)
                        (if (and (< now ps.expire-ms)
                                 (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))
                          (values direct-reused (shared-prefix-len ps.pvec r.pvec) #f)
                          (let-values (((ct-ps ct-len) (find-cross-tenant-session s r now)))
                            (values ct-ps ct-len (if ct-ps #t #f)))))
                      (let-values (((ct-ps ct-len) (find-cross-tenant-session s r now)))
                        (values ct-ps ct-len (if ct-ps #t #f))))))
        ;; BPE-boundary-resilient partial-prefix COW reuse (both direct & cross-tenant):
        ;; even if a suffix merges with the final token of `ps.pvec`, reuse all
        ;; `shared-len` matching COW tokens; Pass 1 `kont_seq_ensure_writable_block`
        ;; COW-isolates only the rewritten tail block while preserving 0-ULP parity.
        (let ((start-pos (fxmin shared-len (fxmax 0 (fx- r.plen 1)))))
          (if (and reused (fx> start-pos 0))
            (using (ps reused :- pinned-session)
              (set! r.ttl-hit? #t)
              (set! r.ttl-cached start-pos)
              (set! r.seq (c-kont-seq-fork ps.seq))
              (set! r.prefill-pos start-pos)
              (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
              (when cross-tenant?
                (atomic-fxbox-fetch-add! s.cross-tenant-hits 1 (memory-order relaxed))))
            (begin
              (set! r.seq (c-kont-seq-create s.arena max-blks))
              (set! r.prefill-pos 0)))
          (bind-contract-watch-facts! s r))))))

(def (maybe-pin-radix-ttl! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.session-id r.tool-ttl-ms (fx> r.tool-ttl-ms 0)
               (or (not r.ttl-hit?) (not (hash-get s.session-seqs r.session-id)))
               r.seq)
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
                                            (+ now r.tool-ttl-ms)
                                            (fact-store-epoch s.facts)))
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
                 ((in-flight-pin-leader? active s.session-seqs s.cross-tenant-dedup? r)
                  (atomic-fxbox-fetch-add! s.single-flight-defers 1 (memory-order relaxed))
                  (set! still-pending (append still-pending (list r))))
                 ((let ((leader (find-coalesce-leader active s.cross-tenant-dedup? r)))
                    (if leader
                      (begin
                        (using (lo leader :- gen-req)
                          (set! lo.followers (append lo.followers (list r))))
                        (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                        (atomic-fxbox-fetch-add! s.single-flight-coalesced 1 (memory-order relaxed))
                        #t)
                      #f))
                  (void))
                 ((fx< (length active) s.max-batch)
                  (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                  (admit-req! s r)
                  (set! active (append active (list r))))
                 (else
                  (set! still-pending (append still-pending (list r)))))))
            s.pending-reqs)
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
          (when (pair? prefillers)
            (let* ((npf (length prefillers))
                   (start-idx (modulo prefill-rr npf)))
              (set! prefill-rr (fx+ prefill-rr 1))
              (c-kont-batch-reset s.bctx-pf)
              (let pack-pf ((k 0 :- :fixnum) (budget s.prefill-chunk :- :fixnum))
                (when (and (fx< k npf) (fx> budget 0))
                  (let ((r (list-ref prefillers (modulo (fx+ start-idx k) npf))))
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
                (let ((ticket (c-kont-metal-batch-submit-async s.mctx s.bctx-pf 1 0)))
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
                     (ran-pf (c-kont-metal-batch-await s.mctx pf-ticket s.bctx-pf))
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
                            (c-kont-metal-batch-await s.mctx dec-ticket s.bctx)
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
                           (parent-session-id #f))
  => gen-req
  (using (s st :- server-state)
    (let* ((pvec (encode-prompt-safe! s prompt-str))
           (plen (fxmax 1 (vector-length pvec)))
           (pvec-safe (if (fx> (vector-length pvec) 0) pvec (vector (c-kont-tok-eos-id s.tok))))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms))))))
      (make-gen-req
        req-id pvec-safe plen (hash-bytes-fnv1a pvec-safe)
        (fxmax 1 max-toks) ban-substr session-id parent-session-id tool-ttl-ms dl stream? contract
        (make-atomic-fxbox 0)
        #f #f #f '() 0 0 0 '() #f 0
        #f 0 0 0 '() #f 0 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
        '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
        (fact-store-epoch s.facts) '() #f
        (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f))))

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
          (repairs . 0) (receipt-obj . #f)))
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
                            (parent-session-id #f))
  (let ((req (make-pending-gen-req st req-id prompt-str max-toks #f
                                   ban-substr session-id tool-ttl-ms timeout-ms contract
                                   parent-session-id)))
    (enqueue-request! st req)
    (await-gen-req! req)))
