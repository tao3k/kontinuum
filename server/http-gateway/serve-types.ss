;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fixed-Slot Gerbil v0.19 Typed Serving State, Request Lifecycle Mailbox,
;;; Transactional SSE Buffer, and Live Fact-Dependency Binding Helpers for
;;; `kontinuum-serve` (ADR-0005).

(import :std/sync/atomic
        :kontinuum-substrate/ffi
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss")

(export (struct-out pinned-session)
        (struct-out memo-entry)
        (struct-out gen-req)
        (struct-out server-state)
        env-int
        remove-eq
        shared-prefix-len
        take-recent-ids
        detect-model-name
        req-push-event!
        req-pop-event!
        req-pop-event-timeout!
        req-cancel!
        req-cancelled-now?
        enqueue-request!
        try-enqueue-request!
        try-reserve-tree-admission!
        release-tree-admission!
        reclaim-req-resources!
        flush-sse-buf!
        discard-sse-buf!
        req-consume-fact-invalidation!
        bind-req-fact-dep!
        bind-contract-watch-facts!)

(def (env-int (name : :string) (default-val : :fixnum))
  => :fixnum
  (let ((s (getenv name #f)))
    (if s
      (let ((n (string->number s)))
        (if (fixnum? n) n default-val))
      default-val)))

(def (remove-eq x (xs : :list))
  => :list
  (let lp ((cur xs :- :list) (acc '() :- :list))
    => :list
    (if (null? cur)
      (reverse acc)
      (lp (cdr cur) (if (eq? (car cur) x) acc (cons (car cur) acc))))))

(def (shared-prefix-len (v1 : :vector) (v2 : :vector))
  => :fixnum
  (let ((lim (fxmin (vector-length v1) (vector-length v2))))
    (let lp ((i 0 :- :fixnum))
      => :fixnum
      (if (and (fx< i lim) (fx= (vector-ref v1 i) (vector-ref v2 i)))
        (lp (fx+ i 1))
        i))))

(def (take-recent-ids (rev-ids : :list) (n : :fixnum))
  => :list
  (let lp ((xs rev-ids :- :list) (k n :- :fixnum) (acc '() :- :list))
    => :list
    (if (or (null? xs) (fx<= k 0))
      acc
      (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))

(def (detect-model-name (model-dir : :string))
  => :string
  (cond
   ((string-contains? model-dir "8B") "Qwen/Qwen3-8B")
   ((string-contains? model-dir "7B") "Qwen/Qwen2.5-7B-Instruct")
   ((string-contains? model-dir "3B") "Qwen/Qwen2.5-3B-Instruct")
   ((string-contains? model-dir "1.5B") "Qwen/Qwen2.5-1.5B-Instruct")
   (else "Qwen/Qwen2.5-0.5B-Instruct")))

;;; Fixed-slot Gerbil v0.19 typed session entry pinned in Radix-TTL cache.
(defstruct pinned-session
  ((seq        : :foreign)
   (pvec       : :vector)
   (phash      : :integer)
   (expire-ms  : :integer)
   (fact-epoch : :integer))
  final: #t)

;;; Bounded TTL immutable result memoization entry guarded by 6-axis MergeKey & fact-epoch.
(defstruct memo-entry
  ((pvec       :  :vector)
   (plen       :  :fixnum)
   (phash      :  :integer)
   (max-tokens :  :fixnum)
   (ban-substr :? :string)
   (fact-epoch :  :fixnum)
   (expire-ms  :  :integer)
   (reason     :  :symbol)
   (text       :  :string)
   (n-gen      :  :fixnum))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed per-request state owned by the GPU scheduler.
(defstruct gen-req
  ((id               :  :string)
   (pvec             :  :vector)
   (plen             :  :fixnum)
   (phash            :  :integer)
   (max-tokens       :  :fixnum)
   (ban-substr       :? :string)
   (session-id       :? :string)
   (parent-session-id :? :string)
   (tool-ttl-ms      :? :fixnum)
   (deadline-ms      :? :integer)
   (stream?          :  :boolean)
   (contract         :? plan-contract)
   (cancelled?       :  AtomicFxBox)
   ;; Scheduler-owned mutable fields (touched only on scheduler thread once admitted):
   (seq              :? :foreign)
   (bitset           :? :foreign)
   (step-bitset      :? :foreign)
   (repair-rules     :- :list)
   (prefill-pos      :- :fixnum)
   (decode-step      :- :fixnum)
   (last-tok         :- :fixnum)
   (gen-ids          :- :list)
   (ttl-hit?         :- :boolean)
   (ttl-cached       :- :fixnum)
   ;; Clause-boundary SRFI-226 + COW checkpoint fields (for verified plan repair):
   (ckpt-seq         :? :foreign)
   (ckpt-step        :- :fixnum)
   (ckpt-pos         :- :fixnum)
   (ckpt-last-tok    :- :fixnum)
   (ckpt-gen-ids     :- :list)
   (ckpt-k           :? :procedure)
   (cut-generation   :- :fixnum)
   (rb-ckpt-step     :- :fixnum)
   (rb-ckpt-gen-ids  :- :list)
   (repairs-used     :- :fixnum)
   (violations       :- :list)
   (accepted?        :- :boolean)
   (in-repair?       :- :boolean)
   (repair-t0        :- :flonum)
   (check-ms         :- :flonum)
   (restore-ms       :- :flonum)
   (recompute-ms     :- :flonum)
   (release-ms       :- :flonum)
   (recompute-toks   :- :fixnum)
   (cow-copy-base    :- :integer)
   (cow-copy-delta   :- :integer)
   ;; Transactional SSE buffer & mid-flight selective fact-invalidation fields (P0):
   (sse-buf          :- :list)
   (sse-discarded    :- :fixnum)
   (fact-inv-flag    :  AtomicFxBox)
   (fact-inv-mu      :- :mutex)
   (fact-inv-payload :- :list)
   (fact-inv-count   :- :fixnum)
   ;; Continuation Execution Tree merge-contract epoch & single-flight followers:
   (fact-epoch       :- :fixnum)
   (followers        :- :list)
   (leader-detached? :- :boolean)
   ;; Thread-safe event mailbox from scheduler -> HTTP handler thread:
   (ev-mutex         :- :mutex)
   (ev-cv            :- :condvar)
   (ev-queue         :- :list)
   (ev-closed?       :- :boolean))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed Global Continuous-Batching Server State.
(defstruct server-state
  ((model-name       :  :string)
   (model            :  :foreign)
   (tok              :  :foreign)
   (digit-table      :  :vector)
   (arena            :  :foreign)
   (mctx             :  :foreign)
   (bctx             :  :foreign)
   (bctx-pf          :  :foreign)
   (radix            :  :foreign)
   (max-batch        :  :fixnum)
   (max-queue        :  :fixnum)
   (max-seq-len      :  :fixnum)
   (arena-blocks     :  :fixnum)
   (tokens-per-block :  :fixnum)
   (prefill-chunk       :  :fixnum)
   (prefix-pack?        :  :boolean)
   (cross-tenant-dedup? :  :boolean)
   (result-cache-ttl-ms :  :fixnum)
   (joint-cut-mode      :  :string)
   (session-seqs     :~ hash-table?)
   (result-cache     :~ hash-table?)
   (facts            :  fact-store)
   ;; Pending request submission queue (HTTP threads -> scheduler thread):
   (tok-mutex        :- :mutex)
   (q-mutex          :- :mutex)
   (q-cv             :- :condvar)
   (pending-reqs     :- :list)
   (clear-sessions?  :  AtomicFxBox)
   (sweep-needed?    :  AtomicFxBox)
   (req-seq          :  AtomicFxBox)
   ;; Atomic telemetry counters:
   (active-reqs      :  AtomicFxBox)
   (queued-reqs      :  AtomicFxBox)
   (reserved-queue   :  AtomicFxBox)
   (reqs-served      :  AtomicFxBox)
   (reqs-cancelled   :  AtomicFxBox)
   (reqs-timed-out      :  AtomicFxBox)
   (reqs-oom            :  AtomicFxBox)
   (reqs-queue-rejected :  AtomicFxBox)
   (toks-generated      :  AtomicFxBox)
   (ttl-hits         :  AtomicFxBox)
   (ttl-pins         :  AtomicFxBox)
   (bitset-guards    :  AtomicFxBox)
   (plan-repairs          :  AtomicFxBox)
   (sse-discarded-t       :  AtomicFxBox)
   (prefix-packed-waves   :  AtomicFxBox)
   (prefix-coalesced-rows :  AtomicFxBox)
   (joint-cuts-kept       :  AtomicFxBox)
   (joint-cuts-replayed   :  AtomicFxBox)
   (cross-tenant-hits       :  AtomicFxBox)
   (single-flight-defers    :  AtomicFxBox)
   (single-flight-coalesced :  AtomicFxBox)
   (result-cache-hits       :  AtomicFxBox)
   (prefill-waves           :  AtomicFxBox)
   (prefill-tokens          :  AtomicFxBox)
   (prefill-us              :  AtomicFxBox)
   (decode-waves            :  AtomicFxBox)
   (decode-us               :  AtomicFxBox))
  final: #t)

(def (req-push-event! (req : gen-req) (ev : :pair))
  => :void
  (using (r req :- gen-req)
    (mutex-lock! r.ev-mutex)
    (set! r.ev-queue (append r.ev-queue (list ev)))
    (when (eq? (car ev) 'done)
      (set! r.ev-closed? #t))
    (condition-variable-broadcast! r.ev-cv)
    (mutex-unlock! r.ev-mutex)))

(def (req-pop-event! (req : gen-req))
  => (Maybe :pair)
  (using (r req :- gen-req)
    (mutex-lock! r.ev-mutex)
    (let loop ()
      => (Maybe :pair)
      (let ((q r.ev-queue))
        (cond
         ((pair? q)
          (let ((ev (car q)))
            (set! r.ev-queue (cdr q))
            (mutex-unlock! r.ev-mutex)
            ev))
         (r.ev-closed?
          (mutex-unlock! r.ev-mutex)
          #f)
         (else
          (mutex-unlock! r.ev-mutex r.ev-cv)
          (mutex-lock! r.ev-mutex)
          (loop)))))))

(def (req-pop-event-timeout! (req : gen-req) (timeout-s : :flonum))
  => (Maybe :pair)
  (using (r req :- gen-req)
    (mutex-lock! r.ev-mutex)
    (let ((q r.ev-queue))
      (cond
       ((pair? q)
        (let ((ev (car q)))
          (set! r.ev-queue (cdr q))
          (mutex-unlock! r.ev-mutex)
          ev))
       (r.ev-closed?
        (mutex-unlock! r.ev-mutex)
        #f)
       (else
        (let ((signaled? (mutex-unlock! r.ev-mutex r.ev-cv timeout-s)))
          (if signaled?
            (begin
              (mutex-lock! r.ev-mutex)
              (let ((q2 r.ev-queue))
                (cond
                 ((pair? q2)
                  (let ((ev (car q2)))
                    (set! r.ev-queue (cdr q2))
                    (mutex-unlock! r.ev-mutex)
                    ev))
                 (r.ev-closed?
                  (mutex-unlock! r.ev-mutex)
                  #f)
                 (else
                  (mutex-unlock! r.ev-mutex)
                  (cons 'timeout #f)))))
            (cons 'timeout #f))))))))

(def (req-cancel! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (atomic-fxbox-set! r.cancelled? 1 (memory-order release))))

(def (req-cancelled-now? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (fx> (atomic-fxbox-ref r.cancelled? (memory-order acquire)) 0)))

(def (enqueue-request! (st : server-state) (req : gen-req))
  => :void
  (using (s st :- server-state)
    (mutex-lock! s.q-mutex)
    (set! s.pending-reqs (append s.pending-reqs (list req)))
    (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

(def (try-enqueue-request! (st : server-state) (req : gen-req))
  => :boolean
  (using (s st :- server-state)
    (mutex-lock! s.q-mutex)
    (let ((q (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
          (r (atomic-fxbox-ref s.reserved-queue (memory-order acquire))))
      (if (and (fx> s.max-queue 0) (fx>= (fx+ q r) s.max-queue))
        (begin
          (mutex-unlock! s.q-mutex)
          #f)
        (begin
          (set! s.pending-reqs (append s.pending-reqs (list req)))
          (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex)
          #t)))))

(def (try-reserve-tree-admission! (st : server-state) (requested : :fixnum))
  => :fixnum
  (using (s st :- server-state)
    (if (fx<= s.max-queue 0)
      0
      (let ((cost (fxmin (fxmax 1 requested) s.max-queue)))
        (mutex-lock! s.q-mutex)
        (let ((q (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
              (r (atomic-fxbox-ref s.reserved-queue (memory-order acquire))))
          (if (fx<= (fx+ (fx+ q r) cost) s.max-queue)
            (begin
              (atomic-fxbox-fetch-add! s.reserved-queue cost (memory-order relaxed))
              (mutex-unlock! s.q-mutex)
              cost)
            (begin
              (mutex-unlock! s.q-mutex)
              -1)))))))

(def (release-tree-admission! (st : server-state) (cost : :fixnum))
  => :void
  (using (s st :- server-state)
    (when (fx> cost 0)
      (mutex-lock! s.q-mutex)
      (let* ((r (atomic-fxbox-ref s.reserved-queue (memory-order acquire)))
             (next (fxmax 0 (fx- r cost))))
        (atomic-fxbox-set! s.reserved-queue next (memory-order release)))
      (mutex-unlock! s.q-mutex))))

(def (reclaim-req-resources! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when r.step-bitset
      (c-kont-bitset-destroy r.step-bitset)
      (set! r.step-bitset #f))
    (when r.bitset
      (c-kont-bitset-destroy r.bitset)
      (set! r.bitset #f))
    (when r.ckpt-seq
      (c-kont-seq-release-all r.ckpt-seq)
      (set! r.ckpt-seq #f))
    (set! r.ckpt-k #f)
    (when r.seq
      (c-kont-seq-release-all r.seq)
      (set! r.seq #f))))

(def (flush-sse-buf! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when (and r.stream? (pair? r.sse-buf))
      (let ((chunk (:- (apply string-append (reverse r.sse-buf)) :string)))
        (set! r.sse-buf '())
        (when (fx> (string-length chunk) 0)
          (req-push-event! r (cons 'token chunk)))))))

(def (discard-sse-buf! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (pair? r.sse-buf)
      (let ((n (length r.sse-buf)))
        (set! r.sse-discarded (fx+ r.sse-discarded n))
        (set! r.sse-buf '())
        (atomic-fxbox-fetch-add! s.sse-discarded-t n (memory-order relaxed))))))

(def (req-consume-fact-invalidation! (req : gen-req))
  => (Maybe :list)
  (using (r req :- gen-req)
    (if (fx= (atomic-fxbox-ref r.fact-inv-flag (memory-order acquire)) 0)
      #f
      (begin
        (mutex-lock! r.fact-inv-mu)
        (let ((payload r.fact-inv-payload))
          (set! r.fact-inv-payload '())
          (atomic-fxbox-set! r.fact-inv-flag 0 (memory-order release))
          (mutex-unlock! r.fact-inv-mu)
          (if (pair? payload) payload #f))))))

(def (bind-req-fact-dep! (st : server-state) (req : gen-req) (fid : :string))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((max-b (and r.contract (plan-contract-max-budget r.contract))))
      (fact-store-bind-req-dep!
        s.facts r.id fid max-b
        (lambda ((canon-fid :- :string) _ver (valid? :- :boolean) _price (live-qs :- :list))
          (mutex-lock! r.fact-inv-mu)
          (set! r.fact-inv-payload
                `((rule . ,(if (not valid?) "live_fact_invalidated" "live_fact_budget_exceeded"))
                  (offending . ,canon-fid)
                  (bans . ,(list canon-fid))
                  (valid-quotes . ,live-qs)))
          (atomic-fxbox-set! r.fact-inv-flag 1 (memory-order release))
          (mutex-unlock! r.fact-inv-mu)))
      (void))))

(def (bind-contract-watch-facts! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when r.contract
      (for-each
        (lambda ((fid :- :string))
          (let ((fe (fact-store-get s.facts fid)))
            (when (or (not fe) (fact-entry-valid? fe))
              (bind-req-fact-dep! s r fid))))
        (plan-contract-watch-facts r.contract)))))
