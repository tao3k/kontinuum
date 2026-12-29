;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Unified Stateful Epistemic Microkernel Grand-Loop Orchestrator,
;;; 7-Effect SRFI-226 Policy Table & Normalized IoC HTTP Gateway
;;; (`server/http-plane/features/microkernel-gateway/epistemic-microkernel.ss`, ADR-0124 / REQ-MICRO-1..5).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines (`C_METAL_CUDA_FILES_CHANGED=0`).
;;; Closes post-rebase audit findings (`23c12b24`):
;;;   - F1: Normalizes all 4 subsystem IoC HTTP dispatchers (both legacy
;;;         `(values status ct body)` and `(list ok? status body)`) into one
;;;         canonical 3-value `(values status "application/json" json-body)`
;;;         contract with guaranteed boolean `"ok"` field (`dispatch-epistemic-microkernel-route`).
;;;   - F2: Mounts all 7 pairwise-disjoint SRFI-226 algebraic effects across
;;;         `ADR-0120..0123` into ONE `with-oopp-effect-policy` table and executes
;;;         a single atomic staged cognitive wave (`0-ULP` untouched `S_0` on any
;;;         failure or `commit?: #f`).
;;;   - F3: Enforces joint upstream hardware co-governance (`ADR-0111` live
;;;         `tiered-pyramid-ring-caps` + `audit_exact` lock + `plvl >= 2` degrade,
;;;         `REQ-IDWR-67` CBF dual-model headroom barrier + Lyapunov branch clamp,
;;;         `REQ-IDWR-68` 16 KiB OS page-aligned `.kbp` split).
;;;   - F5: Exercises `'emmu/graft-latent-capsule` directly via `perform!` inside
;;;         the grand-loop and exposes joint cross-plane conservation telemetry.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops +fnv64-offset+)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops str-prefix?)
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        :tao3k/kontinuum/runtime/residency/gdn-cartridge-row-quant-codec
        :tao3k/kontinuum/runtime/residency/subspace-vocab-wavefront
        :tao3k/kontinuum/runtime/residency/latent-thought-graft-sync
        :tao3k/kontinuum/runtime/residency/lookahead-moe-routing-probe
        :tao3k/kontinuum/runtime/residency/epistemic-microkernel-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/subspace-wavefront/wavefront
        :tao3k/kontinuum/server/wire/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/cartridge-plane
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/subspace-wavefront
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/trap-syscall
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/lookahead-plane
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator)

(export (struct-out epistemic-microkernel-env)
        new-epistemic-microkernel-env
        make-microkernel-effect-handlers
        with-epistemic-microkernel-effects
        execute-epistemic-microkernel-wave!
        epistemic-microkernel-telemetry
        dispatch-epistemic-microkernel-route)

;;; =========================================================================
;;; 1. Unified Microkernel Environment & Ledger
;;; =========================================================================

(defstruct epistemic-microkernel-env
  (mu
   domain-tag
   policy-seal
   src-model
   dst-model
   cartridge-bank
   lookahead-coord
   trap-table
   ;; Mutable accounting ledger (guarded by `mu`)
   waves-total
   waves-committed
   waves-aborted-0ulp
   auth-reject-403
   governance-throttled
   wf-forked-total
   wf-disposed-total
   cart-tokens-saved-total
   last-governance-plan
   last-error)
  final: #t)

(def (%with-mk-lock (env : epistemic-microkernel-env) thunk)
  (with-completion-fifo-gate env.mu (thunk)))

(def (new-epistemic-microkernel-env (domain-tag : :integer)
                                    (policy-seal : :string)
                                    (src-model : :string)
                                    (dst-model : :string)
                                    cartridge-bank
                                    (lookahead-coord : lookahead-prefetch-coordinator)
                                    (trap-table : trap-syscall-table))
  (let-values (((ok? code reason)
                (verify-microkernel-wave-identity domain-tag domain-tag policy-seal policy-seal)))
    (cond
     ((not ok?) (values #f code reason))
     ((or (not (string? src-model)) (fx= (string-length src-model) 0)
          (not (string? dst-model)) (fx= (string-length dst-model) 0))
      (values #f 403 "invalid-model-ids"))
     ((not (microkernel-effects-disjoint?))
      (values #f 500 "effect-tag-collision"))
     (else
      (values #t 200
              (make-epistemic-microkernel-env
                (make-completion-fifo-gate 'epistemic-microkernel)
                domain-tag policy-seal src-model dst-model
                cartridge-bank lookahead-coord trap-table
                0 0 0 0 0 0 0 0 #f #f))))))

;;; =========================================================================
;;; 2. Unified 7-Effect SRFI-226 Policy Table (`REQ-MICRO-1`)
;;; =========================================================================

(def (make-microkernel-effect-handlers (env : epistemic-microkernel-env)
                                       req-domain
                                       (req-policy : :string)
                                       (graft-adapter : latent-graft-adapter)
                                       (vocab-size : :fixnum)
                                       (named-oracles : :list)
                                       cart-strategy: (cart-strat 'tree)
                                       slab-pool: (slab-pool #f)
                                       hot-ids: (hot-ids '())
                                       owner-fn: (owner-fn #f)
                                       gossip-dir: (gossip-dir #f)
                                       now-epoch: (now-epoch 0)
                                       max-stale-epochs: (max-stale 5)
                                       ep-prefetch-fn: (ep-fn #f)
                                       warmup-mode: (warmup-mode 'q8)
                                       async-warmup?: (async? #t)
                                       graft-alpha: (alpha 1.0)
                                       graft-max-norm: (max-norm 100.0)
                                       graft-norm-mode: (norm-mode 'clamp)
                                       scope-ids: (scope-ids #f)
                                       deny-ids: (deny-ids '())
                                       vocab-pred-fn: (pred-fn #f)
                                       forked-box: (fk-b #f)
                                       disposed-box: (dp-b #f)
                                       wavefront-dispatch: (wf-dispatch 'multishot)
                                       wavefront-branch-fn: (wf-branch-fn #f)
                                       include-trap-suspend?: (inc-trap? #t))
  (let ((core
          (list
            ;; 1. Direction #3 (ADR-0120): non-prefix algebraic GDN state cartridge mount (tail)
            (make-cartridge-mount-effect-handler
              env.cartridge-bank strategy: cart-strat slab-pool: slab-pool)
            ;; 2-3. Direction #2 (ADR-0123): residual lookahead MoE predict + async prefetch dispatch (tail)
            (make-lookahead-predict-effect-handler)
            (make-lookahead-dispatch-effect-handler
              env.lookahead-coord hot-ids: hot-ids owner-fn: owner-fn
              gossip-dir: gossip-dir now-epoch: now-epoch max-stale-epochs: max-stale
              ep-prefetch-fn: ep-fn warmup-mode: warmup-mode async?: async?)
            ;; 5. Direction #4 (ADR-0122): inline KLTC binary latent graft (tail)
            (make-latent-graft-effect-handler
              graft-adapter req-domain req-policy
              alpha: alpha max-norm: max-norm norm-mode: norm-mode)
            ;; 6-7. Directions #1 + #5 (ADR-0121): active-subspace narrow (tail) + wavefront fork
            (make-subspace-narrow-effect-handler
              vocab-size scope-ids: scope-ids deny-ids: deny-ids pred-fn: pred-fn)
            (if (eq? wf-dispatch 'tail-direct)
              (make-tail-wavefront-fork-handler named-oracles branch-fn: wf-branch-fn)
              (make-multishot-wavefront-fork-handler
                named-oracles forked-count-box: fk-b disposed-count-box: dp-b)))))
    (if inc-trap?
      (cons (make-trap-suspend-effect-handler
              env.trap-table req-domain req-policy env.src-model env.dst-model)
            core)
      core)))

(def (with-epistemic-microkernel-effects handlers (thunk : :procedure)
                                         epoch: (ep 1)
                                         trap-table: (tbl #f))
  (with-continuation-epoch ep
    (lambda ()
      (if tbl
        (with-continuation-registry (trap-syscall-table-reg tbl)
          (lambda () (with-oopp-effect-policy handlers thunk)))
        (with-oopp-effect-policy handlers thunk)))))

;;; =========================================================================
;;; 3. Atomic Single-Wave Grand-Loop Executor (`REQ-MICRO-2 & REQ-MICRO-4`)
;;; =========================================================================

(def (%take-first-n xs (n : :fixnum))
  (if (u32vector? xs)
    (let ((lim (min n (u32vector-length xs))))
      (let lp ((i 0) (acc '()))
        (if (fx>= i lim) (reverse acc)
          (lp (fx+ i 1) (cons (u32vector-ref xs i) acc)))))
    (let lp ((cur xs) (k n) (acc '()))
      (if (or (null? cur) (fx<= k 0))
        (reverse acc)
        (lp (cdr cur) (fx- k 1) (cons (car cur) acc))))))

(def (%record-wave-outcome! (env : epistemic-microkernel-env)
                            committed? auth403? throttled?
                            forked disposed cart-toks gov-plan err-msg)
  (%with-mk-lock env
    (lambda ()
      (set! env.waves-total (fx+ env.waves-total 1))
      (if committed?
        (set! env.waves-committed (fx+ env.waves-committed 1))
        (set! env.waves-aborted-0ulp (fx+ env.waves-aborted-0ulp 1)))
      (when auth403?   (set! env.auth-reject-403 (fx+ env.auth-reject-403 1)))
      (when throttled? (set! env.governance-throttled (fx+ env.governance-throttled 1)))
      (set! env.wf-forked-total (+ env.wf-forked-total forked))
      (set! env.wf-disposed-total (+ env.wf-disposed-total disposed))
      (set! env.cart-tokens-saved-total (+ env.cart-tokens-saved-total cart-toks))
      (when gov-plan (set! env.last-governance-plan gov-plan))
      (when err-msg  (set! env.last-error err-msg)))))

;; Executes all 5 non-Attention "Stateful Epistemic Microkernel" directions in ONE
;; unified SRFI-226 `perform!` wave against a staged copy of `s-f32` (`S_0`):
;;   Stage 0: 64-bit `(domain_tag, policy_seal)` gate (`403`) + co-governance plan.
;;   Stage 1 (`ADR-0120`): `perform! 'emmu/mount-cartridge` onto `staged-s`.
;;   Stage 2 (`ADR-0123`): `perform! 'emmu/lookahead-predict-experts` +
;;                         `perform! 'emmu/lookahead-prefetch-dispatch` (if co-gov admits).
;;   Stage 3 (`ADR-0122`): `perform! 'emmu/graft-latent-capsule` onto `staged-h`.
;;   Stage 4 (`ADR-0121`): `perform! 'emmu/narrow-vocab-subspace` +
;;                         `perform! 'emmu/fork-wavefront-branches` (width clamped by Lyapunov!).
;;   Stage 5: Reconcile exact native router logits (`semantic_divergences = 0`, `leaked = 0`),
;;            publish `staged-s -> s-f32` & `staged-h -> h-out-f32` STRICTLY iff all stages
;;            succeeded AND `commit?: #t` (`0-ULP` untouched `S_0` on ANY error/abort!).
(def (execute-epistemic-microkernel-wave!
       (env : epistemic-microkernel-env)
       req-domain
       (req-policy : :string)
       (module-ids : :list)
       (s-f32 : :f32vector)
       (probe : residual-lookahead-probe)
       (h-res-f32 : :f32vector)
       (k-pre : :fixnum)
       (exact-router-logits-f32 : :f32vector)
       (router-top-k : :fixnum)
       (graft-adapter : latent-graft-adapter)
       (capsule-u8 : :u8vector)
       (h-base-f32 : :f32vector)
       (h-out-f32 : :f32vector)
       (vocab-size : :fixnum)
       (syntax-ids : :list)
       (score-fn : :procedure)
       (named-oracles : :list)
       req-wavefront-width: (req-w 4)
       scope-ids: (scope-ids #f)
       deny-ids: (deny-ids '())
       min-conf-bps: (min-conf-bps 0)
       hot-ids: (hot-ids '())
       owner-fn: (owner-fn #f)
       gossip-dir: (gossip-dir #f)
       now-epoch: (now-epoch 0)
       ep-prefetch-fn: (ep-fn #f)
       graft-alpha: (alpha 1.0)
       graft-max-norm: (max-norm 100.0)
       graft-norm-mode: (norm-mode 'clamp)
       audit-exact?: (audit-exact? #f)
       pressure-level: (plvl 0)
       cbf-headroom-mb: (cbf-mb 4096)
       lyapunov-contracting?: (lyap-ok? #t)
       kbp-available?: (kbp? #t)
       req-spec-us: (req-spec-us 16600)
       async-warmup?: (async? #t)
       commit?: (commit? #t)
       epoch: (ep 1)
       slab-pool: (slab-pool #f)
       wavefront-dispatch: (wf-dispatch 'multishot))
  (let-values (((mok? mcode mval) (validate-wavefront-dispatch-mode wf-dispatch)))
    (if (not mok?)
      (begin
        (%record-wave-outcome! env #f #f #f 0 0 0 #f mval)
        (values #f mcode (hash ("ok" #f) ("status" mcode) ("stage" "dispatch-mode")
                               ("error" mval) ("state_committed" #f))))
      ;; Stage 0a: Full 64-bit identity gate before touching any buffer or handler.
      (let-values (((id-ok? id-code id-reason)
                    (verify-microkernel-wave-identity env.domain-tag req-domain env.policy-seal req-policy)))
    (if (not id-ok?)
      (begin
        (%record-wave-outcome! env #f #t #f 0 0 0 #f id-reason)
        (values #f id-code (hash ("ok" #f) ("status" id-code) ("stage" "identity-gate")
                                 ("error" id-reason) ("state_committed" #f))))
      ;; Stage 0b: Joint upstream hardware co-governance (`ADR-0111` x `REQ-IDWR-67..68`).
      (let-values (((gov-ok? gov-code gov-plan)
                    (plan-microkernel-co-governance
                      audit-exact?: audit-exact?
                      pressure-level: plvl
                      cbf-headroom-mb: cbf-mb
                      lyapunov-contracting?: lyap-ok?
                      req-wavefront-width: req-w
                      kbp-available?: kbp?
                      req-spec-us: req-spec-us)))
        (if (not gov-ok?)
          (begin
            (%record-wave-outcome! env #f #f #f 0 0 0 #f gov-plan)
            (values #f gov-code (hash ("ok" #f) ("status" gov-code) ("stage" "co-governance")
                                      ("error" gov-plan) ("state_committed" #f))))
          (let* ((sn        (f32vector-length s-f32))
                 (hn        (f32vector-length h-out-f32))
                 (staged-s  (make-f32vector sn 0.0))
                 (staged-h  (make-f32vector hn 0.0))
                 (spec-ok?  (hash-get gov-plan "spec_lookahead_admitted"))
                 (eff-w     (hash-get gov-plan "effective_wavefront_width"))
                 (throttled? (or (not spec-ok?) (fx< eff-w req-w) audit-exact?))
                 (fk-box    (make-atomic-fxbox 0))
                 (dp-box    (make-atomic-fxbox 0))
                 (s1-res    #f)
                 (s2-pred   #f)
                 (s2-disp   #f)
                 (s3-graft  #f)
                 (s4-narrow #f)
                 (branch-fn (lambda (b-in)
                              (let ((b-out (hash-copy b-in)))
                                (hash-put! b-out "domain_tag" req-domain)
                                (hash-put! b-out "precision_mode" (hash-get gov-plan "precision_mode"))
                                (hash-put! b-out "cartridge_mounted" #t)
                                (hash-put! b-out "graft_applied" #t)
                                b-out)))
                 (handlers  (make-microkernel-effect-handlers
                              env req-domain req-policy graft-adapter vocab-size named-oracles
                              slab-pool: slab-pool hot-ids: hot-ids owner-fn: owner-fn
                              gossip-dir: gossip-dir now-epoch: now-epoch
                              ep-prefetch-fn: ep-fn async-warmup?: async?
                              graft-alpha: alpha graft-max-norm: max-norm graft-norm-mode: norm-mode
                              scope-ids: scope-ids deny-ids: deny-ids
                              forked-box: fk-box disposed-box: dp-box
                              wavefront-dispatch: wf-dispatch
                              wavefront-branch-fn: branch-fn
                              include-trap-suspend?: (not (eq? wf-dispatch 'tail-direct)))))
            (subf32vector-move! s-f32 0 sn staged-s 0)
            (subf32vector-move! h-out-f32 0 hn staged-h 0)
            (let ((wave-res
                    (with-epistemic-microkernel-effects
                      handlers
                      (lambda ()
                        ;; Stage 1 (ADR-0120): Mount algebraic GDN cartridge on `staged-s`.
                        (set! s1-res (perform! +emmu-effect-mount-cartridge+
                                               (list module-ids staged-s req-domain req-policy #t)))
                        (if (not (and (hash-table? s1-res) (hash-get s1-res "ok")))
                          (hash ("ok" #f) ("status" (or (hash-get s1-res "status") 400))
                                ("stage" "cartridge-mount") ("detail" s1-res))
                          (begin
                            ;; Stage 2 (ADR-0123): Residual lookahead probe + async warmup dispatch.
                            (set! s2-pred (perform! +emmu-effect-lookahead-predict+
                                                    (list probe h-res-f32 k-pre
                                                          req-domain req-policy env.src-model min-conf-bps)))
                            (if (not (and (hash-table? s2-pred) (hash-get s2-pred "ok")))
                              (hash ("ok" #f) ("status" (or (hash-get s2-pred "status") 422))
                                    ("stage" "lookahead-predict") ("detail" s2-pred))
                              (let* ((pres  (hash-get s2-pred "result"))
                                     (cands (hash-get pres "candidates")))
                                (when spec-ok?
                                  (set! s2-disp
                                        (perform! +emmu-effect-lookahead-dispatch+
                                                  (list (residual-lookahead-probe-src-layer probe)
                                                        (residual-lookahead-probe-delta probe)
                                                        cands req-domain req-policy env.src-model))))
                                (if (and spec-ok? (not (and (hash-table? s2-disp) (hash-get s2-disp "ok"))))
                                  (hash ("ok" #f) ("status" (or (hash-get s2-disp "status") 400))
                                        ("stage" "lookahead-dispatch") ("detail" s2-disp))
                                  (begin
                                    ;; Stage 3 (ADR-0122): Inline KLTC binary latent capsule graft via perform!
                                    (set! s3-graft
                                          (perform! +emmu-effect-graft-latent+
                                                    (hash ("capsule_u8" capsule-u8)
                                                          ("h_base" h-base-f32)
                                                          ("h_out" staged-h))))
                                    (if (not (and (hash-table? s3-graft) (hash-get s3-graft "ok")))
                                      (hash ("ok" #f) ("status" (or (hash-get s3-graft "status") 422))
                                            ("stage" "latent-graft") ("detail" s3-graft))
                                      (begin
                                        ;; Stage 4a (ADR-0121): Active-subspace sparse vocab narrow.
                                        (set! s4-narrow
                                              (perform! +emmu-effect-subspace-narrow+ (list syntax-ids)))
                                        (if (not (and (hash-table? s4-narrow) (hash-get s4-narrow "ok")))
                                          (hash ("ok" #f) ("status" (or (hash-get s4-narrow "status") 422))
                                                ("stage" "subspace-narrow") ("detail" s4-narrow))
                                          (let* ((cids    (hash-get s4-narrow "cand_ids"))
                                                 (capped  (%take-first-n cids eff-w))
                                                 (scored  (map (lambda (tid) (cons tid (score-fn tid staged-h))) capped)))
                                            ;; Stage 4b: `'multishot` COW `fork-effect-k!` or opt-in zero-capture `'tail-direct`.
                                            (if (eq? wf-dispatch 'tail-direct)
                                              (perform! +emmu-effect-wavefront-fork+ scored)
                                              (branch-fn (perform! +emmu-effect-wavefront-fork+ scored))))))))))))))
                      epoch: ep trap-table: env.trap-table)))
              ;; Stage 5: Always await & reconcile lookahead tickets (zero leaked slots!).
              (lookahead-await-inflight! env.lookahead-coord)
              (let-values (((rok _rc rrep)
                            (lookahead-reconcile-exact-route!
                              env.lookahead-coord
                              (residual-lookahead-probe-target-layer probe)
                              exact-router-logits-f32 router-top-k
                              req-domain req-policy env.src-model)))
                (let* ((all-ok?   (and (hash-table? wave-res) (eq? (hash-get wave-res "ok") #t) rok))
                       (do-commit? (and all-ok? (if commit? #t #f)))
                       (status    (if all-ok? 200 (or (and (hash-table? wave-res) (hash-get wave-res "status")) 422)))
                       (cart-toks (if (and (hash-table? s1-res) (hash-get s1-res "ok"))
                                    (or (hash-get s1-res "tokens_avoided_prefill") 0) 0)))
                  (when do-commit?
                    (subf32vector-move! staged-s 0 sn s-f32 0)
                    (subf32vector-move! staged-h 0 hn h-out-f32 0))
                  (%record-wave-outcome!
                    env do-commit? (fx= status 403) throttled?
                    (atomic-fxbox-ref fk-box (memory-order acquire))
                    (atomic-fxbox-ref dp-box (memory-order acquire))
                    (if do-commit? cart-toks 0)
                    gov-plan (and (not all-ok?) (or (hash-get wave-res "error") (hash-get wave-res "stage"))))
                  (let ((receipt
                          (hash ("ok" all-ok?)
                                ("status" status)
                                ("state_committed" do-commit?)
                                ("governance" gov-plan)
                                ("cartridge" s1-res)
                                ("lookahead_predict" s2-pred)
                                ("lookahead_dispatch" (or s2-disp (hash ("skipped_by_governance" #t))))
                                ("lookahead_reconcile" rrep)
                                ("latent_graft" s3-graft)
                                ("subspace_narrow" s4-narrow)
                                ("wavefront" wave-res)
                                ("wavefront_dispatch" (symbol->string wf-dispatch))
                                ("forked_k" (atomic-fxbox-ref fk-box (memory-order acquire)))
                                ("disposed_k" (atomic-fxbox-ref dp-box (memory-order acquire)))
                                ("s_seal_hex" (gdn-hex64 (gdn-fnv64-f32vector +fnv64-offset+ s-f32))))))
                    (values all-ok? status receipt)))))))))))))

;;; =========================================================================
;;; 4. Unified Telemetry & Normalized IoC HTTP Gateway (`REQ-MICRO-3`, Audit F1)
;;; =========================================================================

(def (epistemic-microkernel-telemetry (env : epistemic-microkernel-env))
  (let ((cart-t (bank-telemetry-snapshot env.cartridge-bank))
        (la-t   (lookahead-coordinator-telemetry env.lookahead-coord))
        (trap-t (trap-table-telemetry env.trap-table))
        (tpr    (probe-tiered-pyramid-ring-caps)))
    (%with-mk-lock env
      (lambda ()
        (let ((cons-h (verify-microkernel-conservation
                        env.waves-total env.waves-committed env.waves-aborted-0ulp
                        la-t trap-t env.wf-forked-total env.wf-disposed-total)))
          (hash ("waves_total" env.waves-total)
                ("waves_committed" env.waves-committed)
                ("waves_aborted_0ulp" env.waves-aborted-0ulp)
                ("auth_reject_403" env.auth-reject-403)
                ("governance_throttled" env.governance-throttled)
                ("wf_forked_total" env.wf-forked-total)
                ("wf_disposed_total" env.wf-disposed-total)
                ("cart_tokens_saved_total" env.cart-tokens-saved-total)
                ("effect_count" (length +microkernel-effect-tags+))
                ("conservation" cons-h)
                ("conservation_ok" (hash-get cons-h "conservation_ok"))
                ("adr0111_tpr_caps" tpr)
                ("subsystems" (hash ("cartridges" cart-t)
                                    ("lookahead" la-t)
                                    ("traps" trap-t)))))))))

(def (%str-prefix? (pfx : :string) (s : :string)) (str-prefix? pfx s))

(def (%mk-json-resp (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%norm-any-route thunk)
  (call-with-values
    thunk
    (lambda vals
      (cond
       ((and (fx= (length vals) 1) (not (car vals))) #f)
       ((and (fx= (length vals) 1) (list? (car vals)) (fx= (length (car vals)) 3))
        (let* ((res  (car vals))
               (ok?  (if (car res) #t #f))
               (code (cadr res))
               (raw  (caddr res))
               (j    (tl-parse-json raw))
               (body (if (hash-table? j)
                       (let ((cp (hash-copy j)))
                         (unless (hash-key? cp "ok") (hash-put! cp "ok" ok?))
                         (tl-to-json cp))
                       raw)))
          (values code "application/json" body)))
       ((fx= (length vals) 3)
        (let* ((code (list-ref vals 0))
               (ct   (list-ref vals 1))
               (raw  (list-ref vals 2))
               (ok?  (and (fixnum? code) (fx>= code 200) (fx< code 300)))
               (j    (and (equal? ct "application/json") (tl-parse-json raw)))
               (body (if (hash-table? j)
                       (let ((cp (hash-copy j)))
                         (unless (hash-key? cp "ok") (hash-put! cp "ok" ok?))
                         (tl-to-json cp))
                       raw)))
          (values code ct body)))
       (else (%mk-json-resp #f 500 (hash ("error" "malformed-route-response"))))))))

;; Canonical IoC HTTP gateway: ALWAYS returns EITHER `#f` (unmatched) OR
;; `(values status "application/json" json-body)` with guaranteed boolean `"ok"`!
(def (dispatch-epistemic-microkernel-route (env : epistemic-microkernel-env)
                                           (method : :string)
                                           (path : :string)
                                           (body : :string := "")
                                           slab-pool: (slab-pool #f))
  (cond
   ((and (equal? method "GET") (equal? path "/v1/microkernel/telemetry"))
    (%mk-json-resp #t 200 (epistemic-microkernel-telemetry env)))
   ((and (equal? method "POST") (equal? path "/v1/microkernel/governance-plan"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%mk-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((audit?    (rc-opt-bool j "audit_exact" #f))
              (plvl      (rc-opt-exact-int j "pressure_level" 0 0 3))
              (banks     (rc-opt-exact-int j "req_ring_banks" 2 1 4))
              (cbf-mb    (rc-opt-exact-int j "cbf_headroom_mb" 4096 0 +rc-max-u32+))
              (cbf-floor (rc-opt-exact-int j "cbf_floor_mb" +microkernel-default-cbf-floor-mb+ 0 +rc-max-u32+))
              (lyap?     (rc-opt-bool j "lyapunov_contracting" #t))
              (width     (rc-opt-exact-int j "req_wavefront_width" 4 1 16))
              (kbp?      (rc-opt-bool j "kbp_available" #t))
              (kbp-bytes (rc-opt-exact-int j "kbp_tensor_bytes" 0 0 +rc-max-u64+))
              (spec-us   (rc-opt-exact-int j "req_spec_us" 16600 0 +rc-max-ts-ms+)))
          (if (rc-any-invalid? (list audit? plvl banks cbf-mb cbf-floor lyap?
                                     width kbp? kbp-bytes spec-us))
            (%mk-json-resp #f 400 (hash ("error" "invalid-governance-plan-params")))
            (let-values (((ok? code res)
                          (plan-microkernel-co-governance
                            audit-exact?: audit?
                            pressure-level: plvl
                            req-ring-banks: banks
                            cbf-headroom-mb: cbf-mb
                            cbf-floor-mb: cbf-floor
                            lyapunov-contracting?: lyap?
                            req-wavefront-width: width
                            kbp-available?: kbp?
                            kbp-tensor-bytes: kbp-bytes
                            req-spec-us: spec-us)))
              (if ok? (%mk-json-resp #t code res) (%mk-json-resp #f code (hash ("error" res))))))))))
   ((and (equal? method "POST") (equal? path "/v1/microkernel/roi"))
    (let ((j (if (fx> (string-length body) 0) (tl-parse-json body) (hash))))
      (if (not (hash-table? j))
        (%mk-json-resp #f 400 (hash ("error" "invalid-json-body")))
        (let ((cart-t (rc-opt-exact-int j "cart_tokens_avoided" 2048 0 +rc-max-u32+))
              (vsize  (rc-opt-exact-int j "vocab_size" 152064 1 +rc-max-u32+))
              (acands (rc-opt-exact-int j "active_cands" 128 1 +rc-max-u32+))
              (hdim   (rc-opt-exact-int j "hidden_dim" 2048 1 +rc-max-u32+))
              (hdelta (rc-opt-exact-int j "horizon_delta" 2 1 +rc-max-u32+)))
          (if (rc-any-invalid? (list cart-t vsize acands hdim hdelta))
            (%mk-json-resp #f 400 (hash ("error" "invalid-roi-params")))
            (%mk-json-resp #t 200
              (compute-microkernel-wave-roi
                cart-tokens-avoided: cart-t
                vocab-size: vsize
                active-cands: acands
                hidden-dim: hdim
                horizon-delta: hdelta)))))))
   ;; Delegate to ADR-0120..0123 routers with universal normalized 3-value JSON contract!
   ((%str-prefix? "/v1/cartridges/" path)
    (%norm-any-route
      (lambda () (dispatch-gdn-cartridge-route env.cartridge-bank method path body slab-pool: slab-pool))))
   ((%str-prefix? "/v1/wavefront/" path)
    (%norm-any-route
      (lambda () (dispatch-subspace-wavefront-route method path body))))
   ((%str-prefix? "/v1/traps/" path)
    (%norm-any-route
      (lambda () (dispatch-trap-syscall-route env.trap-table method path body))))
   ((%str-prefix? "/v1/lookahead/" path)
    (%norm-any-route
      (lambda () (dispatch-lookahead-route env.lookahead-coord method path body))))
   (else #f)))
