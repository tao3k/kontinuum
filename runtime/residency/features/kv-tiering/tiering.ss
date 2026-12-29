;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase M1 (ADR-0010):
;;;   Two-Tier HBM<->Host DRAM Cold-KV Offload/Restore & Joint Prefill/Decode
;;;   Slab Admission Control.
;;;
;;; Formal grounding:
;;;   - Quint Spec #17 (`kv_tiering_closed_loop_itl.qnt`, 7 adversarial mutants)
;;;   - Lean 4 Theorems 57 (`two_tier_kv_conservation_and_0ulp_roundtrip`) &
;;;     58 (`joint_slab_admission_no_oom_and_progress`).
;;;
;;; Guarantees:
;;;   1. Strict GPU-quiescent offload (`inflight_engine_slots == 0` at Step 1 /
;;;      pre-wave boundaries in `scheduler-loop!`).
;;;   2. Mandatory `radix-release!` before `c-kont-seq-offload-to-dram`
;;;      on session entries so block-0 refcounts never leak in HBM.
;;;   3. Immediate `c-kont-offload-seq-destroy` on transparent DRAM->HBM restore
;;;      so Host DRAM never leaks (`hbm_live == 0 && dram_live == 0` on drain).
;;;   4. Joint Prefill/Decode slab admission backpressure under tight `arena_blocks`
;;;      preventing concurrent OOM storms while guaranteeing single-request progress.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/interface
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/emmu-kv/delc-zero-trust-ensemble
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/types
                 register-server-emmu-kv-tiering-driver!)
        :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :std/sync/atom
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        (only-in :tao3k/kontinuum/std/ops/clock now-s now-ms)
        "./types.ss"
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        "./offload.ss")

(export reset-kv-tiering-stats!
        configure-kv-dram-pool!
        start-kv-prefetch-worker!
        kv-tiering-hint-prefetch!
        drive-async-prefetches!
        kv-offload-set-dram-floor-cap-bytes!
        kv-offload-dram-floor-cap-bytes
        kv-offload-set-host-budget-mb!
        kv-offload-host-budget-mb
        kv-tiering-dram-cap
        offload-pinned-entry!
        offload-cold-kv-for-headroom!
        restore-pinned-entry-to-hbm!
        admit-headroom-check!
        kv-tiering-metrics
        make-kv-tiering-iface)

(def *kv-restore-events*     (make-atomic-fxbox 0))
(def *kv-admission-defers*   (make-atomic-fxbox 0))

;; Thread-safe hint posted by HTTP worker threads before tokenization finishes,
;; waking the scheduler with unwind-safe locking under EMMU-KV close governance.
(def (kv-tiering-hint-prefetch! (st : server-state) (sid :? :string) (spine-hash :? :integer)
                                (producer-key :? :string := #f))
  => :void
  (when (and (not (delc-kv-transfer-closed?))
             (kv-async-prefetch-enabled?) (kv-pf-channel)
             (or (and (string? sid) (fx> (string-length sid) 0))
                 (and (integer? spine-hash) (> spine-hash 0))))
    (when (channel-try-put *kv-pf-hint-ch* (vector sid spine-hash producer-key))
      (atomic-fxbox-fetch-add! *kv-pending-hints* 1 (memory-order sequentially-consistent))
      (atomic-fxbox-fetch-add! *kv-pf-hint-count* 1 (memory-order relaxed))
      (when (server-ingress-sleeping? st)
        (server-ingress-notify! st))))
  (void))

(def (reset-kv-tiering-stats!)
  => :void
  (reset-kv-offload-stats!)
  (atomic-fxbox-set! *kv-restore-events* 0 (memory-order release))
  (atomic-fxbox-set! *kv-admission-defers* 0 (memory-order release))
  (reset-kv-slice-worker-stats!)
  (void))

;; Stage 3 O(1) Commit of a finished async prefetch (destroys DRAM copy & re-pins radix).
(def (commit-ready-prefetch! (st : server-state) (entry : pinned-session)
                             (is-session? : :boolean) (now : :integer))
  => :boolean
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((pstate (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
      (cond
       ((and (fx= pstate 2) ps.pf-seq
             (atomic-fxbox-try-transition! ps.pf-state 2 0))
        (let ((restored ps.pf-seq)
              (need (emmu-seq-block-count ps.pf-seq)))
          (set! ps.pf-seq #f)
          (set! ps.pf-done #f)
          (set! ps.pf-cursor 0)
          (set! ps.pf-total 0)
          ;; Retain clean CoW DRAM shadow when headroom permits (avoiding 2x ping-pong
          ;; write amplification); destroy immediately if shadow retention disabled or over cap.
          (when (and ps.offload
                     (not (and (kv-dram-shadow-retain-enabled?)
                               (fx<= (emmu-arena-dram-live-blocks s.arena) (kv-tiering-dram-cap s))
                               (emmu-offload-seq-matches-hbm-seq? s.arena ps.offload restored))))
            (emmu-offload-seq-destroy! ps.offload)
            (set! ps.offload #f))
          (set! ps.seq restored)
          (set! ps.last-access-ms now)
          (set! ps.block-count need)
          (when is-session?
            (let ((bid0 (emmu-seq-block-at restored 0)))
              (when (fx>= bid0 0)
                (radix-insert! s.radix ps.phash bid0 now)
                (when (> ps.expire-ms now)
                  (radix-pin-ttl! s.radix ps.phash now (- ps.expire-ms now))))))
          (atomic-fxbox-fetch-add! *kv-pf-commits* 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
          #t))
       ((and (fx= pstate 3)
             (atomic-fxbox-try-transition! ps.pf-state 3 0))
        (when ps.pf-seq
          (emmu-seq-release-all! ps.pf-seq)
          (set! ps.pf-seq #f))
        (set! ps.pf-done #f)
        (set! ps.pf-cursor 0)
        (set! ps.pf-total 0)
        #f)
       (else #f)))))

;; Stage 1 (Scheduler-Thread < 15 us): reserve disjoint HBM slabs & dispatch fan-out slice worker!
(def (schedule-async-prefetch-for-entry! (st : server-state) (entry : pinned-session)
                                         (max-blks : :fixnum) (extra-reserve : :fixnum)
                                         (has-victim? : :boolean := #f) (slice-sz : :fixnum := 0))
  => :boolean
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((pf-ch (kv-pf-channel)))
      (if (not (and (kv-async-prefetch-enabled?) pf-ch
                    (not ps.seq) ps.offload
                    (emmu-dram-slice-can-begin-restore?
                      (delc-kv-transfer-closed?)
                      (atomic-fxbox-ref ps.off-state (memory-order acquire))
                      (atomic-fxbox-ref ps.pf-state (memory-order acquire)))))
        #f
        (let* ((need (emmu-offload-seq-block-count ps.offload))
               (new-need (emmu-offload-seq-restore-new-hbm-blocks s.arena ps.offload))
               (headroom (fx+ new-need extra-reserve 2)))
          (when (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) headroom)
            (if (and has-victim? (fx> slice-sz 0))
              (kick-sliced-offload-for-headroom! s headroom slice-sz)
              (offload-cold-kv-for-headroom! s headroom)))
          (if (fx< (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena))) (fx+ new-need extra-reserve))
            #f
            (let ((res (emmu-seq-reserve-for-restore s.arena ps.offload (fxmax max-blks need))))
              (if (not res)
                #f
                (let ((comp (make-completion))
                      (first-cnt (if (and has-victim? (fx> slice-sz 0)) (fxmin slice-sz need) need)))
                  (set! ps.pf-seq res)
                  (set! ps.pf-done comp)
                  (set! ps.pf-cursor 0)
                  (set! ps.pf-total need)
                  (atomic-fxbox-try-transition! ps.pf-state 0 1)
                  (kv-mark-scan-needed!)
                  (atomic-fxbox-fetch-add! *kv-pf-started* 1 (memory-order relaxed))
                  (channel-put pf-ch
                    (vector 'restore-slice ps res ps.offload 0 first-cnt need comp))
                  #t)))))))))

;; Drain HTTP arrival prefetch hints & queued requests on the scheduler thread,
;; advancing bounded-slice HBM<->DRAM transfers (at most 1 slice/wave under streaming victim)
;; and committing ready sliced offloads in O(1) (< 15 us).
(def (drive-async-prefetches! (st : server-state) (active : :list))
  => :void
  (let ((pf-ch (kv-pf-channel)))
    (when (and (kv-async-prefetch-enabled?) pf-ch)
    (using (s st :- server-state)
      ;; O(1) wait-free skip (~10 ns) when zero async transfers, hints, or queued requests exist.
      (let ((need-scan? (fx> (atomic-fxbox-ref *kv-scan-needed* (memory-order acquire)) 0))
            (has-hints? (fx> (atomic-fxbox-ref *kv-pending-hints* (memory-order acquire)) 0))
            (pend       s.pending-reqs))
        (when (or need-scan? has-hints? (pair? pend))
          (let* ((tpb (fxmax 1 s.tokens-per-block))
                 (max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2))
                 (now (now-ms))
                 (act-rem (active-list-remaining-slabs s active))
                 (has-victim? (active-has-victim? active now))
                 (slice-sz (if has-victim? (kv-slice-slabs-config) 0))
                 (dispatched-slice? #f)
                 (any-active? #f))
            ;; 1. Commit any finished sliced offloads (`off-state == 2`) & advance paused slices (`== 4`).
            (def (step-table! tbl)
              (hash-for-each
                (lambda (_k (ps :- pinned-session))
                  (let ((ost (atomic-fxbox-ref ps.off-state (memory-order acquire))))
                    (cond
                     ((fx= ost 2) (commit-ready-offload! s ps))
                     ((fx= ost 3) (abort-pinned-offload! ps))
                     ((fx= ost 1) (set! any-active? #t))
                     ((fx= ost 4)
                      (if (and ps.off-pending ps.seq (or (not has-victim?) (not dispatched-slice?)))
                        (let* ((rem (fxmax 0 (fx- ps.off-total ps.off-cursor)))
                               (cnt (if (fx> slice-sz 0) (fxmin slice-sz rem) rem))
                               (comp (make-completion)))
                          (if (fx<= cnt 0)
                            (when (atomic-fxbox-try-transition! ps.off-state 4 2)
                              (commit-ready-offload! s ps))
                            (when (atomic-fxbox-try-transition! ps.off-state 4 1)
                              (set! ps.off-done comp)
                              (channel-put pf-ch
                                (vector 'offload-slice ps ps.off-pending ps.seq ps.off-cursor cnt ps.off-total comp))
                              (set! dispatched-slice? #t)
                              (set! any-active? #t))))
                        (set! any-active? #t)))))
                  (let ((pst (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
                    (cond
                     ((and (fx= pst 3)
                           (atomic-fxbox-try-transition! ps.pf-state 3 0))
                      (when ps.pf-seq (emmu-seq-release-all! ps.pf-seq) (set! ps.pf-seq #f))
                      (set! ps.pf-done #f)
                      (set! ps.pf-cursor 0)
                      (set! ps.pf-total 0))
                     ((or (fx= pst 1) (fx= pst 2)) (set! any-active? #t))
                     ((fx= pst 4)
                      (if (and ps.pf-seq ps.offload (or (not has-victim?) (not dispatched-slice?)))
                        (let* ((rem (fxmax 0 (fx- ps.pf-total ps.pf-cursor)))
                               (cnt (if (fx> slice-sz 0) (fxmin slice-sz rem) rem))
                               (comp (make-completion)))
                          (if (fx<= cnt 0)
                            (when (atomic-fxbox-try-transition! ps.pf-state 4 2)
                              (set! any-active? #t))
                            (when (atomic-fxbox-try-transition! ps.pf-state 4 1)
                              (set! ps.pf-done comp)
                              (channel-put pf-ch
                                (vector 'restore-slice ps ps.pf-seq ps.offload ps.pf-cursor cnt ps.pf-total comp))
                              (set! dispatched-slice? #t)
                              (set! any-active? #t))))
                        (set! any-active? #t))))))
                tbl))
            (when need-scan?
              (let ((gen0 (atomic-fxbox-ref *kv-scan-gen* (memory-order acquire))))
                (step-table! s.spine-seqs)
                (step-table! s.session-seqs)
                (when (and (not any-active?)
                           (fx= (atomic-fxbox-ref *kv-scan-gen* (memory-order acquire)) gen0))
                  (atomic-fxbox-try-transition! *kv-scan-needed* 1 0))))
            ;; 2. Kick newly arrived hints & queued requests (subject to 1-slice pacing when victim active).
            (def (maybe-kick! sid sh scope-or-prod-key)
              (let ((sess-matched? #f)
                    (scope-ok? (lambda ((ps :- pinned-session))
                                 (or (not scope-or-prod-key)
                                     (string=? (kv-scope-composite-scope-key ps.gov) scope-or-prod-key)
                                     (string=? ps.producer-key scope-or-prod-key)))))
                (when (and (string? sid) (fx> (string-length sid) 0))
                  (let ((ps (hash-get s.session-seqs sid)))
                    (when (and ps (< now (pinned-session-expire-ms ps)) (scope-ok? ps))
                      (set! sess-matched? #t)
                      (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                        (cond
                         ((and (fx= pst 0) (or (not has-victim?) (not dispatched-slice?)))
                          (when (schedule-async-prefetch-for-entry! s ps max-blks act-rem has-victim? slice-sz)
                            (set! dispatched-slice? #t)))
                         ((fx= pst 3) (commit-ready-prefetch! s ps #t now)))))))
                (when (and (not sess-matched?) (integer? sh) (> sh 0))
                  (let ((ps (hash-get s.spine-seqs sh)))
                    (when (and ps (< now (pinned-session-expire-ms ps)) (scope-ok? ps))
                      (let ((pst (atomic-fxbox-ref (pinned-session-pf-state ps) (memory-order acquire))))
                        (cond
                         ((and (fx= pst 0) (or (not has-victim?) (not dispatched-slice?)))
                          (when (schedule-async-prefetch-for-entry! s ps max-blks act-rem has-victim? slice-sz)
                            (set! dispatched-slice? #t)))
                         ((fx= pst 3) (commit-ready-prefetch! s ps #f now)))))))))
            (when has-hints?
              (atomic-fxbox-take-flag! *kv-pending-hints*)
              (let drain ()
                (let ((h (channel-try-get *kv-pf-hint-ch*)))
                  (when (vector? h)
                    (maybe-kick! (vector-ref h 0) (vector-ref h 1) (vector-ref h 2))
                    (drain)))))
            (for-each
              (lambda ((r :- gen-req))
                (unless r.disable-sharing?
                  (maybe-kick! r.session-id (if (> r.spine-hash 0) r.spine-hash #f)
                               (kv-scope-composite-scope-key r.gov))))
              pend)))))))
  (void))

;; Transparent lossless DRAM->HBM restore on session/spine resume (Lean Thms 57, 61--62, 75--76).
;; Rescues mid-sliced-offload HBM hits cleanly, commits ready async prefetches in O(1),
;; finishes paused/in-flight slices cleanly, or falls back to synchronous restore.
(def (restore-pinned-entry-to-hbm! (st : server-state) (entry : pinned-session)
                                   (is-session? : :boolean) (max-blks : :fixnum)
                                   (now : :integer))
  (using ((s st :- server-state)
          (ps entry :- pinned-session))
    (let ((pstate (atomic-fxbox-ref ps.pf-state (memory-order acquire))))
      (cond
       (ps.seq
        ;; Hit-rescue while cold HBM entry was mid-sliced-offload (Lean Thm 76: 0 leaks!).
        (when (fx> (atomic-fxbox-ref ps.off-state (memory-order acquire)) 0)
          (abort-pinned-offload! ps)
          (atomic-fxbox-fetch-add! *kv-sliced-aborts* 1 (memory-order relaxed)))
        (set! ps.last-access-ms now)
        (values #t #f 0.0))
       ((fx= pstate 2)
        (let ((t0 (now-s)))
          (if (commit-ready-prefetch! s ps is-session? now)
            (let ((dt (* (- (now-s) t0) 1000.0)))
              (delc-record-restore-ms! dt)
              (atomic-fxbox-fetch-add! *kv-pf-zero-stall-hits* 1 (memory-order relaxed))
              (values #t #t dt))
            (values #f #f 0.0))))
       ((or (fx= pstate 1) (fx= pstate 4))
        (let* ((t0 (now-s))
               (fin (if (fx= pstate 1) (await-pinned-prefetch! ps) 4)))
          (atomic-fxbox-fetch-add! *kv-pf-partial-waits* 1 (memory-order relaxed))
          (when (and (fx= fin 4) ps.pf-seq ps.offload)
            (let* ((rem (fxmax 0 (fx- ps.pf-total ps.pf-cursor)))
                   (rc (if (fx> rem 0)
                         (emmu-seq-copy-dram-slice! ps.pf-seq ps.offload ps.pf-cursor rem)
                         1)))
              (set! fin (if (fx= rc 1) 2 3))
              (set! ps.pf-cursor ps.pf-total)
              (atomic-fxbox-swap! ps.pf-state fin (memory-order acquire-release))))
          (if (and (fx= fin 2) (commit-ready-prefetch! s ps is-session? now))
            (let ((dt (* (- (now-s) t0) 1000.0)))
              (delc-record-restore-ms! dt)
              (values #t #t dt))
            (begin
              (when ps.pf-seq (emmu-seq-release-all! ps.pf-seq) (set! ps.pf-seq #f))
              (set! ps.pf-done #f)
              (set! ps.pf-cursor 0)
              (set! ps.pf-total 0)
              (atomic-fxbox-take-flag! ps.pf-state)
              (values #f #f 0.0)))))
       (ps.offload
        (let* ((need (emmu-offload-seq-block-count ps.offload))
               (new-need (emmu-offload-seq-restore-new-hbm-blocks s.arena ps.offload)))
          (when (fx> new-need 0)
            (offload-cold-kv-for-headroom! s (fx+ new-need 2)))
          (let* ((t0 (now-s))
                 (restored (emmu-seq-restore-from-dram s.arena ps.offload (fxmax max-blks need))))
            (if restored
              (let ((dt (* (- (now-s) t0) 1000.0)))
                ;; Retain clean CoW DRAM shadow under floor cap when verified 1:1
                ;; against `restored`; otherwise destroy immediately for 0 leaked DRAM slabs!
                (unless (and (kv-dram-shadow-retain-enabled?)
                             (fx<= (emmu-arena-dram-live-blocks s.arena) (kv-tiering-dram-cap s))
                             (emmu-offload-seq-matches-hbm-seq? s.arena ps.offload restored))
                  (emmu-offload-seq-destroy! ps.offload)
                  (set! ps.offload #f))
                (set! ps.seq restored)
                (set! ps.last-access-ms now)
                (set! ps.block-count need)
                (when is-session?
                  (let ((bid0 (emmu-seq-block-at restored 0)))
                    (when (fx>= bid0 0)
                      (radix-insert! s.radix ps.phash bid0 now)
                      (when (> ps.expire-ms now)
                        (radix-pin-ttl! s.radix ps.phash now (- ps.expire-ms now))))))
                (delc-record-restore-ms! dt)
                (when (fx> new-need 0)
                  (record-copy-rate-obs! new-need dt))
                (atomic-fxbox-fetch-add! *kv-restore-events* 1 (memory-order relaxed))
                (values #t #t dt))
              (values #f #f 0.0)))))
       (else
        (values #f #f 0.0))))))

;; Estimate remaining unallocated HBM slabs needed by a currently active request,
;; deduplicating shared C4 single-flight leader spines so followers do not double-count
;; the leader's full spine slab reservation under tight HBM (Quint #17 / Lean Thm 58).
(def (active-req-remaining-slabs (st : server-state) (req : gen-req) (spine-credited? : :boolean))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (total-need (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (have (if r.seq (emmu-seq-block-count r.seq) 0))
           (eff-have (if (and spine-credited? (not r.disable-sharing?) (fx> r.spine-tok-len 0))
                       (fxmax have (fxquotient r.spine-tok-len tpb))
                       have)))
      (fxmax 0 (fx- total-need eff-have)))))

(def (active-list-remaining-slabs (st : server-state) (active : :list))
  => :fixnum
  (let lp ((xs active :- :list) (seen '() :- :list) (acc 0 :- :fixnum))
    => :fixnum
    (if (null? xs)
      acc
      (let* ((r (:- (car xs) gen-req))
             (sh (gen-req-spine-hash r))
             (pk (kv-scope-composite-scope-key (gen-req-gov r)))
             (shareable? (and (not (gen-req-disable-sharing? r)) (> sh 0) (fx> (gen-req-spine-tok-len r) 0)))
             (already? (and shareable?
                            (let slp ((ys seen :- :list))
                              => :boolean
                              (cond
                               ((null? ys) #f)
                               ((and (= (caar ys) sh) (string=? (cdar ys) pk)) #t)
                               (else (slp (cdr ys)))))))
             (next-seen (if (and shareable? (not already?)) (cons (cons sh pk) seen) seen)))
        (lp (cdr xs) next-seen (fx+ acc (active-req-remaining-slabs st r already?)))))))

;; Estimate NEW HBM slabs required to admit `req` cleanly (crediting already-HBM-resident
;; COW-shared prefixes and active single-flight leader spines).
(def (req-estimated-hbm-need (st : server-state) (req : gen-req) (active : :list) (now : :integer))
  => :fixnum
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (full-slabs (fx+ (fxquotient (fx+ r.plen r.max-tokens (fx- tpb 1)) tpb) 1))
           (shared-hbm-toks 0))
      (let ((reconv-blks 0))
        ;; ADR-0018: Multi-choice fanout followers fork an already-HBM-resident COW prompt snapshot.
        (let ((fg r.fanout))
          (when (and fg (fx> r.choice-index 0)
                     (using (g fg :- fanout-group) (and g.prefix-seq #t)))
            (set! shared-hbm-toks (fxmax shared-hbm-toks (fxmax 0 (fx- r.plen 1))))))
        (unless r.disable-sharing?
          (let ((sess (and r.session-id (hash-get s.session-seqs r.session-id))))
            (when (and sess
                       (using (ps sess :- pinned-session)
                         (and (< now ps.expire-ms)
                              (string=? (kv-scope-composite-scope-key ps.gov)
                                        (kv-scope-composite-scope-key r.gov)))))
              (using (ps sess :- pinned-session)
                (cond
                 ((or ps.seq ps.pf-seq)
                  (set! shared-hbm-toks
                        (fxmax shared-hbm-toks (shared-prefix-len ps.pvec r.pvec))))
                 (ps.offload
                  (let* ((tot (emmu-offload-seq-block-count ps.offload))
                         (new-b (emmu-offload-seq-restore-new-hbm-blocks s.arena ps.offload)))
                    (set! reconv-blks (fxmax reconv-blks (fxmax 0 (fx- tot new-b)))))))))
            (let ((gsp (lookup-longest-shared-prefix s r now)))
              (when gsp
                (using (gp gsp :- pinned-session)
                  (cond
                   ((or gp.seq gp.pf-seq)
                    (set! shared-hbm-toks
                          (fxmax shared-hbm-toks (shared-prefix-len gp.pvec r.pvec))))
                   (gp.offload
                    (let* ((tot (emmu-offload-seq-block-count gp.offload))
                           (new-b (emmu-offload-seq-restore-new-hbm-blocks s.arena gp.offload)))
                      (set! reconv-blks (fxmax reconv-blks (fxmax 0 (fx- tot new-b))))))))))
            ;; Credit in-flight active requests ONLY when `a` is an active single-flight spine
            ;; leader (`a.prefill-pos < a.spine-tok-len`) and `r` will not perform a flat unshared
            ;; DRAM session restore (prevents flat-mode oversubscription OOM when siblings resume).
            (let ((flat-dram-sess?
                   (and sess (not (kv-dram-cow-dedup-enabled?))
                        (using (ps sess :- pinned-session)
                          (and (not ps.seq) ps.offload (< now ps.expire-ms)
                               (string=? (kv-scope-composite-scope-key ps.gov)
                                         (kv-scope-composite-scope-key r.gov)))))))
              (when (and (not flat-dram-sess?) (> r.spine-hash 0) (fx> r.spine-tok-len 0))
                (for-each
                  (lambda ((a :- gen-req))
                    (when (and (not a.disable-sharing?)
                               (fx< a.prefill-pos a.spine-tok-len)
                               (= a.spine-hash r.spine-hash)
                               (string=? (kv-scope-composite-scope-key a.gov)
                                         (kv-scope-composite-scope-key r.gov)))
                      (set! shared-hbm-toks (fxmax shared-hbm-toks r.spine-tok-len))))
                  active)))))
        (let ((shared-blks (fxmax reconv-blks (fxquotient shared-hbm-toks tpb))))
          (fxmax 2 (fx- full-slabs shared-blks)))))))

;; Joint Prefill/Decode Slab Admission Gate (Lean Theorems 58, 61--65 & Quint Specs #17--#19):
;; Returns `'admit`, `'defer` (bounded backpressure or O1 cost-gated 1-wave async prefetch
;; overlap protecting streaming victims & heavy 12K+/PCIe restores), or `'oom`.
(def (admit-headroom-check! (st : server-state) (req : gen-req) (active : :list) (now : :integer)
                            (active-wave-ms 15.0) (itl-budget-ms 55.0))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((tpb (fxmax 1 s.tokens-per-block))
           (min-prompt-slabs (fxquotient (fx+ r.plen tpb) tpb)))
      (if (fx> min-prompt-slabs s.arena-blocks)
        'oom
        (let* ((act-rem (active-list-remaining-slabs s active))
               (has-victim? (active-has-victim? active now))
               (slice-sz (if has-victim? (kv-slice-slabs-config) 0))
               (gate-mode (kv-prefetch-gate-mode))
               (rate-ms (current-copy-ms-per-blk))
               (wave-ms (flmax 4.0 (if (flonum? active-wave-ms) active-wave-ms 15.0)))
               (victim-floor (flmin 1.5 (fl* 0.12 (flmax 10.0 (if (flonum? itl-budget-ms) itl-budget-ms 55.0)))))
               ;; Phase O1 + ADR-0013 Stage 3A Sliced Cost-Gated Async Prefetch Overlap (Quint #19 & #23):
               ;;   - pf-state in {1, 4} (copying or slice-paused): ALWAYS defer 1 wave (free overlap!).
               ;;   - pf-state == 0: defer 1 wave IFF streaming victim protected OR heavy copy;
               ;;     fast non-streaming batch copies bypass!
               ;;   - Deadlock-free: strictly bypassed whenever `active` is empty.
               (pf-defer?
                (and (pair? active)
                     (kv-async-prefetch-enabled?)
                     (kv-pf-channel)
                     (not r.disable-sharing?)
                     (let* ((max-blks (fx+ (fxquotient (fx+ s.max-seq-len tpb -1) tpb) 2))
                            (check-entry!
                             (lambda (ps)
                               (and ps
                                    (using (p ps :- pinned-session)
                                      (and (not p.seq) p.offload
                                           (< now p.expire-ms)
                                           (string=? (kv-scope-composite-scope-key p.gov)
                                                     (kv-scope-composite-scope-key r.gov))
                                           (let ((pst (atomic-fxbox-ref p.pf-state (memory-order acquire))))
                                             (cond
                                              ((or (fx= pst 1) (fx= pst 4)) #t)
                                              ((fx= pst 0)
                                               (let* ((nblks (emmu-offload-seq-restore-new-hbm-blocks s.arena p.offload))
                                                      (est-copy (fl* (fixnum->flonum nblks) rate-ms))
                                                      (by-victim? (and has-victim? (fl>= est-copy victim-floor)))
                                                      (by-heavy? (fl>= (fl* 2.0 est-copy) wave-ms)))
                                                 (cond
                                                  ((string=? gate-mode "always")
                                                   (and (schedule-async-prefetch-for-entry! s p max-blks act-rem has-victim? slice-sz)
                                                        (begin
                                                          (atomic-fxbox-fetch-add! *kv-pf-cost-defers-heavy* 1 (memory-order relaxed))
                                                          #t)))
                                                  ((string=? gate-mode "hint")
                                                   (atomic-fxbox-fetch-add! *kv-pf-cost-bypasses-fast* 1 (memory-order relaxed))
                                                   #f)
                                                  ((or by-victim? by-heavy?)
                                                   (and (schedule-async-prefetch-for-entry! s p max-blks act-rem has-victim? slice-sz)
                                                        (begin
                                                          (if by-victim?
                                                            (atomic-fxbox-fetch-add! *kv-pf-cost-defers-victim* 1 (memory-order relaxed))
                                                            (atomic-fxbox-fetch-add! *kv-pf-cost-defers-heavy* 1 (memory-order relaxed)))
                                                          #t)))
                                                  (else
                                                   (atomic-fxbox-fetch-add! *kv-pf-cost-bypasses-fast* 1 (memory-order relaxed))
                                                   #f))))
                                              (else #f)))))))))
                       (let ((sess (and r.session-id (hash-get s.session-seqs r.session-id))))
                         (if (and sess
                                  (using (p sess :- pinned-session)
                                    (and (< now p.expire-ms)
                                         (string=? (kv-scope-composite-scope-key p.gov)
                                                   (kv-scope-composite-scope-key r.gov)))))
                           (check-entry! sess)
                           (and (> r.spine-hash 0)
                                (check-entry! (hash-get s.spine-seqs r.spine-hash)))))))))
          (if pf-defer?
            'defer
            (let* ((req-need (req-estimated-hbm-need s r active now))
                   (need-free (fx+ act-rem req-need))
                   (free0 (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena)))))
              (when (fx< free0 need-free)
                (if (and (pair? active) has-victim? (fx> slice-sz 0))
                  (kick-sliced-offload-for-headroom! s need-free slice-sz)
                  (offload-cold-kv-for-headroom! s need-free)))
              (let ((free1 (fxmax 0 (fx- s.arena-blocks (emmu-arena-live-blocks s.arena)))))
                (cond
                 ((fx>= free1 need-free) 'admit)
                 ((pair? active)
                  (atomic-fxbox-fetch-add! *kv-admission-defers* 1 (memory-order relaxed))
                  'defer)
                 (else
                  ;; Active set is empty & prompt fits in arena: offload all remaining cold HBM caches
                  ;; and admit unconditionally (Theorem 58 progress / deadlock-freedom).
                  (offload-cold-kv-for-headroom! s s.arena-blocks)
                  'admit))))))))))

;; Separate, non-conflated Two-Tier HBM<->DRAM memory accounting for `/metrics`.
(def (kv-tiering-metrics (st : server-state))
  (using (s st :- server-state)
    (let* ((bpb s.bytes-per-block)
           (dram-live (emmu-arena-dram-live-blocks s.arena))
           (pool-alloc (emmu-arena-dram-pool-alloc-blocks s.arena))
           (pool-free (emmu-arena-dram-pool-free-blocks s.arena))
           (dedup-hits (emmu-arena-dram-dedup-offload-hits s.arena))
           (reconv-hits (emmu-arena-dram-reconverge-restore-hits s.arena)))
      (hash ("enabled" (kv-tiering-enabled?))
            ("dram_max_blocks" (kv-tiering-dram-cap s))
            ("dram_live_slabs" dram-live)
            ("dram_live_bytes" (* dram-live bpb))
            ("dram_pool_enabled" (kv-dram-pool-enabled?))
            ("dram_cow_dedup_enabled" (kv-dram-cow-dedup-enabled?))
            ("dram_shadow_retain_enabled" (kv-dram-shadow-retain-enabled?))
            ("dram_shadow_redrops" (atomic-fxbox-ref *kv-dram-shadow-redrops* (memory-order acquire)))
            ("dram_shadow_sheds" (atomic-fxbox-ref *kv-dram-shadow-sheds* (memory-order acquire)))
            ("dram_dedup_offload_hits" dedup-hits)
            ("dram_reconverge_restore_hits" reconv-hits)
            ("dram_dedup_saved_bytes" (* dedup-hits bpb))
            ("dram_reconverge_saved_bytes" (* reconv-hits bpb))
            ("dram_pool_alloc_slabs" pool-alloc)
            ("dram_pool_free_slabs" pool-free)
            ("dram_pool_alloc_bytes" (* pool-alloc bpb))
            ("dram_pool_hits" (emmu-arena-dram-pool-hits s.arena))
            ("dram_pool_misses" (emmu-arena-dram-pool-misses s.arena))
            ("offloaded_blocks_total" (emmu-arena-dram-offloaded-blocks s.arena))
            ("restored_blocks_total" (emmu-arena-dram-restored-blocks s.arena))
            ("offload_events" (kv-offload-events-count))
            ("restore_events" (atomic-fxbox-ref *kv-restore-events* (memory-order acquire)))
            ("dram_evictions" (kv-dram-evictions-count))
            ("admission_defers" (atomic-fxbox-ref *kv-admission-defers* (memory-order acquire)))
            ("offload_ms_total" (kv-offload-ms-total-val))
            ("restore_ms_total" (delc-restore-ms-total))
            ("emmu_kv_sink_tail" (delc-sink-tail-transfer-stats))
            ("async_prefetch_enabled" (kv-async-prefetch-enabled?))
            ("prefetch_gate_mode" (kv-prefetch-gate-mode))
            ("copy_ms_per_slab_ewma" (current-copy-ms-per-blk))
            ("async_prefetch_hints" (atomic-fxbox-ref *kv-pf-hint-count* (memory-order acquire)))
            ("async_prefetch_started" (atomic-fxbox-ref *kv-pf-started* (memory-order acquire)))
            ("async_prefetch_commits" (atomic-fxbox-ref *kv-pf-commits* (memory-order acquire)))
            ("async_prefetch_zero_stall_hits" (atomic-fxbox-ref *kv-pf-zero-stall-hits* (memory-order acquire)))
            ("async_prefetch_partial_waits" (atomic-fxbox-ref *kv-pf-partial-waits* (memory-order acquire)))
            ("async_prefetch_cost_defers_victim" (atomic-fxbox-ref *kv-pf-cost-defers-victim* (memory-order acquire)))
            ("async_prefetch_cost_defers_heavy" (atomic-fxbox-ref *kv-pf-cost-defers-heavy* (memory-order acquire)))
            ("async_prefetch_cost_bypasses_fast" (atomic-fxbox-ref *kv-pf-cost-bypasses-fast* (memory-order acquire)))
            ("async_prefetch_bg_copy_ms_total" (atom-deref *kv-pf-bg-copy-ms*))
            ("sliced_slab_budget" (kv-slice-slabs-config))
            ("sliced_restore_slices" (atomic-fxbox-ref *kv-sliced-restore-slices* (memory-order acquire)))
            ("sliced_offload_slices" (atomic-fxbox-ref *kv-sliced-offload-slices* (memory-order acquire)))
            ("sliced_offload_commits" (atomic-fxbox-ref *kv-sliced-offload-commits* (memory-order acquire)))
            ("sliced_aborts" (atomic-fxbox-ref *kv-sliced-aborts* (memory-order acquire)))))))

(defstruct kv-tiering-adapter () final: #t)
(defmethod {configure-dram-pool! kv-tiering-adapter} (lambda (_self st) (configure-kv-dram-pool! st)))
(defmethod {dram-cap kv-tiering-adapter} (lambda (_self st) (kv-tiering-dram-cap st)))
(defmethod {set-dram-floor-cap-bytes! kv-tiering-adapter} (lambda (_self cap) (kv-offload-set-dram-floor-cap-bytes! cap)))
(defmethod {dram-floor-cap-bytes kv-tiering-adapter} (lambda (_self) (kv-offload-dram-floor-cap-bytes)))
(defmethod {set-host-budget-mb! kv-tiering-adapter} (lambda (_self mb) (kv-offload-set-host-budget-mb! mb)))
(defmethod {host-budget-mb kv-tiering-adapter} (lambda (_self) (kv-offload-host-budget-mb)))
(defmethod {hint-prefetch! kv-tiering-adapter} (lambda (_self st sid h pk) (kv-tiering-hint-prefetch! st sid h pk)))
(defmethod {drive-async-prefetches! kv-tiering-adapter} (lambda (_self st active) (drive-async-prefetches! st active)))
(defmethod {offload-cold-for-headroom! kv-tiering-adapter} (lambda (_self st need) (offload-cold-kv-for-headroom! st need)))
(defmethod {admit-headroom-check! kv-tiering-adapter} (lambda (_self st req active now) (admit-headroom-check! st req active now)))
(defmethod {metrics kv-tiering-adapter} (lambda (_self st) (kv-tiering-metrics st)))
(defmethod {reset-stats! kv-tiering-adapter} (lambda (_self) (reset-kv-tiering-stats!)))

(def (make-kv-tiering-iface)
  (KvTieringIface (make-kv-tiering-adapter)))

(register-server-emmu-kv-tiering-driver!
  (.o hint-prefetch!:    kv-tiering-hint-prefetch!
      drive-prefetches!: drive-async-prefetches!
      offload-cold!:     offload-cold-kv-for-headroom!
      restore-to-hbm!:   restore-pinned-entry-to-hbm!
      admit-headroom!:   admit-headroom-check!
      tiering-metrics:   kv-tiering-metrics))
