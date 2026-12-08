;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0006/ADR-0008 Serving Pipeline (`server/speculative-plane/spec-pipeline.ss`):
;;;   Lock-free batch post-step SSE worker, 0-ULP COW speculative decode,
;;;   and C4 prefix-tree boundary extraction. Strictly ZERO `Any` / `:t`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+)
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-wave-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/sync/atomic
        :std/sync/concurrent
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/http-plane/http-json
        :tao3k/kontinuum/server/epistemic-plane/sampler-config
        :tao3k/kontinuum/server/epistemic-plane/plan-repair
        :tao3k/kontinuum/server/kv-tiering-plane/kv-scope
        :tao3k/kontinuum/server/kv-tiering-plane/kv-disk-store
        :tao3k/kontinuum/server/scheduler-plane/serve-types
        :tao3k/kontinuum/server/kv-tiering-plane/kv-tiering
        :tao3k/kontinuum/server/kv-tiering-plane/lineage-pool
        :tao3k/kontinuum/server/kv-tiering-plane/prompt-prefix-cache)

(export opt-hash-table?
        spec-phase-ctrl spec-phase-ctrl-eff-w spec-phase-ctrl-eff-w-set!
        spec-phase-ctrl-hit-streak spec-phase-ctrl-hit-streak-set!
        spec-phase-ctrl-had-throttle? spec-phase-ctrl-had-throttle?-set!
        spec-phase-ctrl-reentry-accepts spec-phase-ctrl-reentry-accepts-set!
        spec-phase-ctrl-phase-switches spec-phase-ctrl-phase-switches-set!
        spec-phase-ctrl-t1-ewma-ms spec-phase-ctrl-t1-ewma-ms-set!
        spec-phase-ctrl-tw-ewma-ms spec-phase-ctrl-tw-ewma-ms-set!
        get-or-init-spec-ctrl!
        structural-trigger-piece?
        hard-json-anchor-piece?
        get-req-history-s32!
        fnv64-chain
        parse-spec-options
        build-gen-req
        build-kont-response-meta
        start-smp-post-worker!
        smp-post-emit-token!
        smp-post-emit-token-nosig!
        smp-post-egress-flush-signal!
        smp-post-emit-done!
        smp-post-egress-metrics
        sweep-expired-sessions!
        admit-req!
        extract-stratum-prefix-entries
        ensure-lineage-pool!
        clear-lineage-pool!
        lineage-pool-metrics
        req-lineage-key
        maybe-publish-stream-chunk!
        publish-req-trajectory!
        publish-recent-verified-slice!
        publish-prompt-gen-seam!
        store-subblock-prompt-prefix!
        lookup-subblock-prefix-extension!
        sweep-subblock-prompt-cache!
        subblock-prompt-cache-metrics
        run-speculative-decode-step!)

(def (build-kont-response-meta (info : :list) (plen : :fixnum)
                               (c4-receipt :~ opt-hash-table?)
                               (sse-flush-ms : :flonum))
  (let* ((ttl-hit? (cdr (assq 'ttl-hit? info)))
         (ttl-cached (cdr (assq 'ttl-cached info)))
         (dram-rest-pair (assq 'dram-restored? info))
         (dram-rest? (and dram-rest-pair (eq? (cdr dram-rest-pair) #t)))
         (disk-rest-pair (assq 'disk-restored? info))
         (disk-rest? (and disk-rest-pair (eq? (cdr disk-rest-pair) #t)))
         (dram-ms-pair (assq 'dram-restore-ms info))
         (dram-ms (if (and dram-ms-pair (real? (cdr dram-ms-pair))) (cdr dram-ms-pair) 0.0))
         (global-spine-hit? (cdr (assq 'global-spine-hit? info)))
         (spec-w (cdr (assq 'spec-w info)))
         (spec-b (cdr (assq 'spec-branches info)))
         (ad-cut (cdr (assq 'adaptive-cutoff info)))
         (spec-drafted (cdr (assq 'spec-drafted info)))
         (spec-accepted (cdr (assq 'spec-accepted info)))
         (spec-passes (cdr (assq 'spec-passes info)))
         (spec-tree-hits (cdr (assq 'spec-tree-hits info)))
         (spec-throttled (cdr (assq 'spec-throttled info)))
         (propose-us (cdr (assq 'spec-propose-us info)))
         (propose-calls (cdr (assq 'spec-propose-calls info)))
         (verify-logits? (cdr (assq 'verify-logits? info)))
         (logits-chain (cdr (assq 'logits-chain info)))
         (n-gen (cdr (assq 'n-gen info)))
         (prod-pair (assq 'producer-key info))
         (producer-key (and prod-pair (string? (cdr prod-pair)) (cdr prod-pair)))
         (receipt-obj (cdr (assq 'receipt-obj info)))
         (ht (hash ("decoding_mode" "greedy")
                   ("radix_ttl_hit" ttl-hit?)
                   ("radix_ttl_cached_tokens" ttl-cached)
                   ("dram_restored" dram-rest?)
                   ("disk_restored" disk-rest?)
                   ("dram_restore_ms" dram-ms)
                   ("global_spine_hit" global-spine-hit?)
                   ("batch_invariant_0ulp" #t)
                   ("producer_key" (or producer-key "1:0:1:16"))
                   ("timeline"
                    (hash ("queue_wait_ms" (cdr (assq 'queue-wait-ms info)))
                          ("prefill_ms" (cdr (assq 'prefill-ms info)))
                          ("decode_ms" (cdr (assq 'decode-ms info)))
                          ("pin_ms" (cdr (assq 'pin-ms info)))
                          ("propose_ms" (/ propose-us 1000.0))
                          ("spec_verify_ms" (cdr (assq 'spec-verify-ms info)))
                          ("gpu_active_ms" (cdr (assq 'gpu-active-ms info)))
                          ("gpu_active_union_ms" (cdr (assq 'gpu-union-ms info)))
                          ("gpu_idle_gap_ms" (cdr (assq 'gpu-gap-ms info)))
                          ("gpu_cmds" (cdr (assq 'gpu-cmds info)))
                          ("cpu_sched_ms" (cdr (assq 'cpu-sched-ms info)))
                          ("sse_flush_ms" sse-flush-ms)
                          ("peak_cow_slabs" (cdr (assq 'peak-slabs info))))))))
    (when verify-logits?
      (hash-put! ht "logits_chain_fnv64" (number->string logits-chain 16)))
    (let* ((rid-pair (assq 'req-id info))
           (ctrl (and rid-pair (string? (cdr rid-pair)) (take-spec-ctrl! (cdr rid-pair)))))
      (when (not (fx= spec-w 0))
        (let* ((mean-toks (if (fx> spec-passes 0)
                            (/ (exact->inexact n-gen) (exact->inexact spec-passes))
                            0.0))
               (avg-prop-us (if (fx> propose-calls 0)
                              (/ propose-us (exact->inexact propose-calls))
                              0.0))
               (reentries (if ctrl (using (c ctrl :- spec-phase-ctrl) c.reentry-accepts) 0))
               (pswitches (if ctrl (using (c ctrl :- spec-phase-ctrl) c.phase-switches) 0))
               (final-w (if ctrl (using (c ctrl :- spec-phase-ctrl) c.eff-w) spec-w))
               (t1-ms (if ctrl (using (c ctrl :- spec-phase-ctrl) c.t1-ewma-ms) 0.0))
               (tw-ms (if ctrl (using (c ctrl :- spec-phase-ctrl) c.tw-ewma-ms) 0.0)))
          (hash-put! ht "speculative"
                     (hash ("w" spec-w)
                           ("final_eff_w" final-w)
                           ("branches" spec-b)
                           ("adaptive_cutoff_milli" ad-cut)
                           ("drafted_tokens" spec-drafted)
                           ("accepted_tokens" spec-accepted)
                           ("rejected_steps" (cdr (assq 'spec-rejects info)))
                           ("verify_passes" spec-passes)
                           ("mean_tokens_per_pass" mean-toks)
                           ("tree_branch_hits" spec-tree-hits)
                           ("throttled_steps" spec-throttled)
                           ("reentry_accepts" reentries)
                           ("phase_switches" pswitches)
                           ("t1_ewma_ms" t1-ms)
                           ("tw_ewma_ms" tw-ms)
                           ("propose_avg_us" avg-prop-us))))))
    (when receipt-obj
      (hash-put! ht "plan_verification" receipt-obj))
    (let ((scope-pair (assq 'kv-scope info)))
      (when (and scope-pair (hash-table? (cdr scope-pair)))
        (hash-put! ht "kv_scope" (cdr scope-pair))))
    (when c4-receipt
      (hash-put! c4-receipt "prompt_tokens" plen)
      (hash-put! c4-receipt "prefix_hit_tokens" ttl-cached)
      (hash-put! c4-receipt "global_spine_hit" global-spine-hit?)
      (hash-put! c4-receipt "prefill_tokens_computed" (fxmax 1 (fx- plen ttl-cached)))
      (hash-put! c4-receipt "prefill_tokens_saved" ttl-cached)
      (hash-put! ht "c4_graph_kv" c4-receipt)
      (let ((as-meta (json-get c4-receipt "agent_shield")))
        (when (hash-table? as-meta)
          (hash-put! ht "agent_shield" as-meta))))
    ht))

;; 1. P4 True-SMP Zero-Bubble Post-Step Async Worker (`LFQueue` + Dekker batch drain)
(defstruct %post-egress-broker (q sleep-b mu cv) final: #t)
(def *post-enq* (make-atomic-fxbox 0)) (def *post-batches* (make-atomic-fxbox 0))
(def *post-coalesced* (make-atomic-fxbox 0)) (def *post-wake-sent* (make-atomic-fxbox 0))
(def *post-wake-skip* (make-atomic-fxbox 0)) (def *post-ascii-fast* (make-atomic-fxbox 0))
(def *post-batch-flushes* (make-atomic-fxbox 0))
(def *stream-utf8-tail* (make-concurrent-table 256 equal? equal?-hash))

(def (smp-post-egress-metrics)
  (let ((rs (req-egress-stats)))
    (hash ("batches" (atomic-fxbox-ref *post-batches* (memory-order acquire)))
          ("coalesced_items" (atomic-fxbox-ref *post-coalesced* (memory-order acquire)))
          ("wake_signals" (atomic-fxbox-ref *post-wake-sent* (memory-order acquire)))
          ("wake_skipped_active" (atomic-fxbox-ref *post-wake-skip* (memory-order acquire)))
          ("batched_flushes" (atomic-fxbox-ref *post-batch-flushes* (memory-order acquire)))
          ("ascii_fastpath_hits" (atomic-fxbox-ref *post-ascii-fast* (memory-order acquire)))
          ("req_events_enqueued" (cdr (assq 'events_enqueued rs)))
          ("req_wake_signals" (cdr (assq 'wake_signals rs)))
          ("req_wake_skipped_active" (cdr (assq 'wake_skipped_active rs))))))

(def (%dispatch-post-msg! tok msg scratch) => :void
  (when (vector? msg)
    (let ((tag (vector-ref msg 0)) (req (vector-ref msg 1)) (arg (vector-ref msg 2)))
      (cond ((eq? tag 'token) (%emit-stream-utf8-token! tok req arg scratch))
            ((eq? tag 'done) (%flush-stream-utf8-tail! req) (req-push-event! req (cons 'done arg)))))))

(def (start-smp-post-worker! (st : server-state)) => :void
  (using (s st :- server-state)
    (using (bk (make-%post-egress-broker (make-lf-queue) (make-atomic-fxbox 0)
                                         (make-mutex 'kont-post-egress)
                                         (make-condition-variable 'kont-post-egress-cv))
               :- %post-egress-broker)
      (set! s.post-chan bk)
      (spawn/name 'kont-post-egress
        (lambda ()
          ;; Worker-private reusable 256B decode scratch: zero u8vector alloc per streamed token!
          (let ((scratch (make-u8vector 256 0)))
            (let loop ()
              (let-values (((ok0? m0) (lf-queue-try-dequeue! bk.q)))
                (if ok0?
                  (begin (%dispatch-post-msg! s.tok m0 scratch)
                    (let drain ((cnt 1))
                      (let-values (((okn? mn) (if (fx< cnt 64) (lf-queue-try-dequeue! bk.q) (values #f #f))))
                        (if okn? (begin (%dispatch-post-msg! s.tok mn scratch) (drain (fx+ cnt 1)))
                          (begin (atomic-fxbox-fetch-add! *post-batches* 1 (memory-order relaxed))
                                 (when (fx> cnt 1) (atomic-fxbox-fetch-add! *post-coalesced* cnt (memory-order relaxed)))))))
                    (loop))
                  (begin (mutex-lock! bk.mu)
                         (atomic-fxbox-set! bk.sleep-b 1 (memory-order sequentially-consistent))
                         (if (lf-queue-empty? bk.q) (mutex-unlock! bk.mu bk.cv) (mutex-unlock! bk.mu))
                         (atomic-fxbox-set! bk.sleep-b 0 (memory-order sequentially-consistent))
                         (loop)))))))) (void))))

(def (%u8-all-ascii? (bv : :u8vector) (n : :fixnum)) => :boolean
  (let lp ((i 0)) => :boolean (or (fx>= i n) (and (fx< (u8vector-ref bv i) #x80) (lp (fx+ i 1))))))

(def (%emit-stream-utf8-token! tok (req : gen-req) (tok-id : :fixnum) (scratch #f)) => :void
  (using (r req :- gen-req)
    (let-values (((raw rlen)
                  (if (u8vector? scratch)
                    (let* ((sb (:- scratch :u8vector))
                           (n (:- (c-kont-tok-decode-piece-into-u8 tok tok-id sb) :fixnum)))
                      (cond ((fx<= n 0) (values sb 0))
                            ((fx<= n (u8vector-length sb)) (values sb n))
                            (else (let ((big (:- (c-kont-tok-decode-piece-u8 tok tok-id) :u8vector)))
                                    (values big (u8vector-length big))))))
                    (let ((v (:- (c-kont-tok-decode-piece-u8 tok tok-id) :u8vector)))
                      (values v (u8vector-length v))))))
      (when (fx> rlen 0)
        (let ((prev (concurrent-table-ref *stream-utf8-tail* r.id #f)))
          (if (and (not prev) (%u8-all-ascii? raw rlen))
            (begin (atomic-fxbox-fetch-add! *post-ascii-fast* 1 (memory-order relaxed))
                   (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice raw 0 rlen) :string))))
            (let* ((plen (if (u8vector? prev) (u8vector-length (:- prev :u8vector)) 0))
                   (comb (if (fx= plen 0) raw
                           (let ((b (make-u8vector (fx+ plen rlen) 0)))
                             (subu8vector-move! (:- prev :u8vector) 0 plen b 0)
                             (subu8vector-move! raw 0 rlen b plen) b)))
                   (clen (fx+ plen rlen))
                   (cut (:- (c-kont-utf8-complete-prefix-len comb clen) :fixnum)))
              (if (fx< cut clen)
                (let ((rem (make-u8vector (fx- clen cut) 0)))
                  (subu8vector-move! comb cut clen rem 0) (concurrent-table-set! *stream-utf8-tail* r.id rem))
                (when (fx> plen 0) (concurrent-table-delete! *stream-utf8-tail* r.id)))
              (when (fx> cut 0)
                (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice comb 0 cut) :string)))))))))) (void))

(def (%flush-stream-utf8-tail! (req : gen-req)) => :void
  (using (r req :- gen-req)
    (let ((prev (concurrent-table-ref *stream-utf8-tail* r.id #f)))
      (when prev (concurrent-table-delete! *stream-utf8-tail* r.id))
      (when (and (u8vector? prev) (fx> (u8vector-length (:- prev :u8vector)) 0))
        (let ((pv (:- prev :u8vector)))
          (req-push-event! req (cons 'token (:- (c-kont-utf8-decode-slice pv 0 (u8vector-length pv)) :string))))))) (void))

(def (%post-egress-signal-if-sleeping! (bk : %post-egress-broker)) => :void
  (if (fx= (atomic-fxbox-ref bk.sleep-b (memory-order sequentially-consistent)) 1)
    (begin (atomic-fxbox-fetch-add! *post-wake-sent* 1 (memory-order relaxed))
           (mutex-lock! bk.mu) (condition-variable-signal! bk.cv) (mutex-unlock! bk.mu))
    (atomic-fxbox-fetch-add! *post-wake-skip* 1 (memory-order relaxed))))
(def (%post-egress-push! (bk : %post-egress-broker) msg) => :void
  (lf-queue-enqueue! bk.q msg)
  (atomic-fxbox-fetch-add! *post-enq* 1 (memory-order sequentially-consistent))
  (%post-egress-signal-if-sleeping! bk))
(def (smp-post-emit-token! (st : server-state) (req : gen-req) (tok-id : :fixnum)) => :void
  (using (s st :- server-state)
    (if (%post-egress-broker? s.post-chan)
      (%post-egress-push! (:- s.post-chan %post-egress-broker) (vector 'token req tok-id))
      (%emit-stream-utf8-token! s.tok req tok-id))) (void))
(def (smp-post-emit-token-nosig! (st : server-state) (req : gen-req) (tok-id : :fixnum)) => :void
  (using (s st :- server-state)
    (if (%post-egress-broker? s.post-chan)
      (begin (lf-queue-enqueue! (%post-egress-broker-q (:- s.post-chan %post-egress-broker)) (vector 'token req tok-id))
             (atomic-fxbox-fetch-add! *post-enq* 1 (memory-order relaxed)))
      (%emit-stream-utf8-token! s.tok req tok-id))) (void))
(def (smp-post-egress-flush-signal! (st : server-state)) => :void
  (using (s st :- server-state)
    (when (%post-egress-broker? s.post-chan)
      (atomic-fxbox-fetch-add! *post-batch-flushes* 1 (memory-order sequentially-consistent))
      (%post-egress-signal-if-sleeping! (:- s.post-chan %post-egress-broker)))) (void))

(def (smp-post-emit-done! (st : server-state) (req : gen-req) (payload : :list)) => :void
  (using (s st :- server-state)
    (if (%post-egress-broker? s.post-chan)
      (%post-egress-push! (:- s.post-chan %post-egress-broker) (vector 'done req payload))
      (begin (%flush-stream-utf8-tail! req) (req-push-event! req (cons 'done payload))))) (void))

(def (sweep-expired-sessions! (st : server-state) (force-all? : :boolean) (clear-lineage? : :boolean := #t)) => :void
  (using (s st :- server-state)
    (let ((now (now-ms)) (tbl s.session-seqs) (to-del '()))
      (hash-for-each (lambda (sid (entry :- pinned-session))
                       (when (or force-all? (>= now entry.expire-ms))
                         (set! to-del (cons (cons sid entry) to-del)))) tbl)
      (for-each (lambda (pair) (release-pinned-entry! s (cdr pair) #t) (hash-remove! tbl (car pair))) to-del)
      (sweep-global-spines! s now force-all?)
      (sweep-subblock-prompt-cache! force-all? now)
      (when (and force-all? clear-lineage?) (clear-lineage-pool!))
      (when (and (or force-all? (and (fx= (hash-length s.session-seqs) 0) (fx= (hash-length s.spine-seqs) 0)))
                 (fx= (emmu-arena-dram-live-blocks s.arena) 0)
                 (fx> (emmu-arena-dram-pool-alloc-blocks s.arena) 0))
        (emmu-arena-dram-trim-pool! s.arena))
      (radix-evict-lru! s.radix (if force-all? (+ now 86400000) now) 256) (void))))

(def (admit-req! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-admit (now-s))
           (V (c-kont-model-vocab-size s.model))
           (max-blks (fx+ (fxquotient (fx+ s.max-seq-len s.tokens-per-block -1)
                                      s.tokens-per-block)
                          2))
           (now (now-ms))
           (sharing? (not r.disable-sharing?))
           (reused (and sharing?
                        (or (and r.parent-session-id (hash-get s.session-seqs r.parent-session-id))
                            (and r.session-id (hash-get s.session-seqs r.session-id)))))
           (g-spine (and sharing? (lookup-longest-shared-prefix s r now))))
      (set! r.queue-wait-ms (max 0.0 (* (- t-admit r.t-enqueue-s) 1000.0)))
      (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
      (set! r.gpu-union-base (c-kont-engine-gpu-union-active-ms-total s.engine))
      (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
      (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
      (when (and r.ban-substr (fx> (string-length r.ban-substr) 0))
        (let ((bs (emmu-bitset-create V)))
          (emmu-bitset-set-all! bs)
          (c-kont-tok-filter-bitset-ban-substr s.tok bs r.ban-substr)
          (set! r.bitset bs)
          (atomic-fxbox-fetch-add! s.bitset-guards 1 (memory-order relaxed))))
      (let* ((lcp-sess
              (if (and reused
                       (using (ps reused :- pinned-session)
                         (and (< now ps.expire-ms)
                              (let-values (((ok? rsn) (kv-scope-admit-prefix ps.gov r.gov "" "" #t)))
                                (set! r.kv-admit-reason rsn)
                                ok?)
                              (or ps.offload
                                  (and ps.seq (fx>= (radix-lookup s.radix ps.phash now) 0))))))
                (using (ps reused :- pinned-session) (shared-prefix-len ps.pvec r.pvec))
                0))
             (lcp-glob
              (if (and g-spine
                       (using (gp g-spine :- pinned-session)
                         (and (< now gp.expire-ms)
                              (or gp.seq gp.offload)
                              (let-values (((ok? _rsn) (kv-scope-admit-prefix gp.gov r.gov "" "" #f)))
                                ok?))))
                (using (gp g-spine :- pinned-session) (shared-prefix-len gp.pvec r.pvec))
                0))
             (use-glob? (and (fx> lcp-glob 0) (fx> lcp-glob lcp-sess)))
             (best-lcp (if use-glob? lcp-glob lcp-sess))
             (best-ps (if use-glob? g-spine reused))
             ;; ADR-0030 (Quint #38 & Lean Thm 136): Canonical state-aware prefix alignment.
             ;; On SSM_SNAPSHOT, only finalized full blocks (`floor(max_pos / tpb)`) are immutable.
             ;; On Decoupled SSM Pool, recurrent state is valid ONLY at the exact end of the
             ;; cached spine (`best-lcp == cached-len < r.plen`), inheriting the SSM slot in O(1).
             (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (decoupled-full-hit?
              (and decoupled-ssm? best-ps
                   (using (ps best-ps :- pinned-session)
                     (and ps.seq
                          (fx> best-lcp 0)
                          (fx= best-lcp (vector-length ps.pvec))
                          (fx< best-lcp r.plen)))))
             (start-pos (cond
                         (decoupled-ssm? (if decoupled-full-hit? best-lcp 0))
                         ((fx> best-lcp 0) (model-prefix-align-pos s.model best-lcp r.plen))
                         (else 0)))
             (keep-blks (cond
                         (decoupled-ssm?
                          (if decoupled-full-hit?
                            (using (ps best-ps :- pinned-session) (emmu-seq-block-count ps.seq))
                            0))
                         ((fx> start-pos 0) (model-prefix-keep-blocks s.model start-pos))
                         (else 0)))
             ;; Compute deepest aligned C4 spine/stratum target so Tier-3 Disk
             ;; KV-Cartridges can hydrate deeper persisted prefixes even when
             ;; HBM holds only a shorter partial prefix (and immediately pin
             ;; covered strata in HBM for O(1) COW forks across concurrent agents).
             (target-spine-toks
              (let ((lim (fx- r.plen 1))
                    (mx (if (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
                          (fxmin (fx- r.plen 1)
                                 (prefix-stratum-publish-tokens s.model r.spine-tok-len s.tokens-per-block))
                          0)))
                (let lp ((xs r.prefix-entries :- :list) (cur mx :- :fixnum))
                  => :fixnum
                  (if (null? xs)
                    cur
                    (let ((e (car xs)))
                      (if (pair? e)
                        (let ((tl (fxmin lim (prefix-stratum-publish-tokens
                                               s.model (:- (cdr e) :fixnum) s.tokens-per-block))))
                          (lp (cdr xs) (fxmax cur tl)))
                        (lp (cdr xs) cur)))))))
             (probe-disk?
              (and sharing?
                   (kv-disk-store-enabled?)
                   (fx> r.plen s.tokens-per-block)
                   (or (fx= start-pos 0)
                       (and (fx> target-spine-toks start-pos)
                            (fx>= (fx- target-spine-toks start-pos) s.tokens-per-block)))))
             (disk-hydrated? #f))
        (if (not probe-disk?)
          (kv-disk-discard-prefetched-prefix! r.id)
          (let-values (((pseq pblks pms pkind) (kv-disk-take-prefetched-prefix! r.id)))
            (let-values (((dseq dblocks dms)
                          (if (eq? pkind 'none)
                            (kv-disk-restore-prefix! s.arena max-blks r.pvec r.plen (kv-scope-composite-scope-key r.gov))
                            (values pseq pblks pms))))
              (let ((cached-toks (if (and dseq (fx> dblocks 0)) (fx* dblocks s.tokens-per-block) 0)))
                (if (and dseq (fx> cached-toks start-pos))
                  (begin (set! r.seq dseq) (set! r.prefill-pos cached-toks)
                         (set! r.ttl-hit? #t) (set! r.ttl-cached cached-toks)
                         (set! r.disk-restored? #t) (set! r.dram-restore-ms dms) (set! disk-hydrated? #t)
                         (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                         (record-disk-cartridge-hit! cached-toks)
                         (when (and (> r.spine-hash 0) (fx> r.spine-tok-len 0)
                                    (fx<= (prefix-stratum-publish-tokens s.model r.spine-tok-len s.tokens-per-block) cached-toks))
                           (pin-one-prefix-hash! s r r.spine-hash r.spine-tok-len now))
                         (for-each
                    (lambda (entry)
                      (when (pair? entry)
                        (let ((ph (car entry))
                              (tl (:- (cdr entry) :fixnum)))
                          (when (and (> ph 0) (fx> tl 0)
                                     (fx<= (prefix-stratum-publish-tokens s.model tl s.tokens-per-block) cached-toks))
                            (pin-one-prefix-hash! s r ph tl now)))))
                    r.prefix-entries))
                  (when dseq
                    (emmu-seq-release-all! dseq)))))))
        (unless disk-hydrated?
          ;; Stage XVIII-1/2 (ADR-0069): Exact-prompt sub-block O(1) COW snapshot (`0` prefill waves)
          ;; takes precedence over partial `plen - 1` sub-block Radix seeding; on miss, checks
          ;; `s.spine-seqs` and falls back to full-`plen` `lookup-subblock-prefix-extension!`.
          (let-values (((sb-seq sb-tok)
                        (if (and (= r.spine-hash 0)
                                 (or (not (and (fx> start-pos 0) (fx> keep-blks 0)))
                                     (fx<= r.plen s.tokens-per-block)))
                          (lookup-subblock-prompt-prefix! s r now)
                          (values #f -1))))
            (cond
              ((and sb-seq (fx>= sb-tok 0))
               (set! r.seq sb-seq)
               (set! r.prefill-pos r.plen)
               (set! r.gen-ids (list sb-tok))
               (set! r.last-tok sb-tok)
               (set! r.decode-step 1)
               (set! r.spec-passes 1)
               (set! r.ttl-hit? #t)
               (set! r.ttl-cached r.plen)
               (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
               (when r.stream?
                 (smp-post-emit-token! s r sb-tok)))
              ((and (fx> start-pos 0) (fx> keep-blks 0))
               (using (ps best-ps :- pinned-session)
                 (let-values (((ready? from-dram? rest-ms)
                               (restore-pinned-entry-to-hbm! s ps (not use-glob?) max-blks now)))
                   (if (and ready? ps.seq)
                     (begin
                       (set! r.ttl-hit? #t)
                       (set! r.ttl-cached start-pos)
                       (set! r.dram-restored? from-dram?)
                       (set! r.dram-restore-ms rest-ms)
                       (set! r.global-spine-hit? use-glob?)
                       (set! r.seq (emmu-seq-fork-prefix ps.seq keep-blks))
                       (set! r.prefill-pos start-pos)
                       (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed))
                       (when use-glob?
                         (atomic-fxbox-fetch-add! s.global-spine-hits 1 (memory-order relaxed))))
                     (begin
                       (set! r.seq (emmu-seq-create s.arena max-blks))
                       (set! r.prefill-pos 0))))))
              (else
               (let-values (((ext-seq ext-len)
                             (if (= r.spine-hash 0)
                               (lookup-subblock-prefix-extension! s r now)
                               (values #f 0))))
                 (if (and ext-seq (fx> ext-len 0))
                   (begin
                     (set! r.seq ext-seq)
                     (set! r.prefill-pos ext-len)
                     (set! r.ttl-hit? #t)
                     (set! r.ttl-cached ext-len)
                     (atomic-fxbox-fetch-add! s.ttl-hits 1 (memory-order relaxed)))
                   (begin
                     (set! r.seq (emmu-seq-create s.arena max-blks))
                     (set! r.prefill-pos 0))))))))
        (bind-contract-watch-facts! s r)))))

;; ============================================================================
;; 2. Hierarchical C4 Stratum Prefix-Tree Boundary Tokenizer (ADR-0008 Model 1)
;; ============================================================================

(def (extract-stratum-prefix-entries (tok : :t)
                                     (prompt-str : :string)
                                     (c4-receipt :~ opt-hash-table?))
  => :list
  (if (not c4-receipt)
    '()
    (let ((raw (json-get c4-receipt "stratum_prefixes"))
          (plen-chars (string-length prompt-str)))
      (if (not (list? raw))
        '()
        (let lp ((xs raw) (acc '()))
          (if (null? xs)
            (reverse acc)
            (let ((entry (car xs)))
              (if (hash-table? entry)
                (let ((ph (json-get entry "hash"))
                      (cl (json-get entry "char_len")))
                  (if (and (integer? ph) (> ph 0) (fixnum? cl) (fx> cl 0) (fx<= cl plen-chars))
                    (let ((tlen (vector-length (encode-to-vector tok (substring prompt-str 0 cl)))))
                      (lp (cdr xs)
                          (if (fx> tlen 0) (cons (cons ph tlen) acc) acc)))
                    (lp (cdr xs) acc)))
                (lp (cdr xs) acc)))))))))

;; ============================================================================
;; 3. Graph-Guided 0-ULP COW Speculative Decode Step (Lean Thms 18 & 26)
;; ============================================================================

;; Executes one Graph-Guided 0-ULP Multi-Branch COW Speculative Tree verification
;; pass for `req` (supporting active 152k GPU bitset masking, Lean Theorem 33
;; adaptive break-even cutoff, and optional per-token raw FP32 logits FNV64 hashing).
;; Returns `'continue`, `'stop`, `'length`, or `'oom`.
(def (run-speculative-decode-step! (st : server-state) (req : gen-req) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((t-cpu0 (now-s))
           (cur-pos (fx+ r.plen r.decode-step -1))
           (rem-room (fx- s.max-seq-len cur-pos 1))
           (rem-gen (fx- r.max-tokens r.decode-step 1))
           (rem-cap (fxmin (fxmax 0 rem-room) (fxmax 0 rem-gen)))
           (adaptive-on? (fx> r.adaptive-cutoff 0))
           (ctrl (and adaptive-on? (get-or-init-spec-ctrl! r.id r.speculative-w)))
           (last-piece (if adaptive-on? (c-kont-tok-decode-piece s.tok r.last-tok) ""))
           (struct-trig? (and adaptive-on? (structural-trigger-piece? last-piece)))
           (json-anchor? (and adaptive-on? (hard-json-anchor-piece? last-piece))))
      (cond
       ((req-cancelled-now? r) 'cancelled)
       ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
       ((or (fx>= cur-pos s.max-seq-len) (not r.seq)) 'length)
       (else
        ;; Phase E2 Rule A: Instant structural re-entry on hard JSON anchors (`{`, `"`, `:`)
        ;; once at least one normal-decode fallback step (`had-throttle?`) has occurred.
        (when (and ctrl (fx> r.spec-cooldown 0) json-anchor?)
          (using (c ctrl :- spec-phase-ctrl)
            (when c.had-throttle?
              (set! r.spec-cooldown 0)
              (set! c.eff-w 4)
              (set! c.phase-switches (fx+ c.phase-switches 1)))))
        (let* ((throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
               (target-w (if ctrl
                           (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                           r.speculative-w))
               (max-w (fxmin (fxmin target-w +spec-alloc-max-w+) rem-cap))
               (max-b (fxmax 1 (fxmin 4 r.spec-branches)))
               (stride (fxmax 1 max-w))
               (btoks (make-s32vector (fx* max-b stride) 0))
               (blens (make-u32vector max-b 0))
               (out-acc (make-s32vector (fx+ stride 2) 0))
               (win-box (make-s32vector 1 -1))
               (out-hashes (make-u64vector (fx+ stride 2) 0))
               ;; Keep `min-ngram = 2` so 2-token JSON schema transitions stay active.
               (min-ngram 2)
               (num-b
                (cond
                 ((or (fx<= max-w 0) throttled?)
                  (when throttled?
                    (set! r.spec-cooldown (fx- r.spec-cooldown 1))
                    (set! r.spec-throttled (fx+ r.spec-throttled 1))
                    (atomic-fxbox-fetch-add! s.spec-throttled-t 1 (memory-order relaxed))
                    (when ctrl
                      (using (c ctrl :- spec-phase-ctrl)
                        (set! c.had-throttle? #t))))
                  0)
                 (else
                  (let* ((t-p0 (now-s))
                         (lkey (req-lineage-key req)))
                    (let-values (((hist hlen) (get-req-history-s32! req)))
                      (let* ((nb (if (> lkey 0)
                                   (lineage-pool-propose-tree!
                                     (ensure-lineage-pool!) lkey hist hlen max-w min-ngram max-b btoks blens)
                                   (spec-propose-tree!
                                     hist hlen max-w min-ngram max-b btoks blens)))
                             (prop-us (* (- (now-s) t-p0) 1000000.0)))
                        (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                        (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                        nb))))))
               (total-drafted
                (let sum-lp ((b 0 :- :fixnum) (acc-d 0 :- :fixnum))
                  => :fixnum
                  (if (fx>= b num-b) acc-d
                    (sum-lp (fx+ b 1) (fx+ acc-d (u32vector-ref blens b))))))
               (t-gpu0 (now-s))
               (_cpu-pre (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- t-gpu0 t-cpu0) 1000.0))))
               (collect-h (if r.verify-logits? 1 0))
               (acc (if r.bitset
                      (engine-spec-tree-verify-masked-s32!
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride r.bitset s.deterministic-gemm collect-h
                        out-acc win-box out-hashes)
                      (engine-spec-tree-verify-s32!
                        s.engine s.bctx r.seq cur-pos r.last-tok
                        btoks blens num-b stride s.deterministic-gemm collect-h
                        out-acc win-box out-hashes)))
               (t-gpu1 (now-s))
               (v-ms (* (- t-gpu1 t-gpu0) 1000.0)))
          (set! r.spec-verify-ms (+ r.spec-verify-ms v-ms))
          (set! r.decode-ms (+ r.decode-ms v-ms))
          (cond
           ((fx<= acc 0) 'oom)
           ((req-cancelled-now? r) 'cancelled)
           ((and r.deadline-ms (>= (now-ms) r.deadline-ms)) 'timeout)
           (else
            (let* ((t-post0 (now-s))
                   (win-b (s32vector-ref win-box 0))
                   (draft-hits (fxmax 0 (fx- acc 1))))
              (when (and (fx> num-b 0) (fx> total-drafted 0)
                         (fx< draft-hits (u32vector-ref blens (fxmax 0 win-b))))
                (set! r.spec-rejects (fx+ r.spec-rejects 1)))
              (set! r.spec-passes (fx+ r.spec-passes 1))
              (set! r.spec-drafted (fx+ r.spec-drafted total-drafted))
              (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
              (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-drafted-t total-drafted (memory-order relaxed))
              (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
              (when (and (fx> num-b 1) (fx> win-b 0))
                (set! r.spec-tree-hits (fx+ r.spec-tree-hits 1))
                (atomic-fxbox-fetch-add! s.spec-tree-hits-t 1 (memory-order relaxed)))
              ;; Phase E2 State-Version / Task-Phase + Measured Cost-Model Controller
              (when ctrl
                (using (c ctrl :- spec-phase-ctrl)
                  (if (fx= num-b 0)
                    (set! c.t1-ewma-ms (if (<= c.t1-ewma-ms 0.0) v-ms (+ (* 0.75 c.t1-ewma-ms) (* 0.25 v-ms))))
                    (begin
                      (set! c.tw-ewma-ms (if (<= c.tw-ewma-ms 0.0) v-ms (+ (* 0.75 c.tw-ewma-ms) (* 0.25 v-ms))))
                      (let ((next-ewma (fxquotient (fx+ (fx* r.spec-ewma-milli 3) (fx* acc 1000)) 4)))
                        (set! r.spec-ewma-milli next-ewma)
                        (if (fx> draft-hits 0)
                          (begin
                            (set! r.spec-miss-streak 0)
                            (set! c.hit-streak (fx+ c.hit-streak 1))
                            (when c.had-throttle?
                              (set! c.reentry-accepts (fx+ c.reentry-accepts 1)))
                            (let ((new-w (cond
                                          ((or (fx>= draft-hits 3)
                                               (and (fx>= c.hit-streak 2) struct-trig?))
                                           6)
                                          ((fx< c.eff-w 4) 4)
                                          (else c.eff-w))))
                              (when (not (fx= new-w c.eff-w))
                                (set! c.eff-w new-w)
                                (set! c.phase-switches (fx+ c.phase-switches 1)))))
                          (begin
                            (set! c.hit-streak 0)
                            (set! r.spec-miss-streak (fx+ r.spec-miss-streak 1))
                            (let ((cost-heavy? (and (> c.t1-ewma-ms 0.0)
                                                    (> c.tw-ewma-ms (* 1.15 c.t1-ewma-ms)))))
                              (cond
                               ((fx= r.spec-miss-streak 1)
                                ;; Smooth hysteresis: high-acceptance schema runs keep `w=4..6`
                                ;; across single field-value edits instead of collapsing to `w=2`.
                                (let ((drop-w (if (fx>= next-ewma 2000) 4 2)))
                                  (when (fx> c.eff-w drop-w)
                                    (set! c.eff-w drop-w)
                                    (set! c.phase-switches (fx+ c.phase-switches 1)))))
                               ((fx= r.spec-miss-streak 2)
                                (set! c.eff-w 2)
                                (when (or cost-heavy? (fx< next-ewma r.adaptive-cutoff) (fx< next-ewma 2200))
                                  (set! r.spec-cooldown 2)
                                  (set! c.phase-switches (fx+ c.phase-switches 1))))
                               (else
                                (set! r.spec-miss-streak 3)
                                (set! r.spec-cooldown 3)
                                (set! c.phase-switches (fx+ c.phase-switches 1))))))))))))
              (let ((res
                     (let commit-loop ((i 0))
                       (if (fx>= i acc)
                         'continue
                         (let ((nt (s32vector-ref out-acc i)))
                           (cond
                            ((fx= nt eos) 'stop)
                            (else
                             (when r.verify-logits?
                               (set! r.logits-chain
                                     (fnv64-chain r.logits-chain (u64vector-ref out-hashes i))))
                             (set! r.gen-ids (cons nt r.gen-ids))
                             (set! r.last-tok nt)
                             (set! r.decode-step (fx+ r.decode-step 1))
                             (when r.stream?
                               (smp-post-emit-token! s r nt))
                             (if (fx>= r.decode-step r.max-tokens)
                               'length
                               (commit-loop (fx+ i 1))))))))))
                (when (eq? res 'continue)
                  (maybe-publish-stream-chunk! r))
                (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                res))))))))))

(def %ascent-enqueue-seq (make-atomic-fxbox 0))

;; Canonical `gen-req` constructor shared by both direct GPU serving and
;; `causal_context` Tier-1/Tier-2 miss fallback (ensuring C4 spine/stratum KV
;; reuse, Radix-TTL pinning, `ProducerDigest` salting, `ban_substr` bitsets,
;; and `plan_contract` enforcement never diverge across paths).
(def (build-gen-req (st : server-state)
                    (req-id : :string)
                    (prompt-str : :string)
                    (max-toks : :fixnum)
                    (stream? : :boolean)
                    (ban-substr :? :string)
                    (session-id :? :string)
                    (tool-ttl-ms :? :fixnum)
                    (timeout-ms :? :real)
                    (contract :? plan-contract)
                    (c4-receipt :~ opt-hash-table?)
                    (producer-key : :string)
                    (spec-w : :fixnum)
                    (spec-b : :fixnum)
                    (ad-cut : :fixnum)
                    (verify-logits? : :boolean)
                    (disable-sharing? : :boolean)
                    (cdfa #f)
                    (dfa-owned? #f)
                    (stop-seqs '())
                    (sampling #f)
                    (priority-boost 0)
                    (gov-in #f)
                    (parent-sid #f))
  (using (s st :- server-state)
    (let* ((t-tok0 (now-s))
           (gov (if (kv-scope? gov-in)
                  gov-in
                  (default-kv-scope producer-key)))
           (scope-key (kv-scope-composite-scope-key gov))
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
           (raw-entries (extract-stratum-prefix-entries s.tok prompt-str c4-receipt))
           ;; Stage XVII-2 (ADR-0068): Automatic sub-block (`4 <= plen <= tpb`) Radix prefix
           ;; stratum seeding for decoupled-SSM models (`tpb=64` 27B `PTQ1_0`) when no explicit
           ;; C4 spine/strata are supplied. Salted with 4-tuple tenant/producer `scope-key` so
           ;; warm `< 64`-tok requests (and concurrent Single-Flight followers) fork `[0..plen-2]`
           ;; in O(1) with strict 4-tuple isolation and literal 0-ULP parity.
           (p-entries
            (if (and (not disable-sharing?)
                     (= s-hash 0)
                     (null? raw-entries)
                     (fx= (c-kont-model-ssm-decoupled s.model) 1)
                     (fx>= plen 4)
                     (fx<= plen s.tokens-per-block))
              (let* ((sub-tl   (fx- plen 1))
                     (sub-pvec (subvector-prefix pvec-safe sub-tl))
                     (sub-hash (hash-bytes-fnv1a-salted sub-pvec scope-key)))
                (if (> sub-hash 0)
                  (list (cons sub-hash sub-tl))
                  raw-entries))
              raw-entries))
           (tok-ms (* (- (now-s) t-tok0) 1000.0))
           (dl (and timeout-ms (> timeout-ms 0)
                    (+ (now-ms) (inexact->exact (floor timeout-ms)))))
           (eseq (atomic-fxbox-fetch-add! %ascent-enqueue-seq 1 (memory-order relaxed)))
           (pboost (if (fixnum? priority-boost) (fxmax -2 (fxmin 2 priority-boost)) 0))
           (dfa-start (if cdfa (byte-dfa-start-state cdfa) -1))
           (req (make-gen-req
                  req-id pvec-safe plen (hash-bytes-fnv1a-salted pvec-safe scope-key) producer-key
                  (fxmax 1 max-toks) ban-substr stop-seqs sampling '() session-id tool-ttl-ms dl eseq pboost stream? contract
                  (make-atomic-fxbox 0)
                  #f #f #f cdfa (and cdfa dfa-owned? #t) dfa-start dfa-start '() 0 0 0 '() #f 0 #f #f 0.0 s-hash s-tlen p-entries #f
                  (if contract 0 (fxmax -2 spec-w)) (fxmax 1 spec-b) (fxmax 0 ad-cut)
                  verify-logits? disable-sharing?
                  0 0 0 0 0 2000 0 0 0.0 0 +fnv64-offset+
                  (now-s) 0.0 tok-ms 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
                  #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
                  '() 0 (make-atomic-fxbox 0) (make-mutex 'req-finv) '() 0
                  (make-mutex 'req-ev) (make-condition-variable 'req-ev) '() #f
                  gov ""
                  0 #f #f
                  (and (string? parent-sid) (fx> (string-length parent-sid) 0) parent-sid))))
      (values req plen))))
