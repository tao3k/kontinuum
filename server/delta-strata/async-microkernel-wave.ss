;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Two-Phase Resumable Async Epistemic Microkernel Wave Manager &
;;; Live ADR-0113 ARM64 I8MM Q6_K Sparse LM-Head / CEGAR Bridge
;;; (`server/delta-strata/async-microkernel-wave.ss`, ADR-0125 / REQ-SUSP-1..5).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;; Closes post-rebase audit findings (`863948b6`):
;;;   - F9: Upgrades single-shot `ADR-0124` grand-loop into a linear two-phase
;;;         resumable async cognitive wave:
;;;           * Phase A (`start-resumable-microkernel-wave!`): Stage 0 (64-bit
;;;             auth + 8D co-governance) -> Stage 1 (cartridge mount on private
;;;             staged `S_0`) -> Stage 2 (lookahead predict/dispatch) -> mid-wave
;;;             SRFI-226 suspension (`'emmu/trap-syscall-suspend`, `WATCH-ONLY`
;;;             pin detach when `wait_ms > 10 ms`) with caller `S_0` untouched!
;;;           * Phase B (`resume-microkernel-wave!`): cross-thread True-SMP
;;;             migration & resume via `trap-resume-with-capsule!` (`KLTC` v1
;;;             graft) -> Stage 4 (active-subspace narrow + wavefront fork +
;;;             conjunctive relational oracles) -> lookahead reconcile -> atomic
;;;             `S_0` publish strictly iff ok AND `commit?: #t` (`0-ULP` rollback!).
;;;           * Live `run-adr0113-sparse-q6k-cegar-step!` directly invokes C11
;;;             `c-kont-e2e-head-open` / `c-kont-e2e-proj-sparse` /
;;;             `c-kont-e2e-merge-cegar` / `c-kont-e2e-head-close`.
;;;   - F10: Consumes `plan-8d-endogenous-microkernel` & `probe-all-upstream-emmu-caps`.
;;;   - Normalized canonical 3-value IoC HTTP router `dispatch-async-microkernel-route`.

(import (only-in :tao3k/kontinuum/csrc/ffi-unified-e2e-wave
                 c-kont-e2e-head-open
                 c-kont-e2e-head-close
                 c-kont-e2e-proj-sparse
                 c-kont-e2e-merge-cegar)
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-q8-codec
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-bridge
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
        :tao3k/kontinuum/runtime/residency/microkernel-8d-async-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/oopp-effect-handlers
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/subspace-wavefront
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel)

(export (struct-out async-wave-slot)
        (struct-out async-microkernel-wave-table)
        new-async-microkernel-wave-table
        start-resumable-microkernel-wave!
        resume-microkernel-wave!
        abort-resumable-microkernel-wave!
        reap-expired-microkernel-waves!
        async-wave-table-telemetry
        run-adr0113-sparse-q6k-cegar-step!
        dispatch-async-microkernel-route)

;;; =========================================================================
;;; 1. Live ADR-0113 ARM64 I8MM Q6_K Sparse LM-Head & CEGAR Merge Adapter
;;; =========================================================================

;; Executes REAL C11 ARM64 I8MM fused `RMSNorm -> Q8_0` + sparse `Q6_K` `LM-Head`
;; projection on `ADR-0121` active-subspace candidate `u32vector` with guaranteed
;; resource cleanup (`c-kont-e2e-head-close`) and optional CEGAR merge verification.
(def (run-adr0113-sparse-q6k-cegar-step!
       (vocab-size : :fixnum)
       (hidden-dim : :fixnum)
       (y-logical-f32 : :f32vector)
       (req-domains-u32 : :u32vector)
       (cand-ids-u32 : :u32vector)
       (n-reqs : :fixnum)
       (seq-len : :fixnum)
       (tenant-u32 : :integer)
       k-top: (k-top 1)
       margin-tau-milli: (marg-tau +default-cegar-margin-tau-milli+)
       softcap: (softcap 0.0)
       audit-exact?: (audit-exact? #f)
       verify-ids-u32: (ver-ids #f)
       verify-scores-f32: (ver-s #f))
  (let ((cc (u32vector-length cand-ids-u32))
        (need-f32 (fx* n-reqs (fx* seq-len hidden-dim))))
    (cond
     ((or (not (integer? tenant-u32)) (not (exact? tenant-u32))
          (<= tenant-u32 0) (> tenant-u32 #xFFFFFFFF))
      (values #f 403 "forbidden-tenant-u32-out-of-range"))
     ((or (fx<= vocab-size 0) (fx> vocab-size 262144)
          (fx< hidden-dim 256) (not (fx= (fxand hidden-dim 255) 0))
          (fx<= n-reqs 0) (fx> n-reqs 256) (fx<= seq-len 0)
          (fx<= cc 0) (fx> cc 4096) (fx> cc vocab-size)
          (fx<= k-top 0) (fx> k-top cc)
          (not (fx= (u32vector-length req-domains-u32) n-reqs))
          (fx< (f32vector-length y-logical-f32) need-f32))
      (values #f 400 "invalid-adr0113-sparse-head-params"))
     (else
      (let ((h (c-kont-e2e-head-open vocab-size hidden-dim n-reqs cc)))
        (if (or (not (integer? h)) (<= h 0))
          (values #f 503 "adr0113-head-open-failed")
          (let ((t1-ids (make-u32vector n-reqs 0))
                (t1-s   (make-f32vector n-reqs 0.0))
                (t2-s   (make-f32vector n-reqs 0.0))
                (dmask  (make-u32vector 8 0))
                (f64-3  (make-f64vector 3 0.0))
                (u32-4  (make-u32vector 4 0))
                (cfg    (u32vector n-reqs seq-len tenant-u32
                                   cc k-top marg-tau (if audit-exact? 1 0))))
            (with-catch
              (lambda (e)
                (c-kont-e2e-head-close h)
                (values #f 500 (error-message e)))
              (lambda ()
                (let ((rc (c-kont-e2e-proj-sparse
                            h y-logical-f32 req-domains-u32 cand-ids-u32
                            cfg softcap t1-ids t1-s t2-s dmask f64-3 u32-4)))
                  (c-kont-e2e-head-close h)
                  (if (not (= rc 0))
                    (values #f 422 (hash ("error" "adr0113-proj-sparse-failed") ("rc" rc)))
                    (let ((merged-info
                            (if (and (u32vector? ver-ids) (f32vector? ver-s)
                                     (fx= (u32vector-length ver-ids) n-reqs)
                                     (fx= (f32vector-length ver-s) n-reqs))
                              (let ((o-ids (make-u32vector n-reqs 0))
                                    (o-s   (make-f32vector n-reqs 0.0))
                                    (u1    (make-u32vector 1 0)))
                                (let ((mrc (c-kont-e2e-merge-cegar
                                             t1-ids t1-s ver-ids ver-s dmask n-reqs o-ids o-s u1)))
                                  (hash ("merge_rc" mrc)
                                        ("out_ids_u32" o-ids)
                                        ("out_scores_f32" o-s)
                                        ("replaced_dirty" (u32vector-ref u1 0)))))
                              #f)))
                      (values #t 200
                              (hash ("top1_ids_u32" t1-ids)
                                    ("top1_scores_f32" t1-s)
                                    ("top2_scores_f32" t2-s)
                                    ("dirty_mask_u32" dmask)
                                    ("lmhead_ms" (f64vector-ref f64-3 0))
                                    ("bw_cut_x" (f64vector-ref f64-3 1))
                                    ("saved_dram_mib" (f64vector-ref f64-3 2))
                                    ("dirty_count" (u32vector-ref u32-4 0))
                                    ("clean_count" (u32vector-ref u32-4 1))
                                    ("nan_count" (u32vector-ref u32-4 2))
                                    ("isa_mode" (u32vector-ref u32-4 3))
                                    ("audit_exact" (if audit-exact? #t #f))
                                    ("cegar_merge" merged-info)))))))))))))))

;;; =========================================================================
;;; 2. Two-Phase Resumable Async Wave Table (`REQ-SUSP-1 & REQ-SUSP-2`)
;;; =========================================================================

(defstruct async-wave-slot
  (wave-id trap-id domain-tag policy-seal state pin-mode deadline-tick
   s-target-f32 staged-s-f32 h-out-target-f32 staged-h-f32
   target-layer graft-adapter gov-plan fk-box dp-box
   s1-res s2-pred s2-disp suspend-mode resume-frame)
  final: #t)

(defstruct async-microkernel-wave-table
  (mu env next-wave-id slots-ht
   issued suspended committed aborted expired active-pins
   auth-reject-403 replay-409 tamper-422 wf-forked wf-disposed
   explicit-issued explicit-settled)
  final: #t)

(def (%with-wt-lock (wt : async-microkernel-wave-table) thunk)
  (let ((mu wt.mu))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda () (let ((r (thunk))) (mutex-unlock! mu) r)))))

(def (new-async-microkernel-wave-table (env : epistemic-microkernel-env))
  (make-async-microkernel-wave-table
    (make-mutex 'async-microkernel-waves) env 1 (make-hash-table-eq)
    0 0 0 0 0 0 0 0 0 0 0 0 0))

(def (%release-explicit-frame-locked! (wt : async-microkernel-wave-table)
                                      (sl : async-wave-slot))
  (when (eq? sl.suspend-mode 'explicit-frame)
    (let ((fbox sl.resume-frame))
      (when (box? fbox)
        (set-box! fbox #f)
        (set! sl.resume-frame #f)
        (set! wt.explicit-settled (fx+ wt.explicit-settled 1))))))

(def (%count-leaked-explicit-frames-locked (wt : async-microkernel-wave-table))
  (let ((leaked 0))
    (hash-for-each
      (lambda (_wid sl)
        (when (and (eq? (async-wave-slot-suspend-mode sl) 'explicit-frame)
                   (not (eq? (async-wave-slot-state sl) 'suspended))
                   (not (eq? (async-wave-slot-state sl) 'resuming))
                   (async-wave-slot-resume-frame sl))
          (set! leaked (fx+ leaked 1))))
      wt.slots-ht)
    leaked))

(def (%run-async-stage-four vocab-size scope-ids deny-ids named-oracles
                            wf-dispatch fk-box dp-box syntax-ids eff-w
                            score-fn staged-h gov-plan resume-val)
  (let* ((s4-branch-fn
           (lambda (b-in)
             (let ((b-out (hash-copy b-in)))
               (hash-put! b-out "resumed_from_trap" #t)
               (hash-put! b-out "trap_resume_val" (and (hash-table? resume-val) #t))
               (hash-put! b-out "graded_k" (hash-get gov-plan "effective_graded_k"))
               (hash-put! b-out "precision_mode" (hash-get gov-plan "precision_mode"))
               b-out)))
         (s4-hdls
           (list (make-subspace-narrow-effect-handler
                   vocab-size scope-ids: scope-ids deny-ids: deny-ids)
                 (if (eq? wf-dispatch 'tail-direct)
                   (make-tail-wavefront-fork-handler
                     named-oracles branch-fn: s4-branch-fn)
                   (make-multishot-wavefront-fork-handler
                     named-oracles
                     forked-count-box: fk-box
                     disposed-count-box: dp-box)))))
    (with-oopp-effect-policy
      s4-hdls
      (lambda ()
        (let ((rn (perform! +emmu-effect-subspace-narrow+ (list syntax-ids))))
          (if (not (and (hash-table? rn) (hash-get rn "ok")))
            (hash ("ok" #f) ("status" (or (hash-get rn "status") 422))
                  ("stage" "subspace-narrow") ("detail" rn))
            (let* ((capped (%u32-or-list->first-n (hash-get rn "cand_ids") eff-w))
                   (scored (map (lambda (tid) (cons tid (score-fn tid staged-h))) capped)))
              (if (eq? wf-dispatch 'tail-direct)
                (perform! +emmu-effect-wavefront-fork+ scored)
                (s4-branch-fn (perform! +emmu-effect-wavefront-fork+ scored))))))))))

(def (%resume-explicit-frame-capsule! (env : epistemic-microkernel-env)
                                      (sl : async-wave-slot)
                                      (capsule-u8 : :u8vector)
                                      (h-base-f32 : :f32vector)
                                      req-domain
                                      (req-policy : :string)
                                      alpha
                                      max-norm)
  (let ((exp-dom  (async-wave-slot-domain-tag sl))
        (exp-pol  (async-wave-slot-policy-seal sl))
        (src-mod  (epistemic-microkernel-env-src-model env))
        (dst-mod  (epistemic-microkernel-env-dst-model env))
        (adp      (async-wave-slot-graft-adapter sl))
        (staged-h (async-wave-slot-staged-h-f32 sl)))
    (let-values (((uok ucode cap-or-err)
                  (unpack-latent-capsule-u8 capsule-u8 exp-dom src-mod dst-mod exp-pol)))
      (if (not uok)
        (let ((e (if (hash-table? cap-or-err) (hash-copy cap-or-err) (hash ("error" cap-or-err)))))
          (hash-put! e "trap_id" #f)
          (hash-put! e "resumed" #f)
          (list #f ucode e))
        (let-values (((pok pcode prep)
                      (project-and-graft-latent-batch!
                        adp cap-or-err h-base-f32 staged-h req-domain req-policy
                        alpha: alpha max-norm: max-norm)))
          (if (not pok)
            (let ((e (if (hash-table? prep) (hash-copy prep) (hash ("error" prep)))))
              (hash-put! e "trap_id" #f)
              (hash-put! e "resumed" #f)
              (list #f pcode e))
            (let* ((fbox (async-wave-slot-resume-frame sl))
                   (fn   (and (box? fbox) (unbox fbox))))
              (if (not (procedure? fn))
                (list #f 409 (hash ("error" "explicit-frame-already-settled")
                                   ("trap_id" #f) ("resumed" #f)))
                (begin
                  (set-box! fbox #f)
                  (let* ((was-watch? (eq? (async-wave-slot-pin-mode sl) 'watch-only))
                         (rval (hash ("trap_id" #f)
                                     ("h_grafted" staged-h)
                                     ("graft_report" prep)
                                     ("reattached_pin" was-watch?)
                                     ("suspend_mode" "explicit-frame")
                                     ("json_bytes_emitted" 0)
                                     ("reprefill_tokens" 0)))
                         (exn-box (box #f))
                         (k-res (with-catch
                                  (lambda (e) (set-box! exn-box e) '%frame-resume-exn)
                                  (lambda () (fn rval)))))
                    (if (eq? k-res '%frame-resume-exn)
                      (list #f 500 (hash ("error" "explicit-frame-continuation-raised")
                                         ("message" (error-message (unbox exn-box)))
                                         ("trap_id" #f) ("resumed" #f)))
                      (list #t 200 (hash ("trap_id" #f)
                                         ("resumed" #t)
                                         ("reattached_pin" was-watch?)
                                         ("suspend_mode" "explicit-frame")
                                         ("result" k-res))))))))))))))

(def (%u32-or-list->first-n xs (n : :fixnum))
  (if (u32vector? xs)
    (let ((lim (min n (u32vector-length xs))))
      (let lp ((i 0) (acc '()))
        (if (fx>= i lim) (reverse acc) (lp (fx+ i 1) (cons (u32vector-ref xs i) acc)))))
    (let lp ((cur xs) (k n) (acc '()))
      (if (or (null? cur) (fx<= k 0)) (reverse acc) (lp (cdr cur) (fx- k 1) (cons (car cur) acc))))))

;; Phase A: Execute Stages 0..2 on private `staged-s`, then suspend mid-wave via
;; real SRFI-226 `perform! 'emmu/trap-syscall-suspend` on a clean Gambit worker thread!
;; Caller's `s-f32` and `h-out-f32` remain bit-for-bit `0-ULP` untouched while suspended.
(def (start-resumable-microkernel-wave!
       (wt : async-microkernel-wave-table)
       req-domain
       (req-policy : :string)
       (module-ids : :list)
       (s-f32 : :f32vector)
       (probe : residual-lookahead-probe)
       (h-res-f32 : :f32vector)
       (k-pre : :fixnum)
       (graft-adapter : latent-graft-adapter)
       (h-out-f32 : :f32vector)
       (vocab-size : :fixnum)
       (syntax-ids : :list)
       (score-fn : :procedure)
       (named-oracles : :list)
       tool-name: (tool-name "co-resident-latent-tool")
       expected-wait-ms: (wait-ms 25)
       ttl-ticks: (ttl-ticks 10)
       req-wavefront-width: (req-w 4)
       scope-ids: (scope-ids #f)
       deny-ids: (deny-ids '())
       min-conf-bps: (min-conf-bps 0)
       audit-exact?: (audit-exact? #f)
       pressure-level: (plvl 0)
       cbf-headroom-mb: (cbf-mb 4096)
       lyapunov-contracting?: (lyap-ok? #t)
       escape-milli: (esc-m 100)
       endo-conf-milli: (conf-m 800)
       margin-milli: (marg-m 500)
       mincore-bps: (mc-bps 9500)
       async-warmup?: (async? #t)
       epoch: (ep 1)
       slab-pool: (slab-pool #f)
       wavefront-dispatch: (wf-dispatch 'multishot)
       suspend-mode: (suspend-mode 'srfi226))
  (let-values (((mok? mcode mval) (validate-wavefront-dispatch-mode wf-dispatch))
               ((sok? scode sval) (validate-async-suspend-mode suspend-mode)))
    (cond
     ((not mok?)
      (values #f mcode (hash ("ok" #f) ("status" mcode) ("error" mval))))
     ((not sok?)
      (values #f scode (hash ("ok" #f) ("status" scode) ("error" sval))))
     (else
      (let ((env wt.env))
    (let-values (((id-ok? id-code id-reason)
                  (verify-microkernel-wave-identity
                    (epistemic-microkernel-env-domain-tag env) req-domain
                    (epistemic-microkernel-env-policy-seal env) req-policy)))
      (if (not id-ok?)
        (begin
          (%with-wt-lock wt (lambda () (set! wt.auth-reject-403 (fx+ wt.auth-reject-403 1))))
          (values #f id-code (hash ("ok" #f) ("status" id-code) ("error" id-reason))))
        (let-values (((gok? gcode gov-plan)
                      (plan-8d-endogenous-microkernel
                        audit-exact?: audit-exact? pressure-level: plvl
                        cbf-headroom-mb: cbf-mb lyapunov-contracting?: lyap-ok?
                        req-wavefront-width: req-w escape-milli: esc-m
                        endo-conf-milli: conf-m margin-milli: marg-m
                        mincore-bps: mc-bps)))
          (if (not gok?)
            (values #f gcode (hash ("ok" #f) ("status" gcode) ("error" gov-plan)))
            (let* ((sn        (f32vector-length s-f32))
                   (hn        (f32vector-length h-out-f32))
                   (staged-s  (make-f32vector sn 0.0))
                   (staged-h  (make-f32vector hn 0.0))
                   (spec-ok?  (hash-get gov-plan "spec_lookahead_admitted"))
                   (eff-w     (hash-get gov-plan "effective_wavefront_width"))
                   (src-mod   (epistemic-microkernel-env-src-model env))
                   (trap-tbl  (epistemic-microkernel-env-trap-table env))
                   (explicit? (eq? suspend-mode 'explicit-frame))
                   (fk-box    (box 0))
                   (dp-box    (box 0))
                   (s1-box    (box #f))
                   (s2p-box   (box #f))
                   (s2d-box   (box #f))
                   (handlers  (make-microkernel-effect-handlers
                                env req-domain req-policy graft-adapter vocab-size named-oracles
                                slab-pool: slab-pool async-warmup?: async?
                                scope-ids: scope-ids deny-ids: deny-ids
                                forked-box: fk-box disposed-box: dp-box
                                wavefront-dispatch: (if explicit? 'tail-direct wf-dispatch)
                                include-trap-suspend?: (not explicit?)))
                   (s4-thunk
                     (lambda (resume-val)
                       (%run-async-stage-four
                         vocab-size scope-ids deny-ids named-oracles
                         wf-dispatch fk-box dp-box syntax-ids eff-w
                         score-fn staged-h gov-plan resume-val)))
                   (run-phase-a
                     (lambda (on-ready)
                       (let ((r1 (perform! +emmu-effect-mount-cartridge+
                                           (list module-ids staged-s req-domain req-policy #t))))
                         (set-box! s1-box r1)
                         (if (not (and (hash-table? r1) (hash-get r1 "ok")))
                           (hash ("status" 'error) ("code" (or (hash-get r1 "status") 400)) ("detail" r1))
                           (let ((rp (perform! +emmu-effect-lookahead-predict+
                                               (list probe h-res-f32 k-pre
                                                     req-domain req-policy src-mod min-conf-bps))))
                             (set-box! s2p-box rp)
                             (if (not (and (hash-table? rp) (hash-get rp "ok")))
                               (hash ("status" 'error) ("code" (or (hash-get rp "status") 422)) ("detail" rp))
                               (begin
                                 (when spec-ok?
                                   (set-box! s2d-box
                                     (perform! +emmu-effect-lookahead-dispatch+
                                               (list (residual-lookahead-probe-src-layer probe)
                                                     (residual-lookahead-probe-delta probe)
                                                     (hash-get (hash-get rp "result") "candidates")
                                                     req-domain req-policy src-mod))))
                                 (on-ready)))))))))
              (subf32vector-move! s-f32 0 sn staged-s 0)
              (subf32vector-move! h-out-f32 0 hn staged-h 0)
              (let ((cap-res
                      (if explicit?
                        ;; Zero-capture stackless explicit frame (`ADR-0130`, `REQ-FRAME-2`):
                        ;; 100% tail-resumptive Phase A, zero prompt installs, zero thread spawn.
                        (with-epistemic-microkernel-effects
                          handlers
                          (lambda ()
                            (run-phase-a
                              (lambda ()
                                (let* ((ttl (if (and (fixnum? ttl-ticks) (fx> ttl-ticks 0)) ttl-ticks 10))
                                       (now (trap-syscall-table-now-tick trap-tbl)))
                                  (hash ("status" 'trapped)
                                        ("trap_id" #f)
                                        ("pin_mode" (compute-frame-pin-mode wait-ms))
                                        ("deadline_tick" (+ now ttl)))))))
                          epoch: ep trap-table: #f)
                        ;; Default SRFI-226 continuation capture on clean worker thread (`ADR-0125`).
                        (thread-join!
                          (thread-start!
                            (make-thread
                              (lambda ()
                                (with-epistemic-microkernel-effects
                                  handlers
                                  (lambda ()
                                    (run-phase-a
                                      (lambda ()
                                        (s4-thunk
                                          (perform! +emmu-effect-trap-suspend+
                                                    (hash ("tool" tool-name)
                                                          ("expected_wait_ms" wait-ms)
                                                          ("ttl_ticks" ttl-ticks)))))))
                                  epoch: ep trap-table: trap-tbl))
                              'async-wave-phase-a))))))
                (if (not (and (hash-table? cap-res) (eq? (hash-get cap-res "status") 'trapped)))
                  (values #f (or (and (hash-table? cap-res) (hash-get cap-res "code")) 422) cap-res)
                  (let* ((tid   (hash-get cap-res "trap_id"))
                         (pmode (hash-get cap-res "pin_mode"))
                         (dl    (hash-get cap-res "deadline_tick"))
                         (fbox  (and explicit? (box s4-thunk)))
                         (wid   (%with-wt-lock wt
                                  (lambda ()
                                    (let* ((id wt.next-wave-id)
                                           (sl (make-async-wave-slot
                                                 id tid req-domain req-policy 'suspended pmode dl
                                                 s-f32 staged-s h-out-f32 staged-h
                                                 (residual-lookahead-probe-target-layer probe)
                                                 graft-adapter gov-plan fk-box dp-box
                                                 (unbox s1-box) (unbox s2p-box) (unbox s2d-box)
                                                 suspend-mode fbox)))
                                      (set! wt.next-wave-id (fx+ id 1))
                                      (hash-put! wt.slots-ht id sl)
                                      (set! wt.issued (fx+ wt.issued 1))
                                      (set! wt.suspended (fx+ wt.suspended 1))
                                      (when explicit?
                                        (set! wt.explicit-issued (fx+ wt.explicit-issued 1)))
                                      (when (eq? pmode 'pinned)
                                        (set! wt.active-pins (fx+ wt.active-pins 1)))
                                      id)))))
                    (values #t 202
                            (hash ("status" "suspended")
                                  ("wave_id" wid)
                                  ("trap_id" tid)
                                  ("pin_mode" (symbol->string pmode))
                                  ("deadline_tick" dl)
                                  ("state_committed" #f)
                                  ("governance_8d" gov-plan)
                                  ("wavefront_dispatch" (symbol->string wf-dispatch))
                                  ("suspend_mode" (symbol->string suspend-mode))
                                  ("s0_seal_hex"
                                   (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 s-f32))))))))))))))))))

(def (%drop-pin-locked! (wt : async-microkernel-wave-table) (sl : async-wave-slot))
  (when (eq? sl.pin-mode 'pinned)
    (set! wt.active-pins (fx- wt.active-pins 1)))
  (set! sl.pin-mode 'none))

;; Phase B: Cross-thread True-SMP resume with double-sealed binary `KLTC` v1 capsule.
;; Non-owner `403` (incl. `u32` collision) & tampered `422` (when `abort-on-error?: #f`)
;; leave the suspended wave LIVE (Anti-DoS `REQ-SUSP-2`).
(def (resume-microkernel-wave! (wt : async-microkernel-wave-table)
                               (wave-id : :integer)
                               (capsule-u8 : :u8vector)
                               (h-base-f32 : :f32vector)
                               (exact-router-logits-f32 : :f32vector)
                               (router-top-k : :fixnum)
                               req-domain
                               (req-policy : :string)
                               abort-on-error?: (abort-on-err? #f)
                               commit?: (commit? #t)
                               alpha: (alpha 1.0)
                               max-norm: (max-norm 100.0))
  (let* ((env wt.env)
         (trap-tbl (epistemic-microkernel-env-trap-table env))
         (coord    (epistemic-microkernel-env-lookahead-coord env))
         (src-mod  (epistemic-microkernel-env-src-model env))
         (now-t    (trap-syscall-table-now-tick trap-tbl))
         (claim
           (%with-wt-lock wt
             (lambda ()
               (let ((sl (hash-get wt.slots-ht wave-id)))
                 (cond
                  ((not sl) (list 'err 404 "wave-not-found"))
                  ((not (eq? (async-wave-slot-state sl) 'suspended))
                   (set! wt.replay-409 (fx+ wt.replay-409 1))
                   (list 'err 409 "wave-not-suspended"))
                  ((>= now-t (async-wave-slot-deadline-tick sl))
                   (set! (async-wave-slot-state sl) 'expired)
                   (set! wt.suspended (fx- wt.suspended 1))
                   (set! wt.expired (fx+ wt.expired 1))
                   (%drop-pin-locked! wt sl)
                   (%release-explicit-frame-locked! wt sl)
                   (set! wt.replay-409 (fx+ wt.replay-409 1))
                   (list 'expired (async-wave-slot-trap-id sl)))
                  (else
                   (let-values (((aok? _ac areason)
                                 (verify-microkernel-wave-identity
                                   (async-wave-slot-domain-tag sl) req-domain
                                   (async-wave-slot-policy-seal sl) req-policy)))
                     (if (not aok?)
                       (begin
                         ;; Anti-DoS: keep slot strictly `'suspended`!
                         (set! wt.auth-reject-403 (fx+ wt.auth-reject-403 1))
                         (list 'err 403 areason))
                       (begin
                         (set! (async-wave-slot-state sl) 'resuming)
                         (list 'ok sl)))))))))))
    (cond
     ((eq? (car claim) 'err)
      (values #f (cadr claim) (hash ("ok" #f) ("status" (cadr claim)) ("error" (caddr claim)))))
     ((eq? (car claim) 'expired)
      (when (integer? (cadr claim))
        (trap-abort! trap-tbl (cadr claim)))
      (values #f 409 (hash ("ok" #f) ("status" 409) ("error" "wave-ttl-expired") ("state_committed" #f))))
     (else
      (let* ((sl (cadr claim))
             (smode (async-wave-slot-suspend-mode sl))
             (tr-out
               (if (eq? smode 'explicit-frame)
                 (%resume-explicit-frame-capsule!
                   env sl capsule-u8 h-base-f32 req-domain req-policy alpha max-norm)
                 (thread-join!
                   (thread-start!
                     (make-thread
                       (lambda ()
                         (let-values (((ok? code rep)
                                       (trap-resume-with-capsule!
                                         trap-tbl
                                         (async-wave-slot-trap-id sl)
                                         (async-wave-slot-graft-adapter sl)
                                         capsule-u8
                                         h-base-f32
                                         (async-wave-slot-staged-h-f32 sl)
                                         req-domain req-policy
                                         alpha: alpha max-norm: max-norm
                                         abort-on-error?: abort-on-err?)))
                           (list ok? code rep)))
                       'async-wave-phase-b)))))
             (tok?   (list-ref tr-out 0))
             (tcode  (list-ref tr-out 1))
             (trep   (list-ref tr-out 2)))
        (if (not tok?)
          (let ((drop-slot? (or abort-on-err? (fx= tcode 409) (fx= tcode 500))))
            (%with-wt-lock wt
              (lambda ()
                (when (fx= tcode 422) (set! wt.tamper-422 (fx+ wt.tamper-422 1)))
                (when (fx= tcode 409) (set! wt.replay-409 (fx+ wt.replay-409 1)))
                (if drop-slot?
                  (begin
                    (set! (async-wave-slot-state sl) 'aborted)
                    (set! wt.suspended (fx- wt.suspended 1))
                    (set! wt.aborted (fx+ wt.aborted 1))
                    (%drop-pin-locked! wt sl)
                    (%release-explicit-frame-locked! wt sl))
                  ;; Anti-DoS: restore live `'suspended` state when capsule failed without abort flag!
                  (set! (async-wave-slot-state sl) 'suspended))))
            (values #f tcode
                    (hash ("ok" #f) ("status" tcode) ("state_committed" #f)
                          ("suspend_mode" (symbol->string smode))
                          ("still_suspended" (not drop-slot?))
                          ("detail" trep))))
          ;; Resumed cleanly: reconcile lookahead & publish staged `S_0` strictly iff ok + commit?!
          (begin
            (lookahead-await-inflight! coord)
            (let-values (((rok _rc rrep)
                          (lookahead-reconcile-exact-route!
                            coord (async-wave-slot-target-layer sl)
                            exact-router-logits-f32 router-top-k
                            req-domain req-policy src-mod)))
              (let* ((k-res     (hash-get trep "result"))
                     (wf-ok?    (and (hash-table? k-res) (eq? (hash-get k-res "ok") #t)))
                     (all-ok?   (and wf-ok? rok))
                     (do-comm?  (and all-ok? (if commit? #t #f)))
                     (status    (if all-ok? 200 (or (and (hash-table? k-res) (hash-get k-res "status")) 422)))
                     (s-tgt     (async-wave-slot-s-target-f32 sl))
                     (s-stg     (async-wave-slot-staged-s-f32 sl))
                     (h-tgt     (async-wave-slot-h-out-target-f32 sl))
                     (h-stg     (async-wave-slot-staged-h-f32 sl))
                     (fk        (unbox (async-wave-slot-fk-box sl)))
                     (dp        (unbox (async-wave-slot-dp-box sl))))
                (when do-comm?
                  (subf32vector-move! s-stg 0 (f32vector-length s-tgt) s-tgt 0)
                  (subf32vector-move! h-stg 0 (f32vector-length h-tgt) h-tgt 0))
                (%with-wt-lock wt
                  (lambda ()
                    (set! (async-wave-slot-state sl) (if do-comm? 'committed 'aborted))
                    (set! wt.suspended (fx- wt.suspended 1))
                    (if do-comm?
                      (set! wt.committed (fx+ wt.committed 1))
                      (set! wt.aborted (fx+ wt.aborted 1)))
                    (%drop-pin-locked! wt sl)
                    (%release-explicit-frame-locked! wt sl)
                    (set! wt.wf-forked (+ wt.wf-forked fk))
                    (set! wt.wf-disposed (+ wt.wf-disposed dp))))
                (values all-ok? status
                        (hash ("ok" all-ok?)
                              ("status" status)
                              ("wave_id" wave-id)
                              ("state" (if do-comm? "committed" "aborted"))
                              ("state_committed" do-comm?)
                              ("suspend_mode" (symbol->string smode))
                              ("reattached_pin" (hash-get trep "reattached_pin"))
                              ("wavefront" k-res)
                              ("lookahead_reconcile" rrep)
                              ("forked_k" fk)
                              ("disposed_k" dp)
                              ("s_seal_hex"
                               (gdn-hex64 (gdn-fnv64-f32vector #xCBF29CE484222325 s-tgt))))))))))))))

(def (abort-resumable-microkernel-wave! (wt : async-microkernel-wave-table) (wave-id : :integer))
  (let ((res (%with-wt-lock wt
               (lambda ()
                 (let ((sl (hash-get wt.slots-ht wave-id)))
                   (if (and sl (eq? (async-wave-slot-state sl) 'suspended))
                     (begin
                       (set! (async-wave-slot-state sl) 'aborted)
                       (set! wt.suspended (fx- wt.suspended 1))
                       (set! wt.aborted (fx+ wt.aborted 1))
                       (%drop-pin-locked! wt sl)
                       (%release-explicit-frame-locked! wt sl)
                       (cons #t (async-wave-slot-trap-id sl)))
                     #f))))))
    (if (not res)
      (values #f 409 "wave-not-suspended")
      (begin
        (when (integer? (cdr res))
          (trap-abort! (epistemic-microkernel-env-trap-table wt.env) (cdr res)))
        (values #t 200 (hash ("wave_id" wave-id) ("state" "aborted") ("state_committed" #f)))))))

(def (reap-expired-microkernel-waves! (wt : async-microkernel-wave-table)
                                      now-tick: (now-tick #f))
  (let* ((trap-tbl (epistemic-microkernel-env-trap-table wt.env))
         (cur-t    (or now-tick (trap-syscall-table-now-tick trap-tbl)))
         (reaped   (%with-wt-lock wt
                     (lambda ()
                       (let ((ids '()))
                         (hash-for-each
                           (lambda (wid sl)
                             (when (and (eq? (async-wave-slot-state sl) 'suspended)
                                        (<= (async-wave-slot-deadline-tick sl) cur-t))
                               (set! (async-wave-slot-state sl) 'expired)
                               (set! wt.suspended (fx- wt.suspended 1))
                               (set! wt.expired (fx+ wt.expired 1))
                               (%drop-pin-locked! wt sl)
                               (%release-explicit-frame-locked! wt sl)
                               (set! ids (cons (cons wid (async-wave-slot-trap-id sl)) ids))))
                           wt.slots-ht)
                         ids)))))
    (trap-table-reap-expired! trap-tbl now-tick: cur-t)
    (hash ("now_tick" cur-t)
          ("reaped_count" (length reaped))
          ("reaped_wave_ids" (map car reaped)))))

(def (async-wave-table-telemetry (wt : async-microkernel-wave-table))
  (let ((tt (trap-table-telemetry (epistemic-microkernel-env-trap-table wt.env))))
    (%with-wt-lock wt
      (lambda ()
        (let* ((lk (or (hash-get tt "leaked_k") 0))
               (ef-leak (%count-leaked-explicit-frames-locked wt))
               (ch (verify-async-wave-conservation
                     wt.issued wt.suspended wt.committed wt.aborted wt.expired
                     wt.active-pins lk))
               (ef-ok? (explicit-frame-conservation-ok?
                         wt.issued wt.suspended wt.committed wt.aborted wt.expired
                         wt.active-pins lk wt.wf-forked wt.wf-disposed
                         wt.explicit-issued wt.explicit-settled ef-leak)))
          (hash ("issued" wt.issued)
                ("suspended" wt.suspended)
                ("committed" wt.committed)
                ("aborted" wt.aborted)
                ("expired" wt.expired)
                ("active_pins" wt.active-pins)
                ("leaked_k" lk)
                ("explicit_issued" wt.explicit-issued)
                ("explicit_settled" wt.explicit-settled)
                ("explicit_active" (fx- wt.explicit-issued wt.explicit-settled))
                ("explicit_leaked_frames" ef-leak)
                ("auth_reject_403" wt.auth-reject-403)
                ("replay_409" wt.replay-409)
                ("tamper_422" wt.tamper-422)
                ("wf_forked" wt.wf-forked)
                ("wf_disposed" wt.wf-disposed)
                ("conservation_ok" (and (hash-get ch "conservation_ok") ef-ok?))
                ("conservation" ch)))))))

;;; =========================================================================
;;; 3. Canonical 3-Value Normalized IoC HTTP Router (`REQ-SUSP-5`)
;;; =========================================================================

(def (%amk-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (dispatch-async-microkernel-route (wt : async-microkernel-wave-table)
                                       (method : :string)
                                       (path : :string)
                                       (body : :string := ""))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/microkernel/async/telemetry"))
    (%amk-json #t 200 (async-wave-table-telemetry wt)))
   ((and (equal? method "GET") (equal? path "/v1/microkernel/async/caps"))
    (%amk-json #t 200 (probe-all-upstream-emmu-caps)))
   ((and (equal? method "POST") (equal? path "/v1/microkernel/async/reap"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%amk-json #f 400 (hash ("error" "invalid-json-body")))
        (let ((nt (hash-get j "now_tick")))
          (%amk-json #t 200 (reap-expired-microkernel-waves! wt now-tick: (and (integer? nt) nt)))))))
   ((and (equal? method "POST") (equal? path "/v1/microkernel/async/plan-8d"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%amk-json #f 400 (hash ("error" "invalid-json-body")))
        (let-values (((ok? code res)
                      (plan-8d-endogenous-microkernel
                        audit-exact?: (if (hash-get j "audit_exact") #t #f)
                        pressure-level: (or (hash-get j "pressure_level") 0)
                        escape-milli: (or (hash-get j "escape_milli") 100)
                        endo-conf-milli: (or (hash-get j "endo_conf_milli") 800)
                        margin-milli: (or (hash-get j "margin_milli") 500)
                        mincore-bps: (or (hash-get j "mincore_bps") 9500)
                        req-k: (or (hash-get j "req_k") 4)
                        nan-inf-count: (or (hash-get j "nan_inf_count") 0))))
          (if ok? (%amk-json #t code res) (%amk-json #f code (hash ("error" res))))))))
   (else #f)))
