;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase J (ADR-0008):
;;;   J1. Single-Flight Hierarchical C4 Leader-Follower Prefill & Mid-Prefill
;;;       COW Spine Publishing (eliminates cold-burst thundering-herd duplicate
;;;       prefill while guaranteeing leader-cancel/timeout follower promotion
;;;       and strict cross-tenant / `disable_sharing` isolation).
;;;   J2. Coalesced Multi-Request Chunked Prefill & Fused Selective Final-Token
;;;       Logits (`compute_logits = 2`, eliminating wasted standalone `B=1`
;;;       final-prompt weight reads with 100% 0-ULP invariance).
;;;
;;; Formal grounding:
;;;   - Quint Spec #14 (`single_flight_coalesced_prefill.qnt`, 7 adversarial mutants)
;;;   - Lean 4 Theorems 48--50 (`single_flight_hierarchical_prefill_work_bound`,
;;;     `selective_final_token_logits_0ulp_and_pass_elimination`,
;;;     `coalesced_multi_req_prefill_weight_read_reduction`).
;;; Strictly ZERO `Any` / `:t` types.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation)

(export reset-prefill-coalescer-state!
        admit-req-single-flight!
        release-single-flight-req!
        publish-crossed-strata!
        resolve-single-flight-waiters!
        req-single-flight-waiting?
        stage-coalesced-prefill-wave!
        retire-coalesced-prefill-wave!
        record-dual-slot-logits-overlap!
        prefill-coalescer-metrics)

;; Scheduler-thread-owned single-flight leader, waiter & transient-spine tables
;; bundled in one immutable struct inside `%sf-tables-box` so resets swap all 3
;; atomically with zero torn half-reset states (`leaders` vs `waiters`).
(defstruct %sf-table-bundle (leaders waiters transient-spines) final: #t)

(def (%make-empty-sf-tables) => %sf-table-bundle
  (make-%sf-table-bundle (make-hash-table) (make-hash-table) (make-hash-table)))

(def %sf-tables-box (make-atomic-box (%make-empty-sf-tables)))

(def (%sf-tables-ref) => %sf-table-bundle
  (:- (atomic-box-ref %sf-tables-box (memory-order acquire)) %sf-table-bundle))

;; Atomic telemetry counters exported on `GET /metrics`.
(def *pf-sf-follower-forks* (make-atomic-fxbox 0))
(def *pf-sf-dedup-tokens*   (make-atomic-fxbox 0))
(def *pf-sf-promotions*     (make-atomic-fxbox 0))
(def *pf-coalesced-waves*   (make-atomic-fxbox 0))
(def *pf-fused-final-logits* (make-atomic-fxbox 0))
(def *pf-dual-slot-overlaps* (make-atomic-fxbox 0))
;; Phase L1 adaptive prefill chunk telemetry exported on `GET /metrics`.
(def *pf-adp-waves-total*    (make-atomic-fxbox 0))
(def *pf-adp-waves-wide*     (make-atomic-fxbox 0))
(def *pf-adp-waves-clamped*  (make-atomic-fxbox 0))
(def *pf-adp-chunk-last*     (make-atomic-fxbox 64))
(def *pf-adp-tokens-sum*     (make-atomic-fxbox 0))
;; SRFI-230 atomic box replacing bare mutable flonum global.
(def *pf-wave-submit-s*      (make-atomic-box 0.0))

(def (record-dual-slot-logits-overlap!)
  => :void
  (atomic-fxbox-fetch-add! *pf-dual-slot-overlaps* 1 (memory-order relaxed))
  (void))

(def (reset-prefill-coalescer-state!)
  => :void
  (atomic-box-set! %sf-tables-box (%make-empty-sf-tables) (memory-order release))
  (void))

(def (%has-sf-waiter-for? (ph : :integer))
  => :boolean
  (let ((found? #f))
    (hash-for-each
      (lambda (_rid wt)
        (when (and (pair? wt) (= (car wt) ph))
          (set! found? #t)))
      (%sf-table-bundle-waiters (%sf-tables-ref)))
    found?))

(def (%auto-subblock-pin-fits? (st : server-state) (req : gen-req) (tl : :fixnum))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (or (> r.spine-hash 0)
            (fx>= tl s.tokens-per-block)
            (not (fx= (c-kont-model-ssm-decoupled s.model) 1)))
      #t
      (let-values (((_rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
        (let* ((hr (memory-governor-hard-headroom-mb))
               (slot-b  (c-kont-model-ssm-pool-slot-bytes s.model))
               (slot-mb (fxmax 1 (quotient (+ slot-b 1048575) 1048576))))
          ;; Hardware-proportional SSM slot pin check + pressure/breaker gate
          ;; (replaces static 32 MiB cliff and blocks extra SSM pinning under pressure).
          (wave-horizon-ssm-pin-admissible? hr slot-mb rwg-lvl))))))

(def (%release-transient-spine-if-unwaited! (st : server-state) (ph : :integer))
  => :void
  (using (s st :- server-state)
    (let ((tsp (%sf-table-bundle-transient-spines (%sf-tables-ref))))
      (when (and (hash-get tsp ph)
                 (not (%has-sf-waiter-for? ph)))
        (hash-remove! tsp ph)
        (let ((entry (hash-get s.spine-seqs ph)))
          (when entry
            (release-pinned-entry! s entry #t)
            (hash-remove! s.spine-seqs ph))))))
  (void))

(def (req-single-flight-waiting? (req : gen-req))
  => :boolean
  (using (r req :- gen-req)
    (if (hash-get (%sf-table-bundle-waiters (%sf-tables-ref)) r.id) #t #f)))

;; Collect all valid `(stratum-hash . aligned-tok-len)` entries for `req` in ascending
;; `tok-len` order, aligned via `kont_model_prefix_publish_tokens` (ADR-0030 Lean Thm 137)
;; and strictly bounded to `1 <= eff-tl < r.plen` so leader, publisher & waiters agree.
(def (req-sorted-strata (st : server-state) (req : gen-req))
  => :list
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let ((raw '())
          (max-t (fx- r.plen 1)))
      (def (add-entry! ph tl)
        (let ((eff-tl (prefix-stratum-publish-tokens s.model tl s.tokens-per-block)))
          (when (and (> ph 0) (fx> eff-tl 0) (fx<= eff-tl max-t))
            (unless (let dup? ((xs raw :- :list))
                      => :boolean
                      (cond
                       ((null? xs) #f)
                       ((= (caar xs) ph) #t)
                       (else (dup? (cdr xs)))))
              (set! raw (cons (cons ph eff-tl) raw))))))
      (for-each
        (lambda (e)
          (when (pair? e) (add-entry! (car e) (cdr e))))
        r.prefix-entries)
      (when (and (> r.spine-hash 0) (fx> r.spine-tok-len 0))
        (add-entry! r.spine-hash r.spine-tok-len))
      ;; Insertion sort ascending by tok-len (typically 1..4 strata).
      (let slp ((xs raw :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          acc
          (let* ((item (car xs))
                 (tl (:- (cdr item) :fixnum)))
            (slp (cdr xs)
                 (let ins ((ys acc :- :list))
                   => :list
                   (if (or (null? ys) (fx< tl (:- (cdar ys) :fixnum)))
                     (cons item ys)
                     (cons (car ys) (ins (cdr ys))))))))))))

;; Compute best currently-cached prefix length from `s.session-seqs` and `s.spine-seqs`.
(def (current-cached-lcp (st : server-state) (req : gen-req) (now : :integer))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if r.disable-sharing?
      0
      (let* ((decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
             (reused (and r.session-id (hash-get s.session-seqs r.session-id)))
             (lcp-sess
              (if (and reused
                       (using (ps reused :- pinned-session)
                         (and (< now ps.expire-ms)
                              (let-values (((ok? _rsn) (kv-scope-admit-prefix ps.gov r.gov "" "" #f))) ok?)
                              (or (and (not decoupled-ssm?) ps.offload)
                                  (and ps.seq (fx>= (radix-lookup s.radix ps.phash now) 0))))))
                (using (ps reused :- pinned-session)
                  (let ((m (shared-prefix-len ps.pvec r.pvec)))
                    (if decoupled-ssm?
                      (if (and (fx= m (vector-length ps.pvec)) (fx< m r.plen)) m 0)
                      m)))
                0))
             (g-spine (lookup-longest-shared-prefix s r now))
             (lcp-glob
              (if (and g-spine
                       (using (gp g-spine :- pinned-session)
                         (and (< now gp.expire-ms)
                              (or gp.seq (and (not decoupled-ssm?) gp.offload))
                              (let-values (((ok? _rsn) (kv-scope-admit-prefix gp.gov r.gov "" "" #f))) ok?))))
                (using (gp g-spine :- pinned-session)
                  (let ((m (shared-prefix-len gp.pvec r.pvec)))
                    (if decoupled-ssm?
                      (if (and (fx= m (vector-length gp.pvec)) (fx< m r.plen)) m 0)
                      m)))
                0)))
        (let ((raw-lcp (fxmax lcp-sess lcp-glob)))
          (cond
           (decoupled-ssm? raw-lcp)
           ((fx> raw-lcp 0) (model-prefix-align-pos s.model raw-lcp r.plen))
           (else 0)))))))

;; Find the DEEPEST uncached stratum `(ph . tlen)` (> `cached-lcp`) that already has an
;; active leader whose prompt tokens match `req.pvec` bit-for-bit on `[0 .. tlen-1]`
;; AND whose 4-tuple KV isolation context is admitted by upstream `kv-prefix-admit`.
(def (find-matching-inflight-leader (req : gen-req) (strata : :list) (cached-lcp : :fixnum))
  => (Maybe :pair)
  (using (r req :- gen-req)
    (let lp ((xs strata :- :list) (best #f))
      (if (null? xs)
        best
        (let* ((entry (car xs))
               (ph (car entry))
               (tl (:- (cdr entry) :fixnum))
               (ld (and (fx> tl cached-lcp) (hash-get (%sf-table-bundle-leaders (%sf-tables-ref)) ph))))
          (if (and ld
                   (not (eq? ld r))
                   (using (lreq ld :- gen-req)
                     (and (not lreq.disable-sharing?)
                          (let-values (((ok? _rsn) (kv-scope-admit-prefix lreq.gov r.gov "" "" #f))) ok?)
                          (fx>= (shared-prefix-len lreq.pvec r.pvec) tl))))
            (lp (cdr xs) entry)
            (lp (cdr xs) best)))))))

;; Register `req` as single-flight leader for all its uncached strata (`tlen > prefill-pos`)
;; that do not already have a leader.
(def (register-leader-strata! (req : gen-req) (strata : :list))
  => :void
  (using (r req :- gen-req)
    (unless r.disable-sharing?
      (let ((leaders (%sf-table-bundle-leaders (%sf-tables-ref))))
        (for-each
          (lambda (entry)
            (let ((ph (car entry))
                  (tl (:- (cdr entry) :fixnum)))
              (when (and (fx> tl r.prefill-pos) (not (hash-get leaders ph)))
                (hash-put! leaders ph r))))
          strata)))))

;; Release all single-flight waiter and leader registrations held by `req` (on finish/cancel/timeout/OOM).
;; Enforces Quint Spec #14 `invNoLeaderCancelDeadlock` so waiting followers promote immediately!
(def (release-single-flight-req! (req : gen-req))
  => :void
  (using (r req :- gen-req)
    (let* ((tbls (%sf-tables-ref))
           (leaders (%sf-table-bundle-leaders tbls))
           (waiters (%sf-table-bundle-waiters tbls)))
      (hash-remove! waiters r.id)
      (let ((drop-keys '()))
        (hash-for-each
          (lambda (ph ld)
            (when (eq? ld r)
              (set! drop-keys (cons ph drop-keys))))
          leaders)
        (for-each
          (lambda (ph) (hash-remove! leaders ph))
          drop-keys)))
    (void)))

;; Admit a newly dequeued request with Single-Flight Hierarchical C4 Leader Election (J1):
;;   - `disable_sharing=True` or non-C4 requests admit immediately via `admit-req!`.
;;   - If an in-flight leader is already computing a deeper matching stratum (> cached LCP),
;;     park as a zero-slab follower (`r.seq = #f`) until the leader crosses & publishes it.
;;   - Otherwise admit immediately and claim leadership for all uncached strata.
(def (admit-req-single-flight! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (if (fanout-req-is-follower? r)
      (fanout-admit-follower! s r)
      (let ((strata (if r.disable-sharing? '() (req-sorted-strata s r))))
        (if (null? strata)
          (admit-req! s r)
          (let* ((now (now-ms))
                 (lcp (current-cached-lcp s r now))
                 (wait-target (find-matching-inflight-leader r strata lcp)))
            (if wait-target
              (begin
                ;; Zero-slab follower wait (Quint Spec #14 `invCrossTenantSingleFlightIsolated`).
                (set! r.queue-wait-ms (max 0.0 (* (- (now-s) r.t-enqueue-s) 1000.0)))
                (set! r.gpu-active-base (c-kont-engine-gpu-active-ms-total s.engine))
                (set! r.gpu-union-base (c-kont-engine-gpu-union-active-ms-total s.engine))
                (set! r.gpu-gap-base (c-kont-engine-gpu-gap-ms-total s.engine))
                (set! r.gpu-cmds-base (c-kont-engine-gpu-cmd-count s.engine))
                (hash-put! (%sf-table-bundle-waiters (%sf-tables-ref)) r.id wait-target))
              (begin
                (admit-req! s r)
                (register-leader-strata! r strata)))))))))

;; Mid-Prefill COW Spine Publishing (J1): immediately publishes an O(1) COW fork for
;; every C4 stratum `(ph . tlen)` crossed by `req.prefill-pos` (`>= tlen`), releasing
;; leadership so waiting followers can attach on the very next scheduler tick!
(def (publish-crossed-strata! (st : server-state) (req : gen-req))
  => :void
  (using ((s st :- server-state)
          (r req :- gen-req))
    (when (and (not r.disable-sharing?) r.seq (fx> r.prefill-pos 0))
      (let ((now (now-ms))
            (decoupled-ssm? (fx= (c-kont-model-ssm-decoupled s.model) 1))
            (strata (req-sorted-strata s r)))
        (for-each
          (lambda (entry)
            (let ((ph (car entry))
                  (tl (:- (cdr entry) :fixnum)))
              (when (if decoupled-ssm? (fx= r.prefill-pos tl) (fx>= r.prefill-pos tl))
                (let* ((fits?   (%auto-subblock-pin-fits? s r tl))
                       (waited? (and (not fits?) (%has-sf-waiter-for? ph))))
                  (when (or fits? waited?)
                    (let ((existed? (and (hash-get s.spine-seqs ph) #t)))
                      (pin-one-prefix-hash! s r ph tl now)
                      (when (and waited? (not existed?) (hash-get s.spine-seqs ph))
                        (hash-put! (%sf-table-bundle-transient-spines (%sf-tables-ref)) ph #t)))))
                (when (and decoupled-ssm? (kv-disk-store-enabled?)
                           (fx>= tl s.tokens-per-block)
                           (fx= (fxmodulo tl s.tokens-per-block) 0))
                  (let ((written (kv-disk-persist-prefix!
                                   r.seq r.pvec tl (kv-scope-composite-scope-key r.gov))))
                    (when (fx> written 0)
                      (record-disk-cartridge-persist!)))))
              (when (fx>= r.prefill-pos tl)
                (let* ((leaders (%sf-table-bundle-leaders (%sf-tables-ref)))
                       (ld (hash-get leaders ph)))
                  (when (eq? ld r)
                    (hash-remove! leaders ph))))))
          strata)))))

;; For decoupled SSM pools, return the smallest uncached C4 stratum token boundary
;; strictly greater than `ppos` so the prefill chunk halts at exact recurrent state.
(def (%next-decoupled-stratum-boundary (s : server-state) (r : gen-req)
                                       (ppos : :fixnum) (now : :integer))
  => :fixnum
  (if (or r.disable-sharing? (not (fx= (c-kont-model-ssm-decoupled s.model) 1)))
    0
    (let lp ((xs (req-sorted-strata s r) :- :list))
      => :fixnum
      (if (null? xs)
        0
        (let* ((e (car xs))
               (ph (car e))
               (tl (:- (cdr e) :fixnum)))
          (if (fx<= tl ppos)
            (lp (cdr xs))
            (let* ((ex (hash-get s.spine-seqs ph))
                   (cached? (and ex
                                 (using (ps ex :- pinned-session)
                                   (and (< now ps.expire-ms) ps.seq
                                        (fx= (vector-length ps.pvec) tl)
                                        (let-values (((ok? _rsn)
                                                      (kv-scope-admit-prefix ps.gov r.gov "" "" #f)))
                                          ok?))))))
              (if (and cached? (not (eq? (hash-get (%sf-table-bundle-leaders (%sf-tables-ref)) ph) r)))
                (lp (cdr xs))
                tl))))))))

;; Resolve waiting single-flight followers after mid-prefill publications or leader cancels:
;;   - If waited stratum is now published (or a deeper matching stratum has an active leader),
;;     either stay waiting on the deeper stratum OR attach via O(1) COW fork!
;;   - If leader was cancelled/timed-out before publishing, immediately promote this waiter
;;     to leader so progress is guaranteed (`invNoLeaderCancelDeadlock`).
(def (resolve-single-flight-waiters! (st : server-state) (active : :list))
  => :void
  (let* ((tbls (%sf-tables-ref))
         (leaders (%sf-table-bundle-leaders tbls))
         (waiters (%sf-table-bundle-waiters tbls))
         (tsp (%sf-table-bundle-transient-spines tbls)))
    (when (or (fx> (hash-length waiters) 0)
              (fx> (hash-length tsp) 0))
      (using (s st :- server-state)
        (when (fx> (hash-length waiters) 0)
          (let ((now (now-ms)))
            (for-each
              (lambda ((r :- gen-req))
                (let ((wt (hash-get waiters r.id)))
                  (when wt
                    (let* ((w-ph (car wt))
                           (w-tl (:- (cdr wt) :fixnum))
                           (strata (req-sorted-strata s r))
                           (lcp (current-cached-lcp s r now))
                           (has-leader? (and (hash-get leaders w-ph) #t)))
                      (cond
                       ;; Stratum published (cached LCP now covers `w-tl`): check if a deeper
                       ;; uncached stratum has an active leader (hierarchical 2-stage handoff!).
                       ((fx>= lcp w-tl)
                        (let ((deeper (find-matching-inflight-leader r strata lcp)))
                          (if deeper
                            (hash-put! waiters r.id deeper)
                            (begin
                              (hash-remove! waiters r.id)
                              (admit-req! s r)
                              (register-leader-strata! r strata)
                              (atomic-fxbox-fetch-add! *pf-sf-follower-forks* 1 (memory-order relaxed))
                              (atomic-fxbox-fetch-add! *pf-sf-dedup-tokens* r.ttl-cached (memory-order relaxed))))))
                       ;; Leader cancelled / timed-out / OOM'd before publishing -> promote immediately!
                       ((not has-leader?)
                        (let ((alt (find-matching-inflight-leader r strata lcp)))
                          (if alt
                            (hash-put! waiters r.id alt)
                            (begin
                              (hash-remove! waiters r.id)
                              (admit-req! s r)
                              (register-leader-strata! r strata)
                              (atomic-fxbox-fetch-add! *pf-sf-promotions* 1 (memory-order relaxed)))))))))))
              active)))
        (when (fx> (hash-length tsp) 0)
          (let ((phs '()))
            (hash-for-each (lambda (ph _v) (set! phs (cons ph phs))) tsp)
            (for-each (lambda (ph) (%release-transient-spine-if-unwaited! s ph)) phs)))))))

;; ============================================================================
;; J2. Coalesced Multi-Request Chunked Prefill & Selective Final-Token Logits
;; ============================================================================

;; Does `req` currently lead any uncomputed stratum in the single-flight leaders table?
(def (req-is-sf-leader? (req : gen-req))
  => :boolean
  (let ((found? #f))
    (hash-for-each
      (lambda (_ph ld)
        (when (eq? ld req) (set! found? #t)))
      (%sf-table-bundle-leaders (%sf-tables-ref)))
    found?))

;; Primary lineage grouping key for prefill coalescing (places same-repo requests
;; contiguously so `lineage_cow8` coalesces their shared prefix KV reads!).
(def (req-prefill-group-key (req : gen-req))
  => :integer
  (using (r req :- gen-req)
    (cond
     ((> r.spine-hash 0) r.spine-hash)
     ((and (pair? r.prefix-entries) (pair? (car r.prefix-entries))) (caar r.prefix-entries))
     (else 0))))

;; Sort ready prefillers: active single-flight leaders FIRST (unblocks waiters fastest!),
;; then grouped by lineage key so `lineage_cow8` hits maximum KV reuse.
(def (order-prefillers (reqs : :list))
  => :list
  (let ((leaders '())
        (others '()))
    (for-each
      (lambda ((r :- gen-req))
        (if (req-is-sf-leader? r)
          (set! leaders (cons r leaders))
          (set! others (cons r others))))
      reqs)
    (let ((sorted-others
           (let slp ((xs (reverse others) :- :list) (acc '() :- :list))
             => :list
             (if (null? xs)
               acc
               (let* ((r (car xs))
                      (gk (req-prefill-group-key r)))
                 (slp (cdr xs)
                      (let ins ((ys acc :- :list))
                        => :list
                        (if (or (null? ys) (< gk (req-prefill-group-key (car ys))))
                          (cons r ys)
                          (cons (car ys) (ins (cdr ys)))))))))))
      (append (reverse leaders) sorted-others))))

;; Pack ready prefill chunks from multiple active requests into ONE GPU batch up to
;; `s.prefill-chunk` rows. Non-contract requests include their final prompt token
;; (`plen - 1`) with `want_logits = 1` (`compute_logits = 2`), eliminating the standalone
;; `B = 1` first-token pass (Lean Thms 49 & 50).
;; Returns `(values pf-entries total-rows any-fin-logits? pf-ticket active-after)`.
(def (stage-coalesced-prefill-wave! (st : server-state) (active : :list)
                                    (finish-fn : :procedure))
  (using (s st :- server-state)
    (let ((raw-pf
           (let lp ((xs active :- :list) (acc '() :- :list))
             => :list
             (if (null? xs)
               (reverse acc)
               (using (r (car xs) :- gen-req)
                 (let ((lim (if (or r.contract r.dfa (req-needs-host-sampler? r) (fanout-req-is-leader? r))
                              (fx- r.plen 1)
                              r.plen)))
                   (lp (cdr xs)
                       (if (and r.seq (not (req-single-flight-waiting? r)) (fx< r.prefill-pos lim))
                         (cons r acc)
                         acc))))))))
      (if (null? raw-pf)
        (values '() 0 #f #f active)
        (let* ((ordered (order-prefillers raw-pf))
               ;; Phase L1 (Quint #16 & Lean Thms 54-55): count ready decodes, urgent SLA decodes,
               ;; mean prefill context, and live free arena slabs to compute ITL-bounded chunk budget.
               (now (now-ms))
               (r-dec 0)
               (urgent-dec? #f)
               (stream-dec? #f)
               (ctx-sum 0)
               (pf-cnt 0)
               (_ (for-each
                    (lambda ((r :- gen-req))
                      (let ((lim (if (or r.contract r.dfa (req-needs-host-sampler? r) (fanout-req-is-leader? r))
                                   (fx- r.plen 1)
                                   r.plen)))
                        (when (and r.seq (not (req-single-flight-waiting? r)))
                          (if (fx>= r.prefill-pos lim)
                            (begin
                              (set! r-dec (fx+ r-dec 1))
                              (when r.stream?
                                (set! stream-dec? #t))
                              (when (and r.deadline-ms (<= (- r.deadline-ms now) 500))
                                (set! urgent-dec? #t)))
                            (begin
                              (set! ctx-sum (fx+ ctx-sum r.prefill-pos))
                              (set! pf-cnt (fx+ pf-cnt 1)))))))
                    active))
               (mean-ctx (if (fx> pf-cnt 0) (fxquotient ctx-sum pf-cnt) 128))
               (live-blks (emmu-arena-live-blocks s.arena))
               (free-slabs (fxmax 0 (fx- s.arena-blocks live-blks))))
          (let-values (((budget clamped-itl? wide-chunk?)
                        (select-adaptive-prefill-chunk s r-dec urgent-dec? mean-ctx free-slabs stream-dec?)))
            (atomic-fxbox-fetch-add! *pf-adp-waves-total* 1 (memory-order relaxed))
            (atomic-fxbox-set! *pf-adp-chunk-last* budget (memory-order release))
            (when wide-chunk?
              (atomic-fxbox-fetch-add! *pf-adp-waves-wide* 1 (memory-order relaxed)))
            (when clamped-itl?
              (atomic-fxbox-fetch-add! *pf-adp-waves-clamped* 1 (memory-order relaxed)))
            (let* ((max-logits-k (fxmin 64 budget))
                   (entries-rev '())
                   (total-rows 0)
                   (logits-k 0))
          (c-kont-batch-reset s.bctx-pf)
          (let pack ((xs ordered :- :list))
            (when (and (pair? xs) (fx< total-rows budget))
              (using (r (car xs) :- gen-req)
                (let* ((ppos r.prefill-pos)
                       ;; ADR-0030 (Quint #38): Multi-choice leader MUST stop strictly at `plen - 1`
                       ;; before `fanout-maybe-snapshot-and-enqueue!` snapshots `[0..plen-2]`.
                       (step-masked? (or r.contract r.dfa (req-needs-host-sampler? r) (fanout-req-is-leader? r)))
                       (lim (if step-masked? (fx- r.plen 1) r.plen))
                       (rem (fx- lim ppos))
                       (room (fx- budget total-rows))
                       (stop-tl (%next-decoupled-stratum-boundary s r ppos now))
                       (raw-take (fxmin rem room))
                       (take (if (and (fx> stop-tl ppos) (fx< (fx- stop-tl ppos) raw-take))
                               (fx- stop-tl ppos)
                               raw-take))
                       (reaches-end? (and (not step-masked?) (fx= (fx+ ppos take) r.plen))))
                  ;; Respect compact selective logits capacity (`invCoalescedPrefillBudgetSafe`).
                  (let* ((eff-take (if (and reaches-end? (fx>= logits-k max-logits-k))
                                     (fxmax 0 (fx- take 1))
                                     take))
                         (fin-here? (and (not step-masked?) (fx= (fx+ ppos eff-take) r.plen))))
                    (when (fx> eff-take 0)
                      (let ((fin-row -1))
                        (let push-lp ((i 0 :- :fixnum))
                          (when (fx< i eff-take)
                            (let* ((pos (fx+ ppos i))
                                   (tok (vector-ref r.pvec pos))
                                   (last-tok? (and fin-here? (fx= (fx+ i 1) eff-take)))
                                   (row-idx
                                    (if (and last-tok? r.bitset)
                                      (c-kont-batch-push-ex s.bctx-pf r.seq pos tok r.bitset 1)
                                      (c-kont-batch-push-unmasked-ex s.bctx-pf r.seq pos tok (if last-tok? 1 0)))))
                              (when last-tok? (set! fin-row row-idx)))
                            (push-lp (fx+ i 1))))
                        (set! entries-rev (cons (vector r ppos eff-take fin-row) entries-rev))
                        (set! total-rows (fx+ total-rows eff-take))
                        (when fin-here?
                          (set! logits-k (fx+ logits-k 1))))))))
              (pack (cdr xs))))
          (let ((entries (reverse entries-rev)))
            (if (null? entries)
              (values '() 0 #f #f active)
              (let* ((any-logits? (fx> logits-k 0))
                     (c-flag (if any-logits? 2 0))
                     (slice-cuts (active-layer-slice-cuts s.model s.engine))
                     (_ (atomic-box-set! *pf-wave-submit-s* (now-s) (memory-order release)))
                     (ticket
                      (if (pair? slice-cuts)
                        (let ((sran (execute-sliced-wave!
                                      s.engine s.bctx-pf (c-kont-model-n-layers s.model)
                                      slice-cuts s.deterministic-gemm c-flag 'prefill)))
                          (if (fx>= sran 0) sran #f))
                        (c-kont-engine-batch-submit-async s.engine s.bctx-pf s.deterministic-gemm c-flag))))
                (atomic-fxbox-fetch-add! *pf-adp-tokens-sum* total-rows (memory-order relaxed))
                (when (fx>= (length entries) 2)
                  (atomic-fxbox-fetch-add! *pf-coalesced-waves* 1 (memory-order relaxed)))
                (if ticket
                  (values entries total-rows any-logits? ticket active)
                  ;; OOM fallback: fail packed requests cleanly.
                  (let ((act-next active))
                    (for-each
                      (lambda (e)
                        (let ((r (vector-ref e 0)))
                          (set! act-next (remove-eq r act-next))
                          (finish-fn s r 'oom)))
                      entries)
                    (values '() 0 #f #f act-next)))))))))))))

;; Retire an in-flight coalesced prefill wave (async foreign ticket OR already-executed
;; sliced fixnum row count), advance `prefill-pos`, immediately publish crossed C4 strata
;; mid-prefill, and commit any fused final-token outputs (`want_logits = 1`).
(def (retire-coalesced-prefill-wave! (st : server-state) (entries : :list)
                                     (total-rows : :fixnum) pf-ticket
                                     (active : :list) (eos : :fixnum)
                                     (finish-fn : :procedure) (pin-ttl-fn : :procedure))
  => :list
  (using (s st :- server-state)
    (let* ((raw-t0 (atomic-box-swap! *pf-wave-submit-s* 0.0 (memory-order acquire-release)))
           (t-pf0 (if (and (flonum? raw-t0) (fl> (:- raw-t0 :flonum) 0.0))
                    (:- raw-t0 :flonum)
                    (now-s)))
           (ran-pf (if (fixnum? pf-ticket)
                     pf-ticket
                     (await-engine-ticket-coop! s pf-ticket s.bctx-pf)))
           (pf-ms (* (- (now-s) t-pf0) 1000.0)))
      (if (not (fx= ran-pf total-rows))
        (let ((act active))
          (for-each
            (lambda (e)
              (let ((r (vector-ref e 0)))
                (set! act (remove-eq r act))
                (finish-fn s r 'oom)))
            entries)
          act)
        (let ((act active)
              (ctx-sum 0)
              (n-ent 0))
          (for-each
            (lambda (e)
              (let ((r (vector-ref e 0))
                    (ppos (:- (vector-ref e 1) :fixnum))
                    (cnt (:- (vector-ref e 2) :fixnum))
                    (fin-row (:- (vector-ref e 3) :fixnum)))
                (set! ctx-sum (fx+ ctx-sum ppos))
                (set! n-ent (fx+ n-ent 1))
                (using (rr r :- gen-req)
                  (set! rr.prefill-ms (+ rr.prefill-ms pf-ms))
                  (set! rr.prefill-pos (fx+ ppos cnt))
                  ;; J1 Mid-Prefill COW Spine Publishing!
                  (publish-crossed-strata! s rr)
                  ;; J2 Fused Selective Final-Token Logits commit (zero standalone B=1 pass!).
                  (when (fx>= fin-row 0)
                    (atomic-fxbox-fetch-add! *pf-fused-final-logits* 1 (memory-order relaxed))
                    (let ((nt (c-kont-batch-result-token s.bctx-pf fin-row)))
                      (set! rr.spec-passes (fx+ rr.spec-passes 1))
                      (pin-ttl-fn s rr)
                      ;; Utilization & pressure-driven tight SSM pool cleanup
                      ;; (replaces hardcoded `cap <= 7` magic constant).
                      (when (and (= rr.spine-hash 0)
                                 (not rr.verify-logits?)
                                 (fx<= rr.plen s.tokens-per-block)
                                 (fx= (c-kont-model-ssm-decoupled s.model) 1)
                                 (let-values (((_admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
                                   (wave-horizon-tight-ssm-pool?
                                     (emmu-arena-ssm-capacity s.arena)
                                     (emmu-arena-ssm-live-slots s.arena)
                                     rwg-lvl))
                                 (pair? rr.prefix-entries))
                        (let* ((e0 (car rr.prefix-entries))
                               (ph (and (pair? e0) (car e0)))
                               (tl (and (pair? e0) (cdr e0))))
                          (when (and (integer? ph) (> ph 0) (fixnum? tl) (fx= tl (fx- rr.plen 1))
                                     (not (%has-sf-waiter-for? ph)))
                            (hash-remove! (%sf-table-bundle-transient-spines (%sf-tables-ref)) ph)
                            (let ((sp-ent (hash-get s.spine-seqs ph)))
                              (when sp-ent
                                (release-pinned-entry! s sp-ent #t)
                                (hash-remove! s.spine-seqs ph))))))
                      (store-subblock-prompt-prefix! s rr nt eos)
                      (cond
                       ((req-cancelled-now? rr)
                        (set! act (remove-eq rr act))
                        (finish-fn s rr 'cancelled))
                       ((fx= nt eos)
                        (set! act (remove-eq rr act))
                        (finish-fn s rr 'stop))
                       (else
                        (when rr.verify-logits?
                          (set! rr.logits-chain
                                (fnv64-chain rr.logits-chain
                                             (c-kont-engine-batch-logits-fnv64 s.engine fin-row))))
                        (set! rr.gen-ids (cons nt rr.gen-ids))
                        (set! rr.last-tok nt)
                        (set! rr.decode-step (fx+ rr.decode-step 1))
                        (req-thinking-channel-on-token!
                          s rr nt #f (c-kont-batch-result-entropy-mbits s.bctx-pf fin-row))
                        (when rr.stream?
                          (fanout-post-emit-token! s rr nt))
                        (when (fx>= rr.decode-step rr.max-tokens)
                          (set! act (remove-eq rr act))
                          (finish-fn s rr 'length)))))))))
            entries)
          ;; Phase M2: feed observed prefill wave duration back into closed-loop EWMA scale!
          (when (fx> n-ent 0)
            (record-prefill-wave-feedback! total-rows (fxquotient ctx-sum n-ent) pf-ms))
          act)))))

(def (prefill-coalescer-metrics)
  (let ((w-tot (atomic-fxbox-ref *pf-adp-waves-total* (memory-order acquire)))
        (t-sum (atomic-fxbox-ref *pf-adp-tokens-sum* (memory-order acquire))))
    (hash ("single_flight_follower_forks" (atomic-fxbox-ref *pf-sf-follower-forks* (memory-order acquire)))
          ("single_flight_dedup_tokens"   (atomic-fxbox-ref *pf-sf-dedup-tokens* (memory-order acquire)))
          ("single_flight_promotions"     (atomic-fxbox-ref *pf-sf-promotions* (memory-order acquire)))
          ("coalesced_prefill_waves"      (atomic-fxbox-ref *pf-coalesced-waves* (memory-order acquire)))
          ("fused_final_logits_hits"      (atomic-fxbox-ref *pf-fused-final-logits* (memory-order acquire)))
          ("dual_slot_logits_overlaps"    (atomic-fxbox-ref *pf-dual-slot-overlaps* (memory-order acquire)))
          ("adaptive_chunk_config"        (adaptive-prefill-config-metrics))
          ("adaptive_chunk_waves_total"   w-tot)
          ("adaptive_chunk_waves_wide"    (atomic-fxbox-ref *pf-adp-waves-wide* (memory-order acquire)))
          ("adaptive_chunk_waves_clamped" (atomic-fxbox-ref *pf-adp-waves-clamped* (memory-order acquire)))
          ("adaptive_chunk_last"          (atomic-fxbox-ref *pf-adp-chunk-last* (memory-order acquire)))
          ("adaptive_chunk_mean_rows"     (if (fx> w-tot 0) (/ (exact->inexact t-sum) (exact->inexact w-tot)) 0.0)))))
