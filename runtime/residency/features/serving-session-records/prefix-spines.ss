;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Global Prefix-Spine Pinning, Pinned-Session Lifecycle, and Cooperative GPU
;;; Wake/Reclaim Helpers for `kontinuum-serve` (`runtime/residency/features/serving-session-records/prefix-spines.ss`).
;;; Re-exports core typed records & request mailbox from `runtime/residency/features/serving-session-records/prefix-spines-records.ss`.

(import "./types.ss"
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 host-wake-pipe-drain! host-wake-pipe-wait-input!)
        :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        "./records-surface.ss"
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 kont-actor-scheduler
                 current-wave-actor-scheduler
                 actor-exec-coop-yield-enabled?
                 actor-exec-actor-yield!)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(export
        (interface-out ServingSessionRecordsIface)
        make-serving-session-records-iface (import: "./records-surface.ss")
        subvector-prefix
        await-pinned-prefetch!
        await-pinned-offload!
        abort-pinned-offload!
        release-pinned-entry!
        model-prefix-align-pos
        model-prefix-keep-blocks
        model-prefix-publish-tokens
        prefix-stratum-publish-tokens
        ensure-ssm-spine-headroom!
        pin-one-prefix-hash!
        pin-global-spine!
        lookup-longest-shared-prefix
        sweep-global-spines!
        await-engine-ticket-coop!
        release-sessions-and-await!)

(def (subvector-prefix (v : :vector) (n : :fixnum))
  => :vector
  (let* ((k (fxmin n (vector-length v)))
         (out (make-vector k 0)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i k)
        (vector-set! out i (vector-ref v i))
        (lp (fx+ i 1))))
    out))

;; Join barrier for any in-flight Actor async DRAM->HBM slice (Quint Specs #18 & #23)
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

;; Join barrier for any in-flight Actor sliced HBM->DRAM offload slice (Quint Spec #23).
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
      (emmu-offload-seq-destroy! ps.off-pending)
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
      (emmu-seq-release-all! ps.pf-seq)
      (set! ps.pf-seq #f))
    (set! ps.pf-cursor 0)
    (set! ps.pf-total 0)
    (atomic-fxbox-set! ps.pf-state 0 (memory-order release))
    (abort-pinned-offload! ps)
    (when ps.seq
      (when is-session?
        (radix-release! s.radix ps.phash))
      (emmu-seq-release-all! ps.seq)
      (set! ps.seq #f))
    (when ps.offload
      (emmu-offload-seq-destroy! ps.offload)
      (set! ps.offload #f))
    (void)))

;; Pure-Scheme prefix boundary arithmetic (formal contract Wave-9: replaces
;; `c-kont-model-prefix-{align-pos,keep-blocks,publish-tokens}` C FFI).
;; `KONT_STATE_SSM_SNAPSHOT == 2` requires exact `tokens_per_block` alignment.
(def (model-prefix-align-pos (model : :t) (best-lcp : :fixnum) (plen : :fixnum))
  => :fixnum
  (if (or (fx<= plen 0) (fx<= best-lcp 0))
    0
    (let ((max-pos (if (fx>= best-lcp plen) (fx- plen 1) best-lcp)))
      (if (fx= (c-kont-model-state-kind model) 2)
        (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
          (fx* (fxquotient max-pos tpb) tpb))
        max-pos))))

(def (model-prefix-keep-blocks (model : :t) (prefix-tokens : :fixnum))
  => :fixnum
  (if (fx<= prefix-tokens 0)
    0
    (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
      (if (fx= (c-kont-model-state-kind model) 2)
        (fxquotient prefix-tokens tpb)
        (fxquotient (fx+ prefix-tokens tpb -1) tpb)))))

(def (model-prefix-publish-tokens (model : :t) (raw-tok-len : :fixnum))
  => :fixnum
  (if (fx<= raw-tok-len 0)
    0
    (if (fx= (c-kont-model-state-kind model) 2)
      (let ((tpb (fxmax 1 (c-kont-model-tokens-per-block model))))
        (fx* (fxquotient raw-tok-len tpb) tpb))
      raw-tok-len)))

;; Canonical stratum publication length shared across HBM Global Spine,
;; Single-Flight prefill coalescing, Tier-3 disk cartridges, and Continuation VM.
;; On decoupled SSM pools, `raw-tl >= tpb` aligns to exact KV-block boundaries
;; (`floor(raw-tl / tpb) * tpb`) for zero partial-KV COW copies and Tier-3 disk
;; cartridge parity; sub-block spines (`0 < raw-tl < tpb`) publish at exact `raw-tl`.
(def (prefix-stratum-publish-tokens (model : :t) (raw-tl : :fixnum) (tpb : :fixnum))
  => :fixnum
  (cond
   ((fx<= raw-tl 0) 0)
   ((fx= (c-kont-model-ssm-decoupled model) 1)
    (if (fx>= raw-tl (fxmax 1 tpb))
      (model-prefix-publish-tokens model raw-tl)
      raw-tl))
   (else
    (model-prefix-publish-tokens model raw-tl))))

;; Bound decoupled SSM pool residency for pinned HBM spines via LRU eviction so
;; cached C4 strata never starve active decoding streams on 24--32 GB hosts.
;; Returns `#t` when at least 1 free SSM slot remains for the caller's next COW split.
(def (ensure-ssm-spine-headroom! (st : server-state) (keep-phash : :integer))
  => :boolean
  (using (s st :- server-state)
    (if (not (fx= (c-kont-model-ssm-decoupled s.model) 1))
      #t
      (let* ((cap (emmu-arena-ssm-capacity s.arena))
             (act (atomic-fxbox-ref s.active-reqs (memory-order acquire)))
             (reserve (fxmin (fxmax 1 (fxquotient cap 3)) (fxmax 1 (fx+ act 1)))))
        (let evict-lp ()
          (let ((free-now (fxmax 0 (fx- cap (emmu-arena-ssm-live-slots s.arena)))))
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
                        (if (and (fx> pub-toks 0) r.seq) (emmu-seq-block-count r.seq) 0))
                       ((fx> pub-toks 0) (model-prefix-keep-blocks s.model pub-toks))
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
                              (emmu-seq-fork r.seq)
                              (emmu-seq-fork-prefix r.seq keep-blks))))
                (when forked
                  (hash-put! s.spine-seqs phash
                             (make-hbm-pinned-session forked
                                                      (subvector-prefix r.pvec pub-toks)
                                                      phash
                                                      (+ now ttl)
                                                      r.producer-key
                                                      now
                                                      (emmu-seq-block-count forked)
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
      ;; Stage XVII-2 (formal contract): On decoupled-SSM models when no explicit C4 `spine-hash`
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
;; Proactive COW Session Reclamation (`ActorFanoutZeroSleepWakeup.lean`).
;; ============================================================================

(def %gpu-wake-buf (make-u8vector 64 0))
(def %gpu-wake-timeout-s 0.05)

(def (%drain-wake-pipe! wake-dev (buf : :u8vector))
  => :void
  (host-wake-pipe-drain! wake-dev buf))

;; Proved lost-wakeup-free order (`ActorFanoutZeroSleepWakeup.lean`):
;; drain stale bytes BEFORE acquire-recheck of hardware fence status.
(def (await-engine-ticket-coop! (st : server-state) ticket (bctx : :t))
  => :fixnum
  (using (s st :- server-state)
    (let ((eng s.engine)
          (wdev s.wake-dev)
          (wbuf %gpu-wake-buf))
      (if (not (fx= (c-kont-engine-ticket-status eng ticket) 0))
        (atomic-fxbox-fetch-add! s.completion-fastpath-hits 1 (memory-order relaxed))
        (let wait ()
          (when (fx= (c-kont-engine-ticket-status eng ticket) 0)
            (cond
              ((actor-exec-coop-yield-enabled? 'gpu-ticket-pending)
               (actor-exec-actor-yield!
                 (:- (current-wave-actor-scheduler) kont-actor-scheduler)
                 'gpu-ticket-pending
                 (cons ticket (lambda (tk) (c-kont-engine-ticket-status eng tk)))))
              (wdev
               (%drain-wake-pipe! wdev wbuf)
               (when (fx= (c-kont-engine-ticket-status eng ticket) 0)
                 (host-wake-pipe-wait-input! wdev %gpu-wake-timeout-s)
                 (atomic-fxbox-fetch-add! s.io-wake-events 1 (memory-order relaxed))
                 (%drain-wake-pipe! wdev wbuf)))
              (else
               (host-thread-yield!)))
            (wait))))
      (c-kont-engine-batch-await eng ticket bctx))))

;; Zero-sleep single-writer COW session release barrier via `:std/sync/completion`.
(def (release-sessions-and-await! (st : server-state) (sids : :list))
  => :void
  (using (s st :- server-state)
    (when (pair? sids)
      (let ((done (make-completion 'kont-reclaim-done)))
        (with-completion-fifo-gate s.q-mutex
          (set! s.pending-session-releases (append s.pending-session-releases sids))
          (set! s.pending-release-waiters (cons done s.pending-release-waiters))
          (atomic-fxbox-set! s.sweep-needed? 1 (memory-order release)))
        (server-ingress-notify! s)
        (completion-wait! done)
        (void)))))

(defstruct %serving-session-records-adapter () final: #t)

(defmethod {shared-prefix-len %serving-session-records-adapter}
  (lambda (_self v1 v2) (shared-prefix-len v1 v2)))
(defmethod {subvector-prefix %serving-session-records-adapter}
  (lambda (_self v n) (subvector-prefix v n)))
(defmethod {egress-stats %serving-session-records-adapter}
  (lambda (_self) (req-egress-stats)))
(defmethod {egress-telemetry-snapshot %serving-session-records-adapter}
  (lambda (_self) (req-egress-telemetry-snapshot)))
(defmethod {ingress-telemetry-snapshot %serving-session-records-adapter}
  (lambda (_self) (server-ingress-telemetry-snapshot)))
(defmethod {req-lifecycle-telemetry-snapshot %serving-session-records-adapter}
  (lambda (_self) (req-lifecycle-telemetry-snapshot)))
(defmethod {records-telemetry-snapshot %serving-session-records-adapter}
  (lambda (_self) (serve-records-telemetry-snapshot)))
(defmethod {shutting-down? %serving-session-records-adapter}
  (lambda (_self) (server-shutting-down?)))
(defmethod {reset-shutdown! %serving-session-records-adapter}
  (lambda (_self) (reset-server-shutdown!)))
(defmethod {ingress-registry-size %serving-session-records-adapter}
  (lambda (_self) (server-ingress-registry-size)))
(defmethod {prefix-stratum-publish-tokens %serving-session-records-adapter}
  (lambda (_self raw-tl tpb) (prefix-stratum-publish-tokens #f raw-tl tpb)))

(def (make-serving-session-records-iface)
  (ServingSessionRecordsIface (make-%serving-session-records-adapter)))
