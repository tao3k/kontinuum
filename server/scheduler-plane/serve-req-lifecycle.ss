;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ServeReqLifecycle
;;;
;;; Exact-once CAS request resource reclamation (`reclaim-req-resources!`),
;;; transactional SSE buffer flush/discard helpers, and unwind-safe coalescing
;;; bounded fact-invalidation dependency binding converged onto native Gerbil
;;; `:std/sync/atomic` inline CAS/Swap (zero mutexes).
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO custom SMP wrappers, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/decode/features/plan-repair-verifier/repair
        :tao3k/kontinuum/server/emmu-kv-tiering-plane/checkpoint-protocol
        :tao3k/kontinuum/server/scheduler-plane/serve-record-defs
        :tao3k/kontinuum/server/scheduler-plane/serve-egress-mailbox)

(export +serve-fact-inv-default-max-bans+
        reclaim-req-resources!
        flush-sse-buf!
        discard-sse-buf!
        req-record-fact-invalidation!
        req-consume-fact-invalidation!
        bind-req-fact-dep!
        bind-contract-watch-facts!
        req-fact-inv-configure-max-bans!
        req-lifecycle-telemetry-snapshot)

(def +serve-fact-inv-default-max-bans+ 64)

(def %fact-inv-max-bans        (make-atomic-fxbox +serve-fact-inv-default-max-bans+))
(def %fact-inv-recorded-total  (make-atomic-fxbox 0))
(def %fact-inv-coalesced-total (make-atomic-fxbox 0))
(def %fact-inv-dropped-bans    (make-atomic-fxbox 0))
(def %fact-inv-consumed-total  (make-atomic-fxbox 0))
(def %reclaim-exec-total       (make-atomic-fxbox 0))

(def (req-fact-inv-configure-max-bans! (max-bans : :fixnum)) => :fixnum
  (let ((clamped (fxmax 1 max-bans)))
    (atomic-fxbox-set! %fact-inv-max-bans clamped (memory-order release))
    clamped))

(def (req-lifecycle-telemetry-snapshot) => :list
  `((reclaim-executed . ,(atomic-fxbox-ref %reclaim-exec-total (memory-order acquire)))
    (fact-inv-recorded . ,(atomic-fxbox-ref %fact-inv-recorded-total (memory-order acquire)))
    (fact-inv-coalesced . ,(atomic-fxbox-ref %fact-inv-coalesced-total (memory-order acquire)))
    (fact-inv-dropped-bans . ,(atomic-fxbox-ref %fact-inv-dropped-bans (memory-order acquire)))
    (fact-inv-consumed . ,(atomic-fxbox-ref %fact-inv-consumed-total (memory-order acquire)))
    (fact-inv-ban-limit . ,(atomic-fxbox-ref %fact-inv-max-bans (memory-order acquire)))))

;; Exact-once idempotent resource reclamation gated by per-request 0->1 CAS.
;; Concurrent callers never double-free `step-bitset`, `dfa`, `bitset`, `ckpt`, or `seq`.
(def (reclaim-req-resources! (req : gen-req)) => :void
  (using (r req :- gen-req)
    (when (req-try-claim-reclaim! r)
      (atomic-fxbox-fetch-add! %reclaim-exec-total 1 (memory-order relaxed))
      (let ((sb r.step-bitset)
            (dfa r.dfa)
            (dfa-own? r.dfa-owned?)
            (bs r.bitset)
            (ck r.ckpt)
            (sq r.seq))
        (set! r.step-bitset #f)
        (set! r.dfa #f)
        (set! r.dfa-owned? #f)
        (set! r.bitset #f)
        (set! r.ckpt #f)
        (set! r.seq #f)
        (when sb (emmu-bitset-destroy! sb))
        (when (and dfa dfa-own?) (emmu-dfa-destroy! dfa))
        (when bs (emmu-bitset-destroy! bs))
        (when ck (release-unified-checkpoint! ck))
        (when sq (emmu-seq-release-all! sq))))
    (void)))

(def (flush-sse-buf! (req : gen-req)) => :void
  (using (r req :- gen-req)
    (when (and r.stream? (pair? r.sse-buf))
      (let ((chunk (:- (apply string-append (reverse r.sse-buf)) :string)))
        (set! r.sse-buf '())
        (when (fx> (string-length chunk) 0)
          (req-push-event! r (cons 'token chunk)))))
    (void)))

(def (discard-sse-buf! (st : server-state) (req : gen-req)) => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (pair? r.sse-buf)
      (let ((n (length r.sse-buf)))
        (set! r.sse-discarded (fx+ r.sse-discarded n))
        (set! r.sse-buf '())
        (atomic-fxbox-fetch-add! s.sse-discarded-t n (memory-order relaxed))))
    (void)))

(def (%alist-val (al : :list) (k : :symbol) default)
  (let ((p (assq k al)))
    (if p (cdr p) default)))

(def (%string-member? (s : :string) (xs : :list)) => :boolean
  (and (let lp ((cur xs :- :list))
         (cond
          ((null? cur) #f)
          ((and (string? (car cur)) (string=? (:- (car cur) :string) s)) #t)
          (else (lp (cdr cur)))))
       #t))

;; Coalesces an incoming watched-fact invalidation into `r.fact-inv-payload`
;; via lock-free inline `struct-atomic-cas!` (zero mutexes) so concurrent
;; invalidations never overwrite or silently drop earlier unconsumed bans.
(def (req-record-fact-invalidation! (req : gen-req)
                                    (canon-fid : :string)
                                    (valid? : :boolean)
                                    (live-qs : :list))
  => :void
  (using (r req :- gen-req)
    (let ((new-rule (if (not valid?) "live_fact_invalidated" "live_fact_budget_exceeded"))
          (cap (fxmax 1 (atomic-fxbox-ref %fact-inv-max-bans (memory-order acquire)))))
      (let cas ()
        (let* ((prev (:- (struct-atomic-ref gen-req r fact-inv-payload acquire) :list))
               (has-prev? (pair? prev))
               (prev-rule (if has-prev? (%alist-val prev 'rule new-rule) new-rule))
               (prev-bans (if has-prev?
                            (let ((b (%alist-val prev 'bans '())))
                              (if (list? b) b '()))
                            '()))
               (merged-rule
                (if (or (string=? new-rule "live_fact_invalidated")
                        (and (string? prev-rule)
                             (string=? (:- prev-rule :string) "live_fact_invalidated")))
                  "live_fact_invalidated"
                  new-rule))
               (dropped? #f)
               (merged-bans
                (cond
                 ((%string-member? canon-fid prev-bans) prev-bans)
                 ((fx< (length prev-bans) cap)
                  (append prev-bans (list canon-fid)))
                 (else
                  (set! dropped? #t)
                  prev-bans)))
               (next-payload
                `((rule . ,merged-rule)
                  (offending . ,canon-fid)
                  (bans . ,merged-bans)
                  (valid-quotes . ,live-qs)))
               (actual (struct-atomic-cas! gen-req r fact-inv-payload prev next-payload acquire-release)))
          (if (eq? actual prev)
            (begin
              (when dropped?
                (atomic-fxbox-fetch-add! %fact-inv-dropped-bans 1 (memory-order relaxed)))
              (when has-prev?
                (atomic-fxbox-fetch-add! %fact-inv-coalesced-total 1 (memory-order relaxed)))
              (let clp ()
                (let* ((c (:- (struct-atomic-ref gen-req r fact-inv-count relaxed) :fixnum))
                       (p (:- (struct-atomic-cas! gen-req r fact-inv-count c (fx+ c 1) relaxed) :fixnum)))
                  (unless (fx= p c) (clp))))
              (atomic-fxbox-fetch-add! %fact-inv-recorded-total 1 (memory-order relaxed))
              (atomic-fxbox-set! r.fact-inv-flag 1 (memory-order sequentially-consistent)))
            (cas)))))
    (void)))

(def (req-consume-fact-invalidation! (req : gen-req)) => (Maybe :list)
  (using (r req :- gen-req)
    (let ((peek (:- (struct-atomic-ref gen-req r fact-inv-payload acquire) :list)))
      (if (and (null? peek)
               (fx= (atomic-fxbox-ref r.fact-inv-flag (memory-order acquire)) 0))
        #f
        (let ((payload (:- (struct-atomic-swap! gen-req r fact-inv-payload '() sequentially-consistent) :list)))
          ;; Dekker re-check: clear flag only when no concurrent producer published a newer payload.
          (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order sequentially-consistent))
          (when (pair? (:- (struct-atomic-ref gen-req r fact-inv-payload sequentially-consistent) :list))
            (atomic-fxbox-set! r.fact-inv-flag 1 (memory-order release)))
          (if (pair? payload)
            (begin
              (atomic-fxbox-fetch-add! %fact-inv-consumed-total 1 (memory-order relaxed))
              payload)
            #f))))))

(def (bind-req-fact-dep! (st : server-state) (req : gen-req) (fid : :string)) => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((max-b (and r.contract (plan-contract-max-budget r.contract))))
      (fact-store-bind-req-dep!
        s.facts r.id fid max-b
        (lambda ((canon-fid :- :string) _ver (valid? :- :boolean) _price (live-qs :- :list))
          (req-record-fact-invalidation! r canon-fid valid? live-qs)))
      (void))))

(def (bind-contract-watch-facts! (st : server-state) (req : gen-req)) => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when r.contract
      (for-each
        (lambda ((fid :- :string))
          (let ((fe (fact-store-get s.facts fid)))
            (when (or (not fe) (fact-entry-valid? fe))
              (bind-req-fact-dep! s r fid))))
        (plan-contract-watch-facts r.contract)))
    (void)))
