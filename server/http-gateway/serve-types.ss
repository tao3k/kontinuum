;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fixed-Slot Gerbil v0.19 Typed Serving State, Request Lifecycle Mailbox,
;;; Transactional SSE Buffer, and Live Fact-Dependency Binding Helpers for
;;; `kontinuum-serve` (ADR-0005).

(import :std/sync/atomic
        :std/sync/completion
        :kontinuum-substrate/ffi
        "../../compiler/contract-decoder/dfa-compiler.ss"
        "../../kernel/tile-schedule/online-solver.ss"
        "./http-json.ss"
        "./fact-store.ss"
        "./plan-repair.ss")

(export (struct-out pinned-session)
        (struct-out sample-cfg)
        (struct-out memo-entry)
        (struct-out tree-budget)
        (struct-out gen-req)
        (struct-out server-state)
        default-sample-cfg
        parse-sample-cfg
        sample-cfg-with-seed
        sample-cfg-with-rf
        sample-cfg-merge-key
        resolve-or-compile-dfa!
        live-prefill-us-per-tok
        live-decode-us-per-wave
        find-stop-seq-match
        find-stop-seq-index
        max-stop-seq-len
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
        enqueue-reserved-request!
        try-enqueue-request!
        try-reserve-tree-admission!
        release-tree-admission!
        record-queue-wait!
        queue-wait-percentiles-ms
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

;;; Fixed-slot Gerbil v0.19 typed session entry pinned in Radix-TTL cache (HBM or Host DRAM).
(defstruct pinned-session
  ((seq        :? :foreign)
   (offloaded  :? :foreign)
   (pvec       :  :vector)
   (phash      :  :integer)
   (expire-ms  :  :integer)
   (fact-epoch :  :integer))
  final: #t)

;;; Immutable per-request GPU sampling, stop-sequence & DFA constraint policy (Axis 5 of ContinuationMergeKey).
(defstruct sample-cfg
  ((temperature      :  :flonum)
   (top-p            :  :flonum)
   (top-k            :  :fixnum)
   (seed             :  :integer)
   (stop-seqs        :  :list)
   (return-logprobs? :  :boolean)
   (rf-spec          :? response-format-spec))
  final: #t)

(def default-sample-cfg (make-sample-cfg 0.0 1.0 0 0 '() #f #f))

(def (sample-cfg-with-seed (sc : sample-cfg) (new-seed : :integer))
  => sample-cfg
  (using (c sc :- sample-cfg)
    (make-sample-cfg c.temperature c.top-p c.top-k new-seed c.stop-seqs c.return-logprobs? c.rf-spec)))

(def (sample-cfg-with-rf (sc : sample-cfg) (new-rf :? response-format-spec))
  => sample-cfg
  (using (c sc :- sample-cfg)
    (make-sample-cfg c.temperature c.top-p c.top-k c.seed c.stop-seqs c.return-logprobs? new-rf)))

(def (sample-cfg-merge-key (sc : sample-cfg))
  => :list
  (using (c sc :- sample-cfg)
    (list c.temperature c.top-p c.top-k c.seed c.stop-seqs
          (and c.rf-spec (response-format-spec-key c.rf-spec)))))

(def (parse-sample-cfg obj (base : sample-cfg := default-sample-cfg))
  => sample-cfg
  (if (not (hash-table? obj))
    base
    (using (b base :- sample-cfg)
      (let* ((t-raw (json-get obj "temperature"))
             (temp (if (and (real? t-raw) (>= t-raw 0))
                     (exact->inexact t-raw)
                     b.temperature))
             (tp-raw (json-get obj "top_p"))
             (top-p (if (and (real? tp-raw) (> tp-raw 0) (<= tp-raw 1))
                      (exact->inexact tp-raw)
                      b.top-p))
             (tk-raw (json-get obj "top_k"))
             (top-k (if (and (real? tk-raw) (>= tk-raw 0))
                      (inexact->exact (floor tk-raw))
                      b.top-k))
             (sd-raw (json-get obj "seed"))
             (seed (if (and (real? sd-raw) (>= sd-raw 0))
                     (inexact->exact (floor sd-raw))
                     b.seed))
             (st-raw (json-get obj "stop"))
             (stops (cond
                     ((and (string? st-raw) (fx> (string-length st-raw) 0))
                      (list st-raw))
                     ((list? st-raw)
                      (let lp ((xs st-raw) (acc '()))
                        (if (null? xs)
                          (reverse acc)
                          (let ((s (car xs)))
                            (lp (cdr xs)
                                (if (and (string? s) (fx> (string-length s) 0))
                                  (cons s acc)
                                  acc))))))
                     (else b.stop-seqs)))
             (lp-raw (json-get obj "logprobs"))
             (ret-lp? (cond
                       ((boolean? lp-raw) lp-raw)
                       ((and (real? lp-raw) (> lp-raw 0)) #t)
                       (else b.return-logprobs?)))
             (rf-spec (if (hash-key? obj "response_format")
                        (parse-response-format (hash-ref obj "response_format"))
                        b.rf-spec)))
        (make-sample-cfg temp top-p top-k seed stops ret-lp? rf-spec)))))

(def (%string-index-of (hay : :string) (needle : :string))
  (let ((hl (string-length hay))
        (nl (string-length needle)))
    (if (or (fx= nl 0) (fx> nl hl))
      #f
      (let ((lim (fx- hl nl)))
        (let outer ((i 0 :- :fixnum))
          (if (fx> i lim)
            #f
            (let inner ((j 0 :- :fixnum))
              (cond
               ((fx= j nl) i)
               ((char=? (string-ref hay (fx+ i j)) (string-ref needle j))
                (inner (fx+ j 1)))
               (else (outer (fx+ i 1)))))))))))

(def (find-stop-seq-match (text : :string) (stop-seqs : :list))
  (let lp ((xs stop-seqs) (best #f))
    (if (null? xs)
      best
      (let* ((needle (car xs))
             (idx (%string-index-of text needle)))
        (lp (cdr xs)
            (if (and idx (or (not best) (fx< idx (car best))))
              (cons idx needle)
              best))))))

(def (find-stop-seq-index (text : :string) (stop-seqs : :list))
  (let ((m (find-stop-seq-match text stop-seqs)))
    (and m (car m))))

(def (max-stop-seq-len (stop-seqs : :list))
  => :fixnum
  (let lp ((xs stop-seqs :- :list) (m 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      m
      (lp (cdr xs) (fxmax m (string-length (car xs)))))))

;;; Bounded TTL immutable result memoization entry guarded by 6-axis MergeKey & fact-epoch.
(defstruct memo-entry
  ((pvec          :  :vector)
   (plen          :  :fixnum)
   (phash         :  :integer)
   (max-tokens    :  :fixnum)
   (ban-substr    :? :string)
   (sample-key    :  :list)
   (fact-epoch    :  :fixnum)
   (expire-ms     :  :integer)
   (reason        :  :symbol)
   (text          :  :string)
   (n-gen         :  :fixnum)
   (sum-logprob   :  :flonum)
   (token-logprobs : :list))
  final: #t)

;;; Linearizable tree-level admission reservation handle for 1-for-1 slot conversion.
(defstruct tree-budget
  ((remaining : AtomicFxBox))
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
   (fact-epoch        :- :fixnum)
   (followers         :- :list)
   (leader-detached?  :- :boolean)
   (enqueued-at-s     :- :flonum)
   ;; GPU sampling config, exact masked logprobs, stop-sequence & Byte-DFA state (Phase J/K/A):
   (scfg              :  sample-cfg)
   (sum-logprob       :- :flonum)
   (token-logprobs    :- :list)
   (stop-trimmed-text :- :t)
   (stop-holdback     :- :string)
   (matched-stop      :- :t)
   (dfa               :? :foreign)
   (dfa-owned?        :- :boolean)
   (dfa-state         :- :fixnum)
   (ckpt-dfa-state    :- :fixnum)
   ;; Native lock-free `:std/sync/completion` for non-streaming requests +
   ;; streaming SSE FIFO mailbox (only touched when `stream? == #t`):
   (done-compl       :  Completion)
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
   (ectx             :  :foreign)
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
   (admission-policy    :  :string)
   (plas-age-ms         :  :fixnum)
   (short-reserve-slots :  :fixnum)
   (short-work-thresh   :  :fixnum)
   (session-seqs     :~ hash-table?)
   (result-cache     :~ hash-table?)
   (facts            :  fact-store)
   ;; Pending request submission queue (HTTP threads -> scheduler thread):
   (tok-mutex        :- :mutex)
   (q-mutex          :- :mutex)
   (q-cv             :- :condvar)
   (pending-reqs     :- :list)
   (pending-session-releases :- :list)
   (clear-sessions?  :  AtomicFxBox)
   (sweep-needed?    :  AtomicFxBox)
   (proactive-zombie-releases : AtomicFxBox)
   (live-pinned-sessions      : AtomicFxBox)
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
   (plas-reorders       :  AtomicFxBox)
   (fastlane-admissions :  AtomicFxBox)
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
   (decode-us               :  AtomicFxBox)
   ;; Bounded 512-sample ring buffer for exact queue-wait latency percentiles (p50/p95/p99):
   (qwait-ring              :  :vector)
   (qwait-idx               :  AtomicFxBox)
   (qwait-mu                :- :mutex)
   ;; Bounded compiled Byte-DFA cache for OpenAI `response_format` (Foundation A):
   (dfa-cache               :~ hash-table?)
   (dfa-mu                  :- :mutex)
   (dfa-compiled            :  AtomicFxBox)
   (dfa-cache-hits          :  AtomicFxBox)
   (dfa-masked-steps        :  AtomicFxBox)
   ;; Lowered `kernel/tile-schedule` online execution plan & solver telemetry (Foundation B):
   (exec-plan               :  online-exec-plan)
   (solver-invocations      :  AtomicFxBox)
   (solver-paired-decisions :  AtomicFxBox)
   (solver-serial-decisions :  AtomicFxBox)
   (solver-wait-decisions   :  AtomicFxBox)
   (solver-saved-us         :  AtomicFxBox)
   ;; Phase 14 bare-pointer commodity vs explicit Audit0ULP linear provider contract:
   (linear-mode             :  :string)
   (linear-provider         :  :string)
   (linear-0ulp?            :  :boolean)
   (deterministic-gemm      :  :fixnum)
   ;; Phase 15 native Gerbil Actor protocol + Gambit SMP `##wait-for-io!` wakeup +
   ;; zero-sleep lock-free `:std/sync/completion` reclaim & telemetry:
   (pending-release-waiters :- :list)
   (wake-dev                :- :t)
   (wake-ofd                :- :fixnum)
   (engine-actor            :- :t)
   (io-wake-events          :  AtomicFxBox)
   (completion-fastpath-hits : AtomicFxBox)
   (zero-sleep-reclaims     :  AtomicFxBox)
   (actor-tree-runs         :  AtomicFxBox)
   (actor-branch-spawns     :  AtomicFxBox)
   (actor-rpc-calls         :  AtomicFxBox))
  final: #t)

(def (live-prefill-us-per-tok (st : server-state))
  => :integer
  (using (s st :- server-state)
    (let ((toks (atomic-fxbox-ref s.prefill-tokens (memory-order acquire)))
          (us   (atomic-fxbox-ref s.prefill-us (memory-order acquire))))
      (if (and (fx> toks 0) (fx> us 0))
        (max 1 (quotient us toks))
        0))))

(def (live-decode-us-per-wave (st : server-state))
  => :integer
  (using (s st :- server-state)
    (let ((waves (atomic-fxbox-ref s.decode-waves (memory-order acquire)))
          (us    (atomic-fxbox-ref s.decode-us (memory-order acquire))))
      (if (and (fx> waves 0) (fx> us 0))
        (max 1 (quotient us waves))
        0))))

(def %dfa-cache-max-entries 64)

(def (resolve-or-compile-dfa! (st : server-state) (rf :? response-format-spec))
  ;; Thread-safe bounded schema DFA lookup/compile. Returns `(values dfa-ptr owned?)`.
  (if (not rf)
    (values #f #f)
    (using ((s st :- server-state)
            (spec rf :- response-format-spec))
      (mutex-lock! s.dfa-mu)
      (let ((cached (hash-get s.dfa-cache spec.key)))
        (if cached
          (begin
            (mutex-unlock! s.dfa-mu)
            (atomic-fxbox-fetch-add! s.dfa-cache-hits 1 (memory-order relaxed))
            (values cached #f))
          (begin
            (mutex-unlock! s.dfa-mu)
            (let ((compiled (compile-response-format->c-dfa spec)))
              (atomic-fxbox-fetch-add! s.dfa-compiled 1 (memory-order relaxed))
              (mutex-lock! s.dfa-mu)
              (let ((race (hash-get s.dfa-cache spec.key)))
                (cond
                 (race
                  (mutex-unlock! s.dfa-mu)
                  (c-kont-dfa-destroy compiled)
                  (atomic-fxbox-fetch-add! s.dfa-cache-hits 1 (memory-order relaxed))
                  (values race #f))
                 ((fx< (hash-length s.dfa-cache) %dfa-cache-max-entries)
                  (hash-put! s.dfa-cache spec.key compiled)
                  (mutex-unlock! s.dfa-mu)
                  (values compiled #f))
                 (else
                  (mutex-unlock! s.dfa-mu)
                  (values compiled #t)))))))))))

(def (req-push-event! (req : gen-req) (ev : :pair))
  => :void
  (using (r req :- gen-req)
    (if (and (not r.stream?) (eq? (car ev) 'done))
      ;; Lock-free `:std/sync/completion` fast path: zero mutex, zero condvar, zero append!
      (begin
        (completion-try-post! r.done-compl ev)
        (void))
      (begin
        (mutex-lock! r.ev-mutex)
        (set! r.ev-queue (append r.ev-queue (list ev)))
        (when (eq? (car ev) 'done)
          (set! r.ev-closed? #t))
        (condition-variable-broadcast! r.ev-cv)
        (mutex-unlock! r.ev-mutex)))))

(def (req-pop-event! (req : gen-req))
  => (Maybe :pair)
  (using (r req :- gen-req)
    (if (not r.stream?)
      (let ((ev (completion-wait! r.done-compl)))
        (if (pair? ev) ev #f))
      (begin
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
              (loop)))))))))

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
  (using ((s st :- server-state)
          (r req :- gen-req))
    (set! r.enqueued-at-s (now-s))
    (mutex-lock! s.q-mutex)
    (set! s.pending-reqs (append s.pending-reqs (list req)))
    (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

;;; Atomically converts 1 reserved tree-budget slot into 1 queued slot under `s.q-mutex`,
;;; keeping `queued + reserved` strictly invariant (zero double-counting; Lean Theorem 10).
(def (enqueue-reserved-request! (st : server-state) (req : gen-req) (budget :? tree-budget))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (set! r.enqueued-at-s (now-s))
    (mutex-lock! s.q-mutex)
    (when budget
      (using (b budget :- tree-budget)
        (let ((rem (atomic-fxbox-ref b.remaining (memory-order acquire))))
          (when (fx> rem 0)
            (atomic-fxbox-set! b.remaining (fx- rem 1) (memory-order release))
            (let ((cur-r (atomic-fxbox-ref s.reserved-queue (memory-order acquire))))
              (atomic-fxbox-set! s.reserved-queue (fxmax 0 (fx- cur-r 1)) (memory-order release)))))))
    (set! s.pending-reqs (append s.pending-reqs (list req)))
    (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

(def (try-enqueue-request! (st : server-state) (req : gen-req))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (mutex-lock! s.q-mutex)
    (let ((q (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
          (res (atomic-fxbox-ref s.reserved-queue (memory-order acquire))))
      (if (and (fx> s.max-queue 0) (fx>= (fx+ q res) s.max-queue))
        (begin
          (mutex-unlock! s.q-mutex)
          #f)
        (begin
          (set! r.enqueued-at-s (now-s))
          (set! s.pending-reqs (append s.pending-reqs (list req)))
          (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
          (condition-variable-signal! s.q-cv)
          (mutex-unlock! s.q-mutex)
          #t)))))

(def (try-reserve-tree-admission! (st : server-state) (requested : :fixnum))
  => (Maybe tree-budget)
  (using (s st :- server-state)
    (if (fx<= s.max-queue 0)
      (make-tree-budget (make-atomic-fxbox 0))
      (let ((cost (fxmin (fxmax 1 requested) s.max-queue)))
        (mutex-lock! s.q-mutex)
        (let ((q (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
              (r (atomic-fxbox-ref s.reserved-queue (memory-order acquire))))
          (if (fx<= (fx+ (fx+ q r) cost) s.max-queue)
            (begin
              (atomic-fxbox-fetch-add! s.reserved-queue cost (memory-order relaxed))
              (mutex-unlock! s.q-mutex)
              (make-tree-budget (make-atomic-fxbox cost)))
            (begin
              (mutex-unlock! s.q-mutex)
              #f)))))))

(def (release-tree-admission! (st : server-state) (budget :? tree-budget))
  => :void
  (using (s st :- server-state)
    (when budget
      (using (b budget :- tree-budget)
        (mutex-lock! s.q-mutex)
        (let ((rem (atomic-fxbox-ref b.remaining (memory-order acquire))))
          (when (fx> rem 0)
            (atomic-fxbox-set! b.remaining 0 (memory-order release))
            (let* ((r (atomic-fxbox-ref s.reserved-queue (memory-order acquire)))
                   (next (fxmax 0 (fx- r rem))))
              (atomic-fxbox-set! s.reserved-queue next (memory-order release)))))
        (mutex-unlock! s.q-mutex)))))

(def (record-queue-wait! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (fl> r.enqueued-at-s 0.0)
      (let ((wait-us (fxmax 0 (inexact->exact (round (* (- (now-s) r.enqueued-at-s) 1000000.0)))))
            (cap (vector-length s.qwait-ring)))
        (mutex-lock! s.qwait-mu)
        (let ((idx (atomic-fxbox-fetch-add! s.qwait-idx 1 (memory-order relaxed))))
          (vector-set! s.qwait-ring (fxmodulo idx cap) wait-us))
        (mutex-unlock! s.qwait-mu)))))

(def (%merge-sorted-fx (a : :list) (b : :list))
  => :list
  (cond
   ((null? a) b)
   ((null? b) a)
   ((<= (car a) (car b)) (cons (car a) (%merge-sorted-fx (cdr a) b)))
   (else (cons (car b) (%merge-sorted-fx a (cdr b))))))

(def (%sort-fx-list (xs : :list))
  => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((slow xs) (fast xs) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (%merge-sorted-fx (%sort-fx-list (reverse left)) (%sort-fx-list slow))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

(def (queue-wait-percentiles-ms (st : server-state))
  => :list
  (using (s st :- server-state)
    (let ((cap (vector-length s.qwait-ring)))
      (mutex-lock! s.qwait-mu)
      (let* ((total (atomic-fxbox-ref s.qwait-idx (memory-order acquire)))
             (n (fxmin total cap))
             (samples
              (let lp ((i 0 :- :fixnum) (acc '() :- :list))
                (if (fx< i n)
                  (lp (fx+ i 1) (cons (vector-ref s.qwait-ring i) acc))
                  acc))))
        (mutex-unlock! s.qwait-mu)
        (if (fx= n 0)
          (list 0 0.0 0.0 0.0)
          (let* ((sv (list->vector (%sort-fx-list samples)))
                 (p50 (vector-ref sv (fxquotient (fx* (fx- n 1) 50) 100)))
                 (p95 (vector-ref sv (fxquotient (fx* (fx- n 1) 95) 100)))
                 (p99 (vector-ref sv (fxquotient (fx* (fx- n 1) 99) 100))))
            (list total
                  (/ (exact->inexact p50) 1000.0)
                  (/ (exact->inexact p95) 1000.0)
                  (/ (exact->inexact p99) 1000.0))))))))

(def (reclaim-req-resources! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when r.step-bitset
      (c-kont-bitset-destroy r.step-bitset)
      (set! r.step-bitset #f))
    (when r.bitset
      (c-kont-bitset-destroy r.bitset)
      (set! r.bitset #f))
    (when (and r.dfa r.dfa-owned?)
      (c-kont-dfa-destroy r.dfa)
      (set! r.dfa #f)
      (set! r.dfa-owned? #f))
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
