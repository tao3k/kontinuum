;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Fixed-Slot Gerbil v0.19 Typed Serving State, Request Lifecycle Mailbox,
;;; Transactional SSE Buffer, and Live Fact-Dependency Binding Helpers for
;;; `kontinuum-serve` (ADR-0005).

(import :std/os/device
        :std/sync/atomic
        :std/sync/completion
        :std/time/timeout
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/sampler-config
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/plan-repair
        :tao3k/kontinuum/server/kv-scope
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/checkpoint-protocol)

(export (struct-out pinned-session)
        (struct-out fanout-group)
        (struct-out gen-req)
        (struct-out server-state)
        req-needs-host-sampler?
        fanout-push-event!
        fanout-pop-event-timeout!
        env-int
        remove-eq
        shared-prefix-len
        take-recent-ids
        resolve-model-identity
        req-push-event!
        req-pop-event!
        req-pop-event-timeout!
        req-cancel!
        req-cancelled-now?
        enqueue-request!
        server-shutting-down?
        request-server-shutdown!
        reset-server-shutdown!
        reclaim-req-resources!
        flush-sse-buf!
        discard-sse-buf!
        req-consume-fact-invalidation!
        bind-req-fact-dep!
        bind-contract-watch-facts!
        subvector-prefix
        make-hbm-pinned-session
        await-pinned-prefetch!
        await-pinned-offload!
        abort-pinned-offload!
        release-pinned-entry!
        prefix-stratum-publish-tokens
        ensure-ssm-spine-headroom!
        pin-one-prefix-hash!
        pin-global-spine!
        lookup-longest-shared-prefix
        sweep-global-spines!
        await-engine-ticket-coop!
        release-sessions-and-await!)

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

;;; ADR-0021 (Quint Spec #29 & Lean Theorem 103): Path-rename-invariant model identity.
;;; Derives model identity strictly from explicit `KONTINUUM_MODEL_NAME` override or
;;; loaded container metadata (`kont_model_name(model)` -> GGUF `general.name` /
;;; HF `config.json` `_name_or_path` / structural `<Arch>-<L>L-<H>d`), never from
;;; directory or filename substring heuristics.
(def (resolve-model-identity model (override-name :? :string := #f))
  => :string
  (let ((env-name (or override-name (getenv "KONTINUUM_MODEL_NAME" #f))))
    (cond
     ((and (string? env-name) (fx> (string-length env-name) 0)) env-name)
     (model (:- (c-kont-model-name model) :string))
     (else "unknown-model"))))

;;; Fixed-slot Gerbil v0.19 typed session/spine entry pinned in Two-Tier HBM<->DRAM cache (ADR-0010 / ADR-0013 Stage 3A).
;;; `pf-state` & `off-state`: 0 = idle, 1 = SMP slice in flight, 2 = ready to commit, 3 = failed, 4 = slice-paused.
(defstruct pinned-session
  ((seq            :? :foreign)  ;; HBM kont_seq_t* when resident in HBM, #f when offloaded to DRAM
   (offload        :? :foreign)  ;; Host DRAM kont_offload_seq_t* when offloaded, #f when in HBM
   (pvec           :  :vector)
   (phash          :  :integer)
   (expire-ms      :  :integer)
   (producer-key   :  :string)
   (last-access-ms :- :integer)
   (block-count    :- :fixnum)
   (spine-hash     :  :integer)  ;; Shared C4 spine lineage hash (> 0) for Q2 group-coherent spill
   (pf-seq         :? :foreign)  ;; Disjoint reserved HBM kont_seq_t* during sliced/async restore
   (pf-state       :  AtomicFxBox)
   (pf-done        :? Completion)
   (pf-cursor      :- :fixnum)   ;; Next block index for sliced DRAM->HBM restore
   (pf-total       :- :fixnum)   ;; Total blocks for sliced DRAM->HBM restore
   (off-pending    :? :foreign)  ;; Staging kont_offload_seq_t* during sliced HBM->DRAM offload
   (off-state      :  AtomicFxBox)
   (off-done       :? Completion)
   (off-cursor     :- :fixnum)   ;; Next block index for sliced HBM->DRAM offload
   (off-total      :- :fixnum)   ;; Total blocks for sliced HBM->DRAM offload
   (off-is-session? :- :boolean)
   (gov            :  kv-scope))
  final: #t)

(def (make-hbm-pinned-session (seq : :foreign) (pvec : :vector) (phash : :integer)
                              (expire-ms : :integer) (producer-key : :string)
                              (now : :integer) (block-count : :fixnum)
                              (spine-hash : :integer := 0)
                              (gov : kv-scope := (default-kv-scope producer-key)))
  => pinned-session
  (make-pinned-session seq #f pvec phash expire-ms producer-key now block-count
                       spine-hash #f (make-atomic-fxbox 0) #f 0 0
                       #f (make-atomic-fxbox 0) #f 0 0 #f gov))

;;; ADR-0015 Request-Private Zero-Copy COW Multi-Choice Fan-Out Group (Quint #24 / Lean Thms 78-80).
(defstruct fanout-group
  ((n                   :  :fixnum)
   (plen                :  :fixnum)
   (leader-id           :  :string)
   (siblings            :- :list)      ;; follower gen-reqs (indices 1..n-1)
   (prefix-seq          :? :foreign)   ;; Zero-KV-copy COW `kont_seq_t*` snapshot (`O(prefix_blocks)` metadata)
   (shared-prompt-slabs :- :fixnum)
   (unforked-count      :- :fixnum)
   (fanned-out?         :- :boolean)
   (terminal-reason     :? :symbol)    ;; #f while running, else 'cancelled/'timeout/'oom
   (aborted?            :  AtomicFxBox)
   ;; Multiplexed parent mailbox: `(cons choice-index ev)` from all N choices (zero extra threads!).
   (mux-mu              :- :mutex)
   (mux-cv              :- :condvar)
   (mux-queue           :- :list))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed per-request state owned by the GPU scheduler.
(defstruct gen-req
  ((id               :  :string)
   (pvec             :  :vector)
   (plen             :  :fixnum)
   (phash            :  :integer)
   (producer-key     :  :string)
   (max-tokens       :  :fixnum)
   (ban-substr       :? :string)
   (stop-seqs        :  :list)
   (sampling         :? sampling-params)
   (logprob-entries  :- :list)
   (session-id       :? :string)
   (tool-ttl-ms      :? :fixnum)
   (deadline-ms      :? :integer)
   (enqueue-seq      :  :fixnum)
   (priority-boost   :  :fixnum)
   (stream?          :  :boolean)
   (contract         :? plan-contract)
   (cancelled?       :  AtomicFxBox)
   ;; Scheduler-owned mutable fields (touched only on scheduler thread once admitted):
   (seq              :? :foreign)
   (bitset           :? :foreign)
   (step-bitset      :? :foreign)
   (dfa              :? :foreign)
   (dfa-owned?       :- :boolean)
   (dfa-state        :- :fixnum)
   (ckpt-dfa-state   :- :fixnum)
   (repair-rules     :- :list)
   (prefill-pos      :- :fixnum)
   (decode-step      :- :fixnum)
   (last-tok         :- :fixnum)
   (gen-ids          :- :list)
   (ttl-hit?         :- :boolean)
   (ttl-cached       :- :fixnum)
   (dram-restored?   :- :boolean)
   (disk-restored?   :- :boolean)
   (dram-restore-ms  :- :flonum)
   ;; Cross-session hierarchical content-addressed C4 Prefix-Tree COW sharing (ADR-0008 Model 1):
   (spine-hash       :  :integer)
   (spine-tok-len    :  :fixnum)
   (prefix-entries   :  :list)
   (global-spine-hit? :- :boolean)
   ;; Structure-guided speculative COW tree & adaptive cutoff (w = window, k = continuation):
   (speculative-w    :  :fixnum)
   (spec-branches    :  :fixnum)
   (adaptive-cutoff  :  :fixnum)
   (verify-logits?   :  :boolean)
   (disable-sharing? :  :boolean)
   (spec-drafted     :- :fixnum)
   (spec-accepted    :- :fixnum)
   (spec-passes      :- :fixnum)
   (spec-tree-hits   :- :fixnum)
   (spec-throttled   :- :fixnum)
   (spec-ewma-milli  :- :fixnum)
   (spec-cooldown    :- :fixnum)
   (spec-miss-streak :- :fixnum)
   (spec-propose-us  :- :flonum)
   (spec-propose-calls :- :fixnum)
   (logits-chain     :- :integer)
   ;; Per-request execution timeline & stage breakdown (queue / prefill / decode / pin / verify / GPU):
   (t-enqueue-s      :  :flonum)
   (queue-wait-ms    :- :flonum)
   (cpu-sched-ms     :- :flonum)
   (sse-flush-ms     :- :flonum)
   (prefill-ms       :- :flonum)
   (decode-ms        :- :flonum)
   (pin-ms           :- :flonum)
   (spec-verify-ms   :- :flonum)
   (spec-rejects     :- :fixnum)
   (gpu-active-base  :- :flonum)
   (gpu-union-base   :- :flonum)
   (gpu-gap-base     :- :flonum)
   (gpu-cmds-base    :- :integer)
   ;; Clause-boundary SRFI-226 + Unified Checkpoint Protocol fields (verified plan repair):
   (ckpt             :? unified-checkpoint)
   (ckpt-saved?      :- :boolean)
   (ckpt-cut-policy  :- :symbol)
   (ckpt-step        :- :fixnum)
   (ckpt-pos         :- :fixnum)
   (ckpt-last-tok    :- :fixnum)
   (ckpt-gen-ids     :- :list)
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
   ;; Thread-safe event mailbox from scheduler -> HTTP handler thread:
   (ev-mutex         :- :mutex)
   (ev-cv            :- :condvar)
   (ev-queue         :- :list)
   (ev-closed?       :- :boolean)
   ;; Physical 4-tuple KV isolation scope `(domain, principal, restriction_digest, producer_key)`
   (gov              :  kv-scope)
   (kv-admit-reason  :- :string)
   ;; ADR-0018 Multi-Choice (`n > 1`) COW Fan-Out binding:
   (choice-index     :- :fixnum)
   (fanout           :? fanout-group)
   (fanout-forked?   :- :boolean)
   ;; Distributed Tree COW Parent Session Lineage:
   (parent-session-id :? :string))
  final: #t)

;;; Fixed-slot Gerbil v0.19 typed Global Continuous-Batching Server State.
(defstruct server-state
  ((model-name       :  :string)
   (model            :  :foreign)
   (tok              :  :foreign)
   (digit-table      :  :vector)
   (arena            :  :foreign)
   (engine           :  :foreign)
   (bctx             :  :foreign)
   (bctx-pf          :  :foreign)
   (radix            :  :foreign)
   (max-batch        :  :fixnum)
   (max-seq-len      :  :fixnum)
   (arena-blocks     :  :fixnum)
   (bytes-per-block  :  :fixnum)
   (tokens-per-block :  :fixnum)
   (prefill-chunk    :  :fixnum)
   (session-seqs     :~ hash-table?)
   (spine-seqs       :~ hash-table?)
   (facts            :  fact-store)
   (graph-kv         :  graph-kv-store)
   ;; P4 True-SMP Zero-Bubble Post-Step Vyukov Channel (Quint Spec #7 & Lean Thm 28):
   (post-chan        :- :object)
   ;; Pending request submission queue (HTTP threads -> scheduler thread;
   ;; BPE tokenization is 100% lock-free stateless across all SMP threads):
   (q-mutex          :- :mutex)
   (q-cv             :- :condvar)
   (pending-reqs     :- :list)
   (clear-sessions?  :  AtomicFxBox)
   (req-seq          :  AtomicFxBox)
   ;; Atomic telemetry counters:
   (active-reqs      :  AtomicFxBox)
   (queued-reqs      :  AtomicFxBox)
   (reqs-served      :  AtomicFxBox)
   (reqs-cancelled   :  AtomicFxBox)
   (reqs-timed-out   :  AtomicFxBox)
   (reqs-oom         :  AtomicFxBox)
   (toks-generated   :  AtomicFxBox)
   (ttl-hits         :  AtomicFxBox)
   (ttl-pins         :  AtomicFxBox)
   (global-spine-hits : AtomicFxBox)
   (spec-drafted-t   :  AtomicFxBox)
   (spec-accepted-t  :  AtomicFxBox)
   (spec-passes-t    :  AtomicFxBox)
   (spec-tree-hits-t :  AtomicFxBox)
   (spec-throttled-t :  AtomicFxBox)
   (bitset-guards    :  AtomicFxBox)
   (plan-repairs     :  AtomicFxBox)
   (sse-discarded-t  :  AtomicFxBox)
   ;; Bare-Pointer Linear Mode Custody (`KONTINUUM_LINEAR_MODE`):
   (linear-mode      :  :string)
   (linear-provider  :  :string)
   (linear-0ulp?     :  :boolean)
   (deterministic-gemm : :fixnum)
   ;; Hardware-Fence `wake_fd` -> Gambit `##wait-for-io!`,
   ;; Zero-Sleep Proactive COW Reclaim, & Native Gerbil Actor Telemetry:
   (pending-session-releases :- :list)
   (pending-release-waiters  :- :list)
   (sweep-needed?    :  AtomicFxBox)
   (wake-dev         :- :object)
   (wake-ofd         :- :fixnum)
   (engine-actor     :- :object)
   (io-wake-events   :  AtomicFxBox)
   (completion-fastpath-hits : AtomicFxBox)
   (zero-sleep-reclaims : AtomicFxBox)
   (actor-tree-runs  :  AtomicFxBox)
   (actor-branch-spawns : AtomicFxBox)
   (actor-rpc-calls  :  AtomicFxBox))
  final: #t)

(def (fanout-push-event! (fg : fanout-group) (choice-idx : :fixnum) (ev : :pair))
  => :void
  (using (g fg :- fanout-group)
    (mutex-lock! g.mux-mu)
    (set! g.mux-queue (append g.mux-queue (list (cons choice-idx ev))))
    (condition-variable-broadcast! g.mux-cv)
    (mutex-unlock! g.mux-mu)))

(def (fanout-pop-event-timeout! (fg : fanout-group) (timeout-s : :flonum))
  => :pair
  (using (g fg :- fanout-group)
    (mutex-lock! g.mux-mu)
    (let ((q g.mux-queue))
      (if (pair? q)
        (let ((item (car q)))
          (set! g.mux-queue (cdr q))
          (mutex-unlock! g.mux-mu)
          item)
        (let ((signaled? (mutex-unlock! g.mux-mu g.mux-cv timeout-s)))
          (if signaled?
            (begin
              (mutex-lock! g.mux-mu)
              (let ((q2 g.mux-queue))
                (if (pair? q2)
                  (let ((item (car q2)))
                    (set! g.mux-queue (cdr q2))
                    (mutex-unlock! g.mux-mu)
                    item)
                  (begin
                    (mutex-unlock! g.mux-mu)
                    (cons -1 (cons 'timeout #f))))))
            (cons -1 (cons 'timeout #f))))))))

(def (req-push-event! (req : gen-req) (ev : :pair))
  => :void
  (using (r req :- gen-req)
    (let ((fg r.fanout))
      (if fg
        (fanout-push-event! fg r.choice-index ev)
        (begin
          (mutex-lock! r.ev-mutex)
          (set! r.ev-queue (append r.ev-queue (list ev)))
          (when (eq? (car ev) 'done)
            (set! r.ev-closed? #t))
          (condition-variable-broadcast! r.ev-cv)
          (mutex-unlock! r.ev-mutex))))))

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

(def (req-needs-host-sampler? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (sampling-params-needs-host-sampler? r.sampling)))

(def %server-shutting-down (make-atomic-fxbox 0))

(def (server-shutting-down?)
  => :boolean
  (fx> (atomic-fxbox-ref %server-shutting-down (memory-order acquire)) 0))

(def (reset-server-shutdown!)
  => :void
  (atomic-fxbox-set! %server-shutting-down 0 (memory-order release))
  (void))

(def (request-server-shutdown! (st : server-state))
  => :void
  (using (s st :- server-state)
    (when (fx= (atomic-fxbox-swap! %server-shutting-down 1 (memory-order acquire-release)) 0)
      (mutex-lock! s.q-mutex)
      (condition-variable-broadcast! s.q-cv)
      (mutex-unlock! s.q-mutex))))

(def (enqueue-request! (st : server-state) (req : gen-req))
  => :void
  (using (s st :- server-state)
    (mutex-lock! s.q-mutex)
    (set! s.pending-reqs (append s.pending-reqs (list req)))
    (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order relaxed))
    (condition-variable-signal! s.q-cv)
    (mutex-unlock! s.q-mutex)))

(def (reclaim-req-resources! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (when r.step-bitset
      (c-kont-bitset-destroy r.step-bitset)
      (set! r.step-bitset #f))
    (when (and r.dfa r.dfa-owned?)
      (c-kont-dfa-destroy r.dfa))
    (set! r.dfa #f)
    (set! r.dfa-owned? #f)
    (when r.bitset
      (c-kont-bitset-destroy r.bitset)
      (set! r.bitset #f))
    (when r.ckpt
      (release-unified-checkpoint! r.ckpt)
      (set! r.ckpt #f))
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

(def (subvector-prefix (v : :vector) (n : :fixnum))
  => :vector
  (let* ((k (fxmin n (vector-length v)))
         (out (make-vector k 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i k)
        (vector-set! out i (vector-ref v i))
        (lp (fx+ i 1))))
    out))

;; Join barrier for any in-flight SMP async DRAM->HBM slice (Quint Specs #18 & #23)
;; via upstream `:std/sync/completion` (zero manual mutex/condvar wait loop).
(def (await-pinned-prefetch! (entry : pinned-session))
  => :fixnum
  (using (ps entry :- pinned-session)
    (let ((st (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
      (if (not (fx= st 1))
        st
        (let ((comp ps.pf-done))
          (when comp
            (completion-wait! comp))
          (atomic-fxbox-ref ps.pf-state (memory-order acquire)))))))

;; Join barrier for any in-flight SMP sliced HBM->DRAM offload slice (Quint Spec #23).
(def (await-pinned-offload! (entry : pinned-session))
  => :fixnum
  (using (ps entry :- pinned-session)
    (let ((st (atomic-fxbox-ref ps.off-state (memory-order acquire))))
      (if (not (fx= st 1))
        st
        (let ((comp ps.off-done))
          (when comp
            (completion-wait! comp))
          (atomic-fxbox-ref ps.off-state (memory-order acquire)))))))

;; Safe mid-slice offload abort / hit-rescue (Lean Theorem 76): waits for any active slice,
;; frees staging DRAM slots cleanly, and leaves `ps.seq` 100% intact in HBM (0 leaks!).
(def (abort-pinned-offload! (entry : pinned-session))
  => :void
  (using (ps entry :- pinned-session)
    (await-pinned-offload! ps)
    (set! ps.off-done #f)
    (when ps.off-pending
      (c-kont-offload-seq-destroy ps.off-pending)
      (set! ps.off-pending #f))
    (set! ps.off-cursor 0)
    (set! ps.off-total 0)
    (atomic-fxbox-set! ps.off-state 0 (memory-order release))
    (void)))

;; Canonical zero-leak, zero-UAF destructor for a two-tier `pinned-session` (HBM, DRAM, or slicing).
(def (release-pinned-entry! (st : server-state) (entry : pinned-session) (is-session? : :boolean))
  => :void
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (await-pinned-prefetch! ps)
    (set! ps.pf-done #f)
    (when ps.pf-seq
      (c-kont-seq-release-all ps.pf-seq)
      (set! ps.pf-seq #f))
    (set! ps.pf-cursor 0)
    (set! ps.pf-total 0)
    (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
    (abort-pinned-offload! ps)
    (when ps.seq
      (when is-session?
        (c-kont-radix-release s.radix ps.phash))
      (c-kont-seq-release-all ps.seq)
      (set! ps.seq #f))
    (when ps.offload
      (c-kont-offload-seq-destroy ps.offload)
      (set! ps.offload #f))
    (void)))

;; Canonical stratum publication length shared across HBM Global Spine,
;; Single-Flight prefill coalescing, Tier-3 disk cartridges, and Continuation VM.
;; On decoupled SSM pools, `raw-tl >= tpb` aligns to exact KV-block boundaries
;; (`floor(raw-tl / tpb) * tpb`) for zero partial-KV COW copies and Tier-3 disk
;; cartridge parity; sub-block spines (`0 < raw-tl < tpb`) publish at exact `raw-tl`.
(def (prefix-stratum-publish-tokens (model : :foreign) (raw-tl : :fixnum) (tpb : :fixnum))
  => :fixnum
  (cond
   ((fx<= raw-tl 0) 0)
   ((fx= (c-kont-model-ssm-decoupled model) 1)
    (if (fx>= raw-tl (fxmax 1 tpb))
      (c-kont-model-prefix-publish-tokens model raw-tl)
      raw-tl))
   (else
    (c-kont-model-prefix-publish-tokens model raw-tl))))

;; Bound decoupled SSM pool residency for pinned HBM spines via LRU eviction so
;; cached C4 strata never starve active decoding streams on 24--32 GB hosts.
;; Returns `#t` when at least 1 free SSM slot remains for the caller's next COW split.
(def (ensure-ssm-spine-headroom! (st : server-state) (keep-phash : :integer))
  => :boolean
  (using (s st :- server-state)
    (if (not (fx= (c-kont-model-ssm-decoupled s.model) 1))
      #t
      (let* ((cap (c-kont-arena-ssm-capacity s.arena))
             (act (atomic-fxbox-ref s.active-reqs (memory-order acquire)))
             (reserve (fxmin (fxmax 1 (fxquotient cap 3)) (fxmax 1 (fx+ act 1)))))
        (let evict-lp ()
          (let ((free-now (fxmax 0 (fx- cap (c-kont-arena-ssm-live-slots s.arena)))))
            (if (fx>= free-now reserve)
              #t
              (let ((vic-k #f)
                    (vic-ps #f)
                    (vic-ts 0))
                (hash-for-each
                  (lambda (k (ps :- pinned-session))
                    (when (and (not (equal? k keep-phash)) ps.seq
                               (or (not vic-ps) (< ps.last-access-ms vic-ts)))
                      (set! vic-k k)
                      (set! vic-ps ps)
                      (set! vic-ts ps.last-access-ms)))
                  s.spine-seqs)
                (if vic-ps
                  (begin
                    (release-pinned-entry! s vic-ps #f)
                    (hash-remove! s.spine-seqs vic-k)
                    (evict-lp))
                  (fx>= free-now 1))))))))))

(def (pin-one-prefix-hash! (st : server-state) (req : gen-req) (phash : :integer)
                           (tok-len : :fixnum) (now : :integer))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    ;; State-aware stratum publication length and blocks:
    ;; on decoupled SSM pools, recurrent state is valid ONLY at the exact moment
    ;; `r.prefill-pos == pub-toks` (mid-prefill chunk-clamped boundary or exact full prompt),
    ;; preserving both GQA KV blocks and the exact terminal SSM slot via full `fork`.
    (let* ((decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
           (raw-pub (if (and decoupled-ssm? (fx= tok-len r.plen))
                      r.plen
                      (prefix-stratum-publish-tokens s.model tok-len s.tokens-per-block)))
           (pub-toks (cond
                      (decoupled-ssm?
                       (if (and (fx> raw-pub 0) (fx= r.prefill-pos raw-pub)) raw-pub 0))
                      (else raw-pub)))
           (keep-blks (cond
                       (decoupled-ssm?
                        (if (and (fx> pub-toks 0) r.seq) (c-kont-seq-block-count r.seq) 0))
                       ((fx> pub-toks 0) (c-kont-model-prefix-keep-blocks s.model pub-toks))
                       (else 0))))
      (when (and (> phash 0) (fx> pub-toks 0) (fx> keep-blks 0) r.seq)
        (let* ((ttl (or r.tool-ttl-ms 600000))
               (existing (hash-get s.spine-seqs phash)))
          (cond
           ((or (not existing)
                (using (ps existing :- pinned-session)
                  (or (>= now ps.expire-ms)
                      (and decoupled-ssm? (not (fx= (vector-length ps.pvec) pub-toks)))
                      (let-values (((ok? _rsn) (kv-scope-admit-prefix ps.gov r.gov "" "" #f)))
                        (not ok?)))))
            (when existing
              (release-pinned-entry! s existing #f)
              (hash-remove! s.spine-seqs phash))
            (when (or (not decoupled-ssm?) (ensure-ssm-spine-headroom! s phash))
              (let ((forked (if decoupled-ssm?
                              (c-kont-seq-fork r.seq)
                              (c-kont-seq-fork-prefix r.seq keep-blks))))
                (when forked
                  (hash-put! s.spine-seqs phash
                             (make-hbm-pinned-session forked
                                                      (subvector-prefix r.pvec pub-toks)
                                                      phash
                                                      (+ now ttl)
                                                      r.producer-key
                                                      now
                                                      (c-kont-seq-block-count forked)
                                                      phash
                                                      r.gov))))))
           (else
            ;; Refresh TTL & LRU access timestamp on matching live global spine so session
            ;; and spine expiration stay aligned on follow-up turns.
            (using (ps existing :- pinned-session)
              (set! ps.expire-ms (+ now ttl))
              (set! ps.last-access-ms now)))))))))

(def (pin-global-spine! (st : server-state) (req : gen-req) (now : :integer))
  => :void
  (using (r req :- gen-req)
    (when (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
      (pin-one-prefix-hash! st req r.spine-hash r.spine-tok-len now))
    (for-each
      (lambda (entry)
        (when (pair? entry)
          (pin-one-prefix-hash! st req (car entry) (cdr entry) now)))
      r.prefix-entries)))

(def (lookup-longest-shared-prefix (st : server-state) (req : gen-req) (now : :integer))
  => (Maybe pinned-session)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((best #f)
          (best-len 0)
          (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1)))
      (def (consider! phash)
        (when (> phash 0)
          (let ((cand (hash-get s.spine-seqs phash)))
            (when cand
              (using (ps cand :- pinned-session)
                (when (and (< now ps.expire-ms)
                           (or ps.seq (and (not decoupled-ssm?) ps.offload)))
                  (let-values (((ok? rsn) (kv-scope-admit-prefix ps.gov r.gov "" "" #t)))
                    (if ok?
                      (let ((m (shared-prefix-len ps.pvec r.pvec)))
                        ;; On decoupled SSM pools, skip partial-prefix matches so a longer
                        ;; diverged stratum never shadows a valid exact shorter stratum!
                        (when (and (fx> m best-len)
                                   (or (not decoupled-ssm?)
                                       (and (fx= m (vector-length ps.pvec)) (fx< m r.plen))))
                          (set! best cand)
                          (set! best-len m)
                          (set! r.kv-admit-reason rsn)))
                      (set! r.kv-admit-reason rsn)))))))))
      (for-each
        (lambda (entry)
          (when (pair? entry) (consider! (car entry))))
        r.prefix-entries)
      (consider! r.spine-hash)
      ;; Stage XVII-2 (ADR-0068): On decoupled-SSM models when no explicit C4 `spine-hash`
      ;; is pinned, also scan the bounded `s.spine-seqs` table for exact sub-block/prompt
      ;; prefix extensions (`len(ps.pvec) < r.plen`, gated by strict 4-tuple `kv-scope-admit-prefix`)
      ;; so multi-turn follow-ups reuse cached short prompt prefixes in O(1).
      (when (and decoupled-ssm? (= r.spine-hash 0) (not best))
        (hash-for-each
          (lambda (ph _ps) (consider! ph))
          s.spine-seqs))
      best)))

(def (sweep-global-spines! (st : server-state) (now : :integer) (force-all? : :boolean))
  => :void
  (using (s st :- server-state)
    (let ((tbl s.spine-seqs)
          (to-del '()))
      (hash-for-each
        (lambda (sh (entry :- pinned-session))
          (when (or force-all? (>= now entry.expire-ms))
            (set! to-del (cons (cons sh entry) to-del))))
        tbl)
      (for-each
        (lambda (pair)
          (release-pinned-entry! s (cdr pair) #f)
          (hash-remove! tbl (car pair)))
        to-del))))

;; ============================================================================
;; Event-Driven Hardware-Fence Wakeup (`##wait-for-io!`) & Zero-Sleep
;; Proactive COW Session Reclamation (`ActorSmpZeroSleepWakeup.lean`).
;; ============================================================================

(def %gpu-wake-buf (make-u8vector 64 0))
(def %gpu-wake-timeout (IOTimeout 0.05))

(def (%drain-wake-pipe! wake-dev (buf : :u8vector))
  => :void
  (let lp ()
    (let ((n (device-read wake-dev buf 0 (u8vector-length buf))))
      (when (and (fixnum? n) (fx> n 0))
        (lp)))))

;; Proved lost-wakeup-free order (`ActorSmpZeroSleepWakeup.lean`):
;; drain stale bytes BEFORE acquire-recheck of hardware fence status.
(def (await-engine-ticket-coop! (st : server-state) ticket (bctx : :foreign))
  => :fixnum
  (using (s st :- server-state)
    (let ((eng s.engine)
          (wdev s.wake-dev)
          (wbuf %gpu-wake-buf))
      (if (not (fx= (c-kont-engine-ticket-status eng ticket) 0))
        (atomic-fxbox-fetch-add! s.completion-fastpath-hits 1 (memory-order relaxed))
        (let wait ()
          (when (fx= (c-kont-engine-ticket-status eng ticket) 0)
            (if wdev
              (begin
                (%drain-wake-pipe! wdev wbuf)
                (when (fx= (c-kont-engine-ticket-status eng ticket) 0)
                  (device-wait-input! wdev %gpu-wake-timeout)
                  (atomic-fxbox-fetch-add! s.io-wake-events 1 (memory-order relaxed))
                  (%drain-wake-pipe! wdev wbuf)))
              (thread-yield!))
            (wait))))
      (c-kont-engine-batch-await eng ticket bctx))))

;; Zero-sleep single-writer COW session release barrier via `:std/sync/completion`.
(def (release-sessions-and-await! (st : server-state) (sids : :list))
  => :void
  (using (s st :- server-state)
    (when (pair? sids)
      (let ((done (make-completion 'kont-reclaim-done)))
        (mutex-lock! s.q-mutex)
        (set! s.pending-session-releases (append s.pending-session-releases sids))
        (set! s.pending-release-waiters (cons done s.pending-release-waiters))
        (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release))
        (condition-variable-broadcast! s.q-cv)
        (mutex-unlock! s.q-mutex)
        (completion-wait! done)
        (void)))))
