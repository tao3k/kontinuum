;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Server.SpeculativePlane.DecodeStep
;;; Feature: speculative-pipeline-vsync-lifecycle-closure
;;;
;;; Entropy-Law VSync-bounded four-tier speculative decode step, online
;;; break-even fast-bypass, Tier-0 forced-span short-circuit, bounds-checked
;;; winning-branch accounting, deterministic abort reclamation, and response
;;; metadata builder. Strictly ZERO `Any` / `:t`, ZERO FFI.

(import :std/sync/atomic
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/lineage-session/session
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/broker)

(export spec-estimate-verify-slice-us
        spec-vsync-clamped-dimensions
        spec-break-even-admissible?
        spec-forced-span-admissible?
        spec-valid-winning-branch?
        spec-cleanup-aborted-req!
        spec-apply-forced-span-tokens!
        spec-decode-step-metrics
        build-kont-response-meta
        run-speculative-decode-step!)

(def +spec-vsync-max-tree-nodes+ 16)
(def +spec-vsync-max-slice-us+ 1500)
(def +spec-vsync-base-verify-us+ 600)
(def +spec-vsync-per-node-us+ 55)
(def +spec-break-even-warmup-tries+ 4)
(def +spec-break-even-wave-cost-us+ 1200)
(def +spec-break-even-ranker-cost-us+ 300)

(def *spec-vsync-clamped-steps* (make-atomic-fxbox 0))
(def *spec-cold-bypass-steps* (make-atomic-fxbox 0))
(def *spec-forced-span-tokens* (make-atomic-fxbox 0))
(def *spec-aborted-cleanups* (make-atomic-fxbox 0))
(def *spec-oob-branch-guards* (make-atomic-fxbox 0))
(def *spec-pressure-collapse-steps* (make-atomic-fxbox 0))

;; Estimated GPU verify slice duration in microseconds for `tree-nodes`.
(def (spec-estimate-verify-slice-us (tree-nodes : :fixnum)) => :fixnum
  (let ((n (fxmax 0 tree-nodes)))
    (fx+ +spec-vsync-base-verify-us+ (fx* n +spec-vsync-per-node-us+))))

;; Dual-constraint hardware-adaptive VSync tree-width clamp (`REQ-SPVL-3`):
;; Guarantees `1 <= eff-b <= 4`, `eff-b * eff-w <= eff-max-nodes <= 16`, and
;; `spec-estimate-verify-slice-us (eff-b * eff-w) <= eff-max-slice-us <= 1500`.
;; Collapses `eff-w` to `0` when `pressure-level >= 2` (breaker OPEN / critical).
(def (spec-vsync-clamped-dimensions (req-branches : :fixnum)
                                    (req-width : :fixnum)
                                    (rem-cap : :fixnum)
                                    (vsync-cap-us : :fixnum := +wh-default-vsync-cap-us+)
                                    (pressure-level : :fixnum := 0))
  (let* ((eff-b (fxmax 1 (fxmin 4 req-branches)))
         (cap-w (fxmax 0 (fxmin req-width rem-cap))))
    (if (fx<= cap-w 0)
      (values eff-b 0)
      (let-values (((wh-nodes _wh-slice)
                    (wave-horizon-vsync-spec-bounds
                      vsync-cap-us pressure-level
                      +spec-vsync-base-verify-us+ +spec-vsync-per-node-us+)))
        (if (fx<= wh-nodes 0)
          (values eff-b 0)
          (let* ((pareto-nodes (vsync-tree-width-clamp +spec-vsync-max-tree-nodes+
                                                       +spec-vsync-per-node-us+))
                 (node-cap (fxmin wh-nodes pareto-nodes))
                 (eff-w (fxmin cap-w (fxquotient node-cap eff-b))))
            (values eff-b eff-w)))))))

;; Online break-even fast-bypass gate (`REQ-SPVL-3`):
;; Keeps drafting active during warmup (`tries < warmup-tries`), then requires
;; `hits * wave-cost-us > tries * ranker-cost-us` to avoid cold-novelty tax.
(def (spec-break-even-admissible? (hits : :fixnum)
                                  (tries : :fixnum)
                                  (warmup-tries : :fixnum := +spec-break-even-warmup-tries+)
                                  (wave-cost-us : :fixnum := +spec-break-even-wave-cost-us+)
                                  (ranker-cost-us : :fixnum := +spec-break-even-ranker-cost-us+))
  => :boolean
  (if (fx< tries (fxmax 0 warmup-tries))
    #t
    (> (* (max 0 hits) (max 1 wave-cost-us))
       (* (max 0 tries) (max 1 ranker-cost-us)))))

;; Tier-0 deterministic forced-span admissibility (`|O(C)| = 1`).
(def (spec-forced-span-admissible? forced-toks) => :boolean
  (cond
   ((pair? forced-toks) #t)
   ((s32vector? forced-toks) (fx> (s32vector-length (:- forced-toks :s32vector)) 0))
   ((vector? forced-toks) (fx> (vector-length (:- forced-toks :vector)) 0))
   (else #f)))

;; Strict winning-branch bounds predicate (`REQ-SPVL-4`).
(def (spec-valid-winning-branch? (win-b : :fixnum) (num-b : :fixnum)) => :boolean
  (and (fx>= win-b 0) (fx< win-b num-b)))

;; Deterministic terminal-abort resource reclamation (`REQ-SPVL-2`):
;; Reclaims both `*spec-ctrl-tbl*` and `*stream-utf8-tail*` immediately on
;; `'cancelled`, `'timeout`, or `'oom`.
(def (spec-cleanup-aborted-req! (req-id : :string)) => :void
  (let ((had-ctrl? (and (take-spec-ctrl! req-id) #t))
        (had-tail? (fanout-post-discard-stream-tail! req-id)))
    (when (or had-ctrl? had-tail?)
      (atomic-fxbox-fetch-add! *spec-aborted-cleanups* 1 (memory-order relaxed))))
  (void))

;; Tier-0 Forced-Span P-Core emission (`|O(C)| = 1`, `0` neural verify waves).
(def (spec-apply-forced-span-tokens! (st : server-state)
                                     (req : gen-req)
                                     (forced-toks : :list)
                                     (eos : :fixnum)) => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let lp ((xs forced-toks :- :list) (emitted 0 :- :fixnum)) => :symbol
      (cond
       ((null? xs)
        (when (fx> emitted 0)
          (atomic-fxbox-fetch-add! *spec-forced-span-tokens* emitted (memory-order relaxed)))
        'continue)
       (else
        (let ((nt (:- (car xs) :fixnum)))
          (cond
           ((fx= nt eos)
            (when (fx> emitted 0)
              (atomic-fxbox-fetch-add! *spec-forced-span-tokens* emitted (memory-order relaxed)))
            'stop)
           (else
            (set! r.gen-ids (cons nt r.gen-ids))
            (set! r.last-tok nt)
            (set! r.decode-step (fx+ r.decode-step 1))
            (when r.stream?
              (fanout-post-emit-token! s r nt))
            (if (fx>= r.decode-step r.max-tokens)
              (begin
                (atomic-fxbox-fetch-add! *spec-forced-span-tokens* (fx+ emitted 1) (memory-order relaxed))
                'length)
              (lp (cdr xs) (fx+ emitted 1)))))))))))

(def (spec-decode-step-metrics)
  (hash ("vsync_max_tree_nodes" +spec-vsync-max-tree-nodes+)
        ("vsync_max_slice_us" +spec-vsync-max-slice-us+)
        ("vsync_clamped_steps" (atomic-fxbox-ref *spec-vsync-clamped-steps* (memory-order acquire)))
        ("cold_bypass_steps" (atomic-fxbox-ref *spec-cold-bypass-steps* (memory-order acquire)))
        ("forced_span_tokens" (atomic-fxbox-ref *spec-forced-span-tokens* (memory-order acquire)))
        ("aborted_cleanups" (atomic-fxbox-ref *spec-aborted-cleanups* (memory-order acquire)))
        ("oob_branch_guards" (atomic-fxbox-ref *spec-oob-branch-guards* (memory-order acquire)))
        ("pressure_collapse_steps" (atomic-fxbox-ref *spec-pressure-collapse-steps* (memory-order acquire)))))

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
                   ("kv_reuse_pct" (if (fx> plen 0)
                                     (/ (* 100.0 (exact->inexact ttl-cached)) (exact->inexact plen))
                                     0.0))
                   ("dram_restored" dram-rest?)
                   ("disk_restored" disk-rest?)
                   ("dram_restore_ms" dram-ms)
                   ("global_spine_hit" global-spine-hit?)
                   ("batch_invariant_0ulp" #t)
                   ("producer_key" (or producer-key "1:0:1:16"))
                   ("thinking"
                    (let* ((tt-p (assq 'thinking-tokens info))
                           (tb-p (assq 'thinking-budget info))
                           (tf-p (assq 'thinking-budget-forced? info))
                           (tm-p (assq 'thinking-mode info))
                           (cr-p (assq 'thinking-convergence-reason info))
                           (ts-p (assq 'thinking-tokens-saved-est info))
                           (ki-p (assq 'thinking-kv-isolated? info))
                           (kr-p (assq 'thinking-kv-retracted? info))
                           (rp-p (assq 'thinking-retract-policy info))
                           (tb-r (assq 'thinking-turn-boundary-retracted? info))
                           (db-p (assq 'thinking-dead-branches-tombstoned info))
                           (vh-p (assq 'vpa-virtual-prefix-hit? info))
                           (vs-p (assq 'vpa-skipped-think-tokens info))
                           (vb-p (assq 'vpa-bpe-resynced? info))
                           (sr-p (assq 'ssm-cot-clean-replayed? info))
                           (ds-p (assq 'vpa-disk-spans-restored info))
                           (tt   (if (and tt-p (fixnum? (cdr tt-p))) (cdr tt-p) 0))
                           (tb   (if (and tb-p (fixnum? (cdr tb-p))) (cdr tb-p) 0))
                           (tf?  (and tf-p (eq? (cdr tf-p) #t)))
                           (tm   (if (and tm-p (string? (cdr tm-p))) (cdr tm-p) "exact-lossless"))
                           (cr   (if (and cr-p (string? (cdr cr-p))) (cdr cr-p) "active"))
                           (ts   (if (and ts-p (fixnum? (cdr ts-p))) (cdr ts-p) 0))
                           (ki?  (and ki-p (eq? (cdr ki-p) #t)))
                           (kr?  (and kr-p (eq? (cdr kr-p) #t)))
                           (rp   (if (and rp-p (string? (cdr rp-p))) (cdr rp-p) "none"))
                           (tbr? (and tb-r (eq? (cdr tb-r) #t)))
                           (db   (if (and db-p (fixnum? (cdr db-p))) (cdr db-p) 0))
                           (vh?  (and vh-p (eq? (cdr vh-p) #t)))
                           (vs   (if (and vs-p (fixnum? (cdr vs-p))) (cdr vs-p) 0))
                           (vb?  (and vb-p (eq? (cdr vb-p) #t)))
                           (sr?  (and sr-p (eq? (cdr sr-p) #t)))
                           (ds   (if (and ds-p (fixnum? (cdr ds-p))) (cdr ds-p) 0)))
                      (hash ("thinking_mode" tm)
                            ("thinking_tokens" tt)
                            ("body_tokens" (fxmax 0 (fx- n-gen tt)))
                            ("thinking_budget" tb)
                            ("thinking_budget_forced" tf?)
                            ("convergence_reason" cr)
                            ("think_tokens_saved_est" ts)
                            ("think_kv_isolated" ki?)
                            ("think_kv_retracted" kr?)
                            ("retract_policy" rp)
                            ("turn_boundary_kv_retracted" tbr?)
                            ("dead_branches_tombstoned" db)
                            ("virtual_prefix_hit" vh?)
                            ("virtual_prefix_skipped_think_tokens" vs)
                            ("virtual_prefix_bpe_resynced" vb?)
                            ("ssm_cot_clean_replayed" sr?)
                            ("disk_cot_spans_restored" ds))))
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
                           ("vsync_tree_cap" +spec-vsync-max-tree-nodes+)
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

;; Executes one VSync-bounded 0-ULP Multi-Branch COW Speculative Tree verify step.
;; Returns `'continue`, `'stop`, `'length`, `'cancelled`, `'timeout`, or `'oom`.
(def (run-speculative-decode-step! (st : server-state) (req : gen-req) (eos : :fixnum)) => :symbol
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
       ((req-cancelled-now? r)
        (spec-cleanup-aborted-req! r.id)
        'cancelled)
       ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
        (spec-cleanup-aborted-req! r.id)
        'timeout)
       ((or (fx>= cur-pos s.max-seq-len) (not r.seq))
        'length)
       (else
        (when (and ctrl (fx> r.spec-cooldown 0) json-anchor?)
          (using (c ctrl :- spec-phase-ctrl)
            (when c.had-throttle?
              (set! r.spec-cooldown 0)
              (set! c.eff-w 4)
              (set! c.phase-switches (fx+ c.phase-switches 1)))))
        (let* ((throttled? (and adaptive-on? (fx> r.spec-cooldown 0)))
               (cold-bypass?
                (and adaptive-on?
                     (not struct-trig?)
                     (not (spec-break-even-admissible? r.spec-accepted r.spec-passes))))
               (target-w (if ctrl
                           (using (c ctrl :- spec-phase-ctrl) c.eff-w)
                           r.speculative-w))
               (raw-w (fxmin (fxmin target-w +spec-alloc-max-w+) rem-cap)))
          (let*-values (((rwg-admit? rwg-lvl rwg-vcap) (residency-wave-guard-horizon-state))
                        ((pressure-collapse?) (not (wave-horizon-spec-admissible? rwg-admit? rwg-lvl)))
                        ((max-b max-w) (spec-vsync-clamped-dimensions r.spec-branches raw-w rem-cap rwg-vcap rwg-lvl)))
            (when (fx< max-w raw-w)
              (atomic-fxbox-fetch-add! *spec-vsync-clamped-steps* 1 (memory-order relaxed))
              (.call (default-wave-horizon-governor) record-spec-vsync-clamp!))
            (let* ((stride (fxmax 1 max-w))
                   (btoks (make-s32vector (fx* max-b stride) 0))
                   (blens (make-u32vector max-b 0))
                   (out-acc (make-s32vector (fx+ stride 2) 0))
                   (win-box (make-s32vector 1 -1))
                   (out-hashes (make-u64vector (fx+ stride 2) 0))
                   (min-ngram 2)
                   (num-b
                    (cond
                     (pressure-collapse?
                      (atomic-fxbox-fetch-add! *spec-pressure-collapse-steps* 1 (memory-order relaxed))
                      (.call (default-wave-horizon-governor) record-pressure-collapse!)
                      0)
                     ((or (fx<= max-w 0) throttled? cold-bypass?)
                      (when cold-bypass?
                        (atomic-fxbox-fetch-add! *spec-cold-bypass-steps* 1 (memory-order relaxed)))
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
                             (dfa-jf-n
                              (if (and r.dfa (not r.in-thinking?) (fx>= r.dfa-state 0) (fx> max-w 0))
                                (let* ((V    (c-kont-model-vocab-size s.model))
                                       (meta (make-s32vector 2 0))
                                       (k    (emmu-dfa-jump-forward-s32!
                                               r.dfa s.tok V r.dfa-state (fxmin max-w stride) btoks meta))
                                       (hit-eos? (not (fx= (s32vector-ref meta 1) 0)))
                                       (dlen (if (and hit-eos? (fx> k 0)) (fx- k 1) k)))
                                  (if (fx> dlen 0)
                                    (begin (u32vector-set! blens 0 dlen) 1)
                                    0))
                                0)))
                        (if (fx> dfa-jf-n 0)
                          (let ((prop-us (* (- (now-s) t-p0) 1000000.0)))
                            (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                            (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                            dfa-jf-n)
                          (let ((lkey (req-lineage-key req)))
                            (let-values (((hist hlen) (get-req-history-s32! req)))
                              (let* ((nb (if (> lkey 0)
                                           (lineage-pool-propose-tree!
                                             (ensure-lineage-pool!) lkey hist hlen max-w min-ngram max-b btoks blens)
                                           (spec-propose-tree!
                                             hist hlen max-w min-ngram max-b btoks blens)))
                                     (prop-us (* (- (now-s) t-p0) 1000000.0)))
                                (set! r.spec-propose-us (+ r.spec-propose-us prop-us))
                                (set! r.spec-propose-calls (fx+ r.spec-propose-calls 1))
                                nb))))))))
                   (total-drafted
                    (let sum-lp ((b 0 :- :fixnum) (acc-d 0 :- :fixnum)) => :fixnum
                      (if (fx>= b num-b)
                        acc-d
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
               ((fx<= acc 0)
                (spec-cleanup-aborted-req! r.id)
                'oom)
               ((req-cancelled-now? r)
                (spec-cleanup-aborted-req! r.id)
                'cancelled)
               ((and r.deadline-ms (>= (now-ms) r.deadline-ms))
                (spec-cleanup-aborted-req! r.id)
                'timeout)
               (else
                (let* ((t-post0 (now-s))
                       (win-b (s32vector-ref win-box 0))
                       (valid-win? (spec-valid-winning-branch? win-b num-b))
                       (draft-hits (fxmax 0 (fx- acc 1))))
                  (when (and (fx> num-b 0) (not valid-win?))
                    (atomic-fxbox-fetch-add! *spec-oob-branch-guards* 1 (memory-order relaxed)))
                  (when (and (fx> num-b 0) (fx> total-drafted 0) valid-win?
                             (fx< draft-hits (u32vector-ref blens win-b)))
                    (set! r.spec-rejects (fx+ r.spec-rejects 1)))
                  (set! r.spec-passes (fx+ r.spec-passes 1))
                  (set! r.spec-drafted (fx+ r.spec-drafted total-drafted))
                  (set! r.spec-accepted (fx+ r.spec-accepted draft-hits))
                  (atomic-fxbox-fetch-add! s.spec-passes-t 1 (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.spec-drafted-t total-drafted (memory-order relaxed))
                  (atomic-fxbox-fetch-add! s.spec-accepted-t draft-hits (memory-order relaxed))
                  (when (and (fx> num-b 1) valid-win? (fx> win-b 0))
                    (set! r.spec-tree-hits (fx+ r.spec-tree-hits 1))
                    (atomic-fxbox-fetch-add! s.spec-tree-hits-t 1 (memory-order relaxed)))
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
                         (let commit-loop ((i 0 :- :fixnum)) => :symbol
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
                                   (fanout-post-emit-token! s r nt))
                                 (if (fx>= r.decode-step r.max-tokens)
                                   'length
                                   (commit-loop (fx+ i 1))))))))))
                    (when (eq? res 'continue)
                      (maybe-publish-stream-chunk! r))
                    (set! r.cpu-sched-ms (+ r.cpu-sched-ms (* (- (now-s) t-post0) 1000.0)))
                    res))))))))))))
