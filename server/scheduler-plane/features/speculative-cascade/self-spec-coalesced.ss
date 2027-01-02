;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XVII-1 (ADR-0068): Coalesced Multi-Actor `Looped T=3` Batched
;;; Speculative Verification (`B = sum(1 + dlen_i)` on vectorized `8x32` AMX)
;;; + Coalesced `B = M` `T=1` Cold Drafting + Budget-Aware Chunk Sizing
;;; (`server/scheduler-plane/features/speculative-cascade/self-spec-coalesced.ss`).
;;;
;;; Eliminates the Stage XVI-3 per-request `R x 5.58 GB` weight-read bottleneck:
;;;   1. Stage 1: Parallel Actor-Fanout `:std/actor` async Lineage proposals across
;;;      the supervised worker pool (`actor-call-async` + `Completion`).
;;;   2. Stage 1.5: For any cold requests (`plen == 0`), coalesced O(1) COW
;;;      `T=1` batched drafting (`B = M` via `perform-wave-exec!`), fail-closed
;;;      restoring `target_passes` and releasing all forks in `finally`.
;;;   3. Stage 2: ONE single coalesced `T=3` GPU verification pass via
;;;      `actor-exec-coalesced-spec-wave!` (`B = sum(1 + dlen_i)` through all 96
;;;      effective layers ONCE -> SRFI-226 Layer-Slice Continuation +
;;;      `KONT_SLICE_KEEP_GPU_X` + `8x32` AMX + exact Hybrid-SSM `spec_ssm_ring`
;;;      rewind + persistent-pool Pass-3 verification + O(1) COW commit).
;;;   4. Stage 3: Commit verified tokens, publish prompt-to-gen seam + verified
;;;      slice into Lineage pool (including on final `'stop`/`'length` waves).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/actor
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-verify :std/sync/atomic)

(export compute-coalesced-chunk-limit
        compute-adaptive-lineage-window
        run-coalesced-multi-actor-spec-batch! self-spec-coalesced-fault-count reset-self-spec-coalesced-fault-count!)
(def *self-spec-coalesced-fault-count* (make-atomic-fxbox 0)) (def (self-spec-coalesced-fault-count) => :fixnum (atomic-fxbox-ref *self-spec-coalesced-fault-count* (memory-order acquire))) (def (reset-self-spec-coalesced-fault-count!) => :void (atomic-fxbox-set! *self-spec-coalesced-fault-count* 0 (memory-order release)) (void)) (def (%self-spec-coalesced-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *self-spec-coalesced-fault-count* 1 (memory-order relaxed)) #f)

;;; Analytic budget-aware & Decoupled-SSM-slot-aware coalesced chunk cap
;;; (Lean 4 `CoalescedMultiActorLoopedSafety.lean` Theorem 5):
;;;   - Guarantees `chunk_reqs <= max(1, ssm_free_slots)` so simultaneous COW
;;;     scratch forks never exhaust the decoupled SSM slot pool.
;;;   - Caps `total_rows <= eff_row_cap` so `spec_ssm_ring` never breaches
;;;     strict 4.5 GB / 5.0 GB unified memory caps.
(def (compute-coalesced-chunk-limit (n-reqs : :fixnum)
                                    (max-w : :fixnum)
                                    (is-ssm? : :boolean)
                                    (ssm-decoupled? : :boolean)
                                    (ssm-free-slots : :fixnum)
                                    (budget-mb : :fixnum)
                                    (max-batch : :fixnum)
                                    (sole-owner-reqs : :fixnum := 0)
                                    (pressure-level : :fixnum := 0))
  (let* ((eff-row-cap  (if (not is-ssm?)
                         (fxmax 2 (if (fx>= pressure-level 2)
                                    2
                                    (if (fx= pressure-level 1)
                                      (fxquotient (fxmax 2 max-batch) 2)
                                      max-batch)))
                         (wave-horizon-ssm-row-cap #t budget-mb max-batch pressure-level 32)))
         (per-req-rows (fx+ 1 (fxmax 0 max-w)))
         (by-rows      (fxmax 1 (fxquotient eff-row-cap per-req-rows)))
         ;; Stage XVIII: sole-owner decoupled-SSM requests borrow their own slot in O(1)
         ;; without allocating from `ssm-free-slots` (`InPlaceSsmSlotBorrowSafety.lean`).
         (eff-ssm      (fx+ (fxmax 0 ssm-free-slots) (fxmax 0 sole-owner-reqs)))
         (by-ssm       (if (and is-ssm? ssm-decoupled?)
                         (fxmax 1 eff-ssm)
                         n-reqs))
         (raw-max      (fxmax 1 (fxmin n-reqs (fxmin by-rows by-ssm))))
         ;; Balanced chunking: split `n=4, raw-max=3` into `2+2` (`2x B=10 = 1222 ms`)
         ;; instead of unbalanced `3+1` (`B=15+B=5 = 1339 ms`, 33% smaller ring!).
         (n-chunks     (if (and (fx> n-reqs raw-max) (fx>= raw-max 2))
                         (fxquotient (fx+ n-reqs raw-max -1) raw-max)
                         1))
         (max-reqs     (if (fx> n-chunks 1)
                         (fxmin raw-max (fxquotient (fx+ n-reqs n-chunks -1) n-chunks))
                         raw-max)))
    (values max-reqs eff-row-cap)))

;;; Stage XVIII-1 (ADR-0069): Adaptive 0-ms Lineage Window Escalation
;;; (Formal AMX Dispatch & Tail-Skip Safety Theorem 5):
;;;   - Cold requests (`T=1` drafting) strictly remain at `base-w` (zero extra draft cost).
;;;   - 0-ms Lineage proposals escalate up to `min(7, rem-cap, tile-w-cap)` so each GPU
;;;     verify pass saturates the hardware `8x64` / `16x32` / `32x32` AMX tile.
(def (compute-adaptive-lineage-window (base-w : :fixnum)
                                      (rem-cap : :fixnum)
                                      (tile-w-cap : :fixnum))
  => :fixnum
  (let* ((bw (fxmax 1 (fxmin 7 base-w)))
         (tc (fxmax bw (fxmin 7 tile-w-cap))))
    (fxmax 0 (fxmin rem-cap tc))))

;;; Coalesced `T=1` batched drafting for `M >= 1` cold requests (`dlen == 0`):
;;; forks all `M` sequences (`O(1)` COW), switches `loop_passes = 1` inside a
;;; fail-closed `try / finally` restoring `target_passes` and releasing every
;;; fork, and executes up to `W` batched `B = M` `T=1` steps via `perform-wave-exec!`.
(def (%coalesced-t1-batch-draft! (st : server-state)
                                 (reqs : :vector)
                                 (cold-idxs : :vector)
                                 (cur-poss : :s32vector)
                                 (max-ws : :s32vector)
                                 (draft-vecs : :vector)
                                 (draft-lens : :s32vector)
                                 (eos : :fixnum))
  => :void
  (using (s st :- server-state)
    (let* ((m             (vector-length cold-idxs))
           (target-passes (c-kont-model-loop-passes s.model)))
      (when (and (fx> m 0) (fx> target-passes 1))
        (let ((forks      (make-vector m #f))
              (prev-toks  (make-s32vector m 0))
              (alive      (make-vector m #t))
              (slot->cold (make-s32vector m 0))
              (global-w   0)
              (switched?  #f))
          (try
            (let ((fork-ok? #t))
              (let fi ((j 0))
                (when (and fork-ok? (fx< j m))
                  (let* ((idx (:- (vector-ref cold-idxs j) :fixnum))
                         (r   (:- (vector-ref reqs idx) gen-req))
                         (w   (s32vector-ref max-ws idx)))
                    (when (fx> w global-w) (set! global-w w))
                    (using (rq r :- gen-req)
                      (s32vector-set! prev-toks j rq.last-tok)
                      (let ((f (emmu-seq-fork rq.seq)))
                        (if f
                          (vector-set! forks j f)
                          (set! fork-ok? #f)))))
                  (fi (fx+ j 1))))
              (when (and fork-ok? (fx> global-w 0)
                         (not (fx= (c-kont-model-set-loop-passes s.model 1) 0)))
                (set! switched? #t)
                (let step-lp ((step 0))
                  (when (fx< step global-w)
                    (c-kont-batch-reset s.bctx)
                    (let ((n-pushed 0)
                          (push-ok? #t))
                      (let pj ((j 0))
                        (when (and push-ok? (fx< j m))
                          (let ((idx (:- (vector-ref cold-idxs j) :fixnum)))
                            (when (and (vector-ref alive j)
                                       (fx< step (s32vector-ref max-ws idx)))
                              (let* ((r   (:- (vector-ref reqs idx) gen-req))
                                     (pos (fx+ (s32vector-ref cur-poss idx) step))
                                     (tok (s32vector-ref prev-toks j))
                                     (bs  (using (rq r :- gen-req) rq.bitset)))
                                (if (fx>= (c-kont-batch-push s.bctx (vector-ref forks j) pos tok bs) 0)
                                  (begin
                                    (s32vector-set! slot->cold n-pushed j)
                                    (set! n-pushed (fx+ n-pushed 1)))
                                  (set! push-ok? #f)))))
                          (pj (fx+ j 1))))
                      (when (and push-ok? (fx> n-pushed 0))
                        (let ((ran (perform-wave-exec!
                                     s.model s.engine s.bctx s.deterministic-gemm 1
                                     'decode (lambda (tkt bc) (await-engine-ticket-coop! s tkt bc)))))
                          (when (fx= ran n-pushed)
                            (record-coalesced-t1-draft-step!)
                            (let rd ((sl 0))
                              (when (fx< sl n-pushed)
                                (let* ((j   (s32vector-ref slot->cold sl))
                                       (idx (:- (vector-ref cold-idxs j) :fixnum))
                                       (dt  (c-kont-batch-result-token s.bctx sl)))
                                  (if (or (fx< dt 0) (fx= dt eos))
                                    (vector-set! alive j #f)
                                    (let ((dv (:- (vector-ref draft-vecs idx) :s32vector)))
                                      (s32vector-set! dv step dt)
                                      (s32vector-set! draft-lens idx (fx+ step 1))
                                      (s32vector-set! prev-toks j dt))))
                                (rd (fx+ sl 1))))
                            (step-lp (fx+ step 1))))))))))
            (finally
              (when switched?
                (c-kont-model-set-loop-passes s.model target-passes))
              (let cl ((j 0))
                (when (fx< j m)
                  (let ((f (vector-ref forks j)))
                    (when f
                      (emmu-seq-release-all! f)
                      (vector-set! forks j #f)))
                  (cl (fx+ j 1))))))))))
  (void))

;;; Commit `acc` verified tokens for request `r` from flat `out-toks[base .. base+acc)`.
(def (%commit-coalesced-req-tokens! (st : server-state) (req : gen-req)
                                    (out-toks : :s32vector) (base : :fixnum)
                                    (acc : :fixnum) (eos : :fixnum))
  => :symbol
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let lp ((i 0 :- :fixnum))
      => :symbol
      (if (fx>= i acc)
        'continue
        (let ((nt (s32vector-ref out-toks (fx+ base i))))
          (if (fx= nt eos)
            'stop
            (begin
              (set! r.gen-ids (cons nt r.gen-ids))
              (set! r.last-tok nt)
              (set! r.decode-step (fx+ r.decode-step 1))
              (when r.stream?
                (fanout-post-emit-token! s r nt))
              (if (fx>= r.decode-step r.max-tokens)
                'length
                (lp (fx+ i 1))))))))))

;;; Execute one coalesced chunk of `K >= 2` concurrent `Looped T=3` requests.
;;; Returns `(values updated-active ok?)`.
(def (%run-coalesced-chunk! (st : server-state)
                            (chunk : :list)
                            (active : :list)
                            (eos : :fixnum)
                            (finish-fn : :procedure)
                            (eff-row-cap : :fixnum := 16))
  (using (s st :- server-state)
    (let* ((k          (length chunk))
           (reqs       (list->vector chunk))
           (peers      (ensure-spec-actor-pool! (fxmin 4 (fxmax 1 k))))
           (psz        (vector-length peers))
           (win-cfg    (fxmax 1 (fxmin 7 (self-spec-window))))
           (tile-w-cap (fxmin 7 (fxmax win-cfg (fx- (fxquotient eff-row-cap (fxmax 1 k)) 1))))
           (comps      (make-vector k #f))
           (cur-poss   (make-s32vector k 0))
           (max-ws     (make-s32vector k 0))
           (lin-ws     (make-s32vector k 0))
           (from-lin   (make-vector k #f))
           (draft-vecs (make-vector k #f))
           (draft-lens (make-s32vector k 0))
           (n-props    0))
      ;; Stage 1: Parallel Actor-Fanout `:std/actor` async Lineage proposals (AMX tile-filling!).
      (let fan ((i 0))
        (when (fx< i k)
          (let* ((r (:- (vector-ref reqs i) gen-req))
                 (cur-pos (using (rq r :- gen-req) (fx+ rq.plen rq.decode-step -1)))
                 (rem-cap (using (rq r :- gen-req)
                            (fxmin (fxmax 0 (fx- s.max-seq-len cur-pos 1))
                                   (fxmax 0 (fx- rq.max-tokens rq.decode-step 1)))))
                 (mw (fxmin win-cfg rem-cap))
                 (lw (compute-adaptive-lineage-window win-cfg rem-cap tile-w-cap)))
            (s32vector-set! cur-poss i cur-pos)
            (s32vector-set! max-ws i mw)
            (s32vector-set! lin-ws i lw)
            (vector-set! draft-vecs i (make-s32vector (fxmax 1 lw) 0))
            (when (fx> lw 0)
              (set! n-props (fx+ n-props 1))
              (vector-set! comps i
                (spec-actor-call-lineage-propose-async!
                  (:- (vector-ref peers (fxmodulo i psz)) Peer) r lw))))
          (fan (fx+ i 1))))
      (record-multi-actor-fanout! n-props)
      ;; Collect Lineage completions and identify cold requests (`dlen == 0`).
      (let ((cold-list '()))
        (let col ((i 0))
          (when (fx< i k)
            (let* ((comp (vector-ref comps i))
                   (pr   (if (Completion? comp)
                           (with-catch %self-spec-coalesced-record-fault-false! (lambda () (completion-wait! comp)))
                           #f))
                   (mw   (s32vector-ref max-ws i))
                   (lw   (s32vector-ref lin-ws i))
                   (plen (if (and (pair? pr) (fixnum? (car pr))) (fxmin lw (:- (car pr) :fixnum)) 0))
                   (pbuf (if (pair? pr) (cdr pr) #f)))
              (if (and (fx> plen 0) (s32vector? pbuf))
                (let ((dv (:- (vector-ref draft-vecs i) :s32vector)))
                  (let cp ((j 0))
                    (when (fx< j plen)
                      (s32vector-set! dv j (s32vector-ref pbuf j))
                      (cp (fx+ j 1))))
                  (s32vector-set! draft-lens i plen)
                  (vector-set! from-lin i #t)
                  (record-lineage-zero-ms-hit! plen))
                (when (fx> mw 0)
                  (set! cold-list (cons i cold-list)))))
            (col (fx+ i 1))))
        ;; Stage XX: When ALL `k` requests in the chunk are cold & unmasked on a
        ;; Hybrid-SSM Looped model (`T > 1`), fuse batched `T=1` draft (`lstage=1`),
        ;; batched 40L bonus (`lstage=3`), per-request zero-retention Coda-only move-borrow
        ;; (0 extra 74.8 MiB SSM slots!), and batched 56L `RESUME_CORE1` verify (`lstage=2`,
        ;; -41.7% heavy verify layers vs 96L!). Falls back cleanly on `-1`; fail-closed on `-2`.
        (let* ((out-stride     9)
               (out-toks       (make-s32vector (fx* k out-stride) 0))
               (out-cnts       (make-u32vector k 0))
               (out-eff-w      (make-u32vector k 0))
               (all-cold-fast?
                (and (fx= (length cold-list) k)
                     (fx= (c-kont-model-state-kind s.model) 2)
                     (fx> (c-kont-model-loop-core-end s.model) 0)
                     (fx> (c-kont-model-loop-passes s.model) 1)
                     (let um ((i 0))
                       (or (fx>= i k)
                           (and (not (using (rq (:- (vector-ref reqs i) gen-req) :- gen-req) rq.bitset))
                                (um (fx+ i 1)))))))
               (t0             (now-s))
               (fast-ran
                (if all-cold-fast?
                  (begin
                    (c-kont-batch-reset s.bctx)
                    (let ((push-ok? #t))
                      (let fp ((i 0))
                        (when (and push-ok? (fx< i k))
                          (using (rq (:- (vector-ref reqs i) gen-req) :- gen-req)
                            (when (fx< (c-kont-batch-push-unmasked
                                         s.bctx rq.seq (s32vector-ref cur-poss i) rq.last-tok)
                                       0)
                              (set! push-ok? #f)))
                          (fp (fx+ i 1))))
                      (if push-ok?
                        (engine-looped-self-spec-batch-s32!
                          s.engine s.bctx max-ws 1 eos s.deterministic-gemm
                          out-stride out-toks out-cnts out-eff-w)
                        -1)))
                  -1))
               (total-rows 0)
               (ran
                (cond
                 ((fx> fast-ran 0)
                  (set! total-rows fast-ran)
                  (record-coalesced-t1-draft-step!)
                  fast-ran)
                 ((fx= fast-ran -2) -2)
                 (else
                  ;; Stage 1.5 + Stage 2 standard path (warm Lineage, mixed hot+cold, masked, or fallback).
                  (when (pair? cold-list)
                    (%coalesced-t1-batch-draft!
                      st reqs (list->vector (reverse cold-list))
                      cur-poss max-ws draft-vecs draft-lens eos))
                  (let* ((reqs-vec       (make-vector k #f))
                         (out-hashes     (make-u64vector (fx* k out-stride) 0))
                         (out-chosen-lps (make-f64vector (fx* k out-stride) 0.0))
                         (out-top-cnts   (make-s32vector (fx* k out-stride) 0))
                         (out-top-ids    (make-s32vector (fx* k out-stride) 0))
                         (out-top-lps    (make-f64vector (fx* k out-stride) 0.0)))
                    (let bp ((i 0))
                      (when (fx< i k)
                        (let* ((r    (:- (vector-ref reqs i) gen-req))
                               (cpos (s32vector-ref cur-poss i))
                               (dv   (:- (vector-ref draft-vecs i) :s32vector))
                               (dl   (s32vector-ref draft-lens i)))
                          (set! total-rows (fx+ total-rows (fx+ 1 dl)))
                          ;; `actor-exec-coalesced-spec-wave!` item layout: `#(req cur-pos draft-len draft-s32 draft-off)`
                          (vector-set! reqs-vec i (vector r cpos dl dv 0)))
                        (bp (fx+ i 1))))
                    (set! t0 (now-s))
                    (actor-exec-coalesced-spec-wave!
                      st reqs-vec eos s.deterministic-gemm #f out-stride
                      out-toks out-cnts out-eff-w out-hashes
                      out-chosen-lps out-top-cnts out-top-ids out-top-lps 4)))))
               (ms (* (- (now-s) t0) 1000.0)))
          (if (fx< ran 0)
            (if (fx= ran -2)
              ;; Fail-closed: mid-exec failure after in-place sole-owner SSM mutation;
              ;; terminate chunk requests with 'oom rather than retrying mutated state.
              (let oom-lp ((i 0 :- :fixnum) (act active :- :list))
                (if (fx>= i k)
                  (values act #t)
                  (let ((r (:- (vector-ref reqs i) gen-req)))
                    (finish-fn st r 'oom)
                    (oom-lp (fx+ i 1) (remove-req-eq r act)))))
              (values active #f))
            (begin
              (record-coalesced-self-spec-wave! total-rows)
              ;; Stage 3: Commit verified tokens & publish prompt-gen seam + slice.
              (let cm ((i 0 :- :fixnum) (act active :- :list))
                (if (fx>= i k)
                  (values act #t)
                  (let* ((r    (:- (vector-ref reqs i) gen-req))
                         (acc  (u32vector-ref out-cnts i))
                         (dr   (u32vector-ref out-eff-w i))
                         (hits (fxmax 0 (fx- acc 1))))
                    (using (rq r :- gen-req)
                      (set! rq.spec-verify-ms (+ rq.spec-verify-ms ms))
                      (if (fx< acc 1)
                        (begin
                          (finish-fn st r 'oom)
                          (cm (fx+ i 1) (remove-req-eq r act)))
                        (begin
                          (record-self-spec-req-stats! st dr hits acc)
                          (let ((res (%commit-coalesced-req-tokens!
                                       st r out-toks (fx* i out-stride) acc eos))
                                (full-replay? (and (vector-ref from-lin i)
                                                   (fx> dr 0) (fx= hits dr))))
                            (unless full-replay?
                              (when (fx<= rq.decode-step (fxmax 8 acc))
                                (publish-prompt-gen-seam! r (fxmax 8 acc)))
                              (when (fx>= acc 2)
                                (publish-recent-verified-slice! r (fx+ acc 2))))
                            (if (eq? res 'continue)
                              (begin
                                (unless full-replay?
                                  (maybe-publish-stream-chunk! r))
                                (cm (fx+ i 1) act))
                              (begin
                                (finish-fn st r res)
                                (cm (fx+ i 1) (remove-req-eq r act))))))))))))))))))

;;; Stage XXI-2 (ADR-0071 Step 2): Coalesced Mixed-Depth `T=1 <-> T=target` wave
;;; for `R >= 2` concurrent requests in `mode="dynamic"`. Easy tokens exit at `T=1`
;;; (`-33.3%` layers); only low-confidence hard tokens restore Coda SSM and run ONE
;;; coalesced `RESUME_CORE1` pass (`-41.7%` skip). Fail-closed `-2` terminates chunk.
(def (%run-coalesced-mixed-depth-chunk! (st : server-state)
                                        (chunk : :list)
                                        (active : :list)
                                        (eos : :fixnum)
                                        (finish-fn : :procedure))
  (using (s st :- server-state)
    (let* ((k        (length chunk))
           (reqs     (list->vector chunk))
           (out-toks (make-s32vector k -1))
           (out-used (make-u32vector k 0))
           (out-mgs  (make-f32vector k 0.0))
           (tp       (self-spec-target-passes))
           (push-ok? #t))
      (c-kont-batch-reset s.bctx)
      (let plp ((i 0))
        (when (and push-ok? (fx< i k))
          (using (rq (:- (vector-ref reqs i) gen-req) :- gen-req)
            (let ((cpos (fx+ rq.plen rq.decode-step -1)))
              (if (or (not rq.seq) (fx>= cpos s.max-seq-len)
                      (fx< (c-kont-batch-push-unmasked s.bctx rq.seq cpos rq.last-tok) 0))
                (set! push-ok? #f))))
          (plp (fx+ i 1))))
      (if (not push-ok?)
        (values active #f)
        (let* ((t0 (now-s))
               (rc (engine-mixed-depth-batch-s32!
                     s.engine s.bctx #f tp
                     (self-spec-margin) (self-spec-prob)
                     s.deterministic-gemm out-toks out-used out-mgs))
               (ms (* (- (now-s) t0) 1000.0)))
          (cond
           ((fx= rc -2)
            ;; BUG F fail-closed custody: in-place SSM mutated before fault -> terminate 'oom.
            (let olp ((i 0 :- :fixnum) (act active :- :list))
              (if (fx>= i k)
                (values act #t)
                (let ((r (:- (vector-ref reqs i) gen-req)))
                  (finish-fn st r 'oom)
                  (olp (fx+ i 1) (remove-req-eq r act))))))
           ((not (fx= rc k))
            (values active #f))
           (else
            (record-coalesced-self-spec-wave! k)
            (let ((n-t1 0) (n-t3 0) (n-esc 0))
              (let clp ((i 0 :- :fixnum) (act active :- :list))
                (if (fx>= i k)
                  (begin
                    (record-dynamic-depth-stats! n-t1 n-t3 n-esc)
                    (values act #t))
                  (let* ((r  (:- (vector-ref reqs i) gen-req))
                         (nt (s32vector-ref out-toks i))
                         (up (u32vector-ref out-used i)))
                    (if (fx> up 1)
                      (begin (set! n-t3 (fx+ n-t3 1)) (set! n-esc (fx+ n-esc 1)))
                      (set! n-t1 (fx+ n-t1 1)))
                    (using (rq r :- gen-req)
                      (set! rq.decode-ms (+ rq.decode-ms ms))
                      (cond
                       ((fx< nt 0)
                        (finish-fn st r 'oom)
                        (clp (fx+ i 1) (remove-req-eq r act)))
                       ((fx= nt eos)
                        (finish-fn st r 'stop)
                        (clp (fx+ i 1) (remove-req-eq r act)))
                       (else
                        (set! rq.gen-ids (cons nt rq.gen-ids))
                        (set! rq.last-tok nt)
                        (set! rq.decode-step (fx+ rq.decode-step 1))
                        (when rq.stream? (fanout-post-emit-token! s r nt))
                        (if (fx>= rq.decode-step rq.max-tokens)
                          (begin
                            (finish-fn st r 'length)
                            (clp (fx+ i 1) (remove-req-eq r act)))
                          (begin
                            (maybe-publish-stream-chunk! r)
                            (clp (fx+ i 1) act)))))))))))))))))

;;; Public Stage XVII-1 / XXI-2 entry point: coalesces `R >= 2` concurrent `Looped T=3`
;;; (`mode="looped"`) AND mixed-depth `T=1 <-> T=3` (`mode="dynamic"`) waves; delegates
;;; single-request or `mode="tree"` waves to `run-multi-actor-spec-batch!`.
(def (run-coalesced-multi-actor-spec-batch! (st : server-state)
                                            (elig : :list)
                                            (active : :list)
                                            (eos : :fixnum)
                                            (finish-fn : :procedure))
  => :list
  (let ((n (length elig))
        (md (self-spec-mode)))
    (cond
     ((and (fx>= n 2) (string=? md "dynamic"))
      (using (s st :- server-state)
        (let ((lim (fxmax 2 (fxmin 32 s.max-batch))))
          (let dlp ((rem elig :- :list) (act active :- :list))
            => :list
            (if (null? rem)
              act
              (let take-d ((xs rem :- :list) (c lim :- :fixnum) (acc '() :- :list))
                => :list
                (if (or (null? xs) (fx<= c 0))
                  (let ((ch (reverse acc)))
                    (if (fx< (length ch) 2)
                      (dlp xs (run-multi-actor-spec-batch! st ch act eos finish-fn))
                      (let-values (((act2 ok?) (%run-coalesced-mixed-depth-chunk! st ch act eos finish-fn)))
                        (let ((act2-list (:- act2 :list)))
                          (if ok?
                            (dlp xs act2-list)
                            (dlp xs (run-multi-actor-spec-batch! st ch act2-list eos finish-fn)))))))
                  (take-d (cdr xs) (fx- c 1) (cons (car xs) acc)))))))))
     ((or (fx< n 2) (not (string=? md "looped")))
      (run-multi-actor-spec-batch! st elig active eos finish-fn))
     (else
      (using (s st :- server-state)
        (let*-values (((_rwg-admit? rwg-lvl _vcap) (residency-wave-guard-horizon-state)))
          (let* ((is-ssm?        (fx= (c-kont-model-state-kind s.model) 2))
                 (ssm-decoupled? (fx= (c-kont-model-ssm-decoupled s.model) 1))
                 (ssm-cap        (if ssm-decoupled? (emmu-arena-ssm-capacity s.arena) 0))
                 (ssm-live       (if ssm-decoupled? (emmu-arena-ssm-live-slots s.arena) 0))
                 (ssm-free       (fxmax 0 (fx- ssm-cap ssm-live)))
                 (budget-mb      (memory-governor-budget-mb))
                 (max-w          (fxmax 1 (fxmin 7 (self-spec-window))))
                 (sole-cnt       (if (and is-ssm? ssm-decoupled?)
                                   (let sc-lp ((xs elig) (acc 0))
                                     (if (null? xs)
                                       acc
                                       (let ((sq (using (rq (car xs) :- gen-req) rq.seq)))
                                         (sc-lp (cdr xs)
                                                (if (and sq (fx= (emmu-seq-ssm-is-sole-owner sq) 1))
                                                  (fx+ acc 1)
                                                  acc)))))
                                   0)))
            (let-values (((chunk-lim row-cap)
                          (compute-coalesced-chunk-limit
                            n max-w is-ssm? ssm-decoupled? ssm-free budget-mb
                            (fxmax s.max-batch s.prefill-chunk) sole-cnt rwg-lvl)))
            (let lp ((rem elig :- :list) (act active :- :list))
              => :list
              (if (null? rem)
                act
                (let* ((live-now (if (and is-ssm? ssm-decoupled?) (emmu-arena-ssm-live-slots s.arena) 0))
                       (free-now (if (and is-ssm? ssm-decoupled?) (fxmax 0 (fx- ssm-cap live-now)) n)))
                  (let take-c ((xs rem :- :list) (cnt chunk-lim :- :fixnum)
                               (sh-left free-now :- :fixnum) (acc '() :- :list))
                    => :list
                    (let* ((head-shared?
                            (and (pair? xs) is-ssm? ssm-decoupled?
                                 (let ((sq (using (rq (car xs) :- gen-req) rq.seq)))
                                   (not (and sq (fx= (emmu-seq-ssm-is-sole-owner sq) 1))))))
                           (stop? (or (null? xs)
                                      (fx<= cnt 0)
                                      (and head-shared? (fx<= sh-left 0) (pair? acc)))))
                      (if stop?
                        (let ((chunk (reverse acc)))
                          (if (fx< (length chunk) 2)
                            (lp xs (run-multi-actor-spec-batch! st chunk act eos finish-fn))
                            (let-values (((act2 ok?) (%run-coalesced-chunk! st chunk act eos finish-fn row-cap)))
                              (let ((act2-list (:- act2 :list)))
                                (if ok?
                                  (lp xs act2-list)
                                  ;; Fail-closed fallback on transient OOM / slot exhaustion.
                                  (lp xs (run-multi-actor-spec-batch! st chunk act2-list eos finish-fn)))))))
                        (take-c (cdr xs) (fx- cnt 1)
                                (if head-shared? (fx- sh-left 1) sh-left)
                                (cons (car xs) acc))))))))))))))))
