;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuation Execution Tree Optimization Contract (RFC 0002 Section 7):
;;;   - 6-axis `ContinuationMergeKey` admission guards for:
;;;       1. Cross-tenant COW prefix reuse (`find-cross-tenant-session`)
;;;       2. Single-flight in-flight pin-leader deferral (`in-flight-pin-leader?`)
;;;       3. Full-computation in-flight single-flight coalescing (`find-coalesce-leader`)
;;;       4. Bounded TTL immutable result memoization bound to `fact-store-epoch`
;;;          (`result-cache-lookup`, `result-cache-store!`, `result-cache-sweep!`)
;;;   - Consumer-tracked abort safety (`sweep-req-consumers!`, `finish-detached-consumer!`):
;;;     physical GPU execution aborts if and only if `live_consumers == 0`.
;;;
;;; Mirrors formal proofs in `dev/proofs/lean/ContinuationTreeContract.lean`.

(import :std/sync/atomic
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss"
        "./serve-types.ss")

(export req-uses-live-facts?
        req-pure-mergeable?
        find-cross-tenant-session
        in-flight-pin-leader?
        find-coalesce-leader
        finish-detached-consumer!
        sweep-req-consumers!
        result-cache-lookup
        result-cache-store!
        result-cache-sweep!
        finish-from-result-cache!
        offload-idle-sessions-for-headroom!
        ensure-session-hbm-resident!
        sweep-expired-sessions!
        maybe-pin-radix-ttl!
        maybe-pin-post-decode-ttl!)

(def %result-cache-max-entries 256)

(def (req-uses-live-facts? (r : gen-req))
  => :boolean
  (using (rr r :- gen-req)
    (if (and rr.contract (plan-contract-use-live-facts? rr.contract)) #t #f)))

;;; A request is eligible for full-computation merging/memoization ONLY when it is
;;; non-pinning, non-streaming, and carries no stateful `plan_contract`.
(def (req-pure-mergeable? (r : gen-req))
  => :boolean
  (using (rr r :- gen-req)
    (if (and (not rr.session-id)
             (not rr.stream?)
             (not rr.contract))
      #t
      #f)))

;;; Tier 1 — Cross-Tenant COW Prefix Sharing:
;;; Permitted ONLY when `cross-tenant-dedup?` is enabled, the pinned session is
;;; live in both session map and radix cache, exact prefix tokens match for >= 1
;;; full KV block, and live-facts requests match the pinned session's `fact-epoch`.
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
                       (or (and ps.seq (fx>= (c-kont-radix-lookup s.radix ps.phash now) 0))
                           ps.offloaded))
              (let ((slen (shared-prefix-len ps.pvec r.pvec)))
                (when (and (fx>= slen s.tokens-per-block) (fx> slen best-len))
                  (set! best-len slen)
                  (set! best-ps ps)))))
          s.session-seqs)
        (values best-ps best-len)))))

;;; Tier 2 — Single-Flight In-Flight Pin-Leader Deferral:
;;; Defers duplicate root pin waiters until the uncancelled active leader pins
;;; its COW prefix slabs, verifying exact token-vector equality and guard parity.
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

;;; Tier 3 — Full-Computation In-Flight Single-Flight Coalescing:
;;; Attaches a pure logical waiter onto an active physical leader iff all 6 axes
;;; of `ContinuationMergeKey` match bit-for-bit.
(def (find-coalesce-leader (active : :list) (dedup? : :boolean) (r : gen-req))
  (using (rr r :- gen-req)
    (if (and dedup? (req-pure-mergeable? rr))
      (let lp ((xs active))
        (if (null? xs)
          #f
          (using (o (car xs) :- gen-req)
            (if (and (req-pure-mergeable? o)
                     (or (not o.leader-detached?) (pair? o.followers))
                     (= o.phash rr.phash)
                     (fx= o.plen rr.plen)
                     (fx= o.max-tokens rr.max-tokens)
                     (fx= o.fact-epoch rr.fact-epoch)
                     (equal? o.ban-substr rr.ban-substr)
                     (equal? (sample-cfg-merge-key o.scfg)
                             (sample-cfg-merge-key rr.scfg))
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
              (sum-logprob . 0.0)
              (avg-logprob . 0.0)
              (token-logprobs . ())
              (receipt-obj . #f))))))

;;; Consumer-Tracked Abort Safety (`ContinuationTreeContract.consumer_tracked_abort_safety`):
;;; Sweeps cancelled/timed-out followers and detaches a cancelled/timed-out leader
;;; while any follower remains live. Returns `#t` iff >= 1 live consumer still needs
;;; this physical GPU task; returns `#f` ONLY when `live_consumers == 0`.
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

;;; Tier 4 — Bounded TTL Immutable Result Memoization (Epoch-Guarded):
;;; Covers staggered arrivals of identical pure continuations across the same
;;; `fact-store-epoch`, eliminating redundant prefill+decode with 0 KV slabs.
(def (%memo-bucket-key (phash : :integer) (max-toks : :fixnum) (ban :? :string) (skey : :list))
  (list phash max-toks (or ban "") skey))

(def (result-cache-sweep! (st : server-state) (now : :integer) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (if force-all?
      (hash-clear! s.result-cache)
      (let ((cur-epoch (fact-store-epoch s.facts))
            (to-del '()))
        (hash-for-each
          (lambda (k (me :- memo-entry))
            (when (or (>= now me.expire-ms) (not (fx= me.fact-epoch cur-epoch)))
              (set! to-del (cons k to-del))))
          s.result-cache)
        (for-each (lambda (k) (hash-remove! s.result-cache k)) to-del)))))

(def (result-cache-lookup (st : server-state) (req : gen-req) (now : :integer))
  => (Maybe memo-entry)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (and s.cross-tenant-dedup?
             (fx> s.result-cache-ttl-ms 0)
             (req-pure-mergeable? r))
      (let* ((cur-epoch (fact-store-epoch s.facts))
             (skey (sample-cfg-merge-key r.scfg))
             (key (%memo-bucket-key r.phash r.max-tokens r.ban-substr skey))
             (hit (hash-get s.result-cache key)))
        (if hit
          (using (me hit :- memo-entry)
            (if (and (< now me.expire-ms)
                     (fx= me.fact-epoch cur-epoch)
                     (fx= r.fact-epoch cur-epoch)
                     (fx= me.plen r.plen)
                     (fx= me.max-tokens r.max-tokens)
                     (equal? me.ban-substr r.ban-substr)
                     (equal? me.sample-key skey)
                     (fx= (shared-prefix-len me.pvec r.pvec) r.plen))
              me
              #f))
          #f))
      #f)))

(def (result-cache-store! (st : server-state) (req : gen-req) (reason : :symbol)
                          (text : :string) (n-gen : :fixnum)
                          (sum-lp : :flonum := 0.0) (tok-lps : :list := '()))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and s.cross-tenant-dedup?
               (fx> s.result-cache-ttl-ms 0)
               (req-pure-mergeable? r)
               (or (eq? reason 'stop) (eq? reason 'length)))
      (let ((cur-epoch (fact-store-epoch s.facts)))
        ;; Never store a result if the fact epoch mutated while executing.
        (when (fx= r.fact-epoch cur-epoch)
          (let ((now (now-ms)))
            (when (fx>= (hash-length s.result-cache) %result-cache-max-entries)
              (result-cache-sweep! s now #f)
              (when (fx>= (hash-length s.result-cache) %result-cache-max-entries)
                (hash-clear! s.result-cache)))
            (let* ((skey (sample-cfg-merge-key r.scfg))
                   (key (%memo-bucket-key r.phash r.max-tokens r.ban-substr skey)))
              (hash-put! s.result-cache key
                         (make-memo-entry r.pvec r.plen r.phash r.max-tokens
                                          r.ban-substr skey cur-epoch
                                          (+ now s.result-cache-ttl-ms)
                                          reason text n-gen sum-lp tok-lps)))))))))

(def (finish-from-result-cache! (st : server-state) (req : gen-req) (me : memo-entry))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req)
          (entry me :- memo-entry))
    (atomic-fxbox-fetch-add! s.result-cache-hits 1 (memory-order relaxed))
    (atomic-fxbox-fetch-add! s.reqs-served 1 (memory-order relaxed))
    (let ((avg-lp (if (fx> entry.n-gen 0)
                    (fl/ entry.sum-logprob (exact->inexact entry.n-gen))
                    0.0)))
      (req-push-event! r
        (cons 'done
              `((reason . ,entry.reason)
                (text . ,entry.text)
                (plen . ,r.plen)
                (n-gen . ,entry.n-gen)
                (ttl-hit? . #t)
                (ttl-cached . ,r.plen)
                (accepted? . #t)
                (repairs . 0)
                (sum-logprob . ,entry.sum-logprob)
                (avg-logprob . ,avg-lp)
                (token-logprobs . ,entry.token-logprobs)
                (receipt-obj . #f)))))))

;;; =========================================================================
;;; Two-Tier KV Session Lifecycle: HBM Metal Arena <-> Host DRAM Offload/Restore
;;; & Post-Decode COW Prefix Pinning (Foundation C / Lean Theorem 15).
;;; =========================================================================

(def (%release-unshared-radix! (st : server-state) (skip-sid :? :string) (phash : :integer))
  => :void
  (using (s st :- server-state)
    (let ((shared? #f))
      (hash-for-each
        (lambda (other-sid (other :- pinned-session))
          (when (and (not (equal? other-sid skip-sid))
                     other.seq
                     (= other.phash phash))
            (set! shared? #t)))
        s.session-seqs)
      (unless shared?
        (c-kont-radix-release s.radix phash)))))

;;; Under HBM arena pressure, transparently offload oldest-expiring idle HBM
;;; pinned sessions to Host DRAM (`kont_seq_offload_to_dram`), releasing both
;;; their COW slabs and unshared Radix root refcounts so incoming work never OOMs.
(def (offload-idle-sessions-for-headroom! (st : server-state)
                                          (needed-blocks : :fixnum)
                                          (skip-sid :? :string := #f))
  => :void
  (using (s st :- server-state)
    (let loop ()
      (let ((free-blks (fx- s.arena-blocks (c-kont-arena-live-blocks s.arena))))
        (when (fx< free-blks needed-blocks)
          (let ((victim-sid #f)
                (victim-ps #f)
                (victim-exp #f))
            (hash-for-each
              (lambda (sid (ps :- pinned-session))
                (when (and ps.seq
                           (not (equal? sid skip-sid))
                           (or (not victim-exp) (< ps.expire-ms victim-exp)))
                  (set! victim-sid sid)
                  (set! victim-ps ps)
                  (set! victim-exp ps.expire-ms)))
              s.session-seqs)
            (when victim-ps
              (using (vps victim-ps :- pinned-session)
                (let ((off (c-kont-seq-offload-to-dram vps.seq)))
                  (when off
                    (set! vps.seq #f)
                    (set! vps.offloaded off)
                    (%release-unshared-radix! s victim-sid vps.phash)
                    (loop)))))))))))

;;; Ensure a matched `pinned-session` is resident in Metal HBM; if currently
;;; offloaded in Host DRAM, transparently restore exact FP16 KV slabs back into
;;; HBM (offloading older idle sessions first if needed) and re-register in Radix.
(def (ensure-session-hbm-resident! (st : server-state)
                                   (sid :? :string)
                                   (ps : pinned-session)
                                   (max-blks : :fixnum)
                                   (now : :integer))
  (using ((s st :- server-state)
          (p ps :- pinned-session))
    (cond
     (p.seq p.seq)
     (p.offloaded
      (let ((need (fx+ (c-kont-offload-seq-block-count p.offloaded) 4)))
        (offload-idle-sessions-for-headroom! s need sid)
        (let ((restored (c-kont-seq-restore-from-dram s.arena p.offloaded max-blks)))
          (if restored
            (let ((bid (c-kont-seq-block-at restored 0))
                  (rem-ttl (max 1 (- p.expire-ms now))))
              (c-kont-offload-seq-destroy p.offloaded)
              (set! p.offloaded #f)
              (set! p.seq restored)
              (when (fx>= bid 0)
                (c-kont-radix-insert s.radix p.phash bid now)
                (c-kont-radix-pin-ttl s.radix p.phash now rem-ttl))
              restored)
            #f))))
     (else #f))))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((now (now-ms))
          (tbl s.session-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sid (ps :- pinned-session))
          (when (or force-all? (>= now ps.expire-ms))
            (set! to-del (cons sid to-del))))
        tbl)
      (for-each
        (lambda (sid)
          (let ((entry (hash-get tbl sid)))
            (when entry
              (using (ps entry :- pinned-session)
                (when ps.seq
                  (c-kont-seq-release-all ps.seq)
                  (set! ps.seq #f)
                  (when (or force-all? (= ps.expire-ms 0))
                    (%release-unshared-radix! s sid ps.phash)))
                (when ps.offloaded
                  (c-kont-offload-seq-destroy ps.offloaded)
                  (set! ps.offloaded #f)))
              (hash-remove! tbl sid))))
        to-del)
      (atomic-fxbox-set! s.live-pinned-sessions (hash-length tbl) (memory-order release))
      (c-kont-radix-evict-lru s.radix (if force-all? (+ now 86400000) now) 256)
      (result-cache-sweep! s now force-all?)
      (void))))

(def (maybe-pin-radix-ttl! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.session-id r.tool-ttl-ms (fx> r.tool-ttl-ms 0)
               (or (not r.ttl-hit?) (not (hash-get s.session-seqs r.session-id)))
               r.seq)
      (let ((bid (c-kont-seq-block-at r.seq 0)))
        (when (fx>= bid 0)
          (let ((now (now-ms))
                (old (hash-get s.session-seqs r.session-id)))
            (when old
              (using (ps old :- pinned-session)
                (when ps.seq
                  (c-kont-seq-release-all ps.seq)
                  (set! ps.seq #f)
                  (unless (= ps.phash r.phash)
                    (%release-unshared-radix! s r.session-id ps.phash)))
                (when ps.offloaded
                  (c-kont-offload-seq-destroy ps.offloaded)
                  (set! ps.offloaded #f))))
            (c-kont-radix-insert s.radix r.phash bid now)
            (c-kont-radix-pin-ttl s.radix r.phash now r.tool-ttl-ms)
            (hash-put! s.session-seqs r.session-id
                       (make-pinned-session (c-kont-seq-fork r.seq)
                                            #f
                                            r.pvec
                                            r.phash
                                            (+ now r.tool-ttl-ms)
                                            (fact-store-epoch s.facts)))
            (atomic-fxbox-set! s.live-pinned-sessions (hash-length s.session-seqs) (memory-order release))
            (atomic-fxbox-fetch-add! s.ttl-pins 1 (memory-order relaxed))))))))

;;; Post-decode COW KV pinning: retain prompt + decoded tokens [0..n-gen-2]
;;; (all tokens whose KV slabs are already populated on Metal) before `r.seq`
;;; is released, eliminating re-prefill of assistant outputs on multi-turn chats.
(def (maybe-pin-post-decode-ttl! (st : server-state) (req : gen-req)
                                 (ordered : :list) (n-gen : :fixnum) (reason : :symbol))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and r.session-id r.tool-ttl-ms (fx> r.tool-ttl-ms 0)
               r.seq (fx> n-gen 1)
               (or (eq? reason 'stop) (eq? reason 'length)))
      (let ((bid (c-kont-seq-block-at r.seq 0)))
        (when (fx>= bid 0)
          (let* ((keep-gen (fx- n-gen 1))
                 (ext-len (fx+ r.plen keep-gen))
                 (ext-pvec (make-vector ext-len 0)))
            (let cp-p ((i 0 :- :fixnum))
              (when (fx< i r.plen)
                (vector-set! ext-pvec i (vector-ref r.pvec i))
                (cp-p (fx+ i 1))))
            (let cp-g ((i 0 :- :fixnum) (xs ordered :- :list))
              (when (and (fx< i keep-gen) (pair? xs))
                (vector-set! ext-pvec (fx+ r.plen i) (car xs))
                (cp-g (fx+ i 1) (cdr xs))))
            (let* ((ext-hash (hash-bytes-fnv1a ext-pvec))
                   (now (now-ms))
                   (old (hash-get s.session-seqs r.session-id)))
              (when old
                (using (ps old :- pinned-session)
                  (when ps.seq
                    (c-kont-seq-release-all ps.seq)
                    (set! ps.seq #f)
                    (unless (= ps.phash ext-hash)
                      (%release-unshared-radix! s r.session-id ps.phash)))
                  (when ps.offloaded
                    (c-kont-offload-seq-destroy ps.offloaded)
                    (set! ps.offloaded #f))))
              (c-kont-radix-insert s.radix ext-hash bid now)
              (c-kont-radix-pin-ttl s.radix ext-hash now r.tool-ttl-ms)
              (hash-put! s.session-seqs r.session-id
                         (make-pinned-session (c-kont-seq-fork r.seq)
                                              #f
                                              ext-pvec
                                              ext-hash
                                              (+ now r.tool-ttl-ms)
                                              (fact-store-epoch s.facts)))
              (atomic-fxbox-set! s.live-pinned-sessions (hash-length s.session-seqs) (memory-order release)))))))))
