;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme-Owned Persistent-Pool Actor-Fanout Coalesced Speculative Co-Execution
;;; & Cooperative Async Verification Engine (`server/scheduler-plane/features/speculative-cascade/spec-verify.ss`).
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t` types.
;;; Re-exports lane helpers from `runtime/epistemic-collapse/features/spec-verify-lanes/lanes.ss`.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        (only-in :tao3k/kontinuum/std/contracts/substrate-residency-port-capability
                 substrate-slice-default-governor
                 substrate-slice-residency-state
                 substrate-slice-spec-verify-cap
                 substrate-slice-worker-fanout)
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/profiles/inference/spec-profile
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/epistemic-collapse/features/spec-verify-lanes/lanes
        :tao3k/kontinuum/runtime/epistemic-collapse/features/sampler-config/engine
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines)

(export actor-exec-spec-wave-core!
        actor-exec-coalesced-spec-wave!
        fanout-verify-spec-logits-f32!
        fanout-spec-resolve-mask-outcome
        fanout-spec-verify-waves-count
        fanout-spec-verify-pressure-denials-count
        fanout-spec-verify-reset-pressure-denials!
        fanout-spec-verify-reset-metrics!)

(def fanout-spec-resolve-mask-outcome spec-verify-resolve-mask-outcome)
(def fanout-spec-verify-waves-count parallel-spec-verify-waves-count)
(def fanout-spec-verify-reset-metrics! spec-verify-reset-metrics!)

(def %spec-verify-pressure-denials (make-fx-counter 0))

(def (fanout-spec-verify-pressure-denials-count) => :fixnum
  (fx-counter-ref %spec-verify-pressure-denials))

(def (fanout-spec-verify-reset-pressure-denials!) => :void
  (fx-counter-set! %spec-verify-pressure-denials 0)
  (void))

;; Engine-level Scheme-owned 3-pass coalesced speculative verification core.
;; Works on both live serving (`server-state`) and standalone engine unit tests.
(def (actor-exec-spec-wave-core! eng model bctx tok
                               (max-batch : :fixnum)
                               (max-seq-len : :fixnum)
                               await-fn
                               (descs-vec : :vector)
                               (eos : :fixnum)
                               (deterministic-gemm : :fixnum)
                               (collect-hash? : :boolean)
                               (out-stride : :fixnum)
                               (out-toks : :s32vector)
                               (out-cnts : :u32vector)
                               (out-eff-w : :u32vector)
                               (out-hashes : :u64vector)
                               (out-chosen-lps : :f64vector)
                               (out-top-cnts : :s32vector)
                               (out-top-ids : :s32vector)
                               (out-top-lps : :f64vector)
                               (max-workers : :fixnum := 4))
  => :fixnum
  (:- (let-values (((srg-adm? srg-lvl srg-madm?) (substrate-slice-residency-state)))
    (let* ((num-reqs (vector-length descs-vec))
           (raw-max-w (fxmin (spec-policy-desc-max-w (active-spec-policy))
                             (fxmax 0 (fx- out-stride 1))))
           (eff-max-w (substrate-slice-spec-verify-cap raw-max-w srg-adm? srg-lvl srg-madm?))
           (eff-workers (substrate-slice-worker-fanout max-workers srg-adm? srg-lvl srg-madm?)))
      (cond
       ((fx= num-reqs 0) 0)
       ;; Fail closed BEFORE Pass-1 DFA, Pass-2 COW scratch forks, or SSM ring alloc!
       ((fx< eff-max-w 0)
        (fx-counter-add! %spec-verify-pressure-denials 1)
        (.call (substrate-slice-default-governor) record-spec-verify-deny!)
        -1)
       (else
        (let* ((V (c-kont-model-vocab-size model))
               (tpb (c-kont-model-tokens-per-block model))
               (max-w-cap eff-max-w)
               (max-workers eff-workers)
               (row-masks-vec (make-vector num-reqs #f))
               (raw-eff-w (make-s32vector num-reqs 0))
               (eff-w (make-s32vector num-reqs 0))
               (row-off (make-s32vector num-reqs 0))
               (req-unsat (make-vector num-reqs #f))
               (tmp-masks-vec (make-vector num-reqs '()))
               (scratches (make-vector num-reqs #f))
               (borrowed-ssm (make-vector num-reqs #f))
               (gpu-started? #f)
               (any-borrowed? #f)
               (any-dfa? #f)
               (n-host-workers 0))
          (begin
        (let scan ((r 0))
          (when (fx< r num-reqs)
            (let ((d (vector-ref descs-vec r)))
              (when (vector-ref d 7) (set! any-dfa? #t))
              (when (vector-ref d 10) (set! n-host-workers (fx+ n-host-workers 1))))
            (scan (fx+ r 1))))
        (dynamic-wind
          void
          (lambda ()
            ;; ── Pass 1: Byte-DFA masking + draft prefix pruning ──
          (let ((pass1-failed (make-fx-counter 0))
                (w1 (if any-dfa? (fanout-adaptive-worker-count num-reqs (actor-exec-cutoff 'spec-verify) max-workers) 1)))
            (actor-exec-parallel-range!
              'spec-verify num-reqs
              (lambda (_tid _sbuf lo hi)
                (let lp1 ((r lo))
                  (when (fx< r hi)
                    (%pass1-prune-desc! r (vector-ref descs-vec r) tok V max-seq-len
                                        max-w-cap eos row-masks-vec raw-eff-w req-unsat tmp-masks-vec pass1-failed)
                    (lp1 (fx+ r 1)))))
              (actor-exec-cutoff 'spec-verify) w1)
            (let ((total-rows 0)
                  (any-dense-logits? (or collect-hash? (fx> n-host-workers 0)))
                  (pack-ok? (fx= (fx-counter-ref pass1-failed) 0)))
            (let pk ((r 0))
              (when (and pack-ok? (fx< r num-reqs))
                (if (vector-ref req-unsat r)
                  (begin
                    (s32vector-set! eff-w r 0)
                    (u32vector-set! out-eff-w r 0)
                    (s32vector-set! out-toks (fx* r out-stride) -1)
                    (u32vector-set! out-cnts r 1))
                  (let ((reserved (fx- num-reqs 1 r)))
                    (if (fx> (fx+ total-rows 1 reserved) max-batch)
                      (set! pack-ok? #f)
                      (let* ((avail-w (fx- max-batch total-rows 1 reserved))
                             (ew (fxmin (s32vector-ref raw-eff-w r) avail-w)))
                        (s32vector-set! eff-w r ew)
                        (u32vector-set! out-eff-w r ew)
                        (s32vector-set! row-off r total-rows)
                        (set! total-rows (fx+ total-rows (fx+ 1 ew)))))))
                (pk (fx+ r 1))))
            (if (not pack-ok?)
              -1
              (begin
                ;; ── Pass 2: COW scratch forks + Cooperative Async GPU/CPU forward ──
                (c-kont-batch-reset bctx)
                (let ((stage-ok? #t)
                      (dec-pool? (and (fx= (c-kont-model-state-kind model) 2)
                                      (fx= (c-kont-model-ssm-decoupled model) 1))))
                  (let stg ((r 0))
                    (when (and stage-ok? (fx< r num-reqs))
                      (unless (vector-ref req-unsat r)
                        (let* ((desc       (vector-ref descs-vec r))
                               (seq        (vector-ref desc 0))
                               (cur-pos    (:- (vector-ref desc 1) :fixnum))
                               (last-tok   (:- (vector-ref desc 2) :fixnum))
                               (drafts     (:- (vector-ref desc 3) :s32vector))
                               (drafts-off (:- (vector-ref desc 4) :fixnum))
                               (rmasks     (:- (vector-ref row-masks-vec r) :vector))
                               (ew         (s32vector-ref eff-w r))
                               (sc         (and seq (emmu-seq-fork seq))))
                          (if (not sc)
                            (set! stage-ok? #f)
                            (begin
                              (vector-set! scratches r sc)
                              ;; Stage XVIII: O(1) sole-owner decoupled-SSM slot move-borrow
                              ;; eliminates extra 74.8 MiB SSM slot alloc + CPU memcpy per wave!
                              (when (and dec-pool? (fx= (emmu-seq-take-sole-ssm-slot! sc seq) 1))
                                (vector-set! borrowed-ssm r #t)
                                (set! any-borrowed? #t))
                              (let* ((m0 (vector-ref rmasks 0))
                                     (rc0 (if m0
                                            (c-kont-batch-push bctx sc cur-pos last-tok m0)
                                            (c-kont-batch-push-unmasked bctx sc cur-pos last-tok))))
                                (if (fx< rc0 0)
                                  (set! stage-ok? #f)
                                  (let dp ((i 0))
                                    (when (and stage-ok? (fx< i ew))
                                      (let* ((mi (vector-ref rmasks (fx+ i 1)))
                                             (di (s32vector-ref drafts (fx+ drafts-off i)))
                                             (rci (if mi
                                                    (c-kont-batch-push bctx sc (fx+ cur-pos 1 i) di mi)
                                                    (c-kont-batch-push-unmasked bctx sc (fx+ cur-pos 1 i) di))))
                                        (when (fx< rci 0) (set! stage-ok? #f)))
                                      (dp (fx+ i 1))))))))))
                      (stg (fx+ r 1))))
                  (let* ((is-ssm? (fx= (c-kont-model-state-kind model) 2))
                         (dec? (and is-ssm? (fx= (c-kont-model-ssm-decoupled model) 1)))
                         (any-ssm-drafts?
                          (and is-ssm?
                               (let chk ((r 0))
                                 (and (fx< r num-reqs)
                                      (or (and (not (vector-ref req-unsat r))
                                               (fx> (s32vector-ref eff-w r) 0))
                                          (chk (fx+ r 1)))))))
                         ;; ADR-0071 Step 1 (Stage XXI-1): Stride-S=4 sparse per-chain SSM
                         ;; checkpointing on decoupled pools (-78.6% ring RAM, 0-ULP replay).
                         (sparse-stride (if (and any-ssm-drafts? dec?) 4 1))
                         (ckpt-base (make-s32vector num-reqs 0))
                         (skip-tail?
                          (and any-ssm-drafts? dec?
                               (let ((tpb0 (fxmax 1 (c-kont-model-tokens-per-block model))))
                                 (let ok-lp ((r 0))
                                   (or (fx>= r num-reqs)
                                       (and (or (vector-ref req-unsat r)
                                                (let* ((sc   (vector-ref scratches r))
                                                       (cpos (:- (vector-ref (vector-ref descs-vec r) 1) :fixnum))
                                                       (ew   (s32vector-ref eff-w r))
                                                       (need (fxquotient (fx+ cpos ew tpb0) tpb0)))
                                                  (and sc (fx<= (emmu-seq-block-count sc) need))))
                                            (ok-lp (fx+ r 1))))))))
                         (total-ckpts
                          (if (and any-ssm-drafts? (fx>= sparse-stride 2))
                            (let cp ((r 0) (acc 0))
                              (if (fx>= r num-reqs)
                                acc
                                (if (vector-ref req-unsat r)
                                  (cp (fx+ r 1) acc)
                                  (let* ((clen (fx+ 1 (s32vector-ref eff-w r)))
                                         (eff  (if skip-tail? (fx- clen 1) clen))
                                         (nc   (if (fx<= eff 0)
                                                 0
                                                 (fxquotient (fx+ eff sparse-stride -1) sparse-stride))))
                                    (s32vector-set! ckpt-base r acc)
                                    (cp (fx+ r 1) (fx+ acc nc))))))
                            total-rows))
                         (exec-ok? stage-ok?))
                    (when (and exec-ok? (fx> total-rows 0))
                      (when any-ssm-drafts?
                        (if (and (fx> total-ckpts 0)
                                 (fx= (c-kont-batch-ensure-spec-ssm-ring bctx model total-ckpts) 0))
                          (set! exec-ok? #f)
                          (c-kont-batch-set-spec-ssm-capture
                            bctx
                            (if (fx> total-ckpts 0)
                              (fxior (if skip-tail? 2 1)
                                     (if (fx>= sparse-stride 2)
                                       (fxarithmetic-shift-left sparse-stride 8)
                                       0))
                              0))))
                      (when exec-ok?
                        ;; Re-verify live residency state right before Metal submit
                        ;; so mid-Pass-1 breaker trips produce 0 post-trip GPU submissions.
                        (let-values (((adm2? lvl2 madm2?) (substrate-slice-residency-state)))
                          (if (fx< (substrate-slice-spec-verify-cap 0 adm2? lvl2 madm2?) 0)
                            (begin
                              (fx-counter-add! %spec-verify-pressure-denials 1)
                              (.call (substrate-slice-default-governor) record-spec-verify-deny!)
                              (c-kont-batch-set-spec-ssm-capture bctx 0)
                              (set! exec-ok? #f))
                            (begin
                              (set! gpu-started? #t)
                              (let* ((logits-mode (if any-dense-logits? 3 1))
                                     ;; Stage XV (ADR-0066): uniform `'exec-batch` algebraic effect dispatch
                                     ;; (zero embedded `if sliced else if async else sync` branches).
                                     (ran (perform-wave-exec!
                                            model eng bctx deterministic-gemm logits-mode
                                            'spec-verify await-fn)))
                                (c-kont-batch-set-spec-ssm-capture bctx 0)
                                (unless (fx= ran total-rows)
                                  (set! exec-ok? #f))))))))
                    (if (not exec-ok?)
                      (if (and gpu-started? any-borrowed?) -2 -1)
                      (begin
                        ;; ── Pass 3: Parallel Persistent-Pool Verification & COW Commit ──
                        (let* ((sv-min (actor-exec-cutoff 'spec-verify))
                               (w3 (if (fx>= n-host-workers sv-min)
                                     (fanout-adaptive-worker-count num-reqs sv-min max-workers)
                                     1))
                               (lanes (%ensure-spec-lanes! w3))
                               (ran-p3?
                                (actor-exec-parallel-range!
                                  'spec-verify num-reqs
                                  (lambda (tid _sbuf lo hi)
                                    (let ((ls (vector-ref lanes tid)))
                                      (let lp3 ((r lo))
                                        (when (fx< r hi)
                                          (unless (vector-ref req-unsat r)
                                            (%pass3-verify-desc!
                                              eng bctx ls r (vector-ref descs-vec r)
                                              (s32vector-ref eff-w r) (s32vector-ref row-off r)
                                              (vector-ref row-masks-vec r) eos collect-hash?
                                              out-stride out-toks out-cnts out-hashes
                                              out-chosen-lps out-top-cnts out-top-ids out-top-lps))
                                          (lp3 (fx+ r 1))))))
                                  sv-min w3)))
                          (when ran-p3?
                            (fx-counter-add! *spec-verify-waves* 1)))
                        ;; Commit each request's accepted COW prefix + sparse/dense SSM snapshot.
                        (let ((commit-ok? #t)
                              (any-committed? #f)
                              (replay-items '())
                              (decoupled-ssm? dec?))
                          (let cm ((r 0))
                            (when (and commit-ok? (fx< r num-reqs))
                              (unless (vector-ref req-unsat r)
                                (let* ((desc       (vector-ref descs-vec r))
                                       (seq        (vector-ref desc 0))
                                       (cur-pos    (:- (vector-ref desc 1) :fixnum))
                                       (drafts     (:- (vector-ref desc 3) :s32vector))
                                       (drafts-off (:- (vector-ref desc 4) :fixnum))
                                       (acc        (u32vector-ref out-cnts r))
                                       (ew         (s32vector-ref eff-w r))
                                       (sc         (vector-ref scratches r))
                                       (sc-blks    (emmu-seq-block-count sc))
                                       (keep-blks  (fxmin sc-blks (fxquotient (fx+ cur-pos acc tpb -1) tpb)))
                                       (partial-blks? (fx< keep-blks sc-blks))
                                       (need-ssm-rewind?
                                        (and any-ssm-drafts? (fx> ew 0) (fx>= acc 1)
                                             (or (fx< acc (fx+ 1 ew))
                                                 (and decoupled-ssm? partial-blks?))))
                                       (k          (fx- acc 1))
                                       (win-blk    (fxquotient (fx+ cur-pos k) tpb))
                                       (win-row    (fx+ (s32vector-ref row-off r) k))
                                       (pending-replay #f)
                                       (do-rewind!
                                        (lambda ()
                                          (if (fx>= sparse-stride 2)
                                            (let* ((q      (fxquotient k sparse-stride))
                                                   (anchor (fx* q sparse-stride))
                                                   (rslot  (fx+ (s32vector-ref ckpt-base r) q))
                                                   (ablk   (fxquotient (fx+ cur-pos anchor) tpb))
                                                   (arow   (fx+ (s32vector-ref row-off r) anchor))
                                                   (rc     (c-kont-hybrid-ssm-commit-ring-slot
                                                             model sc ablk bctx rslot 0 arow)))
                                              (when (and (fx> rc 0) (fx> k anchor))
                                                (set! pending-replay
                                                      (vector seq
                                                              (fx+ cur-pos anchor 1)
                                                              drafts
                                                              (fx+ drafts-off anchor)
                                                              (fx- k anchor))))
                                              (fx> rc 0))
                                            (fx> (c-kont-hybrid-ssm-commit-spec-row
                                                   model sc win-blk bctx win-row) 0)))))
                                  (if (and decoupled-ssm? partial-blks? need-ssm-rewind?)
                                    ;; Cross-block decoupled-SSM partial fork clears `ssm_slot_id` to -1.
                                    ;; Stage XVIII: rewind in-place onto sole-owner `sc` (when partial acc),
                                    ;; fork KV prefix `committed`, move `sc`'s slot straight into `committed`
                                    ;; in O(1) (0 extra slots even for borrowed or full-acc partial forks!).
                                    (let ((rewind-ok?
                                           (or (fx= acc (fx+ 1 ew)) (do-rewind!)))
                                          (committed (emmu-seq-fork-prefix sc keep-blks)))
                                      (if (not (and rewind-ok? committed))
                                        (begin
                                          (when committed (emmu-seq-release-all! committed))
                                          (set! commit-ok? #f))
                                        (begin
                                          (emmu-seq-restore-ssm-slot! committed sc)
                                          (emmu-seq-release-all! sc)
                                          (vector-set! scratches r #f)
                                          (vector-set! borrowed-ssm r #f)
                                          (if (not (fx= (emmu-seq-adopt! seq committed) 0))
                                            (begin
                                              (set! any-committed? #t)
                                              (when pending-replay
                                                (set! replay-items (cons pending-replay replay-items))))
                                            (begin
                                              (emmu-seq-release-all! committed)
                                              (set! commit-ok? #f))))))
                                    (begin
                                      (when (and need-ssm-rewind? (not (do-rewind!)))
                                        (set! commit-ok? #f))
                                      (when commit-ok?
                                        (if (%adopt-committed-fork! seq sc keep-blks)
                                          (begin
                                            (set! any-committed? #t)
                                            (emmu-seq-release-all! sc)
                                            (vector-set! scratches r #f)
                                            (vector-set! borrowed-ssm r #f)
                                            (when pending-replay
                                              (set! replay-items (cons pending-replay replay-items))))
                                          (set! commit-ok? #f)))))))
                              (cm (fx+ r 1))))
                          ;; BUG B fix (ADR-0071 Step 1): advise dirty ring idle immediately post-commit.
                          (when any-ssm-drafts?
                            (c-kont-batch-advise-spec-ssm-ring-idle bctx model 0))
                          ;; Coalesced 0-ULP bounded replay (`r < S`) for off-stride mismatches.
                          (when (and commit-ok? (pair? replay-items))
                            (c-kont-batch-set-spec-ssm-capture bctx 0)
                            (let rbatch ((rem (reverse replay-items)))
                              (when (and commit-ok? (pair? rem))
                                (c-kont-batch-reset bctx)
                                (let fill ((xs rem) (pushed 0))
                                  (if (null? xs)
                                    (when (fx> pushed 0)
                                      (let ((ran (perform-wave-exec!
                                                   model eng bctx deterministic-gemm 0
                                                   'spec-verify await-fn)))
                                        (unless (fx= ran pushed) (set! commit-ok? #f))))
                                    (let* ((it   (car xs))
                                           (rseq (vector-ref it 0))
                                           (spos (:- (vector-ref it 1) :fixnum))
                                           (dvec (:- (vector-ref it 2) :s32vector))
                                           (doff (:- (vector-ref it 3) :fixnum))
                                           (cnt  (:- (vector-ref it 4) :fixnum)))
                                      (cond
                                       ((fx> cnt max-batch)
                                        (set! commit-ok? #f))
                                       ((and (fx> pushed 0) (fx> (fx+ pushed cnt) max-batch))
                                        (let ((ran (perform-wave-exec!
                                                     model eng bctx deterministic-gemm 0
                                                     'spec-verify await-fn)))
                                          (if (fx= ran pushed)
                                            (rbatch xs)
                                            (set! commit-ok? #f))))
                                       (else
                                        (let rp ((j 0))
                                          (when (and commit-ok? (fx< j cnt))
                                            (when (fx< (c-kont-batch-push-unmasked
                                                         bctx rseq (fx+ spos j)
                                                         (s32vector-ref dvec (fx+ doff j))) 0)
                                              (set! commit-ok? #f))
                                            (rp (fx+ j 1))))
                                        (when commit-ok?
                                          (fill (cdr xs) (fx+ pushed cnt)))))))))))
                          ;; BUG C fix (ADR-0071 Step 1): never return retryable -1 after partial commit!
                          (if commit-ok?
                            num-reqs
                            (if (or any-borrowed? any-committed?) -2 -1))))))))))))
          (lambda ()
            (c-kont-batch-set-spec-ssm-capture bctx 0)
            ;; BUG B fix: unconditional ring idle advise on error/unwind paths too.
            (when (and gpu-started? (fx= (c-kont-model-state-kind model) 2))
              (c-kont-batch-advise-spec-ssm-ring-idle bctx model 0))
            (let cl ((r 0))
              (when (fx< r num-reqs)
                (let ((sc (vector-ref scratches r)))
                  (when sc
                    (when (vector-ref borrowed-ssm r)
                      (let ((seq (vector-ref (vector-ref descs-vec r) 0)))
                        (when seq (emmu-seq-restore-ssm-slot! seq sc)))
                      (vector-set! borrowed-ssm r #f))
                    (emmu-seq-release-all! sc)
                    (vector-set! scratches r #f)))
                (for-each emmu-bitset-destroy! (vector-ref tmp-masks-vec r))
                (vector-set! tmp-masks-vec r '())
                (cl (fx+ r 1))))))))))))
      :fixnum))

;; Live serving adapter over `server-state` & `gen-req` vectors.
(def (actor-exec-coalesced-spec-wave! (st : server-state)
                                    (reqs-vec : :vector)
                                    (eos : :fixnum)
                                    (deterministic-gemm : :fixnum)
                                    (collect-hash? : :boolean)
                                    (out-stride : :fixnum)
                                    (out-toks : :s32vector)
                                    (out-cnts : :u32vector)
                                    (out-eff-w : :u32vector)
                                    (out-hashes : :u64vector)
                                    (out-chosen-lps : :f64vector)
                                    (out-top-cnts : :s32vector)
                                    (out-top-ids : :s32vector)
                                    (out-top-lps : :f64vector)
                                    (max-workers : :fixnum := 4))
  => :fixnum
  (using (s st :- server-state)
    (let* ((n (vector-length reqs-vec))
           (descs (make-vector n #f)))
      (let lp ((i 0))
        (when (fx< i n)
          (let* ((it (vector-ref reqs-vec i))
                 (rq (:- (vector-ref it 0) gen-req)))
            (using (r rq :- gen-req)
              (vector-set! descs i
                (vector r.seq
                        (:- (vector-ref it 1) :fixnum)
                        r.last-tok
                        (:- (vector-ref it 3) :s32vector)
                        (:- (vector-ref it 4) :fixnum)
                        (:- (vector-ref it 2) :fixnum)
                        r.bitset
                        r.dfa
                        (if r.dfa r.dfa-state -1)
                        r.gen-ids
                        (req-needs-host-sampler? r)
                        r.sampling
                        r.decode-step))))
          (lp (fx+ i 1))))
      (actor-exec-spec-wave-core!
        s.engine s.model s.bctx s.tok
        (fxmax (fxmax s.max-batch s.prefill-chunk)
               (fxmin (server-gpu-batch-cap)
                      (spec-policy-desc-max-verify-rows (active-spec-policy))))
        s.max-seq-len
        (lambda (tkt bc) (await-engine-ticket-coop! s tkt bc))
        descs eos deterministic-gemm collect-hash? out-stride
        out-toks out-cnts out-eff-w out-hashes
        out-chosen-lps out-top-cnts out-top-ids out-top-lps
        max-workers))))

;; Standalone persistent-pool Actor-Fanout speculative Pass-3 verifier over
;; pre-computed `f32vector` logit rows (AOT M2 Pro benchmarks & PBT parity).
;; Each entry in `spec-jobs` is:
;; `#(row-logits-vec row-masks-vec drafts-s32 draft-len rev-hist need-hist?
;;    temp top-p min-p top-k rep-p pres-p freq-p seed base-step top-n eos)`.
(def (fanout-verify-spec-logits-f32! (vocab-size : :fixnum)
                                  (spec-jobs : :vector)
                                  (out-stride : :fixnum)
                                  (out-toks : :s32vector)
                                  (out-cnts : :u32vector)
                                  (out-chosen-lps : :f64vector)
                                  (min-parallel : :fixnum)
                                  (max-workers : :fixnum))
  => :fixnum
  (let* ((n (vector-length spec-jobs))
         (w (fanout-adaptive-worker-count n min-parallel max-workers))
         (lanes (%ensure-spec-lanes! w))
         (verify-one!
          (lambda (ls r-idx)
            (let* ((job (:- (vector-ref spec-jobs r-idx) :vector))
                   (r-logits (:- (vector-ref job 0) :vector))
                   (r-masks  (:- (vector-ref job 1) :vector))
                   (drafts   (:- (vector-ref job 2) :s32vector))
                   (ew       (:- (vector-ref job 3) :fixnum))
                   (rev-hist (vector-ref job 4))
                   (need-h?  (vector-ref job 5))
                   (temp     (vector-ref job 6))
                   (top-p    (vector-ref job 7))
                   (min-p    (vector-ref job 8))
                   (top-k    (:- (vector-ref job 9) :fixnum))
                   (rep-p    (vector-ref job 10))
                   (pres-p   (vector-ref job 11))
                   (freq-p   (vector-ref job 12))
                   (seed     (vector-ref job 13))
                   (base-st  (:- (vector-ref job 14) :fixnum))
                   (top-n    (:- (vector-ref job 15) :fixnum))
                   (eos      (:- (vector-ref job 16) :fixnum))
                   (step-hist (:- (vector-ref ls 0) :s32vector))
                   (fp64-buf  (:- (vector-ref ls 1) :f64vector))
                   (meta-buf  (:- (vector-ref ls 2) :f64vector))
                   (tids-buf  (:- (vector-ref ls 3) :s32vector))
                   (tlps-buf  (:- (vector-ref ls 4) :f64vector))
                   (base (fx* r-idx out-stride)))
              (f64vector-set! fp64-buf 0 temp)
              (f64vector-set! fp64-buf 1 top-p)
              (f64vector-set! fp64-buf 2 min-p)
              (f64vector-set! fp64-buf 3 rep-p)
              (f64vector-set! fp64-buf 4 pres-p)
              (f64vector-set! fp64-buf 5 freq-p)
              (let ((acc
                     (let lp ((i 0))
                       (let* ((slot (fx+ base i))
                              (hlen (if need-h?
                                      (%fill-newest-first-hist!
                                        step-hist out-toks base i rev-hist)
                                      0))
                              (y-i (sample-logits-ex-f32
                                     (vector-ref r-logits i) vocab-size
                                     (vector-ref r-masks i) step-hist hlen
                                     fp64-buf top-k seed (fx+ base-st i) top-n
                                     *spec-empty-bids* *spec-empty-bvals* 0
                                     meta-buf tids-buf tlps-buf)))
                         (s32vector-set! out-toks slot y-i)
                         (f64vector-set! out-chosen-lps slot (f64vector-ref meta-buf 0))
                         (let ((next-acc (fx+ i 1)))
                           (if (or (fx< y-i 0)
                                   (and (fx>= eos 0) (fx= y-i eos))
                                   (fx= i ew)
                                   (not (fx= y-i (s32vector-ref drafts i))))
                             next-acc
                             (lp (fx+ i 1))))))))
                (u32vector-set! out-cnts r-idx acc))))))
    (let ((ran-p?
           (actor-exec-parallel-range!
             'spec-verify n
             (lambda (tid _sbuf lo hi)
               (let ((ls (vector-ref lanes tid)))
                 (let lp ((r lo))
                   (when (fx< r hi)
                     (verify-one! ls r)
                     (lp (fx+ r 1))))))
             1 w)))
      (when ran-p?
        (fx-counter-add! *spec-verify-waves* 1)))
    w))
