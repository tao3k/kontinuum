;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Online Continuation-Aware Cut-Policy & Execution-Plan Runtime Glue
;;; (`runtime/residency/features/online-cut-policy/policy.ss`, bridging `kernel/tile-schedule/online-solver.ss`
;;; — Lean 4 Theorems 17-19 — directly into PR #1's fan-out serving scheduler).
;;;
;;; Typed AOT policy module: ZERO `Any` types and ZERO Metal coupling.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/wave-horizon-governor
        :tao3k/kontinuum/runtime/substrate-bridge/dispatch-residency-governor
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/decode/features/plan-repair-verifier/repair
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/kernel/tile-schedule/online-solver)

(export init-online-cut-solver!
        solve-clause-cut-policy!
        replay-checkpoint-prefix!
        online-exec-plan->hash
        online-solver-health-plan
        online-solver-metrics)

;; Lock-free SRFI-230 atomic snapshot box for last solved plan (zero mutexes).
(def %last-exec-plan-box (make-atomic-box #f))
(def %solver-solves (make-atomic-fxbox 0))
(def %solver-keep-cnt (make-atomic-fxbox 0))
(def %solver-replay-cnt (make-atomic-fxbox 0))
(def %solver-wait-cnt (make-atomic-fxbox 0))
(def %solver-replay-rebuilds (make-atomic-fxbox 0))
(def %solver-replay-denials (make-atomic-fxbox 0))
(def %solver-saved-us (make-atomic-fxbox 0))

(def *online-cut-policy-mode* (make-parameter "auto"))

(def (%active-cut-mode)
  => :string
  (let ((raw (*online-cut-policy-mode*)))
    (cond
     ((not (string? raw)) "auto")
     ((string=? raw "always-keep") "always-keep")
     ((string=? raw "always-replay") "always-replay")
     (else "auto"))))

(def (online-exec-plan->hash (plan : online-exec-plan))
  (using (p plan :- online-exec-plan)
    (hash ("backend" p.backend-name)
          ("feasible" p.feasible?)
          ("cut_policy" (symbol->string p.cut-policy))
          ("dispatch_width" (symbol->string p.dispatch-width))
          ("pack_group_width" p.pack-group-width)
          ("prefill_chunk" p.prefill-chunk)
          ("det_gemm" p.det-gemm)
          ("solved_cost_us" p.solved-cost-us)
          ("baseline_replay_us" p.baseline-replay-us)
          ("estimated_saved_us" p.estimated-saved-us)
          ("peak_pages" p.peak-pages)
          ("wait_for_orphan" p.wait-for-orphan?))))

(def (init-online-cut-solver! (st : server-state))
  => online-exec-plan
  (using (s st :- server-state)
    (let* ((backend (c-kont-engine-backend-name s.engine))
           (plan (synthesize-device-exec-plan
                   backend s.arena-blocks s.max-batch s.prefill-chunk s.tokens-per-block)))
      (atomic-box-set! %last-exec-plan-box plan (memory-order release))
      plan)))

(def (%req-cut-mode (req : gen-req))
  => :string
  (using (r req :- gen-req)
    (let ((cm (and r.contract (plan-contract-cut-policy-mode r.contract))))
      (cond
       ((not (string? cm)) (%active-cut-mode))
       ((string=? cm "always-keep") "always-keep")
       ((string=? cm "always-replay") "always-replay")
       ((string=? cm "auto") "auto")
       (else (%active-cut-mode))))))

(def (solve-clause-cut-policy! (st : server-state)
                               (req : gen-req)
                               (active-count : :fixnum))
  => online-exec-plan
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let* ((backend (c-kont-engine-backend-name s.engine))
           (live-blks (emmu-arena-live-blocks s.arena))
           (inflight (c-kont-engine-inflight-slots s.engine))
           (clause-toks (fxmax 16 (fx+ r.plen r.decode-step)))
           (pf-us (if (and (> r.prefill-ms 0.0) (fx> r.plen 0))
                    (inexact->exact (max 1 (round (/ (* r.prefill-ms 1000.0) r.plen))))
                    0))
           (dec-us (if (and (> r.decode-ms 0.0) (fx> r.decode-step 0))
                     (inexact->exact (max 1 (round (/ (* r.decode-ms 1000.0) r.decode-step))))
                     0))
           (eff-chunk
            (let-values (((admitted? plvl vsync-us) (residency-wave-guard-live-horizon-state)))
              (wave-horizon-prefill-chunk-cap s.prefill-chunk admitted? plvl vsync-us)))
           (plan (solve-online-cut-plan
                   (%req-cut-mode req)
                   (if r.contract #t #f)
                   backend
                   s.arena-blocks
                   live-blks
                   clause-toks
                   s.tokens-per-block
                   (fxmax 1 active-count)
                   inflight
                   pf-us
                   dec-us
                   eff-chunk)))
      (using (p plan :- online-exec-plan)
        (atomic-fxbox-fetch-add! %solver-solves 1 (memory-order relaxed))
        (if (eq? p.cut-policy 'keep)
          (atomic-fxbox-fetch-add! %solver-keep-cnt 1 (memory-order relaxed))
          (atomic-fxbox-fetch-add! %solver-replay-cnt 1 (memory-order relaxed)))
        (when p.wait-for-orphan?
          (atomic-fxbox-fetch-add! %solver-wait-cnt 1 (memory-order relaxed)))
        (when (and (fixnum? p.estimated-saved-us) (fx> p.estimated-saved-us 0))
          (atomic-fxbox-fetch-add! %solver-saved-us p.estimated-saved-us (memory-order relaxed))))
      (atomic-box-set! %last-exec-plan-box plan (memory-order release))
      plan)))

;;; Exact 0-ULP KV prefix replay when `solve-online-cut-plan` selected `'replay`
;;; (releasing `ckpt-seq` to conserve arena slabs). Rebuilds KV blocks `[0 .. ckpt-pos - 1]`
;;; into a fresh `kont_seq_t` so the next masked decode step evaluates `ckpt-last-tok`
;;; at `ckpt-pos` with bit-identical KV state.
(def (replay-checkpoint-prefix! (st : server-state) (req : gen-req))
  => :boolean
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let-values (((admitted? plvl vsync-us) (residency-wave-guard-live-horizon-state)))
      ;; Fail closed before allocating replay KV slabs or submitting GPU
      ;; recompute waves when ResidencyWaveGuard or MemoryGovernor denies GPU!
      (if (not (dispatch-residency-replay-admissible?
                 admitted? plvl (memory-governor-admit-allowed?)))
        (begin
          (atomic-fxbox-fetch-add! %solver-replay-denials 1 (memory-order relaxed))
          (.call (default-dispatch-residency-governor) record-replay-deny!)
          (set! r.seq #f)
          #f)
        (let* ((kept (reverse r.ckpt-gen-ids))
               (kept-len (length kept))
               (tpb (fxmax 1 s.tokens-per-block))
               (need-blks (fx+ (fxquotient (fx+ r.plen kept-len (fx- tpb 1)) tpb) 2)))
          (let* ((total-len (fx+ r.plen kept-len)))
            ;; Fail closed before allocating replay sequence if prefix exceeds `max-seq-len`.
            (if (fx> total-len s.max-seq-len)
              (begin
                (set! r.seq #f)
                #f)
              (begin
                ;; Phase M1 unified memory hierarchy: offload cold HBM caches to Host DRAM
                ;; at this GPU-quiescent rollback boundary before allocating replay slabs.
                (offload-cold-kv-for-headroom! s need-blks)
                (let ((new-seq (emmu-seq-create s.arena s.max-seq-len)))
                  (if (not new-seq)
                    (begin
                      (set! r.seq #f)
                      #f)
                    (let ((replay-end (if (fx= r.ckpt-step 0)
                                        0
                                        (fxmax 0 (fx- total-len 1)))))
                      (atomic-fxbox-fetch-add! %solver-replay-rebuilds 1 (memory-order relaxed))
                      (if (fx<= replay-end 0)
                        (begin
                          (set! r.seq new-seq)
                          (set! r.recompute-toks (fx+ r.recompute-toks (fxmax 0 (fx- r.plen 1))))
                          #t)
                        (let ((full (make-vector total-len 0)))
                          (let copy-p ((i 0 :- :fixnum))
                            (when (fx< i r.plen)
                              (vector-set! full i (vector-ref r.pvec i))
                              (copy-p (fx+ i 1))))
                          (let copy-k ((i r.plen :- :fixnum) (xs kept :- :list))
                            (when (pair? xs)
                              (vector-set! full i (car xs))
                              (copy-k (fx+ i 1) (cdr xs))))
                          (let ((chunk (fxmax 1 (wave-horizon-prefill-chunk-cap
                                                  s.prefill-chunk admitted? plvl vsync-us))))
                            (let step-lp ((pos 0 :- :fixnum))
                              => :boolean
                              (if (fx>= pos replay-end)
                                (begin
                                  (set! r.seq new-seq)
                                  (set! r.recompute-toks (fx+ r.recompute-toks replay-end))
                                  #t)
                                ;; Re-verify GPU admission at each replay chunk boundary!
                                (let-values (((adm2 pl2 _vs2) (residency-wave-guard-live-horizon-state)))
                                  (if (not (dispatch-residency-replay-admissible?
                                             adm2 pl2 (memory-governor-admit-allowed?)))
                                    (begin
                                      (atomic-fxbox-fetch-add! %solver-replay-denials 1 (memory-order relaxed))
                                      (.call (default-dispatch-residency-governor) record-replay-deny!)
                                      (emmu-seq-release-all! new-seq)
                                      (set! r.seq #f)
                                      #f)
                                    (let ((take (fxmin chunk (fx- replay-end pos))))
                                      (c-kont-batch-reset s.bctx-pf)
                                      (let push-lp ((j 0 :- :fixnum))
                                        (when (fx< j take)
                                          (c-kont-batch-push-unmasked
                                            s.bctx-pf new-seq (fx+ pos j) (vector-ref full (fx+ pos j)))
                                          (push-lp (fx+ j 1))))
                                      ;; Strict 0-ULP batch-invariant GEMM (`det_gemm = 1`, `compute_logits = 0`).
                                      (let ((ticket (c-kont-engine-batch-submit-async s.engine s.bctx-pf s.deterministic-gemm 0)))
                                        (if (not ticket)
                                          (begin
                                            (emmu-seq-release-all! new-seq)
                                            (set! r.seq #f)
                                            #f)
                                          (let ((ran (await-engine-ticket-coop! s ticket s.bctx-pf)))
                                            (if (fx= ran take)
                                              (step-lp (fx+ pos take))
                                              (begin
                                                (emmu-seq-release-all! new-seq)
                                                (set! r.seq #f)
                                                #f))))))))))))))))))))))))

(def (online-solver-health-plan)
  (let ((p (atomic-box-ref %last-exec-plan-box (memory-order acquire))))
    (if p (online-exec-plan->hash p) #f)))

(def (online-solver-metrics)
  (let ((p (atomic-box-ref %last-exec-plan-box (memory-order acquire))))
    (hash ("mode" (%active-cut-mode))
          ("solves" (atomic-fxbox-ref %solver-solves (memory-order acquire)))
          ("keep_decisions" (atomic-fxbox-ref %solver-keep-cnt (memory-order acquire)))
          ("replay_decisions" (atomic-fxbox-ref %solver-replay-cnt (memory-order acquire)))
          ("wait_orphan_decisions" (atomic-fxbox-ref %solver-wait-cnt (memory-order acquire)))
          ("replay_rebuilds" (atomic-fxbox-ref %solver-replay-rebuilds (memory-order acquire)))
          ("replay_pressure_denials" (atomic-fxbox-ref %solver-replay-denials (memory-order acquire)))
          ("estimated_saved_us_total" (atomic-fxbox-ref %solver-saved-us (memory-order acquire)))
          ("active_plan" (if p (online-exec-plan->hash p) #f)))))
